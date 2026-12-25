#!/usr/bin/env ruby
# frozen_string_literal: true
# Kairomone 0.9 pre-beta audit, area "console", topic "the events route's last".
#
# server.rb, above Server#events: "A large backlog comes back in parts; "last"
# is the number to ask after next, so a connection that starts from 0 receives
# everything."
#
# When a long poll ends with nothing to return, the route reads the events
# (none) and then, in a second step with the Session's lock released in
# between, reads the Session's latest number and returns it as "last". An
# event emitted between the two reads is numbered at or below that "last" and
# is in no answer: a connection that asks after "last", as the comment says to,
# never receives it. (The shipped page asks after the last event it ingested
# and does not use "last"; the harnesses of the existing suites do use it:
# test_kairomone_console_integration.rb:651,
# test_kairomone_console_break_lifecycle.rb:810.)
#
# The test whose name begins with test_defect_ FAILS on the code as it is at
# commit 77be988 and passes once the defect is fixed; test_control_ passes.
#
# The interleaving is made deterministic, not simulated: the Server is given
# the real Session behind a wrapper that, right after the Server's read of the
# events returns, emits one more event through the real Session — the step the
# console's stream-reading thread takes whenever Claude Code writes a line.
# Everything else is the real Session, Secret and Server on 127.0.0.1.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'net/http'
require 'minitest/autorun'

class KairomoneAuditConsoleEventsLastTest < Minitest::Test
  KC = Kairomone::Console
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)

  # The real Session; after one chosen read of the events has returned its
  # list, runs a step before handing the list to the caller.
  class Interleaved
    attr_writer :after_next_read

    def initialize(session)
      @session = session
      @after_next_read = nil
    end

    def events_after(seq)
      list = @session.events_after(seq)
      step = @after_next_read
      @after_next_read = nil
      step&.call
      list
    end

    # The read of a page that asks for the reply being written as well (2026-12-24), stepped into in the same way.
    def events_and_draft(seq)
      read = @session.events_and_draft(seq)
      step = @after_next_read
      @after_next_read = nil
      step&.call
      read
    end

    def method_missing(name, ...) = @session.public_send(name, ...)
    def respond_to_missing?(name, include_private = false) = @session.respond_to?(name, include_private)
  end

  def setup
    @session = KC::Session.new(writer: ->(_hash) {})
    @session.start!
    @between = Interleaved.new(@session)
    @secret = KC::Secret.new
    # poll_seconds 0: the route reads once and answers, as it does at the end of every poll that waited in vain.
    @server = KC::Server.new(session: @between, secret: @secret, page_path: PAGE, port: 0, poll_seconds: 0, status_reader: -> { {} }).start
    @origin = "http://127.0.0.1:#{@server.port}"
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req.body = '{}'
    @page_session = JSON.parse(http(req).body).fetch('session')
  end

  def teardown
    @server&.shutdown
  end

  def http(req) = Net::HTTP.start('127.0.0.1', @server.port) { |h| h.request(req) }

  def poll(after)
    req = Net::HTTP::Get.new("/events?after=#{after}#{@query}")
    req['X-Kairomone-Session'] = @page_session
    res = http(req)
    assert_equal '200', res.code, res.body
    JSON.parse(res.body)
  end

  # A connection that follows the route's own rule: start from 0, ask after "last" next.
  def follow(from, polls)
    received = []
    answers = []
    after = from
    polls.times do
      body = poll(after)
      answers << "after=#{after} -> events #{body['events'].map { |e| e['seq'] }.inspect}, last #{body['last']}"
      received.concat(body['events'])
      after = body['last']
    end
    [received, answers]
  end

  def test_control_an_event_emitted_between_two_polls_is_received
    received, = follow(0, 1)
    caught_up = received.last['seq']
    @session.notice('EMITTED-BETWEEN-POLLS')
    more, answers = follow(caught_up, 2)
    assert_includes more.map { |e| e['text'] }, 'EMITTED-BETWEEN-POLLS', answers.join('; ')
    assert_equal (1..@session.last_seq).to_a, (received + more).map { |e| e['seq'] }
  end

  # The same with the draft asked for, as the shipped page asks since 2026-12-24.
  def test_an_event_emitted_while_an_empty_poll_that_asks_for_the_draft_is_answered_is_received_by_the_next
    @query = '&draft=0'
    test_defect_an_event_emitted_while_an_empty_poll_is_answered_is_never_received
  end

  def test_defect_an_event_emitted_while_an_empty_poll_is_answered_is_never_received
    received, = follow(0, 1)
    caught_up = received.last['seq']
    assert_equal @session.last_seq, caught_up, 'fixture: the connection has every event so far'
    @between.after_next_read = -> { @session.notice('EMITTED-WHILE-THE-POLL-IS-ANSWERED') }
    more, answers = follow(caught_up, 3)
    all = (received + more).map { |e| e['seq'] }
    missing = (1..@session.last_seq).to_a - all
    lost = @session.events_after(0).select { |e| missing.include?(e['seq']) }.map { |e| e.slice('seq', 'kind', 'text') }
    assert_empty missing, "a connection that started from 0 and asked after \"last\" each time never received #{lost.inspect} (#{answers.join('; ')})"
  end
end
