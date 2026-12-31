# frozen_string_literal: true

# Promotion of a host app's tested release candidate to stable (thecore#71), the manual job of
# ci/gitlab/host-release.yml in the candidate's pipeline:
#
#   ruby promote.rb   (no arguments)
#
# X.Y.Z-rc.N becomes X.Y.Z in three steps, in this order:
#
#   1. image      <CI_REGISTRY_IMAGE>/backend:X.Y.Z is the candidate's manifest, same digest, no rebuild;
#   2. evidence   the files of the packages `sbom`, `test-reports` and `security-reports` are copied from
#                 version X.Y.Z-rc.N to X.Y.Z. A name with the candidate's tag in it gets the stable
#                 version instead, and a .sha256 that names it;
#   3. release    the tag X.Y.Z and its GitLab Release, in one call: a Release means that all the rest is
#                 in place. It records the candidate, the digest, the ticket and who started the job.
#
# Everything is checked before the first step, so a refusal changes nothing: the candidate's image must be
# the one whose digest its SBOM recorded at the build. Safe to run again: a step
# already done with the same content is skipped, other content stops the job, and after a finished
# promotion nothing changes.
#
# Environment: CI_COMMIT_TAG, CI_COMMIT_SHA, CI_PIPELINE_ID, GITLAB_USER_LOGIN; TICKET, the ticket with
# the testers' OK, given when the job is started (never looked up); ATOM_CI_PROMOTION_TOKEN, a group
# token with the Maintainer role and the api scope, for every GitLab call; CI_PROJECT_URL; that of
# gitlab_api.rb (but its tokens) and registry_api.rb. Tokens are never printed.
#
# Exit 0 promoted (now or before), 1 refused or stopped, 2 not a release candidate.
require "digest"
require "json"
require "openssl"
require_relative "gitlab_api"
require_relative "rc_image"
require_relative "rc_tag"
require_relative "registry_api"

class Promote
  Failure = GitlabApi::Failure

  # Not promoted, for a reason that starting again does not change: what is wrong and how to fix it.
  class Refusal < StandardError
    def initialize(*reasons) = super(reasons.map { |wrong, remedy| "- #{wrong}\n  #{remedy}" }.join("\n\n"))
  end

  IMAGE = RcImage::IMAGE
  PACKAGES = %w[sbom test-reports security-reports].freeze
  Evidence = Struct.new(:package, :name, :body)
  IMAGE_SBOM = ->(version) { "image-#{IMAGE}-#{version}.cdx.json" }

  def initialize(tag:, sha:, ticket:, env: ENV.to_h)
    @tag = tag
    @version = tag[RC_TAG, 1]
    @sha = sha
    @ticket = ticket.split.join(" ")
    @env = env
    @api = GitlabApi.new(env.merge("ATOM_CI_GITLAB_TOKEN" => env.fetch("ATOM_CI_PROMOTION_TOKEN")))
    @registry = RegistryApi.new(env)
  end

  def run
    @tags = @api.list("/repository/tags").to_h { |tag| [tag["name"], tag.dig("commit", "id")] }
    return puts("#{@tag} is already promoted to #{@version}: nothing to do.") if promoted?

    refuse_without_ticket
    refuse_not_ready
    digest = candidate_digest
    files = evidence
    refuse_untested(digest, files)
    compare_with_stable(digest, files)
    publish_image(digest)
    store(files)
    create_release(digest, files)
    puts "", "#{@version} is released: #{@env['CI_PROJECT_URL']}/-/releases/#{@version}"
  end

  private

  def refuse_without_ticket
    return unless @ticket.empty?

    raise Refusal, ["no ticket was given: a promotion records the ticket that holds the testers' OK for #{@tag}.",
                    "Open this job's page, choose \"Retry job with modified values\", add the variable TICKET with the ticket's " \
                    "reference (for example #123) and run it."]
  end

  # A Release is the last thing a promotion makes, so with one there is nothing left to do.
  def promoted?
    response = @api.request(Net::HTTP::Get, "#{@api.project_url}/releases/#{@version}")
    return false if response.is_a?(Net::HTTPNotFound)

    record = JSON.parse(@api.check(response, "Reading the Release #{@version}").body)["description"].to_s
    unless record[/^- Release candidate: `(.+)`$/, 1] == @tag
      raise Refusal, ["#{@version} is already released, and not from #{@tag}: a released version never changes.", next_version]
    end

    released = record[/^- Image digest: `(.+)`$/, 1]
    found = @registry.digest(IMAGE, @version)
    unless found == released
      raise Refusal, ["#{@version} was released with the image #{released}, and the registry now has #{found || 'none'} under that version.",
                      "Find out who changed it. This job overwrites nothing. To give customers a good image: #{next_version}"]
    end
    true
  end

  def refuse_not_ready
    reasons = [not_green, not_the_highest, not_higher_than_stable, tagged_elsewhere].compact
    raise Refusal.new(*reasons) if reasons.any?
  end

  # Every job that may not fail, the test deploy among them; this one may, as every optional manual job.
  def not_green
    red = %w[jobs trigger_jobs].flat_map { |kind| @api.list("/pipelines/#{@env.fetch('CI_PIPELINE_ID')}/#{kind}") }
                               .reject { |job| job["allow_failure"] || job["status"] == "success" }
    return if red.empty?

    ["not every blocking job of this pipeline is green: #{red.map { |job| "#{job['name']} (#{job['status']})" }.join(', ')}.",
     "Wait for it or retry it, then start this job again. If it needs a change in the code, create the next candidate."]
  end

  def not_the_highest
    if @tags.fetch(@tag, @sha) != @sha
      return ["the tag #{@tag} is now on commit #{@tags[@tag]}, and this pipeline is of #{@sha}: a candidate never changes.",
              "Create the next candidate of #{@version}."]
    end

    highest = @tags.keys.select { |name| name[RC_TAG, 1] == @version }.max_by { |name| name[/\d+\z/].to_i }
    return if highest == @tag
    return ["the tag #{@tag} was deleted: it is not a candidate any more.", "Create the next candidate of #{@version}."] unless @tags.key?(@tag)

    ["#{@tag} is superseded by #{highest}.", "Have the testers accept #{highest}, and promote it from its own pipeline."]
  end

  def not_higher_than_stable
    last = @tags.keys.select { |name| name.match?(STABLE_TAG) && name != @version }.max_by { |name| Gem::Version.new(name) }
    return if last.nil? || Gem::Version.new(@version) > Gem::Version.new(last)

    ["#{@version} is not higher than the last stable version, #{last}.", next_version]
  end

  # On this commit the tag may be the one of an interrupted promotion, whose Release is still missing.
  def tagged_elsewhere
    return if [nil, @sha].include?(@tags[@version])

    ["the tag #{@version} is on commit #{@tags[@version]}, not on #{@sha} as #{@tag}: it was made by hand.",
     "Delete the tag #{@version} (in GitLab: Code > Tags), then start this job again."]
  end

  def candidate_digest
    @registry.digest(IMAGE, @tag) or
      raise Refusal, ["the registry has no image #{IMAGE}:#{@tag}.", "Create the next candidate of #{@version}: its pipeline builds the image."]
  end

  # Trivy wrote the digest of the image it read in the candidate's SBOM, right after the build. The
  # candidate's tag in the registry could have been pushed again since.
  def refuse_untested(digest, files)
    properties = JSON.parse(files.find { |file| file.name == IMAGE_SBOM[@version] }.body).dig("metadata", "component", "properties").to_a
    built = properties.select { |property| property["name"] == "aquasecurity:trivy:RepoDigest" }.map { |property| property["value"][/sha256:\h+\z/] }
    return if built.include?(digest)

    not_tested(digest, built.join(", "))
  rescue JSON::ParserError
    not_tested(digest, "")
  end

  def not_tested(digest, built)
    raise Refusal, ["#{IMAGE}:#{@tag} is not the image that was tested: the registry has #{digest}, the evidence stored after the " \
                    "build says #{built.empty? ? 'no digest' : built}.",
                    "Find out who pushed it again. Then create the next candidate of #{@version}, and have it tested."]
  end

  # Before the first step, so that a conflict leaves nothing behind; what is there already is not done again.
  def compare_with_stable(digest, files)
    @stable_digest = @registry.digest(IMAGE, @version)
    unless [nil, digest].include?(@stable_digest)
      raise Refusal, ["the image #{IMAGE}:#{@version} already exists with another digest, and is not overwritten:\n" \
                      "    #{@version}: #{@stable_digest}\n    #{@tag}: #{digest}", next_version]
    end

    stored, @missing = files.partition { |file| (body = @api.package_file(file.package, @version, file.name)) && unchanged?(file, body) }
    puts "Already stored under #{@version}: #{stored.size} of #{files.size} files" if stored.any?
  end

  def unchanged?(file, body)
    return true if body == file.body.b

    raise Refusal, ["#{file.name} is already in the package #{file.package} #{@version} with other content, and is not overwritten.", next_version]
  end

  def next_version = "Merge a new version into #{RELEASE_BRANCH}, and tag, test and promote a candidate of that one."

  # The files of the stable version, made from the candidate's.
  def evidence
    files = PACKAGES.flat_map do |package|
      names = stored_names(package)
      renamed, same = names.partition { |name| name.include?(@tag) }
      # The .sha256 of a renamed file names it, so it is written again.
      renamed.reject! { |name| name.end_with?(".sha256") && names.include?(name.delete_suffix(".sha256")) }
      same.map { |name| Evidence.new(package, name, read(package, name)) } + renamed.flat_map { |name| rename(package, name) }
    end
    return files if files.any? { |file| file.name == IMAGE_SBOM[@version] }

    raise Refusal, ["the package `sbom` #{@tag} has no #{IMAGE_SBOM[@tag]}, the image's SBOM: the evidence is not complete.",
                    "Create the next candidate of #{@version}: its pipeline stores its own evidence."]
  end

  def rename(package, name)
    file = Evidence.new(package, name.gsub(@tag, @version), read(package, name))
    [file, Evidence.new(package, "#{file.name}.sha256", "#{Digest::SHA256.hexdigest(file.body)}  #{file.name}\n")]
  end

  def stored_names(package)
    @api.list("/packages?package_type=generic&package_name=#{package}&package_version=#{@tag}")
        .select { |found| found.values_at("name", "version") == [package, @tag] } # GitLab's search is fuzzy.
        .flat_map { |found| @api.list("/packages/#{found['id']}/package_files").map { |file| file["file_name"] } }.uniq
  end

  def read(package, name)
    @api.package_file(package, @tag, name) or raise Failure, "#{name} is listed in package #{package} #{@tag}, but GitLab does not give it."
  end

  def publish_image(digest)
    if @stable_digest.nil?
      @registry.add_tag(IMAGE, digest, @version)
      found = @registry.digest(IMAGE, @version)
      raise Failure, "#{IMAGE}:#{@version} was published, but the registry says #{found || 'nothing'} and not #{digest}." unless found == digest
    end
    puts "1. Image: #{IMAGE}:#{@version} is #{IMAGE}:#{@tag}, #{digest}"
  end

  def store(files)
    @missing.each { |file| @api.store_package_file(file.package, @version, file.name, file.body) }
    puts "2. Evidence: #{files.size} files under #{@version}"
  end

  def create_release(digest, files)
    links = files.map do |file|
      { "name" => file.name, "url" => @api.package_url(file.package, @version, file.name),
        "direct_asset_path" => "/#{file.name}", "link_type" => "other" }
    end
    payload = { "tag_name" => @version, "ref" => @sha, "name" => @version, "description" => description(digest), "assets" => { "links" => links } }
    response = @api.request(Net::HTTP::Post, "#{@api.project_url}/releases", JSON.generate(payload), { "Content-Type" => "application/json" })
    # 409: GitLab made it at a try whose answer was lost.
    @api.check(response, "Creating the tag and the Release #{@version}") unless response.is_a?(Net::HTTPConflict) && promoted?
    puts "3. Tag and Release: #{@version}"
  end

  # promoted? reads the first two lines again: one line each, before the ticket's free text.
  def description(digest)
    <<~MARKDOWN
      Promoted from the release candidate the testers accepted, with the same image.

      - Release candidate: `#{@tag}`
      - Image digest: `#{digest}`
      - Promoted by: `#{@env.fetch('GITLAB_USER_LOGIN')}`
      - Ticket with the testers' OK: #{@ticket}
    MARKDOWN
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  tag = ENV.fetch("CI_COMMIT_TAG", "")
  unless tag.match?(RC_TAG) && ARGV.empty?
    warn "usage: promote (no arguments: it promotes CI_COMMIT_TAG, a release candidate X.Y.Z-rc.N; got '#{tag}')"
    exit 2
  end
  token_help = <<~TEXT
    The promotion token is a group access token with the role Maintainer and the scope api, never a person's, in the
    group's CI/CD variable ATOM_CI_PROMOTION_TOKEN, masked and protected. A protected variable reaches this job only when
    the tags *-rc.* are protected.
  TEXT
  again = "Then start this job again: it goes on from where it stopped."
  guide = "Guide: #{RELEASE_GUIDE}"
  begin
    token = ENV.fetch("ATOM_CI_PROMOTION_TOKEN", "").strip
    if token.empty?
      warn "#{tag} is not promoted: ATOM_CI_PROMOTION_TOKEN is not set.", token_help, "Ask an Owner of the group to set it. #{again}", guide
      exit 1
    end
    Promote.new(tag: tag, sha: ENV.fetch("CI_COMMIT_SHA"), ticket: ENV.fetch("TICKET", ""),
                env: ENV.to_h.merge("ATOM_CI_PROMOTION_TOKEN" => token)).run
  rescue Promote::Refusal => e
    warn "#{tag} is not promoted:", "", e.message, "", guide
    exit 1
  rescue GitlabApi::Denied => e
    warn "#{tag} is not promoted: GitLab refused the promotion token. #{e.message}", token_help,
         "It may have expired or been revoked, or have a lower role: ask an Owner of the group to renew it. #{again}", guide
    exit 1
  rescue KeyError => e # A CI variable that is not set, named in the message.
    warn "#{tag} is not promoted: #{e.message}"
    exit 1
  rescue GitlabApi::Failure, GitlabApi::Retryable, RegistryApi::Failure, SystemCallError, IOError, Timeout::Error, SocketError,
         OpenSSL::SSL::SSLError, JSON::ParserError => e
    warn "The promotion of #{tag} stopped: #{e.message}", "When GitLab and its registry answer, start this job again: it goes on from where it stopped.", guide
    exit 1
  end
end
