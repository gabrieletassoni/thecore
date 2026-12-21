# frozen_string_literal: true

# Tests ci/bin/gitlab-release (ci/scripts/gitlab_release.rb) against a fake GitLab API: package
# uploads, the Release with its asset links, re-runs, dry runs and the token headers.
require "minitest/autorun"
require "digest"
require "json"
require "open3"
require "socket"
require "tmpdir"
require "fileutils"

class FakeGitlab
  attr_reader :requests, :packages, :releases
  attr_accessor :refuse_duplicates

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @requests = []
    @packages = {} # "pkg/version/file" => body
    @releases = {} # tag => release hash
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def url = "http://127.0.0.1:#{@server.addr[1]}/api/v4"

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(client)
    method, path = client.gets.split
    headers = {}
    while (line = client.gets) && line != "\r\n"
      key, value = line.split(": ", 2)
      headers[key.downcase] = value.strip
    end
    body = headers["content-length"] ? client.read(headers["content-length"].to_i) : ""
    @requests << { method: method, path: path, headers: headers, body: body }
    status, payload = route(method, path, body)
    client.write("HTTP/1.1 #{status} X\r\nContent-Length: #{payload.bytesize}\r\nConnection: close\r\n\r\n#{payload}")
  ensure
    client.close
  end

  def route(method, path, body)
    case [method, path]
    in ["PUT", %r{/packages/generic/(.+)$}]
      key = Regexp.last_match(1)
      return [403, '{"message":"Duplicate package is not allowed"}'] if refuse_duplicates && @packages.key?(key)

      @packages[key] = body
      [201, '{"message":"201 Created"}']
    in ["GET", %r{/packages/generic/(.+)$}]
      @packages.key?(Regexp.last_match(1)) ? [200, @packages[Regexp.last_match(1)]] : [404, "{}"]
    in ["GET", %r{/releases/([^/]+)$}]
      release = @releases[Regexp.last_match(1)]
      release ? [200, JSON.generate(release)] : [404, '{"message":"404 Not Found"}']
    in ["POST", %r{/releases$}]
      release = JSON.parse(body)
      @releases[release["tag_name"]] = release
      [201, JSON.generate(release)]
    in ["POST", %r{/releases/([^/]+)/assets/links$}]
      @releases[Regexp.last_match(1)]["assets"]["links"] << JSON.parse(body)
      [201, body]
    else
      [404, "{}"]
    end
  end
end

class GitlabReleaseTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/gitlab-release", __dir__)

  def setup
    @gitlab = FakeGitlab.new
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, "sbom"))
    FileUtils.mkdir_p(File.join(@dir, "tmp/junit"))
    File.write(File.join(@dir, "sbom/demo_atom-1.2.3.cdx.json"), '{"bomFormat":"CycloneDX"}')
    File.write(File.join(@dir, "sbom/demo_atom-1.2.3.cdx.json.sha256"), "abc  demo_atom-1.2.3.cdx.json\n")
    File.write(File.join(@dir, "tmp/junit/TEST-all.xml"), "<testsuites/>")
  end

  def teardown
    @gitlab.stop
    FileUtils.remove_entry(@dir)
  end

  def run_script(*args, env: {})
    base = { "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "CI_COMMIT_SHA" => "deadbeef", "CI_PROJECT_URL" => "https://gitlab.example/demo",
             "ATOM_CI_GITLAB_TOKEN" => nil, "ATOM_CI_PUBLISH_DRY_RUN" => nil, "ATOM_CI_JUNIT_DIR" => nil,
             "ATOM_CI_RETRY_SLEEP" => "0" }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, *args, "--name", "demo_atom", "--version", "1.2.3", chdir: @dir)
    [out, status.exitstatus]
  end

  def test_store_uploads_the_sbom_its_sha256_and_the_junit_report
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_equal %w[sbom/1.2.3/demo_atom-1.2.3.cdx.json sbom/1.2.3/demo_atom-1.2.3.cdx.json.sha256
                    test-reports/1.2.3/demo_atom-1.2.3-TEST-all.xml], @gitlab.packages.keys.sort
    assert_equal "<testsuites/>", @gitlab.packages["test-reports/1.2.3/demo_atom-1.2.3-TEST-all.xml"]
    assert(@gitlab.requests.all? { |r| r[:headers]["job-token"] == "job-secret" && !r[:headers].key?("private-token") })
    refute_includes out, "job-secret"
  end

  def add_security_reports
    FileUtils.mkdir_p(File.join(@dir, "security-reports"))
    File.write(File.join(@dir, "security-reports/brakeman.json"), '{"warnings":[]}')
    File.write(File.join(@dir, "security-reports/bundler-audit.json"), '{"results":[]}')
  end

  def test_store_uploads_the_security_reports_to_their_own_package
    add_security_reports
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_equal '{"results":[]}', @gitlab.packages["security-reports/1.2.3/demo_atom-1.2.3-bundler-audit.json"]
    assert_equal 5, @gitlab.packages.size
  end

  def test_a_refused_security_report_upload_fails_the_store
    add_security_reports
    run_script("store")
    @gitlab.refuse_duplicates = true
    File.write(File.join(@dir, "security-reports/brakeman.json"), '{"warnings":["changed"]}')
    out, code = run_script("store")

    assert_equal 1, code, out
    assert_match(/demo_atom-1\.2\.3-brakeman\.json refused/, out)
  end

  def test_release_links_the_security_reports
    add_security_reports
    out, code = run_script("release")

    assert_equal 0, code, out
    link = @gitlab.releases.fetch("1.2.3").dig("assets", "links").find { |l| l["name"] == "demo_atom-1.2.3-brakeman.json" }
    assert_equal "#{@gitlab.url}/projects/42/packages/generic/security-reports/1.2.3/demo_atom-1.2.3-brakeman.json", link["url"]
  end

  def test_security_reports_from_another_dir
    FileUtils.mkdir_p(File.join(@dir, "elsewhere"))
    File.write(File.join(@dir, "elsewhere/licences.txt"), "Licence gate: blocking")
    out, code = run_script("store", "--security-dir", "elsewhere")

    assert_equal 0, code, out
    assert @gitlab.packages.key?("security-reports/1.2.3/demo_atom-1.2.3-licences.txt")
  end

  # An Installation's Release (private ticket 7589): every report with its own .sha256, which names the
  # report as stored, next to it in its package and linked from the Release.
  def test_report_checksums_store_and_link_a_sha256_per_report
    add_security_reports
    %w[store release].each do |command|
      out, code = run_script(command, "--report-checksums")
      assert_equal 0, code, out
    end

    junit = "test-reports/1.2.3/demo_atom-1.2.3-TEST-all.xml"
    assert_equal "#{Digest::SHA256.hexdigest('<testsuites/>')}  demo_atom-1.2.3-TEST-all.xml\n", @gitlab.packages["#{junit}.sha256"]
    assert_equal "#{Digest::SHA256.hexdigest('{"results":[]}')}  demo_atom-1.2.3-bundler-audit.json\n",
                 @gitlab.packages["security-reports/1.2.3/demo_atom-1.2.3-bundler-audit.json.sha256"]
    assert_equal 2 + 3 * 2, @gitlab.packages.size, "the SBOM's own .sha256 is not doubled"
    links = @gitlab.releases.fetch("1.2.3").dig("assets", "links").map { |l| l["name"] }
    assert_includes links, "demo_atom-1.2.3-brakeman.json.sha256"
    assert_includes links, "demo_atom-1.2.3-TEST-all.xml.sha256"
  end

  def test_without_report_checksums_no_report_gets_a_sha256
    add_security_reports
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_empty @gitlab.packages.keys.grep(/-(TEST-all\.xml|\w+\.json)\.sha256\z/)
  end

  # A host app's image SBOM, written by thecore_devcontainer's docker-build.sh (its #26) next to the
  # gem SBOM: its .sha256 names it, so it keeps its own name in the package.
  def add_image_sbom(sha256: true)
    File.write(File.join(@dir, "sbom/image-backend-1.2.3.cdx.json"), '{"bomFormat":"CycloneDX","specVersion":"1.7"}')
    File.write(File.join(@dir, "sbom/image-backend-1.2.3.cdx.json.sha256"), "def  image-backend-1.2.3.cdx.json\n") if sha256
  end

  def test_store_uploads_an_image_sbom_and_its_sha256_to_the_sbom_package_under_their_own_names
    add_image_sbom
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_equal %w[sbom/1.2.3/demo_atom-1.2.3.cdx.json sbom/1.2.3/demo_atom-1.2.3.cdx.json.sha256
                    sbom/1.2.3/image-backend-1.2.3.cdx.json sbom/1.2.3/image-backend-1.2.3.cdx.json.sha256],
                 @gitlab.packages.keys.grep(%r{\Asbom/}).sort
    assert_equal "def  image-backend-1.2.3.cdx.json\n", @gitlab.packages["sbom/1.2.3/image-backend-1.2.3.cdx.json.sha256"]
  end

  def test_release_links_the_image_sbom
    add_image_sbom
    out, code = run_script("release")

    assert_equal 0, code, out
    links = @gitlab.releases.fetch("1.2.3").dig("assets", "links")
    link = links.find { |l| l["name"] == "image-backend-1.2.3.cdx.json" }
    assert_equal "#{@gitlab.url}/projects/42/packages/generic/sbom/1.2.3/image-backend-1.2.3.cdx.json", link["url"]
    assert(links.any? { |l| l["name"] == "image-backend-1.2.3.cdx.json.sha256" })
  end

  def test_store_fails_when_an_image_sbom_has_no_sha256
    add_image_sbom(sha256: false)
    out, code = run_script("store")

    assert_equal 1, code, out
    assert_match(/image-backend-1.2.3.cdx.json.sha256 is missing/, out)
    assert_empty @gitlab.packages
  end

  def test_store_without_a_junit_report_stores_the_sbom_only
    FileUtils.rm_rf(File.join(@dir, "tmp/junit"))
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_equal 2, @gitlab.packages.size
  end

  def test_store_fails_without_the_sbom
    File.delete(File.join(@dir, "sbom/demo_atom-1.2.3.cdx.json.sha256"))
    out, code = run_script("store")

    assert_equal 1, code, out
    assert_match(/missing/, out)
    assert_empty @gitlab.packages
  end

  def test_store_rerun_does_not_upload_files_already_stored
    run_script("store")
    @gitlab.refuse_duplicates = true
    out, code = run_script("store")

    assert_equal 0, code, out
    assert_equal 3, out.scan("Already stored").size
    assert_equal 3, @gitlab.requests.count { |r| r[:method] == "PUT" }
  end

  def test_store_rerun_fails_when_a_refused_duplicate_differs
    run_script("store")
    @gitlab.refuse_duplicates = true
    File.write(File.join(@dir, "tmp/junit/TEST-all.xml"), "<testsuites>changed</testsuites>")
    out, code = run_script("store")

    assert_equal 1, code, out
  end

  def test_release_creates_the_tagged_release_with_a_link_per_file
    out, code = run_script("release")

    assert_equal 0, code, out
    release = @gitlab.releases.fetch("1.2.3")
    assert_equal "deadbeef", release["ref"]
    links = release.dig("assets", "links")
    assert_equal %w[demo_atom-1.2.3-TEST-all.xml demo_atom-1.2.3.cdx.json demo_atom-1.2.3.cdx.json.sha256],
                 links.map { |l| l["name"] }.sort
    sbom = links.find { |l| l["name"] == "demo_atom-1.2.3.cdx.json" }
    assert_equal "#{@gitlab.url}/projects/42/packages/generic/sbom/1.2.3/demo_atom-1.2.3.cdx.json", sbom["url"]
    assert_equal "/demo_atom-1.2.3.cdx.json", sbom["direct_asset_path"]
    assert_match %r{https://gitlab.example/demo/-/releases/1.2.3}, out
  end

  # An Installation of an Installer (private ticket 7571): the SBOM keeps the product name and version, the
  # package and the Release are the Installation's tag.
  def test_a_tag_other_than_the_version_names_the_package_and_the_release
    File.write(File.join(@dir, "sbom/thecore-installer-initech-2.0.0.cdx.json"), '{"bomFormat":"CycloneDX"}')
    File.write(File.join(@dir, "sbom/thecore-installer-initech-2.0.0.cdx.json.sha256"), "abc  x\n")
    FileUtils.rm(Dir[File.join(@dir, "sbom/demo_atom-*")])
    base = { "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "CI_COMMIT_SHA" => "deadbeef", "ATOM_CI_GITLAB_TOKEN" => nil, "ATOM_CI_PUBLISH_DRY_RUN" => nil }
    %w[store release].each do |command|
      out, status = Open3.capture2e(base, SCRIPT, command, "--name", "thecore-installer-initech", "--version", "2.0.0",
                                    "--tag", "initech-v2.0.0", "--junit-dir", "none", "--security-dir", "none", chdir: @dir)
      assert status.success?, out
    end

    assert_equal %w[sbom/initech-v2.0.0/thecore-installer-initech-2.0.0.cdx.json
                    sbom/initech-v2.0.0/thecore-installer-initech-2.0.0.cdx.json.sha256], @gitlab.packages.keys.sort
    release = @gitlab.releases.fetch("initech-v2.0.0")
    assert_equal "initech-v2.0.0", release["name"]
    assert_equal "#{@gitlab.url}/projects/42/packages/generic/sbom/initech-v2.0.0/thecore-installer-initech-2.0.0.cdx.json",
                 release.dig("assets", "links").find { |l| l["name"].end_with?(".cdx.json") }["url"]
  end

  def test_release_rerun_adds_only_missing_links
    FileUtils.rm_rf(File.join(@dir, "tmp/junit"))
    run_script("release")
    FileUtils.mkdir_p(File.join(@dir, "tmp/junit"))
    File.write(File.join(@dir, "tmp/junit/TEST-all.xml"), "<testsuites/>")
    out, code = run_script("release")

    assert_equal 0, code, out
    assert_equal 3, @gitlab.releases["1.2.3"].dig("assets", "links").size
    assert_equal 1, @gitlab.requests.count { |r| r[:path].end_with?("/assets/links") }
    out, code = run_script("release")

    assert_equal 0, code, out
    assert_match(/0 asset links added/, out)
  end

  def test_dry_run_stores_in_dry_run_packages_and_creates_no_release
    env = { "ATOM_CI_PUBLISH_DRY_RUN" => "1" }
    add_security_reports
    run_script("store", env: env)
    out, code = run_script("release", env: env)

    assert_equal 0, code, out
    assert(@gitlab.packages.keys.all? { |k| k.start_with?("sbom-dry-run/", "test-reports-dry-run/", "security-reports-dry-run/") })
    assert_empty @gitlab.releases
  end

  def test_a_personal_token_goes_as_private_token
    out, code = run_script("store", env: { "ATOM_CI_GITLAB_TOKEN" => "pat-secret", "CI_JOB_TOKEN" => nil })

    assert_equal 0, code, out
    assert(@gitlab.requests.all? { |r| r[:headers]["private-token"] == "pat-secret" })
    refute_includes out, "pat-secret"
  end

  def test_unknown_command_is_a_usage_error
    _out, code = run_script("publish")

    assert_equal 2, code
  end
end
