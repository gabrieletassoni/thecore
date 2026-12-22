# frozen_string_literal: true

# Tests ci/scripts/installation_sbom.rb (ADR 0016, Installation SBOM): the image plan an installer's
# compose and env files give, with the published SBOM of each image when its host project has one
# and the list of SBOMs to generate otherwise; then the Installation SBOM written from that plan.
require "minitest/autorun"
require "json"
require "tmpdir"
require "fileutils"
require "digest"
require "open3"
require "socket"
require_relative "../scripts/installation_sbom"

class InstallationSbomTest < Minitest::Test
  FIXTURES = File.expand_path("fixtures/installation", __dir__)
  BACKEND = "registry.example.com/spot/backend/app-north/backend:3.9.5"
  REDIS = "redis:7.4-bookworm"

  # The GitLab boundary: the Generic package files the host projects hold, by
  # "<project path>/<package>/<version>/<file>".
  class FakePackages
    attr_reader :asked

    def initialize(files = {})
      @files = files
      @asked = []
    end

    def package_file(project, package, version, file)
      @asked << "#{project}/#{package}/#{version}/#{file}"
      @files["#{project}/#{package}/#{version}/#{file}"]
    end

    def package_url(project, package, version, file)
      "https://gitlab.example.com/api/v4/projects/#{project.gsub('/', '%2F')}/packages/generic/#{package}/#{version}/#{file}"
    end
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def plan(env_files: Dir[File.join(FIXTURES, "sites/*.env")], compose: File.join(FIXTURES, "docker-compose.yml"),
           packages: FakePackages.new)
    InstallationSbom::Plan.build(compose_files: [compose], env_files: env_files, registry: "registry.example.com",
                                 packages: packages, out_dir: @dir)
  end

  def write_compose(images)
    path = File.join(@dir, "compose.yml")
    File.write(path, JSON.generate("services" => images.each_with_index.to_h { |image, i| ["s#{i}", { "image" => image }] }))
    path
  end

  def test_every_image_of_every_site_once_with_its_services_and_sites
    images = plan.images.to_h { |i| [i.ref, [i.services, i.sites]] }

    assert_equal({
                   "nginxproxy/nginx-proxy:1.11.6" => [%w[proxy], %w[north south]],
                   "marcnuri/port-forward@sha256:fd7042c165b1afd4bfab7f7ce474344ecf6364233d839b2b756affa148325952" =>
                     [%w[nat], %w[north south]],
                   REDIS => [%w[cache], %w[north south]],
                   BACKEND => [%w[backend worker], %w[north south]],
                   "registry.example.com/spot/frontend/app/frontend-north-prod:1.12.5" => [%w[frontend], %w[north]],
                   "registry.example.com/spot/frontend/app/frontend-south-prod:1.12.5" => [%w[frontend], %w[south]]
                 }, images)
  end

  def test_an_image_without_an_exact_tag_fails_the_plan
    { "redis:latest" => /latest/, "redis" => /no tag/, "registry.example.com:5050/spot/app" => /no tag/ }.each do |image, message|
      error = assert_raises(InstallationSbom::Failure, image) do
        plan(env_files: [File.join(FIXTURES, "sites/north.env")], compose: write_compose([image]))
      end
      assert_match message, error.message
      assert_includes error.message, image
    end
  end

  # An image published only as `latest` (marcnuri/port-forward) is exact once its digest is next to
  # the tag: the digest fixes what runs (Odoo 7571).
  def test_latest_next_to_a_digest_is_exact
    image = "marcnuri/port-forward:latest@sha256:#{'a' * 64}"

    images = plan(env_files: [File.join(FIXTURES, "sites/north.env")], compose: write_compose([image])).images

    assert_equal [image], images.map(&:ref)
    assert_equal "generated", images.first.sbom["source"]
  end

  def published_backend
    sbom = File.read(File.join(FIXTURES, "published/image-backend-3.9.5.cdx.json"))
    FakePackages.new(
      "spot/backend/app-north/sbom/3.9.5/image-backend-3.9.5.cdx.json" => sbom,
      "spot/backend/app-north/sbom/3.9.5/image-backend-3.9.5.cdx.json.sha256" =>
        "#{Digest::SHA256.hexdigest(sbom)}  image-backend-3.9.5.cdx.json\n"
    )
  end

  def test_a_published_host_image_sbom_is_linked_and_every_other_image_is_listed_for_trivy
    packages = published_backend
    images = plan(packages: packages).images.to_h { |i| [i.ref, i.sbom] }

    backend = images.fetch(BACKEND)
    assert_equal "published", backend["source"]
    assert_equal "https://gitlab.example.com/api/v4/projects/spot%2Fbackend%2Fapp-north/packages/generic/sbom/3.9.5/image-backend-3.9.5.cdx.json",
                 backend["url"]
    assert_equal File.read(File.join(FIXTURES, "published/image-backend-3.9.5.cdx.json")), File.read(backend["path"])
    assert_equal({ "source" => "generated", "path" => "sbom/image-redis-7.4-bookworm.cdx.json" }, images.fetch(REDIS))
    assert_equal "sbom/image-marcnuri-port-forward-sha256-fd7042c165b1.cdx.json",
                 images.fetch("marcnuri/port-forward@sha256:fd7042c165b1afd4bfab7f7ce474344ecf6364233d839b2b756affa148325952")["path"]

    generate = File.readlines(File.join(@dir, "generate.txt"), chomp: true)
    assert_equal 5, generate.size
    assert_includes generate, "#{REDIS} image-redis-7.4-bookworm.cdx.json"
    assert_includes generate, "registry.example.com/spot/frontend/app/frontend-north-prod:1.12.5 " \
                              "image-spot-frontend-app-frontend-north-prod-1.12.5.cdx.json"
    refute(generate.any? { |l| l.start_with?(BACKEND) })
    assert_equal images.keys.sort, JSON.parse(File.read(File.join(@dir, "plan.json"))).map { |i| i["ref"] }.sort
    # Only images of the GitLab registry are looked up, never Docker Hub ones.
    assert(packages.asked.none? { |a| a.include?("redis") })
  end

  def test_a_published_sbom_that_does_not_match_its_sha256_fails_the_plan
    packages = published_backend
    packages.instance_variable_get(:@files)["spot/backend/app-north/sbom/3.9.5/image-backend-3.9.5.cdx.json.sha256"] = "#{'0' * 64}  x\n"

    error = assert_raises(InstallationSbom::Failure) { plan(packages: packages) }

    assert_match(/sha256/, error.message)
  end

  # Two host apps of one Installation (IMAS: mytask and mywarehouse) whose backends end in `backend`
  # with the same tag would publish under the same file name: one would silently replace the other.
  def test_two_host_images_published_under_the_same_file_name_fail_the_plan
    files = {}
    { "app-north" => "north", "app-south" => "south" }.each do |project, body|
      sbom = "{\"host\":\"#{body}\"}"
      files["spot/backend/#{project}/sbom/3.9.5/image-backend-3.9.5.cdx.json"] = sbom
      files["spot/backend/#{project}/sbom/3.9.5/image-backend-3.9.5.cdx.json.sha256"] =
        "#{Digest::SHA256.hexdigest(sbom)}  image-backend-3.9.5.cdx.json\n"
    end
    compose = write_compose(%w[registry.example.com/spot/backend/app-north/backend:3.9.5
                               registry.example.com/spot/backend/app-south/backend:3.9.5])

    error = assert_raises(InstallationSbom::Failure) do
      plan(compose: compose, env_files: [], packages: FakePackages.new(files))
    end
    assert_match(/image-backend-3\.9\.5\.cdx\.json/, error.message)
  end

  INSTALLER_PACKAGES = "https://gitlab.example.com/api/v4/projects/206/packages/generic/sbom/1.0.0"

  # What Trivy writes for an image (shape of the real Trivy 0.75.0 output in trivy-redis.cdx.json),
  # with that image's serial number and digest.
  def trivy_sbom(ref, digest)
    bom = JSON.parse(File.read(File.join(FIXTURES, "trivy-redis.cdx.json")))
    bom["serialNumber"] = "urn:uuid:#{Digest::SHA256.hexdigest(ref)[0, 8]}-0000-4000-8000-000000000000"
    repo = ref.split("@").first.sub(/:[^:\/]+\z/, "")
    bom["metadata"]["component"]["name"] = ref
    bom["metadata"]["component"]["properties"] = [
      { "name" => "aquasecurity:trivy:RepoDigest", "value" => "#{repo}@#{digest}" },
      { "name" => "aquasecurity:trivy:RepoTag", "value" => ref }
    ]
    bom
  end

  def digest_of(ref) = "sha256:#{Digest::SHA256.hexdigest("digest of #{ref}")}"

  # Plan with the published backend, then Trivy writes every listed SBOM into sbom/.
  def planned_and_scanned
    plan(packages: published_backend)
    sbom_dir = File.join(@dir, "sbom")
    FileUtils.mkdir_p(sbom_dir)
    File.readlines(File.join(@dir, "generate.txt"), chomp: true).each do |line|
      ref, file = line.split(" ", 2)
      File.write(File.join(sbom_dir, file), JSON.generate(trivy_sbom(ref, digest_of(ref))))
    end
    sbom_dir
  end

  def write(sbom_dir)
    InstallationSbom::Writer.new(name: "mywarehouse-depetro", version: "1.0.0", plan_dir: @dir, sbom_dir: sbom_dir,
                                 packages_url: INSTALLER_PACKAGES).write
  end

  def test_the_installation_sbom_has_a_container_per_image_with_its_digest_and_a_link_to_its_sbom
    sbom_dir = planned_and_scanned
    path = write(sbom_dir)

    assert_equal File.join(sbom_dir, "mywarehouse-depetro-1.0.0.cdx.json"), path
    bom = JSON.parse(File.read(path))
    assert_equal %w[CycloneDX 1.7], bom.values_at("bomFormat", "specVersion")
    assert_match(/\Aurn:uuid:\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/, bom["serialNumber"])
    meta = bom["metadata"]
    assert_equal [{ "phase" => "build" }], meta["lifecycles"]
    assert_equal({ "name" => "Bancolini" }, meta["supplier"])
    assert_equal %w[application mywarehouse-depetro 1.0.0], meta["component"].values_at("type", "name", "version")
    assert_equal [{ "expression" => "LicenseRef-Bancolini-Proprietary" }], meta["component"]["licenses"]

    containers = bom["components"].to_h { |c| [c["name"], c] }
    assert_equal 6, containers.size
    assert(bom["components"].all? { |c| c["type"] == "container" })

    redis = containers.fetch(REDIS)
    assert_equal [{ "alg" => "SHA-256", "content" => digest_of(REDIS).delete_prefix("sha256:") }], redis["hashes"]
    generated = File.join(sbom_dir, "image-redis-7.4-bookworm.cdx.json")
    serial = JSON.parse(File.read(generated))["serialNumber"].delete_prefix("urn:uuid:")
    assert_equal [{ "type" => "bom", "url" => "urn:cdx:#{serial}/1" },
                  { "type" => "bom", "url" => "#{INSTALLER_PACKAGES}/image-redis-7.4-bookworm.cdx.json",
                    "hashes" => [{ "alg" => "SHA-256", "content" => Digest::SHA256.file(generated).hexdigest }] }],
                 redis["externalReferences"]
    assert_includes redis["properties"], { "name" => "thecore:installation:sbom-source", "value" => "generated" }
    assert_includes redis["properties"], { "name" => "thecore:installation:service", "value" => "cache" }

    backend = containers.fetch(BACKEND)
    assert_equal "2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f80912", backend.dig("hashes", 0, "content")
    assert_equal "urn:cdx:11111111-2222-4333-8444-555555555555/1", backend.dig("externalReferences", 0, "url")
    assert_equal "https://gitlab.example.com/api/v4/projects/spot%2Fbackend%2Fapp-north/packages/generic/sbom/3.9.5/image-backend-3.9.5.cdx.json",
                 backend.dig("externalReferences", 1, "url")
    assert_includes backend["properties"], { "name" => "thecore:installation:sbom-source", "value" => "published" }
    assert_includes backend["properties"], { "name" => "thecore:installation:site", "value" => "south" }

    assert_equal [{ "ref" => meta["component"]["bom-ref"], "dependsOn" => bom["components"].map { |c| c["bom-ref"] } }],
                 bom["dependencies"]
    # Linked, not merged: no package of any image SBOM is copied in.
    refute(bom["components"].any? { |c| c["type"] == "library" })
  end

  def test_every_file_to_release_gets_its_sha256
    sbom_dir = planned_and_scanned
    path = write(sbom_dir)

    Dir[File.join(sbom_dir, "*.cdx.json")].each do |file|
      assert_equal "#{Digest::SHA256.file(file).hexdigest}  #{File.basename(file)}\n", File.read("#{file}.sha256")
    end
    assert_path_exists "#{path}.sha256"
  end

  # The Release stores and links every file of the SBOM dir: a published host image SBOM too, as
  # the host published it (the Installation SBOM still links the host's copy).
  def test_a_published_image_sbom_is_released_with_the_installation_as_published
    sbom_dir = planned_and_scanned
    write(sbom_dir)

    copy = File.join(sbom_dir, "image-backend-3.9.5.cdx.json")
    assert_equal File.read(File.join(FIXTURES, "published/image-backend-3.9.5.cdx.json")), File.read(copy)
    assert_equal "#{Digest::SHA256.file(copy).hexdigest}  image-backend-3.9.5.cdx.json\n", File.read("#{copy}.sha256")
  end

  # Two published SBOMs with one name fail the plan already (above); here a generated one has the
  # published one's name (an image whose dashed path is the host's last path segment, same tag).
  def test_a_generated_image_sbom_with_a_published_ones_name_fails_the_installation_sbom
    sbom_dir = planned_and_scanned
    File.write(File.join(sbom_dir, "image-backend-3.9.5.cdx.json"), JSON.generate(trivy_sbom("backend:3.9.5", "sha256:#{'1' * 64}")))

    error = assert_raises(InstallationSbom::Failure) { write(sbom_dir) }
    assert_match(/image-backend-3\.9\.5\.cdx\.json/, error.message)
  end

  def test_an_image_trivy_could_not_scan_fails_the_installation_sbom
    sbom_dir = planned_and_scanned
    File.delete(File.join(sbom_dir, "image-redis-7.4-bookworm.cdx.json"))

    error = assert_raises(InstallationSbom::Failure) { write(sbom_dir) }
    assert_match(/#{Regexp.escape(REDIS)}.*no SBOM/, error.message)

    File.write(File.join(sbom_dir, "image-redis-7.4-bookworm.cdx.json"), JSON.generate(trivy_sbom(REDIS, "")))
    error = assert_raises(InstallationSbom::Failure) { write(sbom_dir) }
    assert_match(/#{Regexp.escape(REDIS)}.*no digest/, error.message)
    refute_path_exists File.join(sbom_dir, "mywarehouse-depetro-1.0.0.cdx.json")
  end

  # A GitLab that serves Generic package files: path => body, 404 otherwise.
  def with_fake_gitlab(files)
    server = TCPServer.new("127.0.0.1", 0)
    seen = []
    thread = Thread.new do
      loop do
        client = server.accept
        _method, path = client.gets.split
        headers = {}
        while (line = client.gets) && line != "\r\n"
          k, v = line.split(": ", 2)
          headers[k.downcase] = v.strip
        end
        seen << [path, headers]
        body = files[path]
        status = body ? 200 : 404
        body ||= '{"message":"404 Not Found"}'
        client.write("HTTP/1.1 #{status} X\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        client.close
      end
    end
    yield "http://127.0.0.1:#{server.addr[1]}/api/v4", seen
  ensure
    thread&.kill
    server&.close
  end

  SCRIPT = File.expand_path("../scripts/installation_sbom.rb", __dir__)

  def run_cli(*args, env: {})
    Open3.capture3(env, "ruby", SCRIPT, *args, chdir: @dir)
  end

  def test_the_command_line_plans_from_gitlab_and_writes_the_installation_sbom
    sbom = File.read(File.join(FIXTURES, "published/image-backend-3.9.5.cdx.json"))
    base = "/api/v4/projects/spot%2Fbackend%2Fapp-north/packages/generic/sbom/3.9.5/image-backend-3.9.5.cdx.json"
    files = { base => sbom, "#{base}.sha256" => "#{Digest::SHA256.hexdigest(sbom)}  image-backend-3.9.5.cdx.json\n" }
    with_fake_gitlab(files) do |api, seen|
      env = { "CI_API_V4_URL" => api, "CI_JOB_TOKEN" => "job-token-value", "CI_REGISTRY" => "registry.example.com",
              "CI_PROJECT_ID" => "206" }
      out, err, status = run_cli("plan", "--compose", File.join(FIXTURES, "docker-compose.yml"),
                                 "--env-files", File.join(FIXTURES, "sites/*.env"), "--out", "installation", env: env)
      assert status.success?, err
      [out, err].each do |text|
        refute_includes text, "not-a-secret"
        refute_includes text, "job-token-value"
      end
      assert_match(/published.*#{Regexp.escape(BACKEND)}/, out)
      assert(seen.all? { |_p, h| h["job-token"] == "job-token-value" })

      FileUtils.mkdir_p(File.join(@dir, "sbom"))
      File.readlines(File.join(@dir, "installation/generate.txt"), chomp: true).each do |line|
        ref, file = line.split(" ", 2)
        File.write(File.join(@dir, "sbom", file), JSON.generate(trivy_sbom(ref, digest_of(ref))))
      end
      out, err, status = run_cli("write", "--name", "mywarehouse-depetro", "--version", "1.0.0", "--out", "installation",
                                 env: env)
      assert status.success?, err
      assert_match(/6 images: 1 published, 5 generated/, out)
      bom = JSON.parse(File.read(File.join(@dir, "sbom/mywarehouse-depetro-1.0.0.cdx.json")))
      assert_equal "#{api}/projects/206/packages/generic/sbom/1.0.0/image-redis-7.4-bookworm.cdx.json",
                   bom["components"].find { |c| c["name"] == REDIS }.dig("externalReferences", 1, "url")

      # An Installation's release (Odoo 7571): the image SBOMs are stored in the package of the tag,
      # not of the version.
      out, err, status = run_cli("write", "--name", "thecore-installer-depetro", "--version", "2.0.0",
                                 "--tag", "depetro-v2.0.0", "--out", "installation", env: env)
      assert status.success?, err + out
      bom = JSON.parse(File.read(File.join(@dir, "sbom/thecore-installer-depetro-2.0.0.cdx.json")))
      assert_equal ["thecore-installer-depetro", "2.0.0"], bom.dig("metadata", "component").values_at("name", "version")
      assert_equal "#{api}/projects/206/packages/generic/sbom/depetro-v2.0.0/image-redis-7.4-bookworm.cdx.json",
                   bom["components"].find { |c| c["name"] == REDIS }.dig("externalReferences", 1, "url")
    end
  end

  def test_the_command_line_exits_1_on_a_failure_and_2_on_a_usage_error
    _out, err, status = run_cli("plan", "--compose", write_compose(["redis:latest"]), "--env-files",
                                File.join(FIXTURES, "sites/north.env"), env: { "CI_REGISTRY" => "registry.example.com" })
    assert_equal 1, status.exitstatus
    assert_match(/latest/, err)

    _out, _err, status = run_cli("bogus")
    assert_equal 2, status.exitstatus
  end

  def test_an_image_variable_left_unset_fails_the_plan
    empty = File.join(@dir, "empty.env")
    File.write(empty, "")

    error = assert_raises(InstallationSbom::Failure) { plan(env_files: [empty]) }

    assert_match(/IMAGE_TAG_BACKEND is not set/, error.message)
  end

  # A service under `profiles` runs only where the env file's COMPOSE_PROFILES names one of them, as
  # Docker Compose does: a second frontend of one Deployment is in the plan only for that Deployment.
  def test_a_service_under_profiles_counts_only_for_the_env_files_that_activate_it
    compose = File.join(@dir, "compose.yml")
    File.write(compose, JSON.generate("services" => {
                                        "backend" => { "image" => "${IMAGE_TAG_BACKEND}" },
                                        "frontend2" => { "image" => "${IMAGE_TAG_FRONTEND2:-}", "profiles" => ["frontend2"] },
                                        "tools" => { "image" => "${IMAGE_TAG_BACKEND}", "profiles" => ["tools"] }
                                      }))
    plain = File.join(@dir, "plain.env")
    File.write(plain, "IMAGE_TAG_BACKEND=#{BACKEND}\n")
    two = File.join(@dir, "two.env")
    File.write(two, "IMAGE_TAG_BACKEND=#{BACKEND}\nCOMPOSE_PROFILES=other, frontend2\n" \
                    "IMAGE_TAG_FRONTEND2=registry.example.com/spot/frontend/app/maintenance:0.0.202\n")

    images = plan(env_files: [plain, two], compose: compose).images.to_h { |i| [i.ref, [i.services, i.sites]] }

    assert_equal({
                   BACKEND => [%w[backend], %w[plain two]],
                   "registry.example.com/spot/frontend/app/maintenance:0.0.202" => [%w[frontend2], %w[two]]
                 }, images)
  end

  # --- stacks: one compose per stack, each read only with its own env files (spot-imas) ---------

  STACKS = File.join(FIXTURES, "stacks")

  def stacks_plan
    stacks = [[[File.join(STACKS, "tasks/docker-compose.yml")], [File.join(STACKS, "tasks/.env")]],
              [[File.join(STACKS, "stock/docker-compose.yml")], [File.join(STACKS, "stock/.env")]],
              [[File.join(STACKS, "proxy/docker-compose.yml")], []]]
    InstallationSbom::Plan.build(stacks: stacks, registry: "registry.example.com", packages: FakePackages.new, out_dir: @dir)
  end

  def test_each_stack_compose_is_read_only_with_its_own_env_files
    images = stacks_plan.images.to_h { |i| [i.ref, [i.services, i.sites]] }

    assert_equal({
                   "registry.example.com/spot/backend/tasks/backend:3.23.76" => [%w[backend], %w[tasks]],
                   "registry.example.com/spot/frontend/tasks/planner:3.0.63" => [%w[planner], %w[tasks]],
                   "redis:8.10.2-alpine" => [%w[cache], %w[tasks stock]],
                   "registry.example.com/spot/backend/stock/backend:3.3.2" => [%w[backend], %w[stock]],
                   "nginxproxy/nginx-proxy:1.11.6" => [%w[proxy], %w[proxy]]
                 }, images)
  end

  def test_the_stacks_option_of_the_command_line
    stacks = "#{STACKS}/tasks/docker-compose.yml=#{STACKS}/tasks/.env;" \
             "#{STACKS}/stock/docker-compose.yml=#{STACKS}/stock/.env;#{STACKS}/proxy/docker-compose.yml="
    out, err, status = run_cli("plan", "--stacks", stacks, "--out", "installation", env: { "CI_REGISTRY" => "registry.example.com" })

    assert status.success?, err
    refute_includes out + err, "not-a-secret"
    assert_equal 5, JSON.parse(File.read(File.join(@dir, "installation/plan.json"))).size
    assert_match(/nginx-proxy:1.11.6 \(proxy; Sites proxy\)/, out)
  end

  def test_without_stacks_every_compose_is_read_with_every_env_file
    error = assert_raises(InstallationSbom::Failure) do
      plan(compose: File.join(STACKS, "tasks/docker-compose.yml"), env_files: [File.join(STACKS, "stock/.env")])
    end

    assert_match(/IMAGE_TAG_PLANNER is not set/, error.message)
  end


  # Trivy 0.75.0 lists some packages twice, identical (the Rust crates of a gem, mytask-imas
  # backend 3.23.76): the CycloneDX schema wants unique array items, so the release would fail.
  def test_exact_duplicate_components_and_dependencies_of_a_generated_sbom_are_dropped
    sbom_dir = planned_and_scanned
    redis = File.join(sbom_dir, "image-redis-7.4-bookworm.cdx.json")
    bom = JSON.parse(File.read(redis))
    crate = { "bom-ref" => "registry+https://github.com/rust-lang/crates.io-index#adler2@2.0.1", "type" => "library",
              "name" => "adler2", "version" => "2.0.1" }
    edge = { "ref" => crate["bom-ref"], "dependsOn" => [] }
    bom["components"] = Array(bom["components"]) + [crate, crate.dup]
    bom["dependencies"] = Array(bom["dependencies"]) + [edge, edge.dup]
    File.write(redis, JSON.generate(bom))
    before = Array(bom["components"]).size

    write(sbom_dir)

    cleaned = JSON.parse(File.read(redis))
    assert_equal before - 1, cleaned["components"].size
    assert_equal 1, cleaned["components"].count { |c| c == crate }
    assert_equal 1, cleaned["dependencies"].count { |d| d == edge }
    assert_equal "#{Digest::SHA256.file(redis).hexdigest}  image-redis-7.4-bookworm.cdx.json\n", File.read("#{redis}.sha256")
  end

end
