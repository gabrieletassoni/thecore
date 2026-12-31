# frozen_string_literal: true

# CI moment of the ATOM CI line, the same answer on GitHub Actions and GitLab CI:
#
#   nightly  a scheduled pipeline (GitHub `schedule` event, GitLab pipeline schedule);
#   release  a push to release/3, or a host app's release candidate (GitLab, a tag X.Y.Z-rc.N),
#            however its pipeline started;
#   push     anything else (push to another branch, pull request, manual run).
#
#   ruby moment.rb   -> prints the moment; exits 2 outside both CIs rather than guess.
require_relative "rc_tag"

RELEASE_BRANCH = "release/3"

moment =
  if ENV["GITHUB_ACTIONS"] == "true"
    event = ENV.fetch("GITHUB_EVENT_NAME", "")
    if event == "schedule" then "nightly"
    elsif event == "push" && ENV["GITHUB_REF"] == "refs/heads/#{RELEASE_BRANCH}" then "release"
    else "push"
    end
  elsif ENV["GITLAB_CI"] == "true"
    source = ENV.fetch("CI_PIPELINE_SOURCE", "")
    if ENV.fetch("CI_COMMIT_TAG", "").match?(RC_TAG) then "release"
    elsif source == "schedule" then "nightly"
    elsif source == "push" && ENV["CI_COMMIT_BRANCH"] == RELEASE_BRANCH then "release"
    else "push"
    end
  end

unless moment
  puts "Running in neither GitHub Actions nor GitLab CI: no CI moment."
  exit 2
end

puts moment
