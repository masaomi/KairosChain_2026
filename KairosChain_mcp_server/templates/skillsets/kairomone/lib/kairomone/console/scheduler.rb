# frozen_string_literal: true

module Kairomone
  module Console
    # What a Kairomone does without being spoken to, as far as the console has a part in it: it gives the signal, and
    # the companion does the act in a turn of its own (Session#start_console_turn). A signal is never the owner's word.
    #
    # - Greeting, diary and walk are off until the owner switches them on, for one Kairomone at a time, and each comes
    #   at most once a day.
    # - Learning through the day is one run the owner started with a count and an end time. The console only signals its
    #   next cycles; it never starts a run ("Kairomone never starts a cycle or a run by itself").
    #
    # tick(now) looks once and never sleeps; one thread of the console process calls it, so all of this ends with the
    # console. Whatever cannot be read, saved or done means that nothing starts, and the page is told so.
    class Scheduler
      # The one table. quiet: seconds since the last thing said, answered or finished. page: only for the individual an
      # open page shows, so the owner's answer reaches the one that spoke. auto: only in the mode that asks nobody.
      # limit: seconds after which the Session ends the turn. words: the one sentence of the signal.
      ACTS = {
        'learn' => { quiet: 60, page: false, auto: true, limit: 20 * 60, words: 'いま動いている学習を、1回だけ進めてください。' },
        'greet' => { quiet: 600, page: true, auto: false, limit: 3 * 60, words: '持ち主に短く話しかけてください。' },
        'diary' => { quiet: 600, page: true, auto: true, limit: 5 * 60, words: '今日の日記を書いてください。' },
        'walk' => { quiet: 600, page: true, auto: true, limit: 15 * 60, words: '散歩に行ってください。' }
      }.each_value(&:freeze).freeze
      # The acts with a switch, in the order they are looked at. An act taken out here is hidden on the page and never due.
      OFFERED = %w[greet diary walk].freeze
      OPENING = 'コンソールからの合図です。持ち主の言葉ではありません。'
      # Seconds between two daily acts: each closes the message box while it runs.
      APART = 30 * 60
      # Seconds a page has been open before anything is said on it.
      SETTLE = 10
      # A day begins at seven in the morning, local time: midnight is not a new morning, and a page left open overnight
      # does not get the acts of the next day while everybody sleeps.
      DAY_STARTS = 7
      TICK = 2
      # A page tells whether the owner is typing only when it asks for events, so its word counts while it is this fresh;
      # one that says "typing" holds everything back until it would have asked again.
      POLL_FRESH = 5
      POLL_KEEPS = 40
      # A page that has not asked for this long was closed; the next one is newly opened.
      POLL_GAP = 120
      # After a read that failed or found nothing to do, that act is not looked into again for this long.
      LOOK_AGAIN = 600
      # Learning through the day: the bounds of what the page may ask for.
      EVERY = (10..720).freeze
      CYCLES = (1..999).freeze
      # The page asks for a time today or tomorrow; the day the clock is set back has 25 hours.
      WITHIN = (25 * 3600) + 300
      # Seconds that must be left before the end for a signal: a worker's whole lease (Autonomy::MAX_LEASE). A cycle that
      # begins later can be cut by the end of the run, and its count is not given back. The page asks for the same.
      ROOM = 15 * 60
      # Signals in a row that moved the run by no cycle before the console stops signalling.
      MISSES = 2
      # A run recorded this many seconds before the request was taken is still the run it asked for (two readings of the clock).
      SLACK = 5
      FILE_LIMIT = 64 * 1024
      SCHEMA = 1

      # The page's own sentence (console.html PLACE learnEvery, learnEveryTopic), with its ID, as the last line of the
      # message: the page puts it after what the owner had already typed (console.html, place). Nothing else arms the
      # signals: not the owner's own wording, and not this sentence with a change in it or with words after it.
      ASKED = /\A(?m:.*\n)?Kairomone「[^「」\n]*」（識別子: (?<id>[a-z][a-z0-9_-]{0,63})）に(?:「[^「」\n]+」について)?、(?<every>\d{1,3})分おきに(?<cycles>\d{1,3})回、[^（）\n]*（(?<end>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:Z|[+-]\d\d:\d\d))）まで学習させて\n?\z/
      # This one and the next are the whole message, so quoting one in a question does nothing. Placed after the owner's own
      # words they still take effect, through what the run and the ledger say once the companion has acted.
      STOPPED = /\AKairomone「[^「」\n]*」（識別子: (?<id>[a-z][a-z0-9_-]{0,63})）の学習を止めて\n?\z/
      # The page's walkNow: the owner's own request. The switch's line shows that walk too.
      WALKED = /\AKairomone「[^「」\n]*」（識別子: (?<id>[a-z][a-z0-9_-]{0,63})）を散歩に行かせて\n?\z/
      ID_LINE = /\A\[Kairomone: (?<id>[a-z][a-z0-9_-]{0,63})\]\n/

      class Unreadable < StandardError; end

      def self.signal(act, kairomone)
        "#{Session.act_marker(act, kairomone)}\n\n#{OPENING}#{ACTS.fetch(act)[:words]}"
      end

      # The three reads of initialize, for the individuals of this data directory.
      def self.reads(data_dir)
        { listed: -> { Host.new(host_root: data_dir).listing.map { |l| l[:listing_id] } },
          growth: ->(id) { Autonomy.new(instance: Instance.new(host_root: data_dir, kairomone: id)).status },
          today: ->(act, id) { View.today(data_dir, id, act) } }
      end

      # path: the file that keeps the switches and the last time of each act across starts. listed: () => the listing
      # IDs of this host. growth: (listing ID) => Autonomy#status of that individual, which writes nothing. today: (act,
      # listing ID) => what that individual's own record says of its diary or its walks (View.today).
      def initialize(session:, path:, listed:, growth:, today:, clock: -> { Time.now }, log: ->(_entry) {})
        @session = session
        @path = path
        @listed = listed
        @growth = growth
        @today = today
        @clock = clock
        @log = log
        # Switches and ticks take turns, so an act whose "off" has been answered cannot start any more.
        @lock = Mutex.new
        @page_lock = Mutex.new
        @page = { seen: nil, opened: nil, typing: false, typed: nil, shown: nil }
        @looked = {} # [act, listing ID] => when a look found nothing to do or could not read
        @trouble = nil
        @plan = nil
        @kairomones = {}
        load_file
      end

      # Shows the state to the page and starts the one thread. => the thread
      def start!
        @lock.synchronize { announce }
        Thread.new do
          until @session.stopped?
            sleep TICK
            tick
          end
        end
      end

      # One look at the clock. Starts at most one turn.
      def tick(now = @clock.call)
        @session.close_overdue_turn!(now)
        @lock.synchronize do
          next if @trouble == 'error' || @session.stopped?
          follow_plan(now)
          next unless @session.accepting?
          learn_due?(now) ? signal_learning(now) : daily(now)
        end
        nil
      rescue StandardError => e
        fail!(e)
        nil
      end

      # A page asked for events: it is open, shows this individual, and the owner is typing in its box or not.
      def page_seen(typing: false, shown: nil)
        now = @clock.call
        @page_lock.synchronize do
          @page[:opened] = now unless @page[:seen] && (now - @page[:seen]).between?(0, POLL_GAP)
          @page[:seen] = now
          @page[:typing] = typing
          @page[:typed] = now if typing
          @page[:shown] = shown.is_a?(String) && Paths::ID.match?(shown) ? shown : nil
        end
        nil
      end

      # The owner's switch. For learning only "off" is taken: it starts with the owner's request, never with a switch.
      # => the number of the event that shows the change, or [:refused, reason]
      def set(act:, kairomone:, on:)
        return [:refused, 'invalid_act'] unless OFFERED.include?(act) || act == 'learn'
        return [:refused, 'invalid_kairomone'] unless kairomone.is_a?(String) && Paths::ID.match?(kairomone)
        return [:refused, 'invalid_value'] unless [true, false].include?(on) && !(act == 'learn' && on)
        @lock.synchronize do
          next [:refused, 'stopped'] if @session.stopped?
          if act == 'learn'
            end_plan('owner', quiet: true) if @plan && active? && @plan['kairomone'] == kairomone
          elsif on
            reason = switch_on(act, kairomone)
            next [:refused, reason] if reason
          else
            switch_off(act, kairomone)
          end
          announce
        end
      end

      # The owner's message was taken: the page's request for learning at intervals arms the signals, its request to stop
      # learning ends them, and its request for a walk is the walk of the day. Called only after the Session accepted the
      # message, so a refused one does none of this.
      def owner_sent(text)
        line = ID_LINE.match(text.to_s)
        return nil unless line
        asked, stopped, walked = [ASKED, STOPPED, WALKED].map do |sentence|
          found = sentence.match(line.post_match)
          found if found && found[:id] == line[:id]
        end
        return nil unless asked || stopped || walked
        @lock.synchronize do
          next if @trouble == 'error'
          walked_now(line[:id]) if walked
          if asked
            # As on the page, one plan at a time: the sentence quoted while signals run does not take their place.
            arm(asked) unless @plan && active?
          elsif stopped && @plan && active? && @plan['kairomone'] == line[:id]
            end_plan('owner')
          end
        end
        nil
      rescue StandardError => e
        fail!(e)
        nil
      end

      # What the page shows, whole.
      def state
        broken = @trouble == 'error'
        { 'offered' => OFFERED,
          'kairomones' => @kairomones.transform_values do |acts|
            acts.transform_values { |a| { 'on' => a['on'] && !broken, 'last' => stamp(a['last']) } }
          end,
          'learn' => @plan && plan_state, 'trouble' => @trouble }
      end

      private

      # --- the acts of a day ---------------------------------------------------

      def daily(now)
        id = page_ready(now) or return
        OFFERED.each do |act|
          next unless daily_due?(act, id, now) && wanted?(act, id, now)
          # The reading took time: by now the page may show another one, or its owner may be typing.
          return unless page_ready(@clock.call) == id
          next unless start(act, id)
          @kairomones[id][act]['last'] = now
          unless save
            # The day's act could come again after a restart, so without a file nothing more is started.
            all_off
            @trouble = 'unwritable'
          end
          announce
          return
        end
      end

      def daily_due?(act, id, now)
        kept = @kairomones.dig(id, act)
        return false unless @trouble.nil? && kept && kept['on']
        # Kept before the clock was set back: it counts as today, and from now on as a time that passes.
        if kept['last'] && kept['last'] > now
          kept['last'] = now
          save
          announce
        end
        return false if ACTS[act][:auto] && !@session.auto?
        return false if kept['last'] && day(kept['last']) == day(now)
        return false if @kairomones.values.flat_map(&:values).any? { |a| a['last'] && (now - a['last']).between?(0, APART) }
        return false unless quiet?(act, now) && look?(act, id, now)
        listed?(id) || look_later(act, id, now)
      end

      # A walk the owner asked for, whether its switch is on or off. A file that could not be read stays as it is.
      def walked_now(id)
        return unless listed?(id)
        ((@kairomones[id] ||= {})['walk'] ||= { 'on' => false })['last'] = @clock.call
        save unless @trouble
        announce
      end

      # Whether the individual's own record leaves the act to be done, whoever asked for the last one and in what words. A
      # diary: today's entry is not written, and something was learned since the last one. A walk: none was taken on this
      # day, and no finds wait for the owner, which a new walk would push out. What cannot be read starts nothing.
      def wanted?(act, id, now)
        return true if act == 'greet'
        said = read { @today.call(act, id) }
        open = if said.nil? then false
               elsif act == 'diary' then said['written'] == false && said['learned'] == true
               else said['waits'] == false && (said['last'].nil? || day(said['last']) != day(now))
               end
        open || look_later(act, id, now)
      end

      # The greeting may open a conversation nobody has begun; everything else, and a greeting after something was said,
      # waits until the owner has had time to answer what stands there, counted from the opening of the page at least.
      def quiet?(act, now)
        last = @session.last_activity_at
        return true if last.nil? && act == 'greet'
        base = [last, ACTS[act][:page] ? @page_lock.synchronize { @page[:opened] } : nil].compact
        # A time that is still to come was read before the clock was set back; it says nothing now.
        base.select { |at| at <= now }.all? { |at| now - at >= ACTS[act][:quiet] }
      end

      # => the individual shown by a page that is open, has settled, and has just said that nobody is typing
      def page_ready(now)
        page = @page_lock.synchronize { @page.dup }
        page[:shown] if fresh?(page, now) && !typed?(page, now) && now - page[:opened] >= SETTLE
      end

      def page_quiet?(now)
        page = @page_lock.synchronize { @page.dup }
        return false if typed?(page, now)
        page[:seen].nil? || !(now - page[:seen]).between?(0, POLL_KEEPS) || fresh?(page, now)
      end

      def fresh?(page, now) = !page[:seen].nil? && !page[:typing] && (now - page[:seen]).between?(0, POLL_FRESH)
      def typed?(page, now) = !page[:typed].nil? && (now - page[:typed]).between?(0, POLL_KEEPS)

      # The local date the hour belongs to. Seven hours are not subtracted: on the days the clocks change they would end at
      # six or at eight.
      def day(time)
        local = time.getlocal
        local.to_date - (local.hour < DAY_STARTS ? 1 : 0)
      end

      # --- learning through the day --------------------------------------------

      def active? = @plan['state'] != 'ended'

      def arm(asked)
        every = asked[:every].to_i
        cycles = asked[:cycles].to_i
        now = @clock.call
        ends = begin
          Time.iso8601(asked[:end])
        rescue ArgumentError
          return
        end
        return unless EVERY.cover?(every) && CYCLES.cover?(cycles) && (ends - now).positive? && ends - now <= WITHIN
        @plan = { 'kairomone' => asked[:id], 'every' => every, 'cycles' => cycles, 'end_at' => ends, 'armed_at' => now, 'run_id' => nil,
                  'claims' => 0, 'misses' => 0, 'signals' => 0, 'signalled' => false, 'next_at' => following(now, every, ends),
                  'checked' => nil, 'unread' => false, 'state' => 'armed', 'why' => nil }
        keep_plan
        announce
      end

      # Only so that the next start can say that the signals ended with this one: a plan needs no file to run, and a file
      # that could not be read is left as it is until the owner switches something on.
      def keep_plan
        save unless @trouble
      end

      def following(now, every, ends)
        at = now + (every * 60)
        room?(at, ends) ? at : nil
      end

      def room?(at, ends) = ends - at >= ROOM

      def end_plan(why, quiet: false)
        @plan.merge!('state' => 'ended', 'why' => why, 'next_at' => nil, 'unread' => false)
        keep_plan
        announce unless quiet
      end

      # What time and the end of a turn have decided. The run is read once when a turn has ended (the one the owner asked
      # in, and every one after it), so the page is told of an end when it happens and not at the next signal.
      def follow_plan(now)
        return unless @plan && active?
        return end_plan('exited') if @session.exited?
        return end_plan('time') if now >= @plan['end_at']
        return if @session.turn_open? || @plan['checked'] == @session.turns_ended
        read_plan(now)
      end

      # => whether the plan is still active and its run was read
      def read_plan(now)
        return false unless look?('learn', @plan['kairomone'], now)
        ended = @session.turns_ended
        growth = read_growth(@plan['kairomone'])
        unless growth
          look_later('learn', @plan['kairomone'], now)
          unless @plan['unread']
            @plan['unread'] = true
            announce
          end
          return false
        end
        run = growth['live'] ? growth['run'] : nil
        why = @plan['run_id'] ? why_ended(growth, run) : bind(growth, run)
        why ||= count_signal(run)
        if why
          end_plan(why)
          return false
        end
        changed = @plan['checked'].nil? || @plan['unread']
        @plan.merge!('checked' => ended, 'unread' => false)
        announce if changed
        true
      end

      # The run the owner's message started: the live one, or one that began after it and has ended already.
      def bind(growth, run)
        if run && asked_for?(run)
          @plan.merge!('run_id' => run['run_id'], 'state' => 'live')
          return nil
        end
        ended = Array(growth['ended_runs']).find { |r| asked_for?(r) }
        ended ? reason_of(ended) : 'no_run'
      end

      # It began after the request, with exactly the count and the end time the page's sentence names. A run another
      # session started for the same individual in that moment is not this one: this session does not hold its token.
      def asked_for?(run)
        at = started(run)
        stop = run['stop']
        !at.nil? && at >= @plan['armed_at'] - SLACK && stop.is_a?(Hash) && stop['cycles'] == @plan['cycles'] &&
          Time.iso8601(stop['end_at'].to_s) == @plan['end_at']
      rescue ArgumentError
        false
      end

      def why_ended(growth, run)
        return nil if run && run['run_id'] == @plan['run_id']
        reason_of(Array(growth['ended_runs']).find { |r| r['run_id'] == @plan['run_id'] } || {})
      end

      def reason_of(ended) = { 'count_reached' => 'count', 'end_time' => 'time' }.fetch(ended['reason'], 'run_ended')

      # Two signals in a row that moved nothing: the session no longer holds the run, or something refuses each cycle.
      def count_signal(run)
        claims = run['claims'].to_i
        if @plan['signalled']
          @plan['misses'] = claims > @plan['claims'] ? 0 : @plan['misses'] + 1
          @plan['signalled'] = false
        end
        @plan['claims'] = claims
        return 'count' if claims >= @plan['cycles']
        'no_progress' if @plan['misses'] >= MISSES
      end

      def started(run)
        Time.iso8601(run['started_at'].to_s)
      rescue ArgumentError
        nil
      end

      def learn_due?(now)
        return false unless @plan && @plan['state'] == 'live' && @plan['next_at'] && now >= @plan['next_at']
        # Held back until too late (the machine slept, the owner was talking): no signal comes any more.
        unless room?(now, @plan['end_at'])
          @plan['next_at'] = nil
          announce
          return false
        end
        return false unless @session.auto? && quiet?('learn', now) && page_quiet?(now)
        # The run may have been stopped from another session since it was last read.
        read_plan(now)
      end

      def signal_learning(now)
        return unless start('learn', @plan['kairomone'])
        # From the start of this signal: after the machine slept there is one signal, never the missed ones.
        @plan.merge!('signalled' => true, 'signals' => @plan['signals'] + 1, 'next_at' => following(now, @plan['every'], @plan['end_at']))
        announce
      end

      def plan_state
        @plan.slice('kairomone', 'every', 'cycles', 'state', 'why', 'signals', 'unread')
             .merge('end_at' => stamp(@plan['end_at']), 'next_at' => stamp(@plan['next_at']))
      end

      # --- what is read --------------------------------------------------------

      def start(act, id)
        @session.start_console_turn(act: act, kairomone: id, text: self.class.signal(act, id), limit: ACTS[act][:limit]) == :accepted
      end

      # One individual that cannot be read holds back its own acts and nobody else's.
      def read_growth(id) = read { @growth.call(id) }

      def read
        value = yield
        value.is_a?(Hash) ? value : nil
      rescue StandardError
        nil
      end

      def listed?(id)
        @listed.call.include?(id)
      rescue StandardError
        false
      end

      def look?(act, id, now)
        looked = @looked[[act, id]]
        looked.nil? || !(now - looked).between?(0, LOOK_AGAIN)
      end

      def look_later(act, id, now)
        @looked[[act, id]] = now
        false
      end

      # --- switches ------------------------------------------------------------

      def switch_on(act, id)
        return 'broken' if @trouble == 'error'
        return 'invalid_kairomone' unless listed?(id)
        kept = (@kairomones[id] ||= {})[act] ||= { 'last' => nil }
        was = kept['on']
        kept['on'] = true
        unless save
          kept['on'] = was || false
          return 'unwritable'
        end
        @trouble = nil
        @looked.delete([act, id])
        nil
      end

      def switch_off(act, id)
        kept = @kairomones.dig(id, act)
        return unless kept && kept['on']
        kept['on'] = false
        return if save
        # Off in memory, but the file still says on: the others are turned off too, and the page says why.
        all_off
        @trouble ||= 'unwritable'
      end

      def all_off
        @kairomones.each_value { |acts| acts.each_value { |a| a['on'] = false } }
      end

      # An error here is the console's own fault, not one individual's: nothing starts until the console does again. The
      # file keeps what the owner chose.
      def fail!(error)
        @lock.synchronize do
          next if @trouble == 'error'
          @trouble = 'error'
          @plan&.merge!('state' => 'ended', 'why' => 'error', 'next_at' => nil)
          @log.call('at' => stamp(@clock.call), 'event' => 'acts_error', 'class' => error.class.name.to_s[0, 128])
          announce
        end
      rescue StandardError
        nil
      end

      def announce = @session.announce_acts(state)
      def stamp(time) = time&.getutc&.iso8601

      # --- the file ------------------------------------------------------------

      def load_file
        data = read_file or return
        @kairomones = switches!(data)
        plan = data['learn']
        raise Unreadable unless plan.nil? || (plan.is_a?(Hash) && Paths::ID.match?(plan['kairomone'].to_s))
        # The run may be live, but this start's session does not hold its token, so it cannot be led on.
        return unless plan
        raise Unreadable unless plan.values_at('every', 'cycles').all?(Integer)
        @plan = { 'kairomone' => plan['kairomone'], 'every' => plan['every'], 'cycles' => plan['cycles'], 'end_at' => time!(plan['end_at']),
                  'state' => 'ended', 'why' => 'restarted', 'next_at' => nil, 'signals' => 0, 'unread' => false }
        save
      rescue Unreadable, JSON::ParserError, SystemCallError, ArgumentError, TypeError, EncodingError
        @kairomones = {}
        @plan = nil
        @trouble = 'unreadable'
      end

      def read_file
        raw = File.open(@path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |io|
          raise Unreadable unless io.stat.file? && io.stat.size <= FILE_LIMIT
          io.read(FILE_LIMIT + 1).to_s
        end
        data = JSON.parse((+raw).force_encoding(Encoding::UTF_8), max_nesting: 8)
        raise Unreadable unless data.is_a?(Hash) && data['schema_version'] == SCHEMA && data['kairomones'].is_a?(Hash)
        data
      rescue Errno::ENOENT
        nil
      end

      def switches!(data)
        data['kairomones'].to_h do |id, acts|
          raise Unreadable unless Paths::ID.match?(id) && acts.is_a?(Hash)
          [id, acts.slice(*ACTS.keys).to_h do |act, kept|
            raise Unreadable unless kept.is_a?(Hash) && [true, false].include?(kept['on'])
            [act, { 'on' => kept['on'], 'last' => kept['last'] && time!(kept['last']) }]
          end]
        end
      end

      def time!(value)
        raise Unreadable unless value.is_a?(String)
        Time.iso8601(value)
      end

      # => whether the file now holds the state. Written beside and renamed, so a reader finds the old or the new whole.
      def save
        data = { 'schema_version' => SCHEMA,
                 'kairomones' => @kairomones.transform_values { |acts| acts.transform_values { |a| a.merge('last' => stamp(a['last'])) } },
                 'learn' => @plan && active? ? @plan.slice('kairomone', 'every', 'cycles').merge('end_at' => stamp(@plan['end_at'])) : nil }
        text = JSON.pretty_generate(data) + "\n"
        return false if text.bytesize > FILE_LIMIT
        temp = "#{@path}.#{SecureRandom.hex(6)}.tmp"
        begin
          File.open(temp, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) { |io| io.write(text) }
          File.rename(temp, @path)
        ensure
          File.unlink(temp) if File.exist?(temp)
        end
        true
      rescue SystemCallError, IOError
        false
      end
    end
  end
end
