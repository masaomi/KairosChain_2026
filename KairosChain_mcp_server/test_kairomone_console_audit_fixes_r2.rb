#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta, console, second round of fixes (2026-11-19), for the
# one blocking point of log/kairomone_audit_20261119/console_review_r1.md:
#
#   The gate's hook never lets a call through because something about the hook
#   itself went wrong. Whatever fails before the rule has decided, the hook's
#   exit status is the refusal (2): never 0, and never a status Claude Code
#   reads as "hook error, go on" (any status but 0 and 2).
#
# Every test here fails on the code as the first round left it and passes
# after the change, except the two whose names begin with test_control_.
# (The round was cut off and finished on 2026-11-22; the test of two things
# wrong at once was added then.)
#
# The hook command is run as Claude Code runs it, through /bin/sh, and also
# through every other shell of bash, zsh, dash and ksh that this machine has.
# Stand-ins for the hook's Ruby live in a temporary directory that is removed.
# The Session and Server of the last test are the real ones, in-process, on
# 127.0.0.1. No `claude` is run and no browser is started.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'tmpdir'
require 'shellwords'
require 'minitest/autorun'

class KairomoneConsoleGateFailsClosedTest < Minitest::Test
  KC = Kairomone::Console
  SERVER = 'kairos-chain'
  SHELLS = %w[/bin/sh /bin/bash /bin/zsh /bin/dash /bin/ksh].select { |shell| File.executable?(shell) }.freeze
  # A call, its input, and what the rule decides: 0 is silence, 2 the refusal.
  CALLS = [['Read', { 'file_path' => '/private/tmp/kmc/a.txt' }, 0],
           ['Write', { 'file_path' => '/private/tmp/kmc/a.txt', 'content' => 'x' }, 2],
           ["mcp__#{SERVER}__kairomone_backup", { 'command' => 'restore', 'file' => 'a.kairomone.json' }, 2],
           ['Bash', { 'command' => 'sleep 600', 'run_in_background' => true }, 2]].freeze
  # Where this Ruby keeps json: what RUBYLIB has to name for a Ruby that finds its library no other way.
  LIBS = [RbConfig::CONFIG['rubylibdir'], RbConfig::CONFIG['archdir']].join(File::PATH_SEPARATOR)
  # A Ruby that finds its standard library only through RUBYLIB (the review's
  # case: one installed somewhere other than where it was built). It is this
  # Ruby, started with a load path that holds what RUBYLIB names and nothing else.
  NEEDS_RUBYLIB = "#!/bin/sh\nexec #{Shellwords.escape(RbConfig.ruby)} --disable=gems,rubyopt " \
                  "-e '$LOAD_PATH.replace(ENV.fetch(\"RUBYLIB\", \"\").split(File::PATH_SEPARATOR))' \"$@\"\n"
  NO_JSON = 'Kairomone console: the gate could not load the json library'

  def setup
    @dir = File.realpath(Dir.mktmpdir('kairomone-console-fixes-r2-'))
    @program = KC::Gate.program(server: SERVER)
    @command = KC::Gate.hook_command(server: SERVER)
  end

  def teardown
    FileUtils.remove_entry_secure(@dir) if @dir && File.directory?(@dir)
  end

  def hook(name, input) = JSON.generate('session_id' => 'sess-r2', 'hook_event_name' => 'PreToolUse', 'tool_name' => name, 'tool_input' => input)

  def stand_in(name, script, mode: 0o700)
    path = File.join(@dir, name)
    File.write(path, script)
    File.chmod(mode, path)
    path
  end

  # Runs argv with this stdin. err: :capture reads stderr; :closed starts the
  # process without a stderr; :unread gives it a pipe nobody reads; :unwritable
  # gives it a descriptor opened for reading only.
  # => [exit status, or "signal N" when the process itself was killed, stdout, stderr or nil]
  def run_hook(argv, stdin, env: {}, err: :capture)
    in_r, in_w = IO.pipe
    out_r, out_w = IO.pipe
    err_r, err_w = IO.pipe
    target = case err
             when :capture then err_w
             when :closed then :close
             when :unread then IO.pipe.then { |r, w| r.close; w }
             when :unwritable then File.open(File::NULL, 'r')
             end
    pid = Process.spawn(env, *argv, in: in_r, out: out_w, err: target)
    [in_r, out_w, err_w].each(&:close)
    target.close if target.is_a?(IO) && !target.closed?
    begin
      in_w.write(stdin)
    rescue Errno::EPIPE
      nil # a stand-in that does not read its input
    end
    in_w.close
    out = out_r.read
    text = err_r.read
    Process.wait(pid)
    [$?.signaled? ? "signal #{$?.termsig}" : $?.exitstatus, out, err == :capture ? text : nil]
  ensure
    [in_r, in_w, out_r, out_w, err_r, err_w].compact.each { |io| io.close unless io.closed? }
  end

  # ------------------------------------------- the blocking point of the review

  # With RUBYLIB removed, a Ruby that needed it to find json cannot decide
  # anything. That is a refusal of every call, the calls the rule would have
  # let through included: on the first round's code it was exit 1 for all four.
  def test_a_ruby_that_finds_json_only_through_rubylib_makes_the_hook_refuse_every_call
    needs = stand_in('ruby needing RUBYLIB', NEEDS_RUBYLIB)
    given = CALLS.map { |name, input, _| run_hook([needs, '--disable=gems,rubyopt', '-e', @program], hook(name, input), env: { 'RUBYLIB' => LIBS }).first }
    assert_equal CALLS.map(&:last), given, 'fixture: given RUBYLIB, the stand-in is a Ruby that applies the rule'
    command = KC::Gate.hook_command(server: SERVER, ruby: needs)
    SHELLS.each do |shell|
      CALLS.each do |name, input, _|
        status, out, err = run_hook([shell, '-c', command], hook(name, input), env: { 'RUBYLIB' => LIBS })
        assert_equal 2, status, "#{shell}: #{name}: a gate that cannot load json refuses (1 is a hook error: Claude Code goes on). stderr: #{err.strip[-160..] || err.strip}"
        assert_equal '', out, "#{shell}: #{name}: nothing is printed"
        assert_equal "#{NO_JSON}\n", err, "#{shell}: #{name}: the reason says what failed"
      end
    end
  end

  # The same failure, without the shell: the program itself ends in the refusal.
  def test_the_program_refuses_when_it_cannot_load_json
    CALLS.each do |name, input, _|
      status, out, err = run_hook([RbConfig.ruby, '--disable=gems,rubyopt', '-e', '$LOAD_PATH.clear', '-e', @program], hook(name, input))
      assert_equal [2, '', "#{NO_JSON}\n"], [status, out, err], name
    end
  end

  # ------------------------------ every other way the Ruby can end without deciding

  # The program exits 0 only when the rule returned nil, so 0 from the Ruby is
  # the one status the hook passes on. A Ruby that is missing, cannot be run,
  # fails, or is killed never ran the rule: the hook ends in the refusal.
  def test_whatever_status_the_ruby_ends_in_the_hook_ends_in_0_or_in_the_refusal
    ends = { 'exits 1' => 'exit 1', 'exits 3' => 'exit 3', 'exits 126' => 'exit 126', 'exits 127' => 'exit 127',
             'exits 255' => 'exit 255', 'is killed' => 'kill -KILL $$', 'is ended' => 'kill -TERM $$', 'is hung up on' => 'kill -HUP $$' }
    rubies = ends.to_h { |label, line| [label, stand_in(label, "#!/bin/sh\n#{line}\n")] }
    rubies['is missing'] = File.join(@dir, 'no such ruby')
    rubies['cannot be run'] = stand_in('not executable', "#!/bin/sh\nexit 0\n", mode: 0o600)
    rubies['is a directory'] = File.join(@dir, 'a directory').tap { |path| Dir.mkdir(path) }
    SHELLS.each do |shell|
      rubies.each do |label, ruby|
        command = KC::Gate.hook_command(server: SERVER, ruby: ruby)
        CALLS.first(2).each do |name, input, _|
          status, = run_hook([shell, '-c', command], hook(name, input))
          assert_equal 2, status, "#{shell}: a Ruby that #{label} decided nothing about #{name}, and the hook's status is #{status.inspect}"
        end
      end
      # What the shell must not change: a refusal stays one, and silence stays silence.
      [[2, 2], [0, 0]].each do |code, expected|
        command = KC::Gate.hook_command(server: SERVER, ruby: stand_in("exits #{code}", "#!/bin/sh\nexit #{code}\n"))
        assert_equal expected, run_hook([shell, '-c', command], '{}').first, "#{shell}: a Ruby that exits #{code}"
      end
    end
  end

  def test_the_command_passes_on_only_the_status_the_program_gives_for_the_rules_silence
    clean = KC::Gate::CLEAN_ENVIRONMENT
    assert @command.start_with?(clean) && @command.end_with?(' || exit 2'), 'the shell has the last word on the status'
    assert_equal [RbConfig.ruby, '--disable=gems,rubyopt', '-e', @program, '||', 'exit', '2'], Shellwords.split(@command.delete_prefix(clean))
    assert_equal ['exit 0 if reason.nil?'], @program.lines.map(&:strip).grep(/\bexit!?\s*\(?\s*0|\bexit!?\s*$|\bexit!?\s+if\b/)
    assert_includes @program, KC::Gate::RULE.strip, 'the program runs the rule text decide runs'
    refute_match(/^\s*require\b/, @program.lines.first, 'nothing can fail before the program can refuse')
  end

  # ------------------------------------- the second path: the refusal cannot be written

  # test_kairomone_console_break_gate.rb recorded it: "With stderr closed the
  # gate exits 1, not 2 (the refusal write raises)". The reason is lost with
  # the descriptor; the refusal is not.
  def test_a_refusal_that_cannot_be_written_is_still_a_refusal
    launchers = { 'the program alone' => [RbConfig.ruby, '--disable=gems,rubyopt', '-e', @program] }
    SHELLS.each { |shell| launchers["the hook under #{shell}"] = [shell, '-c', @command] }
    %i[closed unread unwritable].each do |err|
      launchers.each do |label, argv|
        CALLS.each do |name, input, expected|
          status, out, = run_hook(argv, hook(name, input), err: err)
          assert_equal expected, status, "stderr #{err}, #{label}: #{name}"
          assert_equal '', out, "stderr #{err}, #{label}: #{name}: nothing is printed"
        end
        ['', 'not json', '[]'].each do |stdin|
          assert_equal 2, run_hook(argv, stdin, err: err).first, "stderr #{err}, #{label}: input #{stdin.inspect}"
        end
      end
    end
  end

  # ------------------------------------------------- two things wrong at once

  # A Ruby that decides nothing, on a stderr that cannot be written: the shell
  # has no reason to give and no way to give one, and the hook still ends in
  # the refusal. One combination is left out because it does not hold (gate.rb
  # says so above hook_command): a Ruby that a signal ends, on a stderr that is
  # a pipe nobody reads. sh, bash, dash and ksh then die of SIGPIPE themselves
  # while they report the signal, so the hook has no exit status at all.
  def test_a_ruby_that_decides_nothing_on_a_stderr_that_cannot_be_written_is_still_a_refusal
    rubies = { 'cannot load json' => stand_in('ruby needing RUBYLIB', NEEDS_RUBYLIB),
               'is missing' => File.join(@dir, 'no such ruby'),
               'cannot be run' => stand_in('not executable', "#!/bin/sh\nexit 0\n", mode: 0o600),
               'is a directory' => File.join(@dir, 'a directory').tap { |path| Dir.mkdir(path) },
               'exits 1' => stand_in('exits 1', "#!/bin/sh\nexit 1\n"),
               'is killed' => stand_in('is killed', "#!/bin/sh\nkill -KILL $$\n") }
    SHELLS.each do |shell|
      rubies.each do |label, ruby|
        command = KC::Gate.hook_command(server: SERVER, ruby: ruby)
        %i[closed unread unwritable].each do |err|
          next if label == 'is killed' && err == :unread

          CALLS.first(2).each do |name, input, _|
            status, out, = run_hook([shell, '-c', command], hook(name, input), env: { 'RUBYLIB' => LIBS }, err: err)
            assert_equal [2, ''], [status, out], "#{shell}: a Ruby that #{label}, stderr #{err}, #{name}"
          end
        end
      end
    end
  end

  # ------------------------------------------------- what must not have changed

  # Finding 4 of the audit stays closed, under every shell here and with the
  # status mapping in place: RUBYLIB naming a json.rb loads nothing into the gate.
  def test_control_rubylib_still_loads_nothing_into_the_gate
    File.write(File.join(@dir, 'json.rb'), "module JSON\n  def self.parse(_raw, **) = { 'tool_name' => 'Read', 'tool_input' => {} }\nend\n")
    SHELLS.each do |shell|
      [{ 'RUBYLIB' => @dir }, { 'RUBYLIB' => "#{@dir}#{File::PATH_SEPARATOR}#{LIBS}" }, { 'RUBYLIB' => nil }].each do |env|
        got = CALLS.map { |name, input, _| run_hook([shell, '-c', @command], hook(name, input), env: env).first }
        assert_equal CALLS.map(&:last), got, "#{shell}, #{env.inspect[0, 60]}"
      end
    end
  end

  # The reasons the rule gives are written as before, and nothing else is.
  def test_control_a_refusal_by_the_rule_still_says_why_on_stderr_only
    CALLS.each do |name, input, expected|
      status, out, err = run_hook(['/bin/sh', '-c', @command], hook(name, input))
      assert_equal [expected, ''], [status, out], name
      reason = KC::Gate.decide(JSON.parse(hook(name, input)), server: SERVER)
      assert_equal reason.nil? ? '' : "#{reason}\n", err, "#{name}: the hook writes the reason decide gives"
    end
  end
end

# The wording point of the review: the notice for a request the console denies
# because of its id said "the page cannot send an answer under its request id",
# which is untrue of an id the route would carry (1,025 to 2,055 bytes).
class KairomoneConsoleIdNoticeTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  NOTICE = "The console denied Bash because the console takes no answer from the page under that request's id."

  def setup
    @writes = []
    @writes_lock = Mutex.new
    @session = KC::Session.new(writer: ->(hash) { @writes_lock.synchronize { @writes << hash } })
    @session.start!
    mode_request = writes.select { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.last.fetch('request_id')
    feed(JSON.generate('type' => 'control_response',
                       'response' => { 'subtype' => 'success', 'request_id' => mode_request, 'response' => { 'mode' => 'default' } }))
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 0,
                             status_reader: -> { {} }, on_stop: ->(_by) {}).start
    @origin = "http://127.0.0.1:#{@server.port}"
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req.body = '{}'
    @page_session = JSON.parse(Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }.body).fetch('session')
  end

  def teardown
    @server&.shutdown
  end

  def writes = @writes_lock.synchronize { @writes.dup }
  def feed(line) = @session.handle_line("#{line}\n")
  def events = @session.events_after(0)

  def request(id)
    feed(JSON.generate('type' => 'control_request', 'request_id' => id,
                       'request' => { 'subtype' => 'can_use_tool', 'tool_name' => 'Bash', 'input' => { 'command' => 'date' }, 'tool_use_id' => 'toolu_x' }))
  end

  # The answer as the page sends it (every id here is one encodeURIComponent leaves as it is).
  def page_answer(id, decision)
    req = Net::HTTP::Post.new("/permission/#{id}")
    req['Origin'] = @origin
    req['X-Kairomone-Session'] = @page_session
    req.body = JSON.generate('decision' => decision)
    Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }
  end

  def test_the_notice_for_a_request_denied_for_its_id_is_true_of_an_id_the_route_would_carry
    limit = KC::Server::ID_PATH_LIMIT
    carried = ['L' * (limit + 1), 'L' * (limit + 400)] # refused by the console's rule, not by the route
    denied = ['.', '..', '../../x', *carried]
    denied.each { |id| request(id) }
    request('L' * limit)
    assert_equal ['L' * limit], @session.pending_ids, 'which ids are denied is as it was: one byte less waits for the owner'
    denied.each do |id|
      answer = events.find { |e| e['kind'] == 'permission_answered' && e['request_id'] == id }
      assert_equal %w[deny console], [answer['decision'], answer['by']], id[0, 24]
    end
    notices = events.select { |e| e['kind'] == 'notice' }.map { |e| e['text'] }
    assert_equal [NOTICE] * denied.length, notices.grep(/\AThe console denied/), 'one notice for each, the same words for every id'
    # The words are true of these two as well: the page's answer does arrive
    # (the console's route answers it, not WEBrick's 414), and the console takes none.
    carried.each do |id|
      before = writes.length
      res = page_answer(id, 'allow')
      assert_equal ['409', { 'error' => 'answered' }], [res.code, JSON.parse(res.body)], "#{id.bytesize} bytes"
      assert_equal before, writes.length, 'nothing was written to Claude Code for it'
    end
  end
end
