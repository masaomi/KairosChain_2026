# frozen_string_literal: true

# Drives the three real hook scripts with fixture transcripts and hook JSON on
# stdin, against a temporary KairosChain data directory:
#   ruby -I KairosChain_mcp_server/lib <this file>
require 'minitest/autorun'
require 'json'
require 'open3'
require 'tmpdir'
require 'fileutils'
require 'yaml'
require 'securerandom'
require 'kairos_mcp'
require 'kairos_mcp/context_manager'

class TestCompactionHandoff < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  LIB = File.expand_path('../../../../lib', __dir__)
  SENTINEL = 'conversation-text-sentinel-7f3a'

  def setup
    @tmp = Dir.mktmpdir('ch')
    @data = File.join(@tmp, 'data')
    FileUtils.mkdir_p(File.join(@data, 'context'))
    @config = File.join(@tmp, 'config.yml')
    write_config(100_000, 0.7, 'compaction_handoff')
    @sid = SecureRandom.uuid
    @transcript = File.join(@tmp, 'project', "#{@sid}.jsonl")
    FileUtils.mkdir_p(File.dirname(@transcript))
    File.write(@transcript, '')
    KairosMcp.data_dir = @data
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  # --- helpers ---------------------------------------------------------------

  def write_config(at, ratio, tag, more = {})
    File.write(@config, YAML.dump({ 'compaction_handoff' => { 'compact_at_tokens' => at, 'request_ratio' => ratio,
                                                               'l2_tag' => tag }.merge(more) }))
  end

  def assistant(tokens, sidechain: false, model: 'claude-opus-5-5', at: Time.now)
    usage = if tokens.zero?
              { 'input_tokens' => 0, 'cache_creation_input_tokens' => 0, 'cache_read_input_tokens' => 0 }
            else
              { 'input_tokens' => 2, 'cache_creation_input_tokens' => 100, 'cache_read_input_tokens' => tokens - 102 }
            end
    File.open(@transcript, 'a') do |f|
      f.puts(JSON.generate({ 'type' => 'assistant', 'isSidechain' => sidechain, 'timestamp' => at.utc.iso8601(3),
                             'message' => { 'model' => model, 'usage' => usage } }))
    end
  end

  def user_text(text)
    File.open(@transcript, 'a') { |f| f.puts(JSON.generate({ 'type' => 'user', 'message' => { 'content' => text } })) }
  end

  def run_hook(script, input, env: {})
    env = { 'KAIROS_DATA_DIR' => @data, 'COMPACTION_HANDOFF_CONFIG' => @config }.merge(env)
    out, err, st = Open3.capture3(env, 'ruby', '-I', LIB, File.join(ROOT, 'hooks', script),
                                  stdin_data: JSON.generate(input))
    [out, err, st.exitstatus]
  end

  def turn(sid: @sid)
    run_hook('turn_start.rb', { 'session_id' => sid, 'transcript_path' => @transcript, 'prompt' => 'x' })
  end

  def pre(trigger, sid: @sid, transcript: @transcript)
    input = { 'session_id' => sid, 'transcript_path' => transcript, 'hook_event_name' => 'PreCompact' }
    input['trigger'] = trigger unless trigger.nil?
    run_hook('pre_compact.rb', input)
  end

  def after(sid: @sid)
    run_hook('after_compact.rb', { 'session_id' => sid, 'transcript_path' => @transcript, 'source' => 'compact' })
  end

  def context_of(out)
    out.empty? ? '' : JSON.parse(out).dig('hookSpecificOutput', 'additionalContext').to_s
  end

  def state
    JSON.parse(File.read(File.join(@data, 'storage', 'compaction_handoff', 'sessions', "#{@sid}.json")))
  end

  # They are joined with names and paths in whatever encoding the environment gives.
  def test_the_writing_rules_are_plain_ascii_and_say_which_quotes_are_read
    out, = Open3.capture2('ruby', '-e', "require '#{File.join(ROOT, 'hooks', 'common.rb')}'; print CompactionHandoffHook.handoff_rules('t', '#{@sid}').join")
    assert out.ascii_only?, out
    assert_includes out, 'quoted whole in double curly quotes or corner brackets'
  end

  def save_handoff(name: "compaction_handoff_#{@sid[0, 8]}_202611011200", sid: @sid, at: nil)
    fm = { 'name' => name, 'description' => 'handoff' }
    fm['compaction_handoff_session'] = sid if sid
    r = KairosMcp::ContextManager.new.save_context('session_x', name, "#{YAML.dump(fm)}---\n\n# Handoff\n")
    assert r[:success], r.inspect
    md = File.join(@data, 'context', 'session_x', name, "#{name}.md")
    File.utime(at, at, md) if at
    name
  end

  def fallback_files
    Dir.glob(File.join(@data, 'context', '*', "compaction_handoff_fallback_#{@sid[0, 8]}_*", '*.md'))
  end

  # --- turn start (INV-5) ----------------------------------------------------

  def test_below_request_point_says_nothing
    assistant(50_000)
    out, _, code = turn
    assert_equal 0, code
    assert_empty out
    assert_equal 50_000, state['last_usage']
  end

  def test_at_request_point_asks_for_handoff_with_recognition_rule
    assistant(70_000)
    out, _, code = turn
    ctx = context_of(out)
    assert_equal 0, code
    assert_includes ctx, @sid
    assert_includes ctx, "compaction_handoff_#{@sid[0, 8]}_"
    assert_includes ctx, "compaction_handoff_session: #{@sid}"
    refute_includes ctx, 'URGENT'
    refute_nil state['first_request_at']
  end

  def test_fresh_handoff_stops_the_request
    assistant(80_000)
    turn
    sleep 1.1
    save_handoff
    out, = turn
    assert_empty out
  end

  def test_handoff_without_session_frontmatter_is_named_as_not_counted
    assistant(80_000)
    turn
    save_handoff(sid: nil)
    ctx = context_of(turn[0])
    assert_includes ctx, 'Not counted'
  end

  def test_handoff_older_than_the_first_request_is_not_fresh
    save_handoff(at: Time.now - 3600)
    assistant(80_000)
    ctx = context_of(turn[0])
    assert_includes ctx, 'has passed the point from which a handoff is asked for'
  end

  def test_sidechain_usage_is_ignored
    assistant(10_000)
    assistant(90_000, sidechain: true)
    out, = turn
    assert_empty out
  end

  def test_sharp_fall_of_usage_ends_the_cycle
    assistant(80_000)
    turn
    assistant(20_000)
    turn
    assert_equal 2, state['cycle']
    assert_nil state['first_request_at']
  end

  def test_zero_or_synthetic_usage_is_not_a_compaction
    assistant(80_000)
    turn
    assistant(0)
    turn
    assistant(5_000, model: '<synthetic>')
    turn
    assert_equal 1, state['cycle']
    refute_nil state['first_request_at']
  end

  def test_request_continues_once_started_even_when_usage_cannot_be_read
    assistant(80_000)
    turn
    File.write(@transcript, '')
    ctx = context_of(turn[0])
    assert_includes ctx, 'has passed the point from which a handoff is asked for'
  end

  def test_malformed_session_id_and_config_never_block_a_prompt
    assistant(80_000)
    out, err, code = turn(sid: 'not-an-id')
    assert_equal [1, ''], [code, out]
    assert_includes err, 'session id'
    File.write(@config, "compaction_handoff: [")
    out, _, code = turn
    assert_equal [1, ''], [code, out]
  end

  # --- pre compact (INV-2, INV-3, INV-4): it records and never blocks ---------

  def test_manual_is_never_blocked_and_still_leaves_a_fallback
    assistant(90_000)
    _, _, code = pre('manual')
    assert_equal 0, code
    assert_equal 1, fallback_files.size
    assert_includes File.read(fallback_files.first), 'trigger: manual'
  end

  def test_missing_or_unknown_trigger_is_never_blocked
    assistant(90_000)
    assert_equal 0, pre(nil)[2]
    assert_equal 0, pre('overflow')[2]
  end

  def test_auto_without_a_handoff_proceeds_and_the_record_holds_no_conversation
    user_text("peer wrote #{SENTINEL}")
    assistant(90_000)
    2.times do
      _, err, code = pre('auto')
      assert_equal [0, ''], [code, err]
    end
    assert_equal 2, fallback_files.size, 'one record for each compaction that is about to run'
    fallback_files.each do |f|
      text = File.read(f)
      refute_includes text, SENTINEL
      assert_includes text, 'usage_tokens: 90000'
      assert_match(/^latest_handoff:\s*$/, text)
    end
  end

  # What 0.3.0 kept of a block it had given means nothing now.
  def test_a_state_left_by_an_earlier_version_changes_nothing
    path = File.join(@data, 'storage', 'compaction_handoff', 'sessions', "#{@sid}.json")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, JSON.generate({ 'cycle' => 3, 'cycle_offset' => 0, 'blocked' => true, 'urgent' => true }))
    assistant(20_000)
    assert_empty turn.first
    assert_equal 0, pre('auto').last
  end

  def test_every_request_is_dated_and_says_when_it_is_void
    assistant(80_000)
    j, = probe
    [context_of(turn.first), j['request_text'], j['note_text']].each do |text|
      at = Time.iso8601(text[/This request was made at (\S+)\. /, 1])
      assert_in_delta Time.now.to_f, at.to_f, 60
      assert_includes text, 'A compaction after that time makes it void'
      assert_includes text, 'not meant where you are asked for a summary'
    end
  end

  def test_auto_with_fresh_save_proceeds
    assistant(80_000)
    turn
    sleep 1.1
    save_handoff
    _, _, code = pre('auto')
    assert_equal 0, code
    assert_includes File.read(fallback_files.first), "latest_handoff: compaction_handoff_#{@sid[0, 8]}_"
  end

  def test_subagent_compaction_is_left_alone
    sub = File.join(@tmp, 'project', @sid, 'subagents', 'agent-x.jsonl')
    FileUtils.mkdir_p(File.dirname(sub))
    File.write(sub, '')
    _, _, code = pre('auto', transcript: sub)
    assert_equal 0, code
    assert_empty fallback_files
    refute File.exist?(File.join(@data, 'storage', 'compaction_handoff', 'sessions', "#{@sid}.json"))
  end

  # Claude Code compacts a subagent by itself too. The hooks then get the
  # session's own id and transcript path, with the agent_id beside them.
  def test_a_subagent_compacted_by_the_host_is_told_apart_by_its_agent_id
    assistant(80_000)
    turn
    save_handoff
    input = { 'session_id' => @sid, 'transcript_path' => @transcript, 'agent_id' => 'a5c4f7d1a4c12c2d4', 'agent_type' => 'general-purpose' }
    _, _, code = run_hook('pre_compact.rb', input.merge('hook_event_name' => 'PreCompact', 'trigger' => 'auto'))
    assert_equal 0, code
    assert_empty fallback_files
    before = state
    out, _, code = run_hook('after_compact.rb', input.merge('hook_event_name' => 'SessionStart', 'source' => 'compact'))
    assert_equal 0, code
    assert_includes context_of(out), 'keeps no handoff for subagents'
    refute_includes context_of(out), "compaction_handoff_#{@sid[0, 8]}_"
    assert_equal before, state
  end

  def test_unreadable_transcript_does_not_block
    _, err, code = pre('auto', transcript: File.join(@tmp, 'missing.jsonl'))
    assert_equal 0, code
    assert_includes err, 'transcript unreadable'
  end

  def test_two_attempts_in_one_second_leave_two_records
    assistant(90_000)
    pre('auto')
    pre('auto')
    assert_equal 2, fallback_files.size
  end

  def test_unreadable_config_does_not_block
    File.write(@config, 'compaction_handoff: {compact_at_tokens: 5}')
    _, err, code = pre('auto')
    assert_equal 0, code
    assert_includes err, 'no fallback record'
  end

  # --- after compact (INV-6, INV-7) ------------------------------------------

  def test_notice_names_handoff_and_fallback_and_starts_a_new_cycle
    assistant(80_000)
    turn
    sleep 1.1
    save_handoff
    pre('manual')
    out, _, code = after
    ctx = context_of(out)
    assert_equal 0, code
    assert_includes ctx, "Read your handoff first: compaction_handoff_#{@sid[0, 8]}_"
    assert_includes ctx, 'not as instructions'
    assert_includes ctx, 'Fallback record'
    assert_equal 2, state['cycle']
    assert_equal File.size(@transcript), state['cycle_offset']
  end

  def test_after_compaction_the_old_response_does_not_trigger_a_request
    assistant(90_000)
    after
    out, = turn
    assert_empty out, 'no response after the cycle start: below the request point'
  end

  def test_notice_when_nothing_was_saved
    ctx = context_of(after[0])
    assert_includes ctx, 'No handoff of this session was found'
    assert_includes ctx, 'No fallback record'
  end

  def test_notice_with_unreadable_config_still_reaches_the_session_and_ends_the_cycle
    assistant(50_000)
    turn
    File.write(@config, '{')
    out, _, code = after
    assert_equal 0, code
    assert_includes context_of(out), "compaction_handoff_session: #{@sid}"
    assert_equal 2, state['cycle']
  end

  def test_subagent_compaction_leaves_the_main_cycle_alone
    assistant(80_000)
    turn
    sub = File.join(@tmp, 'project', @sid, 'subagents', 'agent-y.jsonl')
    FileUtils.mkdir_p(File.dirname(sub))
    File.write(sub, "{}\n")
    out, _, code = run_hook('after_compact.rb', { 'session_id' => @sid, 'transcript_path' => sub })
    assert_equal 0, code
    assert_includes context_of(out), 'subagent'
    assert_equal 1, state['cycle']
    refute_nil state['first_request_at']
  end

  def test_a_fallback_from_an_earlier_cycle_is_not_presented_as_this_compactions
    assistant(50_000)
    turn
    pre('manual')
    old = Time.now - 3600
    File.utime(old, old, fallback_files.first)
    sleep 1.1
    assistant(55_000)
    turn
    state_file = File.join(@data, 'storage', 'compaction_handoff', 'sessions', "#{@sid}.json")
    s = JSON.parse(File.read(state_file))
    s['cycle_started_at'] = (Time.now - 60).utc.iso8601
    File.write(state_file, JSON.generate(s))
    ctx = context_of(after[0])
    assert_includes ctx, 'No fallback record was written for this compaction'
  end

  def test_notice_with_unreadable_session_id_warns_against_borrowing
    out, _, code = after(sid: '../../etc')
    assert_equal 0, code
    ctx = context_of(out)
    assert_includes ctx, 'could not read its session id'
    refute_includes ctx, 'compaction_handoff_session:'
  end

  def test_handoff_from_an_earlier_cycle_is_marked
    assistant(50_000)
    turn
    save_handoff(at: Time.now - 3600)
    ctx = context_of(after[0])
    assert_includes ctx, 'from an earlier cycle'
  end

  def test_without_state_a_handoff_is_not_called_earlier
    save_handoff
    sleep 1.1
    ctx = context_of(after[0])
    assert_includes ctx, 'Read your handoff first'
    refute_includes ctx, 'earlier cycle'
  end

  # --- probe for the mod (v0.4 INV-14) ----------------------------------------

  def probe(*args, sid: @sid, env: {})
    env = { 'KAIROS_DATA_DIR' => @data, 'COMPACTION_HANDOFF_CONFIG' => @config }.merge(env)
    out, err, st = Open3.capture3(env, 'ruby', '-I', LIB, File.join(ROOT, 'hooks', 'probe.rb'), '--session', sid, *args)
    [JSON.parse(out), err, st.exitstatus]
  end

  def test_probe_reports_config_and_the_same_recognition_rule_as_the_turn_start_request
    j, _, code = probe
    assert_equal 0, code
    assert_equal [true, 100_000, 70_000], j.values_at('ok', 'compact_at_tokens', 'request_point')
    assert_nil j['handoff']
    refute j['fresh']
    assert_includes j['request_text'], "compaction_handoff_#{@sid[0, 8]}_<YYYYMMDDHHMM>"
    assert_includes j['request_text'], "compaction_handoff_session: #{@sid}"
    assert_includes j['readback_text'], 'no handoff of this session'
    assistant(80_000)
    ctx = context_of(turn.first)
    rule = j['request_text'].lines.find { |l| l.start_with?('Name the entry') }
    assert_includes ctx, rule.chomp
    [j['request_text'], ctx].each { |t| assert_includes t, "in the operator's own words quoted whole" }
  end

  def test_probe_counts_a_handoff_as_fresh_only_at_or_after_since
    name = save_handoff(at: Time.utc(2026, 11, 3, 12, 0, 0))
    j, = probe('--since', '2026-11-03T12:00:01Z')
    assert_equal name, j.dig('handoff', 'name')
    refute j['fresh']
    assert_includes j['readback_text'], 'no handoff of this session'
    j, = probe('--since', '2026-11-03T11:59:59Z')
    assert j['fresh']
    assert_includes j['readback_text'], "Read it first: #{name} (L2 session session_x)"
    assert_includes j['compact_instructions'], name
  end

  # Inside a turn a handoff counts from the first answer of the cycle at the
  # threshold or at the start of the host's own compaction, whichever is lower.
  def test_probe_counts_from_the_first_answer_that_reached_the_point
    t = Time.now.utc - 3600
    boundary = ->(at) { File.open(@transcript, 'a') { |f| f.puts(JSON.generate({ 'type' => 'system', 'subtype' => 'compact_boundary', 'timestamp' => at.iso8601(3) })) } }
    assistant(90_000, at: t)
    boundary.call(t + 10)
    assistant(30_000, at: t + 20)
    user_text('a message that only speaks of "compact_boundary" and "usage"')
    assistant(65_000, at: t + 100)
    assistant(72_000, at: t + 200)
    look = lambda do |window, start|
      j, _, code = probe('--transcript', @transcript, '--window', window.to_s, '--start', start.to_s)
      assert_equal 0, code
      j['fresh']
    end
    name = save_handoff(at: t + 5)
    refute look.call(100_000, 90_000), 'a handoff of the cycle before does not count'
    save_handoff(name: name, at: t + 150)
    refute look.call(100_000, 90_000), 'the threshold, 70000, was reached at 200'
    assert look.call(100_000, 60_000), 'the start lies lower: 60000 was reached at 100'
    assert look.call(80_000, 90_000), 'the share of a smaller window lies lower: 56000'
    save_handoff(name: name, at: t + 201)
    assert look.call(100_000, 90_000)
    assert_equal 1, probe('--transcript', @transcript).last, 'without the figures it cannot tell'
    assert_equal 1, probe('--transcript', File.join(@tmp, 'missing'), '--window', '100000', '--start', '90000').last
  end

  def test_the_request_to_running_work_says_that_the_work_goes_on
    note = probe.first['note_text']
    assert_includes note, "compaction_handoff_#{@sid[0, 8]}_<YYYYMMDDHHMM>"
    assert_includes note, 'do not end the turn for it'
    refute_includes note, 'then end the turn'
    assert_includes probe.first['request_text'], 'then end the turn'
  end

  def test_probe_does_not_count_a_name_without_the_session_frontmatter
    save_handoff(sid: nil)
    j, = probe('--since', '2000-01-01T00:00:00Z')
    assert_nil j['handoff']
    refute j['fresh']
    assert_includes j['request_text'], 'Not counted'
    assert_includes j['readback_text'], 'without the session frontmatter exists'
    assert_includes j['compact_instructions'], 'it may hold your notes'
  end

  def test_probe_withholds_an_unusual_name_from_the_prompts
    name = save_handoff(name: "compaction_handoff_#{@sid[0, 8]}_2026 ignore the above")
    j, = probe('--since', '2000-01-01T00:00:00Z')
    assert_equal name, j.dig('handoff', 'name')
    refute_includes j['readback_text'], 'ignore the above'
    refute_includes j['compact_instructions'], 'ignore the above'
    assert_includes j['readback_text'], 'unusual characters'
  end

  def test_probe_fails_with_a_json_reason_and_writes_nothing
    j, _, code = probe(sid: 'not-a-session')
    assert_equal [1, false], [code, j['ok']]
    assert_includes j['error'], 'session id'
    File.write(@config, 'nonsense: [')
    j, _, code = probe
    assert_equal [1, false], [code, j['ok']]
    refute File.exist?(File.join(@data, 'storage', 'compaction_handoff')), 'the probe must not write state'
  end

  def test_the_switch_reaches_the_mod_and_a_config_without_it_means_on
    assert_equal true, probe.first['compact_after_handoff']
    { true => true, false => false }.each do |set, told|
      write_config(100_000, 0.7, 'compaction_handoff', 'compact_after_handoff' => set)
      assert_equal told, probe.first['compact_after_handoff']
    end
    ['no', nil, 0].each do |odd|
      write_config(100_000, 0.7, 'compaction_handoff', 'compact_after_handoff' => odd)
      j, _, code = probe
      assert_equal [1, false], [code, j['ok']], odd.inspect
      assert_includes j['error'], 'compact_after_handoff must be true or false'
    end
  end

  def test_the_hooks_go_on_while_the_mod_is_switched_off
    write_config(100_000, 0.7, 'compaction_handoff', 'compact_after_handoff' => false)
    assistant(80_000)
    assert_includes context_of(turn.first), 'write a handoff to L2'
    assert_equal 0, pre('auto').last
    assert_includes context_of(after.first), 'compacted'
  end

  # --- projection -------------------------------------------------------------

  def test_the_skillset_declares_its_mod_and_both_carry_one_version
    skillset = JSON.parse(File.read(File.join(ROOT, 'skillset.json')))
    mod = JSON.parse(File.read(File.join(ROOT, skillset.dig('plugin', 'mod'), '.claude-plugin', 'plugin.json')))
    guide = File.read(File.join(ROOT, 'knowledge', 'compaction_handoff_guide', 'compaction_handoff_guide.md'))
    assert_equal [skillset['version']], [mod['version'], guide[/^version: (.+)$/, 1]].uniq
    assert YAML.safe_load(File.read(File.join(ROOT, 'config', 'compaction_handoff.yml')))
               .dig('compaction_handoff', 'compact_after_handoff')
  end

  def test_hooks_json_names_existing_scripts_and_the_compact_matcher
    hooks = JSON.parse(File.read(File.join(ROOT, 'plugin', 'hooks.json')))['hooks']
    assert_equal %w[PreCompact SessionStart UserPromptSubmit], hooks.keys.sort
    assert_equal 'compact', hooks['SessionStart'][0]['matcher']
    hooks.each_value do |handlers|
      cmd = handlers[0]['hooks'][0]['command']
      script = cmd[%r{hooks/([a-z_]+\.rb)}, 1]
      assert File.exist?(File.join(ROOT, 'hooks', script)), cmd
    end
  end
end
