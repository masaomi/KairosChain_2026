# frozen_string_literal: true

require 'uri'
begin
  require 'webrick'
rescue LoadError
  nil # Server#start refuses with the install command
end

module Kairomone
  module Console
    # The two secrets. The bootstrap travels only in the fragment of the URL
    # printed at the console's terminal, is spent on first use and expires;
    # the session secret it buys lives in the page's sessionStorage and request
    # headers. Neither is written to a file, an argument, the environment or
    # anything the child receives. Issuing a bootstrap revokes the session.
    class Secret
      # The default clock is monotonic, so a wall-clock step back (NTP, a manual
      # change) cannot revive a URL whose lifetime has passed.
      def initialize(clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, bootstrap_ttl: 600)
        @clock = clock
        @ttl = bootstrap_ttl
        @lock = Mutex.new
        @bootstrap = @issued_at = @session = nil
        @issued = []
      end

      def issue_bootstrap
        @lock.synchronize do
          @session = nil
          @issued_at = @clock.call
          @bootstrap = SecureRandom.hex(32)
          @issued << @bootstrap
          @bootstrap
        end
      end

      # A wrong value leaves the bootstrap in place; the right one is spent
      # whether or not it has expired.
      def exchange(bootstrap)
        @lock.synchronize do
          next nil unless @bootstrap && bootstrap.is_a?(String) && OpenSSL.secure_compare(bootstrap, @bootstrap)
          expired = (@clock.call - @issued_at) >= @ttl
          @bootstrap = nil
          next nil if expired
          @session = SecureRandom.hex(32)
          @issued << @session
          @session
        end
      end

      # Whether the text holds a value this Secret ever issued — a bootstrap
      # or a session secret, spent and revoked ones included. The console's
      # output filter drops such a line wherever it would go (0.9 Inv 10).
      def holds_any?(text)
        values = @lock.synchronize { @issued.dup }
        text = text.to_s.b
        values.any? { |value| text.include?(value) }
      end

      def valid_session?(value)
        current = @lock.synchronize { @session }
        !current.nil? && value.is_a?(String) && OpenSSL.secure_compare(value, current)
      end
    end

    # Loopback HTTP between the owner's page and the Session. Every request
    # must name this exact host and port, every POST this exact origin, and
    # everything but the page itself and the bootstrap exchange needs the
    # session secret. No cookie and no CORS header is ever sent.
    class Server
      BODY_LIMIT = 64 * 1024
      # A refused body up to this size is read and dropped before the answer,
      # so the client can read the answer (closing on unread data resets).
      DRAIN_LIMIT = 1024 * 1024
      POLL_SECONDS = 25
      CHUNK_BYTES = 4 * 1024 * 1024
      ROUTES = { '/events' => 'GET', '/status' => 'GET', '/art-history' => 'GET', '/message' => 'POST', '/mode' => 'POST',
                 '/model' => 'POST', '/effort' => 'POST', '/acts' => 'POST',
                 '/interrupt' => 'POST', '/stop' => 'POST', '/' => 'GET', '/session' => 'POST' }.freeze
      PERMISSION_PREFIX = '/permission/'
      # The longest request id, counted as the page writes it into the path
      # (encodeURIComponent: three bytes for every byte it escapes), that the
      # answer route takes. WEBrick reads a request line of 2,083 bytes, so
      # the path of such an answer always fits.
      ID_PATH_LIMIT = 1024
      class BodyTooLarge < StandardError; end
      class BadRequest < StandardError; end
      class Revoked < StandardError; end

      # Whether a click on the page can answer the request with this id. The
      # page sends POST /permission/<encodeURIComponent(id)>, and that path
      # arrives as sent only for an id that is text the page can hold (UTF-8),
      # is not "." or ".." (a browser folds a path segment that is one of
      # them before it sends anything), fits the request line, and does not
      # climb above the root once WEBrick has decoded it (WEBrick answers
      # that path with a 400 of its own; its check is the one run here). The
      # Session denies a request whose id this refuses, so that none waits
      # where no click reaches it.
      def self.carries?(id)
        return false unless id.is_a?(String) && !id.empty? && id.valid_encoding? && (id.encoding == Encoding::UTF_8 || id.ascii_only?)
        return false if ['.', '..'].include?(id)
        return false if id.bytesize + (2 * id.b.count("^A-Za-z0-9\\-_.!~*'()")) > ID_PATH_LIMIT
        ::WEBrick::HTTPUtils.normalize_path("#{PERMISSION_PREFIX}#{id}".b) if defined?(::WEBrick::HTTPUtils)
        true
      rescue StandardError
        false
      end

      if defined?(::WEBrick::HTTPServer)
        # WEBrick answers some requests without asking the console: ones it
        # cannot parse (a path that climbs above the root once decoded, an
        # over-long URI or header block, a malformed request line) with its
        # own HTML page, and `OPTIONS *` with an Allow list. This listener
        # hands every parsed request to the console, so the Host, Origin and
        # session rules see them all, and every response it builds carries
        # the contract headers. WEBrick's own error answers become the same
        # fixed JSON the console sends, naming neither the machine nor the
        # server software.
        class Listener < ::WEBrick::HTTPServer
          def initialize(config, console:, headers:)
            @console = console
            @console_headers = headers
            super(config)
          end

          def service(req, res) = @console.serve(req, res)
          def create_response(config) = Response.new(config, @console_headers)
        end

        class Response < ::WEBrick::HTTPResponse
          def initialize(config, headers)
            super(config)
            headers.each { |name, value| self[name] = value }
          end

          # WEBrick's set_error calls this in place of writing its own page.
          def create_error_page
            word = ::WEBrick::HTTPStatus.reason_phrase(status).to_s.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_+|_+\z/, '')
            self['Content-Type'] = 'application/json; charset=utf-8'
            self.body = JSON.generate('error' => word.empty? ? 'refused' : word)
          end
        end
      end

      attr_reader :port

      # art_reader: (listing ID) => the drawing history with its images,
      # which the page fetches only when the digest the status names differs
      # from the one it holds (0.9 N5); without one the route is not found.
      # scheduler: what starts the console's own turns; without one its route
      # is not found, and nothing else here differs.
      def initialize(session:, secret:, status_reader:, page_path:, port: 0, host: '127.0.0.1', on_stop: nil, poll_seconds: POLL_SECONDS,
                     art_reader: nil, scheduler: nil)
        raise ArgumentError, 'The console listens on 127.0.0.1 only' unless host == '127.0.0.1'
        @session = session
        @secret = secret
        @status_reader = status_reader
        @art_reader = art_reader
        @scheduler = scheduler
        @requested_port = port
        @host = host
        @on_stop = on_stop
        @poll_seconds = poll_seconds
        @stopping = false
        @page, csp = load_page(page_path)
        @headers = { 'Content-Security-Policy' => csp, 'X-Frame-Options' => 'DENY', 'Referrer-Policy' => 'no-referrer',
                     'Cache-Control' => 'no-store', 'X-Content-Type-Options' => 'nosniff',
                     'Cross-Origin-Resource-Policy' => 'same-origin' }.freeze
      end

      def start
        raise Refusal, 'WEBrick is not installed for this Ruby; install it with: gem install webrick' unless defined?(Listener)
        raise Error, 'The server was already started' if @server
        @server = Listener.new({ BindAddress: @host, Port: @requested_port, DoNotReverseLookup: true,
                                 ServerSoftware: 'kairomone-console',
                                 Logger: WEBrick::Log.new(File::NULL, WEBrick::Log::FATAL), AccessLog: [] },
                               console: self, headers: @headers)
        @port = @server.config[:Port]
        @thread = Thread.new { @server.start }
        deadline = monotonic + 5
        sleep 0.01 until @server.status == :Running || monotonic > deadline
        self
      rescue Errno::EADDRINUSE, Errno::EACCES, Errno::EADDRNOTAVAIL => e
        raise Refusal, "Cannot listen on #{@host}:#{@requested_port} (#{e.class})"
      end

      def origin
        "http://#{@host}:#{@port}"
      end

      def shutdown
        @stopping = true
        @server&.shutdown
        @thread&.join(5)
        nil
      end

      # Called by the listener for every request WEBrick has parsed.
      def serve(req, res)
        handle(req, res)
      ensure
        drain(req) if req.request_method == 'POST' && res.status.to_i >= 400
      end

      private

      def handle(req, res)
        secure_headers(res)
        return reply(res, 403, 'error' => 'forbidden') unless req['host'] == "#{@host}:#{@port}"
        origin = req['origin']
        return reply(res, 403, 'error' => 'forbidden') if (origin && origin != self.origin) || (req.request_method == 'POST' && origin.nil?)
        method = req.request_method
        # Routes are matched on the path as it was sent, before WEBrick
        # decodes "%2F" and folds dot segments, so a request id that holds
        # "/" or ".." can name no other request and no other route. `OPTIONS
        # *` and CONNECT have no path and match no route.
        path = req.request_uri&.path
        return page(res) if method == 'GET' && path == '/'
        return bootstrap(req, res) if method == 'POST' && path == '/session'
        return reply(res, 403, 'error' => 'forbidden') unless @secret.valid_session?(req['x-kairomone-session'])
        route(method, path, req, res)
      rescue Revoked
        reply(res, 403, 'error' => 'forbidden')
      rescue BodyTooLarge
        reply(res, 413, 'error' => 'too_large')
      rescue BadRequest
        reply(res, 400, 'error' => 'bad_request')
      rescue StandardError
        reply(res, 500, 'error' => 'internal')
      end

      def route(method, path, req, res)
        answer = path.is_a?(String) && path.start_with?(PERMISSION_PREFIX)
        expected = answer ? 'POST' : ROUTES[path]
        return reply(res, 404, 'error' => 'not_found') unless expected
        return reply(res, 405, 'error' => 'method_not_allowed') unless method == expected
        return permission(path.delete_prefix(PERMISSION_PREFIX), req, res) if answer
        case path
        when '/events' then events(req, res)
        when '/status' then status(req, res)
        when '/art-history' then art_history(req, res)
        when '/message' then message(json_body(req), res)
        when '/mode' then mode(json_body(req), res)
        when '/model' then choice('model', json_body(req), res)
        when '/effort' then choice('effort', json_body(req), res)
        when '/acts' then acts(json_body(req), res)
        when '/interrupt' then session_body(req) && interrupt(res)
        when '/stop' then session_body(req) && stop(res)
        else reply(res, 404, 'error' => 'not_found')
        end
      end

      def page(res)
        res.status = 200
        res['Content-Type'] = 'text/html; charset=utf-8'
        res.body = @page
      end

      def bootstrap(req, res)
        read_body(req)
        session = @secret.exchange(req['x-kairomone-bootstrap'])
        return reply(res, 403, 'error' => 'forbidden') unless session
        reply(res, 200, 'session' => session)
      end

      # Long poll: waits up to poll_seconds for events after the given number.
      # A large backlog comes back in parts; "last" is the number to ask after
      # next, so a connection that starts from 0 receives everything.
      #
      # ?draft=<rev> asks for the reply being written as well, and names the revision the page has drawn. The answer
      # then carries "draft" when there is another one: the whole text so far, or null when no reply is being written.
      # Whole, not in pieces: a lost answer costs nothing, a reload needs nothing special, and a slow page skips to the
      # latest. A change of the draft alone is answered only after one wait of the loop, so a page that asks again at
      # once gets about ten answers a second and not one for each piece Claude Code writes.
      def events(req, res)
        after = number(req.query['after']) || 0
        known = number(req.query['draft'])
        read = -> { known ? @session.events_and_draft(after) : [@session.events_after(after), nil] }
        # What this page says of itself now: that it is open, whom it shows, and whether its owner is typing.
        @scheduler&.page_seen(typing: req.query['typing']&.to_s == '1', shown: req.query['kairomone']&.to_s)
        deadline = monotonic + @poll_seconds
        list, draft = read.call
        waited = false
        while list.empty? && !(waited && draft && draft['rev'] != known) && !@stopping && monotonic < deadline
          sleep 0.1
          waited = true
          list, draft = read.call
        end
        # The session is checked again after the events (and the draft) are read, so every
        # event returned was emitted while it was still valid: a page whose
        # session was revoked while it waited (Enter at the console's
        # terminal) receives nothing emitted after the revocation.
        return reply(res, 403, 'error' => 'forbidden') unless @secret.valid_session?(req['x-kairomone-session'])
        parts = []
        bytes = 0
        last = nil
        list.each do |event|
          json = JSON.generate(event, max_nesting: false)
          break if !parts.empty? && bytes + json.bytesize > CHUNK_BYTES
          parts << json
          bytes += json.bytesize
          last = event['seq']
        end
        # With nothing to return, that number is the one asked after (or the
        # Session's latest, when the question ran ahead of it). The latest
        # alone, read after the events were, may already count an event that
        # this answer does not carry.
        last ||= [after, @session.last_seq].min
        # A list that was cut ends before the draft was written: it goes with the last part.
        draft = nil if draft && (draft['rev'] == known || parts.length < list.length)
        res.status = 200
        res['Content-Type'] = 'application/json; charset=utf-8'
        res.body = "{\"events\":[#{parts.join(',')}],\"last\":#{Integer(last)}#{",\"draft\":#{JSON.generate(draft)}" if draft}}"
      end

      # A number in the query: nil when it is not there, a 400 when it is no number.
      def number(value)
        return nil if value.nil?
        raise BadRequest unless /\A\d{1,15}\z/.match?(value.to_s)
        value.to_s.to_i
      end

      # ?kairomone=<listing ID> names the individual the page shows; switching
      # is the page's own state, so the console holds none (M12). The creation
      # draft a read names is told to the scheduler, which holds the boxes the
      # page draws beside it (Scheduler#draft_seen); the answer is the same
      # whatever comes of that.
      def status(req, res)
        shown = req.query['kairomone']&.to_s
        raise BadRequest if shown && !Kairomone::Paths::ID.match?(shown)
        body = begin
          @status_reader.arity.zero? ? @status_reader.call : @status_reader.call(shown)
        rescue StandardError
          return reply(res, 500, 'error' => 'status_unavailable')
        end
        seen(body['creation_draft']) if body.is_a?(Hash)
        reply(res, 200, body)
      end

      def seen(draft)
        @scheduler&.draft_seen(draft)
      rescue StandardError
        nil
      end

      # ?kairomone=<listing ID> names the individual whose drawing history the
      # page asks for; the ID is required.
      def art_history(req, res)
        shown = req.query['kairomone']&.to_s
        raise BadRequest unless shown && Kairomone::Paths::ID.match?(shown)
        return reply(res, 404, 'error' => 'not_found') unless @art_reader

        body = begin
          @art_reader.call(shown)
        rescue StandardError
          return reply(res, 500, 'error' => 'art_history_unavailable')
        end
        reply(res, 200, body)
      end

      # Text and mode values go to the Session as given: its refusal reasons
      # (409) cover them, so the page sees one vocabulary.
      def message(data, res)
        result = @session.send_message(data['text'])
        @scheduler&.owner_sent(data['text']) if result == :accepted
        return reply(res, 202, 'accepted' => true) if result == :accepted
        reply(res, 409, 'error' => 'not_accepting', 'reason' => Array(result)[1])
      end

      # The id is the single path segment after /permission/ as the page sent
      # it (encodeURIComponent), decoded once.
      def permission(raw, req, res)
        data = json_body(req)
        id = request_id(raw)
        raise BadRequest unless id
        raise BadRequest unless %w[allow deny].include?(data['decision'])
        case @session.answer_permission(id, data['decision'])
        when :ok then reply(res, 200, 'ok' => true)
        when :answered then reply(res, 409, 'error' => 'answered')
        when :not_allowable then reply(res, 409, 'error' => 'not_allowable')
        else reply(res, 404, 'error' => 'not_found')
        end
      end

      def request_id(raw)
        return nil if raw.empty? || raw.include?('/')
        id = URI.decode_uri_component(raw)
        id.valid_encoding? && !id.empty? ? id : nil
      rescue ArgumentError
        nil
      end

      # 202 carries the number of the mode_request event this call opened.
      def mode(data, res)
        seq = nil
        result = @session.request_mode(data['mode']) { |opened| seq = opened }
        return reply(res, 202, 'sent' => true, 'seq' => seq) if result == :sent
        reply(res, 409, 'error' => 'refused', 'reason' => Array(result)[1])
      end

      # POST /model {"model": word}, POST /effort {"effort": word}: only the word is read, and the Session takes it
      # only from its own list (design 2026-12-20 Inv 1).
      def choice(what, data, res)
        seq = nil
        result = @session.request_choice(what, data[what]) { |opened| seq = opened }
        return reply(res, 202, 'sent' => true, 'seq' => seq) if result == :sent
        reply(res, 409, 'error' => 'refused', 'reason' => Array(result)[1])
      end

      # POST /acts {"act", "kairomone", "on"}: the owner's switch for one act of one Kairomone.
      # POST /acts {"act", "draft", "on"}: their tick in one box beside the creation draft that waits, named by its
      # sha256. It is refused as no_draft when the console holds no boxes for that draft (it holds none once Claude
      # Code has exited), and as turn_in_progress while a turn is open, so that the ticks stay as they stood when
      # the owner's message was taken. Exactly one of kairomone and draft is given. 202 carries the number of the
      # acts event that shows the change.
      def acts(data, res)
        return reply(res, 404, 'error' => 'not_found') unless @scheduler

        result = @scheduler.set(act: data['act'], kairomone: data['kairomone'], draft: data['draft'], on: data['on'])
        return reply(res, 202, 'sent' => true, 'seq' => result) if result.is_a?(Integer)
        reply(res, 409, 'error' => 'refused', 'reason' => Array(result)[1])
      end

      # 202 only when an interrupt was handed to the writer.
      def interrupt(res)
        reason = nil
        return reply(res, 202, 'sent' => true) if @session.interrupt! { |why| reason = why }
        reply(res, 409, 'error' => 'refused', 'reason' => reason)
      end

      # The session is stopped before answering (pending requests denied,
      # turn interrupted); the rest of the shutdown runs after the reply.
      def stop(res)
        @session.stop!(by: :page)
        Thread.new { @on_stop.call(:page) } if @on_stop
        reply(res, 202, 'stopping' => true)
      end

      def json_body(req)
        data = JSON.parse(session_body(req))
        raise BadRequest unless data.is_a?(Hash)
        data
      rescue JSON::ParserError
        raise BadRequest
      end

      # The body of a request that acts for a session. When the body arrives
      # is the client's to choose (WEBrick waits for every read, and a chunked
      # body is as many reads as the client likes), so the session is checked
      # again once the body is whole: a request acts only if all of it
      # arrived while its session was still valid, and one whose session was
      # revoked on the way (Enter at the console's terminal) is refused.
      def session_body(req)
        body = read_body(req)
        raise Revoked unless @secret.valid_session?(req['x-kairomone-session'])
        body
      end

      def read_body(req)
        length = req['content-length']
        raise BodyTooLarge if length && length.to_i > BODY_LIMIT
        body = +''
        req.body do |chunk|
          body << chunk
          raise BodyTooLarge if body.bytesize > BODY_LIMIT
        end
        body.force_encoding(Encoding::UTF_8)
      rescue WEBrick::HTTPStatus::LengthRequired
        +''
      end

      # Reads what is left of a refused body (a body already read reads as
      # empty), up to DRAIN_LIMIT; a larger one is left and the connection
      # closes on it.
      def drain(req)
        length = req['content-length']
        return if length && length.to_i > DRAIN_LIMIT
        total = 0
        req.body do |chunk|
          total += chunk.bytesize
          raise BodyTooLarge if total > DRAIN_LIMIT
        end
      rescue StandardError
        nil
      end

      def reply(res, status, hash)
        res.status = status
        res['Content-Type'] = 'application/json; charset=utf-8'
        res.body = JSON.generate(hash, max_nesting: false)
        # A refused request may carry an unread body; never drain it.
        res.keep_alive = false if status >= 400
        res
      end

      def secure_headers(res)
        @headers.each { |name, value| res[name] = value }
      end

      # The page's single script and single style are pinned by hash, taken
      # from the page as it is when the console starts and served as read.
      # Hashes are over the element text as a browser parses it (CR and CRLF
      # become LF).
      def load_page(path)
        html = File.binread(path).force_encoding(Encoding::UTF_8)
        raise Refusal, "The console page is not valid UTF-8: #{path}" unless html.valid_encoding?
        scripts = html.scan(%r{<script\b[^>]*>(.*?)</script\s*>}mi).map(&:first)
        styles = html.scan(%r{<style\b[^>]*>(.*?)</style\s*>}mi).map(&:first)
        raise Refusal, "The console page must contain exactly one <script> and one <style>: #{path}" unless scripts.length == 1 && styles.length == 1
        csp = "default-src 'none'; script-src '#{pin(scripts.first)}'; style-src '#{pin(styles.first)}'; " \
              "connect-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        [html, csp]
      rescue SystemCallError => e
        raise Refusal, "Cannot read the console page #{path}: #{e.class}"
      end

      def pin(text)
        "sha256-#{Base64.strict_encode64(Digest::SHA256.digest(text.gsub(/\r\n?/, "\n")))}"
      end

      def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
