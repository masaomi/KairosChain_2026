# frozen_string_literal: true

module Kairomone
  module Console
    # What a Kairomone does without being spoken to, as far as the console has a part in it: it gives the signal, and
    # the companion does the act in a turn of its own (Session#start_console_turn). A signal is never the owner's word.
    #
    # - Greeting, diary and walk have a switch each, for one Kairomone at a time. A switch comes on only by the owner:
    #   by their press on it, or at a birth, by the boxes they left ticked beside the creation draft on their page
    #   (BIRTH). How often an act comes in a day is the column's (Plan::ACTS). The week's reflection follows the diary's
    #   switch.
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
        'week' => { quiet: 600, page: true, auto: true, limit: 5 * 60, words: '今週のふりかえりを書いてください。' },
        'walk' => { quiet: 600, page: true, auto: true, limit: 15 * 60, words: '散歩に行ってください。' }
      }.each_value(&:freeze).freeze
      # The acts with a switch, in the order they are looked at. An act taken out here is hidden on the page and never due.
      OFFERED = %w[greet diary walk].freeze
      # An act with no switch of its own, and the act whose switch it follows.
      FOLLOWS = { 'week' => 'diary' }.freeze
      # The acts of a day in the order they are looked at: each follower right after the act it follows, so at a look
      # at which both are due the day's entry is signalled first.
      DAILY = OFFERED.flat_map { |act| [act, *FOLLOWS.filter_map { |follower, of| follower if of == act }] }.freeze
      # The acts the file keeps a switch and times for.
      KEPT = (ACTS.keys - FOLLOWS.keys).freeze
      OPENING = 'コンソールからの合図です。持ち主の言葉ではありません。'
      # What the greeting's signal says of the hour (Plan.part), so that three greetings of a day are not three times the same.
      PARTS = { 'morning' => 'いまは朝です。', 'midday' => 'いまは昼です。', 'night' => 'いまは夜です。' }.freeze
      # Whether a Kairomone made from a creation draft on the owner's page starts with the acts whose boxes stood ticked
      # beside that draft (additions of 2026-12-24, B1 to B3). With false no boxes are held, the page draws none, and
      # every Kairomone starts with no switch, as before.
      # Provisional (P11): the ticks live in this process only, never in a file. A restart of the console forgets an
      # untick, and the card shows three ticks again.
      BIRTH = true
      # Seconds between two daily acts: each closes the message box while it runs.
      APART = 30 * 60
      # Seconds a page has been open before anything is said on it.
      SETTLE = 10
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
      # The acts' day a count of walks belongs to, as the file keeps it.
      DAY = /\A\d{4}-\d{2}-\d{2}\z/
      # More walks than any column gives in a day. The count goes up only with a walk signal of the console's own, and
      # none comes once the day has the column's number of them (leaves?), so a count above it was not written here.
      COUNT_MAX = 999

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

      # The text of a signal: the marker line, an empty line, the opening and the act's one sentence. The greeting's
      # also says the part of the day at the time given (now); no other act's words depend on the time.
      def self.signal(act, kairomone, now = Time.now)
        words = ACTS.fetch(act)[:words]
        words += PARTS.fetch(Plan.part(now)) if act == 'greet'
        "#{Session.act_marker(act, kairomone)}\n\n#{OPENING}#{words}"
      end

      # The four reads of initialize, for the individuals of this data directory.
      def self.reads(data_dir)
        { listed: -> { Host.new(host_root: data_dir).listing.map { |l| l[:listing_id] } },
          growth: ->(id) { Autonomy.new(instance: Instance.new(host_root: data_dir, kairomone: id)).status },
          today: ->(act, id, now) { View.today(data_dir, id, act, now) },
          # Through the one rule the tool and the view read (Host#waiting_draft).
          drafted: -> { Host.new(host_root: data_dir).waiting_draft&.slice('draft', 'listing_id') } }
      end

      # path: the file that keeps the switches and the last time of each act across starts. listed: () => the listing
      # IDs of this host; it raises when it cannot read. growth: (listing ID) => Autonomy#status of that individual,
      # which writes nothing. today: (act, listing ID, the time of the look) => what that individual's own record says
      # of its diary, its week or its walks (View.today). drafted: () => the host's creation draft that waits, as
      # { 'draft' => sha256, 'listing_id' => ID }, or nil; it raises when it cannot read. Without one no draft ever
      # waits, and no boxes are held.
      def initialize(session:, path:, listed:, growth:, today:, drafted: -> {}, clock: -> { Time.now }, log: ->(_entry) {})
        @session = session
        @path = path
        @listed = listed
        @growth = growth
        @today = today
        @drafted = drafted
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
        @birth = nil       # { 'draft', 'kairomone' }: the waiting draft whose boxes the page shows; at most one
        @boxes = three     # the boxes' ticks, one set whatever draft they are shown for
        @gone = false      # whether the last look found that draft neither waiting nor made
        @answered = false  # whether a turn the owner's page began after the boxes stood is open, or ended and no look has settled it
        @roster = nil      # the listing IDs at the last look, once there was one
        @told = nil        # the boxes as the page was last told of them (the birth of the last acts event)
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
          # Before the question whether a turn may start: a Kairomone is made inside a turn.
          look_at_birth
          follow_plan(now)
          next unless @session.accepting?
          # The owner's answer to the boxes still waits for the look after its turn: that look could not read, or the
          # turn ended while it read. No turn of the console's own starts until a look has settled it. Such a turn
          # is no answer of the owner's, and once it was open, what the owner's turn made could no longer be told
          # apart from what this one makes.
          next if @answered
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

      # A status read named this creation draft as the one that waits ({ 'draft' => sha256, 'listing_id' => ID };
      # nil and anything else change nothing). Its boxes are taken only between turns, so that they stand on the page
      # before the owner answers the draft, and only when the host's own read names the same draft now and does not
      # list its ID: a late answer about a draft that no longer waits, or a read that fails, takes no boxes. An answer
      # that names a draft other than the held one first has the held one settled by a look, which may adopt, let
      # the boxes go and send an event. None are taken once Claude Code has exited: nothing can be accepted on that
      # page until the console is started again. They take the place of the boxes of the draft before, and the ticks
      # stay as the owner left them.
      # Every status read of every page calls this: the draft already held costs no read and no lock, nothing is raised
      # into the route, and an event is sent only for a change.
      def draft_seen(draft)
        return nil unless BIRTH && draft.is_a?(Hash)
        sha, id = draft.values_at('draft', 'listing_id')
        return nil unless sha.is_a?(String) && Progression::SHA.match?(sha) && id.is_a?(String) && Paths::ID.match?(id)
        return nil if held?(sha) || !between_turns?
        @lock.synchronize do
          next if held?(sha) || !between_turns?
          # The draft held until now is settled by a look before another takes its place: a Kairomone made from it
          # in the turn that has just ended is found listed and still gets its ticks. That look lets nothing go for
          # being gone, and when it cannot read, nothing is taken.
          next unless look_at_birth(counted: false) && @trouble.nil?
          waiting, ids = host_now
          next unless waiting.is_a?(Hash) && waiting['draft'] == sha && waiting['listing_id'] == id
          # The two reads are not one instant here either. A draft never waits while its ID is listed, so a "waits"
          # beside a listed ID is the older read: a Kairomone was made under that ID between the two, by another
          # road, and nothing is left to accept. The listing is not noted here, so the next taking finds that
          # somebody new is listed, and the ticks are three again for its draft.
          next if ids.include?(id)
          @boxes = three if listed_anew?(ids)
          @birth = { 'draft' => sha, 'kairomone' => id }
          @gone = @answered = false
          # Said before the session is asked once more, so that every message it takes from here on was queued after
          # this event. Queued is not drawn: the page that sent such a message may not have shown the boxes yet, and
          # that instant is accepted. A message it took while this looked was sent with no boxes before its owner: the
          # taking was not between turns after all, and the next status read after that turn takes them.
          announce
          next if between_turns?
          @birth = nil
          announce
        end
        nil
      rescue StandardError
        nil
      end

      # The owner's switch for one act of one Kairomone (kairomone:), or their tick in one box beside the creation draft
      # that waits (draft: its sha256); exactly one of the two is named. For learning only "off" is taken: it starts
      # with the owner's request, never with a switch, and it is no box.
      # => the number of the event that shows the change, or [:refused, reason]
      def set(act:, on:, kairomone: nil, draft: nil)
        return set_box(act, draft, on) if kairomone.nil? && !draft.nil?
        return [:refused, 'invalid_act'] unless OFFERED.include?(act) || act == 'learn'
        return [:refused, 'invalid_kairomone'] unless draft.nil? && kairomone.is_a?(String) && Paths::ID.match?(kairomone)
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

      # The owner's message was taken, whatever its text: it began a turn. Beyond that, the page's request for learning
      # at intervals arms the signals, its request to stop learning ends them, and the time of its request for a walk
      # is kept. Called only after the Session accepted the message, so a refused one does none of this.
      def owner_sent(text)
        @lock.synchronize do
          next if @trouble == 'error'
          owner_began
          line = ID_LINE.match(text.to_s) or next
          asked, stopped, walked = [ASKED, STOPPED, WALKED].map do |sentence|
            found = sentence.match(line.post_match)
            found if found && found[:id] == line[:id]
          end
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

      # What the page shows, whole. Of an act only its switch and its last time; what else the file keeps stays here.
      # birth: the draft whose boxes the page may draw, with their ticks, or nil. plan: the numbers of the column in use.
      def state
        broken = @trouble == 'error'
        { 'offered' => OFFERED,
          'kairomones' => @kairomones.transform_values do |acts|
            acts.transform_values { |a| { 'on' => a['on'] && !broken, 'last' => stamp(a['last']) } }
          end,
          'learn' => @plan && plan_state, 'trouble' => @trouble, 'birth' => birth_state, 'plan' => Plan.numbers }
      end

      private

      # --- the boxes of a creation draft -----------------------------------------

      def three = OFFERED.to_h { |act| [act, true] }
      def held?(sha) = @birth&.fetch('draft') == sha

      # Known and accepted: a message that an interrupt took before its echo is no open turn to the session, and
      # Claude Code may still run it after the boxes were taken.
      def between_turns? = @trouble.nil? && !@session.stopped? && !@session.exited? && !@session.turn_open?

      # None while anything is wrong, and none once Claude Code has exited: the page promises only what would be
      # done, and nothing can be accepted on it until the console is started again.
      def birth_state = @birth && @trouble.nil? && !@session.exited? ? @birth.merge('acts' => @boxes.dup) : nil

      # What the host says now: first whether a draft waits, then whom it lists, because a birth deletes its draft
      # before it lists the Kairomone. Both by reads that raise, without the registry lock. => nil when either fails
      def host_now
        [@drafted.call, @listed.call]
      rescue StandardError
        nil
      end

      # Whether the host lists someone it did not list at the look before: a Kairomone was made here, by whatever road.
      def listed_anew?(ids)
        anew = !@roster.nil? && !(ids - @roster).empty?
        @roster = ids
        anew
      end

      # One box. The draft must be the one whose boxes the page was told of, and no turn may be open: the ticks that
      # count at a birth are those that stood when the owner's message was taken, and the session counts a turn as
      # open from the moment it has accepted a message until that turn has ended. Refused in the session's own word
      # for that fact.
      # A press can also come after the owner's turn has ended and before the look that settles it. What that turn
      # made is then settled first, by a look that is not counted, with the ticks that stood: a Kairomone made in it
      # is adopted and its boxes go, so the press is answered no_draft like any press on boxes that are not held.
      # When the turn made nothing the draft still waits, and the press is taken. When that look cannot read, the turn
      # is not settled, and it keeps the ticks like one that is open. So does a turn that is open at the first question
      # and ends right after it: what it made is not settled either.
      # Known and accepted: what another road lists under the ID after a press that was taken and before the look of
      # the clock takes the pressed ticks.
      def set_box(act, draft, on)
        return [:refused, 'invalid_act'] unless OFFERED.include?(act)
        return [:refused, 'invalid_value'] unless [true, false].include?(on)
        @lock.synchronize do
          next [:refused, 'stopped'] if @session.stopped?
          settled = !@session.turn_open? && (!@answered || look_at_birth(counted: false))
          next [:refused, 'no_draft'] unless birth_state && held?(draft)
          next [:refused, 'turn_in_progress'] unless settled
          was = @boxes[act]
          @boxes[act] = on
          # The session is asked after the change and not before it: asked before, a message it took between the
          # question and the change would have found the old ticks, and a birth in its turn would take the new ones.
          # With a turn open the change is taken back before anybody is told of it.
          if @session.turn_open?
            @boxes[act] = was
            next [:refused, 'turn_in_progress']
          end
          announce
        end
      end

      # One look at the draft whose boxes the page shows, by what the host says now. What it says is asked in this
      # order, and the first that holds decides:
      # - Its ID is listed: a Kairomone was made, which takes the ticks only when the owner answered them (adopt). The
      #   boxes go, and the ticks are three again. This is asked before whether the draft waits, because the two reads
      #   of a look are not one instant: a draft never waits while its ID is listed (Host#waiting_draft), so a "waits"
      #   beside a listed ID is the older read.
      # - Somebody else is listed who was not at the look before: every draft went with that birth, so the boxes go at
      #   once, and the ticks are three again. No look that keeps the boxes sets the ticks back to three.
      # - The draft still waits: nothing changes.
      # - Another draft waits in its place: the boxes go at this look, counted or not, and the ticks stay for the draft
      #   that follows. A draft that is no longer the newest never waits again, and this is not the instant of a birth,
      #   in which no draft waits at all.
      # - No draft waits, at two looks in a row (a birth passes through this for an instant): the boxes go, and the
      #   ticks stay for the draft that may follow.
      # A read that fails changes nothing, so the look is simply made again.
      # Known and accepted:
      # - A draft file that cannot be opened at a look reads as no draft (Host#creation_drafts), so two such looks in a
      #   row let the boxes go, and a single one does where an older draft still lies beside it. The next status read
      #   takes them again.
      # - A newer draft under the same ID that is stored and made between two looks is seen waiting by neither, so the
      #   Kairomone made from it takes the ticks.
      # - A turn from elsewhere that begins within one look of the end of the owner's turn keeps the answer for as long
      #   as it is open. A look that cannot read after the owner's turn has ended leaves the answer standing until one
      #   can, and what is listed by then takes the ticks.
      # counted: false for a look made between a tick's two (owner_began, draft_seen, set_box): it lets nothing go
      # for being gone, and no answer lapses at it for its turn having ended.
      # => whether the host could be read (true with no boxes held: there was nothing to read)
      def look_at_birth(counted: true)
        return true unless @birth
        # Whether a turn is open is read once, before the host is read, and decides at the end. Claude Code having
        # exited counts as no turn open: the session goes on counting a turn that died as open, and it makes nothing
        # more.
        open = @session.turn_open? && !@session.exited?
        adopted = false
        said = host_now
        if said
          waiting, ids = said
          made = listed_anew?(ids)
          if ids.include?(@birth['kairomone'])
            adopted = @answered && @trouble.nil?
            adopt(@birth['kairomone']) if adopted
            made = true
            @birth = nil
          elsif made
            @birth = nil
          elsif waiting.is_a?(Hash) && waiting['draft'] == @birth['draft']
            @gone = false
          elsif waiting.is_a?(Hash) || (@gone && counted)
            @birth = nil
          elsif counted
            @gone = true
          end
          @boxes = three if made
          @gone = false unless @birth
          # By the value read before the host was: the answer lapses only at a look whose reads began after the turn
          # had ended, so what was made in a turn is still found by the look after its end, also when the turn ended
          # while this look read.
          @answered = false if @birth.nil? || (counted && !open)
        end
        # The page is told of an adoption, and whenever the state names other boxes than the page was told of last.
        # That is not compared with the start of this look: Claude Code's exit changes what the state names with no
        # call here, and the page learns it at this look, whether it could read or not.
        announce if adopted || birth_state != @told
        !said.nil?
      end

      # A message of the owner's page began a turn. What was made before it is settled first: the turn answers the
      # boxes only for what comes to be listed from now on. A turn the console starts answers nothing, and none starts
      # while an answer stands (tick). A turn from elsewhere is nobody's: it is never named here.
      # Known and accepted: when this look cannot read, nothing is settled and the answer is noted all the same, so
      # what was listed just before this message takes the ticks once a look can read.
      def owner_began
        return unless @birth
        look_at_birth(counted: false)
        # Only boxes the page was told of can be answered.
        @answered = !birth_state.nil?
      end

      # A Kairomone came to be listed under the ID of the draft whose boxes stood on the page, while a turn that the
      # owner's page began after they stood there was open, or by the look after its end (B2): it starts with the
      # switches the boxes showed. Their last time is nil, so its first greeting may come as soon as the page has been
      # quiet for long enough. Saved like a switch. When that fails, as after an act of the day that could not be kept,
      # everything is off, and the page says why.
      # Known and accepted: the console goes by the listing alone. Whatever comes to be listed under that ID in that
      # time takes the ticks, also when another session, kairomone_create without a draft, kairomone_init or a restore
      # under that ID made it. Reading the model's own tool call would put a model into the path that is kept free of
      # one (B3).
      # Listed at any other time it gets nothing here. Known and accepted: switches the file still keeps under that
      # ID, from an earlier individual of that name, are then its switches, as they were before there were boxes.
      def adopt(id)
        @kairomones[id] = (@kairomones[id] || {}).merge(OFFERED.to_h { |act| [act, { 'on' => @boxes[act] == true, 'last' => nil }] })
        @looked.delete_if { |(_act, who), _at| who == id }
        return if save
        all_off
        @trouble = 'unwritable'
      end

      # --- the acts of a day ---------------------------------------------------

      def daily(now)
        id = page_ready(now) or return
        DAILY.each do |act|
          next unless daily_due?(act, id, now) && wanted?(act, id, now)
          # The reading took time: by now the page may show another one, or its owner may be typing.
          return unless page_ready(@clock.call) == id
          next unless start(act, id, now)
          mark(act, @kairomones[id][FOLLOWS.fetch(act, act)], now)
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
        kept = @kairomones.dig(id, FOLLOWS.fetch(act, act))
        return false unless @trouble.nil? && kept && kept['on'] && (act != 'week' || Plan.week?)
        set_back(kept, now)
        return false if ACTS[act][:auto] && !@session.auto?
        return false unless leaves?(act, kept, now)
        return false if kept_times.any? { |at| (now - at).between?(0, APART) }
        return false unless quiet?(act, now) && look?(act, id, now)
        listed?(id) || look_later(act, id, now)
      end

      # Every time kept of an act that began, for anybody of the host.
      def kept_times = @kairomones.values.flat_map(&:values).flat_map { |a| a.values_at('last', 'week') }.compact

      # Kept before the clock was set back: it counts as today, and from now on as a time that passes.
      def set_back(kept, now)
        late = %w[last week].select { |key| kept[key] && kept[key] > now }
        today = Plan.day(now).iso8601
        ahead = kept['day'].is_a?(String) && kept['day'] > today
        return if late.empty? && !ahead
        late.each { |key| kept[key] = now }
        kept['day'] = today if ahead
        save
        announce
      end

      # What the column in use leaves of an act by the console's own kept times, whatever came of its signals, so that
      # a signal that led to nothing (a refused start, a turn that failed) is not repeated at once. A greeting: one in
      # a window of the column. A diary entry and a week's reflection: one signal on an acts' day. Walks: as many on an
      # acts' day as the column gives, and none sooner after the last than it says. What the Kairomone's own record
      # says comes after this (wanted?).
      def leaves?(act, kept, now)
        case act
        when 'greet' then kept['last'].nil? || Plan.window(kept['last']) != Plan.window(now)
        when 'week' then kept['week'].nil? || Plan.day(kept['week']) != Plan.day(now)
        when 'walk'
          line = Plan.act('walk')
          marked(kept, now) < line[:a_day] && (kept['last'].nil? || now - kept['last'] >= line[:apart])
        else kept['last'].nil? || Plan.day(kept['last']) != Plan.day(now)
        end
      end

      # The walk signals of its own that the console has marked on this acts' day: the count kept beside the walk's
      # switch, where it is kept for this day. A press of the page's walk button is none of them (walked_now). A file
      # of an earlier build keeps no count: its last walk is one of the day it lies on. The last time says that only
      # where no count of this day is kept, because a press moves the last time too.
      def marked(kept, now)
        today = Plan.day(now)
        return kept['count'].to_i if kept['day'] == today.iso8601

        kept['last'] && Plan.day(kept['last']) == today ? 1 : 0
      end

      # Keeps the time of an act that was signalled: beside its switch, a week's reflection beside the diary's. A walk
      # signal is counted for its acts' day as well, whatever came of it. Nothing else raises that count, and a walk
      # signal comes only while it is below the column's number (leaves?), so it is never raised past COUNT_MAX, the
      # most the file's reader takes (beside!).
      def mark(act, kept, now)
        return kept['week'] = now if act == 'week'
        kept.merge!('count' => marked(kept, now) + 1, 'day' => Plan.day(now).iso8601) if act == 'walk'
        kept['last'] = now
      end

      # A press of the page's walk button, whether the walk's switch is on or off. Its time is kept as the walk's last
      # time: the switch's line on the page shows it, no daily act of the console's own comes in the half hour after it, and
      # the next walk signal comes no sooner than the column's hours after it. It is counted as no walk, pressed
      # before the day's first signal or after it. Whether the walk asked for began is the Kairomone's own record's
      # to say (the ledger), which is asked before every walk signal (wanted?): a walk that began is one of the day's
      # by that record, and a press that started none costs none. The count is written out for this day, also as
      # zero, so that the moved last time is not read as a walk (marked). A file that could not be read stays as it
      # is.
      def walked_now(id)
        return unless listed?(id)
        kept = (@kairomones[id] ||= {})['walk'] ||= { 'on' => false, 'last' => nil }
        now = @clock.call
        kept.merge!('count' => marked(kept, now), 'day' => Plan.day(now).iso8601, 'last' => now)
        save unless @trouble
        announce
      end

      # Whether the individual's own record leaves the act to be done, whoever asked for the last one and in what words. A
      # diary: today's entry is not written, and something was learned since the last one. A week's reflection: the
      # library says that one is due. A walk: no finds wait for the owner, which a new walk would push out, and the
      # library says that the column leaves one of its own now. What cannot be read starts nothing.
      def wanted?(act, id, now)
        return true if act == 'greet'
        said = read { @today.call(act, id, now) }
        open = if said.nil? then false
               elsif act == 'diary' then said['written'] == false && said['learned'] == true
               elsif act == 'week' then said['due'] == true
               else said['waits'] == false && said['own'] == true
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
        return unless start('learn', @plan['kairomone'], now)
        # From the start of this signal: after the machine slept there is one signal, never the missed ones.
        @plan.merge!('signalled' => true, 'signals' => @plan['signals'] + 1, 'next_at' => following(now, @plan['every'], @plan['end_at']))
        announce
      end

      def plan_state
        @plan.slice('kairomone', 'every', 'cycles', 'state', 'why', 'signals', 'unread')
             .merge('end_at' => stamp(@plan['end_at']), 'next_at' => stamp(@plan['next_at']))
      end

      # --- what is read --------------------------------------------------------

      # now: the time of the look, of which the greeting's signal names the part of the day.
      def start(act, id, now)
        @session.start_console_turn(act: act, kairomone: id, text: self.class.signal(act, id, now), limit: ACTS[act][:limit]) == :accepted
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
        # The act, and one that follows its switch, are looked at at once.
        [act, *FOLLOWS.filter_map { |follower, of| follower if of == act }].each { |looked| @looked.delete([looked, id]) }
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

      # Every event says the state whole. What it says of the boxes is kept, so that a look can tell when the page
      # has not been told of a change (look_at_birth).
      def announce
        said = state
        @told = said['birth']
        @session.announce_acts(said)
      end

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
          [id, acts.slice(*KEPT).to_h do |act, kept|
            raise Unreadable unless kept.is_a?(Hash) && [true, false].include?(kept['on'])
            [act, { 'on' => kept['on'], 'last' => kept['last'] && time!(kept['last']) }.merge(beside!(act, kept))]
          end]
        end
      end

      # What this build keeps beside a switch and its last time: of walks the acts' day and how many were marked on it,
      # of the diary the time of the last signal for a week's reflection. None of it is required, so a file written
      # before there was any reads as it is; what is there has its shape, like everything else in the file.
      def beside!(act, kept)
        case act
        when 'walk'
          return {} unless kept.key?('day') || kept.key?('count')
          raise Unreadable unless kept['day'].is_a?(String) && DAY.match?(kept['day']) && kept['count'].is_a?(Integer) && kept['count'].between?(0, COUNT_MAX)
          Date.iso8601(kept['day'])
          kept.slice('day', 'count')
        when 'diary' then kept['week'].nil? ? {} : { 'week' => time!(kept['week']) }
        else {}
        end
      end

      def time!(value)
        raise Unreadable unless value.is_a?(String)
        Time.iso8601(value)
      end

      # => whether the file now holds the state. Written beside and renamed, so a reader finds the old or the new whole.
      def save
        kept = @kairomones.transform_values { |acts| acts.transform_values { |a| a.merge(a.slice('last', 'week').transform_values { |at| stamp(at) }) } }
        data = { 'schema_version' => SCHEMA, 'kairomones' => kept,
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
