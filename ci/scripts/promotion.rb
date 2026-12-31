# frozen_string_literal: true

# What a promotion leaves for whoever reads it later (promote.rb writes it; promote.rb and
# promoted_check.rb read it): the lines of the stable Release's description that record the candidate
# and the image's digest, and what to know about the token that creates tag and Release.
module Promotion
  def self.record(candidate, digest) = ["- Release candidate: `#{candidate}`", "- Image digest: `#{digest}`"]

  def self.candidate(description) = description.to_s[/^- Release candidate: `(.+)`$/, 1]
  def self.digest(description) = description.to_s[/^- Image digest: `(sha256:\h{64})`$/, 1]

  # tags: the protected tags of the job's pipeline.
  def self.token_help(tags)
    <<~TEXT
      The promotion token is a group access token with the role Maintainer and the scope api, never a person's, in the
      group's CI/CD variable ATOM_CI_PROMOTION_TOKEN, masked and protected. A protected variable reaches this job only when
      the tags #{tags} are protected.
    TEXT
  end
end
