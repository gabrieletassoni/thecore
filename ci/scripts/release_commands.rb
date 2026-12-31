# frozen_string_literal: true

require_relative "rc_tag"

# The commands of a CI job that release a host app, found in its shell lines (thecore#73): an image
# built or pushed, evidence stored, a Release or a version tag created, a deploy. Reads the text, runs nothing: a
# command counts only where a command can stand, so not in a comment, an echo or an argument. Best
# effort: it finds the ways a host app is known to release, not one that hides.
class ReleaseCommands
  # what: the words that gave it away, never the whole line, which may hold a secret.
  Finding = Struct.new(:kind, :what)

  DOCKER = /\A(?:docker|docker-compose|podman|buildah|nerdctl)(?:\s+-\S+(?:\s+[^\s-]\S*)??)*?/
  WRITES = /(?=.*\s(?:(?:-X|--request|--method)[\s=]*["']?(?:POST|PUT|PATCH)|-d|--data\S*|--json|-F|--form\S*|-T|--upload-file|-f|--field)\b)/
  GIT = /\Agit(?:\s+-[cC]\s+\S+)*/
  READS_TAGS = /-l|--list|-n\d*|-d|--delete|-v|--verify|--(?:no-)?contains|--points-at|--(?:no-)?merged|--sort|--format|--column/

  # Matched on a command whose program has lost its directory, but for the line's own (ci/bin/...).
  COMMANDS = {
    image: [/\A(?:app-compile|docker-build)\.sh\b/,
            /#{DOCKER}\s+(?:(?:image|buildx|compose|builder)(?:\s+-\S+(?:\s+[^\s-]\S*)??)*?\s+)?(?:build|push|bake|bud)\b/,
            /#{DOCKER}\s+(?:manifest\s+push|buildx\s+imagetools\s+create)\b/,
            /\Aexecutor(?=\s.*--(?:context|destination|dockerfile))/, /\Askopeo\s+(?:copy|sync)\b/, /\Acrane\s+(?:push|copy|cp|tag|append|mutate)\b/,
            %r{\Acurl\b#{WRITES}(?=.*/v2/\S+/manifests/)}, %r{\Aci/bin/rc-image\b}],
    evidence: [%r{\Aci/bin/gitlab-release(?=\s+store\b)}],
    release: [/\Arelease-cli\b/, /\Aglab\s+release\s+(?:create|upload)\b/, /#{GIT}\s+tag(?=\s+[^\s>])(?!.*\s(?:#{READS_TAGS})(?:[\s=]|\z))/,
              %r{#{GIT}\s+push\b(?=.*(?:--tags|--follow-tags|--mirror|refs/tags/|CI_COMMIT_TAG|\stag\s))},
              %r{\A(?:curl|glab\s+api)\b#{WRITES}(?=.*projects/\S+/(?:releases|repository/tags)\b)},
              %r{\Aci/bin/(?:gitlab-release|promote)\b}],
    deploy: [/\Adocker-deploy\.sh\b/, /\Akubectl\s+(?:apply|create|replace|patch|set|rollout)\b/, /\Ahelm\s+(?:upgrade|install)\b/,
             /\Adocker\s+stack\s+deploy\b/, /\Akamal\s+(?:deploy|redeploy|setup)\b/, %r{\Aci/bin/(?:rc|production)-deploy\b}]
  }.freeze
  # On the whole entry: the remote command is one argument, often of several commands.
  REMOTE_DOCKER = /(?:^|[\s;&|(])ssh\s.*?\b(docker(?:-compose)?)\s+(?:compose|stack|service|run|pull|up)\b/m

  # Between two commands; a `$(` or a backtick starts one too.
  SEPARATOR = /\n|&&|\|\|?|;|\s&\s|\$\(|`|[()]|(?:\A|(?<=\s))\{\s/
  ASSIGNMENT = /\w+=(?:"[^"]*"|'[^']*'|\S*)/
  # What can stand before the command itself.
  LEAD = /\A(?:(?:if|then|else|elif|do|while|until|!|sudo|env|time|exec|command|nohup|xargs|bash|sh|timeout\s+\S+|-u\s+\S+|-\S+|#{ASSIGNMENT})\s+|["'\s])+/

  # root: the checkout, whose shell scripts are read when a command runs them.
  def initialize(root) = @root = root

  # lines: the entries of a job's script.
  def findings(lines, seen: [])
    lines.flat_map { |line| in_entry(line.to_s, seen) }.uniq
  end

  private

  def in_entry(entry, seen)
    text = entry.gsub(/\\\n/, " ").gsub(/(?:^|(?<=\s))#.*$/, "")
    found = text.split(SEPARATOR).flat_map { |command| in_command(command.strip, seen) }
    remote = text[REMOTE_DOCKER, 1]
    remote ? found.unshift(Finding.new(:deploy, "ssh ... #{remote}")) : found
  end

  def in_command(command, seen)
    return [] if command.match?(/\Acommand\s+-[vV]\s/)

    program, arguments = command.sub(LEAD, "").split(/\s+/, 2)
    return [] if program.nil?

    program = program.delete(%q("'))
    line = [program[%r{ci/bin/[\w-]+\z}] || File.basename(program), arguments].compact.join(" ")
    COMMANDS.each do |kind, patterns|
      found = patterns.filter_map { |pattern| line[pattern] }.first
      return [Finding.new(kind, found.squeeze(" "))] if found
    end
    in_script(program, seen)
  end

  # A shell script of the app, and those it runs; seen: already read.
  def in_script(program, seen)
    path = File.expand_path(program, @root)
    return [] unless path.start_with?("#{File.expand_path(@root)}/") && !program.include?(".atom-ci/") && File.file?(path) && !seen.include?(path)

    text = File.binread(path).force_encoding(Encoding::UTF_8)
    return [] unless text.valid_encoding? && (path.end_with?(".sh") || text.match?(/\A#!.*\b(?:ba|da|a)?sh\b/))

    findings([text], seen: seen << path).map do |finding|
      finding.what.include?(" (in ") ? finding : Finding.new(finding.kind, "#{finding.what} (in #{program.delete_prefix('./')})")
    end
  end
end
