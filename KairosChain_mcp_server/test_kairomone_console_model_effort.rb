#!/usr/bin/env ruby
# frozen_string_literal: true

# Kairomone console: choosing the model and the effort (design log/kairomone_model_effort_20261220/design_v0_1.md).
# The Session's requests, answers, refusals, events and records; the child's argv; the console's two start options.
# The server's two routes are in test_kairomone_console.rb (test_model_and_effort_routes).
#
# The answers below are shaped as Claude Code 2.1.353 gave them on 2026-12-20 (the design's Facts): set_model answers
# {model: <full name>}, apply_flag_settings answers with no body, get_settings answers {applied: {effort: ...}}.
#
# All data is synthetic. No `claude` is run.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'json'
require 'open3'
require 'rbconfig'
require 'minitest/autorun'

class TestKairomoneConsoleModelEffort < Minitest::Test
  KC = Kairomone::Console
  CONSOLE = File.expand_path('templates/skillsets/kairomone/scripts/kairomone_console.rb', __dir__)
  Project = Struct.new(:dir, :skill_md_path)

  def setup = build

  def build(**choices)
    @writes = []
    @logs = []
    @session = KC::Session.new(writer: ->(message) { @writes << plain(message) }, log: ->(entry) { @logs << plain(entry) }, **choices)
  end

  def plain(value) = JSON.parse(JSON.generate(value))
  def events = plain(@session.events_after(0))
  def of(kind) = events.select { |e| e['kind'] == kind }
  def line(hash) = @session.handle_line(JSON.generate(hash))
  def requests(subtype) = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == subtype }
  def choosing = of('choosing').last

  def answer(id, body = nil, subtype: 'success')
    response = { 'subtype' => subtype, 'request_id' => id }
    response['response'] = body if body
    response['error'] = 'refused by the test' if subtype == 'error'
    line('type' => 'control_response', 'response' => response)
  end

  # Started in the asking mode, with the mode confirmed, so the session also takes messages.
  def started
    @session.start!(mode: 'ask')
    answer(requests('set_permission_mode').first['request_id'], { 'mode' => 'default' })
    assert @session.accepting?, 'the mode is confirmed'
  end

  def init_line(model) = { 'type' => 'system', 'subtype' => 'init', 'session_id' => 's-1', 'permissionMode' => 'default', 'model' => model }
  def result_line = { 'type' => 'result', 'subtype' => 'success', 'is_error' => false, 'session_id' => 's-1' }

  def test_the_start_values_are_shown_from_the_start_and_choosing_opens
    started
    assert_equal [{ 'what' => 'model', 'word' => 'opus', 'source' => 'start', 'resolved' => nil },
                  { 'what' => 'effort', 'word' => 'low', 'source' => 'start' }],
                 of('choice').map { |e| e.slice('what', 'word', 'source', 'resolved') }
    assert_equal({ 'value' => true, 'reason' => nil }, choosing.slice('value', 'reason'))
    assert_equal({ 'word' => 'opus', 'resolved' => nil }, @session.choice('model'))
    assert_equal({ 'word' => 'low' }, @session.choice('effort'))

    other = KC::Session.new(writer: ->(_m) {}, model: 'haiku', effort: 'max')
    other.start!
    assert_equal %w[haiku max], %w[model effort].map { |what| other.choice(what)['word'] }
    ['gpt', 'opus ', 'Opus', nil].each { |word| assert_raises(ArgumentError) { KC::Session.new(writer: ->(_m) {}, model: word) } }
    assert_raises(ArgumentError) { KC::Session.new(writer: ->(_m) {}, effort: 'ultra') }
  end

  def test_the_child_always_starts_with_a_listed_model_and_effort
    project = Project.new('/fixture/project', '/fixture/project/SKILL.md')
    pair = ->(argv, flag) { argv[argv.index(flag) + 1] }
    argv = KC::Child.argv(project: project, flag_settings: {})
    assert_equal %w[opus low], [pair.call(argv, '--model'), pair.call(argv, '--effort')]
    argv = KC::Child.argv(project: project, flag_settings: {}, model: 'fable', effort: 'xhigh')
    assert_equal %w[fable xhigh], [pair.call(argv, '--model'), pair.call(argv, '--effort')]
    assert_equal 1, argv.count('--model')
    [{ model: 'gpt-5' }, { model: nil }, { model: '--dangerously-skip-permissions' }, { effort: 'ultra' }, { effort: :low }].each do |bad|
      assert_raises(KC::Refusal, bad.inspect) { KC::Child.argv(project: project, flag_settings: {}, **bad) }
    end
  end

  def test_a_model_change_sends_the_word_alone_and_shows_the_model_claude_code_names
    started
    assert_equal :sent, @session.request_choice('model', 'sonnet')
    write = requests('set_model').last
    assert_equal({ 'subtype' => 'set_model', 'model' => 'sonnet' }, write['request'])
    opened = of('choice_request').last
    assert_equal %w[model sonnet], opened.values_at('what', 'target')
    assert_equal({ 'value' => false, 'reason' => 'choice_change_pending' }, choosing.slice('value', 'reason'))
    assert_equal [:refused, 'choice_change_pending'], @session.request_choice('effort', 'high')
    assert @session.accepting?, 'a pending change does not hold messages back'

    answer(write['request_id'], { 'model' => 'claude-sonnet-5-5' })
    assert_equal({ 'what' => 'model', 'word' => 'sonnet', 'resolved' => 'claude-sonnet-5-5', 'source' => 'owner' },
                 of('choice').last.slice('what', 'word', 'resolved', 'source'))
    closed = of('choice_request_closed').last
    assert_equal [opened['request'], 'confirmed', 'claude-sonnet-5-5'], closed.values_at('request', 'outcome', 'value')
    assert_equal({ 'value' => true, 'reason' => nil }, choosing.slice('value', 'reason'))
    assert_equal({ 'word' => 'sonnet', 'resolved' => 'claude-sonnet-5-5' }, @session.choice('model'))
  end

  def test_an_effort_change_merges_one_key_and_is_read_back_before_it_is_shown
    started
    assert_equal :sent, @session.request_choice('effort', 'medium')
    apply = requests('apply_flag_settings').last
    assert_equal({ 'subtype' => 'apply_flag_settings', 'settings' => { 'effortLevel' => 'medium' } }, apply['request'])
    opened = of('choice_request').last
    answer(apply['request_id'])
    read = requests('get_settings').last
    refute_nil read, 'the applied effort is read back'
    refute_equal apply['request_id'], read['request_id']
    assert_equal({ 'word' => 'low' }, @session.choice('effort'), 'nothing is shown before the read answers')
    assert_equal 'choice_change_pending', choosing['reason']

    answer(read['request_id'], { 'effective' => { 'effortLevel' => 'medium' }, 'applied' => { 'model' => 'claude-opus-5-5', 'effort' => 'medium' } })
    assert_equal({ 'word' => 'medium' }, @session.choice('effort'))
    closed = of('choice_request_closed').last
    assert_equal [opened['request'], 'effort', 'confirmed', 'medium'], closed.values_at('request', 'what', 'outcome', 'value'),
                 'the close names the request as it was opened'
    assert_equal true, choosing['value']
  end

  def test_answers_that_do_not_confirm_leave_or_replace_the_value_and_say_so
    started
    # An error to the effort: nothing is read back, the start value stands.
    @session.request_choice('effort', 'high')
    answer(requests('apply_flag_settings').last['request_id'], subtype: 'error')
    assert_empty requests('get_settings')
    assert_equal %w[refused low], [of('choice_request_closed').last['outcome'], @session.choice('effort')['word']]
    # A read that names no effort: unnamed, the start value stands.
    @session.request_choice('effort', 'high')
    answer(requests('apply_flag_settings').last['request_id'])
    answer(requests('get_settings').last['request_id'], { 'applied' => { 'effort' => 'enormous' } })
    assert_equal %w[unnamed low], [of('choice_request_closed').last['outcome'], @session.choice('effort')['word']]
    # A read that names another listed effort: that one is shown, and the close says it was another.
    @session.request_choice('effort', 'high')
    answer(requests('apply_flag_settings').last['request_id'])
    answer(requests('get_settings').last['request_id'], { 'applied' => { 'effort' => 'xhigh' } })
    assert_equal %w[other_value xhigh xhigh], [of('choice_request_closed').last.values_at('outcome', 'value'), @session.choice('effort')['word']].flatten
    # The model: an error, an answer with no name or with one that is no token, and a name of another family.
    [[{ subtype: 'error' }, 'refused'], [{}, 'unnamed'], [{ body: { 'model' => "claude sonnet\n" } }, 'unnamed']].each do |how, outcome|
      @session.request_choice('model', 'sonnet')
      answer(requests('set_model').last['request_id'], how[:body], subtype: how[:subtype] || 'success')
      assert_equal outcome, of('choice_request_closed').last['outcome'], how.inspect
      assert_equal({ 'word' => 'opus', 'resolved' => nil }, @session.choice('model'), how.inspect)
    end
    @session.request_choice('model', 'sonnet')
    answer(requests('set_model').last['request_id'], { 'model' => 'claude-opus-5-5' })
    assert_equal %w[other_value claude-opus-5-5], of('choice_request_closed').last.values_at('outcome', 'value')
    assert_equal({ 'word' => 'opus', 'resolved' => 'claude-opus-5-5' }, @session.choice('model'))
  end

  def test_only_a_listed_word_of_a_listed_choice_is_taken_and_nothing_is_written_for_another
    started
    before = @writes.length
    ['gpt-5', 'Opus', 'opus ', nil, 7, { 'model' => 'opus' }, %w[opus]].each do |word|
      assert_equal [:refused, 'invalid_word'], @session.request_choice('model', word), word.inspect
    end
    assert_equal [:refused, 'invalid_word'], @session.request_choice('effort', 'ultra')
    assert_equal [:refused, 'invalid_word'], @session.request_choice('effort', { 'permissions' => { 'allow' => ['Bash'] } })
    %w[mode permissions settings].each { |what| assert_equal [:refused, 'invalid_choice'], @session.request_choice(what, 'opus') }
    assert_equal before, @writes.length
    assert_empty of('choice_request')
  end

  def test_no_change_during_a_turn_and_the_turns_model_is_shown_from_its_init
    started
    assert_equal :accepted, @session.send_message('こんにちは')
    assert_equal [:refused, 'turn_in_progress'], @session.request_choice('model', 'haiku')
    assert_equal({ 'value' => false, 'reason' => 'turn_in_progress' }, choosing.slice('value', 'reason'))
    line(init_line('claude-opus-5-5'))
    assert_equal({ 'what' => 'model', 'word' => 'opus', 'resolved' => 'claude-opus-5-5', 'source' => 'init' },
                 of('choice').last.slice('what', 'word', 'resolved', 'source'))
    assert_equal [:refused, 'turn_in_progress'], @session.request_choice('effort', 'max')
    line(result_line)
    assert_equal true, choosing['value']
    count = of('choice').length
    line(init_line('claude-opus-5-5'))
    assert_equal count, of('choice').length, 'the same model again says nothing new'
    line(result_line)
    assert_equal :sent, @session.request_choice('model', 'haiku')
  end

  def test_a_model_of_a_family_the_console_does_not_know_is_shown_by_its_name_alone_and_a_variant_by_its_family
    started
    line(init_line('claude-opus-5-6[1m]'))
    assert_equal({ 'word' => 'opus', 'resolved' => 'claude-opus-5-6[1m]' }, @session.choice('model'))
    assert_equal 'claude-opus-5-6[1m]', @logs.select { |e| e['event'] == 'choice' }.last['resolved']
    line(init_line('claude-novel-6'))
    assert_equal [nil, 'claude-novel-6', 'init'], of('choice').last.values_at('word', 'resolved', 'source'), 'not the family shown before'
    line(result_line)
    @session.request_choice('model', 'sonnet')
    answer(requests('set_model').last['request_id'], { 'model' => 'claude-sonnet-5-5[1m]' })
    assert_equal ['confirmed', { 'word' => 'sonnet', 'resolved' => 'claude-sonnet-5-5[1m]' }], [of('choice_request_closed').last['outcome'], @session.choice('model')]
    @session.request_choice('model', 'opus')
    answer(requests('set_model').last['request_id'], { 'model' => 'claude-novel-6' })
    assert_equal ['other_value', { 'word' => nil, 'resolved' => 'claude-novel-6' }], [of('choice_request_closed').last['outcome'], @session.choice('model')]
    count = of('choice').length
    ['claude-opus-5-6[1m', 'claude-opus-5-6[1m]x', 'claude-opus-5-6[]', "claude-opus-5-6[1m]\n"].each { |name| line(init_line(name)) }
    assert_equal count, of('choice').length, 'what is no model name is not shown'
  end

  def test_refused_before_the_start_after_a_stop_and_after_the_child_exited
    assert_equal [:refused, 'not_started'], @session.request_choice('model', 'opus')
    started
    @session.stop!(by: 'test')
    assert_equal [:refused, 'stopped'], @session.request_choice('model', 'opus')

    other = KC::Session.new(writer: ->(_m) {})
    other.start!
    other.child_exited(0)
    assert_equal [:refused, 'child_exited'], other.request_choice('effort', 'low')
  end

  def test_the_childs_exit_closes_an_open_change
    started
    @session.request_choice('model', 'fable')
    id = requests('set_model').last['request_id']
    @session.child_exited(0)
    assert_equal 'child_exited', of('choice_request_closed').last['outcome']
    answer(id, { 'model' => 'claude-fable-5-2' })
    assert_equal({ 'word' => 'opus', 'resolved' => nil }, @session.choice('model'), 'a late answer changes nothing')
  end

  def test_the_log_takes_words_and_outcomes_only
    started
    @session.request_choice('model', 'haiku')
    answer(requests('set_model').last['request_id'], { 'model' => 'claude-haiku-5-5' })
    @session.request_choice('effort', 'max')
    answer(requests('apply_flag_settings').last['request_id'])
    answer(requests('get_settings').last['request_id'], { 'applied' => { 'effort' => 'max' } })
    kept = @logs.select { |entry| entry['event'].start_with?('choice') }
    assert_equal %w[choice choice choice_request choice choice_request_closed choice_request choice choice_request_closed],
                 kept.map { |entry| entry['event'] }
    kept.flat_map { |entry| entry.except('at', 'event').values }.compact.each do |value|
      assert value == true || value == false || value.is_a?(Integer) || KC::Session::LOG_TOKEN.match?(value), value.inspect
    end
  end

  def test_the_console_takes_the_two_start_options_and_refuses_an_unlisted_word
    help, = Open3.capture2e(RbConfig.ruby, CONSOLE, '--help')
    assert_match(/--model WORD .*opus, fable, sonnet, haiku \(default: opus\)/, help)
    assert_match(/--effort WORD .*low, medium, high, xhigh, max \(default: low\)/, help)
    out, status = Open3.capture2e(RbConfig.ruby, CONSOLE, '--model', 'gpt-5', '--open')
    refute status.success?
    assert_match(/--model gpt-5 \(choose one of opus, fable, sonnet, haiku\)/, out)
    out, status = Open3.capture2e(RbConfig.ruby, CONSOLE, '--effort', 'ultra', '--open')
    refute status.success?
    assert_match(/--effort ultra \(choose one of low, medium, high, xhigh, max\)/, out)
    out, status = Open3.capture2e(RbConfig.ruby, CONSOLE, '--stop', '--model', 'opus')
    refute status.success?
    assert_match(/--stop takes no other option but --project/, out)
  end
end
