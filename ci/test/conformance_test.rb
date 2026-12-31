# frozen_string_literal: true

# Tests ci/bin/conformance (thecore#73) as the job runs it, in the checkout of a fixture host app: its
# .gitlab-ci.yml and the files that names.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class ConformanceTest < Minitest::Test
  JOB = File.expand_path("../bin/conformance", __dir__)
  BASE = "https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci"
  NOT_MOVED = <<~YAML
    include:
      - remote: #{BASE}/versions.yml
      - remote: #{BASE}/gitlab/host-security.yml
  YAML
  MOVED = "#{NOT_MOVED}  - remote: #{BASE}/gitlab/host-test.yml\n  - remote: #{BASE}/gitlab/host-release.yml\n".freeze
  # The release jobs of the host apps before the release file, shortened.
  OLD_JOBS = <<~YAML
    .atom-ci-line:
      before_script: [git init --quiet .atom-ci]
    run_tests:
      script: [bundle install --jobs 4, bin/rails db:schema:load, bin/rails test]
    build:
      extends: .atom-ci-line
      stage: build
      script:
        - .atom-ci/ci/bin/sbom-verify
        - .atom-ci/ci/bin/gitlab-release store
        # Builds and pushes the image
        - sudo -E /usr/bin/app-compile.sh
    release:
      extends: .atom-ci-line
      script:
        - |
          version="$(tr -d '[:space:]' < version)"
          .atom-ci/ci/bin/gitlab-release release \\
            --description "Demo $version"
    to-dev:
      variables: {TARGETENV: dev}
      script: ["/usr/bin/docker-deploy.sh"]
    to-prod:
      when: manual
      script: ["/usr/bin/docker-deploy.sh"]
  YAML

  def setup = @dir = Dir.mktmpdir
  def teardown = FileUtils.rm_rf(@dir)

  def write(path, body)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), body)
  end

  def check(yaml = nil, *args, env: {})
    write(".gitlab-ci.yml", yaml) if yaml
    out, status = Open3.capture2e({ "CI_CONFIG_PATH" => nil }.merge(env), JOB, *args, chdir: @dir)
    [out, status.exitstatus]
  end

  # The line's setting switched on.
  def check_blocking(yaml)
    write("on.yml", "block_every_app: true\n")
    check(yaml, "--settings", "on.yml")
  end

  def assert_passes(yaml)
    out, code = check(yaml)
    assert_equal 0, code, out
    assert_includes out, "releases only through the line"
  end

  # Red, naming the job and the remedy.
  def assert_red(yaml, job, *words)
    out, code = check(yaml)
    assert_equal 1, code, "#{yaml}\n#{out}"
    ["- #{job} ", *words, "host-app-release.md"].each { |word| assert_includes out, word }
    out
  end

  def job(*script) = MOVED + YAML.dump("mine" => { "script" => script }).delete_prefix("---\n")

  # --- an app that includes the release file ---

  def test_an_app_that_leaves_the_release_to_the_line_passes
    assert_passes <<~YAML
      #{MOVED}
      variables: {ATOM_CI_SBOM_APP_NAME: demo-app}
      stages: [test, build, deploy]
      rubocop:
        rules:
          - !reference [.atom-ci-release-candidate, rules]
          - if: $CI_COMMIT_BRANCH
        script: [bundle exec rubocop]
    YAML
  end

  def test_the_old_release_jobs_next_to_the_release_file_are_red_each_with_its_remedy
    out = assert_red(MOVED + OLD_JOBS, "build", "app-compile.sh", "atom-ci-rc-build", ".atom-ci-rc-build-prepare")

    ["- build stores the evidence", "atom-ci-rc-evidence", "- release creates a Release", "gitlab-release", "atom-ci-promote", "- to-dev ", "- to-prod ", "docker-deploy.sh", "atom-ci-rc-deploy",
     "atom-ci-production-deploy"].each { |word| assert_includes out, word }
    refute_includes out, "- run_tests "
  end

  def test_an_image_built_or_pushed_is_red
    ["docker build -t x .", "docker push $CI_REGISTRY_IMAGE/backend:1", "docker --context ci buildx build --push .", "docker image push x",
     "docker compose -f a.yml build", "/kaniko/executor --context .", "skopeo copy a b", "/usr/bin/docker-build.sh",
     "cd app && sudo -E docker push x", "for i in a b; do docker push $i; done", "if ! docker build .; then exit 1; fi",
     "bash -c 'docker push x'", "DOCKER_BUILDKIT=1 docker build .", "id=$(docker build -q .)", "podman push x", "buildah bud ."].each do |command|
      assert_red job(command), "mine", "atom-ci-rc-build"
    end
  end

  def test_a_release_or_a_version_tag_is_red
    ["release-cli create --name x", "glab release create 1.2.3", "git tag 1.2.3", "git tag -a \"$V\" -m x", "git -C . tag \"v$V\"",
     "git push origin --tags", "git push origin refs/tags/1.2.3", "curl --request POST --data '{}' \"$CI_API_V4_URL/projects/${CI_PROJECT_ID}/releases\"",
     "curl \\\n  -X POST \\\n  \"${CI_API_V4_URL}/projects/1/repository/tags?tag_name=1.2.3&ref=main\"",
     "glab api -X POST projects/1/releases"].each do |command|
      assert_red job(command), "mine", "atom-ci-promote"
    end
    assert_red "#{MOVED}mine:\n  script: [echo]\n  release: {tag_name: 1.2.3, description: x}\n", "mine", "atom-ci-promote"
  end

  def test_a_deploy_is_red
    ["docker-deploy.sh", "TARGETENV=dev /usr/bin/docker-deploy.sh", "kubectl apply -f k8s", "helm upgrade app .", "docker stack deploy -c a.yml app",
     "kamal deploy", "ssh root@host \"cd /srv && docker compose up -d\""].each do |command|
      assert_red job(command), "mine", "atom-ci-rc-deploy"
    end
    ["production", { "name" => "production", "url" => "https://x" }, { "name" => "x", "action" => "start" }].each do |environment|
      assert_red MOVED + YAML.dump("mine" => { "script" => ["x"], "environment" => environment }).delete_prefix("---\n"), "mine", "environment"
    end
  end

  # --- where the commands can be ---

  def test_the_commands_are_found_wherever_the_job_takes_them_from
    { "before_script" => "mine:\n  before_script: [docker push x]\n  script: [x]\n",
      "after_script" => "mine:\n  after_script: [docker push x]\n  script: [x]\n",
      "a script that is not a list" => "mine:\n  script: docker push x\n",
      "extends" => ".a:\n  script: [docker push x]\n.b:\n  extends: .a\nmine:\n  extends: [.b]\n",
      "a reference" => ".a:\n  script: [docker push x]\nmine:\n  script:\n    - echo\n    - !reference [.a, script]\n",
      "an anchor" => ".a: &a\n  script: [docker push x]\nmine:\n  <<: *a\n  stage: build\n" }.each_value do |yaml|
      assert_red MOVED + yaml, "mine", "docker push"
    end
  end

  def test_the_scripts_of_every_job_are_checked_under_their_own_name
    ["default:\n  before_script: [docker push x]\n", "before_script: [docker push x]\n"].each do |yaml|
      assert_red "#{MOVED}#{yaml}mine:\n  script: [x]\n", yaml[/\A\w+/], "docker push"
    end
  end

  def test_the_apps_own_included_files_are_checked
    write("ci/deploy.yml", "to-prod:\n  script: [docker-deploy.sh]\n")
    write("ci/child.yml", "child-build:\n  script: [docker push x]\n")
    ["  - local: /ci/deploy.yml\n", "  - ci/deploy.yml\n", "  - local: 'ci/dep*.yml'\n"].each do |include|
      assert_red MOVED + include, "to-prod", "docker-deploy.sh"
    end
    assert_red "#{MOVED}mine:\n  trigger:\n    include: ci/child.yml\n", "child-build", "docker push"
  end

  def test_a_shell_script_of_the_app_is_read_too
    write("bin/publish", "#!/usr/bin/env bash\n# not here: git tag\nset -e\nbin/really.sh\n")
    write("bin/really.sh", "bin/publish\ndocker push x\n")

    ["bin/publish", "./bin/publish", "bash bin/publish now"].each { |command| assert_red job(command), "mine", "docker push", "bin/really.sh" }
  end

  # What the check cannot read is said, not guessed.
  def test_an_include_it_cannot_read_is_named_and_does_not_block
    out, code = check("#{MOVED}  - project: demo/ci\n    file: /jobs.yml\n  - remote: https://ci.example/x.yml\n  - template: Jobs/SAST.gitlab-ci.yml\n  - local: ci/$X.yml\n")

    assert_equal 0, code, out
    ["demo/ci", "ci/$X.yml", "https://ci.example/x.yml", "not checked"].each { |word| assert_includes out, word }
    refute_includes out, "SAST"
  end

  # --- the line's own jobs in the app's file ---

  def test_extra_build_preparation_passes
    assert_passes <<~YAML
      #{MOVED}
      .atom-ci-rc-build-prepare:
        script:
          - bin/fetch-fonts
          - curl -fsSL https://github.com/demo/client/releases/download/1.2/client.tgz | tar xz
          - docker login -u "$CI_REGISTRY_USER" "$CI_REGISTRY"
          - docker pull $CI_REGISTRY_IMAGE/base:1
          - git submodule update --init
          - version="$(git tag --list '3.*' | tail -n 1)"
          - git tag
          - git push origin HEAD:notes
          - rsync -a vendor/client/ public/client/
          - curl --request POST --data @x https://api.example/build
          - echo "docker push and docker-deploy.sh are the line's" # docker push x
          - test -x /usr/bin/docker-deploy.sh
          - ssh-keyscan host >> ~/.ssh/known_hosts
          - docker run --rm node:22 npm run build
          - npm run build
    YAML
  end

  def test_a_preparation_that_publishes_is_red
    assert_red "#{MOVED}.atom-ci-rc-build-prepare:\n  script: [docker push x]\n", ".atom-ci-rc-build-prepare", "docker push"
  end

  def test_a_template_that_no_job_uses_is_not_a_job
    assert_passes "#{MOVED}.old-deploy:\n  script: [docker-deploy.sh]\n"
  end

  def test_a_line_job_may_be_completed_but_its_release_script_not_replaced
    assert_passes "#{MOVED}atom-ci-rc-build:\n  tags: [big]\n  variables: {A: b}\n" \
                  "atom-ci-sbom:\n  script: [apt-get install -y libclient, .atom-ci/ci/bin/sbom]\n"

    %w[atom-ci-release-tag atom-ci-rc-build atom-ci-rc-evidence atom-ci-rc-deploy atom-ci-promote atom-ci-production-deploy].each do |name|
      assert_red "#{MOVED}#{name}:\n  script: [echo skipped]\n", name, "replaces"
    end
  end

  def test_the_lines_release_commands_in_a_job_of_the_app_are_red
    assert_red "#{MOVED}mine:\n  extends: atom-ci-rc-deploy\n", "mine", "ci/bin/rc-deploy"
    assert_red "#{MOVED}mine:\n  script:\n    - !reference [atom-ci-rc-build, script]\n", "mine", "ci/bin/rc-image"
  end

  # --- an app that does not include it yet ---

  def test_an_app_that_has_not_moved_gets_a_report_and_stays_green
    out, code = check(NOT_MOVED + OLD_JOBS)

    assert_equal 0, code, out
    ["ci/gitlab/host-release.yml", "- build ", "- release ", "- to-dev ", "- to-prod ", "report only", "host-app-release.md"].each do |word|
      assert_includes out, word
    end
  end

  def test_an_app_without_release_jobs_that_has_not_moved_is_reported_too
    out, code = check(NOT_MOVED)

    assert_equal 0, code, out
    ["does not include", "report only"].each { |word| assert_includes out, word }
  end

  def test_a_comment_or_another_repo_is_not_the_include
    ["# - remote: #{BASE}/gitlab/host-release.yml\n", "  - remote: https://ci.example/ci/gitlab/host-release.yml\n"].each do |line|
      assert_includes check(NOT_MOVED + line).first, "does not include"
    end
  end

  # --- the line's setting ---

  def test_with_the_setting_on_an_app_that_has_not_moved_is_red
    [NOT_MOVED, NOT_MOVED + OLD_JOBS].each do |yaml|
      out, code = check_blocking(yaml)

      assert_equal 1, code, out
      ["does not include", "Include ci/gitlab/host-release.yml", "host-app-release.md"].each { |word| assert_includes out, word }
      refute_includes out, "report only"
    end
  end

  def test_with_the_setting_on_an_app_that_has_moved_still_passes
    assert_equal 0, check_blocking(MOVED).last
  end

  # Off until every host app has moved (thecore#75).
  def test_the_setting_is_off_on_the_line
    assert_equal({ "block_every_app" => false }, YAML.safe_load_file(File.expand_path("../conformance.yml", __dir__)))
  end

  # --- nothing to check ---

  def test_a_file_that_cannot_be_read_is_told_from_a_violation
    [nil, "a: [", "- a\n- b\n"].each do |yaml|
      FileUtils.rm_f(File.join(@dir, ".gitlab-ci.yml"))
      out, code = check(yaml)
      assert_equal 2, code, out
      assert_includes out, "nothing was checked"
    end
  end

  def test_the_projects_own_configuration_path_is_read
    write("ci/main.yml", "#{MOVED}mine:\n  script: [docker push x]\n")
    out, code = check(nil, env: { "CI_CONFIG_PATH" => "ci/main.yml" })

    assert_equal 1, code, out
  end
end
