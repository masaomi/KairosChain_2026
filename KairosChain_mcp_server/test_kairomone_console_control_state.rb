#!/usr/bin/env ruby
# frozen_string_literal: true

# Kairomone console: control state, the Ruby side (design
# log/kairomone_garden_20261123/console_control_state_design_20261126.md, v0.8: C2, C3, the routes, events and
# outcomes of its §4, and the "Session" and "Answers" bullets of its §7).
#
# Written from the memo, before any implementation of it existed and without one. What the memo leaves to its §9 is
# not tested: how the server reads the number a /mode 202 carries and an interrupt's refusal reason, and the form of a
# request's name. Of a name the cases ask only that it is a non-empty string, the same at a request's opening and at
# its close, and another for another request.
#
# What a case says about a "change" is read from outside: one call into the Session (start!, handle_line,
# request_mode, stop!, child_exited) is one change, and the events it added are the events of that change.
#
# Where the memo can be read two ways the case is marked READING and says which reading it holds; the test author's
# report quotes both places.
#
# All data is synthetic. No `claude` is run, and the only sockets are on 127.0.0.1.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'json'
require 'net/http'
require 'tmpdir'
require 'fileutils'
require 'minitest/autorun'

module ControlStateSupport
  KC = Kairomone::Console
  NOW = Time.utc(2031, 2, 3, 4, 5, 6)
  OUTCOMES = %w[confirmed unconfirmed other_word child_exited].freeze
  FIXTURE = File.expand_path('templates/skillsets/kairomone/assets/fixtures/plain_samples.json', __dir__)
  # The notice for an answer that did not confirm a mode change, as the fixture holds it from the package's source.
  N12 = JSON.parse(File.read(FIXTURE)).fetch('samples').find { |s| s['row'] == 'N12' }.fetch('text')
  # The notice for an answer that names no open request (session.rb:351-352), which the memo keeps.
  UNASKED = 'Claude Code sent a control response the console did not ask for; it changed nothing.'
  LIMIT = /\AThe console reached its memory limit/

  # The ways a mode request comes to be opened, with what its events must say and whether its confirmation waits for a
  # status report after Claude Code's answer (a switch back to asking from a mode that does not ask, session.rb:381-383).
  OPENINGS = {
    'the console\'s first request' => { 'target' => 'default', 'by' => 'console', 'report' => false },
    'the owner\'s switch to auto' => { 'target' => 'auto', 'by' => 'owner', 'report' => false },
    'the owner\'s switch back to asking' => { 'target' => 'default', 'by' => 'owner', 'report' => true },
    'the console\'s request after a mismatch' => { 'target' => 'default', 'by' => 'console', 'report' => true },
    'the owner\'s request for asking at rest' => { 'target' => 'default', 'by' => 'owner', 'report' => false }
  }.freeze

  def plain(value) = JSON.parse(JSON.generate(value))

  # A Session whose writes, log records and change ends are kept. The writer is a fake that can answer inside the
  # write (@inside), as the memo's §7 "Answers" asks.
  def build(start: true, cap: nil)
    @writes = []
    @seen_at_write = []
    @logs = []
    @ends = []
    @inside = nil
    options = { writer: method(:take), clock: -> { NOW }, log: ->(entry) { @logs << plain(entry) } }
    options[:memory_cap_bytes] = cap if cap
    @session = KC::Session.new(**options)
    change { @session.start! } if start
    @session
  end

  # The fake writer. It keeps the write and the numbers of the events the log held when the write was handed over.
  def take(message)
    message = plain(message)
    @writes << message
    @seen_at_write << @session.events_after(0).map { |e| e['seq'] }
    hook = @inside
    return unless hook && message.dig('request', 'subtype') == 'set_permission_mode'

    @inside = nil
    hook.call(message['request_id'])
  end

  # One change. => [the events it added, what the call returned]
  def change
    before = @session.last_seq
    value = yield
    @ends << @session.last_seq
    [plain(@session.events_after(before)), value]
  end

  # One line of the child. => the events it added
  def feed(line) = change { @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line)}\n") }.first
  # The owner's press. => what Session#request_mode returned
  def press(mode) = change { @session.request_mode(mode) }.last
  def stop!(by = 'page') = change { @session.stop!(by: by) }.first
  def exit!(status = 0) = change { @session.child_exited(status) }.first

  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }
  def refusal(id) = { 'type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'refused' } }
  def bare(id) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id } }
  def init(word = nil) = { 'type' => 'system', 'subtype' => 'init', 'session_id' => 'control-state-session' }.merge(word ? { 'permissionMode' => word } : {})
  def status(word) = { 'type' => 'system', 'subtype' => 'status', 'status' => nil, 'permissionMode' => word }
  def turn_end = { 'type' => 'result', 'subtype' => 'success', 'is_error' => false }

  def events = plain(@session.events_after(0))
  def of(kind, list = events) = list.select { |e| e['kind'] == kind }
  def opens(list = events) = of('mode_request', list)
  def closes(list = events) = of('mode_request_closed', list)
  def notices(list = events) = of('notice', list).map { |e| e['text'] }
  # The requests the log shows as opened and not closed.
  def open_now(list = events) = opens(list).reject { |o| closes(list).any? { |c| c['request'] == o['request'] } }
  def shape(event) = event.except('seq', 'at')
  def mode_writes = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' }
  def interrupt_writes = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'interrupt' }

  # Started and confirmed in the asking mode: the console's first request answered with default.
  def confirmed
    build
    feed(answer(mode_writes.first.fetch('request_id'), 'default'))
    assert @session.accepting?, 'fixture: confirmed in the asking mode'
  end

  # Confirmed in auto: the owner's switch answered with auto and the status agreeing.
  def in_auto
    confirmed
    assert_equal :sent, press('auto'), 'fixture: the switch to auto is sent'
    feed(answer(mode_writes.last.fetch('request_id'), 'auto'))
    feed(status('auto'))
    assert @session.accepting?, 'fixture: confirmed in auto'
  end

  # Brings a fresh session to the point where the named request has just been opened. => the ID the console wrote
  # to Claude Code for it, which Claude Code's answer names.
  def open!(what)
    spec = OPENINGS.fetch(what)
    case what
    when 'the console\'s first request' then build
    when 'the owner\'s switch to auto'
      confirmed
      assert_equal :sent, press('auto'), "fixture (#{what}): sent"
    when 'the owner\'s switch back to asking'
      in_auto
      assert_equal :sent, press('ask'), "fixture (#{what}): sent"
    when 'the console\'s request after a mismatch'
      confirmed
      assert_equal 1, of('mode_mismatch', feed(init('auto'))).length, "fixture (#{what}): the init line is a mismatch"
    when 'the owner\'s request for asking at rest'
      build
      feed(refusal(mode_writes.first.fetch('request_id')))
      assert_equal :sent, press('ask'), "fixture (#{what}): sent"
    end
    assert_equal spec['target'] == 'auto' ? 'auto' : 'manual', mode_writes.last.dig('request', 'mode'), "fixture (#{what}): what was written to Claude Code"
    mode_writes.last.fetch('request_id')
  end

  # The mode_request event of the request open!(what) opened, checked to be the open one in +log+: the log as it is
  # now, or as a case kept it from the moment before it acted (so that the case's own point is asked first).
  def the_open_request(what, log = events)
    spec = OPENINGS.fetch(what)
    request = opens(log).last
    refute_nil request, "#{what}: the console says in a mode_request event that it opened the request"
    assert_equal spec.slice('target', 'by'), request.slice('target', 'by'), "#{what}: the event names its target and who asked"
    assert_equal [request['request']], open_now(log).map { |o| o['request'] }, "#{what}: and it is the one open request"
    request
  end

  # The ways the session lets go of the request open!(what) opened: [how, steps, outcome, word]. Each step is one
  # change and returns the events it added; the request is let go of in the last one.
  def closings(what, id)
    spec = OPENINGS.fetch(what)
    target = spec['target']
    other = target == 'auto' ? 'default' : 'auto'
    confirm = [-> { feed(answer(id, target)) }]
    confirm << -> { feed(status(target)) } if spec['report']
    [['Claude Code confirms it', confirm, 'confirmed', nil],
     ['Claude Code answers with an error', [-> { feed(refusal(id)) }], 'unconfirmed', nil],
     ['Claude Code answers success with no mode word', [-> { feed(bare(id)) }], 'unconfirmed', nil],
     ['Claude Code answers with a blank mode word', [-> { feed(answer(id, " \t")) }], 'unconfirmed', nil],
     ['Claude Code answers with the word plan', [-> { feed(answer(id, 'plan')) }], 'other_word', 'plan'],
     ["Claude Code answers with the word #{other}", [-> { feed(answer(id, other)) }], 'other_word', other],
     ['the child exits', [-> { exit! }], 'child_exited', nil]]
  end

  # Every opening with every way it can end, each from a fresh session with the request just opened.
  def each_ending
    OPENINGS.each_key do |what|
      closings(what, nil).length.times do |index|
        id = open!(what)
        how, steps, outcome, word = closings(what, id)[index]
        yield what, how, steps, outcome, word, id
      end
    end
  end

  # The close the memo's §4 gives for +request+ (its mode_request event): the same name, target and by, one outcome,
  # and the word only for other_word.
  def close_of(request, outcome, word = nil)
    request.slice('request', 'target', 'by').merge('kind' => 'mode_request_closed', 'outcome' => outcome).merge(word ? { 'word' => word } : {})
  end

  # What C3 forbids in a log, read as a page reads it: => [problems, the open request or nil, the last close or nil,
  # whether the child has exited].
  def reading(list)
    problems = []
    names = []
    open = last_close = nil
    stopped = exited = false
    list.each do |event|
      at = "event #{event['seq']} (#{event['kind']})"
      case event['kind']
      when 'accepting' then stopped ||= event['reason'] == 'stopped'
      when 'child_exited' then exited = true
      when 'mode_unconfirmed' then problems << "#{at}: mode_unconfirmed is removed"
      when 'mode_request'
        name = event['request']
        problems << "#{at}: a request's name is a non-empty string, not #{name.inspect}" unless name.is_a?(String) && !name.empty?
        problems << "#{at}: the name #{name.inspect} was given to an earlier request" if names.include?(name)
        names << name
        problems << "#{at}: the target is auto or default, not #{event['target'].inspect}" unless %w[auto default].include?(event['target'])
        problems << "#{at}: by is owner or console, not #{event['by'].inspect}" unless %w[owner console].include?(event['by'])
        problems << "#{at}: opened while #{open['request'].inspect} is open" if open
        problems << "#{at}: opened after the console said it stopped" if stopped
        problems << "#{at}: opened after the child exited" if exited
        open = event
      when 'mode_request_closed'
        problems << "#{at}: the outcome is one of #{OUTCOMES.join(', ')}, not #{event['outcome'].inspect}" unless OUTCOMES.include?(event['outcome'])
        problems << "#{at}: a word is carried for other_word and for no other outcome" unless event.key?('word') == (event['outcome'] == 'other_word')
        if open && open['request'] == event['request']
          problems << "#{at}: the close names another target or by than the request" unless event.values_at('target', 'by') == open.values_at('target', 'by')
          open = nil
        else
          problems << "#{at}: closes #{event['request'].inspect}, which is not open (never opened, or closed before)"
        end
        last_close = event
      end
    end
    [problems, open, last_close, exited]
  end

  # C3 over the whole log, and at the end of every change the test made: whenever the console says messages wait for a
  # mode, a request is open or the last close was not a confirmation; and once the child has exited no request is open.
  def assert_lawful(what = nil)
    all = events
    problems = reading(all).first
    @ends.uniq.sort.each do |last|
      prefix = all.take_while { |e| e['seq'] <= last }
      _, open, last_close, exited = reading(prefix)
      where = "at the end of the change that ended with event #{last}"
      accepting = of('accepting', prefix).last
      waits = accepting && accepting['value'] == false && accepting['reason'] == 'mode_unconfirmed'
      if waits && !open && (last_close.nil? || last_close['outcome'] == 'confirmed')
        problems << "#{where}: accepting is false with mode_unconfirmed, yet no request is open and " \
                    "#{last_close ? 'the last close was a confirmation' : 'none was ever opened'}"
      end
      problems << "#{where}: the child has exited and #{open['request'].inspect} is still open" if exited && open
    end
    assert_empty problems.uniq, [what, 'the log keeps C3'].compact.join(': ')
  end
end

# The memo's §7 "Session", C3 and the events of §4, on the Session alone.
class KairomoneControlStateSessionTest < Minitest::Test
  include ControlStateSupport

  # §4: mode_request {request, target, by}, "in the same change that queues it"; C3: "It names each request it opens
  # (its own and the owner's), says so in an event".
  def test_the_console_says_each_request_it_opens_in_the_change_that_queues_it
    OPENINGS.each_key do |what|
      id = open!(what)
      request = the_open_request(what)
      assert_equal %w[by kind request target], shape(request).keys.sort, "#{what}: the event carries request, target and by"
      written = @writes.index { |w| w['request_id'] == id }
      assert_includes @seen_at_write.fetch(written), request['seq'],
                      "#{what}: the event is said in the change that queues the request, so the log holds it when the writer is handed the write"
      assert_equal mode_writes.length, opens.length, "#{what}: one mode_request event for each request written to Claude Code"
      assert_equal opens.length, opens.map { |o| o['request'] }.uniq.length, "#{what}: each request has a name of its own"
      assert_lawful(what)
    end
  end

  # C3 and §4, §7 "Session": across {each outcome} x {child exit, neither}, every request has exactly one close once
  # the session let go of it or the child exited, with the outcome and the same request, target and by.
  def test_each_request_closes_once_with_its_outcome_and_the_same_name_target_and_by
    ['nothing more', 'the child exits', 'the console stops', 'the same line or exit again'].each do |after|
      each_ending do |what, how, steps, outcome, word, _id|
        say = "#{what}, #{how}"
        opened = events
        *waiting, last = steps
        waiting.each { |step| assert_empty closes(step.call), "#{say}: the answer that only starts the wait for a report closes nothing" }
        added = last.call
        assert_equal [outcome], closes(added).map { |c| c['outcome'] }, "#{say}: one close, in the change that lets go of the request, with that outcome"
        request = the_open_request(what, opened)
        assert_equal [close_of(request, outcome, word)], closes(added).map { |e| shape(e) },
                     "#{say}: one close, in the change that lets go of the request, with its outcome and the request's name, target and by"
        more = case after
               when 'the child exits' then exit!
               when 'the console stops' then stop!
               when 'the same line or exit again' then last.call
               else []
               end
        assert_empty closes(more) + opens(more), "#{say}, then #{after}: nothing more is closed or opened"
        assert_equal 1, closes.count { |c| c['request'] == request['request'] }, "#{say}, then #{after}: the request has exactly one close"
        if after == 'the same line or exit again' && outcome != 'child_exited' && !(outcome == 'confirmed' && OPENINGS[what]['report'])
          assert_includes notices(more), UNASKED, "#{say}, then the same answer again: it names no open request, and is handled as today"
        end
        assert_lawful("#{say}, then #{after}")
      end
    end
  end

  # C3: "An answer that only starts the wait for a status report (a switch back to asking, session.rb:381-383) closes
  # nothing: the request stays open".
  def test_an_answer_that_only_starts_the_wait_for_a_report_closes_nothing_and_the_report_then_confirms
    ['the owner\'s switch back to asking', 'the console\'s request after a mismatch'].each do |what|
      id = open!(what)
      opened = events
      added = feed(answer(id, 'default'))
      assert_empty closes(added), "#{what}: the answer closes nothing"
      answered = events
      assert_equal 'mode_unconfirmed', @session.accept_reason, "#{what}: messages wait, as today"
      seq, written = @session.last_seq, @writes.length
      assert_equal [:refused, 'mode_change_pending'], press('auto'), "#{what}: a press is refused while it is open"
      assert_equal [seq, written], [@session.last_seq, @writes.length], "#{what}: and the refused press adds no event and writes nothing"
      assert_empty closes(feed(status(''))), "#{what}: a status line with no mode word closes nothing"
      added = feed(status('default'))
      assert_equal ['confirmed'], closes(added).map { |c| c['outcome'] }, "#{what}: the report that agrees confirms and closes the request"
      request = the_open_request(what, opened)
      assert_equal [request['request']], open_now(answered).map { |o| o['request'] }, "#{what}: the request was still open after the answer"
      assert_equal [close_of(request, 'confirmed')], closes(added).map { |e| shape(e) }, "#{what}: and the close is that request's"
      assert_lawful(what)
    end
  end

  # C3: "The console's stop closes nothing: the child may still answer, and its answer is handled as today".
  def test_the_consoles_stop_closes_nothing_and_what_the_child_does_afterwards_still_closes_the_request_once
    each_ending do |what, how, steps, outcome, word, _id|
      opened = events
      added = stop!
      assert_empty closes(added) + opens(added), "#{what}: the console's stop closes nothing and opens nothing"
      assert_empty closes(stop!('term')), "#{what}: nor does a repeated stop close it"
      stopped = events
      got = steps.flat_map(&:call)
      assert_equal [outcome], closes(got).map { |c| c['outcome'] }, "#{what}, stopped, then #{how}: the request still closes, once, with that outcome"
      request = the_open_request(what, opened)
      assert_equal [request['request']], open_now(stopped).map { |o| o['request'] }, "#{what}: the request was still open after the stop"
      assert_equal [close_of(request, outcome, word)], closes(got).map { |e| shape(e) }, "#{what}, stopped, then #{how}: and the close is that request's"
      assert_lawful("#{what}, stopped, then #{how}")
    end
  end

  # §4: the close by the child's exit comes "in the same change as child_exited and after it".
  def test_a_child_exit_closes_the_open_request_in_its_change_after_child_exited
    OPENINGS.each_key do |what|
      open!(what)
      opened = events
      added, value = change { @session.child_exited(0) }
      kinds = added.map { |e| e['kind'] }
      assert_equal true, value, "#{what}: the exit is taken"
      assert_equal [1, 1], [kinds.count('child_exited'), kinds.count('mode_request_closed')], "#{what}: the exit and the close come in one change"
      assert_operator kinds.index('child_exited'), :<, kinds.index('mode_request_closed'), "#{what}: child_exited first, then the close"
      request = the_open_request(what, opened)
      assert_equal [close_of(request, 'child_exited')], closes(added).map { |e| shape(e) }, "#{what}: the close says child_exited for that request"
      assert_empty open_now, "#{what}: no request is open once the child has exited"
      added, value = change { @session.child_exited(0) }
      assert_equal [[], false], [added, value], "#{what}: a second exit is not taken and adds nothing"
      assert_lawful(what)
    end
    # With no request open, the exit's change is as today: child_exited, then accepting (R12's order). Since design
    # 2026-12-20 the refresh before accepting also says that no model or effort change is taken any more (choosing).
    confirmed
    assert_equal ['confirmed'], closes.map { |c| c['outcome'] }, 'the console\'s first request was confirmed and closed'
    assert_equal %w[child_exited choosing accepting], exit!.map { |e| e['kind'] }, 'an exit with no request open closes nothing'
  end

  # §7 "Session": "an exit that reaches the memory limit still closes the open request in its change" (the exit event
  # can itself bring about the limit's notice and an accepting event, session.rb:161, 617-628). Every limit is tried;
  # the case holds for each one that the exit's change is the first to reach.
  def test_an_exit_that_reaches_the_memory_limit_still_closes_the_open_request_in_its_change
    openings = { 'the console\'s first request' => -> {},
                 'the owner\'s switch to auto' => lambda {
                   feed(answer(mode_writes.first.fetch('request_id'), 'default'))
                   press('auto')
                 } }
    openings.each do |what, steps|
      reached = 0
      (64..4096).each do |cap|
        build(cap: cap)
        steps.call
        next if notices.any? { |text| LIMIT.match?(text) } # the limit came before the exit: not this case

        added = exit!
        next unless notices(added).any? { |text| LIMIT.match?(text) }

        reached += 1
        say = "#{what}, a limit of #{cap} bytes that the exit's change reaches"
        kinds = added.map { |e| e['kind'] }
        assert_equal ['child_exited'], closes(added).map { |c| c['outcome'] }, "#{say}: the open request is still closed in that change"
        assert_operator kinds.index('child_exited'), :<, kinds.index('mode_request_closed'), "#{say}: after child_exited"
        assert_equal OPENINGS.fetch(what).slice('target', 'by'), closes(added).first.slice('target', 'by'), "#{say}: for that request"
        assert_equal opens.last['request'], closes(added).first['request'], "#{say}: under its name"
        assert_empty open_now, "#{say}: nothing is left open"
        assert_empty closes(feed(status('default'))) + closes(stop!), "#{say}: and nothing closes it again"
        assert_lawful(say)
      end
      assert_operator reached, :>, 0, "fixture (#{what}): for some limit, the exit's change is the one that reaches it"
    end
  end

  # C3: "The console opens a mode request only while none is open ... (the owner's press is refused, a mismatch asks
  # nothing more ...)".
  def test_no_request_is_opened_while_one_is_open
    OPENINGS.each_key do |what|
      open!(what)
      request = the_open_request(what)
      written = mode_writes.length
      %w[auto ask].each do |mode|
        added, value = change { @session.request_mode(mode) }
        assert_equal [[:refused, 'mode_change_pending'], []], [value, added], "#{what}: a press for #{mode} is refused and adds no event"
      end
      added = feed(init('plan'))
      assert_equal 1, of('mode_mismatch', added).length, "fixture (#{what}): an init line reporting a word nobody expects is a mismatch"
      assert_empty opens(added) + closes(added), "#{what}: the mismatch opens nothing more and closes nothing"
      assert_equal [request['request']], open_now.map { |o| o['request'] }, "#{what}: the one request is still the open one"
      assert_equal written, mode_writes.length, "#{what}: and nothing more is written for a mode"
      assert_lawful(what)
    end
  end

  # C3 and §7 "Session": "no request opened while one is open, also when a line of the child is handled before
  # start!" (today start! opens its request over the one the line opened, and that one is then never answered for,
  # session.rb:75, 437).
  def test_start_opens_no_request_over_one_that_a_line_read_before_it_opened
    { 'an init line with no mode word' => [init, false], 'an init line reporting auto' => [init('auto'), true] }.each do |what, (line, report)|
      build(start: false)
      feed(line)
      assert_equal 1, mode_writes.length, "fixture (#{what}, read before the start): its mismatch asked for the asking mode"
      id = mode_writes.first.fetch('request_id')
      change { @session.start! }
      assert_equal 1, mode_writes.length, "#{what}, read before the start: start! writes no second request over the open one"
      assert_equal [%w[default console]], opens.map { |o| o.values_at('target', 'by') }, "#{what}: one request was opened, by the console"
      assert_equal 1, open_now.length, "#{what}: and it is open after the start"
      added = feed(answer(id, 'default'))
      added += feed(status('default')) if report
      assert_equal [close_of(opens.first, 'confirmed')], closes(added).map { |e| shape(e) }, "#{what}: the request opened before the start is answered for"
      refute_includes notices(added), UNASKED, "#{what}: its answer is one the console asked for"
      refute_equal 'mode_unconfirmed', @session.accept_reason, "#{what}: and messages no longer wait for a mode"
      assert_lawful(what)
    end
  end

  # READING (C3 against §2). C3: "The console opens a mode request only while none is open, the console has not
  # stopped and the child has not exited (... and start! joins the rule ...)". §2: the first request at start stays as
  # it is "but for one thing: it is not opened over a request that is already open (C3)". This case holds C3's rule
  # with its three conditions: a start! that comes after the console's stop, or after the child's exit, opens nothing.
  def test_reading_c3_start_opens_no_request_once_the_console_has_stopped_or_the_child_has_exited
    { 'the console stopped' => -> { @session.stop!(by: 'term') }, 'the child exited' => -> { @session.child_exited(1) } }.each do |what, step|
      build(start: false)
      change(&step)
      change { @session.start! }
      assert_empty mode_writes, "#{what} before the start: start! hands no mode request to the writer"
      assert_empty opens, "#{what} before the start: and says no mode_request"
      assert_lawful(what)
    end
  end

  # C3: no request is opened once the console has stopped or the child has exited: a press is refused and a mismatch
  # asks nothing more.
  def test_no_request_is_opened_after_the_stop_or_after_the_exit
    { 'stopped' => -> { stop! }, 'child_exited' => -> { exit! } }.each do |reason, step|
      confirmed
      assert_equal [['confirmed', 'default', 'console']], closes.map { |c| c.values_at('outcome', 'target', 'by') },
                   'the console\'s first request was opened, confirmed and closed'
      step.call
      added = feed(init('auto'))
      assert_equal 1, of('mode_mismatch', added).length, "fixture (#{reason}): a late init line reporting auto is a mismatch"
      assert_empty opens(added), "#{reason}: the mismatch opens no request"
      %w[auto ask].each do |mode|
        added, value = change { @session.request_mode(mode) }
        assert_equal [[:refused, reason], []], [value, added], "#{reason}: a press for #{mode} is refused and adds no event"
      end
      assert_equal [1, 1], [opens.length, mode_writes.length], "#{reason}: the first request stays the only one opened and written"
      assert_lawful(reason)
    end
  end

  # §4: mode_unconfirmed is removed; "its fact is mode_request_closed with outcome unconfirmed". N12 is unchanged.
  def test_mode_unconfirmed_is_no_longer_emitted_and_its_fact_is_the_close
    answers = { 'an error' => ->(id) { refusal(id) }, 'a success with no mode word' => ->(id) { bare(id) }, 'a blank mode word' => ->(id) { answer(id, ' ') } }
    ['the console\'s first request', 'the owner\'s switch to auto', 'the owner\'s switch back to asking'].each do |what|
      answers.each do |how, line|
        id = open!(what)
        added = feed(line.call(id))
        assert_includes notices(added), N12, "fixture (#{what}, #{how}): an answer that did not confirm, with N12 as today"
        assert_empty of('mode_unconfirmed', added), "#{what}, #{how}: no mode_unconfirmed event"
        assert_equal [OPENINGS.fetch(what).slice('target', 'by').merge('outcome' => 'unconfirmed')],
                     closes(added).map { |c| c.slice('target', 'by', 'outcome') }, "#{what}, #{how}: the close says unconfirmed"
        assert_empty of('mode_unconfirmed'), "#{what}, #{how}: nor anywhere in the log"
      end
    end
  end

  # §7 "Session": "whenever accepting is false with mode_unconfirmed, a request is open or the last close was not a
  # confirmation (C3)". Each ending is followed by a mismatch, the end of the turn, the stop or nothing, and the exit,
  # and the rule is checked at the end of every change.
  def test_whenever_messages_wait_for_a_mode_a_request_is_open_or_the_last_close_was_no_confirmation
    waited = 0
    [true, false].each do |stopping|
      each_ending do |what, how, steps, outcome, _word, _id|
        say = "#{what}, #{how}#{stopping ? ', then a stop' : ''}"
        steps.each(&:call)
        refute_equal 'mode_unconfirmed', @session.accept_reason, "#{say}: after a confirmation the console does not say that messages wait for a mode" if outcome == 'confirmed'
        feed(init('plan'))
        feed(turn_end)
        stop! if stopping
        exit!
        assert_lawful(say)
        all = events
        waited += @ends.uniq.count do |last|
          accepting = of('accepting', all.take_while { |e| e['seq'] <= last }).last
          accepting && accepting['value'] == false && accepting['reason'] == 'mode_unconfirmed'
        end
      end
    end
    assert_operator waited, :>, 0, 'fixture: some changes ended with messages waiting for a mode'
  end

  # READING (§5 against §4). §5, composer row: after a confirming close "the accepting that ends that change is the
  # next thing the console says; at the end of a change this state does not occur", and §7 "Orders" speaks of "a poll
  # that ends between a confirming close and its accepting event". §4's table promises no order with accepting, but
  # says so of the exit's close only. This case holds §5: in a confirming change the close comes before the accepting
  # event that ends it.
  def test_reading_s5_a_confirming_close_comes_before_the_accepting_event_that_ends_its_change
    OPENINGS.each do |what, spec|
      id = open!(what)
      opened = events
      added = feed(answer(id, spec['target']))
      added = feed(status(spec['target'])) if spec['report']
      kinds = added.map { |e| e['kind'] }
      assert_equal 1, kinds.count('mode_request_closed'), "#{what}: the confirming change closes the request"
      the_open_request(what, opened)
      assert_includes kinds, 'accepting', "fixture (#{what}): the confirmation changes what the console accepts"
      assert_operator kinds.index('mode_request_closed'), :<, kinds.rindex('accepting'), "#{what}: the close first, then the accepting event that ends the change"
    end
  end

  # §4: "an answer naming the request the child's exit closed is recorded in the console log and raises no notice";
  # the handling of an answer that names no open request is otherwise unchanged (session.rb:351-352).
  def test_an_answer_that_names_the_request_the_exit_closed_is_logged_and_raises_no_notice
    lines = { 'an error' => ->(id, _target) { refusal(id) }, 'another word' => ->(id, _target) { answer(id, 'plan') },
              'the word asked for' => ->(id, target) { answer(id, target) } }
    OPENINGS.each do |what, spec|
      lines.each do |how, line|
        id = open!(what)
        opened = events
        exited = exit!
        logged = @logs.length
        late = feed(line.call(id, spec['target']))
        say = "#{what}, closed by the exit, then answered with #{how}"
        assert_empty of('notice', late), "#{say}: no notice"
        assert_empty closes(late) + opens(late), "#{say}: nothing is closed a second time and nothing opened"
        assert_operator @logs.length, :>, logged, "#{say}: the answer is recorded in the console log"
        request = the_open_request(what, opened)
        assert_equal [close_of(request, 'child_exited')], closes(exited).map { |e| shape(e) }, "#{what}: it was the exit that closed the request"
        assert_includes notices(feed(answer('km-mode-nobody-asked', 'default'))), UNASKED, "#{say}: an answer that names no request still raises its notice"
        assert_lawful(say)
      end
    end
  end

  # Kept (§4, §8): Session#request_mode keeps returning :sent, and its refusals are as they were. Written to hold on
  # the code before the change too.
  def test_request_mode_still_returns_sent_and_refuses_with_the_same_reasons
    confirmed
    assert_equal :sent, @session.request_mode('auto'), 'a switch to auto'
    assert_equal [:refused, 'mode_change_pending'], @session.request_mode('ask'), 'while that request is open'
    assert_equal [:refused, 'invalid_mode'], @session.request_mode('plan'), 'a mode the console does not send, said first'
    in_auto
    assert_equal :sent, @session.request_mode('ask'), 'a switch back to asking'
    build
    feed(refusal(mode_writes.first.fetch('request_id')))
    assert_equal :sent, @session.request_mode('ask'), 'a request for asking after the first one was not confirmed'
    build(start: false)
    assert_equal [:refused, 'not_started'], @session.request_mode('auto'), 'before the start'
    confirmed
    exit!
    assert_equal [:refused, 'child_exited'], @session.request_mode('auto'), 'after the child\'s exit'
    stop!
    assert_equal [:refused, 'stopped'], @session.request_mode('auto'), 'after the console\'s stop, said before the exit'
  end

  # Kept (C3's rule as far as today's code already keeps it), on what is written to Claude Code alone: a press or a
  # mismatch while a request waits, and either after the stop or the exit, writes no further mode request.
  def test_kept_a_press_or_a_mismatch_writes_no_mode_request_while_one_waits_or_after_the_stop_or_the_exit
    OPENINGS.each_key do |what|
      open!(what)
      written = mode_writes.length
      assert_equal [:refused, 'mode_change_pending'], press('auto'), "#{what}: a press is refused"
      feed(init('plan'))
      assert_equal written, mode_writes.length, "#{what}: a press or a mismatch while it waits writes no second request"
    end
    { 'stopped' => -> { stop! }, 'child_exited' => -> { exit! } }.each do |reason, step|
      confirmed
      step.call
      feed(init('auto'))
      assert_equal [:refused, reason], press('auto'), "#{reason}: a press is refused"
      assert_equal 1, mode_writes.length, "#{reason}: neither a mismatch nor a press writes a mode request"
    end
  end

  # Kept (§4): Session#interrupt! keeps its boolean. What it returns after the console's stop is §9's and not asked here.
  def test_kept_interrupt_returns_true_for_a_running_child_and_false_before_the_start_or_after_the_exit
    build(start: false)
    assert_equal [false, 0], [@session.interrupt!, interrupt_writes.length], 'before the start: false, and nothing written'
    confirmed
    assert_equal [true, 1], [@session.interrupt!, interrupt_writes.length], 'started and running: true, and an interrupt written'
    exit!
    assert_equal [false, 1], [@session.interrupt!, interrupt_writes.length], 'after the exit: false, and nothing more written'
  end
end

# The memo's §7 "Answers", C2 and the routes of §4, over HTTP against the real Server on 127.0.0.1.
class KairomoneControlStateAnswersTest < Minitest::Test
  include ControlStateSupport

  PAGE = "<!doctype html>\n<html lang=\"ja\"><head><meta charset=\"utf-8\"><title>fixture</title><style>\n  main { font-family: sans-serif; }\n</style></head>\n" \
         "<body><main>fixture page</main><script>\n  document.documentElement.dataset.fixture = 'control-state';\n</script></body></html>\n"

  # The states an interrupt or a mode request can find the session in, with the reasons that hold, in §4's order.
  STATES = {
    'stopped by the console' => [%i[start stop], %w[stopped]],
    'the child exited' => [%i[start exit], %w[child_exited]],
    'not started' => [[], %w[not_started]],
    'stopped, then the child exited' => [%i[start stop exit], %w[stopped child_exited]],
    'the child exited, then stopped' => [%i[start exit stop], %w[stopped child_exited]],
    'stopped before the start' => [%i[stop], %w[stopped not_started]],
    'the child exited before the start' => [%i[exit], %w[child_exited not_started]],
    'stopped and the child exited, before the start' => [%i[stop exit], %w[stopped child_exited not_started]],
    'the child exited and then stopped, before the start' => [%i[exit stop], %w[stopped child_exited not_started]]
  }.freeze

  def setup
    @tmp = File.realpath(Dir.mktmpdir('kairomone-control-state-'))
    @page = File.join(@tmp, 'console.html')
    File.write(@page, PAGE)
    @stops = Queue.new
  end

  def teardown
    @server&.shutdown
    FileUtils.remove_entry_secure(@tmp) if @tmp && File.directory?(@tmp)
  end

  # Serves the session built last, and signs the page in.
  def serve!
    @server&.shutdown
    @secret = KC::Secret.new
    @server = KC::Server.new(session: @session, secret: @secret, status_reader: -> { {} }, page_path: @page, port: 0, poll_seconds: 0,
                             on_stop: ->(by) { @stops << by }).start
    @origin = "http://127.0.0.1:#{@server.port}"
    req = Net::HTTP::Post.new('/session')
    req['Origin'] = @origin
    req['X-Kairomone-Bootstrap'] = @secret.issue_bootstrap
    req['Content-Type'] = 'application/json'
    req.body = '{}'
    res = http(req)
    assert_equal '200', res.code, "fixture: the page signs in: #{res.body}"
    @page_session = JSON.parse(res.body).fetch('session')
  end

  def http(req) = Net::HTTP.start('127.0.0.1', @server.port, open_timeout: 5, read_timeout: 10) { |connection| connection.request(req) }

  # A call of the page. => [the status, the body read as JSON]
  def post(path, body = {})
    req = Net::HTTP::Post.new(path)
    req['Origin'] = @origin
    req['X-Kairomone-Session'] = @page_session
    req['Content-Type'] = 'application/json'
    req.body = JSON.generate(body)
    res = http(req)
    @ends << @session.last_seq
    [res.code, JSON.parse(res.body)]
  end

  # The events after +after+, as the page reads them.
  def poll(after)
    req = Net::HTTP::Get.new("/events?after=#{after}")
    req['X-Kairomone-Session'] = @page_session
    res = http(req)
    assert_equal '200', res.code, 'fixture: the events are read'
    JSON.parse(res.body).fetch('events')
  end

  # A session brought to one of STATES, served.
  def in_state(steps)
    build(start: false)
    steps.each do |step|
      case step
      when :start
        change { @session.start! }
        feed(answer(mode_writes.first.fetch('request_id'), 'default'))
      when :stop then stop!('term')
      when :exit then exit!
      end
    end
    serve!
  end

  # §4: POST /mode 202 {"sent":true,"seq":n}, "n is the number of the mode_request event this call opened"; C2: "this
  # call opened a mode request and handed it to the writer".
  def test_a_mode_202_carries_the_number_of_the_mode_request_event_this_call_opened
    confirmed
    serve!
    earlier = nil
    [%w[auto auto auto], %w[ask default manual]].each do |mode, target, wire|
      before, written = @session.last_seq, mode_writes.length
      code, body = post('/mode', 'mode' => mode)
      assert_equal '202', code, "#{mode}: the request was opened and handed over"
      assert_equal [written + 1, wire], [mode_writes.length, mode_writes.last.dig('request', 'mode')], "#{mode}: it was handed to the writer before the answer"
      assert_equal %w[sent seq], body.keys.sort, "#{mode}: the 202 says sent and carries the number"
      assert_equal true, body['sent']
      assert_kind_of Integer, body['seq'], "#{mode}: the number"
      opened = opens(poll(before))
      assert_equal [[target, 'owner']], opened.map { |o| o.values_at('target', 'by') }, "#{mode}: this call opened one request, by the owner, for the target asked"
      assert_equal opened.first['seq'], body['seq'], "#{mode}: the number is that mode_request event's"
      if earlier
        refute_equal earlier['request'], opened.first['request'], 'two requests are told apart by name'
        assert_operator body['seq'], :>, earlier['seq'], 'and the later call carries the later number'
      end
      earlier = opened.first
      feed(answer(mode_writes.last.fetch('request_id'), target))
      feed(status(target))
      assert @session.accepting?, "fixture (#{mode}): the switch was confirmed"
    end
    assert_lawful
  end

  # §7 "Answers": the seq of a /mode 202 is this call's own request's, "also when the writer's fake answers inside the
  # write and the request has closed before the 202" (C2: "the request may already have closed again by the time the
  # answer is read").
  def test_a_mode_202_carries_its_own_requests_number_when_the_request_closed_before_the_answer
    inside = {
      'Claude Code confirms inside the write' => [->(id) { feed(answer(id, 'auto')) }, 'confirmed', 0],
      'Claude Code answers with an error inside the write' => [->(id) { feed(refusal(id)) }, 'unconfirmed', 0],
      'Claude Code answers with another word inside the write' => [->(id) { feed(answer(id, 'plan')) }, 'other_word', 0],
      'Claude Code confirms and then reports the asking mode inside the write, so the console opens a request of its own' =>
        [lambda { |id|
           feed(answer(id, 'auto'))
           feed(status('default'))
         }, 'confirmed', 1]
    }
    inside.each do |what, (hook, outcome, by_console)|
      confirmed
      serve!
      before = @session.last_seq
      @inside = hook
      code, body = post('/mode', 'mode' => 'auto')
      assert_nil @inside, "fixture (#{what}): the fake writer answered inside the write"
      assert_equal '202', code, "#{what}: this call opened a request and handed it over, so it is answered 202"
      assert_equal %w[sent seq], body.keys.sort, "#{what}: the 202 carries the number"
      added = plain(@session.events_after(before))
      own = opens(added).select { |o| o['by'] == 'owner' }
      assert_equal [%w[auto owner]], own.map { |o| o.values_at('target', 'by') }, "#{what}: this call opened one request, by the owner, for auto"
      assert_equal [outcome], closes(added).select { |c| c['request'] == own.first['request'] }.map { |c| c['outcome'] },
                   "fixture (#{what}): the request had closed before the answer"
      assert_equal by_console, opens(added).count { |o| o['by'] == 'console' }, "fixture (#{what}): requests the console opened after it"
      assert_equal own.first['seq'], body['seq'], "#{what}: the number is this call's own mode_request event's, not a later event's"
      assert_operator @session.last_seq, :>, body['seq'], "fixture (#{what}): later events exist"
      assert_lawful(what)
    end
  end

  # §4: POST /mode 409 {"error":"refused","reason":...}, "unchanged reasons"; the number is carried by "no other
  # answer". Kept: written to hold on the code before the change too.
  def test_kept_a_mode_refusal_names_the_same_reasons_adds_nothing_and_carries_no_number
    auto = { 'mode' => 'auto' }
    cases = [['a mode the console does not send', %i[start], { 'mode' => 'bypassPermissions' }, 'invalid_mode'],
             ['no mode named', %i[start], {}, 'invalid_mode'],
             ['the asking word itself, which the page does not send', %i[start], { 'mode' => 'default' }, 'invalid_mode'],
             ['a mode the console does not send, after the stop', %i[start stop], { 'mode' => 'plan' }, 'invalid_mode']]
    cases += STATES.map { |what, (steps, reasons)| [what, steps, auto, reasons.first] }
    cases.each do |what, steps, body, reason|
      in_state(steps)
      seq, written = @session.last_seq, @writes.length
      assert_equal ['409', { 'error' => 'refused', 'reason' => reason }], post('/mode', body), what
      assert_equal [seq, written], [@session.last_seq, @writes.length], "#{what}: the refused call adds no event and writes nothing"
    end
    build
    serve!
    assert_equal ['409', { 'error' => 'refused', 'reason' => 'mode_change_pending' }], post('/mode', auto), 'while the console\'s first request is open'
    confirmed
    assert_equal :sent, press('auto')
    serve!
    seq, written = @session.last_seq, @writes.length
    assert_equal ['409', { 'error' => 'refused', 'reason' => 'mode_change_pending' }], post('/mode', 'mode' => 'ask'), 'while the owner\'s request is open'
    assert_equal [seq, written], [@session.last_seq, @writes.length], 'the refused press adds no event and writes nothing'
  end

  # §4 and C2: POST /interrupt 202 {"sent":true} means an interrupt was handed to the writer of a session that is
  # started, not stopped and whose child has not exited. Kept: written to hold on the code before the change too.
  def test_kept_an_interrupt_is_answered_202_when_it_is_handed_to_the_writer_of_a_running_session
    states = { 'no mode confirmed yet' => -> { build }, 'confirmed and idle' => -> { confirmed },
               'a turn in progress' => lambda {
                 confirmed
                 assert_equal :accepted, @session.send_message('a turn in progress')
               },
               'the owner\'s mode request open' => lambda {
                 confirmed
                 assert_equal :sent, press('auto')
               } }
    states.each do |what, state|
      state.call
      serve!
      written = interrupt_writes.length
      assert_equal ['202', { 'sent' => true }], post('/interrupt'), "#{what}: 202, and no number"
      assert_equal written + 1, interrupt_writes.length, "#{what}: an interrupt was handed to the writer"
    end
  end

  # §4: POST /interrupt 409 {"error":"refused","reason":"stopped"|"child_exited"|"not_started"}, "nothing was handed
  # over; where more than one reason holds, the first in /mode's order". READING (C2 against §4's table): C2 says a
  # refusal is given "when the console did nothing"; the table says "nothing was handed over". This case holds C2: the
  # refused call writes nothing and adds no event either.
  def test_an_interrupt_is_refused_with_the_first_reason_that_holds_and_hands_nothing_over
    STATES.each do |what, (steps, reasons)|
      in_state(steps)
      seq, written = @session.last_seq, @writes.length
      assert_equal ['409', { 'error' => 'refused', 'reason' => reasons.first }], post('/interrupt'),
                   "#{what} (#{reasons.join(', ')} hold): refused with the first reason in the order stopped, child_exited, not_started"
      assert_equal written, @writes.length, "#{what}: nothing was handed to the writer"
      assert_equal seq, @session.last_seq, "#{what}: and the console did nothing: no event"
      assert_equal ['409', { 'error' => 'refused', 'reason' => reasons.first }], post('/interrupt'), "#{what}: a repeated call is refused the same way"
      assert_equal written, @writes.length, "#{what}: and hands nothing over either"
    end
  end

  # §4 and C2: POST /stop 202 {"stopping":true}: "the session is stopped, by this call or already; this one 2xx says a
  # state and not an act, so a repeated stop is answered the same". Kept: written to hold on the code before the
  # change too.
  def test_kept_stop_is_answered_202_at_a_first_and_at_a_repeated_call
    states = { 'running' => %i[start], 'not started' => [], 'the child exited' => %i[start exit], 'stopped already, at the terminal' => %i[start stop] }
    states.each do |what, steps|
      in_state(steps)
      3.times do |n|
        assert_equal ['202', { 'stopping' => true }], post('/stop'), "#{what}, call #{n + 1}: 202, the same body, and no number"
        assert @session.stopped?, "#{what}, call #{n + 1}: the session is stopped"
      end
    end
  end

  # C3 over the route: the console's stop closes nothing, at a first and at a repeated call, and the child's answer
  # afterwards still closes the request.
  def test_the_stop_route_closes_no_mode_request
    build
    serve!
    request = the_open_request('the console\'s first request')
    2.times do |n|
      assert_equal ['202', { 'stopping' => true }], post('/stop'), "call #{n + 1}"
      assert_empty closes, "stop call #{n + 1}: no close"
      assert_equal [request['request']], open_now.map { |o| o['request'] }, "stop call #{n + 1}: the request is still open"
    end
    added = feed(answer(mode_writes.first.fetch('request_id'), 'default'))
    assert_equal [close_of(request, 'confirmed')], closes(added).map { |e| shape(e) }, 'the child\'s answer after the stop closes it, once'
    assert_lawful
  end

  # §4: the number is carried by a /mode 202 and "no other answer carries it". Kept: written to hold on the code
  # before the change too.
  def test_kept_no_other_2xx_carries_a_number
    confirmed
    serve!
    assert_equal ['202', { 'accepted' => true }], post('/message', 'text' => 'hello'), 'a message'
    assert_equal ['202', { 'sent' => true }], post('/interrupt'), 'an interrupt'
    assert_equal ['202', { 'stopping' => true }], post('/stop'), 'a stop'
  end
end
