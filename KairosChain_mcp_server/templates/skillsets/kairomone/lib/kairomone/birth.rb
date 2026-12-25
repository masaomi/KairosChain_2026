# frozen_string_literal: true

module Kairomone
  # An individual's birth (egg lottery, step one). When kairomone_create or
  # kairomone_init assembles an individual, the SkillSet draws for it once:
  # one pattern, by the shipped odds the kind of its profile selects, and one
  # random value drawn apart from the pattern. Both are written as one record
  # in the block that opens its ledger, beside its identity. Nothing draws
  # for an individual that already has a ledger, and no later record changes
  # a birth. The odds are read only at birth; every later reading uses the
  # record alone. The pattern chooses which shipped egg is shown where an egg
  # is shown. Where the record also holds looks (the version of the picture
  # library at the birth), the value chooses the look of that egg and the
  # figure shown once it has hatched (Looks); without it the value chooses
  # nothing. A birth changes which package pictures are shown and nothing else.
  # Nothing the SkillSet surfaces names the pattern, the odds or the value.
  module Birth
    TYPE = 'kairomone_birth'
    # The shipped patterns, a closed list: an egg's path is built only from a
    # member of it, as a starter's is from a checked kind. A pattern is never
    # withdrawn or renamed once shipped, since living individuals hold it.
    # The IDs name nothing that is drawn.
    PATTERNS = %w[p01 p02 p03 p04 p05 p06 p07 p08 p09 p10].freeze
    # The odds read by a creation whose kind has no home pattern.
    FLAT = 'flat'
    # The random value: this many bytes from the system's secure source, as
    # lowercase hex. Whatever is drawn from it is drawn under a label of its
    # own (Looks.pick), so that no outcome binds another.
    VALUE_BYTES = 32
    VALUE = /\A[0-9a-f]{#{VALUE_BYTES * 2}}\z/
    ODDS_KIND = /\A[a-z]{1,32}\z/
    DIR = File.join(Vocabulary::DIR, 'eggs')
    ODDS_MAX = 16 * 1024
    WEIGHTS = %w[home normal flat rare].freeze

    module_function

    # The birth record of a new individual whose profile is of this kind.
    # Raises Error when the shipped odds cannot be read or are malformed, or
    # the picture library's list is there and cannot be used, so the creation
    # lists nothing.
    def draw(kind)
      odds = odds!
      name, table = table(odds, kind)
      total = table.sum(&:last)
      roll = pattern_roll(total)
      raise Error, 'The egg lottery drew outside its odds; nothing was made' unless roll.is_a?(Integer) && roll.between?(0, total - 1)

      pattern = table.find { |_id, weight| (roll -= weight).negative? }.first
      value = value_roll
      raise Error, 'The egg lottery drew no usable value; nothing was made' unless value.is_a?(String) && VALUE.match?(value)

      record = { 'type' => TYPE, 'pattern' => pattern, 'odds' => name, 'odds_version' => odds['version'], 'value' => value }
      looks = Looks.birth_version
      looks ? record.merge('looks' => looks) : record
    end

    # The two draws, each alone and from nothing but the system's secure
    # source: a roll below the odds' total, and the value.
    def pattern_roll(total) = SecureRandom.random_number(total)
    def value_roll = SecureRandom.hex(VALUE_BYTES)

    # [the name of the odds read, [[pattern, weight], ...] in PATTERNS order]:
    # a kind's own odds where it has a home pattern, the flat odds otherwise.
    def table(odds, kind)
      weights = odds['weights']
      home = kind.is_a?(String) ? odds['patterns'].find { |p| p.key?('home') && p['home'] == kind } : nil
      rows = odds['patterns'].map do |p|
        weight = if p['rare'] then weights['rare']
                 elsif home then p.equal?(home) ? weights['home'] : weights['normal']
                 else weights['flat']
                 end
        [p['id'], weight]
      end
      [home ? kind : FLAT, rows]
    end

    # The shipped odds, read and checked whole: every shipped pattern once and
    # in order, each the home of one shipped kind or rare, and every kind's
    # odds and the flat odds summing to one total with the same rare weight.
    def odds!(dir = DIR)
      path = File.join(dir, 'odds.json')
      raise Error, 'The shipped egg odds cannot be read; nothing was made' unless File.file?(path) && File.size(path) <= ODDS_MAX

      doc = JSON.parse(File.read(path, encoding: 'UTF-8'))
      raise Error, 'The shipped egg odds are malformed; nothing was made' unless odds_valid?(doc)

      doc
    rescue JSON::ParserError, SystemCallError, IOError
      raise Error, 'The shipped egg odds cannot be read; nothing was made'
    end

    def odds_valid?(doc)
      return false unless doc.is_a?(Hash) && doc.keys.sort == %w[patterns schema_version version weights]
      return false unless doc['schema_version'] == 1 && doc['version'].is_a?(Integer) && doc['version'].positive?

      weights = doc['weights']
      return false unless weights.is_a?(Hash) && weights.keys.sort == WEIGHTS.sort && weights.values.all? { |w| w.is_a?(Integer) && w.positive? }

      patterns = doc['patterns']
      return false unless patterns.is_a?(Array) && patterns.all?(Hash) && patterns.map { |p| p['id'] } == PATTERNS

      shipped = Vocabulary.characters.map { |k| k['kind'] }
      homes = patterns.filter_map { |p| p['home'] }
      # A home kind is also of the form a birth record's odds name is read
      # with (ODDS_KIND), so no record is written that would read as none.
      shaped = patterns.all? do |p|
        p.keys.sort == %w[home id] ? shipped.include?(p['home']) && ODDS_KIND.match?(p['home']) : p == { 'id' => p['id'], 'rare' => true }
      end
      return false unless shaped && homes.uniq == homes && homes.length < patterns.length

      totals = (homes + [nil]).map { |kind| table(doc, kind).last.sum(&:last) }
      totals.uniq.length == 1
    end

    # The birth on a ledger: the one record of TYPE in the block that opens
    # the ledger (the first after genesis), which also holds the individual's
    # identity, with every field present and usable; nil otherwise, and then
    # the individual has no birth. A record of TYPE in any later block is not
    # a birth. Never raises.
    def of(ledger)
      opening = Records.each(ledger).select { |_record, index| index == 1 }.map(&:first)
      return nil unless opening.any? { |record| record['type'] == 'kairomone_identity' }

      births = opening.select { |record| record['type'] == TYPE }
      births.length == 1 && usable?(births.first) ? births.first : nil
    rescue StandardError
      nil
    end

    # looks is not judged here: a birth with a strange one is a birth all the
    # same, shown without the library (Looks).
    def usable?(record)
      PATTERNS.include?(record['pattern']) && record['value'].is_a?(String) && VALUE.match?(record['value']) &&
        record['odds'].is_a?(String) && ODDS_KIND.match?(record['odds']) &&
        record['odds_version'].is_a?(Integer) && record['odds_version'].positive?
    end

    # The shipped egg of a pattern, read and checked each time it is given
    # out. nil for a pattern that is not shipped and for a file that is
    # absent, too large, unreadable or fails the check; the built-in egg is
    # shown then.
    def egg(pattern, dir: DIR)
      return nil unless PATTERNS.include?(pattern)

      path = File.join(dir, "#{pattern}.svg")
      return nil unless File.file?(path) && File.size(path) <= Art::MAX_BYTES

      text = File.read(path, encoding: 'UTF-8')
      Art.valid?(text) ? text : nil
    rescue SystemCallError, IOError
      nil
    end
  end

  class Instance
    private

    # The egg shown where an egg is what is shown: the look the individual's
    # birth has in the picture library, else the shipped egg of its pattern,
    # else (no birth, or that egg cannot be given out) the built-in egg.
    def egg_text(ledger)
      birth = Birth.of(ledger)
      (birth && (Looks.egg(birth) || Birth.egg(birth['pattern']))) || Art::EGG
    end

    # The names of the figures the individual can be shown as, or nil for one
    # born without the picture library (Looks.names).
    def library_names(ledger)
      birth = Birth.of(ledger)
      birth && Looks.names(birth)
    end

    # The figure the individual has in the picture library at this stage, with
    # what its profession in force shows (Looks.parts); nil for one born
    # without the library, at the egg stage, and where it cannot be given out.
    def library_parts(ledger, stage)
      birth = Birth.of(ledger)
      return nil unless birth && birth['looks']

      found = current_profession(ledger)
      piece = found ? found[:piece] : {}
      label = current_profile_piece(ledger)&.dig(:piece, 'kind_label')
      Looks.parts(birth, starter_kind(ledger), stage, label: label, focus: piece['focus'], stance: piece.dig('habits', 'stance'))
    rescue StandardError
      nil
    end
  end
end
