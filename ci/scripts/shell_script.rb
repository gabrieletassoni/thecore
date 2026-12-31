# frozen_string_literal: true

require "strscan"

# The simple commands of a shell script, as words, without running anything: enough of the shell's
# grammar to tell a command from a comment, a quoted text or a here-document (release_commands.rb).
# Variables stay as written. The commands of `$(...)`, backticks and subshells are in the list too.
class ShellScript
  # input: what `<<` or `<<<` gives to the command, :file with `<`, nil without any.
  Command = Struct.new(:words, :input)

  def self.commands(text) = new(text).commands

  def initialize(text)
    @text = StringScanner.new(text)
    @commands = []
    @heredocs = [] # [command, delimiter] whose body starts at the next line.
  end

  def commands
    parse until @text.eos?
    @commands
  end

  private

  # Up to the `)` of the subshell it was called for, or the end.
  def parse
    command = Command.new([], nil)
    word = nil
    target = nil # What the next word is, when not the command's: the file or text of a redirection.
    end_word = lambda do
      next if word.nil?

      if target == :text then command.input = word
      elsif target.nil? then command.words << word
      end
      word = target = nil
    end
    end_command = lambda do
      end_word.call
      @commands << command if command.words.any?
      command = Command.new([], nil)
    end

    until @text.eos?
      if @text.skip(/\\\n/) then next
      elsif @text.scan(/\\(.)/m) then word = "#{word}#{@text[1]}"
      elsif @text.scan(/'([^']*)'?/) then word = "#{word}#{@text[1]}"
      elsif @text.skip(/"/) then word = "#{word}#{quoted}"
      elsif (value = expansion) then word = "#{word}#{value}"
      elsif word.nil? && @text.skip(/#[^\n]*/) then next
      elsif @text.skip(/\n/)
        end_command.call
        read_heredocs
      elsif @text.skip(/[ \t\r]+/) then end_word.call
      elsif @text.skip(/<<</)
        end_word.call
        target = :text
      elsif @text.scan(/<<-?[ \t]*(["']?)([\w.-]+)\1/)
        end_word.call
        @heredocs << [command, @text[2]]
      elsif @text.skip(/&>>?|(?:>>|>\||>|<)&?/)
        word = nil if word&.match?(/\A\d\z/) # The descriptor of `2>`.
        end_word.call
        command.input = :file if @text.matched == "<"
        target = :file
      elsif @text.skip(/\(/)
        end_command.call
        parse
      elsif @text.skip(/\)/)
        end_command.call
        return
      elsif @text.skip(/&&|\|\|?|;+|&/) then end_command.call
      else word = "#{word}#{@text.scan(/[^\s\\'"$`#;&|<>()]+/) || @text.getch}"
      end
    end
    end_command.call
  end

  # The rest of a "..." text.
  def quoted
    value = +""
    until @text.eos? || @text.skip(/"/)
      value << if @text.scan(/\\(["\\$`])/) then @text[1]
               elsif @text.skip(/\\\n/) then ""
               else expansion || @text.scan(/[^"\\$`]+/) || @text.getch
               end
    end
    value
  end

  # `$(...)` and backticks add their commands to the list and leave a mark; `${...}` stays as written.
  def expansion
    if @text.skip(/\$\(/)
      parse
      "$(...)"
    elsif @text.scan(/`([^`]*)`?/)
      @commands.concat(ShellScript.commands(@text[1]))
      "$(...)"
    else @text.scan(/\$\{[^}]*\}?/)
    end
  end

  def read_heredocs
    @heredocs.each do |command, delimiter|
      body = @text.scan(/.*?^\t*#{Regexp.escape(delimiter)}[ \t]*$/m) || @text.rest.tap { @text.terminate }
      command.input = body.sub(/^.*\z/, "")
    end
    @heredocs.clear
  end
end
