# frozen_string_literal: true

# Whether a host app's stable version comes from a promotion, before ci/bin/production-deploy installs
# it (thecore#72):
#
#   ruby promoted_check.rb   (no arguments)
#
# Two things must hold, or it is refused with the remedy:
#
#   tag     the user of ATOM_CI_PROMOTION_TOKEN, a group access token's, created X.Y.Z and its Release.
#           GitLab's tags do not say who made them; the pipeline a tag starts does (`source` push,
#           `user`), so this must be that pipeline, and the tag must still be on its commit;
#   image   <CI_REGISTRY_IMAGE>/backend:X.Y.Z has the digest that the promotion recorded in the Release.
#
# Whoever starts a manual job can give it variables, so nothing here trusts CI_PIPELINE_ID or the token
# without a look at whose they are.
#
# Environment: CI_COMMIT_TAG, CI_COMMIT_SHA, CI_PIPELINE_ID; ATOM_CI_PROMOTION_TOKEN (see promote.rb), for
# every GitLab call; that of gitlab_api.rb (but its tokens) and registry_api.rb. Tokens are never printed.
#
# Exit 0 promoted, 1 refused or not checked, 2 not a stable tag.
require "json"
require_relative "gitlab_api"
require_relative "promotion"
require_relative "rc_image"
require_relative "rc_tag"
require_relative "registry_api"

class PromotedCheck
  Refusal = Promotion::Refusal

  IMAGE = RcImage::IMAGE
  PROMOTE_AGAIN = "start the job atom-ci-promote again in the pipeline of the candidate that the testers accepted"
  NEW_PIPELINE = "Then deploy from the pipeline of the new tag."

  # env: with the promotion token as ATOM_CI_GITLAB_TOKEN.
  def initialize(tag:, sha:, pipeline:, env:)
    @tag = tag
    @sha = sha
    @pipeline = pipeline
    @api = GitlabApi.new(env)
    @registry = RegistryApi.new(env)
  end

  def run
    refuse_other_token
    refuse_other_pipeline
    refuse_moved_tag
    digest = recorded_digest
    found = @registry.digest(IMAGE, @tag)
    return puts("#{@tag} comes from a promotion: #{IMAGE}:#{@tag} is #{digest}, as its Release says.") if found == digest

    raise Refusal, ["the image #{IMAGE}:#{@tag} is not the one that was released:\n    Release: #{digest}\n    registry: #{found || 'none'}",
                    "Find out who changed it. #{Promotion::NEXT_VERSION}"]
  end

  private

  def refuse_other_token
    @promoter = json("#{@api.api_url}/user", "Reading the promotion token's user")
    return if @promoter["bot"] && @promoter["username"].match?(Promotion::GROUP_BOT)

    raise Refusal, ["ATOM_CI_PROMOTION_TOKEN is a token of #{@promoter['username']}, not a group access token.",
                    "Start this job without giving that variable. If the group's variable is wrong, ask an Owner of the group to correct it."]
  end

  def refuse_other_pipeline
    pipeline = json("#{@api.project_url}/pipelines/#{@pipeline}", "Reading the pipeline #{@pipeline}")
    unless pipeline.values_at("source", "ref", "sha") == ["push", @tag, @sha]
      raise Refusal, ["this is not the pipeline that the tag #{@tag} started, so it does not say who made the tag " \
                      "(source \"#{pipeline['source']}\", ref #{pipeline['ref']}).",
                      "Start the job in the pipeline that the promotion started: Build > Pipelines, the tag #{@tag}, source \"push\"."]
    end

    refuse_other_author("tag", pipeline["user"])
  end

  def refuse_other_author(what, author)
    return if author && author["id"] == @promoter.fetch("id")

    name = author ? author["username"] : "a deleted user"
    wrong = "the #{what} #{@tag} was made by #{name}, not by the promotion (#{@promoter['username']})."
    # The user of a former token: deleting the tag would delete a genuine Release.
    if author.nil? || author["username"].match?(Promotion::GROUP_BOT)
      raise Refusal, [wrong, "If the promotion token was replaced since, #{@tag} may be a genuine release, but this job can no longer tell: leave " \
                             "it as it is. #{Promotion::NEXT_VERSION}"]
    end
    raise Refusal, [wrong, delete_and_promote]
  end

  def refuse_moved_tag
    tag = json("#{@api.project_url}/repository/tags/#{@tag}", "Reading the tag #{@tag}", missing: nil)
    raise Refusal, ["the tag #{@tag} was deleted since this pipeline started.", "#{PROMOTE_AGAIN.sub(/\As/, "S")}. #{NEW_PIPELINE}"] unless tag
    return if tag.dig("commit", "id") == @sha

    raise Refusal, ["the tag #{@tag} is now on commit #{tag.dig('commit', 'id')}, and this pipeline is of #{@sha}: it was made again by hand.",
                    delete_and_promote]
  end

  def recorded_digest
    release = json("#{@api.project_url}/releases/#{@tag}", "Reading the Release #{@tag}", missing: nil)
    # The promotion stopped between the two: it adds the Release, and this pipeline stays the tag's.
    raise Refusal, ["#{@tag} has no Release, the last thing a promotion makes.", "#{PROMOTE_AGAIN.sub(/\As/, "S")}, then start this job again."] unless release

    refuse_other_author("Release", release["author"])
    Promotion.digest(release["description"]) or
      raise Refusal, ["the Release #{@tag} records no image digest: someone edited it.", "Find out who. #{Promotion::NEXT_VERSION}"]
  end

  # GitLab deletes a tag's Release with it.
  def delete_and_promote
    "Delete the tag #{@tag} (in GitLab: Code > Tags; its Release goes with it). If it had an accepted candidate, #{PROMOTE_AGAIN}. " \
      "#{NEW_PIPELINE} Otherwise, or when a higher version is stable already: #{Promotion::NEXT_VERSION}"
  end

  # missing: what a 404 gives; without it a 404 is a refusal of the token, as for every other call.
  def json(url, what, **missing)
    response = @api.request(Net::HTTP::Get, url)
    return missing[:missing] if missing.key?(:missing) && response.is_a?(Net::HTTPNotFound)

    JSON.parse(@api.check(response, what).body)
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  tag = ENV.fetch("CI_COMMIT_TAG", "")
  unless tag.match?(STABLE_TAG) && ARGV.empty?
    warn "usage: promoted_check (no arguments: it checks CI_COMMIT_TAG, a stable tag X.Y.Z; got '#{tag}')"
    exit 2
  end
  Promotion.run(failed: "#{tag} is not deployed", tags: "X.Y.Z", again: "start this job again.") do |env|
    PromotedCheck.new(tag: tag, sha: ENV.fetch("CI_COMMIT_SHA"), pipeline: ENV.fetch("CI_PIPELINE_ID"), env: env).run
  end
end
