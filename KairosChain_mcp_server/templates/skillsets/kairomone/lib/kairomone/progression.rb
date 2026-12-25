# frozen_string_literal: true

module Kairomone
  # No mutable XP counter: progress is derived from current canonical content,
  # each entry at the points its ledger record holds, and from the ledger's
  # records of kept conversation summaries. IDs, titles, timestamps and retries
  # cannot manufacture additional XP.
  module Progression
    LEVEL_CAP = 999
    XP_PER_LEVEL = 20
    # What a factor of 1 gives (novelty.rb), and what an entry counts whose
    # record holds no points: one written before points were recorded, by an
    # older Kairomone, or received in a hand-over. So these are no numbers to
    # tune: a change would move living levels.
    L1_XP = 50
    L2_XP = 10
    FLAT = { 'L1' => L1_XP, 'L2' => L2_XP }.freeze
    SHA = /\A[0-9a-f]{64}\z/

    def self.fingerprint(content)
      Digest::SHA256.hexdigest(content.to_s.gsub("\r\n", "\n").strip)
    end

    # points: { identity => what it counts }, FLAT where absent; chat: the
    # points of kept conversation summaries.
    def self.calculate(l1_fingerprints:, l2_fingerprints:, points: {}, chat: 0)
      l1 = l1_fingerprints.uniq
      l2 = l2_fingerprints.uniq - l1
      xp = l1.sum { |i| points.fetch(i, L1_XP) } + l2.sum { |i| points.fetch(i, L2_XP) } + chat
      level = [1 + xp / XP_PER_LEVEL, LEVEL_CAP].min
      capped = level == LEVEL_CAP
      { level: level, level_cap: LEVEL_CAP, total_xp: xp, stage: Vocabulary.stage(level),
        xp_into_level: capped ? 0 : xp % XP_PER_LEVEL,
        xp_for_next_level: capped ? nil : XP_PER_LEVEL,
        xp_to_next_level: capped ? 0 : XP_PER_LEVEL - xp % XP_PER_LEVEL,
        # How far into the level, 0 to 100: all the page's bar is given.
        level_progress: capped ? 100 : xp % XP_PER_LEVEL * 100 / XP_PER_LEVEL,
        unique_l1: l1.length, unique_l2: l2.length,
        rules: { l1_xp: L1_XP, l2_xp: L2_XP, xp_per_level: XP_PER_LEVEL,
                 basis: 'Unique XP identities of present content, each at the points decided when it was written: new content most, familiar content less, nearly the same content nothing; l1_xp and l2_xp are what an entry without recorded points counts. Verified L1 supersedes identical L2. Inherited or received not-counted entries and the text of a new chat summary count nowhere; keeping a summary earns a few points of its own, at most once a day. No rewards for retries, titles, IDs or timestamps.' } }
    end

    # One entry of a kairomone_xp record (design v0.6 M5).
    def self.valid_xp_entry?(entry)
      entry.is_a?(Hash) && %w[L1 L2].include?(entry['layer']) && Paths::ID.match?(entry['id'].to_s) &&
        SHA.match?(entry['identity'].to_s) && SHA.match?(entry['content_sha256'].to_s) &&
        [true, false].include?(entry['counted']) && entry['holds'].is_a?(Array) && entry['holds'].all? { |h| SHA.match?(h.to_s) }
    end
  end

  # XP identity (design v0.6 Inv 3, M5). Each entry has one XP identity, fixed
  # when it is first written and recorded on the ledger with the entry's
  # content hash; a record counts only while the present entry matches that
  # hash, and the latest matching record is the one in force. An entry with no
  # matching record takes its identity by the 0.6 rule, and the next write
  # records the result. XP is computed from the set of present entries, not
  # from history, with one exception: the points for keeping a conversation
  # summary stand on the ledger alone, so deleting the summary takes nothing
  # away. An entry's points are part of its identity record: decided once,
  # before the write (Novelty), and never computed again.
  class Instance
    def progression_status(ledger = nil)
      ensure_initialized!
      ledger ||= chain
      basis = xp_basis(ledger)
      l1 = basis.select { |b| b['layer'] == 'L1' && b['recorded'] && b['counted'] }.map { |b| b['identity'] }
      l2 = basis.select { |b| b['layer'] == 'L2' && b['counted'] }.map { |b| b['identity'] }
      # An identity an inherited or received not-counted entry holds — its own
      # and those of the sources it keeps excluded — counts nowhere, for as
      # long as that entry is present; so does a chat summary's new content.
      excluded = basis.reject { |b| b['counted'] }.flat_map { |b| [b['identity'], *b['holds']] } | chat_xp_excluded_fingerprints
      Progression.calculate(l1_fingerprints: l1 - excluded, l2_fingerprints: l2 - excluded, points: points_by_identity(basis), chat: chat_points(ledger))
    end

    # Every present L1 and L2 entry with the identity in force for it:
    # [{ 'id', 'layer', 'identity', 'content_sha256', 'counted', 'holds',
    #    'points' (as recorded, or nil), 'recorded' (L1),
    #    'source' => 'record' | '0.6 rule' }].
    def xp_basis(ledger = chain)
      records = identity_records(ledger)
      l1 = knowledge_entries(ledger)
      l2 = observation_entries
      legacy = nil
      rule06 = -> { legacy ||= legacy_identities(l1, l2) }
      out = l1.map { |e| basis_entry('L1', e['id'], e['hash'], records, rule06).merge('recorded' => e['recorded']) }
      out + l2.map { |e| basis_entry('L2', e['id'], e['hash'], records, rule06) }
    end

    private

    # Identity records by entry, in ledger order: kairomone_xp entries and the
    # two entries each kairomone_growth_completed intent names.
    def identity_records(ledger)
      out = Hash.new { |h, k| h[k] = [] }
      Records.each(ledger) do |record, _index|
        case record['type']
        when 'kairomone_xp'
          Array(record['entries']).each do |entry|
            out[[entry['layer'], entry['id']]] << entry if Progression.valid_xp_entry?(entry)
          end
        when 'kairomone_growth_completed'
          next unless growth_intent?(record)

          out[['L1', record['l1_id']]] << { 'identity' => record['l1_identity'], 'content_sha256' => record['l1_sha256'], 'counted' => true, 'holds' => [],
                                             'points' => record['l1_points'] }
          out[['L2', record['l2_id']]] << { 'identity' => record['l2_identity'], 'content_sha256' => record['l2_sha256'], 'counted' => true, 'holds' => [],
                                             'points' => record['l2_points'] }
        end
      end
      out
    end

    def growth_intent?(record)
      %w[l1_id l2_id].all? { |k| Paths::ID.match?(record[k].to_s) } &&
        %w[l1_identity l2_identity l1_sha256 l2_sha256 evidence_sha256].all? { |k| Progression::SHA.match?(record[k].to_s) }
    end

    def basis_entry(layer, id, hash, records, rule06)
      # A diary entry earns nothing whatever its file holds now. Its record is
      # taken before the hash is compared: by the rule below, bytes edited by
      # hand would match no record and count, and the next write would record
      # them as counted.
      diary = layer == 'L2' && records[[layer, id]].reverse.find { |r| r['entry_kind'] == Diary::KIND }
      if diary
        return { 'id' => id, 'layer' => layer, 'identity' => diary['identity'], 'content_sha256' => hash,
                 'counted' => false, 'holds' => [], 'source' => 'record' }
      end

      found = records[[layer, id]].reverse.find { |r| r['content_sha256'] == hash }
      if found
        { 'id' => id, 'layer' => layer, 'identity' => found['identity'], 'content_sha256' => hash,
          'counted' => found['counted'], 'holds' => found['holds'], 'points' => found['points'], 'source' => 'record' }
      else
        { 'id' => id, 'layer' => layer, 'identity' => rule06.call.fetch([layer, id]), 'content_sha256' => hash,
          'counted' => true, 'holds' => [], 'source' => '0.6 rule' }
          .merge(kept_points(layer, records[[layer, id]]))
      end
    end

    # An entry whose file was saved again by hand matches no record any more.
    # It keeps the most any record of it holds, so that one added newline
    # moves no level; with none recorded it counts FLAT, as in 0.10.0. (Edited
    # knowledge counts for nothing there and here: the ledger names its bytes.)
    def kept_points(layer, entries)
      held = entries.filter_map { |r| Novelty.recorded(layer, r['points']) }.max
      held ? { 'points' => held } : {}
    end

    # The 0.6 rule: the fingerprint of the entry's content, except that a
    # growth pair the 0.6 growth state lists as completed takes its
    # normalised content (0.6 progression_content), as 0.6 counted it.
    def legacy_identities(l1, l2)
      l1_content = l1.to_h { |e| [e['id'], knowledge_provider.get(e['id']).content] }
      l2_content = l2.to_h { |e| [e['id'], context_manager.get_context(L2_SESSION, e['id']).content] }
      out = {}
      l1_content.each { |id, body| out[['L1', id]] = Progression.fingerprint(body) }
      l2_content.each { |id, body| out[['L2', id]] = Progression.fingerprint(body) }
      recorded = l1.select { |e| e['recorded'] }.map { |e| e['id'] }
      (recorded & l2_content.keys).each do |id|
        normalized = autonomy.legacy_progression_content(id: id, l1_body: l1_content[id], l2_body: l2_content[id])
        next unless normalized

        out[['L1', id]] = Progression.fingerprint(normalized[:l1])
        out[['L2', id]] = Progression.fingerprint(normalized[:l2])
      end
      out
    end

    def xp_entry(layer, id, identity, raw, counted: true, holds: [])
      { 'id' => id, 'layer' => layer, 'identity' => identity, 'content_sha256' => Digest::SHA256.hexdigest(raw),
        'counted' => counted, 'holds' => holds }
    end

    # An identity counts once, at the most any present counted entry holds for
    # it, so a further entry never lowers the total.
    def points_by_identity(basis)
      basis.select { |b| b['counted'] && (b['layer'] == 'L2' || b['recorded']) }.each_with_object({}) do |b, best|
        worth = Novelty.recorded(b['layer'], b['points']) || Progression::FLAT.fetch(b['layer'])
        best[b['identity']] = [best.fetch(b['identity'], 0), worth].max
      end
    end

    # The entry about to be written with the points its text earns, and the
    # class they come from for whoever audits the ledger.
    def scored(entry, text)
      klass = novelty_of(entry['layer'], entry['identity'], text)
      entry.merge('points' => Novelty.points(entry['layer'], klass), 'novelty' => klass)
    end

    # Knowledge is measured against knowledge alone. A note or a conversation
    # that came first never takes the points from the knowledge made of it,
    # reworded or not; nearly the same knowledge again earns nothing. A note is
    # measured against everything held. Provisional. Called with the instance
    # lock held.
    def novelty_of(layer, identity, text, urls: [])
      ledger = chain
      holding = xp_basis(ledger).select { |b| b['identity'] == identity }
      return 'near' if holding.any? { |b| !b['counted'] || (b['layer'] == 'L1' ? b['recorded'] : layer == 'L2') }

      Novelty.judge(text: text, held: held_texts(layer, ledger), urls: urls, known_urls: urls.empty? ? [] : known_sources(ledger))
    end

    # Knowledge the ledger does not record (a write cut short) earns nothing,
    # so nothing is measured against it. Nor against a diary entry: it earned
    # nothing, and it only retells what is held already.
    def held_texts(layer, ledger)
      knowledge = knowledge_entries(ledger).select { |e| e['recorded'] }.map { |e| knowledge_provider.get(e['id']).content }
      return knowledge if layer == 'L1'

      kinds = l2_kinds(ledger)
      notes = observation_entries.reject { |e| kinds[e['id']] == Diary::KIND }
      knowledge + notes.map { |e| context_manager.get_context(L2_SESSION, e['id']).content } + kept_summaries
    end

    # A damaged chat store stops chat, never a note: it is left out here.
    def kept_summaries
      verified_chat_entries.map(&:content)
    rescue StandardError
      []
    end

    # The sources of every cycle whose knowledge is held (own growth), never
    # those of a text that only looks like a cycle's evidence.
    def known_sources(ledger)
      own_growth(ledger)[:cycles].each_with_object(Set.new) do |cycle, known|
        Array(own_growth_evidence(cycle)&.fetch('sources', nil)).each do |source|
          known << Novelty.url_key(source['url']) if source.is_a?(Hash) && source['url'].is_a?(String)
        end
      end
    end

    # Points for keeping a conversation summary: { 'type', 'memory' (the
    # entry's ID), 'day' (the owner's date), 'points' }. No text and no hash
    # of it. One a day and one a summary count, whatever the ledger holds.
    def chat_point_records(ledger)
      Records.of_type(ledger, 'kairomone_chat_points').select do |r|
        r['memory'].to_s.match?(/\Achat_[0-9a-f]{40}\z/) && r['day'].to_s.match?(/\A\d{4}-\d\d-\d\d\z/) && Novelty.recorded('chat', r['points'])
      end.uniq { |r| r['memory'] }.uniq { |r| r['day'] }
    end

    def chat_points(ledger) = chat_point_records(ledger).sum { |r| r['points'] }

    # What the ledger holds for this summary: 0 for none, nil for unread.
    def chat_points_for(memory)
      ledger = chain
      return nil unless %i[absent readable].include?(ledger.load_state)

      chat_point_records(ledger).find { |r| r['memory'] == memory }&.fetch('points') || 0
    rescue StandardError
      nil
    end

    # Called once the summary is saved. A summary nearly the same as one
    # already kept earns nothing and leaves the day open; so does the text of
    # one that was deleted, which only its receipt's hash still tells. The memory stands
    # whatever happens here, so nothing that fails here is a failure to save:
    # at most the day's points are lost.
    def award_chat_points!(memory, content)
      return if Novelty::CHAT_POINTS.zero?

      ensure_writable!('L2') # a recovery comes here too, and works while the host locks L2
      ledger = chain
      day = chat_day
      return if chat_point_records(ledger).any? { |r| r['day'] == day || r['memory'] == memory }

      sha = Digest::SHA256.hexdigest(content)
      receipts = companion_state['memories'].values.reject { |m| m['id'] == memory } + Records.of_type(ledger, 'kairomone_chat_dropped')
      return if receipts.any? { |r| r['sha256'] == sha }

      others = verified_chat_entries.reject { |e| e.name == memory }.map(&:content)
      return if Novelty.judge(text: content, held: others) == 'near'

      Records.append!(ledger, [{ 'type' => 'kairomone_chat_points', 'memory' => memory, 'day' => day, 'points' => Novelty::CHAT_POINTS }], -> { chain })
    rescue StandardError
      nil
    end

    def chat_day = Time.now.strftime('%Y-%m-%d')

    # Appends one kairomone_xp record: the entries about to be written, after
    # the present entries that have no matching record yet (their 0.6-rule
    # identities, so the migration happens at the next write). Called with the
    # instance lock held, once the write's own checks have passed and
    # immediately before the write. `also` names entries written under another
    # identity record in the same block (a growth intent), which are not
    # backfilled.
    def record_identities!(entries, ledger = chain, also: [], with: [])
      writing = (entries.map { |e| [e['layer'], e['id']] } + also)
      backfill = xp_basis(ledger).select { |b| b['source'] == '0.6 rule' && !writing.include?([b['layer'], b['id']]) }
                                 .map { |b| b.slice('id', 'layer', 'identity', 'content_sha256', 'counted', 'holds', 'points') }
      all = backfill + entries
      raise Error, 'Invalid XP identity record' unless all.all? { |e| Progression.valid_xp_entry?(e) }

      records = all.empty? ? [] : [{ 'type' => 'kairomone_xp', 'entries' => all }]
      Records.append!(ledger, records + with, -> { chain })
    end
  end
end
