#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta, console: inputs of the kinds the audit of 2026-11-19
# found (log/kairomone_audit_20261119/console_findings.md) that its own tests
# (test_kairomone_audit_console_*.rb) do not reach. Each test names the finding
# whose fix it covers and the kind of input.
#
# The Session, Secret and Server are the real ones, in-process, on 127.0.0.1.
# No `claude` is run and no browser is started. The hook command is run through
# /bin/sh as Claude Code runs it, with a stand-in for its Ruby that lives in a
# temporary directory that is removed.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'socket'
require 'tmpdir'
require 'open3'
require 'minitest/autorun'

class KairomoneConsoleAuditFixesTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  SERVER = 'kairos-chain'

  def setup
    @writes = []
    @writes_lock = Mutex.new
    @stops = Queue.new
    @session = KC::Session.new(writer: ->(hash) { @writes_lock.synchronize { @writes << hash } })
    @session.start!
    feed('type' => 'control_response',
         'response' => { 'subtype' => 'success', 'request_id' => mode_request_id, 'response' => { 'mode' => 'default' } })
    assert @session.accepting?, 'fixture: the asking echo opened the box'
  end

  def teardown
    @sockets&.each { |s| s.close unless s.closed? }
    @server&.shutdown
  end

  def writes = @writes_lock.synchronize { @writes.dup }
  def feed(line) = @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line, max_nesting: false)}\n")
  def events = @session.events_after(0)
  def kinds = events.map { |e| e['kind'] }
  def notices = events.select { |e| e['kind'] == 'notice' }.map { |e| e['text'] }
  def mode_request_id = writes.select { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.last.fetch('request_id')
  def interrupts = writes.count { |w| w.dig('request', 'subtype') == 'interrupt' }
  def denials = writes.select { |w| w['type'] == 'control_response' && w.dig('response', 'response', 'behavior') == 'deny' }
  def denied_ids = denials.map { |w| w.dig('response', 'request_id') }
  def shown_ids = events.select { |e| e['kind'] == 'permission_request' }.map { |e| e['request_id'] }
  def answered_by(id) = events.find { |e| e['kind'] == 'permission_answered' && e['request_id'] == id }&.fetch('by')

  def can_use(id_json, input_json: '{"command":"date"}', name_json: '"Bash"')
    %({"type":"control_request","request_id":#{id_json},"request":{"subtype":"can_use_tool","tool_name":#{name_json},) +
      %("input":#{input_json},"tool_use_id":"toolu_x"}})
  end

  def serve!
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 0,
                             status_reader: -> { {} }, on_stop: ->(by) { @stops << by }).start
    @host = "127.0.0.1:#{@server.port}"
    @origin = "http://#{@host}"
    @page_session = sign_in
  end

  def sign_in
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req.body = '{}'
    res = Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }
    assert_equal '200', res.code, res.body
    JSON.parse(res.body).fetch('session')
  end

  # JavaScript's encodeURIComponent, which the page applies to the id.
  def encode_uri_component(text) = text.b.gsub(/[^A-Za-z0-9\-_.!~*'()]/n) { |c| format('%%%02X', c.ord) }

  def page_answer(id, decision)
    req = Net::HTTP::Post.new("/permission/#{encode_uri_component(id)}")
    req['Origin'] = @origin
    req['X-Kairomone-Session'] = @page_session
    req.body = JSON.generate('decision' => decision)
    Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }
  end

  # ------------------------------------------------- findings 1 and 5: the id

  # Every id the Session leaves waiting is answered over the real route as the
  # page sends it, and every other was answered by the console, which says so.
  # (A browser's folding of "." and ".." is driven in the audit's own tests.)
  def test_every_request_left_waiting_can_be_answered_as_the_page_sends_it_and_the_rest_are_denied_by_the_console
    serve!
    limit = KC::Server::ID_PATH_LIMIT
    travel = ['req-1', "a\u0000b", '%2e%2e', '..%2F..', '...', './', '../stop', 'a/../../b', 'zz/../req-1', '依頼 2/α?#%+',
              'L' * limit, 'あ' * (limit / 9)]
    stay = ['.', '..', '../..', '../../x', 'a/../../../b', '/../../', 'L' * (limit + 1), 'あ' * ((limit / 9) + 1)]
    (travel + stay).each { |id| feed(can_use(JSON.generate(id))) }
    assert_equal travel, @session.pending_ids, 'the ids the route carries wait for the owner'
    stay.each do |id|
      assert_equal 'console', answered_by(id), "#{id[0, 24].inspect}: denied by the console"
      assert_includes denied_ids, id
    end
    # Reworded on 2026-11-19 (second round): the notice names the console's rule; "the page cannot send" was untrue of ids the route would carry.
    assert_equal stay.length, notices.count { |n| n.end_with?("because the console takes no answer from the page under that request's id.") }
    travel.each do |id|
      res = page_answer(id, 'deny')
      assert_equal '200', res.code, "#{id[0, 24].inspect}: #{res.body}"
      assert_equal id, denials.last.dig('response', 'request_id')
    end
    assert_empty @session.pending_ids
  end

  def test_the_length_the_route_takes_is_counted_as_the_page_encodes_the_id
    ['req-1', "tab\there", '依頼 2/α?#%+', "!~*'()-_.", "\u0000\u007f", '😀/..'].each do |id|
      encoded = encode_uri_component(id).bytesize
      padded = id + ('L' * (KC::Server::ID_PATH_LIMIT - encoded))
      assert KC::Server.carries?(padded), "#{id.inspect} padded to the limit"
      refute KC::Server.carries?("#{padded}L"), "#{id.inspect} padded one byte past the limit"
    end
    [nil, 42, '', ['req-1'], "\xED\xB0\x80".dup.force_encoding(Encoding::UTF_8), 'req-1'.encode(Encoding::UTF_16LE)].each do |id|
      refute KC::Server.carries?(id), id.inspect
    end
  end

  # An id that is not UTF-8 cannot be written back, whatever the request asks:
  # nothing is queued that the writer could not serialize, and the request with
  # the id the page would have been shown in its place is untouched.
  def test_a_control_request_whose_id_cannot_be_written_back_is_not_answered_and_queues_nothing
    feed(can_use('"���"', input_json: '{"command":"rm -rf ~/precious"}'))
    before = writes.length
    feed(can_use('"\udc00"'))
    feed('{"type":"control_request","request_id":"\udc00","request":{"subtype":"mcp_message"}}')
    feed('{"type":"control_cancel_request","request_id":"\udc00"}')
    assert_equal before, writes.length, 'nothing was written for an id no answer can name'
    assert_equal ['���'], @session.pending_ids
    assert_equal ['���'], shown_ids
    assert_equal 2, notices.count { |n| n.include?('whose id is not valid UTF-8') }
    assert_equal true, @session.stop!(by: :page)
    writes.each { |w| JSON.generate(w, max_nesting: false) } # what ChildProcess#write does with each
    assert_equal ['���'], denied_ids
  end

  # ------------------------------------------- finding 3: values the log refuses

  # The same raise as for a tool name, at the other places a record is written
  # in the middle of a change: a session id, a tool-use id, a control subtype.
  def test_a_value_that_is_not_utf8_is_left_out_of_the_log_wherever_a_record_is_written
    feed('{"type":"system","subtype":"init","permissionMode":"auto","session_id":"\udc00"}')
    assert_equal [true, 1], [kinds.include?('mode_mismatch'), interrupts], 'the turn is still compared with the confirmed mode'
    feed('{"type":"control_request","request_id":"req-sub","request":{"subtype":"\udc00"}}')
    assert_equal 'error', writes.last.dig('response', 'subtype'), 'a request of another kind is still refused in writing'
    feed('{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\udc00","content":"one"},' \
         '{"type":"tool_result","tool_use_id":"toolu_2","content":"two"}]}}')
    assert_equal %w[one two], events.select { |e| e['kind'] == 'tool_result' }.map { |e| e['content'] }
    refute(notices.any? { |n| n.include?('could not process a line') }, notices.inspect)
  end

  def test_no_log_value_makes_a_record_raise
    logged = []
    session = KC::Session.new(writer: ->(_hash) {}, log: ->(entry) { logged << entry })
    session.start!(session_id: 'abc'.encode(Encoding::UTF_16LE))
    assert_equal true, session.stop!(by: "\xFF".dup.force_encoding(Encoding::UTF_8))
    assert_equal [nil, nil], [logged.first['session_id'], logged.find { |e| e['event'] == 'stop' }['by']]
  end

  # -------------------------------------------------- finding 6: nesting depth

  def test_a_line_is_read_up_to_the_limit_and_one_deeper_is_said_to_be_too_deep
    limit = KC::Session::NESTING_LIMIT
    feed(can_use('"req-at-limit"', input_json: %({"note":#{'[' * (limit - 3)}#{']' * (limit - 3)}})))
    assert_equal ['req-at-limit'], @session.pending_ids
    feed(can_use('"req-too-deep"', input_json: %({"note":#{'[' * (limit - 2)}#{']' * (limit - 2)}})))
    assert_equal ['req-at-limit'], @session.pending_ids
    assert_match(/nested deeper than the console reads \(#{limit} levels\)/, notices.last)
    refute_includes notices.last, 'not JSON'
    reader = Thread.new { feed("#{'[' * 200_000}#{']' * 200_000}") }
    assert reader.join(20), 'a line of any depth is given up on without ending the thread that reads the stream'
    assert_nil reader.value
    assert_match(/nested deeper/, notices.last)
  end

  # The gate lets a call through whose input nests 99 levels (its hook input
  # is then 100 deep); the assistant's tool use for it is 103 levels deep.
  def test_the_tool_use_of_a_call_the_gate_lets_through_is_shown
    input = %({"note":#{'[' * 98}#{']' * 98}})
    hook = %({"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":#{input}})
    _out, _err, status = Open3.capture3(RbConfig.ruby, '--disable=gems,rubyopt', '-e', KC::Gate.program(server: SERVER), stdin_data: hook)
    assert_equal 0, status.exitstatus, 'fixture: the gate stays silent'
    feed(%({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_deep","name":"Read","input":#{input}}]}}))
    assert_equal [JSON.parse(input, max_nesting: false)], events.select { |e| e['kind'] == 'tool_use' }.map { |e| e['input'] }
  end

  # --------------------------------------- finding 7: a part that is no object

  def test_a_user_line_whose_message_is_any_value_but_an_object_is_a_foreign_turn_quoted_whole
    ['INJECTED', 42, true, ['INJECTED'], [{ 'type' => 'tool_result', 'tool_use_id' => 'toolu_1' }]].each do |body|
      setup
      feed('type' => 'user', 'isReplay' => true, 'message' => body)
      foreign = events.select { |e| e['kind'] == 'foreign_turn' }
      assert_equal [JSON.generate(body)], foreign.map { |e| e['text'] }, body.inspect
      assert_equal 1, interrupts, body.inspect
      refute @session.accepting?, body.inspect
    end
  end

  # The echo of an owner message is matched on the content of a message
  # object only: the same text as a bare message is not the console's turn.
  def test_a_bare_message_with_an_owner_messages_text_is_not_taken_for_its_echo
    assert_equal :accepted, @session.send_message('hello')
    feed('type' => 'user', 'isReplay' => true, 'message' => 'hello')
    assert_includes kinds, 'foreign_turn'
    assert_equal 1, interrupts
  end

  def test_the_echo_of_an_answer_whose_response_is_no_object_is_recorded_and_changes_nothing
    logged = []
    session = KC::Session.new(writer: ->(_hash) {}, log: ->(entry) { logged << entry })
    session.start!
    session.handle_line(can_use('"req-echo"'))
    assert_equal :ok, session.answer_permission('req-echo', 'deny')
    session.handle_line(JSON.generate('type' => 'control_response',
                                      'response' => { 'subtype' => 'success', 'request_id' => 'req-echo', 'response' => 'deny' }))
    assert_equal [nil], logged.select { |e| e['event'] == 'permission_echo' }.map { |e| e['behavior'] }
    refute(session.events_after(0).any? { |e| e['kind'] == 'notice' && e['text'].include?('could not process') })
  end

  # ------------------------------------------ finding 2: the other two routes

  def held_post(path, session)
    socket = TCPSocket.new('127.0.0.1', @server.port)
    (@sockets ||= []) << socket
    socket.write("POST #{path} HTTP/1.1\r\nHost: #{@host}\r\nOrigin: #{@origin}\r\nX-Kairomone-Session: #{session}\r\n" \
                 "Content-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n")
    socket
  end

  def finish(socket)
    socket.write('{}')
    socket.read.to_s[%r{\AHTTP/\d\.\d (\d{3})}, 1]
  end

  # /interrupt and /stop read their body the same way before they act.
  def test_an_interrupt_and_a_stop_that_were_waiting_for_their_bodies_do_nothing_once_the_session_is_revoked
    serve!
    feed(can_use('"req-1"'))
    held = %w[/interrupt /stop].to_h { |path| [path, held_post(path, @page_session)] }
    sleep 0.6 # the headers are read, the session is checked, and each route waits for its body
    fresh = sign_in # Enter at the console's terminal, and the owner opening the new URL
    assert_equal %w[403 403], held.values.map { |socket| finish(socket) }
    assert_equal [0, false, ['req-1']], [interrupts, @session.stopped?, @session.pending_ids]
    assert_nil @stops.pop(timeout: 0.3), 'the console script was not told to stop'
    @page_session = fresh
    held = %w[/interrupt /stop].to_h { |path| [path, held_post(path, fresh)] }
    sleep 0.3
    assert_equal %w[202 202], held.values.map { |socket| finish(socket) }, 'a body held back on a valid session still acts'
    assert_equal :page, @stops.pop(timeout: 2)
  end

  # ------------------------------------------------ finding 8: the events' last

  # A connection that asks after a number the Session has not reached is
  # pulled back to the latest, as before the fix.
  def test_a_poll_that_asks_ahead_of_the_session_is_told_the_latest_number
    serve!
    req = Net::HTTP::Get.new("/events?after=#{@session.last_seq + 1000}")
    req['X-Kairomone-Session'] = @page_session
    body = JSON.parse(Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }.body)
    assert_equal [[], @session.last_seq], [body['events'], body['last']]
  end

  # ---------------------------------------- finding 4: the gate's environment

  # Ruby searches RUBYLIB while it boots, before the gate's program runs, so
  # the variable has to be gone when the Ruby starts. The stand-in for the
  # Ruby says whether it was: 2 (the refusal) when not, 0 when it still is.
  def test_the_hook_starts_its_ruby_without_rubylib
    Dir.mktmpdir('kairomone-console-fixes-') do |dir|
      stand_in = File.join(dir, 'ruby stand-in')
      File.write(stand_in, "#!/bin/sh\nif [ \"${RUBYLIB+set}\" = set ]; then exit 0; fi\nexit 2\n")
      File.chmod(0o700, stand_in)
      command = KC::Gate.hook_command(server: SERVER, ruby: stand_in)
      [{ 'RUBYLIB' => dir }, { 'RUBYLIB' => '' }, { 'RUBYLIB' => nil }].each do |env|
        _out, _err, status = Open3.capture3(env, '/bin/sh', '-c', command, stdin_data: '{}')
        assert_equal 2, status.exitstatus, env.inspect
      end
    end
  end
end
