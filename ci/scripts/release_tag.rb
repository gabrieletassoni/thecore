# frozen_string_literal: true

# Validation of a host app's release candidate (thecore#69), the first job of its tag's pipeline:
#
#   ruby release_tag.rb   (in the host app's checkout; no arguments, the tag is CI_COMMIT_TAG)
#
# The tag is accepted when it is exactly X.Y.Z-rc.N (rc_tag.rb), its commit is on release/3, the
# version file (ATOM_CI_SBOM_APP_VERSION_FILE, default `version`) says X.Y.Z and no tag X.Y.Z exists.
# Otherwise every reason is printed with its remedy, and the page of the Workspace guide.
#
# GitLab: CI_COMMIT_TAG, CI_COMMIT_SHA and the environment of gitlab_api.rb. The job token can read
# what it asks: a commit's refs from GitLab 19.4, a single tag from 18.8.
#
# Exit 0 accepted, 1 refused or not checked (GitLab did not answer), 2 usage error.
require "json"
require "openssl"
require_relative "gitlab_api"
require_relative "rc_tag"

class ReleaseTag
  RELEASE_BRANCH = "release/3"
  GUIDE = "https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/host-app-release.md"

  attr_reader :tag, :version

  def initialize(tag:, sha:, api:, version_file:)
    @tag = tag
    @sha = sha
    @api = api
    @version_file = version_file
    @version = tag[RC_TAG, 1]
  end

  # [what is wrong, how to fix it] for each reason to refuse the tag.
  def refusals
    return [malformed] unless version

    [off_branch, other_version, already_stable].compact
  end

  private

  def file_version
    @file_version ||= File.exist?(@version_file) ? File.read(@version_file).strip : ""
  end

  def malformed
    example = file_version.match?(/\A\d+\.\d+\.\d+\z/) ? file_version : tag[/\d+\.\d+\.\d+/] || "3.4.0"
    ["`#{tag}` is not a release candidate tag: it must be X.Y.Z-rc.N, N from 1, for example #{example}-rc.1.",
     "Create the tag again in that form."]
  end

  def off_branch
    return if branches.include?(RELEASE_BRANCH)

    ["commit #{@sha} is not on #{RELEASE_BRANCH}.",
     "Merge it into #{RELEASE_BRANCH}, wait for that pipeline to be green, then create the tag on #{RELEASE_BRANCH}."]
  end

  def other_version
    if file_version.empty?
      return ["there is no version in the file `#{@version_file}`.",
              "Merge the version X.Y.Z of this release into #{RELEASE_BRANCH}, in that file, then create the tag."]
    end
    return if file_version == version

    ["the version file says #{file_version}, the tag #{version}.",
     "To release #{file_version}, tag it #{file_version}-rc.N. To release #{version}, first merge #{version} in " \
     "the file `#{@version_file}` into #{RELEASE_BRANCH}."]
  end

  def already_stable
    response = get("/repository/tags/#{URI.encode_www_form_component(version)}", accept_missing: true)
    return if response.is_a?(Net::HTTPNotFound)

    ["#{version} is already a stable release, and a released version never changes.",
     "Merge a new version into #{RELEASE_BRANCH}, in the file `#{@version_file}`, and tag the candidate of that one."]
  end

  def branches
    names = []
    page = "1"
    until page.to_s.empty?
      response = get("/repository/commits/#{@sha}/refs?type=branch&per_page=100&page=#{page}")
      names += JSON.parse(response.body).map { |ref| ref["name"] }
      page = response["X-Next-Page"]
    end
    names
  end

  def get(path, accept_missing: false)
    response = @api.request(Net::HTTP::Get, "#{@api.project_url}#{path}")
    return response if response.is_a?(Net::HTTPSuccess) || (accept_missing && response.is_a?(Net::HTTPNotFound))

    raise GitlabApi::Failure, "GET #{path}: HTTP #{response.code} #{response.body.to_s[0, 300]}"
  end
end

if $PROGRAM_NAME == __FILE__
  tag = ENV.fetch("CI_COMMIT_TAG", "")
  if tag.empty? || ARGV.any?
    warn "usage: release-tag (no arguments: it checks CI_COMMIT_TAG, set in a tag's pipeline)"
    exit 2
  end
  version_file = ENV.fetch("ATOM_CI_SBOM_APP_VERSION_FILE", "")
  version_file = "version" if version_file.empty?
  begin
    release_tag = ReleaseTag.new(tag: tag, sha: ENV.fetch("CI_COMMIT_SHA"), api: GitlabApi.new, version_file: version_file)
    refusals = release_tag.refusals
  rescue GitlabApi::Failure, KeyError, SystemCallError, IOError, Timeout::Error, SocketError,
         OpenSSL::SSL::SSLError, JSON::ParserError => e
    warn "The tag #{tag} could not be checked: #{e.message}"
    warn "This says nothing about the tag itself: retry this job when GitLab answers."
    exit 1
  end
  if refusals.empty?
    puts "#{tag} is a release candidate of #{release_tag.version}: its commit is on #{ReleaseTag::RELEASE_BRANCH}, " \
         "the version file agrees and #{release_tag.version} is not released yet."
    exit 0
  end
  puts "The tag #{tag} is refused, and nothing else runs:"
  refusals.each { |wrong, remedy| puts "", "- #{wrong}", "  #{remedy}" }
  puts "", "Delete the tag #{tag} first (in GitLab: Code > Tags), so that it does not count as a candidate.",
       "Guide: #{ReleaseTag::GUIDE}"
  exit 1
end
