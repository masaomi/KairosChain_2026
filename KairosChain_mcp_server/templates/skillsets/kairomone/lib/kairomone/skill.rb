# frozen_string_literal: true

module Kairomone
  # Skills (design 0.9 Inv 4, Inv 5, N2): content-addressed pieces
  # skills/<sha256>.json, each derived from one own growth entry
  # (Instance#own_growth) — an L1 or an L2 — and naming it, its layer and its
  # hash. A skill holds learning methods (IDs from templates/methods.json)
  # and subject IDs; it changes how an individual learns, never what it may
  # do. It waits as a proposal and is in force only after the owner accepts
  # it; the owner retires it at any time, and a skill's latest record
  # decides, so a retired one can be accepted again. In force: accepted and
  # not retired, its file present and of the right shape, its source still an
  # own growth entry with that hash. How many may be accepted at once grows
  # with the stage (CAPS); the limit is asked only when a skill is accepted,
  # so none in force is ever dropped by it. Beside the drafts the owner asks
  # for, a Kairomone drafts one by itself when a learning run ends
  # (propose_skill unasked: true): it waits like any other, and a newer one
  # takes the place of the one before it. Exchange and fusion leave skills
  # out this round.
  module Skill
    FIELDS = %w[name description source methods focus].freeze
    LAYERS = %w[L1 L2].freeze
    METHODS_MAX = 4
    FOCUS_MAX = 4
    # Provisional numbers (2026-12-24): the owner asked for a limit that grows
    # with the level and differs between a free and a paid row, and left the
    # numbers to be thought out. This table is the one place they stand.
    CAPS = {
      'egg' => { 'free' => 1, 'paid' => 2 },
      'hatchling' => { 'free' => 2, 'paid' => 4 },
      'young' => { 'free' => 3, 'paid' => 8 },
      'adult' => { 'free' => 5, 'paid' => 12 },
      'legend' => { 'free' => 8, 'paid' => 16 }
    }.freeze
    # What a reader takes in at most, whatever the stage and the row: the
    # largest limit, so that a skill accepted under a larger one stays.
    IN_FORCE_MAX = CAPS.values.flat_map(&:values).max

    module_function

    # The row of CAPS in use: a host that serves a free plan starts its
    # KairosChain server and console with KAIROMONE_SKILL_ROW=free; nothing
    # in this package sets it, and without it (or with any other word) the
    # paid row holds.
    def row = ENV['KAIROMONE_SKILL_ROW'] == 'free' ? 'free' : 'paid'

    # How many skills may be accepted at once at this level.
    def cap(level) = CAPS.fetch(Vocabulary.stage(level)['id']).fetch(row)

    # Whether the stage after this level's one has room for more.
    def cap_grows?(level)
      after = Vocabulary::STAGES[Vocabulary.stage_rank(Vocabulary.stage(level)['id']) + 1]
      !after.nil? && cap(after['from']) > cap(level)
    end

    # A piece from what the composer drafted: methods and focus from the
    # shipped vocabularies now; name and description are display text.
    def build(fields)
      raise Error, 'A skill is an object' unless fields.is_a?(Hash)

      f = fields.transform_keys(&:to_s)
      unknown = f.keys - FIELDS
      raise Error, "Unexpected skill fields: #{unknown.join(', ')}" unless unknown.empty?

      source = f['source'].is_a?(Hash) ? f['source'].transform_keys(&:to_s) : nil
      unless source && source?(source)
        raise Error, 'source is {entry_id, layer, sha256}: one own growth entry of this Kairomone (L1 or L2) and the sha256 it holds now ' \
                     '(kairomone_skill material); layer may be left out when the hash tells it'
      end

      methods = f['methods']
      raise Error, "methods is a list of 1–#{METHODS_MAX} method IDs (kairomone_skill material)" unless methods.is_a?(Array) && methods.length.between?(1, METHODS_MAX)

      methods = methods.map { |id| Vocabulary.learning_method_id(id) or raise Error, "method #{id.to_s[0, 40].inspect} is not in the method vocabulary" }
      raise Error, 'methods repeat a method' unless methods.uniq.length == methods.length

      focus = f.fetch('focus', [])
      raise Error, "focus is a list of at most #{FOCUS_MAX} subject IDs" unless focus.is_a?(Array) && focus.length <= FOCUS_MAX

      focus = focus.map { |id| Vocabulary.subject_id(id) or raise Error, "focus #{id.to_s[0, 40].inspect} is not in the subject vocabulary" }
      raise Error, 'focus repeats a subject' unless focus.uniq.length == focus.length

      { 'schema_version' => 1, 'name' => ComposedText.field!(f['name'], 'name', 80),
        'description' => ComposedText.field!(f.fetch('description', ''), 'description', 600, allow_empty: true),
        'source' => { 'entry_id' => source['entry_id'], 'layer' => source['layer'], 'sha256' => source['sha256'] }.compact,
        'methods' => methods, 'focus' => focus }
    end

    # {entry_id, layer, sha256}, or {entry_id, sha256} as a skill stored
    # before L2 sources names an L1 (and as a draft may leave the layer to
    # the hash).
    def source?(source)
      source.is_a?(Hash) && [%w[entry_id sha256], %w[entry_id layer sha256]].include?(source.keys.sort) &&
        Paths::ID.match?(source['entry_id'].to_s) && Progression::SHA.match?(source['sha256'].to_s) &&
        (!source.key?('layer') || LAYERS.include?(source['layer']))
    end

    # Shape only: a stored piece is read as it was stored; its values are
    # judged against the vocabularies when they leave.
    def shape?(piece)
      text = ->(v, max) { v.is_a?(String) && v.bytesize <= max && v.valid_encoding? && !v.match?(/[\p{Cc}\p{Cf}]/) }
      list = ->(v, max) { v.is_a?(Array) && v.length <= max && v.all? { |x| x.is_a?(String) && x.bytesize <= 64 } }
      source = piece.is_a?(Hash) ? piece['source'] : nil
      piece.is_a?(Hash) && (piece.keys - ['schema_version']).sort == FIELDS.sort && text.call(piece['name'], 80) &&
        text.call(piece['description'], 600) && list.call(piece['methods'], METHODS_MAX) && list.call(piece['focus'], FOCUS_MAX) &&
        source?(source)
    end

    def texts(piece) = [piece['name'], piece['description']]
  end

  class Instance
    # What the composer drafts a skill from: the method vocabulary and this
    # individual's own growth entries, newest first — each cycle's L1 (read
    # it in full with kairomone_knowledge get), then its L2 while that is its
    # own, with the finding its evidence holds. Each entry says whether a
    # skill uses it already, and unasked says whether this Kairomone may now
    # draft one by itself and why not (derived; nothing is stored).
    def skill_material(limit: 50)
      ensure_initialized!
      ledger = chain
      growth = own_growth(ledger)
      titles = knowledge_entries(ledger).to_h { |e| [e['id'], e['title']] }
      l2_titles = nil
      own = growth[:cycles].reverse.flat_map do |c|
        subjects = Vocabulary.subject_names(c['subjects'])
        items = [{ 'entry_id' => c['l1_id'], 'layer' => 'L1', 'sha256' => c['l1_sha256'], 'title' => titles[c['l1_id']], 'subjects' => subjects }]
        next items unless c['l2_own']

        l2_titles ||= observation_entries.to_h { |e| [e['id'], e['title']] }
        finding = own_growth_evidence(c)&.dig('finding')
        items << { 'entry_id' => c['l2_id'], 'layer' => 'L2', 'sha256' => c['l2_sha256'], 'title' => l2_titles[c['l2_id']],
                   'finding' => finding.is_a?(String) ? finding : nil, 'subjects' => subjects }.compact
      end
      waiting = waiting_skill_proposals(ledger)
      used = skill_sources(ledger, waiting.reject { |_sha, doc| Instance.unasked_skill?(doc) })
      own = own.map { |e| e.merge('used_by_a_skill' => used.include?(e.values_at('entry_id', 'layer', 'sha256'))) }
      free = own.find { |e| !e['used_by_a_skill'] }
      listed = own.first(limit)
      listed << free if free && !listed.include?(free) # older than the rest, and the one a skill may still come from
      room = skill_room(ledger, growth)
      why = if room[:cap].nil? then 'the ledger cannot be read'
            elsif room[:accepted] >= room[:cap] then 'no place is free'
            elsif waiting.any? { |_sha, doc| Instance.unasked_skill?(doc) && own_growth_source(doc['piece']['source'], growth) }
              'one it proposed by itself still waits for the owner'
            elsif free.nil? then 'no own growth entry is without a skill'
            end
      { success: true, kairomone: address, methods: Vocabulary.learning_methods.map { |id, names| { 'id' => id }.merge(names) },
        own_growth_entries: listed, own_growth_total: own.length, **room,
        unasked: { 'due' => why.nil?, 'why_not' => why }, unknown: growth[:unknown],
        note: 'Draft a skill from one own growth entry, L1 or L2: name (at most 80 bytes), description (at most 600), 1–4 methods ' \
              'from this list, up to 4 subject IDs (kairomone_profession subjects), and source {entry_id, layer, sha256} as listed ' \
              'here. Show a draft the owner asked for in full. When a learning run has ended and unasked.due is true, draft one from an ' \
              'entry no skill uses, propose it with unasked: true without being asked, and tell the owner in a line. Either takes ' \
              'effect only when they accept it.' }
    end

    # Stores what the composer drafted as a proposal; nothing takes effect.
    # unasked: this Kairomone drafted it by itself. Only then does it need a
    # free place and an entry no skill uses (the owner may ask for any draft),
    # and it names the unasked ones that wait, whose place it takes; a draft
    # the owner asked for is never replaced.
    def propose_skill(skill:, unasked: false)
      raise Error, 'unasked must be true or false' unless [true, false].include?(unasked)

      piece = Skill.build(skill)
      ComposedText.guard!(Skill.texts(piece)) # proposals stay on disk and travel in backups
      with_lock do
        ensure_writable!('L2')
        ledger = chain
        growth = own_growth(ledger)
        # The piece records the layer its source is: the one given, or the
        # one whose own entry holds that hash.
        layer = piece['source']['layer'] || Skill::LAYERS.find { |l| own_growth_source(piece['source'].merge('layer' => l), growth) }
        piece['source'] = { 'entry_id' => piece['source']['entry_id'], 'layer' => layer || 'L1', 'sha256' => piece['source']['sha256'] }
        source_own!(piece, growth)
        doc = { 'kind' => 'skill', 'piece' => piece, 'proposed_at' => Time.now.utc.iso8601 }
        if unasked
          own, asked = waiting_skill_proposals(ledger).partition { |_sha, d| Instance.unasked_skill?(d) }
          room = skill_room(ledger, growth)
          raise Error, 'A skill proposed unasked needs a free place, and none is free now' if room[:accepted] >= room[:cap]

          if skill_sources(ledger, asked).include?(piece['source'].values_at('entry_id', 'layer', 'sha256'))
            raise Error, 'A skill proposed unasked comes from an entry no skill uses yet (kairomone_skill material)'
          end
          doc.merge!('proposed_by' => 'companion', 'replaces' => own.map(&:first).sort)
        end
        sha = write_piece('proposals', doc)
        { success: true, proposal: sha, piece: piece, kairomone: address,
          note: "#{unasked ? 'Tell the owner in a line that you propose this skill and what it would change' : 'Show the owner this skill in full'}. " \
                'It takes effect only when they accept it (kairomone_skill accept).' }
      end
    end

    # Whether a skill proposal is one this Kairomone made by itself.
    def self.unasked_skill?(doc) = doc['kind'] == 'skill' && doc['proposed_by'] == 'companion'

    # What the limit is about: how many may be accepted at once at the level
    # reached, how many are, how many of those are in force, and whether the
    # next stage has room for more (never which level that is). A ledger that
    # cannot be read tells none of it, so all four are nil then, never zero.
    def skill_room(ledger = chain, growth = own_growth(ledger), level: progression_status(ledger)[:level])
      unless %i[readable absent].include?(ledger.load_state)
        return { cap: nil, accepted: nil, in_force: nil, more_next_stage: nil }
      end

      { cap: Skill.cap(level), accepted: skill_states(ledger).count { |_sha, s| s[:accepted] },
        in_force: skills_in_force(ledger, growth).length, more_next_stage: Skill.cap_grows?(level) }
    end

    # The owner accepts a proposed skill: judged again by the rules current
    # now, its source still an own growth entry, a place free at the stage
    # reached (this is the one act the limit stops); the piece is written,
    # then kairomone_skill is appended. Accepting it while it is accepted
    # changes nothing. One that holds more than the limit (made when it was
    # eight at every stage) has to retire several before one fits, so the
    # refusal says how many. As with a drawing, a replaced draft is not refused
    # here: the companion's rules keep it to items that still wait.
    def accept_skill(proposal:)
      raise Error, 'proposal must be a proposal sha256' unless Progression::SHA.match?(proposal.to_s)

      with_lock do
        ensure_writable!('L2')
        ledger = chain
        doc = read_proposal(proposal) or raise Error, 'No such proposal'
        raise Error, 'This proposal is not a skill' unless doc['kind'] == 'skill'

        piece = doc['piece']
        raise Error, 'The proposed skill no longer reads as a skill' unless Skill.shape?(piece)

        Skill.build(piece.slice(*Skill::FIELDS)) # the vocabularies as they are now
        ComposedText.guard!(Skill.texts(piece))
        sha = Digest::SHA256.hexdigest(JSON.pretty_generate(piece) + "\n")
        states = skill_states(ledger)
        if states.dig(sha, :accepted)
          next { success: true, accepted: true, preserved: true, sha256: sha, skills: skill_list[:skills], kairomone: address }
        end

        source_own!(piece, own_growth(ledger))
        accepted = states.count { |_sha, s| s[:accepted] }
        cap = Skill.cap(progression_status(ledger)[:level])
        if accepted >= cap
          raise Error, "At most #{cap} skills are accepted at once at this stage; #{accepted} are accepted, so retire #{accepted - cap + 1} first " \
                       '(kairomone_skill retire); a retired one needs a free place to come back'
        end

        raise Error, 'The skill could not be stored as proposed' unless write_piece('skills', piece) == sha

        Records.append!(ledger, [{ 'type' => 'kairomone_skill', 'sha256' => sha, 'proposal_sha256' => proposal, 'source' => piece['source'] }], -> { chain })
        { success: true, accepted: true, sha256: sha, skills: skill_list[:skills], kairomone: address }
      end
    end

    # The owner retires a skill at any time; it stays readable and can be
    # accepted again while a place is free.
    def retire_skill(sha256:)
      raise Error, 'sha256 must be a skill sha256' unless Progression::SHA.match?(sha256.to_s)

      with_lock do
        ensure_writable!('L2')
        ledger = chain
        state = skill_states(ledger)[sha256] or raise Error, 'No skill with this sha256 was accepted here'
        next { success: true, retired: true, preserved: true, sha256: sha256, skills: skill_list[:skills], kairomone: address } unless state[:accepted]

        Records.append!(ledger, [{ 'type' => 'kairomone_skill_retired', 'sha256' => sha256 }], -> { chain })
        { success: true, retired: true, sha256: sha256, skills: skill_list[:skills], kairomone: address }
      end
    end

    # Every skill ever accepted, oldest first, with whether it is in force
    # and why not; and the skill proposals that wait.
    def skill_list
      ensure_initialized!
      ledger = chain
      growth = own_growth(ledger)
      in_force = skills_in_force(ledger, growth).map { |s| s[:sha256] }
      skills = skill_states(ledger).map do |sha, state|
        piece = skill_piece(sha)
        reason = if !state[:accepted] then 'retired'
                 elsif piece.nil? then 'its file is absent or does not read as a skill'
                 elsif !own_growth_source(piece['source'], growth) then 'its source is no longer an own growth entry with that hash'
                 elsif !in_force.include?(sha) then "more than #{Skill::IN_FORCE_MAX} are accepted"
                 end
        skill_view(sha, piece).merge('state' => reason ? (state[:accepted] ? 'out_of_force' : 'retired') : 'in_force', 'reason' => reason)
      end
      waiting = waiting_skill_proposals(ledger).map do |sha, doc|
        skill_view(nil, doc['piece']).merge('proposal' => sha, 'proposed_at' => doc['proposed_at'], 'unasked' => Instance.unasked_skill?(doc))
      end
      { success: true, kairomone: address, skills: skills, **skill_room(ledger, growth),
        waiting: waiting.sort_by { |w| w['proposed_at'].to_s }.reverse, unknown: growth[:unknown] }
    end

    # [{ sha256:, piece: }] of the skills in force, in the order of their
    # acceptance, at most IN_FORCE_MAX (the latest accepted).
    def skills_in_force(ledger = chain, growth = own_growth(ledger))
      skill_states(ledger).filter_map do |sha, state|
        next unless state[:accepted]

        piece = skill_piece(sha) or next
        next unless own_growth_source(piece['source'], growth)

        { sha256: sha, piece: piece, at: state[:at] }
      end.sort_by { |s| s[:at] }.last(Skill::IN_FORCE_MAX)
    end

    private

    # [[sha, doc]] of the skill proposals that wait for the owner.
    def waiting_skill_proposals(ledger)
      docs = piece_files('proposals').filter_map { |sha| (doc = read_proposal(sha)) && doc['kind'] == 'skill' ? [sha, doc] : nil }
      answered = Set.new(Records.each(ledger).filter_map { |r, _| r['proposal_sha256'] })
      accepted = Set.new(skill_states(ledger).select { |_sha, s| s[:accepted] }.keys)
      replaced = replaced_skill_proposals(docs)
      docs.reject do |sha, doc|
        answered.include?(sha) || replaced.include?(sha) || !Skill.shape?(doc['piece']) ||
          skill_answered?(doc, accepted) # the same skill, accepted by another proposal
      end
    end

    # The unasked skill proposals a later unasked one took the place of, by
    # what that one names; both readers (this file's and proposal_items) ask
    # here. The name of a proposal the owner asked for is passed over.
    def replaced_skill_proposals(docs)
      own = docs.select { |_sha, doc| Instance.unasked_skill?(doc) }
      Set.new(own.flat_map { |_sha, doc| Array(doc['replaces']) }) & own.map(&:first)
    end

    # [entry_id, layer, sha256] of every entry a skill uses: accepted ones,
    # retired ones too (the owner answered them), and the drafts given.
    def skill_sources(ledger, drafts)
      sources = Records.of_type(ledger, 'kairomone_skill').map { |r| r['source'] } + drafts.map { |_sha, doc| doc['piece']['source'] }
      Set.new(sources.select { |s| Skill.source?(s) }.map { |s| [s['entry_id'], s.fetch('layer', 'L1'), s['sha256']] })
    end

    # { sha => { accepted: true|false, at: position of its latest record } },
    # in order of first acceptance: a skill's latest record decides.
    def skill_states(ledger)
      states = {}
      Records.each(ledger).each_with_index do |(record, _block), position|
        next unless %w[kairomone_skill kairomone_skill_retired].include?(record['type']) && Progression::SHA.match?(record['sha256'].to_s)
        next if record['type'] == 'kairomone_skill_retired' && !states.key?(record['sha256'])

        states[record['sha256']] = { accepted: record['type'] == 'kairomone_skill', at: position }
      end
      states
    end

    # A skill proposal holding the very piece of a skill accepted now (by
    # another proposal of the same draft): accepting it would change nothing,
    # so it reads as answered, not as waiting. A retired one can be accepted
    # again through it, so it waits.
    def skill_answered?(doc, accepted)
      doc['kind'] == 'skill' && doc['piece'].is_a?(Hash) && accepted.include?(Digest::SHA256.hexdigest(JSON.pretty_generate(doc['piece']) + "\n"))
    end

    def skill_piece(sha)
      return nil unless Progression::SHA.match?(sha.to_s)

      relative = "skills/#{sha}.json"
      return nil unless File.file?(Paths.checked(root, relative))

      bytes = Paths.read(root, relative, limit: 65_536)
      return nil unless Digest::SHA256.hexdigest(bytes) == sha

      piece = JSON.parse(bytes) rescue nil
      Skill.shape?(piece) ? piece : nil
    end

    def skill_view(sha, piece)
      return { 'sha256' => sha, 'present' => false } unless piece

      { 'sha256' => sha, 'present' => true, 'name' => piece['name'], 'description' => piece['description'],
        'methods' => Vocabulary.learning_method_names(piece['methods']), 'focus' => Vocabulary.subject_names(piece['focus']),
        'source' => piece['source'] }.compact
    end

    def source_own!(piece, growth)
      return if own_growth_source(piece['source'], growth)

      raise Error, "The source #{piece['source']['entry_id']} (#{piece['source'].fetch('layer', 'L1')}) is not an own growth entry of this " \
                   'Kairomone holding that sha256 (kairomone_skill material)'
    end
  end
end
