# frozen_string_literal: true

# Audit of the settings that protect the releases of host apps (thecore#74, ADR 0021), for a nightly scheduled job:
#
#   ruby protection_audit.rb PROJECT...   (paths or ids, also several in one argument, separated by spaces or lines)
#
# What it reports of each project, with the setting and the remedy:
#
#   tags        `*` or `*-rc.*` is not protected, or not for Maintainers only, or another rule lets others create tags;
#   branch      release/3 is not protected, or a rule for it lets someone push directly;
#   stable tag  X.Y.Z has no Release, or one that no promotion made (promote.rb). Versions lower than that of the
#               project's first release candidate are ignored, and all of them while it has no candidate.
#
# It only reads. A project that cannot be read is red too, and the others are still audited.
#
# Environment: CI_API_V4_URL; ATOM_CI_AUDIT_TOKEN, an access token with the role Maintainer in every project and the
# scope read_api, because GitLab does not show these settings to a job's token; ATOM_CI_RETRY_SLEEP (gitlab_api.rb).
# No other token is used, and none is printed.
#
# Exit 0 nothing to report, 1 something to report or not audited, 2 no project given.
require_relative "gitlab_api"
require_relative "promotion"
require_relative "rc_tag"

class ProtectionAudit
  PROTECTED_TAGS = ["*", "*-rc.*"].freeze
  NO_ONE = 0 # GitLab's access levels.
  MAINTAINER = 40

  attr_reader :notes

  def initialize(project, env)
    @api = GitlabApi.new(env.merge("CI_PROJECT_ID" => project))
    @notes = []
  end

  # Yields each [what is wrong, how to fix it] as soon as it is found: a later part may not be readable.
  def each_finding(&)
    tag_protections.each(&)
    branch_protection.each(&)
    stable_tags.each(&)
  end

  private

  def tag_protections
    rules = @api.list("/protected_tags").to_h { |rule| [rule.fetch("name"), rule.fetch("create_access_levels")] }
    missing = (PROTECTED_TAGS - rules.keys).map do |name|
      ["the tags `#{name}` are not protected.",
       "In Settings > Repository > Protected tags, protect `#{name}` with \"Allowed to create\": Maintainers only."]
    end
    missing + rules.reject { |name, levels| right?(name, levels) }.map do |name, levels|
      ["the tags `#{name}` can be created by #{who(levels)}, not by Maintainers only.",
       "In Settings > Repository > Protected tags, set \"Allowed to create\" of `#{name}` to Maintainers only."]
    end
  end

  # Of the rules that fit the branch GitLab applies the most permissive.
  def branch_protection
    rules = @api.list("/protected_branches").select { |rule| fits?(rule.fetch("name"), RELEASE_BRANCH) }
    where = "In Settings > Repository > Protected branches"
    if rules.empty?
      return [["the branch #{RELEASE_BRANCH} is not protected.", "#{where}, protect it with \"Allowed to push and merge\": No one."]]
    end

    rules.filter_map do |rule|
      pushers = rule.fetch("push_access_levels").reject { |level| no_one?(level) }
      next if pushers.empty?

      ["the branch #{RELEASE_BRANCH} accepts direct pushes from #{who(pushers)} (rule `#{rule['name']}`).",
       "#{where}, set \"Allowed to push and merge\" of `#{rule['name']}` to No one: changes arrive by merge request."]
    end
  end

  def fits?(rule, name) = name.match?(/\A#{Regexp.escape(rule).gsub('\*', '.*')}\z/)

  # From the first candidate's version on: before it the app released in another way.
  def stable_tags
    tags = @api.list("/repository/tags").map { |tag| tag.fetch("name") }
    releases = @api.list("/releases").to_h { |release| [release.fetch("tag_name"), release] }
    # A promotion's Release names its candidate, whose tag may have been deleted since.
    candidates = tags + releases.values.filter_map { |release| Promotion.candidate(release["description"]) }
    first = candidates.filter_map { |name| name[RC_TAG, 1] }.map { |version| Gem::Version.new(version) }.min
    if first.nil?
      @notes << "no release candidate yet, so its stable tags are not checked."
      return []
    end

    tags.grep(STABLE_TAG).select { |tag| Gem::Version.new(tag) >= first }.filter_map { |tag| stable_tag(tag, releases[tag]) }
  end

  def stable_tag(tag, release)
    promote = "start the job atom-ci-promote again in the pipeline of the accepted candidate"
    if release.nil?
      ["the stable tag #{tag} has no Release, the last thing a promotion makes.",
       "If a promotion of #{tag} was interrupted, #{promote}: it finishes it. If someone made the tag by hand, delete it (in GitLab: Code > Tags)."]
    elsif (person = person(release["author"]))
      ["the Release of the stable tag #{tag} was made by #{person}, not by a promotion.",
       "Delete the tag #{tag} (in GitLab: Code > Tags; its Release goes with it). If it had an accepted candidate and no higher version is " \
       "stable, #{promote}. Otherwise: #{Promotion::NEXT_VERSION}"]
    elsif !promotion?(tag, release["description"])
      ["the Release of the stable tag #{tag} does not record its promotion: someone edited it.",
       "Do not delete the tag, the release may be genuine. Find out who edited it, and put its two lines back, with the values in the log " \
       "of its atom-ci-promote job: #{Promotion.record("#{tag}-rc.N", 'sha256:...').join(' and ')}."]
    end
  end

  # The promotion token's user is a group's bot. A former token's was one too, and GitLab may have deleted it since.
  def person(author)
    name = author && author["username"]
    name unless name.nil? || name.match?(Promotion::GROUP_BOT) || name.match?(/\Aghost\d*\z/)
  end

  def promotion?(tag, description)
    Promotion.candidate(description).to_s[RC_TAG, 1] == tag && Promotion.digest(description)
  end

  # Of the rules that fit a tag GitLab applies the most permissive, so a stricter one for other tags does no harm.
  def right?(name, levels)
    return levels.any? && levels.all? { |level| maintainers?(level) } if PROTECTED_TAGS.include?(name)

    levels.all? { |level| no_one?(level) || maintainers?(level) }
  end

  # An answer without the number is not understood: an error, not "no one".
  def number(level) = Integer(level.fetch("access_level"))
  def no_one?(level) = number(level) == NO_ONE

  # A deploy key, and on paid GitLab a user or a group, has access_level 40 too, and its own id.
  def maintainers?(level)
    number(level) == MAINTAINER && level.none? { |key, value| key != "id" && key.end_with?("_id") && value }
  end

  def who(levels) = levels.empty? ? "No one" : levels.map { |level| level["access_level_description"] }.join(", ")
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  projects = ARGV.flat_map(&:split).uniq
  if projects.empty? || projects.any? { |project| project.start_with?("-") }
    warn "usage: protection-audit PROJECT... (the paths or ids of the projects to audit, and no options)"
    exit 2
  end

  token = ENV.fetch("ATOM_CI_AUDIT_TOKEN", "").strip
  token_help = <<~TEXT
    The audit needs an access token with the role Maintainer in every project of the list and the scope read_api, best a
    group's and never a person's, in the masked and protected CI/CD variable ATOM_CI_AUDIT_TOKEN of the project that
    runs it. A protected variable reaches only the pipelines of protected branches.
  TEXT
  if token.empty?
    warn "Nothing was audited: ATOM_CI_AUDIT_TOKEN is not set.", token_help, "Guide: #{RELEASE_GUIDE}"
    exit 1
  end

  env = ENV.to_h.merge("ATOM_CI_GITLAB_TOKEN" => token)
  denied = false
  red = projects.reject do |project|
    clean = true
    audit = ProtectionAudit.new(project, env)
    audit.each_finding do |wrong, remedy|
      clean = false
      puts "#{project}: #{wrong}", "  #{remedy}"
    end
    audit.notes.each { |note| puts "#{project}: #{note}" }
    puts "#{project}: nothing to report" if clean
    clean
  rescue StandardError => e # Whatever is wrong with one project, the others are audited.
    denied ||= e.is_a?(GitlabApi::Denied)
    puts "#{project}: not audited, or only in part: #{e.message.gsub(token, '[token]')}"
    false
  end

  puts "", "GitLab refused the token, or a project's path is wrong.", token_help if denied
  puts "", "Projects: #{projects.size}, to look at: #{red.empty? ? 'none' : red.join(', ')}"
  puts "Guide: #{RELEASE_GUIDE}" if red.any?
  exit(red.empty? ? 0 : 1)
end
