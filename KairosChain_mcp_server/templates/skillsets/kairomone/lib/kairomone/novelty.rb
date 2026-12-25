# frozen_string_literal: true

module Kairomone
  # What a new text is worth beside what the individual already holds: new,
  # familiar, or nearly the same. Pure functions over text and source
  # addresses. Titles, IDs, subjects, times and retries are not inputs, so none
  # of them can earn anything. The points are decided once, when an entry is
  # written, and kept in its ledger record (progression.rb): a change of the
  # numbers below touches later writes only, and no living level moves.
  module Novelty
    # Every number of the rule stands here. With the factors at 1, 1, 1 and the
    # chat points at 0, the totals are those of 0.10.0.
    FACTORS = { 'new' => 2, 'familiar' => 1, 'near' => 0 }.freeze # the operator's, 2026-11-30
    # The share of the new text's pieces that one held text also has.
    # Provisional: they rest on a few rewrites and on real learnings that were
    # all different (0.18 at most between those).
    NEAR = 0.60
    FAMILIAR = 0.30
    # The share of a cycle's sources that were already used. Provisional.
    REUSED = 0.5
    # A shorter text cannot be compared: familiar, unless it is held as it is.
    # Provisional.
    MIN_LETTERS = 40
    # For a kept conversation summary, at most once a day. Provisional; 0
    # turns points from chat off.
    CHAT_POINTS = 5
    # The most any version has recorded for one entry. A record above it is not
    # believed. Raise it together with a factor and never lower it: a lower
    # bound would make old records unusable, and living levels would fall.
    MOST = { 'L1' => 100, 'L2' => 20, 'chat' => 5 }.freeze

    UNSPACED = /[\p{Han}\p{Hiragana}\p{Katakana}ー]/
    TOKEN = /[\p{Han}\p{Hiragana}\p{Katakana}ー]+|[[\p{L}\p{N}]&&[^\p{Han}\p{Hiragana}\p{Katakana}ー]]+/
    TRACKING = /\A(?:utm_|fbclid=|gclid=)/
    # How a find kept from a walk is written down (walk.rb): the notice that it
    # came from outside, the note, the page's address.
    FRAMED = /\A> Outside content: [^\n]*\n\n(.*?)(?:\n\nSource: \S+)?\s*\z/m

    module_function

    # => 'new', 'familiar' or 'near'. `held` are the texts to compare with,
    # `known_urls` the url_key of every source already used.
    def judge(text:, held:, urls: [], known_urls: [])
      own = letters(text)
      # Without a letter (emoji, signs) there is only the whole text to go by.
      same = own.empty? ? ->(t) { folded(t) == folded(text) } : ->(t) { letters(t) == own }
      return held.any?(&same) ? 'near' : 'familiar' if own.length < MIN_LETTERS

      mine = pieces(text)
      best = 0.0
      held.each do |t|
        best = [best, (mine & pieces(t)).length.fdiv(mine.length)].max
        return 'near' if best >= NEAR
      end
      best >= FAMILIAR || reused?(urls, known_urls) ? 'familiar' : 'new'
    end

    def points(layer, klass) = Progression::FLAT.fetch(layer) * FACTORS.fetch(klass)

    # Points as a record holds them, or nil when they cannot be used.
    def recorded(kind, value)
      value if value.is_a?(Integer) && value.between?(0, MOST.fetch(kind))
    end

    # One address for the same page: no www., closing slash or tracking
    # parameter. Other parameters stay, since they can name another page.
    # An address that cannot be taken apart is its own key.
    def url_key(url)
      uri = URI.parse(url)
      query = uri.query.to_s.split('&').reject { |p| p.empty? || p.match?(TRACKING) }.sort.join('&')
      [uri.host.to_s.downcase.delete_prefix('www.'), uri.path.to_s.chomp('/'), query].join(' ')
    rescue URI::Error
      url
    end

    def reused?(urls, known_urls)
      keys = urls.map { |u| url_key(u) }.uniq
      !keys.empty? && keys.count { |k| known_urls.include?(k) }.fdiv(keys.length) >= REUSED
    end

    # Runs of three characters for a script written without spaces, pairs of
    # neighbouring words for the others: three letters in a row say little in
    # English, where unrelated texts share half of them.
    def pieces(text)
      runs = folded(text).scan(TOKEN).slice_when { |a, b| a.match?(UNSPACED) || b.match?(UNSPACED) }
      runs.each_with_object(Set.new) do |run, out|
        units, width, glue = run.first.match?(UNSPACED) ? [run.first.chars, 3, ''] : [run, 2, ' ']
        units.length < width ? out << units.join(glue) : units.each_cons(width) { |u| out << u.join(glue) }
      end
    end

    def letters(text) = folded(text).scan(/[\p{L}\p{N}ー]/).join

    # The notice and the address are no words of the find. Alike in every find,
    # they would make a second one look half known and a third nothing new.
    def unframed(text) = text[FRAMED, 1] || text

    def folded(text) = unframed(text.to_s.dup.force_encoding(Encoding::UTF_8).scrub).unicode_normalize(:nfkc).downcase
  end
end
