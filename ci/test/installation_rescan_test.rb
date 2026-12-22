# frozen_string_literal: true

# Tests ci/scripts/installation_rescan.rb (ADR 0016 "Nightly re-scan of stored SBOMs", Odoo 7554):
# the installer nightly fetches the Installation SBOM of its latest release and every image SBOM it
# links (hashes checked), Trivy re-scans them, and the verdict turns the nightly red on a fixable
# HIGH or CRITICAL finding that no unexpired ignore entry accepts.
require "minitest/autorun"
require "json"
require "tmpdir"
require "fileutils"
require "digest"
require "open3"
require_relative "../scripts/installation_rescan"

class InstallationRescanTest < Minitest::Test
  FIXTURES = File.expand_path("fixtures/installation", __dir__)
  API = "https://gitlab.example.com/api/v4"
  OWN = "#{API}/projects/206/packages/generic/sbom/1.0.0".freeze
  HOST = "#{API}/projects/spot%2Fbackend%2Fapp-north/packages/generic/sbom/3.9.5".freeze
  REDIS = "redis:7.4-bookworm"
  BACKEND = "registry.example.com/spot/backend/app-north/backend:3.9.5"

  # The GitLab boundary: the project's releases (newest first, as GET /projects/:id/releases answers)
  # and the files behind package URLs; nil for anything the token cannot read.
  class FakeGitlab
    attr_reader :asked

    def initialize(releases:, files:)
      @releases = releases
      @files = files
      @asked = []
    end

    def latest_release(project_id, prefix: nil)
      @asked << "releases #{project_id}"
      @releases.find { |r| prefix.nil? || r["tag_name"].start_with?(prefix) }
    end

    def package_url(project_id, package, version, file)
      "#{API}/projects/#{project_id}/packages/generic/#{package}/#{version}/#{file}"
    end

    def get(url)
      @asked << url
      @files[url]
    end
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def image_sbom(name) = JSON.generate("bomFormat" => "CycloneDX", "specVersion" => "1.7", "metadata" => { "component" => { "name" => name } })

  def container(ref, url, body)
    { "type" => "container", "bom-ref" => ref, "name" => ref,
      "externalReferences" => [{ "type" => "bom", "url" => "urn:cdx:#{Digest::SHA256.hexdigest(ref)[0, 8]}-0000-4000-8000-000000000000/1" },
                               { "type" => "bom", "url" => url,
                                 "hashes" => [{ "alg" => "SHA-256", "content" => Digest::SHA256.hexdigest(body) }] }] }
  end

  # The 1.0.0 release as installer-ci-release stores it: the Installation SBOM and its .sha256 in the
  # installer's own package, a generated image SBOM next to it and a host image SBOM in its project.
  def released_files
    redis = image_sbom(REDIS)
    backend = image_sbom(BACKEND)
    installation = JSON.generate("bomFormat" => "CycloneDX", "specVersion" => "1.7", "components" => [
                                   container(REDIS, "#{OWN}/image-redis-7.4-bookworm.cdx.json", redis),
                                   container(BACKEND, "#{HOST}/image-backend-3.9.5.cdx.json", backend)
                                 ])
    { "#{OWN}/mywarehouse-depetro-1.0.0.cdx.json" => installation,
      "#{OWN}/mywarehouse-depetro-1.0.0.cdx.json.sha256" => "#{Digest::SHA256.hexdigest(installation)}  mywarehouse-depetro-1.0.0.cdx.json\n",
      "#{OWN}/image-redis-7.4-bookworm.cdx.json" => redis,
      "#{HOST}/image-backend-3.9.5.cdx.json" => backend }
  end

  def fetch(files: released_files, releases: [{ "tag_name" => "1.0.0" }, { "tag_name" => "0.9.0" }])
    gitlab = FakeGitlab.new(releases: releases, files: files)
    InstallationRescan::Fetch.new(gitlab: gitlab, project_id: "206", name: "mywarehouse-depetro", out_dir: @dir).run
  end

  def test_the_latest_release_and_every_image_sbom_it_links_are_fetched_for_trivy
    release = fetch

    assert_equal "1.0.0", release.tag
    scan = File.readlines(File.join(@dir, "scan.txt"), chomp: true)
    assert_equal ["image-redis-7.4-bookworm.cdx.json #{REDIS}", "image-backend-3.9.5.cdx.json #{BACKEND}"], scan
    assert_equal image_sbom(REDIS), File.read(File.join(@dir, "sbom/image-redis-7.4-bookworm.cdx.json"))
    assert_equal image_sbom(BACKEND), File.read(File.join(@dir, "sbom/image-backend-3.9.5.cdx.json"))
    assert_equal released_files["#{OWN}/mywarehouse-depetro-1.0.0.cdx.json"],
                 File.read(File.join(@dir, "mywarehouse-depetro-1.0.0.cdx.json"))
    assert_equal "1.0.0\n", File.read(File.join(@dir, "release.txt"))
  end

  # An Installer with several Installations (Odoo 7571): each Installation's nightly re-scans the
  # latest release tagged <installation>-v<version>, whose Installation SBOM is
  # <installer>-<installation>-<version>.cdx.json in the package of the tag.
  def test_an_installation_re_scans_its_own_latest_release
    tag = "depetro-v2.0.0-rc.1"
    own = "#{API}/projects/206/packages/generic/sbom/#{tag}"
    files = released_files.to_h do |url, body|
      url = url.sub(OWN, own).sub("mywarehouse-depetro-1.0.0", "thecore-installer-depetro-2.0.0-rc.1")
      [url, body.sub("mywarehouse-depetro-1.0.0", "thecore-installer-depetro-2.0.0-rc.1").sub(OWN, own)]
    end
    installation = files["#{own}/thecore-installer-depetro-2.0.0-rc.1.cdx.json"]
    files["#{own}/thecore-installer-depetro-2.0.0-rc.1.cdx.json.sha256"] = "#{Digest::SHA256.hexdigest(installation)}  x\n"
    releases = [{ "tag_name" => "coprob-v2.1.0" }, { "tag_name" => tag }, { "tag_name" => "depetro-v1.9.0" },
                { "tag_name" => "1.0.0" }]
    gitlab = FakeGitlab.new(releases: releases, files: files)

    release = InstallationRescan::Fetch.new(gitlab: gitlab, project_id: "206", name: "thecore-installer",
                                            installation: "depetro", out_dir: @dir).run

    assert_equal tag, release.tag
    assert_equal "#{tag}\n", File.read(File.join(@dir, "release.txt"))
    assert_equal installation, File.read(File.join(@dir, "thecore-installer-depetro-2.0.0-rc.1.cdx.json"))
    assert_equal ["image-redis-7.4-bookworm.cdx.json #{REDIS}", "image-backend-3.9.5.cdx.json #{BACKEND}"],
                 File.readlines(File.join(@dir, "scan.txt"), chomp: true)
  end

  def test_an_installation_without_a_release_of_its_own_fails_its_nightly
    gitlab = FakeGitlab.new(releases: [{ "tag_name" => "coprob-v2.0.0" }, { "tag_name" => "1.0.0" }], files: {})

    error = assert_raises(InstallationRescan::Failure) do
      InstallationRescan::Fetch.new(gitlab: gitlab, project_id: "206", name: "thecore-installer",
                                    installation: "depetro", out_dir: @dir).run
    end
    assert_match(/depetro has no release yet: tag depetro-v/, error.message)
  end

  def test_an_installer_without_a_release_fails_the_nightly
    error = assert_raises(InstallationRescan::Failure) { fetch(releases: []) }

    assert_match(/no release/, error.message)
  end

  def test_an_installation_sbom_that_does_not_match_its_sha256_fails
    files = released_files
    files["#{OWN}/mywarehouse-depetro-1.0.0.cdx.json.sha256"] = "#{'0' * 64}  mywarehouse-depetro-1.0.0.cdx.json\n"

    error = assert_raises(InstallationRescan::Failure) { fetch(files: files) }

    assert_match(/mywarehouse-depetro-1.0.0.cdx.json.*sha256/, error.message)
  end

  def test_an_image_sbom_that_cannot_be_read_or_does_not_match_its_link_hash_fails
    files = released_files
    files.delete("#{HOST}/image-backend-3.9.5.cdx.json")
    error = assert_raises(InstallationRescan::Failure) { fetch(files: files) }
    assert_match(/#{Regexp.escape(BACKEND)}.*cannot read/, error.message)

    files["#{HOST}/image-backend-3.9.5.cdx.json"] = image_sbom("tampered")
    error = assert_raises(InstallationRescan::Failure) { fetch(files: files) }
    assert_match(/#{Regexp.escape(BACKEND)}.*SHA-256/, error.message)
  end

  # The release keeps a copy of each published host SBOM: a schedule's owner (a group bot) may have no
  # access to a private host project, and GitLab lets no group bot join another project.
  def test_a_host_image_sbom_is_read_from_the_releases_own_copy_first
    files = released_files
    files["#{OWN}/image-backend-3.9.5.cdx.json"] = files.delete("#{HOST}/image-backend-3.9.5.cdx.json")

    fetch(files: files)

    assert_equal image_sbom(BACKEND), File.read(File.join(@dir, "sbom/image-backend-3.9.5.cdx.json"))
  end

  def test_an_own_copy_that_does_not_match_the_link_hash_is_never_used
    files = released_files
    files["#{OWN}/image-backend-3.9.5.cdx.json"] = image_sbom("another image with the same file name")

    fetch(files: files)
    assert_equal image_sbom(BACKEND), File.read(File.join(@dir, "sbom/image-backend-3.9.5.cdx.json"))

    files.delete("#{HOST}/image-backend-3.9.5.cdx.json")
    error = assert_raises(InstallationRescan::Failure) { fetch(files: files) }
    assert_match(/#{Regexp.escape(BACKEND)}.*SHA-256/, error.message)
  end

  def test_two_image_sboms_with_the_same_file_name_are_kept_apart
    files = released_files
    other = image_sbom("registry.example.com/spot/backend/app-south/backend:3.9.5")
    other_url = "#{API}/projects/spot%2Fbackend%2Fapp-south/packages/generic/sbom/3.9.5/image-backend-3.9.5.cdx.json"
    bom = JSON.parse(files["#{OWN}/mywarehouse-depetro-1.0.0.cdx.json"])
    bom["components"] << container("registry.example.com/spot/backend/app-south/backend:3.9.5", other_url, other)
    installation = JSON.generate(bom)
    files["#{OWN}/mywarehouse-depetro-1.0.0.cdx.json"] = installation
    files["#{OWN}/mywarehouse-depetro-1.0.0.cdx.json.sha256"] = "#{Digest::SHA256.hexdigest(installation)}  x\n"
    files[other_url] = other

    fetch(files: files)

    names = File.readlines(File.join(@dir, "scan.txt"), chomp: true).map { |l| l.split(" ", 2).first }
    assert_equal names.uniq.size, names.size
    assert_equal 3, Dir[File.join(@dir, "sbom/*.cdx.json")].size
  end

  # --- verdict -----------------------------------------------------------------------------------

  def report_dir(reports)
    dir = File.join(@dir, "security-reports")
    FileUtils.mkdir_p(dir)
    reports.each { |name, body| File.write(File.join(dir, name), body) }
    dir
  end

  POSTGRES_REPORT = File.read(File.join(FIXTURES, "trivy-postgres-report.json"))

  def test_a_fixable_high_or_critical_finding_blocks_and_nothing_else_does
    dir = report_dir("trivy-image-postgres-15-bookworm.json" => POSTGRES_REPORT)

    blocking = InstallationRescan::Verdict.new(reports_dir: dir).blocking

    # In the fixture (real Trivy 0.75.0 output, trimmed): CVE-2025-61726 HIGH fixed blocks;
    # CRITICAL and HIGH without a fix, MEDIUM with a fix and the ignored CRITICAL do not.
    assert_equal [["trivy-image-postgres-15-bookworm.json", "CVE-2025-61726", "stdlib", "HIGH", "1.24.12, 1.25.6"]],
                 blocking.map { |f| [f.report, f.id, f.package, f.severity, f.fixed] }
  end

  def test_a_report_without_blocking_findings_is_green
    report = JSON.parse(POSTGRES_REPORT)
    report["Results"].each { |r| r["Vulnerabilities"].reject! { |v| v["VulnerabilityID"] == "CVE-2025-61726" } }
    dir = report_dir("trivy-image-postgres-15-bookworm.json" => JSON.generate(report))

    assert_empty InstallationRescan::Verdict.new(reports_dir: dir).blocking
  end

  def test_an_ignore_entry_without_an_expiry_blocks
    ignore = File.join(@dir, ".trivyignore.yaml")
    File.write(ignore, <<~YAML)
      vulnerabilities:
        - id: CVE-2025-68121
          statement: "fixed in the next gosu"
          expired_at: 2027-03-31
        - id: CVE-2025-0001
          statement: "forever"
    YAML

    verdict = InstallationRescan::Verdict.new(reports_dir: report_dir({}), ignorefile: ignore)

    assert_equal ["CVE-2025-0001"], verdict.ignores_without_expiry
  end

  SCRIPT = File.expand_path("../scripts/installation_rescan.rb", __dir__)

  def run_cli(*args)
    Open3.capture3("ruby", SCRIPT, *args, chdir: @dir)
  end

  def test_the_verdict_command_exits_1_when_red_0_when_green_2_on_a_usage_error
    report_dir("trivy-image-postgres-15-bookworm.json" => POSTGRES_REPORT)
    out, _err, status = run_cli("verdict", "--reports", "security-reports", "--ignorefile", ".trivyignore.yaml")
    assert_equal 1, status.exitstatus
    assert_match(/CVE-2025-61726.*stdlib.*HIGH/, out)
    assert_match(/1 blocking finding/, out)

    File.write(File.join(@dir, "security-reports/trivy-image-postgres-15-bookworm.json"), JSON.generate("Results" => []))
    out, _err, status = run_cli("verdict", "--reports", "security-reports")
    assert_equal 0, status.exitstatus, out

    _out, _err, status = run_cli("bogus")
    assert_equal 2, status.exitstatus
  end

  def test_a_scanned_image_without_its_report_fails_the_verdict
    report_dir("trivy-image-redis-7.4-bookworm.json" => JSON.generate("Results" => []))
    File.write(File.join(@dir, "scan.txt"), "image-redis-7.4-bookworm.cdx.json #{REDIS}\nimage-backend-3.9.5.cdx.json #{BACKEND}\n")

    out, err, status = run_cli("verdict", "--reports", "security-reports", "--scan", "scan.txt")

    assert_equal 1, status.exitstatus
    assert_match(/#{Regexp.escape(BACKEND)}.*no report/, out + err)
  end
end
