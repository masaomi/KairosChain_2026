# frozen_string_literal: true

# Kairomone, the free and the paid column (additions of 2026-12-24, C1 to C4, C8; the operator's words of 2026-12-24:
# 「1 日の回数を上の無料・有料の表で決めること」). One table says what a Kairomone may do by itself in a day, one word of
# the host chooses the column, and one definition says where the acts' day begins. The numbers are provisional and are
# pinned here so that a change to one of them is made on purpose. How the console and the walk read the table is in
# test_kairomone_console_rhythm.rb and test_kairomone_walk.rb. No data is written.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require 'kairomone'

class KairomonePlanTest < Minitest::Test
  Plan = Kairomone::Plan
  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)

  def with_row(word)
    before = ENV.fetch('KAIROMONE_PLAN_ROW', nil)
    ENV['KAIROMONE_PLAN_ROW'] = word
    yield
  ensure
    ENV['KAIROMONE_PLAN_ROW'] = before
  end

  def with_zone(zone)
    before = ENV.fetch('TZ', nil)
    ENV['TZ'] = zone
    yield
  ensure
    ENV['TZ'] = before
  end

  def both(&) = Plan::ROWS.each { |row| with_row(row, &) }
  def at(hour, minute = 0, day: 6) = Time.new(2031, 2, day, hour, minute, 0)

  # On the owner's own machine the paid column holds: nothing local is braked (their words of 2026-12-02).
  def test_the_column_is_the_free_one_only_where_the_process_was_started_with_that_word
    assert_equal ['KAIROMONE_PLAN_ROW', %w[free paid]], [Plan::ENV_NAME, Plan::ROWS]
    [nil, '', 'paid', 'FREE', 'Free', ' free', 'free ', 'free\n', 'trial', '1', 'true'].each { |word| with_row(word) { assert_equal 'paid', Plan.row, word.inspect } }
    with_row('free') { assert_equal 'free', Plan.row }
    # One function reads it, and nothing in the package sets it.
    text = File.read(File.join(PACKAGE, 'lib/kairomone/plan.rb'))
    assert_equal ["def row = ENV[ENV_NAME] == 'free' ? 'free' : 'paid'"], text.lines.grep(/ENV\[/).map(&:strip)
    code = Dir[File.join(PACKAGE, '{lib,tools,scripts}/**/*.rb')].map { |file| File.read(file) }.join
    refute_match(/ENV\[[^\]]*(?:PLAN_ROW|ENV_NAME)[^\]]*\]\s*(?:\|\|)?=(?![=~])|ENV\.(?:store|update|merge!)/, code)
  end

  # The table the operator approved: greeting 1 / 3 (morning, midday, night), diary 1 / 1 and the week's reflection,
  # walk 1 / 3. The hours of the parts, three hours between walks and what binds a walk asked for are provisional.
  def test_the_table_holds_the_numbers_of_both_columns
    assert_equal %w[greet diary walk], Plan::ACTS.keys
    Plan::ACTS.each_value { |rows| assert_equal Plan::ROWS, rows.keys.sort }
    assert_equal [{ opens: [7] }, { opens: [7, 11, 17] }], Plan::ACTS['greet'].values_at('free', 'paid')
    assert_equal [{ a_day: 1, week: false }, { a_day: 1, week: true }], Plan::ACTS['diary'].values_at('free', 'paid')
    assert_equal [{ a_day: 1, apart: 0, binds_asked: true }, { a_day: 3, apart: 3 * 3600, binds_asked: false }], Plan::ACTS['walk'].values_at('free', 'paid')
    assert_equal [7, { 'morning' => 7, 'midday' => 11, 'night' => 17 }], [Plan::DAY_STARTS, Plan::PARTS]
    assert_equal Plan::PARTS.values, Plan::ACTS['greet']['paid'][:opens], 'a greeting in each part of the day'
    Plan::ACTS['greet'].each_value { |line| assert_equal [Plan::DAY_STARTS, line[:opens].sort], [line[:opens].first, line[:opens]], 'the first window opens with the day' }
    Plan::ACTS['walk'].each_value { |line| assert_equal 0, line[:apart] % 3600, 'whole hours, as the page says them' }
    assert Plan::ACTS.frozen? && Plan::ACTS.values.all? { |rows| rows.frozen? && rows.values.all?(&:frozen?) }
    with_row('free') { assert_equal [false, 1, [7]], [Plan.week?, Plan.act('walk')[:a_day], Plan.act('greet')[:opens]] }
    assert_equal [true, 3, [7, 11, 17]], [Plan.week?, Plan.act('walk')[:a_day], Plan.act('greet')[:opens]]
    assert_raises(KeyError) { Plan.act('nap') }
  end

  # One definition says where the acts' day begins, and the free column's one window opens there. The values above are
  # the same whether the table reads that definition or writes its hour again, so the table is read here once more with
  # the day beginning at five: its free window then opens at five. Mutation: write the hour into the free column's line.
  def test_the_free_columns_window_opens_where_the_acts_day_begins
    source = File.read(File.join(PACKAGE, 'lib/kairomone/plan.rb'))
    early = Module.new
    early.module_eval(source.sub('DAY_STARTS = 7', 'DAY_STARTS = 5'))
    plan = early.const_get(:Kairomone, false).const_get(:Plan, false)
    assert_equal [5, 7], [plan::DAY_STARTS, Plan::DAY_STARTS], 'a copy of the table with another hour, the package\'s own is as it was'
    with_row('free') do
      assert_equal [5], plan.act('greet')[:opens]
      assert_equal [[Date.new(2031, 2, 5), 0], [Date.new(2031, 2, 6), 0], [Date.new(2031, 2, 6), 0]], [at(4, 59), at(5, 0), at(6, 59)].map { |time| plan.window(time) },
                   'one window a day, from the hour the day begins'
    end
  end

  # C8: what the owner's page says of the column in use.
  def test_the_numbers_the_page_says_are_those_of_the_column_in_use
    with_row('free') do
      assert_equal({ 'row' => 'free', 'greet' => { 'a_day' => 1 }, 'diary' => { 'a_day' => 1, 'week' => false },
                     'walk' => { 'a_day' => 1, 'apart_hours' => 0, 'binds_asked' => true } }, Plan.numbers)
    end
    assert_equal({ 'row' => 'paid', 'greet' => { 'a_day' => 3 }, 'diary' => { 'a_day' => 1, 'week' => true },
                   'walk' => { 'a_day' => 3, 'apart_hours' => 3, 'binds_asked' => false } }, Plan.numbers)
    assert_equal Plan.numbers, JSON.parse(JSON.generate(Plan.numbers)), 'as it travels in an event'
  end

  # C3: midnight is not a new morning. The same day in both columns.
  def test_the_acts_day_begins_at_seven_in_the_morning_local_time
    both do
      assert_equal [Date.new(2031, 2, 5), Date.new(2031, 2, 6), Date.new(2031, 2, 6), Date.new(2031, 2, 6)],
                   [at(6, 59), at(7, 0), at(23, 59), at(0, 0, day: 7)].map { |time| Plan.day(time) }
      assert_equal Date.new(2031, 2, 6), Plan.day(at(7, 0).getutc), 'a time is taken for the local hour it is'
      assert_equal Date.new(2026, 12, 31), Plan.day(Time.new(2027, 1, 1, 3, 0, 0)), 'the night of the year\'s end belongs to the old year'
    end
  end

  # Europe/Zurich: on 2026-03-29 the clocks go from two to three, on 2026-10-25 from three back to two. Seven hours
  # subtracted from the time would end at six or at eight on those days.
  def test_the_acts_day_begins_at_seven_on_the_days_the_clocks_change_too
    with_zone('Europe/Zurich') do
      [[2026, 3, 29], [2026, 10, 25]].each do |year, month, day|
        date = Date.new(year, month, day)
        assert_equal [date - 1, date - 1, date, date, date],
                     [[0, 30], [6, 59], [7, 0], [8, 1], [23, 0]].map { |hour, minute| Plan.day(Time.new(year, month, day, hour, minute, 0)) }, date.to_s
        assert_equal date, Plan.day(Time.new(year, month, day + 1, 6, 59, 0)), date.to_s
      end
    end
  end

  # C4: the part of the day the greeting's signal names, by the same three hours in both columns.
  def test_the_part_of_the_day_is_the_same_in_both_columns
    parts = (0..23).to_h { |hour| [hour, hour < 7 || hour >= 17 ? 'night' : hour < 11 ? 'morning' : 'midday'] }
    both { assert_equal parts, (0..23).to_h { |hour| [hour, Plan.part(at(hour, 30))] } }
    assert_equal %w[night morning morning midday midday night], [at(6, 59), at(7, 0), at(10, 59), at(11, 0), at(16, 59), at(17, 0)].map { |time| Plan.part(time) }
  end

  # C4: a greeting comes at most once in a window. Free: the acts' day. Paid: the part of the day, the last to seven.
  def test_the_greetings_window_is_the_day_in_the_free_column_and_the_part_of_the_day_in_the_paid_one
    hours = (0...48).map { |n| at(7, 0) + (n * 3600) + 1800 } # every hour of two acts' days, from 07:30
    runs = ->(windows) { windows.chunk_while { |a, b| a == b }.map(&:length) }
    with_row('free') do
      windows = hours.map { |time| Plan.window(time) }
      assert_equal [[24, 24], [[Date.new(2031, 2, 6), 0], [Date.new(2031, 2, 7), 0]]], [runs.call(windows), windows.uniq]
    end
    windows = hours.map { |time| Plan.window(time) }
    assert_equal [4, 6, 14, 4, 6, 14], runs.call(windows), 'from 7, from 11, and from 17 to seven the next morning'
    assert_equal [0, 1, 2, 0, 1, 2].zip([6, 6, 6, 7, 7, 7]).map { |n, day| [Date.new(2031, 2, day), n] }, windows.uniq
    assert_equal Plan.window(at(23, 0)), Plan.window(at(6, 59, day: 7)), 'the hours before seven are the night before\'s'
    refute_equal Plan.window(at(6, 59, day: 7)), Plan.window(at(7, 0, day: 7))
    assert_equal [Date.new(2026, 12, 31), 2], Plan.window(Time.new(2027, 1, 1, 0, 30, 0))
  end

  # C5, C6: the one rule of what the column leaves of walks, which the library (Instance#walk_room) and its refusal
  # (walk_start) read. asked: may a walk the owner asks for start; own: may one it takes by itself.
  def test_what_the_column_leaves_of_walks
    now = at(12)
    room = ->(taken, last = nil, out: false) { Plan.walk_room(taken: taken, last: last, out: out, now: now) }
    assert_equal({ row: 'paid', a_day: 3, taken: 0, last_at: nil, asked: true, own: true }, room.call(0))
    assert_equal [true, false], [3 * 3600, (3 * 3600) - 1].map { |ago| room.call(2, now - ago)[:own] }, 'three hours after the walk before'
    assert_equal (now - 60).getutc.iso8601, room.call(1, now - 60)[:last_at]
    assert_equal [[true, false]] * 2, [3, 7].map { |taken| room.call(taken, now - 86_400).values_at(:asked, :own) }, 'a walk the owner asks for is never refused'
    assert_equal [false, false, false], [0, 1, 99].map { |taken| Plan.walks_taken?(taken) }
    with_row('free') do
      assert_equal({ row: 'free', a_day: 1, taken: 0, last_at: nil, asked: true, own: true }, room.call(0))
      assert_equal [true, true], room.call(0, now - 60).values_at(:asked, :own), 'the walk before was another day\'s: no hours lie between'
      assert_equal [false, false], room.call(1, now - 86_400).values_at(:asked, :own), 'one a day, whoever asks'
      assert_equal [true, false], room.call(1, now - 60, out: true).values_at(:asked, :own), 'the one still out is handed back, which is no second walk'
      assert_equal [false, true, true], [0, 1, 2].map { |taken| Plan.walks_taken?(taken) }
    end
    # What is unknown leaves nothing, and says no number.
    both do
      assert_equal [nil, nil, false, false], room.call(nil, now - 60, out: true).values_at(:taken, :last_at, :asked, :own)
      assert_equal %i[row a_day taken last_at asked own], room.call(nil).keys
    end
  end
end
