# frozen_string_literal: true

require_relative "shell_script"

# The commands of a CI job that release a host app (thecore#73): an image built or pushed, evidence
# stored, a Release or a version tag created, a deploy. Reads the shell lines and the app's shell scripts
# they run, and runs nothing. Best effort: it finds the ways a host app is known to release, not one that
# hides, and it takes any image for the app's.
class ReleaseCommands
  # what: the command in a few words, never its options or addresses, which may hold a secret;
  # script: the app's script it is in, when it is not in the job itself.
  Finding = Struct.new(:kind, :what, :script)

  KEYWORDS = %w[if then elif else do while until ! { } time export].freeze
  # Programs that run the command after them => their options that take a value.
  WRAPPERS = { "sudo" => %w[-u -g -h -p -C], "env" => %w[-u -C], "exec" => %w[-a], "xargs" => %w[-n -I -P -L -d -a -s -E],
               "timeout" => %w[-s -k], "nice" => %w[-n], "nohup" => [], "command" => [] }.freeze
  SHELLS = %w[bash sh dash ash zsh].freeze
  LINE_COMMANDS = { "rc-image" => :image, "gitlab-release" => :release, "promote" => :release, "rc-deploy" => :deploy,
                    "production-deploy" => :deploy }.freeze
  IMAGE_SCRIPTS = %w[app-compile.sh docker-build.sh].freeze
  DOCKER_GROUPS = %w[image buildx builder compose manifest stack service].freeze
  # The subcommands that tell where the options end: `docker run x build` runs, it does not build.
  DOCKER_VERBS = %w[build bud push bake run exec pull login logout tag images ps start stop up down create update deploy config inspect imagetools
                    commit save load rm rmi cp info version logs].freeze
  # curl's one-letter options that take a value.
  CURL_VALUES = "AbcCdDeEFhHKmoPQrtTuUwxXyYz"
  VERSION_REF = /\A(?:v?\d+\.\d+\.\d+\S*|"?\$\{?\w*(?:VERSION|TAG)\w*\}?)\z/i
  GIT_TAG_READS = /\A(?:-l|--list|-n\d*|-d|--delete|-v|--verify|--(?:no-)?(?:contains|merged)|--points-at|--sort|--format|--column)(?:=|\z)/
  GIT_TAG_VALUES = %w[-m --message -F --file -u --local-user --cleanup].freeze
  SSH_VALUES = "BbcDEeFIiJLlmOopQRSWw"
  # A remote command that only reads.
  REMOTE_READS = %w[cat ls test echo true exit uname hostname tar cd].freeze

  # root: the checkout, where the app's scripts are.
  def initialize(root) = @root = File.expand_path(root)

  # lines: the entries of a job's script, which run one after the other in one shell.
  def findings(lines)
    @directory = @root
    @remote_docker = false
    @read = []
    lines.flat_map { |line| in_text(line.to_s, nil) }.uniq
  end

  private

  def in_text(text, script) = ShellScript.commands(text).flat_map { |command| in_command(command, script) }

  def in_command(command, script)
    program, *args = unwrap(command.words)
    return [] if program.nil?

    name = File.basename(program)
    if SHELLS.include?(name) then in_shell(args, command.input, script)
    elsif name == "eval" then in_text(args.join(" "), script)
    elsif %w[source .].include?(name) then in_file(args.first)
    elsif name == "cd" then enter(args.first)
    elsif (kind, what = release(program, name, args, command)) then [Finding.new(kind, what, script)]
    elsif program.include?("/") then in_file(program)
    else []
    end
  end

  # The command itself, without what stands before it.
  def unwrap(words)
    words = words.dup
    @prefix_remote = false
    until words.empty?
      if KEYWORDS.include?(words.first)
        exported = words.shift == "export"
      elsif words.first.match?(/\A\w+\+?=/)
        next unless words.shift.match?(%r{\ADOCKER_HOST=ssh://})

        exported ? @remote_docker = true : @prefix_remote = true
      elsif words.first(2) == %w[bundle exec] then words.shift(2)
      elsif (values = WRAPPERS[words.first])
        wrapper = words.shift
        return [] if wrapper == "command" && words.first.to_s.match?(/\A-[vV]/)

        words.shift(values.include?(words.first) ? 2 : 1) while words.first.to_s.start_with?("-")
        words.shift if wrapper == "timeout"
      else break
      end
    end
    words
  end

  # `bash -n` only checks a script; `bash -c` runs its text; otherwise its file or its input.
  def in_shell(args, input, script)
    args = args.dup
    while args.first.to_s.start_with?("-")
      option = args.shift
      next if option.start_with?("--")
      return [] if option.include?("n")
      return in_text(args.first.to_s, script) if option.include?("c")

      args.shift if option.end_with?("o")
    end
    return in_file(args.first) if args.any?

    input.is_a?(String) ? in_text(input, script) : []
  end

  def enter(directory)
    @directory = expand(directory.to_s)
    []
  end

  def expand(path) = File.expand_path(path.sub(/\A\$(?:CI_PROJECT_DIR|\{CI_PROJECT_DIR\})/, @root).sub(/\A~/, "home"), @directory)

  # A shell script of the app, once.
  def in_file(program)
    return [release_script(File.basename(program))].compact if release_script(File.basename(program.to_s))

    path = [expand(program.to_s), File.expand_path(program.to_s, @root)].find { |file| file.start_with?("#{@root}/") && File.file?(file) }
    return [] if path.nil? || path.start_with?("#{@root}/.atom-ci/") || @read.include?(path)

    @read << path
    text = File.binread(path).force_encoding(Encoding::UTF_8)
    return [] unless text.valid_encoding? && (path.end_with?(".sh") || text.match?(/\A#!.*\b(?:ba|da|a|z)?sh\b/))

    in_text(text, path.delete_prefix("#{@root}/"))
  end

  # The Thecore images' own scripts.
  def release_script(name)
    return Finding.new(:image, name) if IMAGE_SCRIPTS.include?(name)

    Finding.new(:deploy, name) if name == "docker-deploy.sh"
  end

  # [kind, what] of a command that releases, nil of any other.
  def release(program, name, args, command)
    if (line = program[%r{\.atom-ci/(ci/bin/[\w-]+)\z}, 1]) then line_command(line, args)
    elsif (script = release_script(name)) then [script.kind, script.what]
    else
      case name
      when "docker", "docker-compose", "podman", "nerdctl", "buildah" then docker(name, args)
      when "executor", "buildctl", "skopeo", "crane" then image_tool(name, args)
      when "git" then git(args)
      when "curl" then curl(args)
      when "glab" then glab(args)
      when "release-cli" then [:release, name] if args.include?("create")
      when "ssh" then [:deploy, "ssh"] if remote_change?(args, command.input)
      when "rsync", "scp" then [:deploy, "#{name} to a server"] if args.last.to_s.match?(%r{\A(?:rsync://|[^/\s]+:)})
      when "kubectl", "helm", "kamal", "cap" then deploy_tool(name, args)
      end
    end
  end

  def line_command(line, args)
    kind = LINE_COMMANDS[File.basename(line)] or return
    [line.end_with?("gitlab-release") && args.first == "store" ? :evidence : kind, line]
  end

  def words(args) = args.reject { |arg| arg.start_with?("-") }

  def docker(name, args)
    group, verb = subcommand(name, args)
    what = ["docker", group, verb].compact.join(" ")
    # `--check` only lints the Dockerfile.
    return if args.include?("--check")
    return [:image, what] if %w[build bud push bake].include?(verb) || (group == "buildx" && verb == "imagetools") || (verb == "up" && args.include?("--build"))
    return [:deploy, what] if (group == "stack" && verb == "deploy") || (group == "service" && %w[create update].include?(verb))

    remote = @remote_docker || @prefix_remote || args.any? { |arg| arg.match?(%r{\A(?:-H|--host=)?ssh://}) }
    [:deploy, "#{what} on a remote Docker"] if remote && %w[up run start create].include?(verb)
  end

  # [group or nil, verb]
  def subcommand(name, args)
    found = words(args)
    group = "compose" if name == "docker-compose"
    first = found.index { |word| DOCKER_GROUPS.include?(word) || DOCKER_VERBS.include?(word) }
    return [group, nil] unless first
    return [group, found[first]] unless group.nil? && DOCKER_GROUPS.include?(found[first])

    [found[first], found.drop(first + 1).find { |word| DOCKER_VERBS.include?(word) }]
  end

  def image_tool(name, args)
    verbs = { "buildctl" => %w[build], "skopeo" => %w[copy sync], "crane" => %w[push copy cp tag append mutate] }[name]
    return [:image, "kaniko"] if verbs.nil? && args.any? { |arg| arg.match?(/\A(?:-c|-d|-f|--context|--destination|--dockerfile)(?:=|\z)/) }

    verb = verbs && (words(args) & verbs).first
    [:image, "#{name} #{verb}"] if verb
  end

  def git(args)
    args = args.dup
    args.shift(%w[-c -C].include?(args.first) ? 2 : 1) while args.first.to_s.start_with?("-")
    case args.shift
    when "tag" then [:release, "git tag"] if creates_tag?(args)
    when "push" then [:release, "git push of a tag"] if pushes_tag?(args)
    end
  end

  def creates_tag?(args)
    until args.empty?
      arg = args.shift
      return false if arg.match?(GIT_TAG_READS)

      if GIT_TAG_VALUES.include?(arg) || arg.match?(/\A-[asf]+m\z/) then args.shift
      elsif !arg.start_with?("-") then named = true
      end
    end
    named
  end

  def pushes_tag?(args)
    return false if args.intersect?(%w[--delete -d])
    return true if args.intersect?(%w[--tags --follow-tags --mirror])

    words(args).drop(1).any? { |ref| ref == "tag" || ref.include?("refs/tags/") || ref.split(":").last.to_s.match?(VERSION_REF) }
  end

  def glab(args)
    found = words(args)
    return [:release, "glab release #{found[1]}"] if found.first == "release" && %w[create upload].include?(found[1])
    return unless found.first == "api"

    method = option(args, "-X", "--method")
    writes = method ? method.match?(/\A(?:POST|PUT|PATCH)\z/i) : args.any? { |arg| arg.match?(/\A(?:-f|-F|--field|--raw-field|--input)(?:=|\z)/) }
    api_write(args, "glab api") if writes
  end

  def curl(args)
    letters = args.flat_map { |arg| curl_letters(arg) }
    # -G sends the data of -d as a query: a read.
    return if letters.include?("G") || args.include?("--get")

    method = option(args, "-X", "--request") || args.each_cons(2).find { |arg, _| arg.match?(/\A-\w+\z/) && curl_letters(arg).last == "X" }&.last
    method ||= args.filter_map { |arg| arg[/\A-\w*X(\w+)\z/, 1] }.first
    writes = method ? method.match?(/\A(?:POST|PUT|PATCH)\z/i) : letters.intersect?(%w[d F T]) || args.any? { |arg| arg.match?(/\A--(?:data|json|form|upload-file)/) }
    api_write(args, "curl") if writes
  end

  # The options in "-sSX": up to the first that takes a value.
  def curl_letters(arg)
    letters = arg[/\A-([a-zA-Z]+)/, 1].to_s.chars
    stop = letters.index { |letter| CURL_VALUES.include?(letter) }
    stop ? letters.first(stop + 1) : letters
  end

  def option(args, *names)
    args.each_with_index do |arg, index|
      return args[index + 1].to_s if names.include?(arg)

      names.each { |name| return arg.delete_prefix("#{name}=") if arg.start_with?("#{name}=") }
    end
    nil
  end

  def api_write(args, what)
    return [:release, "#{what} to GitLab's Releases or tags"] if args.any? { |arg| arg.match?(%r{projects/.+/(?:releases|repository/tags)\b}) }

    [:image, "#{what} to a registry"] if args.any? { |arg| arg.match?(%r{/v2/.+/manifests/}) }
  end

  # A command or a script given to another machine, unless it only reads.
  def remote_change?(args, input)
    args = args.dup
    args.shift(args.first.match?(/\A-\w*[#{SSH_VALUES}]\z/) ? 2 : 1) while args.first.to_s.start_with?("-")
    remote = args.drop(1).join(" ")
    return !input.nil? if remote.empty?

    !input.nil? || ShellScript.commands(remote).any? { |command| (name = unwrap(command.words).first) && !REMOTE_READS.include?(File.basename(name)) }
  end

  def deploy_tool(name, args)
    found = words(args)
    dry = args.any? { |arg| arg.match?(/\A--dry-run(?:=(?!none)|\z)/) }
    verb = case name
           when "kubectl" then (found & %w[apply create replace patch set rollout get describe logs exec]).first
           when "helm" then (found & %w[upgrade install plugin repo template lint]).first
           when "kamal" then (found & %w[deploy redeploy setup rollback]).first
           when "cap" then found.find { |word| word.match?(/\Adeploy(?::|\z)/) }
           end
    return if verb.nil? || dry || %w[get describe logs exec plugin repo template lint].include?(verb)
    return if verb == "rollout" && !found.intersect?(%w[restart undo])

    [:deploy, "#{name} #{verb}"]
  end
end
