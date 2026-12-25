# frozen_string_literal: true

module Kairomone
  # Portable, single-owner settings and canonical chat summaries. No model,
  # scheduler, transport credentials, raw conversation log or L0 writes.
  class Instance
    COMPANION_PATH = 'companion/state.json'
    MEMORY_GATE_PATH = 'companion/memory-gate.json'
    CHAT_SESSION = 'kairomone_chat'
    # Receipts of saved and cancelled chat summaries, together.
    CHAT_RECEIPTS_MAX = 200
    # One page of kairomone_companion memories; a summary holds up to 8 KiB.
    MEMORY_PAGE = 10
    # Said with every deletion, because the runtime cannot reach these copies.
    FORGET_REMAINS = 'Deleted from this Kairomone\'s memory. Not reached: a backup made earlier still holds the text, ' \
                     'and restoring that backup brings it back; Claude Code keeps its own transcript of the conversation. Tell the owner so.'
    DIRECTION_PRESETS = %w[balanced profession research building creativity evidence practical reflective custom].freeze

    def companion_status
      ensure_initialized!
      state = companion_state
      { success: true, companion: companion_public(state) }
    end

    def configure_companion(request_id:, expected_revision:, display_name: nil, memory_enabled: nil, direction: nil, personality: nil)
      Paths.id!(request_id)
      with_lock do
        ensure_writable!('L2')
        state = companion_state
        changes = {}
        changes['display_name'] = companion_text!(display_name, 'display_name', 256) unless display_name.nil?
        unless memory_enabled.nil?
          raise Error, 'memory_enabled must be boolean' unless [true, false].include?(memory_enabled)
          changes['memory_enabled'] = memory_enabled
        end
        changes['direction'] = validate_direction!(direction) unless direction.nil?
        changes['personality'] = companion_text!(personality, 'personality', 2000, empty: true) unless personality.nil?
        raise Error, 'No companion settings supplied' if changes.empty?
        request_hash = Digest::SHA256.hexdigest(JSON.generate([expected_revision, changes.sort.to_h]))
        prior = state['history'].find { |v| v['request_id'] == request_id }
        if prior
          raise Error, 'Request ID already used with different settings' unless prior['request_hash'] == request_hash
          next { success: true, preserved: true, applied_revision: prior['revision'], companion: companion_public(state) }
        end
        # The name lives in the profile (M3, M4); the companion display name is
        # the 0.6 setting of an individual made before 0.8, in force only until
        # it accepts a profile version. A retry of a request applied before
        # then is answered above.
        raise Error, 'The name lives in the profile: propose a profile version with the new name (kairomone_profile propose)' if changes.key?('display_name') && !legacy_name_in_force?
        raise Error, 'Stale companion revision' unless expected_revision.is_a?(Integer) && expected_revision == state['revision']
        raise Error, 'Companion settings history is full' if state['history'].length >= 200
        state['revision'] += 1
        state['settings'] = state['settings'].merge(changes)
        state['history'] << { 'revision' => state['revision'], 'request_id' => request_id, 'request_hash' => request_hash,
                              'at' => Time.now.utc.iso8601, 'settings' => state['settings'].dup }
        # The direction and personality resolve from this state; each change is
        # recorded on the ledger first, as an audit (M4, M5), so no change is in
        # force without its record. A retry after the record landed and the
        # state did not finds each record by request, field and hash and does
        # not repeat it.
        audit = %w[direction personality].select { |f| changes.key?(f) }.map do |f|
          { 'type' => 'kairomone_companion', 'field' => f, 'sha256' => Digest::SHA256.hexdigest(JSON.generate(changes[f])),
            'revision' => state['revision'], 'request_id' => request_id }
        end
        ledger = chain
        landed = Records.of_type(ledger, 'kairomone_companion').map { |r| r.values_at('request_id', 'field', 'sha256') }
        audit.reject! { |r| landed.include?(r.values_at('request_id', 'field', 'sha256')) }
        Records.append!(ledger, audit, -> { chain }) unless audit.empty?
        save_companion(state)
        save_memory_gate(false) if memory_enabled == true
        { success: true, preserved: false, applied_revision: state['revision'], companion: companion_public(state) }
      end
    end

    # The history of settings changes, only on this explicit request (M4).
    def companion_history
      ensure_initialized!
      state = companion_state
      { success: true, revision: state['revision'], history: state['history'] }
    end

    # Capacity-independent fail-closed OFF switch. Does not erase saved memory.
    def revoke_companion_memory
      with_lock do
        ensure_initialized!
        raise Error, 'Restored targets are read-only' if @restored
        save_memory_gate(true)
        { success: true, revoked: true, companion: companion_public(companion_state) }
      end
    end

    # Summary only; explicit current global AND per-conversation consent. The
    # adapter verifies message ownership and that this summary actually derives
    # from those messages. IDs/hashes are provenance, not factual verification.
    def remember_companion(request_id:, conversation_id:, message_ids:, consent_revision:, summary:, memory_enabled: false)
      Paths.id!(request_id); Paths.id!(conversation_id)
      raise Error, 'message_ids must contain 1–40 distinct IDs' unless message_ids.is_a?(Array) && message_ids.length.between?(1, 40) && message_ids.uniq == message_ids
      message_ids.each { |id| Paths.id!(id) }
      content = companion_text!(summary, 'summary', 8192).gsub("\r\n", "\n")
      with_lock do
        ensure_writable!('L2')
        state = companion_state
        raise Error, 'Memory consent is off or stale' unless memory_enabled == true && state['settings']['memory_enabled'] && !memory_revoked? && consent_revision.is_a?(Integer) && consent_revision == state['revision']
        hash = Digest::SHA256.hexdigest(content)
        digest = Digest::SHA256.hexdigest(JSON.generate([conversation_id, message_ids, consent_revision, hash]))
        id = 'chat_' + Digest::SHA256.hexdigest(request_id)[0, 40]
        prior = state['memories'][request_id]
        raise Error, 'Request ID already used with different summary' if prior && prior['request_hash'] != digest
        raise Error, 'Cancelled summary requires a new request and current consent' if prior && prior['state'] == 'cancelled'
        unless prior
          if state['memories'].length >= CHAT_RECEIPTS_MAX
            # The receipt of a deleted summary refuses its replay; one that made
            # room for another left that refusal on the ledger.
            raise Error, 'Cancelled summary requires a new request and current consent' if dropped_chat_receipts(state).any? { |r| r['request_id'] == request_id }

            drop_oldest_cancelled!(state)
          end
          prior = { 'id' => id, 'request_hash' => digest, 'sha256' => hash, 'conversation_id' => conversation_id,
                    'message_ids' => message_ids, 'consent_revision' => consent_revision, 'at' => Time.now.utc.iso8601,
                    'state' => 'reserved', 'preexisting_content' => companion_legacy_content?(hash) }
          state['memories'][request_id] = prior
          # Reserve before canonical write. Crash recovery cannot turn a chat
          # summary into an ordinary XP-bearing observation.
          save_companion(state)
        end
        relative = "context/#{CHAT_SESSION}/#{id}/#{id}.md"
        preserved = File.exist?(Paths.checked(root, relative))
        if preserved
          entry = context_manager.get_context(CHAT_SESSION, id)
          raise Error, 'Existing chat summary does not match its receipt' unless entry && entry.content == content
        else
          raise Error, 'Completed chat summary is missing; recovery required' if prior['state'] == 'completed'
          raw = document(id, 'Conversation summary', content, 'L2', prior['at'])
          result = context_manager.save_context(CHAT_SESSION, id, raw)
          raise Error, 'Canonical chat summary write failed' unless result[:success]
        end
        entry = context_manager.get_context(CHAT_SESSION, id)
        raise Error, 'Chat summary readback mismatch' unless entry && Digest::SHA256.hexdigest(entry.content) == hash
        newly = prior['state'] != 'completed'
        prior['state'] = 'completed'
        save_companion(state)
        award_chat_points!(id, content) if newly && !prior['preexisting_content']
        # xp_eligible is about the text, which is no entry that counts;
        # chat_points is what the ledger holds for having kept this summary.
        { success: true, preserved: preserved, id: id, layer: 'L2', session: CHAT_SESSION, xp_eligible: false, chat_points: chat_points_for(id), sha256: hash, receipt: companion_receipt(request_id, prior) }
      end
    end

    # Reconcile a lost write acknowledgement without repeating the write or
    # requiring old consent to be re-enabled. Existing exact bytes are recorded;
    # an unwritten reservation is cancelled. No canonical data is deleted.
    def recover_companion_memory(request_id:)
      Paths.id!(request_id)
      with_lock do
        ensure_initialized!
        raise Error, 'Restored targets are read-only' if @restored
        state = companion_state
        receipt = state['memories'][request_id]
        raise Error, 'Unknown memory request' unless receipt
        if receipt['state'] != 'reserved'
          next { success: true, preserved: true, state: receipt['state'], id: receipt['id'], receipt: companion_receipt(request_id, receipt) }
        end
        path = Paths.checked(root, "context/#{CHAT_SESSION}/#{receipt['id']}/#{receipt['id']}.md")
        if File.exist?(path)
          entry = context_manager.get_context(CHAT_SESSION, receipt['id'])
          raise Error, 'Reserved memory bytes do not match; manual recovery required' unless entry && entry.name == receipt['id'] && entry.layer == 'L2' && Digest::SHA256.hexdigest(entry.content) == receipt['sha256']
          receipt['state'] = 'completed'
        else
          directory = Paths.checked(root, "context/#{CHAT_SESSION}/#{receipt['id']}")
          if File.exist?(directory)
            raise Error, 'Unexpected partial memory directory; manual recovery required' unless File.directory?(directory) && Dir.empty?(directory)
            Dir.rmdir(directory) # Only a verified empty, owned directory; never recursive.
          end
          receipt['state'] = 'cancelled'
        end
        save_companion(state)
        award_chat_points!(receipt['id'], entry.content) if receipt['state'] == 'completed' && !receipt['preexisting_content']
        { success: true, preserved: false, state: receipt['state'], id: receipt['id'], canonical_write_performed: false, receipt: companion_receipt(request_id, receipt) }
      end
    end

    # The saved chat summaries, newest first, a page at a time, each with the
    # request ID forget takes. Read receipt by receipt, so one that cannot be
    # read (text: nil) hides no other and can still be named and deleted.
    def companion_memories(page: 1)
      ensure_initialized!
      raise Error, 'page is a positive integer' unless page.is_a?(Integer) && page >= 1

      state = companion_state
      held = held_chat_receipts(state)
      { success: true, memory_enabled: state['settings']['memory_enabled'] && !memory_revoked?, count: held.length, page: page,
        pages: [(held.length / MEMORY_PAGE.to_f).ceil, 1].max,
        memories: chat_memories(held.drop((page - 1) * MEMORY_PAGE).first(MEMORY_PAGE)) }
    end

    # Deletes one saved chat summary on the owner's request, whatever the
    # switch says: consent is for keeping, never for deleting. The receipt
    # stays, cancelled, so the request cannot be replayed and the text earns
    # no XP later. Order: reserved, then the file, then its directory, then
    # cancelled. Every stop between two of these is a state this method
    # finishes when it is called again; cancelled first, or the file first,
    # would be a state every read refuses.
    def forget_companion_memory(request_id:)
      Paths.id!(request_id)
      with_lock do
        ensure_writable!('L2')
        state = companion_state
        receipt = state['memories'][request_id]
        raise Error, 'Unknown memory request' unless receipt

        files = chat_files(receipt['id'])
        preserved = receipt['state'] == 'cancelled' && files.nil?
        if receipt['state'] == 'completed'
          receipt['state'] = 'reserved'
          save_companion(state)
        end
        unless files.nil?
          files.each { |path| File.unlink(path) }
          Dir.rmdir(Paths.checked(root, "context/#{CHAT_SESSION}/#{receipt['id']}")) # Empty by now; never recursive.
        end
        unless receipt['state'] == 'cancelled'
          receipt['state'] = 'cancelled'
          save_companion(state)
        end
        raise Error, 'The memory could not be confirmed as deleted' unless chat_files(receipt['id']).nil? && companion_state['memories'][request_id]['state'] == 'cancelled'

        { success: true, preserved: preserved, forgotten: true, request_id: request_id, id: receipt['id'],
          memory_count: held_chat_receipts(companion_state).length, remains: FORGET_REMAINS }
      end
    end

    def companion_context(query:, limit: 8)
      query = companion_text!(query, 'query', 2000)
      raise Error, 'limit must be 1–12' unless limit.is_a?(Integer) && limit.between?(1, 12)
      with_lock do
        ensure_initialized!
        state = companion_state
        terms = query.downcase.scan(/[[:alnum:]]+/).uniq.first(30)
        refs = knowledge_entries.select { |e| e['recorded'] }.map do |e|
          entry = knowledge_provider.get(e['id'])
          companion_reference(entry, 'knowledge')
        end
        kinds = l2_kinds(chain)
        refs += observation_entries.map do |e|
          source = { Diary::KIND => 'diary', Walk::FIND => 'walk_find' }.fetch(kinds[e['id']], 'observation')
          companion_reference(context_manager.get_context(L2_SESSION, e['id']), source)
        end
        chat_entries = verified_chat_entries(state)
        refs += chat_entries.map { |e| companion_reference(e, 'chat_summary') }
        refs = refs.sort_by { |r| [-terms.count { |term| (r[:title] + ' ' + r[:content]).downcase.include?(term) }, r[:id]] }.first(limit)
        remaining = 24_000
        refs = refs.filter_map do |r|
          next if remaining <= 0
          text = r[:content].each_char.take(remaining).join
          # Bound UTF-8 bytes without splitting codepoints. Hash always refers
          # to full source; truncated=true explicitly identifies an excerpt.
          text = text.each_char.take(6000).join
          text = text[0...-1] while text.bytesize > [remaining, 6000].min
          remaining -= text.bytesize
          r.merge(content: text, truncated: text != r[:content])
        end
        { success: true, companion: companion_public(state), profession: profession_status, references: refs }
      end
    end

    private

    # An individual made before 0.8 keeps its 0.6 name until it accepts a
    # profile version; from then on the name lives in the profile.
    def legacy_name_in_force?
      !legacy_profile.nil? && current_profile_piece.nil?
    end

    def companion_receipt(request_id, value)
      value.slice('conversation_id', 'message_ids', 'consent_revision', 'request_hash', 'sha256', 'id', 'state').merge('request_id' => request_id)
    end

    def memory_revoked?
      return false unless File.exist?(Paths.checked(root, MEMORY_GATE_PATH))
      value = JSON.parse(Paths.read(root, MEMORY_GATE_PATH, limit: 4096))
      raise Error, 'Invalid memory gate' unless value.is_a?(Hash) && value.keys.sort == %w[disabled schema_version] && value['schema_version'] == 1 && [true, false].include?(value['disabled'])
      value['disabled']
    rescue JSON::ParserError
      raise Error, 'Invalid memory gate JSON'
    end

    def save_memory_gate(disabled)
      Paths.write(root, MEMORY_GATE_PATH, JSON.generate('schema_version' => 1, 'disabled' => disabled) + "\n", replace: true)
    end

    # Whether this text already counts: the content of an entry held, or the
    # identity a counted one has (a cycle's knowledge counts by its synthesis
    # alone, which its file only quotes). Such a text is never taken out of the
    # total by the receipt of a summary that says the same.
    def companion_legacy_content?(hash)
      xp_basis.any? { |b| b['counted'] && b['identity'] == hash && (b['layer'] == 'L2' || b['recorded']) } ||
        knowledge_entries.any? { |e| e['recorded'] && Progression.fingerprint(knowledge_provider.get(e['id']).content) == hash } ||
        observation_entries.any? { |e| Progression.fingerprint(context_manager.get_context(L2_SESSION, e['id']).content) == hash }
    end

    def chat_xp_excluded_fingerprints
      state = companion_state
      verified_chat_entries(state)
      dropped = dropped_chat_receipts(state).select { |r| r['xp_excluded'] == true }.map { |r| r['sha256'] }
      state['memories'].values.reject { |m| m['preexisting_content'] }.map { |m| m['sha256'] } | dropped
    end

    # The receipts whose summary is held or not settled yet, newest first.
    def held_chat_receipts(state)
      state['memories'].reject { |_id, m| m['state'] == 'cancelled' }.to_a.each_with_index
                       .sort_by { |(_id, m), index| [Time.iso8601(m['at']), index] }.reverse.map(&:first)
    end

    def chat_memories(receipts)
      receipts.map do |request_id, m|
        text = chat_memory_text(m)
        { request_id: request_id, id: m['id'], at: m['at'], conversation_id: m['conversation_id'], state: m['state'], bytes: text&.bytesize, text: text }
      end
    end

    # The text its receipt vouches for, or nil: missing, changed, or a file
    # core cannot parse or open, which must not take the whole list with it.
    def chat_memory_text(receipt)
      return nil unless File.file?(Paths.checked(root, "context/#{CHAT_SESSION}/#{receipt['id']}/#{receipt['id']}.md"))

      entry = context_manager.get_context(CHAT_SESSION, receipt['id'])
      entry.content if entry && Digest::SHA256.hexdigest(entry.content) == receipt['sha256']
    rescue StandardError
      nil
    end

    # The files of one chat summary's directory that this package's writes
    # make: the summary, or the temporary file core's writer leaves when it is
    # cut short, which holds part of the text. nil without a directory;
    # anything else in it is not ours to delete.
    def chat_files(id)
      directory = Paths.checked(root, "context/#{CHAT_SESSION}/#{id}")
      return nil unless File.exist?(directory)

      ours = File.directory?(directory) && Dir.children(directory).all? { |name| name == "#{id}.md" || name.match?(/\A#{id}\.md\.tmp\.\d+\.\h{8}\z/) }
      raise Error, 'Unexpected partial memory directory; manual recovery required' unless ours

      Dir.children(directory).sort.map do |name|
        path = Paths.checked(root, "context/#{CHAT_SESSION}/#{id}/#{name}")
        Paths.regular_file!(path)
        path
      end
    end

    # The oldest cancelled receipt goes when the receipts are full. What it
    # still guarded goes on the ledger first: its request is not replayed, and
    # its text earns nothing. Changes state; the caller saves it.
    def drop_oldest_cancelled!(state)
      request_id, receipt = state['memories'].select { |_id, m| m['state'] == 'cancelled' }.min_by { |_id, m| Time.iso8601(m['at']) }
      raise Error, 'Chat memory limit reached' unless receipt

      unless dropped_chat_receipts(state).any? { |r| r['request_id'] == request_id }
        Records.append!(chain, [{ 'type' => 'kairomone_chat_dropped', 'request_id' => request_id, 'sha256' => receipt['sha256'],
                                  'xp_excluded' => !receipt['preexisting_content'] }], -> { chain })
      end
      state['memories'].delete(request_id)
    end

    # Receipts go only from a full state, which each drop fills again, so the
    # ledger is read only then.
    def dropped_chat_receipts(state)
      state['memories'].length < CHAT_RECEIPTS_MAX ? [] : Records.of_type(chain, 'kairomone_chat_dropped')
    end

    def companion_reference(entry, source)
      { id: entry.name, layer: entry.layer, version: entry.frontmatter['version'] || '1.0.0',
        sha256: Digest::SHA256.hexdigest(entry.content), title: entry.description.to_s,
        content: entry.content, source: source }
    end

    def companion_public(state)
      view = profile # read once: a schema-1 view is the 0.6 name still in force
      state['settings'].merge('memory_enabled' => state['settings']['memory_enabled'] && !memory_revoked?, 'memory_revoked' => memory_revoked?, 'dot_id' => view['dot_id'], 'revision' => state['revision'],
        'memory_count' => state['memories'].count { |_k, v| v['state'] == 'completed' },
        # A Kairomone made by 0.8 is called by its profile's name.
        'display_name' => view['schema_version'] == 1 ? state['settings']['display_name'] : view['name'],
        'direction_applies' => 'next newly prepared cycle; existing claims keep their captured context',
        # The lean is shown wherever the direction is (0.9 N1); its words are
        # the owner's, quoted, and material for conversation, not instructions.
        'lean' => lean_view)
    end

    def companion_text!(value, field, max, empty: false)
      return '' if empty && value == ''
      text = text!(value, field, max).strip
      # Conservative guard, not a promise of complete secret detection.
      raise Error, 'Potential credential detected; remove it before saving' if text.match?(ComposedText::CREDENTIAL)
      text
    end

    def validate_direction!(value)
      raise Error, 'direction must contain preset and text only' unless value.is_a?(Hash) && value.keys.sort == %w[preset text]
      raise Error, 'Unknown direction preset' unless DIRECTION_PRESETS.include?(value['preset'])
      { 'preset' => value['preset'], 'text' => companion_text!(value['text'], 'direction text', 1000, empty: true) }
    end

    def companion_state
      path = Paths.checked(root, COMPANION_PATH)
      return { 'schema_version' => 1, 'revision' => 0,
               'settings' => { 'display_name' => profile['display_name'], 'memory_enabled' => false,
                               'direction' => { 'preset' => 'balanced', 'text' => '' }, 'personality' => '' },
               'history' => [], 'memories' => {} } unless File.exist?(path)
      value = JSON.parse(Paths.read(root, COMPANION_PATH))
      validate_companion_state!(value)
      value
    rescue JSON::ParserError
      raise Error, 'Invalid companion state JSON'
    end

    def validate_companion_state!(value)
      raise Error, 'Invalid companion state' unless value.is_a?(Hash) && value.keys.sort == %w[history memories revision schema_version settings] && value['schema_version'] == 1 && value['revision'].is_a?(Integer) && value['revision'].between?(0, 200)
      settings = value['settings']
      raise Error, 'Invalid companion settings' unless settings.is_a?(Hash) && settings.keys.sort == %w[direction display_name memory_enabled personality] && [true, false].include?(settings['memory_enabled'])
      companion_text!(settings['display_name'], 'display_name', 256)
      companion_text!(settings['personality'], 'personality', 2000, empty: true)
      validate_direction!(settings['direction'])
      history = value['history']
      raise Error, 'Invalid companion history' unless history.is_a?(Array) && history.length == value['revision'] && history.map { |h| h['revision'] } == (1..value['revision']).to_a
      history.each do |h|
        raise Error, 'Invalid settings receipt' unless h.is_a?(Hash) && h.keys.sort == %w[at request_hash request_id revision settings] && h['request_hash'].to_s.match?(/\A[0-9a-f]{64}\z/)
        Paths.id!(h['request_id']); Time.iso8601(h['at'])
      end
      raise Error, 'Duplicate settings request' unless history.map { |h| h['request_id'] }.uniq.length == history.length
      raise Error, 'Settings history mismatch' unless history.empty? || history.last['settings'] == settings
      memories = value['memories']
      raise Error, 'Invalid memory receipts' unless memories.is_a?(Hash) && memories.length <= CHAT_RECEIPTS_MAX
      memories.each do |request_id, m|
        Paths.id!(request_id)
        raise Error, 'Invalid memory receipt' unless m.is_a?(Hash) && m.keys.sort == %w[at consent_revision conversation_id id message_ids preexisting_content request_hash sha256 state] && %w[reserved completed cancelled].include?(m['state']) && [true, false].include?(m['preexisting_content']) && m['id'] == 'chat_' + Digest::SHA256.hexdigest(request_id)[0, 40]
        %w[sha256 request_hash].each { |k| raise Error, 'Invalid memory digest' unless m[k].to_s.match?(/\A[0-9a-f]{64}\z/) }
        Paths.id!(m['conversation_id']); Time.iso8601(m['at'])
        raise Error, 'Invalid memory consent' unless m['consent_revision'].is_a?(Integer) && m['consent_revision'].between?(1, value['revision']) && history[m['consent_revision'] - 1]['settings']['memory_enabled'] == true
        raise Error, 'Invalid message references' unless m['message_ids'].is_a?(Array) && m['message_ids'].length.between?(1, 40) && m['message_ids'].uniq == m['message_ids']
        m['message_ids'].each { |id| Paths.id!(id) }
        expected = Digest::SHA256.hexdigest(JSON.generate([m['conversation_id'], m['message_ids'], m['consent_revision'], m['sha256']]))
        raise Error, 'Memory receipt digest mismatch' unless m['request_hash'] == expected
      end
      true
    rescue ArgumentError, TypeError, NoMethodError
      raise Error, 'Malformed companion state'
    end

    def verified_chat_entries(state = companion_state)
      ids = entry_ids("context/#{CHAT_SESSION}", optional: true)
      receipts = state['memories'].values.to_h { |m| [m['id'], m] }
      raise Error, 'Chat summary has no provenance receipt' unless (ids - receipts.keys).empty?
      raise Error, 'Completed chat summary is missing' unless (receipts.values.select { |m| m['state'] == 'completed' }.map { |m| m['id'] } - ids).empty?
      ids.filter_map do |id|
        entry = context_manager.get_context(CHAT_SESSION, id)
        m = receipts.fetch(id)
        raise Error, 'Cancelled summary unexpectedly exists' if m['state'] == 'cancelled'
        raise Error, 'Chat summary provenance mismatch' unless entry && entry.name == id && entry.layer == 'L2' && Digest::SHA256.hexdigest(entry.content) == m['sha256']
        entry if m['state'] == 'completed'
      end
    end

    def save_companion(value)
      validate_companion_state!(value)
      bytes = JSON.pretty_generate(value) + "\n"
      raise Error, 'Companion state exceeds 1 MiB; no changes saved' if bytes.bytesize > 1_048_576
      Paths.write(root, COMPANION_PATH, bytes, replace: true)
    end
  end
end
