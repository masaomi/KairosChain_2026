# frozen_string_literal: true

module Kairomone
  # The picture library (templates/looks): figures in layers with six faces
  # each, further looks of the shipped eggs, and items. Only an individual whose
  # birth record holds the field looks (the catalogue's version when it was
  # born) is shown them. Everyone else, a living individual, one an exchange or
  # a fusion made, one born while the library was switched off, looks as it did
  # without this file; the birth's random value alone never leads here, since
  # individuals older than the library hold one too. Which picture an
  # individual has follows from the profile in force (its kind, and the word in
  # kind_label when that names a figure) and else from its birth; which items
  # it holds and wears, from its profession. Nothing is recorded for either,
  # and neither changes anything but pictures.
  #
  # Like the starters it is package content: a path is built only from an ID of
  # the checked catalogue and a fixed role name, and every file is read and
  # checked each time it is given out. The flat image and the layers come from
  # one reading (parts), so the page and everyone else are shown the same
  # figure, or all of them the starter of the kind.
  module Looks
    DIR = File.join(Vocabulary::DIR, 'looks')
    CATALOGUE_MAX = 128 * 1024
    CATALOGUE_KEYS = %w[draw dropped eggs figures items schema_version version].freeze
    # A figure is named by its kind and a name; a further egg look by its
    # pattern and a number.
    FIGURE_ID = /\A([a-z]{1,32})_[a-z0-9_]{1,48}\z/
    ITEM_ID = /\A[a-z][a-z0-9_]{0,47}\z/
    PATTERN_ID = /\Ap[0-9]{2}\z/
    SUBJECT_ID = /\A[a-z][a-z0-9_]{0,63}\z/
    PLACES = %w[hand head neck].freeze
    FACES = %w[normal happy sleepy thinking surprised sad].freeze
    EGG_VIEWBOX = '0 0 120 140'
    # The one opening tag a library file has. Joining keeps what is inside it,
    # so a file with another one would lose something and is refused.
    ROOT = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200">'
    # Where a thing to be placed has its own middle: an item, and the shipped
    # ornaments by their slot (they were drawn in place for the starters).
    ITEM_ORIGIN = [100, 100].freeze
    WEAR_ORIGIN = { 'head' => [72, 88], 'neck' => [100, 139.6] }.freeze
    # What a figure is called ({ ja, en }) and the words that lead to it, as
    # fold leaves them. Shown as text on the page.
    NAME = ->(value) { value.is_a?(String) && value.length.between?(1, 80) && !value.match?(/[<>&"\p{Cc}\p{Cf}]/) }
    # A Japanese word counts when it ends there: カメ does not stand in
    # カメレオン, nor カモ in カモノハシ.
    WORD_END = /(?=\z|[^ぁ-ゖァ-ヶー]|の|さん|ちゃん|くん|っぽ|みたい)/
    # Said with the names of the figures, to whoever drafts a profile.
    NAMES_NOTE = 'figures lists, per kind, the figures the page can show: a kind_label that says one of these names, or the plain word for ' \
                 'it, hatches as that figure. When the owner leaves the choice to you, take the kind_label from this list and let the ' \
                 'appearance fit it. With another word the page shows a figure of the same kind, borrowed by chance, until the first ' \
                 'accepted drawing: tell the owner so together with the draft.'

    module_function

    # What a birth records: the catalogue's version, or nil while its switch
    # draw is off or the package holds no library. A catalogue that is there
    # and cannot be used stops the creation, as unusable odds do: a birth is
    # written once, so a slip in the file would otherwise leave everyone born
    # meanwhile without the library for good.
    def birth_version
      return nil unless File.exist?(File.join(DIR, 'catalogue.json'))

      catalogue = self.catalogue or raise Error, 'The list of the shipped pictures cannot be used; nothing was made'
      catalogue['draw'] ? catalogue['version'] : nil
    end

    # The catalogue, read each time and checked whole: nil when it is absent,
    # too large, not JSON, or anything in it is not of its form. Bytes already
    # checked are not checked again.
    def catalogue
      path = File.join(DIR, 'catalogue.json')
      return nil unless File.file?(path) && File.size(path) <= CATALOGUE_MAX

      text = File.read(path, encoding: 'UTF-8')
      seen = @checked
      return seen.last if seen && seen.first == text

      doc = JSON.parse(text)
      doc = nil unless catalogue_valid?(doc)
      @checked = [text, doc].freeze
      doc
    rescue JSON::ParserError, SystemCallError, IOError
      nil
    end

    def catalogue_valid?(doc)
      return false unless doc.is_a?(Hash) && doc.keys.sort == CATALOGUE_KEYS && doc['schema_version'] == 1
      return false unless doc['version'].is_a?(Integer) && doc['version'].positive? && [true, false].include?(doc['draw'])
      return false unless doc['dropped'].is_a?(Array) && doc['dropped'].all?(String) && doc.values_at('figures', 'items', 'eggs').all?(Hash)

      kinds = Vocabulary.characters.map { |k| k['kind'] }
      point = ->(value, range) { value.is_a?(Array) && value.length == 2 && value.all? { |n| [Integer, Float].include?(n.class) && range.cover?(n) } }
      since = ->(entry) { !entry.key?('since') || (entry['since'].is_a?(Integer) && entry['since'].between?(1, doc['version'])) }
      doc['figures'].all? do |id, entry|
        kinds.include?(id[FIGURE_ID, 1]) && entry.is_a?(Hash) && (entry.keys - ['since']).sort == %w[hand head name neck pivot words z] && since.call(entry) &&
          entry['name'].is_a?(Hash) && entry['name'].keys.sort == %w[en ja] && entry['name'].values.all?(&NAME) &&
          entry['words'].is_a?(Array) && !entry['words'].empty? && entry['words'].all? { |word| NAME.call(word) && fold(word) == word } &&
          %w[back front].include?(entry['z']) && point.call(entry['pivot'], 20..180) && PLACES.all? { |place| point.call(entry[place], 0..200) }
      end && doc['items'].all? do |id, entry|
        next false unless ITEM_ID.match?(id) && entry.is_a?(Hash) && since.call(entry) && PLACES.include?(entry['place'])

        if entry['place'] == 'hand'
          (entry.keys - ['since']).sort == %w[place subjects] && entry['subjects'].is_a?(Array) && entry['subjects'].all? { |s| s.is_a?(String) && SUBJECT_ID.match?(s) }
        else
          (entry.keys - ['since']).sort == %w[place stance] && Vocabulary::HABITS['stance'].include?(entry['stance'])
        end
      end && doc['eggs'].all? do |pattern, looks|
        PATTERN_ID.match?(pattern) && looks.is_a?(Array) && looks.all? do |look|
          id = look.is_a?(Hash) ? look['id'] : look
          id.is_a?(String) && id.match?(/\A#{pattern}_[0-9]{1,3}\z/) && (look.is_a?(String) || (look.keys.sort == %w[id since] && since.call(look)))
        end
      end
    end

    # The version a birth holds, or nil for one the library is not for.
    def version(birth)
      number = birth && birth['looks']
      number.is_a?(Integer) && number.positive? ? number : nil
    end

    # The member of ids this birth has, by its value: an even choice under a
    # label of its own, so that no other thing drawn from the value is bound
    # to it. Taking one ID out moves only those who had it.
    def pick(birth, what, ids) = ids.min_by { |id| Digest::SHA256.hexdigest(['kairomone-look-1', what, birth['value'], id].join("\0")) }

    # Whether a birth of this version is offered an entry: one added after it
    # changes nobody already born, and a dropped one (named in dropped as the
    # selection page names it) goes to nobody.
    def offered?(catalogue, version, id, entry) = !catalogue['dropped'].include?(id) && (entry.is_a?(Hash) ? entry.fetch('since', 1) : 1) <= version

    # The ID of the figure this birth has among those of the kind, or nil. The
    # profile's own word for what it is (kind_label) chooses first, so that a
    # rabbit the owner approved hatches as the rabbit; the birth's value decides
    # among several named alike and, with no figure named, among all.
    # Provisional (2026-12-24): without the word it is the value alone.
    def figure(birth, kind, label = nil, catalogue = self.catalogue)
      version = version(birth)
      return nil unless version && catalogue

      offered = figures(kind, version, catalogue)
      named = named(offered, label)
      pick(birth, 'figure', named.empty? ? offered.keys : named)
    end

    # The figures of a kind that a birth of this version is offered.
    def figures(kind, version, catalogue)
      catalogue['figures'].select { |id, entry| id[FIGURE_ID, 1] == kind && offered?(catalogue, version, id, entry) }
    end

    # The IDs among these figures the label names: those with the longest of
    # their words found in it, so that はりねずみ comes before ねずみ.
    def named(figures, label)
      text = plain(label)
      longest = figures.transform_values do |entry|
        (entry['name'].values.map { |name| fold(name) } + entry['words']).select { |word| says?(text, word) }.map(&:length).max.to_i
      end
      best = longest.values.max.to_i
      best.zero? ? [] : longest.select { |_id, length| length == best }.keys
    end

    # Whether a plain text holds a folded word, in either kana. One in Latin
    # letters is a whole word, with or without the s of a plural.
    def says?(text, word)
      return text.match?(/(?<!\p{Latin})#{Regexp.escape(word)}s?(?!\p{Latin})/) if word.match?(/[a-z]/)

      text.match?(/#{word.each_char.map { |c| (kana = c.tr('ぁ-ゖ', 'ァ-ヶ')) == c ? Regexp.escape(c) : "[#{c}#{kana}]" }.join}#{WORD_END}/)
    end

    # One spelling for width and case; fold also for the two kana.
    def plain(text) = text.to_s.scrub.unicode_normalize(:nfkc).downcase
    def fold(text) = plain(text).tr('ァ-ヶ', 'ぁ-ゖ')

    # The names of the figures an individual can be shown as, by kind:
    # { kind => [{ 'ja', 'en' }] }. Without a birth, for one made now. nil
    # where the library is not used.
    def names(birth = nil)
      catalogue = self.catalogue
      version = birth ? version(birth) : catalogue && catalogue['draw'] && catalogue['version']
      return nil unless version && catalogue

      catalogue['figures'].keys.map { |id| id[FIGURE_ID, 1] }.uniq.to_h { |kind| [kind, figures(kind, version, catalogue).values.map { |entry| entry['name'] }] }
    end

    # The name of the one figure a Kairomone made now with this profile would
    # hatch as, or nil when its kind_label names none.
    def name_for(profile)
      catalogue = self.catalogue
      return nil unless catalogue && catalogue['draw']

      fields = profile.transform_keys(&:to_s)
      offered = figures(fields['kind'], catalogue['version'], catalogue)
      ids = named(offered, fields['kind_label'])
      ids.length == 1 ? offered[ids.first]['name'] : nil
    end

    # The further look of its pattern's egg this birth has, checked as an egg
    # is, or nil: the pattern's own egg is one of the looks it may have, and
    # is also shown when the file cannot be given out.
    def egg(birth)
      version = version(birth)
      catalogue = version && self.catalogue
      return nil unless catalogue

      own = birth['pattern']
      looks = catalogue['eggs'].fetch(own, []).select { |look| offered?(catalogue, version, "egg_#{look.is_a?(Hash) ? look['id'] : look}", look) }
      id = pick(birth, 'egg', [own] + looks.map { |look| look.is_a?(Hash) ? look['id'] : look })
      id == own ? nil : Art.layer_text(File.join(DIR, 'eggs', "#{id}.svg"), EGG_VIEWBOX)
    rescue StandardError
      nil
    end

    # What a profession in force shows: the item in the hand follows the first
    # subject of its focus that has one, the item worn its stance. IDs, or nil.
    def item_for(focus, birth, catalogue = self.catalogue)
      items = items(birth, catalogue)
      Array(focus).each do |subject|
        known = Vocabulary.subject_id(subject) or next
        found = items.find { |_id, entry| entry['place'] == 'hand' && entry['subjects'].include?(known) }
        return found.first if found
      end
      nil
    end

    def worn_for(stance, birth, catalogue = self.catalogue)
      found = items(birth, catalogue).find { |_id, entry| entry['place'] != 'hand' && entry['stance'] == stance }
      found && found.first
    end

    def items(birth, catalogue)
      version = version(birth)
      version && catalogue ? catalogue['items'].select { |id, entry| offered?(catalogue, version, "item_#{id}", entry) } : {}
    end

    # Everything the figure of this birth is shown with at this stage, read and
    # checked once: { kind:, entry:, named: whether the profile's word chose it
    # (not when it names several alike, as name_for told the draft),
    # stack: [[role, group, text], ...] bottom to top, faces: { name => text },
    # outfit: [slot, text] or nil, flat: text }.
    # nil at the egg stage, for a kind with no figure left, and as soon as one
    # file of the figure fails, so that the starter of the kind is shown
    # everywhere at once. An item that fails is only left out.
    def parts(birth, kind, stage, label: nil, focus: nil, stance: nil)
      rank = Vocabulary.stage_rank(stage)
      catalogue = self.catalogue
      id = rank >= 1 && figure(birth, kind, label, catalogue) or return nil

      entry = catalogue['figures'][id]
      named = named(figures(kind, version(birth), catalogue), label) == [id]
      layer = lambda do |role|
        text = Art.layer_text(File.join(DIR, 'figures', id, "#{role}.svg")) or raise Error, 'A layer of a shipped figure cannot be given out'
        inner(text) && text # a face not shown now is held to the one frame as well
      end
      held = item_for(focus, birth, catalogue)
      held &&= item_text(held, entry['hand'])
      worn = worn_for(stance, birth, catalogue)
      slot = worn && catalogue['items'][worn]['place']
      worn &&= item_text(worn, entry[slot])

      wiggle = ['wiggle', 'wiggle', layer.call('wiggle')]
      stack = [['ground', 'still', layer.call('ground')]]
      if rank >= 4
        shine = Art.layer_text(File.join(Vocabulary::DIR, 'starters', 'shared', 'legend.svg')) or return nil
        # What a legend figure has behind it is often a grown wing or tail: it moves with the body.
        stack.push(['legend', 'still', shine], ['legend_back', 'sway', layer.call('legend_back')])
      end
      stack << wiggle if entry['z'] == 'back'
      stack << ['body', 'sway', layer.call('body')]
      stack << ['held', 'sway', held] if held
      stack << ['paw', 'sway', layer.call('paw')]
      stack << wiggle if entry['z'] == 'front'
      stack << ['young', 'sway', layer.call('young')] if rank >= 2
      stack << ['adult', 'sway', layer.call('adult')] if rank >= 3
      stack << ['legend_front', 'sway', layer.call('legend')] if rank >= 4
      made = { kind: kind, entry: entry, named: named, stack: stack, faces: FACES.to_h { |face| [face, layer.call("face_#{face}")] }, outfit: worn && [slot, worn] }
      made.merge(flat: flat(made))
    rescue StandardError
      nil
    end

    # The figure as one image, its normal face on: what every place that shows
    # a drawing is given. Raises when the joined markup does not pass the check.
    def flat(made)
      texts = made[:stack].flat_map { |role, _group, text| role == 'body' ? [text, made[:faces].fetch('normal')] : [text] }
      texts << made[:outfit].last if made[:outfit]
      Art.check!("#{ROOT}<title>Kairomone figure</title>#{texts.map { |text| inner(text) }.join("\n")}</svg>")
    end

    # The figure as layers for the owner console: the shape Art.starter_layers
    # gives, and what only a library figure has. name is what it is called in
    # Japanese, and named is true when the profile's own word chose it (else it
    # is one of the same kind, by chance). pivot is the point its
    # moving part turns about, in hundredths of the frame rounded to even
    # numbers (the page has a style rule for each). faces are the six faces, of
    # which the page shows one. outfit is what its profession wears. Every item
    # and ornament comes placed, so the page never learns where a hand is.
    def block(made)
      wear = Art::WEAR.to_h do |slot, names|
        [slot, names.each_with_object({}) do |name, out|
          text = ornament_text(slot, name, made[:entry][slot])
          out[name] = Art.data_uri(text) if text
        end]
      end
      { 'kind' => made[:kind], 'name' => made[:entry]['name']['ja'], 'named' => made[:named],
        'stack' => made[:stack].map { |role, group, text| { 'role' => role, 'group' => group, 'data_uri' => Art.data_uri(text) } },
        'wear' => wear,
        'pivot' => made[:entry]['pivot'].map { |n| (n / 4.0).round * 2 },
        'faces' => made[:faces].transform_values { |text| Art.data_uri(text) } }
        .merge(made[:outfit] ? { 'outfit' => { 'slot' => made[:outfit].first, 'data_uri' => Art.data_uri(made[:outfit].last) } } : {})
    rescue StandardError
      nil
    end

    def item_text(id, at) = placed(File.join(DIR, 'items', "#{id}.svg"), at, ITEM_ORIGIN)
    def ornament_text(slot, name, at) = placed(File.join(Vocabulary::DIR, 'starters', 'shared', 'wear', "#{slot}-#{name}.svg"), at, WEAR_ORIGIN[slot])

    # A drawing moved so that its own middle lies at a point of the figure, as
    # a full frame; nil for one that is absent or fails.
    def placed(path, at, from)
      text = Art.layer_text(path) or return nil
      Art.check!(%(#{ROOT}<g transform="translate(#{at.zip(from).map { |a, b| (a - b).round(2) }.join(' ')})">#{inner(text)}</g></svg>))
    rescue StandardError
      nil
    end

    # What a file draws, without its frame and its words.
    def inner(text)
      body = text.strip
      raise Error, 'A shipped picture has another frame' unless body.start_with?(ROOT) && body.end_with?('</svg>')

      body[ROOT.length...-'</svg>'.length].gsub(%r{<(title|desc)>.*?</\1>}m, '')
    end
    private_class_method :catalogue_valid?, :version, :pick, :offered?, :figures, :named, :says?, :plain, :fold, :items, :flat, :item_text, :ornament_text, :placed, :inner
  end
end
