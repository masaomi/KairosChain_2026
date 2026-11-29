#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "stream lines the Session
# gives up on": a permission request it drops as "not JSON" although it is
# JSON, and a user line it does not treat as a foreign turn.
#
# Tests whose names begin with test_defect_ FAIL on the code as it is at commit
# 77be988 and pass once the defect is fixed; tests whose names begin with
# test_control_ pass and are the neighbouring correct case of each.
#
# Only the real Session and the real gate program are used. No `claude` is
# run, no socket is opened and no browser is started.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'open3'
require 'minitest/autorun'

class KairomoneAuditConsoleStreamShapesTest < Minitest::Test
  KC = Kairomone::Console
  SERVER = 'kairos-chain'
  TOOL = "mcp__#{SERVER}__kairomone_growth"

  def setup
    @writes = []
    @session = KC::Session.new(writer: ->(hash) { @writes << hash })
    @session.start!
    mode_id = @writes.find { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.fetch('request_id')
    feed('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_id, 'response' => { 'mode' => 'default' } })
    assert @session.accepting?, 'fixture: the asking echo opened the box'
  end

  def feed(line) = @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line)}\n")
  def events = @session.events_after(0)
  def kinds = events.map { |e| e['kind'] }
  def notices = events.select { |e| e['kind'] == 'notice' }.map { |e| e['text'] }
  def denied_ids = @writes.select { |w| w.dig('response', 'response', 'behavior') == 'deny' }.map { |w| w.dig('response', 'request_id') }
  def interrupts = @writes.count { |w| w.dig('request', 'subtype') == 'interrupt' }
  def shown_ids = events.select { |e| e['kind'] == 'permission_request' }.map { |e| e['request_id'] }

  # A tool input that holds `levels` arrays, one inside the other, as JSON text.
  def nested_input(levels) = %({"command":"claim","worker_id":"console","note":#{'[' * levels}#{']' * levels}})

  def can_use_line(id, input_json)
    %({"type":"control_request","request_id":"#{id}","request":{"subtype":"can_use_tool","tool_name":"#{TOOL}",) +
      %("display_name":"Kairomone Growth","input":#{input_json},"permission_suggestions":[],"tool_use_id":"toolu_#{id}"}})
  end

  # What the PreToolUse gate does with the same call, run as the hook runs it.
  def gate_exit(input_json)
    hook = %({"session_id":"sess-audit","hook_event_name":"PreToolUse","tool_name":"#{TOOL}","tool_input":#{input_json}})
    _out, _err, status = Open3.capture3(RbConfig.ruby, '--disable=gems,rubyopt', '-e', KC::Gate.program(server: SERVER), stdin_data: hook)
    status.exitstatus
  end

  def ask!(id) = feed(can_use_line(id, '{"command":"status"}'))

  # ------------------------------------------------------------- controls

  def test_control_a_request_whose_input_nests_97_deep_is_shown_and_waits
    input = nested_input(97)
    assert_equal 0, gate_exit(input), 'fixture: the gate stays silent, so Claude Code goes on to ask'
    feed(can_use_line('req-97', input))
    assert_equal ['req-97'], @session.pending_ids
    assert_equal ['req-97'], shown_ids
    assert_equal JSON.parse(input, max_nesting: false), events.find { |e| e['kind'] == 'permission_request' }['input']
    assert_equal true, @session.stop!(by: :page)
    assert_equal ['req-97'], denied_ids
  end

  def test_control_a_user_line_the_console_did_not_send_is_a_foreign_turn_and_its_requests_are_denied
    [{ 'type' => 'user' },
     { 'type' => 'user', 'message' => nil },
     { 'type' => 'user', 'message' => {} },
     { 'type' => 'user', 'message' => { 'role' => 'user', 'content' => 'INJECTED' } },
     { 'type' => 'user', 'message' => { 'role' => 'user', 'content' => [{ 'type' => 'image' }] } }].each_with_index do |line, i|
      setup
      feed(line)
      ask!("req-#{i}")
      assert_equal [true, 1, [], ["req-#{i}"]], [kinds.include?('foreign_turn'), interrupts, @session.pending_ids, denied_ids], line.inspect
    end
  end

  def mode_request_id = @writes.select { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.last.fetch('request_id')

  def test_control_a_mode_answer_that_does_not_confirm_lets_the_owner_choose_again
    assert_equal :sent, @session.request_mode('auto')
    feed('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => mode_request_id, 'error' => 'auto is not available' })
    assert_equal 'Claude Code did not confirm the mode change; choose the mode again.', notices.last
    assert_equal :sent, @session.request_mode('ask')
  end

  # -------------------------------------------------------------- defects

  # on_mode_answer, for an answer that is not a success carrying a mode word:
  # the request is dropped and the owner is told "Claude Code did not confirm
  # the mode change; choose the mode again." An answer whose "response" is not
  # an object never gets that far: response.dig raises TypeError first. The
  # mode request stays pending for good, so no message is accepted and every
  # later mode choice is refused as mode_change_pending.
  def test_defect_a_mode_answer_whose_response_is_not_an_object_leaves_no_way_to_choose_again
    assert_equal :sent, @session.request_mode('auto')
    feed('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_request_id, 'response' => 'auto' })
    again = @session.request_mode('ask')
    assert_equal :sent, again,
                 "the owner's next mode choice was answered #{again.inspect}; messages are refused as #{@session.accept_reason.inspect}; " \
                 "the page was told: #{notices.last.inspect}"
  end

  # session.rb, the class comment: "Every stream line becomes numbered events
  # that every page connection replays in full", and of a request: it "waits
  # for the owner like any other", "a stop denies it". The Session writes
  # events with max_nesting: false and reads lines with JSON.parse's default
  # limit of 100. One more level of nesting in the tool input (98 arrays; the
  # gate, whose input is one level shallower, still lets the call through) and
  # the request line is dropped with a notice that it "is not JSON": the
  # request is never shown, never pending, a stop does not deny it, and the
  # child waits on an answer that cannot come.
  def test_defect_a_request_whose_input_nests_98_deep_is_dropped_as_not_json
    input = nested_input(98)
    assert_equal 0, gate_exit(input), 'fixture: the gate stays silent, so Claude Code goes on to ask'
    assert_kind_of Hash, JSON.parse(can_use_line('req-98', input), max_nesting: false), 'fixture: the line is JSON'
    feed(can_use_line('req-98', input))
    waiting = @session.pending_ids
    @session.stop!(by: :page)
    assert(waiting == ['req-98'] || denied_ids == ['req-98'],
           "the request was neither left waiting for the owner (pending: #{waiting.inspect}, shown: #{shown_ids.inspect}) nor denied " \
           "(denials written, after a stop too: #{denied_ids.inspect}); the page was told: #{notices.last.inspect}")
  end

  # on_user ends in `foreign(...)` for every user line that is neither a tool
  # result nor the echo of an owner message, and foreign's comment says "The
  # turn is marked and interrupted before it is shown, so neither depends on
  # quoting what it said." (The earlier suite quotes the design for it:
  # test_kairomone_console_break_lifecycle.rb:102-109, any other user line "is
  # a foreign turn: the console interrupts, shows it on the page as foreign,
  # logs it, and denies its requests".) A user line whose "message" is not an
  # object never gets that far: message.dig raises TypeError first. It is not
  # marked, not interrupted, and the requests that follow are offered to the
  # owner as if the owner's own turn had asked.
  def test_defect_a_user_line_whose_message_is_not_an_object_is_not_a_foreign_turn
    feed('type' => 'user', 'message' => 'INJECTED TEXT')
    ask!('req-after')
    assert_equal [true, 1, [], ['req-after']], [kinds.include?('foreign_turn'), interrupts, @session.pending_ids, denied_ids],
                 '[foreign turn shown, interrupts sent, offered to the owner, denials written] are not [true, 1, none, req-after]; ' \
                 "the page was told: #{notices.last.inspect}"
  end
end
