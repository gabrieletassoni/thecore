# frozen_string_literal: true

require "json"
require "openssl"
require_relative "gitlab_api"
require_relative "rc_tag"
require_relative "registry_api"

# What the commands about a promotion share, promote.rb that makes it, promoted_check.rb that looks for
# it before a production deploy and protection_audit.rb that looks for it every night: the lines of the stable Release that record it, and how a
# command that uses the group's promotion token runs and says why it stopped.
module Promotion
  # Stopped for a reason that starting again does not change. Each reason is [what is wrong, how to fix it].
  class Refusal < StandardError
    def initialize(*reasons) = super(reasons.map { |wrong, remedy| "- #{wrong}\n  #{remedy}" }.join("\n\n"))
  end

  GROUP_BOT = /\Agroup_\d+_bot/ # The username of a group access token's user.
  NEXT_VERSION = "Merge a new version into #{RELEASE_BRANCH}, and tag, test and promote a candidate of that one."
  NO_ANSWER = [GitlabApi::Failure, GitlabApi::Retryable, RegistryApi::Failure, SystemCallError, IOError, Timeout::Error, SocketError,
               OpenSSL::SSL::SSLError, JSON::ParserError].freeze

  def self.record(candidate, digest) = ["- Release candidate: `#{candidate}`", "- Image digest: `#{digest}`"]

  def self.candidate(description) = description.to_s[/^- Release candidate: `(.+)`$/, 1]
  def self.digest(description) = description.to_s[/^- Image digest: `(sha256:\h{64})`$/, 1]

  # Runs the block with an environment in which GitlabApi sends ATOM_CI_PROMOTION_TOKEN. Exits 1 with the reason and
  # the remedy when it stops. failed: what then did not happen ("3.4.0 is not deployed"); tags: the
  # protected tags of the job's pipeline; again: what starting the job again does.
  def self.run(failed:, tags:, again:)
    token = ENV.fetch("ATOM_CI_PROMOTION_TOKEN", "").strip
    stop("#{failed}: ATOM_CI_PROMOTION_TOKEN is not set.", token_help(tags), "Ask an Owner of the group to set it. Then #{again}") if token.empty?
    yield ENV.to_h.merge("ATOM_CI_GITLAB_TOKEN" => token)
  rescue Refusal => e
    stop("#{failed}:", "", e.message, "")
  rescue GitlabApi::Denied => e
    stop("#{failed}: GitLab refused the promotion token. #{e.message}", token_help(tags),
         "It may have expired or been revoked, or have a lower role: ask an Owner of the group to renew it. Then #{again}")
  rescue KeyError => e # A CI variable that is not set, named in the message.
    stop("#{failed}: #{e.message}")
  rescue *NO_ANSWER => e
    stop("#{failed}, because the job stopped: #{e.message}", "When GitLab and its registry answer, #{again}")
  end

  def self.stop(*lines)
    warn(*lines, "Guide: #{RELEASE_GUIDE}")
    exit 1
  end

  def self.token_help(tags)
    <<~TEXT
      The promotion token is a group access token with the role Maintainer and the scope api, never a person's, in the
      group's CI/CD variable ATOM_CI_PROMOTION_TOKEN, masked and protected. A protected variable reaches this job only when
      the tags #{tags} are protected. To renew it, rotate it before it expires: a new token is another user, and the versions
      released with the old one can no longer be deployed to production by the line.
    TEXT
  end
  private_class_method :stop, :token_help
end
