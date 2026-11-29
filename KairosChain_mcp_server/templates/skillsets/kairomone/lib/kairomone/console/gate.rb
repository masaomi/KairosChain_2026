# frozen_string_literal: true

module Kairomone
  module Console
    # The PreToolUse gate. It only ever refuses (exit 2) or stays silent (exit
    # 0, no output); it never emits a decision, so it can narrow what Claude
    # Code would ask about but never grant anything. The tool list is closed:
    # a tool a later CLI adds is refused before it runs, in every mode.
    module Gate
      BUILTINS = %w[Bash Read Grep Glob ToolSearch].freeze
      # kairomone_backup is admitted only for these commands: restores are done
      # in a terminal session, and a command added later is refused, not passed.
      BACKUP_COMMANDS = %w[create verify].freeze
      INPUT_LIMIT = 4 * 1024 * 1024
      # What the hook command runs before its Ruby (see hook_command).
      CLEAN_ENVIRONMENT = 'unset RUBYLIB || exit 2; '
      # What it runs after its Ruby: any status of the Ruby but 0 becomes the
      # refusal (see hook_command).
      REFUSE_OTHERWISE = ' || exit 2'

      # One rule text, run in two places: decide evaluates it in-process and
      # program embeds it verbatim in the hook, so the two cannot drift.
      RULE = <<~'RUBY'
        lambda do |input, server, builtins, backup_commands|
          next 'Kairomone console: the hook input is not a JSON object' unless input.is_a?(Hash)
          name = input['tool_name']
          next 'Kairomone console: the hook input names no tool' unless name.is_a?(String) && !name.empty?
          shown = name[0, 128].gsub(/[^\w.:-]/, '?')
          args = input.key?('tool_input') ? input['tool_input'] : {}
          next "Kairomone console: the input for #{shown} is not an object" unless args.is_a?(Hash)
          prefix = "mcp__#{server}__kairomone_"
          if builtins.include?(name)
            next 'Kairomone console: Bash in the background is not available in this console' if name == 'Bash' && args['run_in_background']
            nil
          elsif name.start_with?(prefix) && name.length > prefix.length
            next nil unless name == "#{prefix}backup"
            next nil if backup_commands.include?(args['command'])
            'Kairomone console: only backup create and verify run here; restore from a terminal session'
          else
            "Kairomone console: tool #{shown} is not available in this console"
          end
        end
      RUBY
      RULE_LAMBDA = eval(RULE, binding, "#{__FILE__} (Gate::RULE)", 1) # rubocop:disable Security/Eval -- constant text above

      module_function

      # => nil (stay silent) or a String reason (refuse).
      def decide(hook_input, server:)
        RULE_LAMBDA.call(hook_input, server!(server), BUILTINS, BACKUP_COMMANDS)
      end

      # Source for `ruby -e`. Anything unexpected, including unreadable or
      # oversized input and a json library that cannot be loaded, is a
      # refusal, and it stays one (exit 2) when its reason cannot be written
      # to stderr. Exit 0 is reached only once the rule has returned nil.
      # What this text cannot catch, a Ruby that never gets as far as running
      # it, the shell turns into the refusal (see hook_command).
      def program(server:)
        <<~PROGRAM
          rule = #{RULE.strip}
          reason = begin
            require 'json'
            raw = $stdin.read(#{INPUT_LIMIT + 1}).to_s
            if raw.bytesize > #{INPUT_LIMIT}
              'Kairomone console: the hook input is too large'
            else
              rule.call(JSON.parse(raw), #{server!(server).dump}, #{BUILTINS.inspect}, #{BACKUP_COMMANDS.inspect})
            end
          rescue LoadError
            'Kairomone console: the gate could not load the json library'
          rescue Exception
            'Kairomone console: the hook input could not be read'
          end
          exit 0 if reason.nil?
          begin
            $stderr.write(reason.to_s + "\\n")
          rescue Exception
            nil
          end
          exit 2
        PROGRAM
      end

      # A shell command (Claude Code runs hook commands through a shell). The
      # program is inline so the child has no file to edit. RUBYOPT and gems
      # are disabled, and the shell removes RUBYLIB before the Ruby starts,
      # so the environment cannot load code into the gate through any of
      # them. No flag disables RUBYLIB, and removing it inside the program
      # would be too late: Ruby searches its directories while it boots (for
      # the encoding database) and again for `require 'json'`. If the shell
      # cannot remove it, the command refuses (exit 2). The dynamic loader's
      # own variables (LD_PRELOAD, DYLD_*) are not covered: they act on the
      # shell before it reads this command.
      #
      # The command ends in 0 only when the Ruby does, and the program exits
      # 0 only once the rule has decided to stay silent. Every other status
      # of the Ruby becomes the refusal: one that is missing, does not start,
      # is killed, or cannot load json would otherwise end in a status that
      # Claude Code reads as a hook error and goes on from. So a Ruby that
      # finds its standard library only through RUBYLIB makes the gate
      # refuse every call here; it does not make it let any through.
      #
      # Both steps around the Ruby are the shell's work, so they hold only
      # while the shell is itself. Its unset and exit must be its own (a bash
      # outside POSIX mode takes functions of those names from the
      # environment; a POSIX sh does not). And it must live to its last word:
      # sh, bash, dash and ksh are killed by SIGPIPE when they report a Ruby
      # that a signal ended on a stderr that is a pipe nobody reads.
      def hook_command(server:, ruby: RbConfig.ruby)
        "#{CLEAN_ENVIRONMENT}#{shell_quote(ruby)} --disable=gems,rubyopt -e #{shell_quote(program(server: server))}#{REFUSE_OTHERWISE}"
      end

      def flag_settings(server:, rules:)
        lists = %w[deny ask].to_h do |key|
          list = rules[key] || rules[key.to_sym] || []
          raise ArgumentError, "rules[#{key}] must be a list of strings" unless list.is_a?(Array) && list.all?(String)
          [key, list.dup]
        end
        { 'crossSessionInbound' => 'refuse',
          'autoMemoryEnabled' => false,
          'permissions' => lists,
          'hooks' => { 'PreToolUse' => [{ 'matcher' => '.*', 'hooks' => [{ 'type' => 'command', 'command' => hook_command(server: server) }] }] } }
      end

      def server!(server)
        raise ArgumentError, 'server must be 1-64 letters, digits, "_" or "-"' unless server.is_a?(String) && Project::SERVER_NAME.match?(server)
        server
      end

      def shell_quote(text)
        "'#{text.to_s.gsub("'") { "'\\''" }}'"
      end
    end
  end
end
