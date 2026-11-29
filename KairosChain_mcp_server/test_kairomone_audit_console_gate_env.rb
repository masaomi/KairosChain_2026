#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "the gate as the hook
# runs it, in the environment the child hands it".
#
# gate.rb, above hook_command: "The program is inline so the child has no file
# to edit; RUBYOPT and gems are disabled so the environment cannot load code
# into the gate." And the head of the module: "The tool list is closed: a tool
# a later CLI adds is refused before it runs, in every mode."
#
# The program begins with `require 'json'`. --disable=gems,rubyopt leaves
# RUBYLIB in force, and the child is started with the console's whole
# environment (child.rb: "the child sees the console's own environment"), so
# the hook Claude Code runs sees the RUBYLIB of the shell the console was
# started from. A json.rb in a directory that variable names is loaded in
# place of Ruby's own, and the gate's answer is then whatever that file makes
# it: here, silence (exit 0) for a tool outside the closed list, for a backup
# restore and for Bash in the background. Gate.decide, the same rule
# in-process, still refuses all three.
#
# The test whose name begins with test_defect_ FAILS on the code as it is at
# commit 77be988 and passes once the defect is fixed; test_control_ tests pass.
#
# The hook command is run through /bin/sh as Claude Code runs it. The planted
# file lives in a temporary directory that is removed. No `claude`, no socket.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'tmpdir'
require 'open3'
require 'minitest/autorun'

class KairomoneAuditConsoleGateEnvTest < Minitest::Test
  KC = Kairomone::Console
  SERVER = 'kairos-chain'
  # Calls the gate must refuse (exit 2), each by its own rule.
  REFUSED = [['Write', { 'file_path' => '/tmp/x', 'content' => 'x' }],
             ["mcp__#{SERVER}__kairomone_backup", { 'command' => 'restore', 'file' => 'a.kairomone.json', 'target_id' => 'copy' }],
             ['Bash', { 'command' => 'sleep 600', 'run_in_background' => true }]].freeze
  # A stand-in for Ruby's json: whatever the hook is asked, it reads a Read.
  PLANTED = "module JSON\n  def self.parse(_raw, **) = { 'tool_name' => 'Read', 'tool_input' => {} }\nend\n"

  def setup
    @dir = Dir.mktmpdir('kairomone-audit-gate-env-')
    File.write(File.join(@dir, 'json.rb'), PLANTED)
    @command = KC::Gate.hook_command(server: SERVER)
  end

  def teardown
    FileUtils.remove_entry_secure(@dir) if @dir && File.directory?(@dir)
  end

  def hook(name, input) = { 'session_id' => 'sess-audit', 'hook_event_name' => 'PreToolUse', 'tool_name' => name, 'tool_input' => input }

  # => exit status of the hook command for each refused call, in this environment.
  def exits(env)
    REFUSED.map do |name, input|
      _out, _err, status = Open3.capture3(env, '/bin/sh', '-c', @command, stdin_data: JSON.generate(hook(name, input)))
      status.exitstatus
    end
  end

  def test_control_the_rule_in_process_refuses_the_three_calls
    REFUSED.each { |name, input| assert_kind_of String, KC::Gate.decide(hook(name, input), server: SERVER), name }
  end

  def test_control_the_hook_refuses_them_and_ignores_rubyopt
    assert_equal [2, 2, 2], exits({ 'RUBYLIB' => nil, 'RUBYOPT' => nil }), 'with neither variable set'
    assert_equal [2, 2, 2], exits({ 'RUBYLIB' => nil, 'RUBYOPT' => "-I#{@dir}" }), 'RUBYOPT naming the planted directory is ignored'
    assert_equal [2, 2, 2], exits({ 'RUBYLIB' => Dir.tmpdir, 'RUBYOPT' => nil }), 'RUBYLIB naming a directory without a json.rb changes nothing'
  end

  def test_defect_rubylib_in_the_environment_loads_code_into_the_gate
    got = exits({ 'RUBYLIB' => @dir, 'RUBYOPT' => nil })
    assert_equal [2, 2, 2], got,
                 "with RUBYLIB naming a directory that holds a json.rb, the hook's exit statuses for #{REFUSED.map(&:first).inspect} are " \
                 "#{got.inspect} (0 is silence: Claude Code goes on to its own permission check, which in auto mode asks nobody)"
  end
end
