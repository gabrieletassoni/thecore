# frozen_string_literal: true

# Image of a host app's release candidate (thecore#70), the build job of ci/gitlab/host-release.yml:
#
#   ruby rc_image.rb   (in the host app's checkout with the sbom job's sbom/; no arguments)
#
# Builds and pushes <CI_REGISTRY_IMAGE>/backend:X.Y.Z-rc.N with the Thecore images' app-compile.sh (the
# app inside says X.Y.Z), and leaves for the evidence job
#
#   sbom/image-backend-X.Y.Z-rc.N.cdx.json (+ .sha256)   the image SBOM
#   security-reports/trivy-image-backend.json            its vulnerability scan, when there is one
#
# No gem SBOM, no image (ADR 0016). The CI's own files are deleted before the build, so that they are
# not in its context.
#
# Safe to run again. An image already in the registry is never built again, because it may be the one
# under test: only its SBOM and scan are written again (image-sbom.sh), and what the evidence already
# holds is taken from there. The commit a candidate is built from is kept in the project's package
# `release-candidate`, version X.Y.Z-rc.N: a tag deleted and made again on another commit is refused.
#
# Environment: CI_COMMIT_TAG, CI_COMMIT_SHA, ATOM_CI_SBOM_APP_NAME, that of gitlab_api.rb and
# registry_api.rb, and what app-compile.sh reads.
#
# Exit 0 the image is in the registry, 1 it is not (or could not be checked), 2 not a release candidate.
require "digest"
require "fileutils"
require "open3"
require "openssl"
require_relative "gitlab_api"
require_relative "gitlab_release"
require_relative "rc_tag"
require_relative "registry_api"

class RcImage
  Failure = GitlabApi::Failure

  IMAGE = "backend"
  CI_FILES = %w[.atom-ci sbom licences security-reports].freeze

  def initialize(tag:, sha:, env: ENV)
    @tag = tag
    @sha = sha
    @env = env
    @api = GitlabApi.new(env)
    @registry = RegistryApi.new(env)
    @reference = "#{env.fetch('CI_REGISTRY_IMAGE')}/#{IMAGE}:#{tag}"
    @sbom = "sbom/image-#{IMAGE}-#{tag}.cdx.json"
    @scan = "security-reports/trivy-image-#{IMAGE}.json"
  end

  def run
    subject = line_command("sbom-verify") && line_command("sbom-subject")
    raise Failure, "No gem SBOM of this version, no image (ADR 0016): see the job atom-ci-sbom." unless subject

    refuse_old_job_image
    _kind, @name, @version = subject.split
    claim_commit
    digest = @registry.digest(IMAGE, @tag)
    FileUtils.rm_rf(CI_FILES)
    digest ? keep(digest) : build
    puts "Image: #{@reference}"
  end

  private

  def line_command(name)
    out, status = Open3.capture2(File.expand_path("../bin/#{name}", __dir__))
    out if status.success?
  end

  # The Thecore images take the tag from the pipeline since image-tag.sh (thecore_devcontainer#142). Older ones
  # ignore it, and would push the candidate as the stable X.Y.Z.
  def refuse_old_job_image
    return if @env.fetch("PATH").split(File::PATH_SEPARATOR).any? { |dir| File.exist?(File.join(dir, "image-tag.sh")) }

    raise Failure, "This job's image is older than release candidates: it has no image-tag.sh. Update the runner's copy of " \
                   "#{@env.fetch('ATOM_CI_JOB_IMAGE', 'the job image')} (docker pull), then retry this job."
  end

  # The first run writes the commit down, every other one must be on the same.
  def claim_commit
    built = @api.package_file("release-candidate", @tag, "commit")
    if built.nil?
      url = @api.package_url("release-candidate", @tag, "commit")
      response = @api.request(Net::HTTP::Put, url, "#{@sha}\n", { "Content-Type" => "application/octet-stream" })
      raise Failure, "Recording the commit of #{@tag} failed: HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    elsif built.strip != @sha
      raise Failure, <<~MESSAGE
        #{@tag} was already made from commit #{built.strip}, and this is #{@sha}: a candidate never changes.
        Create the next release candidate on this commit.
        Guide: #{RELEASE_GUIDE}
      MESSAGE
    end
  end

  def build
    unless system({ "THECORE_IMAGE_TAG" => @tag }, "sudo", "-E", "app-compile.sh")
      raise Failure, "The build of #{@reference} failed, the reason is above. After a network or registry fault retry this job: " \
                     "no new tag is needed.\nGuide: #{RELEASE_GUIDE}"
    end
    raise Failure, "The build ended, but #{@reference} is not in the registry: retry this job." unless @registry.digest(IMAGE, @tag)

    own_files
  end

  def keep(digest)
    puts "#{@reference} is already in the registry (#{digest}): not built again."
    sbom = @api.package_file("sbom", @tag, File.basename(@sbom))
    scan = @api.package_file("security-reports", @tag, GitlabRelease.asset_name(@name, @version, @scan))
    unless (sbom && scan) || system("sudo", "-E", "image-sbom.sh", @reference)
      raise Failure, "No image SBOM of #{@reference} (ADR 0016), the reason is above: retry this job."
    end
    own_files
    if sbom
      write(@sbom, sbom)
      write("#{@sbom}.sha256", "#{Digest::SHA256.hexdigest(sbom)}  #{File.basename(@sbom)}\n")
    end
    write(@scan, scan) if scan
  end

  # The images' scripts run as root.
  def own_files
    dirs = %w[sbom security-reports].select { |dir| File.exist?(dir) }
    return if dirs.empty? || system("sudo", "chown", "-R", "#{Process.uid}:#{Process.gid}", *dirs)

    raise Failure, "The files in #{dirs.join(' and ')} stay root's: retry this job."
  end

  def write(path, body)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, body)
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true # In order with what the images' scripts print.
  tag = ENV.fetch("CI_COMMIT_TAG", "")
  unless tag.match?(RC_TAG) && ARGV.empty?
    warn "usage: rc-image (no arguments: it builds CI_COMMIT_TAG, a release candidate X.Y.Z-rc.N; got '#{tag}')"
    exit 2
  end
  begin
    RcImage.new(tag: tag, sha: ENV.fetch("CI_COMMIT_SHA")).run
  rescue GitlabApi::Failure, KeyError => e # KeyError: a CI variable that is not set, named in the message.
    warn e.message
    exit 1
  rescue RegistryApi::Failure, GitlabApi::Retryable, SystemCallError, IOError, Timeout::Error, SocketError,
         OpenSSL::SSL::SSLError, JSON::ParserError => e
    warn "The image of #{tag} could not be checked: #{e.message}. When GitLab and its registry answer, retry this job: no new tag is needed."
    exit 1
  end
end
