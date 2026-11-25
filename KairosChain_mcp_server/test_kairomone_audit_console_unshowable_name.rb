#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "a request whose tool
# name cannot be shown exactly".
#
# session.rb, on_control_request: "a request whose tool name or input cannot be
# shown exactly (text that is not UTF-8, a number JSON cannot write) waits for
# the owner like any other but can only be denied. It is registered before it
# is shown, so a stop denies it whatever becomes of its event."
#
# That holds for an input that is not UTF-8 (the test_control_ tests below) and
# not for a tool name that is not UTF-8: Session#token, which prepares a value
# for the console log, matches a regexp against it, and Ruby raises
# ArgumentError for a string that is not valid in its encoding. The raise comes
# in the middle of the change that was being made (resolve, stop!,
# on_control_request, report_mode), after the request was taken out of the
# pending map and the page was told, and before anything was written to the
# child or the rest of the change was done.
#
# Tests whose names begin with test_defect_ FAIL on the code as it is at commit
# 77be988 and pass once the defect is fixed; tests whose names begin with
# test_control_ pass and are the neighbouring correct case of each.
#
# The Session, Secret and Server are the real ones, in-process, on 127.0.0.1.
# No `claude` is run and no browser is started.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'minitest/autorun'

class KairomoneAuditConsoleUnshowableNameTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  # JSON text. \udc00 is a lone low surrogate: JSON allows the escape, and Ruby's
  # parser turns it into bytes that are not valid UTF-8.
  PLAIN_NAME = '"mcp__kairos-chain__kairomone_status"'
  UNSHOWABLE_NAME = '"mcp__kairos-chain__kairomone_\udc00"'
  PLAIN_INPUT = '{"command":"date"}'
  UNSHOWABLE_INPUT = '{"command":"echo \udc00"}'

  def setup
    @writes = []
    @writes_lock = Mutex.new
    @stops = Queue.new
    @session = KC::Session.new(writer: ->(hash) { @writes_lock.synchronize { @writes << hash } })
    @session.start!
    mode_id = writes.find { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.fetch('request_id')
    feed('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_id, 'response' => { 'mode' => 'default' } })
    assert @session.accepting?, 'fixture: the asking echo opened the box'
  end

  def teardown
    @server&.shutdown
  end

  def writes = @writes_lock.synchronize { @writes.dup }
  def feed(line) = @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line)}\n")
  def events = @session.events_after(0)
  def kinds = events.map { |e| e['kind'] }
  def answers = writes.select { |w| w['type'] == 'control_response' && w.dig('response', 'response', 'behavior') }
  def denied_ids = answers.select { |w| w.dig('response', 'response', 'behavior') == 'deny' }.map { |w| w.dig('response', 'request_id') }
  def allowed_ids = answers.select { |w| w.dig('response', 'response', 'behavior') == 'allow' }.map { |w| w.dig('response', 'request_id') }
  def interrupts = writes.count { |w| w.dig('request', 'subtype') == 'interrupt' }
  def told_answered = events.select { |e| e['kind'] == 'permission_answered' }.map { |e| e.values_at('request_id', 'decision', 'by') }

  # One can_use_tool line; the tool name and the input are JSON text, so that an
  # escape reaches the console's parser as Claude Code would write it.
  def ask!(id, name_json: PLAIN_NAME, input_json: PLAIN_INPUT)
    feed(%({"type":"control_request","request_id":"#{id}","request":{"subtype":"can_use_tool","tool_name":#{name_json},) +
         %("display_name":"Kairomone","input":#{input_json},"permission_suggestions":[],"tool_use_id":"toolu_#{id}"}}))
  end

  def shown(id) = events.find { |e| e['kind'] == 'permission_request' && e['request_id'] == id }

  # Whatever a call does, as a value: the result, or the error it raised.
  def outcome
    yield
  rescue StandardError => e
    e
  end

  def serve!
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 1,
                             status_reader: -> { {} }, on_stop: ->(by) { @stops << by }).start
    @origin = "http://127.0.0.1:#{@server.port}"
    res = post('/session', {}, 'X-Kairomone-Bootstrap' => @secret.issue_bootstrap)
    assert_equal '200', res.code, res.body
    @page_session = JSON.parse(res.body).fetch('session')
  end

  def post(path, body, headers = { 'X-Kairomone-Session' => @page_session })
    req = Net::HTTP::Post.new(path)
    req['Origin'] = @origin
    req['Content-Type'] = 'application/json'
    headers.each { |name, value| req[name] = value }
    req.body = JSON.generate(body)
    Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }
  end

  def stop_requested?
    @stops.pop(timeout: 2)
  end

  # ------------------------------------------------------------- controls

  def test_control_a_request_whose_input_is_not_utf8_waits_and_can_only_be_denied
    ask!('req-input', input_json: UNSHOWABLE_INPUT)
    assert_equal false, shown('req-input')['exact'], 'fixture: the input cannot be shown exactly'
    assert_equal ['req-input'], @session.pending_ids
    assert_equal :not_allowable, @session.answer_permission('req-input', 'allow')
    assert_equal :ok, @session.answer_permission('req-input', 'deny')
    assert_equal ['req-input'], denied_ids
    assert_empty @session.pending_ids
  end

  def test_control_a_stop_denies_every_pending_request_one_of_them_with_an_input_that_is_not_utf8
    ask!('req-1')
    ask!('req-2', input_json: UNSHOWABLE_INPUT)
    ask!('req-3')
    assert_equal true, outcome { @session.stop!(by: :page) }
    assert_equal %w[req-1 req-2 req-3], denied_ids.sort
    assert_empty @session.pending_ids
    assert_equal 1, interrupts
    assert_equal 'stopped', @session.accept_reason
  end

  def test_control_the_pages_stop_stops_the_console_and_denies_what_is_pending
    serve!
    ask!('req-1')
    ask!('req-2', input_json: UNSHOWABLE_INPUT)
    res = post('/stop', {})
    assert_equal '202', res.code, res.body
    assert_equal :page, stop_requested?
    assert_equal %w[req-1 req-2], denied_ids.sort
    assert_empty @session.pending_ids
  end

  def test_control_a_request_inside_a_foreign_turn_is_denied_also_with_an_input_that_is_not_utf8
    feed('type' => 'user', 'message' => { 'role' => 'user', 'content' => 'INJECTED' })
    assert_includes kinds, 'foreign_turn', 'fixture: a user line the console did not send is a foreign turn'
    ask!('req-foreign', input_json: UNSHOWABLE_INPUT)
    assert_empty @session.pending_ids
    assert_equal ['req-foreign'], denied_ids
  end

  def test_control_a_turn_reporting_another_mode_is_a_mismatch
    feed('type' => 'system', 'subtype' => 'init', 'permissionMode' => 'auto', 'session_id' => 'sess-audit')
    assert_includes kinds, 'mode_mismatch'
    assert_equal 1, interrupts
    refute @session.accepting?
  end

  # -------------------------------------------------------------- defects

  # "... waits for the owner like any other but can only be denied." The
  # owner's Deny takes the request out of the pending map and tells the page it
  # was denied by the owner, then raises before the denial is written: the
  # child is never answered, and nothing later can answer it (the request is no
  # longer pending, so a stop does not deny it either).
  def test_defect_the_owners_deny_of_a_request_whose_tool_name_is_not_utf8_never_reaches_the_child
    ask!('req-name', name_json: UNSHOWABLE_NAME)
    refute_equal true, shown('req-name')&.fetch('exact'), 'fixture: the request is not shown as one that can be allowed'
    result = outcome { @session.answer_permission('req-name', 'deny') }
    stop = outcome { @session.stop!(by: :page) }
    assert_equal ['req-name'], denied_ids,
                 "the owner's deny returned #{result.inspect}; the page was told #{told_answered.inspect}; " \
                 "a stop after it returned #{stop.inspect}; denials written to the child: #{denied_ids.inspect}"
  end

  # The same over HTTP, as the page sends it.
  def test_defect_the_pages_deny_of_such_a_request_is_answered_500_and_never_reaches_the_child
    serve!
    ask!('req-name', name_json: UNSHOWABLE_NAME)
    res = post('/permission/req-name', { 'decision' => 'deny' })
    assert_equal [false, ['req-name']], [res.code == '500', denied_ids],
                 "POST /permission/req-name {deny} was answered #{res.code} #{res.body}; the page was told #{told_answered.inspect}; " \
                 "still pending: #{@session.pending_ids.inspect}; [answered 500, denials written] are not [false, req-name]"
  end

  # "It is registered before it is shown, so a stop denies it whatever becomes
  # of its event" and, for every request, "a stop denies what is pending". With
  # one such request among those waiting, stop! raises when it reaches it: the
  # requests after it are not denied, the turn is not interrupted, and since
  # the session already counts as stopped a second stop does nothing.
  def test_defect_a_stop_does_not_deny_the_requests_waiting_behind_one_whose_tool_name_is_not_utf8
    ask!('req-1')
    ask!('req-2', name_json: UNSHOWABLE_NAME)
    ask!('req-3')
    first = outcome { @session.stop!(by: :page) }
    second = outcome { @session.stop!(by: :int) }
    assert_equal [%w[req-1 req-2 req-3], [], 1], [denied_ids.sort, @session.pending_ids, interrupts],
                 "stop! returned #{first.inspect}, a second stop! returned #{second.inspect}; " \
                 '[denials written, still pending, interrupts sent] are not [all three, none, one]'
  end

  # The 停止 button: the route answers 500, the console is never asked to stop
  # (the child keeps running), a request stays pending, and the owner's stop is
  # followed by an allow.
  def test_defect_the_pages_stop_neither_stops_the_console_nor_denies_what_is_pending
    serve!
    ask!('req-1')
    ask!('req-2', name_json: UNSHOWABLE_NAME)
    ask!('req-3')
    res = post('/stop', {})
    asked_to_stop = stop_requested?
    after = post('/permission/req-3', { 'decision' => 'allow' })
    assert_equal ['202', :page, [], []], [res.code, asked_to_stop, @session.pending_ids, allowed_ids],
                 "POST /stop was answered #{res.code} #{res.body}; an allow sent after it was answered #{after.code} #{after.body}; " \
                 '[status, what the console script was told, still pending, allows written] are not [202, :page, none, none]'
  end

  # A request inside a foreign turn is denied by the console and never offered
  # to the owner (on_control_request: "it belongs to a turn the console did not
  # start"). The raise comes before that check, so this one is left waiting on
  # the page as if the owner's own turn had asked for it.
  def test_defect_a_request_inside_a_foreign_turn_is_not_denied_when_its_tool_name_is_not_utf8
    feed('type' => 'user', 'message' => { 'role' => 'user', 'content' => 'INJECTED' })
    assert_includes kinds, 'foreign_turn', 'fixture: a user line the console did not send is a foreign turn'
    ask!('req-foreign', name_json: UNSHOWABLE_NAME)
    assert_equal [[], ['req-foreign']], [@session.pending_ids, denied_ids],
                 "[still pending, denials written] are not [none, req-foreign]; the page was told: " \
                 "#{events.last(2).map { |e| e.slice('kind', 'text', 'request_id') }.inspect}"
  end

  # The same raise in report_mode: a turn that reports a mode word the console
  # cannot log is not compared with the confirmed mode at all. The page is shown
  # the word as one that does not ask; the console goes on as if the turn had
  # reported the asking mode: no mismatch, no interrupt, messages accepted.
  def test_defect_a_turn_reporting_a_mode_word_that_is_not_utf8_is_not_a_mismatch
    feed('{"type":"system","subtype":"init","permissionMode":"\udc00","session_id":"sess-audit"}')
    mode = events.select { |e| e['kind'] == 'mode' }.last
    assert_equal false, mode['asking'], 'fixture: the page is shown a mode that does not ask'
    assert_equal [true, 1, false], [kinds.include?('mode_mismatch'), interrupts, @session.accepting?],
                 "[mismatch shown, interrupts sent, accepting messages] are not [true, 1, false]; the console still holds the mode " \
                 "as #{@session.mode_word.inspect} and told the page: #{events.last['text'].inspect}"
  end
end
