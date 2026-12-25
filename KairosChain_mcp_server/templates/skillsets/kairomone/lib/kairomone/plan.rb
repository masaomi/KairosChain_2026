# frozen_string_literal: true

module Kairomone
  # The free and the paid column (the operator's words of 2026-12-21 and
  # 2026-12-24): what a Kairomone may do by itself in a day, and which column
  # holds on this host. The numbers are provisional and stand here and nowhere
  # else; the skills' own table (Skill::CAPS) reads the same column.
  #
  # On the owner's own machine the paid column holds: nothing local is braked
  # (their words of 2026-12-02). A host that serves a free plan starts its
  # KairosChain server and its console with KAIROMONE_PLAN_ROW=free; nothing in
  # this package sets it, and without it, or with any other word, the paid
  # column holds.
  module Plan
    ROWS = %w[free paid].freeze
    ENV_NAME = 'KAIROMONE_PLAN_ROW'
    # The acts' day begins at seven in the morning, local time: midnight is not
    # a new morning, and a page left open overnight does not get the acts of
    # the next day while everybody sleeps.
    DAY_STARTS = 7
    # The local hours at which a part of the day begins: morning, midday,
    # night. The night runs to DAY_STARTS of the next morning.
    PARTS = { 'morning' => 7, 'midday' => 11, 'night' => 17 }.freeze

    # greet  opens: the local hours at which a new window opens; one greeting
    #        in a window, so their number is the greetings of a day. The free
    #        column's one window is the acts' day, so it opens at DAY_STARTS
    #        and at no hour written here a second time.
    # diary  a_day: entries of a calendar day (the tool's own rule, diary.rb);
    #        week: whether a week's reflection is written beside them.
    # walk   a_day: walks of an acts' day; apart: seconds after the walk
    #        before, for one of its own; binds_asked: whether a walk the owner
    #        asks for is bound too (free), or only the walks it takes by itself.
    ACTS = {
      'greet' => { 'free' => { opens: [DAY_STARTS].freeze }.freeze, 'paid' => { opens: PARTS.values.freeze }.freeze }.freeze,
      'diary' => { 'free' => { a_day: 1, week: false }.freeze, 'paid' => { a_day: 1, week: true }.freeze }.freeze,
      'walk' => { 'free' => { a_day: 1, apart: 0, binds_asked: true }.freeze,
                  'paid' => { a_day: 3, apart: 3 * 3600, binds_asked: false }.freeze }.freeze
    }.freeze

    module_function

    # The column in use.
    def row = ENV[ENV_NAME] == 'free' ? 'free' : 'paid'

    # One act's line of the table in the column in use.
    def act(name) = ACTS.fetch(name).fetch(row)

    # Whether the column in use has a week's reflection.
    def week? = act('diary')[:week] == true

    # The local date the hour belongs to. Seven hours are not subtracted: on
    # the days the clocks change they would end at six or at eight.
    def day(time)
      local = time.getlocal
      local.to_date - (local.hour < DAY_STARTS ? 1 : 0)
    end

    # 'morning', 'midday' or 'night', by the local hour, in both columns.
    def part(time)
      hour = time.getlocal.hour
      PARTS.keys.reverse.find { |name| hour >= PARTS[name] } || PARTS.keys.last
    end

    # The greeting's window a time lies in, in the column in use: its acts'
    # day and how many windows of that day have opened before it. The hours
    # before DAY_STARTS belong to the day before and to its last window.
    def window(time)
      hour = time.getlocal.hour
      opens = act('greet')[:opens]
      [day(time), hour < DAY_STARTS ? opens.length - 1 : opens.count { |from| hour >= from } - 1]
    end

    # Whether the column in use gives no further walk on an acts' day that
    # has this many, whoever asks.
    def walks_taken?(taken) = act('walk')[:binds_asked] && taken >= act('walk')[:a_day]

    # What the column in use leaves of walks at a time, from what is known of
    # them: how many began on the acts' day of that time (nil: unknown), when
    # the last one began (a Time, or nil for none), and whether the newest of
    # today's is still out, with no finds yet and not closed. The one rule
    # the library (Instance#walk_room) and its refusal (walk_start) read.
    # asked: may a walk the owner asks for start (one still out is handed
    # back, which is no further walk); own: may one it takes by itself. What
    # is unknown leaves nothing.
    def walk_room(taken:, last:, out:, now:)
      line = act('walk')
      known = !taken.nil?
      { row: row, a_day: line[:a_day], taken: taken, last_at: known ? last&.getutc&.iso8601 : nil,
        asked: known && (!walks_taken?(taken) || out == true),
        own: known && taken < line[:a_day] && (last.nil? || now - last >= line[:apart]) }
    end

    # The numbers of the column in use as the owner's page says them (the acts
    # event's `plan`). The table keeps whole hours between two walks.
    def numbers
      walk = act('walk')
      { 'row' => row, 'greet' => { 'a_day' => act('greet')[:opens].length },
        'diary' => { 'a_day' => act('diary')[:a_day], 'week' => week? },
        'walk' => { 'a_day' => walk[:a_day], 'apart_hours' => walk[:apart] / 3600, 'binds_asked' => walk[:binds_asked] } }
    end
  end
end
