# frozen_string_literal: true

module Kairomone
  module Console
    # The console's account of one Claude Code child. Every stream line
    # becomes numbered events that every page connection replays in full; the
    # only things written back are the console's own control requests,
    # permission answers, owner messages and the console's own signals
    # (start_console_turn), which are never shown or recorded as the owner's.
    # Nothing is allowed by default, by
    # timeout or because an echo said so, and no control request other than a
    # tool permission is ever answered with allow.
    #
    # Writes to the child are collected under the lock and handed to the
    # writer after it is released, so a writer that blocks or answers at once
    # (a test fake) can never stall the reader or re-enter a half-made change.
    class Session
      ASKING_WORD = 'default'
      # What the owner calls a mode, and the word Claude Code reports for it.
      MODE_TARGETS = { 'auto' => 'auto', 'ask' => ASKING_WORD }.freeze
      # The model and the effort the child runs on (design 2026-12-20 Inv 1, 2): the owner names each by one of
      # these words, and the word is what Claude Code is given — at start as --model / --effort, later in a request
      # the console builds itself. No other word, and nothing the page sends but the word, ever reaches Claude Code.
      CHOICES = { 'model' => %w[opus fable sonnet haiku].freeze, 'effort' => %w[low medium high xhigh max].freeze }.freeze
      START_CHOICES = { 'model' => 'opus', 'effort' => 'low' }.freeze
      MESSAGE_LIMIT = 32 * 1024
      # How much of a reply is shown while it is written: what the page gives its markdown form (console.html, MD_MAX).
      # A longer reply stops growing there, and its finished text is shown whole.
      DRAFT_LIMIT = 64 * 1024
      # The two texts Claude Code writes as a user line of its own when it has been interrupted (2.1.357): the first in
      # the middle of a reply or a tool call's input, the second when a tool was in use.
      INTERRUPT_LINES = ['[Request interrupted by user]', '[Request interrupted by user for tool use]'].freeze
      DENY_MESSAGES = {
        'owner' => 'The owner denied this in the Kairomone console.',
        'console_stop' => 'The Kairomone console stopped before this was answered; it was not allowed.',
        'console' => 'The Kairomone console denied this request without asking the owner.',
        'act_limit' => 'The turn the Kairomone console started has ended, was interrupted or reached its time limit, so this request was denied; the owner did not answer it.'
      }.freeze
      # The turns the console may start by itself (Scheduler). Their text begins with a marker that names the act and the
      # individual; a page message begins with its ID line, `[Kairomone: `, so neither can be taken for the other.
      CONSOLE_ACTS = %w[greet diary week walk learn].freeze
      # The bracketed end is how Claude Code names a variant of a model: claude-opus-5-6[1m].
      LOG_TOKEN = /\A[\w.:-]{1,128}(?:\[[\w.-]{1,16}\])?\z/
      # How deep a stream line may nest and still be read. The gate reads a
      # call with JSON's default limit of 100 (gate.rb) and refuses what is
      # deeper, and Claude Code nests the same tool input deeper on the stream
      # than in the hook's input (one level more in a permission request,
      # three in the assistant's tool use). So the limit here is above the
      # gate's: the request for a call the gate let through is always read.
      # It stays finite because scrub, exact? and the JSON writer recurse on
      # what was read.
      NESTING_LIMIT = 128
      # The .mcp.json server name rule (Project::SERVER_NAME).
      SERVER_NAME = /\A[A-Za-z0-9_-]{1,64}\z/

      # server: the one MCP server the child runs, named to the page on
      # child_started so it reads Kairomone tool results of that server only.
      # model, effort: the words the child was started with (--model, --effort; Child.argv), shown as the start
      # values from start! until Claude Code names others (design 2026-12-20 Inv 4).
      def initialize(writer:, clock: -> { Time.now.utc }, memory_cap_bytes: 64 * 1024 * 1024, log: ->(_h) {}, server: nil,
                     model: START_CHOICES['model'], effort: START_CHOICES['effort'])
        raise ArgumentError, "model must be one of #{CHOICES['model'].join(', ')}" unless CHOICES['model'].include?(model)
        raise ArgumentError, "effort must be one of #{CHOICES['effort'].join(', ')}" unless CHOICES['effort'].include?(effort)
        @start_choices = { 'model' => model, 'effort' => effort }.freeze
        @writer = writer
        @server = server.is_a?(String) && SERVER_NAME.match?(server) ? server : nil
        @clock = clock
        @cap = memory_cap_bytes
        @log = log
        @monitor = Monitor.new
        @outbox = nil
        @events = []
        @bytes = 0
        @seq = 0
        @counter = 0
        @started = @stopped = @exited = @capped = false
        @session_id = nil
        @mode_word = nil      # the CLI's latest reported word
        @confirmed = nil      # the word the console last confirmed; nil = none
        @mode_request = nil   # the one mode change awaiting the CLI's answer
        @interrupt_ids = {}
        @interrupted = nil    # why the console interrupted the turn in progress first, until that turn has ended
        @draft = nil          # {index, text}: the reply being written, until its finished text or its end is known
        @draft_rev = 0        # moves with every change of the text events_and_draft gives
        @pending = {}         # request_id => {tool_use_id, tool_name, input}
        @answered = {}        # request_id => decision sent
        @answer_for_tool = {} # tool_use_id => decision sent
        @tool_names = {}
        @unreplayed = []      # owner messages sent and not yet echoed back
        @turn_open = @turn_replayed = @turn_foreign = false
        @turn_act = false     # whether the last message echoed back in this turn was a signal of the console's
        @accepting = false
        @accept_reason = 'mode_unconfirmed'
        @choices = {}          # 'model' => {'word', 'resolved'}, 'effort' => {'word'}: what Claude Code runs on
        @choice_request = nil  # the one model or effort change awaiting Claude Code's answer
        @choosing = false
        @choose_reason = 'not_started'
        @act = nil             # the console's own turn: {act, kairomone, text, until, over}; nil when none is under way
        @turns_ended = 0
        @last_activity_at = nil # the last thing said, answered, interrupted or finished; nil until there is one
        @log_failed = false
      end

      # mode: the mode the console asks Claude Code for first, 'ask' or 'auto'
      # (design 2026-11-30 U5). Whichever it is, nothing is accepted until
      # Claude Code has confirmed a mode, and a request for auto that Claude
      # Code answers without confirming is followed by one for the asking
      # mode (fall_back_to_asking). When a line of the child read before this
      # call has already opened a request (an init report with no confirmed
      # mode asks for the asking mode), that request stands and none is
      # opened here.
      def start!(resumed: false, session_id: nil, mode: 'ask')
        target = MODE_TARGETS[mode] or raise ArgumentError, 'mode must be "ask" or "auto"'
        transaction do
          raise Error, 'The session was already started' if @started
          @started = true
          @session_id = session_id
          emit('child_started', { 'session_id' => session_id, 'resumed' => resumed ? true : false }.merge(@server ? { 'mcp_server' => @server } : {}))
          record('child_started', 'resumed' => resumed ? true : false, 'session_id' => token(session_id))
          note_choice('model', @start_choices['model'], nil, 'start')
          note_choice('effort', @start_choices['effort'], nil, 'start')
          refresh_accepting(force: true)
          request_mode_change(target, by: 'console') unless @mode_request || @stopped || @exited
          true
        end
      end

      def handle_line(line)
        transaction do
          message = parse(line)
          dispatch(message) if message
          refresh_accepting
          nil
        rescue StandardError => e
          notice("The console could not process a line from Claude Code (#{e.class}); it changed nothing.")
          nil
        end
      end

      def send_message(text)
        transaction do
          reason = refusal
          next [:refused, reason] if reason
          text = utf8(text)
          next [:refused, 'invalid_text'] unless text
          next [:refused, 'empty'] if text.strip.empty?
          next [:refused, 'too_long'] if text.bytesize > MESSAGE_LIMIT
          # An act whose turn never came (interrupted before its echo) must not cut the owner's turn at its old limit. Should
          # that turn still come, its echo says so (@turn_act), and what it asks is denied.
          @act = nil
          say(text) { emit('owner_message', 'text' => text) }
        end
      end

      def self.act_marker(act, kairomone) = "[Kairomone console: #{act} #{kairomone}]"

      # A turn the console starts (Scheduler), beside the owner's message: refused for the same reasons, and also while a
      # model or effort change or a permission request is open. text: the marker, an empty line, and the fixed words of
      # the act. Registered like a sent message, so its echo is no foreign turn; shown and recorded as the console's,
      # never as the owner's. limit: seconds after which close_overdue_turn! ends it.
      # => :accepted | [:refused, reason]
      def start_console_turn(act:, kairomone:, text:, limit:)
        text = utf8(text)
        raise ArgumentError, "act must be one of #{CONSOLE_ACTS.join(', ')}" unless CONSOLE_ACTS.include?(act)
        raise ArgumentError, 'kairomone must be a listing ID' unless kairomone.is_a?(String) && Paths::ID.match?(kairomone)
        raise ArgumentError, 'the text must begin with the marker of its act' unless text&.start_with?("#{self.class.act_marker(act, kairomone)}\n\n")
        raise ArgumentError, 'the text is too long' if text.bytesize > MESSAGE_LIMIT
        raise ArgumentError, 'the limit must be a positive number of seconds' unless limit.is_a?(Numeric) && limit.positive?
        transaction do
          reason = refusal || ('choice_change_pending' if @choice_request) || ('permission_pending' unless @pending.empty?)
          next [:refused, reason] if reason
          @act = { 'act' => act, 'kairomone' => kairomone, 'text' => text, 'until' => @clock.call + limit, 'over' => false }
          record('console_turn', 'act' => act, 'kairomone' => token(kairomone))
          # A signal's words are the same each time (a greeting's within one part of the day: Scheduler.signal). One
          # that an interrupt took before its echo is long settled when the next comes; left here, it would take the
          # echo of this one, which would then count as unanswered for ever. A greeting of another part of the day has
          # other words, so the one before it stays: the echo of this one passes it over and says so (consume_replay).
          @unreplayed.reject! { |m| m['cancellable'] && m['text'] == text }
          say(text, act: true) { emit('console_turn', 'act' => act, 'kairomone' => kairomone, 'text' => text) }
        end
      end

      # Ends a console turn that has passed its limit: it is interrupted once, and whatever it asks is denied each time,
      # so no turn the owner did not start holds the conversation. When nothing is running (the act was interrupted before
      # Claude Code echoed it) nothing is said or stopped; the limit still holds should its turn begin late, until the
      # next message or signal takes its place. A foreign turn is stopped by its own rule.
      def close_overdue_turn!(now = @clock.call)
        transaction do
          next false unless @act && !@stopped && !@exited && now >= @act['until']
          if @turn_foreign || !turn_in_progress?
            @act['over'] = false
            next false
          end
          unless @act['over']
            @act['over'] = true
            emit('console_turn_over', @act.slice('act', 'kairomone'))
            record('console_turn_over', 'act' => @act['act'], 'kairomone' => token(@act['kairomone']))
            interrupt_turn('act_limit')
          end
          deny_pending('act_limit')
          refresh_accepting
          true
        end
      end

      # The state of the console's own acts (Scheduler), shown to every page as an event. => its number, or
      # [:refused, 'stopped'].
      def announce_acts(state)
        transaction do
          next [:refused, 'stopped'] if @stopped
          emit('acts', state)['seq']
        end
      end

      # => :ok | :not_found | :answered | :not_allowable (an allow for a
      # request whose input cannot be shown exactly; it stays pending).
      def answer_permission(request_id, decision)
        raise ArgumentError, 'decision must be "allow" or "deny"' unless %w[allow deny].include?(decision)
        transaction do
          next :answered if @answered.key?(request_id)
          next :not_found unless @pending.key?(request_id)
          next :not_allowable if decision == 'allow' && !@pending[request_id]['exact']
          resolve(request_id, decision, by: 'owner')
          touch
          :ok
        end
      end

      # A block is given the number of the mode_request event this call opened,
      # inside the change that opened it.
      def request_mode(mode)
        transaction do
          target = MODE_TARGETS[mode]
          next [:refused, 'invalid_mode'] unless target
          next [:refused, 'stopped'] if @stopped
          next [:refused, 'child_exited'] if @exited
          next [:refused, 'not_started'] unless @started
          next [:refused, 'mode_change_pending'] if @mode_request
          opened = request_mode_change(target, by: 'owner')
          yield opened['seq'] if block_given?
          refresh_accepting
          :sent
        end
      end

      # The owner's change of the model or the effort (design 2026-12-20). what: 'model' or 'effort'; word: one of
      # CHOICES[what]. Only between turns, and one change at a time (Inv 3). A block is given the number of the
      # choice_request event this call opened, inside the change that opened it.
      def request_choice(what, word)
        transaction do
          words = CHOICES[what]
          next [:refused, 'invalid_choice'] unless words
          next [:refused, 'invalid_word'] unless word.is_a?(String) && words.include?(word)
          reason = choose_refusal
          next [:refused, reason] if reason
          opened = open_choice_request(what, word)
          yield opened['seq'] if block_given?
          refresh_accepting
          :sent
        end
      end

      # False when nothing was handed to the writer; a block is then given the
      # reason, inside the change that refused.
      def interrupt!
        transaction do
          reason = if @stopped then 'stopped'
                   elsif @exited then 'child_exited'
                   elsif !@started then 'not_started'
                   end
          if reason
            yield reason if block_given?
            next false
          end
          interrupt_turn('owner')
          refresh_accepting
          true
        end
      end

      def stop!(by:)
        transaction do
          next false if @stopped
          @stopped = true
          @pending.keys.each { |id| resolve(id, 'deny', by: 'console_stop') }
          interrupt_turn('stop') if @started && !@exited
          record('stop', 'by' => token(by.to_s))
          refresh_accepting
          true
        end
      end

      def child_exited(status)
        transaction do
          next false if @exited
          @exited = true
          @act = nil
          draft!(nil)
          code = exit_code(status)
          emit('child_exited', 'status' => code)
          close_mode_request('child_exited') if @mode_request
          close_choice_request('child_exited') if @choice_request
          record('child_exited', 'status' => code)
          refresh_accepting
          true
        end
      end

      def notice(text)
        transaction { emit('notice', 'text' => text.to_s) }
      end

      def events_after(seq)
        seq = Integer(seq)
        @monitor.synchronize { (@events[[seq, 0].max..] || []).dup }
      end

      # The events after a number and the reply being written, read in one step: read apart, a reply that is finished
      # between the two would be in neither. => [events, {'rev', 'text'}]; text is nil while no reply is being written.
      def events_and_draft(seq)
        @monitor.synchronize { [events_after(seq), { 'rev' => @draft_rev, 'text' => @draft && !@draft['text'].empty? ? @draft['text'].dup : nil }] }
      end

      def last_seq = @monitor.synchronize { @seq }
      def mode_word = @monitor.synchronize { @mode_word }
      def asking? = @monitor.synchronize { @mode_word == ASKING_WORD }
      def accepting? = @monitor.synchronize { @accepting }
      def accept_reason = @monitor.synchronize { @accept_reason }
      def pending_ids = @monitor.synchronize { @pending.keys }
      def session_id = @monitor.synchronize { @session_id }
      def stopped? = @monitor.synchronize { @stopped }
      def choice(what) = @monitor.synchronize { @choices[what]&.dup }
      def choosing? = @monitor.synchronize { @choosing }
      def choose_reason = @monitor.synchronize { @choose_reason }
      def exited? = @monitor.synchronize { @exited }
      # Whether Claude Code runs in the mode that asks nobody, confirmed and with no change under way.
      def auto? = @monitor.synchronize { @confirmed == MODE_TARGETS['auto'] && @mode_request.nil? }
      def turn_open? = @monitor.synchronize { turn_in_progress? }
      def turns_ended = @monitor.synchronize { @turns_ended }
      def last_activity_at = @monitor.synchronize { @last_activity_at }
      def console_act = @monitor.synchronize { @act&.fetch('act') }

      private

      # Runs a change under the lock, then delivers what it queued, in order.
      def transaction
        outbox = nil
        result = @monitor.synchronize do
          outer = @outbox.nil?
          @outbox ||= []
          begin
            yield
          ensure
            if outer
              outbox = @outbox
              @outbox = nil
            end
          end
        end
        outbox&.each { |message| send_to_child(message) }
        result
      end

      def deliver(message)
        @outbox << message
      end

      # A message put to Claude Code, whoever wrote it: registered, shown by the block, then delivered.
      def say(text, act: false)
        @unreplayed << { 'text' => text, 'cancellable' => false, 'act' => act }
        @interrupted = nil
        touch
        yield
        refresh_accepting
        deliver('type' => 'user', 'message' => { 'role' => 'user', 'content' => text })
        :accepted
      end

      def touch
        @last_activity_at = @clock.call
      end

      def send_to_child(message)
        @writer.call(message)
      rescue StandardError
        @monitor.synchronize { emit('notice', 'text' => 'The console could not write to Claude Code; the child may have ended.') }
      end

      def dispatch(message)
        case message['type']
        when 'control_request' then on_control_request(message)
        when 'control_response' then on_control_response(message)
        when 'control_cancel_request' then on_cancel(message)
        when 'system' then on_system(message)
        when 'assistant' then on_assistant(message)
        when 'user' then on_user(message)
        when 'result' then on_result(message)
        when 'stream_event' then on_stream_event(message)
        end
        # rate_limit_event, command_lifecycle and other bookkeeping lines carry
        # nothing the page shows and change nothing here.
      end

      def parse(line)
        text = utf8(line.to_s)
        unless text
          notice('Claude Code wrote a line that is not valid UTF-8; it changed nothing.')
          return nil
        end
        return nil if text.strip.empty?
        message = JSON.parse(text, max_nesting: NESTING_LIMIT)
        return message if message.is_a?(Hash)
        notice('Claude Code wrote a line that is not a JSON object; it changed nothing.')
        nil
      rescue JSON::NestingError
        notice("Claude Code wrote a line nested deeper than the console reads (#{NESTING_LIMIT} levels); it was not read and changed nothing.")
        nil
      rescue JSON::ParserError
        notice('Claude Code wrote a line that is not JSON; it changed nothing.')
        nil
      end

      # --- permissions -------------------------------------------------------

      def on_control_request(message)
        id = message['request_id']
        request = message['request'].is_a?(Hash) ? message['request'] : {}
        unless id.is_a?(String) && !id.empty?
          notice('Claude Code sent a control request without an id; it was not answered.')
          return
        end
        # An answer names its request by this id, written back as JSON. An id
        # that is not UTF-8 cannot be written, and the page would be shown it
        # as other text, under which another request may be waiting. No answer
        # can name such a request, so none is sent and it is never registered.
        unless exact?(id)
          notice('Claude Code sent a control request whose id is not valid UTF-8, so no answer can name it; it was not answered.')
          return
        end
        unless request['subtype'] == 'can_use_tool'
          record('control_request_refused', 'subtype' => token(request['subtype']))
          deliver('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'not supported' })
          return
        end
        if @pending.key?(id)
          notice("Claude Code repeated permission request #{id}; the first one is still waiting for an answer.")
          return
        end
        if @answered.key?(id)
          notice("Claude Code repeated permission request #{id} after it was answered; the repeat was denied.")
          deliver(denial(id, 'console'))
          return
        end
        tool_use_id = request['tool_use_id']
        input = request['input']
        name = request['tool_name']
        # An allow carries back exactly the input shown, so a request whose
        # tool name or input cannot be shown exactly (text that is not UTF-8,
        # a number JSON cannot write) waits for the owner like any other but
        # can only be denied. It is registered before it is shown, so a stop
        # denies it whatever becomes of its event. A request whose id
        # Server.carries? refuses is one the console takes no answer under:
        # it could wait where no click reaches it, so the console denies it
        # itself and says so. (The rule keeps a margin: the route would carry
        # some of the ids it refuses, so the notice names the console's rule
        # and does not say that the page cannot send.)
        exact = name.is_a?(String) && input.is_a?(Hash) && exact?(name) && exact?(input)
        @pending[id] = { 'tool_use_id' => tool_use_id, 'tool_name' => name, 'input' => input, 'exact' => exact }
        emit('permission_request', 'request_id' => id, 'tool_use_id' => tool_use_id, 'tool_name' => name,
                                   'display_name' => request['display_name'], 'description' => request['description'],
                                   'input' => input, 'exact' => exact)
        record('permission_request', 'request_id' => token(id), 'tool_name' => token(name), 'exact' => exact)
        if @stopped
          resolve(id, 'deny', by: 'console_stop')
        elsif @turn_foreign
          resolve(id, 'deny', by: 'console', why: 'it belongs to a turn the console did not start')
        elsif @act ? @act['over'] : @turn_act
          resolve(id, 'deny', by: 'act_limit')
        elsif !Server.carries?(id)
          resolve(id, 'deny', by: 'console', why: "the console takes no answer from the page under that request's id")
        end
      end

      def resolve(id, decision, by:, why: nil)
        request = @pending.delete(id)
        @answered[id] = decision
        @answer_for_tool[request['tool_use_id']] = decision if request['tool_use_id'].is_a?(String)
        emit('permission_answered', 'request_id' => id, 'decision' => decision, 'by' => by)
        record('permission_answer', 'request_id' => token(id), 'tool_name' => token(request['tool_name']), 'decision' => decision, 'by' => by)
        notice("The console denied #{request['tool_name'] || 'a tool'} because #{why}.") if why
        if decision == 'allow'
          deliver('type' => 'control_response',
                  'response' => { 'subtype' => 'success', 'request_id' => id,
                                  'response' => { 'behavior' => 'allow', 'updatedInput' => request['input'] } })
        else
          deliver(denial(id, by))
        end
      end

      def deny_pending(by)
        @pending.keys.each { |id| resolve(id, 'deny', by: by) }
      end

      def denial(id, by)
        { 'type' => 'control_response',
          'response' => { 'subtype' => 'success', 'request_id' => id,
                          'response' => { 'behavior' => 'deny', 'message' => DENY_MESSAGES.fetch(by) } } }
      end

      # Not measured on 2.1.303; if Claude Code withdraws a request, it is
      # denied so that no stale request can be answered with allow later.
      def on_cancel(message)
        id = message['request_id']
        resolve(id, 'deny', by: 'console', why: 'Claude Code withdrew the request') if @pending.key?(id)
      end

      # --- control responses and mode ---------------------------------------

      def on_control_response(message)
        response = message['response'].is_a?(Hash) ? message['response'] : {}
        id = response['request_id']
        if @mode_request && id == @mode_request['id']
          if @mode_request['closed']
            # The child's exit closed this request; its answer changes nothing.
            record('mode_answer_after_exit', 'target' => @mode_request['target'])
          else
            on_mode_answer(response)
          end
        elsif @choice_request && id == @choice_request['id']
          on_choice_answer(response)
        elsif @answered.key?(id)
          # Claude Code writes the console's own permission answers back; they
          # are recorded and change nothing.
          record('permission_echo', 'request_id' => token(id), 'behavior' => token(inner(response, 'response', 'behavior')))
        elsif @interrupt_ids.key?(id)
          notice('Claude Code could not interrupt the turn.') unless response['subtype'] == 'success'
        else
          notice('Claude Code sent a control response the console did not ask for; it changed nothing.')
        end
      end

      # Opens the one mode request and says so; its name is the ID Claude Code
      # answers it under. => the mode_request event
      def request_mode_change(target, by:)
        id = next_id('km-mode')
        need_status = target == ASKING_WORD && !@mode_word.nil? && @mode_word != ASKING_WORD
        @mode_request = { 'id' => id, 'target' => target, 'need_status' => need_status, 'echoed' => false, 'by' => by }
        opened = emit('mode_request', 'request' => id, 'target' => target, 'by' => by)
        record('mode_request', 'target' => target, 'by' => by)
        deliver('type' => 'control_request', 'request_id' => id,
                'request' => { 'subtype' => 'set_permission_mode', 'mode' => target == ASKING_WORD ? 'manual' : target })
        opened
      end

      # Says, once, how the open mode request ended. The child's exit closes
      # it without dropping it: the rules that read @mode_request go on as
      # before, and an answer that still names it is known for what it is.
      def close_mode_request(outcome, word = nil)
        request = @mode_request
        return if request['closed']
        request['closed'] = true
        emit('mode_request_closed', { 'request' => request['id'], 'target' => request['target'], 'by' => request['by'], 'outcome' => outcome }
                                      .merge(word ? { 'word' => word } : {}))
      end

      def on_mode_answer(response)
        request = @mode_request
        word = inner(response, 'response', 'mode')
        unless response['subtype'] == 'success' && mode_word?(word)
          close_mode_request('unconfirmed')
          @mode_request = nil
          @confirmed = nil
          record('mode_refused', 'target' => request['target'])
          notice('Claude Code did not confirm the mode change; choose the mode again.') unless fall_back_to_asking(request)
          return
        end
        report_mode(word, 'echo')
        if word != request['target']
          close_mode_request('other_word', word)
          @mode_request = nil
          @confirmed = nil
          unless fall_back_to_asking(request)
            notice("Claude Code reported mode #{word} after the console asked for #{request['target']}; messages wait until a mode is confirmed.")
          end
        elsif request['need_status']
          # Back from a mode that does not ask: the status report must agree too.
          request['echoed'] = true
        else
          @confirmed = word
          close_mode_request('confirmed')
          @mode_request = nil
        end
      end

      # Claude Code answered the console's own request for a mode that does
      # not ask (its first, for auto) without confirming it: the console asks
      # for the asking mode and says so, rather than leave the session with no
      # confirmed mode (design 2026-11-30 U5). Only for a request the console
      # opened: an owner's request that fails is the owner's to make again.
      # A request Claude Code never answers is not ended here: no time limit
      # ends a mode request. => whether it asked.
      def fall_back_to_asking(request)
        return false unless request['by'] == 'console' && request['target'] != ASKING_WORD && !@stopped && !@exited

        notice("Claude Code did not confirm #{request['target']} mode, so the console asked for the asking mode instead.")
        request_mode_change(ASKING_WORD, by: 'console')
        true
      end

      # A mode word has at least one letter, number, punctuation mark or symbol: a string of separators, format
      # characters (a zero-width space) or controls alone is no report of a mode. Any other word is the CLI's own word and is reported as it is, as before; one
      # that is not the asking word is shown as not asking and taken as a mismatch (the markup case of
      # test_console_browser.mjs pins a long word with spaces). A string that is not valid UTF-8 is reported as
      # before too (test_kairomone_audit_console_unshowable_name.rb pins it) and is never matched, which would raise.
      def mode_word?(word)
        return false unless word.is_a?(String)
        return true unless word.valid_encoding?

        word.match?(/[\p{L}\p{N}\p{P}\p{S}]/)
      end

      def report_mode(word, source)
        emit('mode', 'word' => word, 'asking' => word == ASKING_WORD, 'source' => source)
        return if word == @mode_word
        cause = @mode_request && word == @mode_request['target'] ? @mode_request['by'] : 'cli'
        record('mode', 'word' => token(word), 'source' => source, 'cause' => cause)
        @mode_word = word
      end

      def expected_words
        [@confirmed, @mode_request && @mode_request['target']].compact
      end

      def mismatch(reported)
        emit('mode_mismatch', 'expected' => @confirmed, 'reported' => reported)
        record('mode_mismatch', 'expected' => token(@confirmed), 'reported' => token(reported))
        @confirmed = nil
        interrupt_turn('mode_mismatch')
        # Bring the child back to the asking mode rather than leave it in an
        # unconfirmed one; messages wait until the CLI confirms.
        request_mode_change(ASKING_WORD, by: 'console') unless @mode_request || @stopped || @exited
      end

      # --- model and effort (design 2026-12-20) --------------------------------

      # What the child runs on as far as the console knows it, and the one event that says so when that changes.
      # resolved: the full model name Claude Code gave, nil until it has given one.
      def note_choice(what, word, resolved, source)
        entry = what == 'model' ? { 'word' => word, 'resolved' => resolved } : { 'word' => word }
        return if @choices[what] == entry
        @choices[what] = entry
        emit('choice', { 'what' => what, 'word' => word, 'source' => source }.merge(what == 'model' ? { 'resolved' => resolved } : {}))
        record('choice', 'what' => what, 'word' => token(word), 'resolved' => token(resolved), 'source' => source)
      end

      # The owner's word for a full model name: the family the name is of (claude-sonnet-5-5 is sonnet), or nil for a
      # family the console does not know. The word shown before never stands beside such a name.
      def model_word_for(resolved)
        CHOICES['model'].find { |word| resolved.start_with?("claude-#{word}-") }
      end

      # The model a turn starts on, as Claude Code's init line names it: the first word from Claude Code on the
      # start value, and the fact whenever it differs from what the console last knew.
      def note_init_model(resolved)
        return unless resolved.is_a?(String) && token(resolved)
        known = @choices['model']
        return if known && known['resolved'] == resolved
        note_choice('model', model_word_for(resolved), resolved, 'init')
      end

      def open_choice_request(what, word)
        id = next_id(what == 'model' ? 'km-model' : 'km-effort')
        @choice_request = { 'id' => id, 'opened' => id, 'what' => what, 'target' => word, 'step' => what == 'model' ? 'set' : 'apply' }
        opened = emit('choice_request', 'request' => id, 'what' => what, 'target' => word)
        record('choice_request', 'what' => what, 'target' => word)
        request = if what == 'model'
                    { 'subtype' => 'set_model', 'model' => word }
                  else
                    # Claude Code has no request for the effort alone. This one merges into the settings the child was
                    # started with, the tool gate's hook among them (measured on 2.1.353; design 2026-12-20, Facts),
                    # and could change any of them, so it carries this one key and nothing else (Inv 1).
                    { 'subtype' => 'apply_flag_settings', 'settings' => { 'effortLevel' => word } }
                  end
        deliver('type' => 'control_request', 'request_id' => id, 'request' => request)
        opened
      end

      # Claude Code's answer to the open change. A model is taken from the answer itself; an effort, which its
      # answer does not name, from the settings read after it (Inv 4). Any other answer leaves the earlier value.
      def on_choice_answer(response)
        request = @choice_request
        ok = response['subtype'] == 'success'
        case request['step']
        when 'set'
          resolved = inner(response, 'response', 'model')
          return close_choice_request(ok ? 'unnamed' : 'refused') unless ok && resolved.is_a?(String) && token(resolved)

          word = model_word_for(resolved)
          note_choice('model', word, resolved, 'owner')
          close_choice_request(word == request['target'] ? 'confirmed' : 'other_value', resolved)
        when 'apply'
          return close_choice_request('refused') unless ok

          request['step'] = 'read'
          request['id'] = next_id('km-effort-read')
          deliver('type' => 'control_request', 'request_id' => request['id'], 'request' => { 'subtype' => 'get_settings' })
        when 'read'
          applied = inner(response, 'response', 'applied')
          effort = applied.is_a?(Hash) ? applied['effort'] : nil
          return close_choice_request('unnamed') unless ok && CHOICES['effort'].include?(effort)

          note_choice('effort', effort, nil, 'owner')
          close_choice_request(effort == request['target'] ? 'confirmed' : 'other_value', effort)
        end
      end

      # outcome: confirmed, other_value (Claude Code named another value, which is now shown), refused (an error
      # answer), unnamed (an answer that names no value), child_exited.
      def close_choice_request(outcome, value = nil)
        request = @choice_request
        @choice_request = nil
        emit('choice_request_closed', { 'request' => request['opened'], 'what' => request['what'], 'target' => request['target'],
                                        'outcome' => outcome }.merge(value ? { 'value' => value } : {}))
        record('choice_request_closed', 'what' => request['what'], 'target' => request['target'], 'outcome' => outcome, 'value' => token(value))
        nil
      end

      def choose_refusal
        return 'stopped' if @stopped
        return 'child_exited' if @exited
        return 'not_started' unless @started
        return 'choice_change_pending' if @choice_request
        return 'turn_in_progress' if turn_in_progress?
        nil
      end

      def refresh_choosing(force: false)
        reason = choose_refusal
        value = reason.nil?
        return if !force && value == @choosing && reason == @choose_reason
        @choosing = value
        @choose_reason = reason
        emit('choosing', 'value' => value, 'reason' => reason)
      end

      # --- stream ------------------------------------------------------------

      def on_system(message)
        word = message['permissionMode']
        case message['subtype']
        when 'init'
          note_session_id(message['session_id'])
          note_init_model(message['model'])
          unless @turn_open
            @turn_open = true
            @turn_replayed = @turn_foreign = @turn_act = false
          end
          if mode_word?(word)
            report_mode(word, 'init')
            mismatch(word) if @confirmed.nil? || !expected_words.include?(word)
          else
            mismatch(nil)
          end
        when 'status'
          return unless mode_word?(word)
          report_mode(word, 'status')
          if @mode_request && @mode_request['echoed'] && word == @mode_request['target']
            @confirmed = word
            close_mode_request('confirmed')
            @mode_request = nil
          elsif @confirmed && !expected_words.include?(word)
            mismatch(word)
          end
        when 'informational'
          notice("Claude Code: #{message['content']}") if message['content'].is_a?(String)
        end
      end

      def on_assistant(message)
        content = message.dig('message', 'content')
        return unless content.is_a?(Array)
        content.each do |block|
          next unless block.is_a?(Hash)
          case block['type']
          when 'text'
            emit('assistant_text', 'text' => block['text'].to_s)
          when 'tool_use'
            @tool_names[block['id']] = block['name'] if block['id'].is_a?(String)
            emit('tool_use', 'tool_use_id' => block['id'], 'name' => block['name'], 'input' => block['input'])
          when 'thinking', 'redacted_thinking'
            nil
          else
            notice("Claude Code sent assistant content of type #{block['type'].to_s[0, 64]}, which the console does not show.")
          end
        end
        draft!(nil) if message['parent_tool_use_id'].nil?
      end

      # A piece of a reply as it is written (--include-partial-messages). The finished message alone decides what was
      # said: a piece is never an event, never counted toward the memory cap and never logged. What is known so far of
      # the one text block being written stands beside the events, replaced as it grows, and is gone in the change that
      # adds its finished text, or that ends the message without one (a cut stream always gets its message_stop, and a
      # retried message starts anew). Thinking and a tool call's input arrive in pieces too and are not shown.
      def on_stream_event(message)
        event = message['event']
        # A child that has exited finishes no reply, so a line of it read later begins none.
        return unless message['parent_tool_use_id'].nil? && event.is_a?(Hash) && !@exited
        case event['type']
        when 'message_start', 'message_stop' then draft!(nil)
        when 'content_block_start'
          draft!(inner(event, 'content_block', 'type') == 'text' ? { 'index' => event['index'], 'text' => +'' } : nil)
        when 'content_block_delta'
          piece = inner(event, 'delta', 'text')
          return unless @draft && !@draft['full'] && event['index'] == @draft['index']
          return unless inner(event, 'delta', 'type') == 'text_delta' && piece.is_a?(String) && !piece.empty?
          piece = scrub(piece)
          # Nothing is added after a piece that did not fit, so no gap stands in what is shown.
          return @draft['full'] = true if @draft['text'].bytesize + piece.bytesize > DRAFT_LIMIT
          @draft['text'] << piece
          @draft_rev += 1
        end
      end

      def draft!(value)
        shown = @draft && !@draft['text'].empty?
        @draft = value
        @draft_rev += 1 if shown
      end

      def on_user(message)
        body = message['message']
        content = inner(message, 'message', 'content')
        marked = message['isSynthetic'] || !message['origin'].nil?
        if !marked && content.is_a?(Array) && content.any? { |b| b.is_a?(Hash) && b['type'] == 'tool_result' }
          content.each do |block|
            if block.is_a?(Hash) && block['type'] == 'tool_result'
              on_tool_result(block, message['tool_result_meta'])
            else
              notice("Claude Code added to a tool result: #{user_text([block]) || as_text(block)}")
            end
          end
          return
        end
        text = user_text(content)
        if message['isReplay'] == true && !marked && text && consume_replay(text)
          @turn_open = @turn_replayed = true
          return
        end
        if message['isReplay'] != true && !marked && interrupt_line?(message, text)
          record('interrupt_line')
          return
        end
        # A message that is not an object has no content to match as an echo;
        # it is a foreign turn like any other, quoted whole.
        foreign(message, text || as_text(body.nil? || body.is_a?(Hash) ? content : body))
      end

      # Claude Code's own line for the interrupt this console asked for: no conversation from elsewhere, and nothing to
      # interrupt again. Only while a turn the console interrupted has not ended, and only for exactly one of the two
      # texts; the same words at any other time, or anything more than them, are a foreign turn like any other.
      def interrupt_line?(message, text)
        @interrupted && message['parent_tool_use_id'].nil? && INTERRUPT_LINES.include?(text)
      end

      # hash[outer][key] when hash[outer] is an object, nil for any other
      # shape (Hash#dig raises on a string, a number or a list): a part of a
      # line that is not the object it should be reads as absent, so the rule
      # for the line is still applied.
      def inner(hash, outer, key)
        value = hash[outer]
        value.is_a?(Hash) ? value[key] : nil
      end

      def as_text(value)
        JSON.generate(scrub(value), max_nesting: false)
      rescue StandardError
        "(#{value.class} content the console cannot quote)"
      end

      def user_text(content)
        return content if content.is_a?(String)
        return nil unless content.is_a?(Array) && content.length == 1
        block = content.first
        block['text'] if block.is_a?(Hash) && block['type'] == 'text' && block['text'].is_a?(String)
      end

      # The oldest unechoed message must come back first. Only a message that
      # an interrupt may have cancelled can be passed over.
      def consume_replay(text)
        index = @unreplayed.index { |m| m['text'] == text }
        return false unless index && @unreplayed.first(index).all? { |m| m['cancellable'] }
        @turn_act = @unreplayed.shift(index + 1).last['act']
        notice('An earlier message was not echoed back by Claude Code; it was probably cancelled by the interrupt.') if index.positive?
        true
      end

      # The turn is marked and interrupted before it is shown, so neither
      # depends on quoting what it said.
      def foreign(message, text)
        @turn_open = @turn_foreign = true
        record('foreign_turn', 'synthetic' => message['isSynthetic'] ? true : false,
                               'replay' => message['isReplay'] == true, 'origin' => !message['origin'].nil?)
        interrupt_turn('foreign_turn')
        emit('foreign_turn', 'text' => text, 'origin' => message['origin'])
      end

      def on_tool_result(block, meta)
        id = block['tool_use_id']
        entry = Array(meta).find { |m| m.is_a?(Hash) && m['id'] == id }
        decision = entry.is_a?(Hash) && entry['permission_decision'].is_a?(Hash) ? entry['permission_decision'] : {}
        source = decision['source']
        ours = @answer_for_tool[id]
        by_page = (source == 'user_temporary' && ours == 'allow') || (source == 'user_reject' && ours == 'deny')
        emit('tool_result', 'tool_use_id' => id, 'is_error' => block['is_error'] == true, 'content' => block['content'],
                            'decision' => decision['decision'], 'decision_source' => source, 'decided_by_page' => by_page)
        record('permission_decision', 'tool_use_id' => token(id), 'tool_name' => token(@tool_names[id]),
                                      'decision' => token(decision['decision']), 'source' => token(source),
                                      'reason_type' => token(decision['reason_type']), 'decided_by_page' => by_page)
      end

      def on_result(message)
        if @turn_open && !@turn_replayed && !@turn_foreign && !@unreplayed.empty?
          # A turn ended without echoing the message it answered (a refused
          # command): count the oldest live message, and any cancellable ones
          # queued before it, as answered, so no message can wait forever.
          live = @unreplayed.index { |m| !m['cancellable'] }
          @unreplayed.shift(live ? live + 1 : 1)
          notice('Claude Code ended a turn without echoing the message back; the console counts that message as answered.')
        end
        # A request still open stays pending: only the owner or a stop answers it. What the console's own turn asked is
        # denied with that turn, because the owner may not have been there; a late result of an earlier turn, which comes
        # while the act's own text is still to be echoed, ends no act.
        ended = @act && @unreplayed.none? { |m| m['text'] == @act['text'] }
        deny_pending('act_limit') if ended || @turn_act
        @act = nil if ended
        @turn_open = @turn_replayed = @turn_foreign = @turn_act = false
        @turns_ended += 1
        touch
        draft!(nil)
        # Claude Code ends an interrupted turn as an error. The owner's own interrupt and the time limit of a turn the
        # console started are named here, so that the page can say so: neither is a fault. A turn the console
        # interrupted for any other reason ends in the words it always had.
        by = %w[owner act_limit].find { |reason| reason == @interrupted }
        @interrupted = nil
        emit('turn_end', { 'subtype' => message['subtype'], 'is_error' => message['is_error'] == true }.merge(by ? { 'interrupted_by' => by } : {}))
      end

      def note_session_id(value)
        return unless value.is_a?(String) && value != @session_id
        @session_id = value
        record('session_id', 'session_id' => token(value))
      end

      def interrupt_turn(reason)
        # An interrupt that finds nothing in progress is answered with no line, so none is waited for.
        @interrupted ||= reason if turn_in_progress?
        @unreplayed.each { |m| m['cancellable'] = true }
        touch
        id = next_id('km-int')
        @interrupt_ids[id] = true
        record('interrupt', 'reason' => reason)
        deliver('type' => 'control_request', 'request_id' => id, 'request' => { 'subtype' => 'interrupt' })
      end

      # --- accepting ---------------------------------------------------------

      def turn_in_progress?
        @turn_open || @unreplayed.any? { |m| !m['cancellable'] }
      end

      def refusal
        # Two words for two facts: the console's own stop, and a child that exited while the console runs on.
        return 'stopped' if @stopped
        return 'child_exited' if @exited
        return 'memory_cap' if @capped
        return 'mode_unconfirmed' if @confirmed.nil? || @mode_request || @mode_word != @confirmed
        return 'turn_in_progress' if turn_in_progress?
        nil
      end

      # Whether a model or effort change is taken rides on the same refreshes as whether a message is.
      def refresh_accepting(force: false)
        refresh_choosing(force: force)
        reason = refusal
        value = reason.nil?
        return if !force && value == @accepting && reason == @accept_reason
        @accepting = value
        @accept_reason = reason
        emit('accepting', 'value' => value, 'reason' => reason)
      end

      # --- events and log ----------------------------------------------------

      # An event is kept only once it is known to serialize, so no event can
      # make the replay of the session fail.
      def emit(kind, fields)
        event = { 'seq' => @seq + 1, 'at' => timestamp, 'kind' => kind }.merge(scrub(fields)).freeze
        size = JSON.generate(event, max_nesting: false).bytesize
        @seq += 1
        @events << event
        @bytes += size
        check_cap
        event
      end

      def check_cap
        return if @capped || @bytes <= @cap
        @capped = true
        record('memory_cap', 'bytes' => @bytes)
        emit('notice', 'text' => 'The console reached its memory limit for this session: new messages are refused and the turn in progress is interrupted. ' \
                                 'Events that still arrive are recorded. Stop the console and start it again to continue.')
        interrupt_turn('memory_cap') if @started && !@exited
        refresh_accepting
      end

      # One console-log line. Values are tokens, booleans and numbers only: no
      # tool input, message text or anything else the stream said at length.
      def record(event, fields = {})
        @log.call({ 'at' => timestamp, 'event' => event }.merge(fields))
      rescue StandardError
        return if @log_failed
        @log_failed = true
        emit('notice', 'text' => 'The console log could not be written; the session continues unrecorded there.')
      end

      # The value when it is a log token, nil for anything else, never an
      # error: records are written in the middle of a change, and the regexp
      # raises on a string that is not valid in its encoding (a lone
      # surrogate from JSON) or not ASCII-compatible.
      def token(value)
        value.is_a?(String) && value.valid_encoding? && value.encoding.ascii_compatible? && LOG_TOKEN.match?(value) ? value : nil
      end

      def timestamp
        now = @clock.call
        now.respond_to?(:getutc) ? now.getutc.iso8601(3) : now.to_s
      end

      def next_id(prefix)
        @counter += 1
        "#{prefix}-#{@counter}-#{SecureRandom.hex(4)}"
      end

      def exit_code(status)
        return status if status.is_a?(Integer) || status.nil?
        return status.exitstatus if status.respond_to?(:exitstatus) && status.exitstatus
        return "signal #{status.termsig}" if status.respond_to?(:termsig) && status.termsig
        status.to_s
      end

      def utf8(text)
        return nil unless text.is_a?(String)
        value = text.encoding == Encoding::UTF_8 ? text : text.dup.force_encoding(Encoding::UTF_8)
        value.valid_encoding? ? value : nil
      end

      # True when JSON can carry the value back unchanged, through the page's
      # JavaScript parse too, which rounds integers beyond 2^53.
      def exact?(value)
        case value
        when String then value.valid_encoding?
        when Integer then value.abs <= 2**53 - 1
        when Float then value.finite?
        when Array then value.all? { |v| exact?(v) }
        when Hash then value.all? { |k, v| exact?(k) && exact?(v) }
        else true
        end
      end

      # Events are shown verbatim, so what JSON cannot write — invalid bytes,
      # a number outside the double range (1e400 parses as Infinity) — is
      # replaced by visible text rather than letting one value make every
      # later replay unserializable.
      def scrub(value)
        case value
        when String
          utf = value.encoding == Encoding::UTF_8 ? value : value.dup.force_encoding(Encoding::UTF_8)
          utf.valid_encoding? ? utf : utf.scrub("�")
        when Float then value.finite? ? value : value.to_s
        when Array then value.map { |v| scrub(v) }
        when Hash then value.to_h { |k, v| [scrub(k), scrub(v)] }
        else value
        end
      end
    end
  end
end
