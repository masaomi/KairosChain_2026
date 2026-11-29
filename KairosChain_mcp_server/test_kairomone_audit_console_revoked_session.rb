#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "a POST that is still
# being sent when its session is revoked".
#
# server.rb, Secret: "Issuing a bootstrap revokes the session." Server: "every
# request must name this exact host and port, every POST this exact origin, and
# everything but the page itself and the bootstrap exchange needs the session
# secret." For the long poll the route checks the session a second time after
# its wait, "so every event returned was emitted while it was still valid"
# (the earlier suite's test_defect_a_revoked_session_receives_nothing_emitted_
# after_the_revocation). The POST routes check it once, when the request line
# and headers have arrived, and act after the body has: the time between the
# two is the client's to choose (WEBrick waits 30 s for each read, and a
# chunked body is as many reads as the client likes). A request that passed
# the check and holds its body back answers a permission, sends a message or
# switches the mode after the owner pressed Enter and the session it carries
# was revoked.
#
# Tests whose names begin with test_defect_ FAIL on the code as it is at commit
# 77be988 and pass once the defect is fixed; tests whose names begin with
# test_control_ pass and are the neighbouring correct case.
#
# The Session, Secret and Server are the real ones, in-process, on 127.0.0.1;
# the held requests are written on raw sockets. No `claude`, no browser.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'socket'
require 'minitest/autorun'

class KairomoneAuditConsoleRevokedSessionTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  INPUT = { 'command' => 'date', 'description' => 'Show the date' }.freeze

  def setup
    @writes = []
    @writes_lock = Mutex.new
    @session = KC::Session.new(writer: ->(hash) { @writes_lock.synchronize { @writes << hash } })
    @session.start!
    mode_id = writes.find { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.fetch('request_id')
    feed('type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_id, 'response' => { 'mode' => 'default' } })
    assert @session.accepting?, 'fixture: the asking echo opened the box'
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 1, status_reader: -> { {} }).start
    @host = "127.0.0.1:#{@server.port}"
    @origin = "http://#{@host}"
    feed('type' => 'control_request', 'request_id' => 'req-1',
         'request' => { 'subtype' => 'can_use_tool', 'tool_name' => 'Bash', 'display_name' => 'Bash', 'input' => INPUT, 'tool_use_id' => 'toolu_1' })
    assert_equal ['req-1'], @session.pending_ids, 'fixture: one request waits for the owner'
  end

  def teardown
    @sockets&.each { |s| s.close unless s.closed? }
    @server&.shutdown
  end

  def writes = @writes_lock.synchronize { @writes.dup }
  def feed(line) = @session.handle_line("#{JSON.generate(line)}\n")
  def allows = writes.select { |w| w.dig('response', 'response', 'behavior') == 'allow' }.map { |w| w.dig('response', 'request_id') }
  def messages_sent = writes.select { |w| w['type'] == 'user' }.map { |w| w.dig('message', 'content') }
  def modes_asked = writes.select { |w| w.dig('request', 'subtype') == 'set_permission_mode' }.map { |w| w.dig('request', 'mode') }.drop(1)

  # What the page does once: the bootstrap for a session.
  def sign_in
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req.body = '{}'
    res = Net::HTTP.start('127.0.0.1', @server.port) { |http| http.request(req) }
    assert_equal '200', res.code, res.body
    JSON.parse(res.body).fetch('session')
  end

  # The request line and headers of a POST, and no body yet.
  def open_post(path, session, framing)
    socket = TCPSocket.new('127.0.0.1', @server.port)
    (@sockets ||= []) << socket
    socket.write("POST #{path} HTTP/1.1\r\nHost: #{@host}\r\nOrigin: #{@origin}\r\nX-Kairomone-Session: #{session}\r\n" \
                 "Content-Type: application/json\r\n#{framing}\r\nConnection: close\r\n\r\n")
    socket
  end

  def finish(socket)
    buffer = +''
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      next unless socket.wait_readable(0.2)

      chunk = socket.read_nonblock(65_536, exception: false)
      break if chunk.nil?

      buffer << chunk unless chunk == :wait_readable
    end
    head, body = buffer.split("\r\n\r\n", 2)
    "#{head.to_s[%r{\AHTTP/\d\.\d (\d{3})}, 1]} #{body.to_s.strip[0, 80]}"
  end

  # POSTs whose bodies are held back while the caller's block runs: every
  # request line and its headers are sent first, then the block runs, then the
  # bodies are sent. framing :length sends each body whole afterwards; :chunked
  # has already sent one chunk of it (a space, which JSON allows before the
  # value) and sends the rest. => { path => "status body" }
  def held_posts(session, bodies, framing)
    sockets = bodies.to_h do |path, json|
      if framing == :chunked
        socket = open_post(path, session, 'Transfer-Encoding: chunked')
        socket.write("1\r\n \r\n")
      else
        socket = open_post(path, session, "Content-Length: #{json.bytesize}")
      end
      [path, socket]
    end
    sleep 0.6 # each request line and its headers are read, the session is checked, and the route waits for the body
    yield
    sockets.to_h do |path, socket|
      json = bodies.fetch(path)
      socket.write(framing == :chunked ? "#{json.bytesize.to_s(16)}\r\n#{json}\r\n0\r\n\r\n" : json)
      [path, finish(socket)]
    end
  end

  # What Enter at the console's terminal does, and the owner opening the new URL.
  def press_enter_and_open_the_new_url = sign_in

  ROUTES = { '/permission/req-1' => '{"decision":"allow"}', '/message' => '{"text":"SENT ON A REVOKED SESSION"}', '/mode' => '{"mode":"auto"}' }.freeze

  def test_control_a_post_that_holds_its_body_back_acts_while_its_session_is_valid
    %i[length chunked].each do |framing|
      teardown
      setup
      session = sign_in
      answers = held_posts(session, ROUTES, framing) { nil }
      assert_equal %w[200 202 202], answers.values.map { |a| a[0, 3] }, "#{framing}: #{answers.inspect}"
      assert_equal [['req-1'], ['SENT ON A REVOKED SESSION'], ['auto']], [allows, messages_sent, modes_asked], framing.to_s
    end
  end

  def test_control_a_post_sent_after_the_revocation_is_refused
    old = sign_in
    press_enter_and_open_the_new_url
    ROUTES.each do |path, json|
      socket = open_post(path, old, "Content-Length: #{json.bytesize}")
      socket.write(json)
      assert_match(/\A403 /, finish(socket), path)
    end
    assert_equal [[], [], []], [allows, messages_sent, modes_asked]
    assert_equal ['req-1'], @session.pending_ids
  end

  def test_defect_a_post_that_was_waiting_for_its_body_acts_after_its_session_is_revoked
    seen = %i[length chunked].map do |framing|
      teardown
      setup
      old = sign_in
      answers = held_posts(old, ROUTES, framing) { press_enter_and_open_the_new_url }
      { framing: framing, answers: answers.transform_values { |a| a[0, 3] }, allows: allows, messages: messages_sent, modes: modes_asked,
        pending: @session.pending_ids }
    end
    acted = seen.reject { |s| [s[:allows], s[:messages], s[:modes], s[:pending]] == [[], [], [], ['req-1']] }
    assert_empty acted, 'requests that carried a session revoked before their bodies arrived were answered and acted on; ' \
                        'after the revocation nothing should be written to the child and req-1 should still wait'
  end
end
