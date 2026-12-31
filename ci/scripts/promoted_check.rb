# frozen_string_literal: true

# Whether a host app's stable version comes from a promotion, before ci/bin/production-deploy installs
# it (thecore#72):
#
#   ruby promoted_check.rb   (no arguments)
#
# Two things must hold, or it is refused with the remedy:
#
#   tag     the user of ATOM_CI_PROMOTION_TOKEN created X.Y.Z. GitLab's tags do not say who made them;
#           the pipeline a tag starts does (`source` push, `user`), so this must be that pipeline,
#           not one started by hand, and the tag must still be on its commit;
#   image   <CI_REGISTRY_IMAGE>/backend:X.Y.Z has the digest that the promotion recorded in the Release.
#
# Environment: CI_COMMIT_TAG, CI_COMMIT_SHA, CI_PIPELINE_ID; ATOM_CI_PROMOTION_TOKEN (see promote.rb), for
# every GitLab call; that of gitlab_api.rb (but its tokens) and registry_api.rb. Tokens are never printed.
#
# Exit 0 promoted, 1 refused or not checked, 2 not a stable tag.
require "json"
require "openssl"
require_relative "gitlab_api"
require_relative "promotion"
require_relative "rc_image"
require_relative "rc_tag"
require_relative "registry_api"

class PromotedCheck
  # Not from a promotion: what is wrong and how to fix it.
  class Refusal < StandardError
    def initialize(wrong, remedy) = super("- #{wrong}\n  #{remedy}")
  end

  IMAGE = RcImage::IMAGE

  def initialize(tag:, sha:, pipeline:, env: ENV.to_h)
    @tag = tag
    @sha = sha
    @pipeline = pipeline
    @api = GitlabApi.new(env.merge("ATOM_CI_GITLAB_TOKEN" => env.fetch("ATOM_CI_PROMOTION_TOKEN")))
    @registry = RegistryApi.new(env)
  end

  def run
    refuse_other_creator
    refuse_moved_tag
    digest = recorded_digest
    found = @registry.digest(IMAGE, @tag)
    return puts("#{@tag} comes from a promotion: #{IMAGE}:#{@tag} is #{digest}, as its Release says.") if found == digest

    raise Refusal.new("the image #{IMAGE}:#{@tag} is not the one that was released:\n    Release: #{digest}\n    registry: #{found || 'none'}",
                      "Find out who changed it. Merge a new version into #{RELEASE_BRANCH}, and tag, test and promote a candidate of that one.")
  end

  private

  def refuse_other_creator
    pipeline = get("/pipelines/#{@pipeline}", "Reading the pipeline #{@pipeline}")
    unless pipeline["source"] == "push"
      raise Refusal.new("this pipeline was not started by the tag #{@tag} (its source is \"#{pipeline['source']}\"), so it does not say who made the tag.",
                        "Start the job in the pipeline that the promotion started: Build > Pipelines, filter by the tag #{@tag}, source \"push\".")
    end

    creator = pipeline["user"]
    user = JSON.parse(@api.check(@api.request(Net::HTTP::Get, "#{@api.api_url}/user"), "Reading the promotion token's user").body)
    return if creator && creator["id"] == user.fetch("id")

    raise Refusal.new("the tag #{@tag} was made by #{creator ? creator['username'] : 'a deleted user'}, not by the promotion (#{user['username']}).", promote_again)
  end

  def refuse_moved_tag
    response = @api.request(Net::HTTP::Get, "#{@api.project_url}/repository/tags/#{@tag}")
    raise Refusal.new("the tag #{@tag} was deleted since this pipeline started.", promote_again(delete: false)) if response.is_a?(Net::HTTPNotFound)

    commit = JSON.parse(@api.check(response, "Reading the tag #{@tag}").body).dig("commit", "id")
    return if commit == @sha

    raise Refusal.new("the tag #{@tag} is now on commit #{commit}, and this pipeline is of #{@sha}: it was made again by hand.", promote_again)
  end

  def recorded_digest
    response = @api.request(Net::HTTP::Get, "#{@api.project_url}/releases/#{@tag}")
    raise Refusal.new("#{@tag} has no Release, the last thing a promotion makes.", promote_again(delete: false)) if response.is_a?(Net::HTTPNotFound)

    Promotion.digest(JSON.parse(@api.check(response, "Reading the Release #{@tag}").body)["description"]) or
      raise Refusal.new("the Release #{@tag} records no image digest: no promotion made it, or someone edited it.", promote_again)
  end

  def get(path, what) = JSON.parse(@api.check(@api.request(Net::HTTP::Get, "#{@api.project_url}#{path}"), what).body)

  # A promotion started again makes only what is missing; GitLab deletes a tag's Release with it.
  def promote_again(delete: true)
    again = "start the job atom-ci-promote again in the pipeline of the candidate that the testers accepted, and then deploy from the " \
            "pipeline of the new tag. A version that was never a candidate cannot be deployed."
    delete ? "Delete the tag #{@tag} (in GitLab: Code > Tags; its Release goes with it), #{again}" : again.sub("start", "Start")
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  tag = ENV.fetch("CI_COMMIT_TAG", "")
  unless tag.match?(STABLE_TAG) && ARGV.empty?
    warn "usage: promoted_check (no arguments: it checks CI_COMMIT_TAG, a stable tag X.Y.Z; got '#{tag}')"
    exit 2
  end
  guide = "Guide: #{RELEASE_GUIDE}"
  begin
    token = ENV.fetch("ATOM_CI_PROMOTION_TOKEN", "").strip
    if token.empty?
      warn "#{tag} is not deployed: ATOM_CI_PROMOTION_TOKEN is not set.", Promotion.token_help("X.Y.Z"),
           "Ask an Owner of the group to set it, then start this job again.", guide
      exit 1
    end
    PromotedCheck.new(tag: tag, sha: ENV.fetch("CI_COMMIT_SHA"), pipeline: ENV.fetch("CI_PIPELINE_ID"),
                      env: ENV.to_h.merge("ATOM_CI_PROMOTION_TOKEN" => token)).run
  rescue PromotedCheck::Refusal => e
    warn "#{tag} is not deployed:", "", e.message, "", guide
    exit 1
  rescue GitlabApi::Denied => e
    warn "#{tag} is not deployed: GitLab refused the promotion token. #{e.message}", Promotion.token_help("X.Y.Z"),
         "It may have expired or been revoked, or have a lower role: ask an Owner of the group to renew it, then start this job again.", guide
    exit 1
  rescue KeyError => e # A CI variable that is not set, named in the message.
    warn "#{tag} is not deployed: #{e.message}"
    exit 1
  rescue GitlabApi::Failure, GitlabApi::Retryable, RegistryApi::Failure, SystemCallError, IOError, Timeout::Error, SocketError,
         OpenSSL::SSL::SSLError, JSON::ParserError => e
    warn "#{tag} is not deployed, because it could not be checked: #{e.message}", "When GitLab and its registry answer, start this job again.", guide
    exit 1
  end
end
