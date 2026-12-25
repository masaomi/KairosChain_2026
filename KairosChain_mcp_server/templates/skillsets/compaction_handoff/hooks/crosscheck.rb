# frozen_string_literal: true

# After a compaction, compares this session's handoff and the host summary with
# the transcript the compaction replaced (design v0.5, INV-15..17):
#   ruby crosscheck.rb --session <id> --transcript <file> [--data-dir <dir>] [--skip <n>]
# No model and no verdict: it reports what occurs in the record, and in whose
# words, and lists the operator's words. Read only. When something it needs is
# missing it says so and exits 1.
require 'optparse'
require_relative 'common'

H = CompactionHandoffHook unless defined?(H)

module CompactionHandoffCrosscheck
  # Whose words a text is. Every text in a main-thread record gets exactly one
  # of these; the first that holds a quote or a name is reported. The last two
  # are no support for a handoff: they are texts its own writer made from it or
  # for it.
  SPEAKERS = {
    operator: "the operator's words",
    part: "the operator's words, but not a whole sentence of theirs",
    tool: 'tool output',
    other: 'other records',
    withdrawn: 'a prompt the operator withdrew',
    agent: "only the agent's own words",
    notes: "only this session's own handoffs, checks and summaries",
    nowhere: 'nowhere'
  }.freeze
  OTHER = 'Other records: messages from subagents or peers, notices, pasted text, dialog answers that came through a hook, files and skill text the host attached.'

  MIN_QUOTE = 4
  MIN_SENTENCE = 8
  MIN_IDENTIFIER = 6
  QUOTES = /(?<kagi>「(?:[^「」]|\g<kagi>)*」)|(?<futae>『(?:[^『』]|\g<futae>)*』)|(?<curly>\u201C[^\u201C\u201D]*\u201D)/
  GAP = /\u2026+|\.{3,}/
  UUID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/
  # Candidates: paths, ids joined by _ - . or :, hashes, numbers of four digits
  # or more, a decimal or a grouped number as one. ASCII word boundaries, so one that touches Japanese text counts.
  # telling? then drops what only looks like one (word/word lists).
  IDENTIFIERS = %r{(?a:#{UUID}|(?:[~.]?/)?(?:[\w.\-]+/)+[\w.\-]+|(?<!\w[\-.])\b[A-Za-z][A-Za-z0-9]*(?:[_\-.:][A-Za-z0-9]+)+(?!\w|[\-.][A-Za-z0-9])|(?<!\d[.,])\b\d+(?:[.,]\d+)+\b|\b\h{7,64}\b|(?<!\d[.,])\b\d{4,}\b)}
  EXTENSION = /(?a:[\w\-]\.[A-Za-z][A-Za-z0-9]{0,5}\z)/
  SENTENCE = /(?:[^\u3002\uFF01\uFF1F!?.\n]|\.(?!\s|\z))+[\u3002\uFF01\uFF1F!?.]*/
  # A line that ends without a mark may go on in the next, and either may turn
  # the other around: a sentence ends and begins there only at a blank line or a
  # list item.
  LIST_MARK = /(?:[\u30FB\u2022]|(?:[-*]|\d+[.)])(?=[[:space:]]))/
  LINE_ENDS = /\A[^\S\n]*\n(?:[^\S\n]*\n|\s*#{LIST_MARK})/
  # A pasted block ends at the closing tag with its own id; one that never
  # closes runs to the end, so its text is not taken for the operator's.
  PASTED = %r{<pasted_content id="([^"]*)"[^>]*>.*?(?:</pasted_content id="\1"\s*>|\z)}m
  COMMAND = %r{\A\s*<command-(?:name|message)>}
  SHELL = %r{\A\s*<bash-input>(.*?)</bash-input>}m
  COLOUR = /\e\[[0-9;]*m/
  # The first words of every report, by which a later run knows its own kind.
  # In two pieces, so that reading this file is not reading a report.
  REPORT = 'Counted by a script, ' \
           'without a model:'
  REFUSAL = /\AThe user doesn't want to proceed with this tool use\..*?the user said:\n(.*)\z/m

  # The host cuts a longer command output and shows only its start.
  OUTPUT_BYTES = 28_000
  # What the comparison may take of it; the rest is for the operator's words.
  COMPARISON_BYTES = 16_000
  STATEMENT_MAX = 600
  ORIGINAL_MAX = 200
  LIST_MAX = 40

  Text = Struct.new(:speaker, :raw, :saves)
  # words: what the human said; shown: the same with what it needs to be read.
  Statement = Struct.new(:at, :words, :shown, :kind, :uuid, :texts, :withdrawn)
  Boundary = Struct.new(:at, :session, :leaf, :texts, :statements)

  # One pass over a transcript. Nothing is dropped silently: a text goes to a
  # speaker, and what could not be read or attributed is counted.
  class Reader
    attr_reader :texts, :statements, :boundaries, :summary, :unreadable, :unattributed, :unread_blocks, :hook_answers, :unsigned_answers

    def initialize(sid, tag)
      @texts = []
      @statements = []
      @boundaries = []
      @parents = {}
      @calls = {}
      @unreadable = 0
      @unattributed = 0
      @unread_blocks = 0
      @hook_answers = 0
      @unsigned_answers = 0
      # A line that names one of this session's handoffs or checks; a text that
      # is one, or is this script's report; a call that reads one or the transcript.
      names = /#{Regexp.escape(tag)}_(?:check_)?#{sid[0, 8]}_/
      @own_line = names
      @own_text = /#{Regexp.escape(REPORT)}|#{H::FRONTMATTER_KEY}["']?\s*:\s*["']?#{sid}/
      @own_call = /#{names}|#{sid}\.jsonl/
    end

    def read(path)
      File.foreach(path, encoding: 'UTF-8') do |line|
        line = line.scrub
        # The host's own copies of a request (api-request-blob and the like) are
        # not the record.
        next unless line.match?(/"type":\s*"(?:user|assistant|attachment|system)"/)

        rec = begin
          JSON.parse(line)
        rescue JSON::ParserError
          @unreadable += 1
          next
        end
        take(rec) if rec.is_a?(Hash) && rec['isSidechain'] != true
      end
      self
    end

    # Prompts off the conversation's line: rewound, then replaced. Only prompts:
    # of the results of parallel calls the host puts one on the line. False when
    # the line cannot be followed to its start; then nothing is marked.
    def mark_withdrawn!(boundary)
      line = {}
      at = boundary.leaf
      while at && @parents.key?(at) && !line[at]
        line[at] = true
        at = @parents[at]
      end
      return false if line.empty? || at

      statements.first(boundary.statements).each do |s|
        next if s.kind != 'typed' || s.uuid.nil? || line[s.uuid]

        s.withdrawn = true
        s.texts.each { |t| t.speaker = :withdrawn }
      end
      true
    end

    private

    def take(rec)
      @parents[rec['uuid']] = rec['parentUuid'] || rec['logicalParentUuid'] if rec['uuid']
      case rec['type']
      when 'system'
        if rec['subtype'] == 'compact_boundary'
          @boundaries << Boundary.new(rec['timestamp'].to_s, rec['sessionId'], rec['logicalParentUuid'], @texts.length,
                                      @statements.length)
          @summary = nil
        else
          add(:other, strings(rec['content']))
        end
      when 'attachment' then take_attachment(rec)
      when 'assistant' then take_assistant(rec)
      when 'user' then take_user(rec)
      end
    end

    def add(speaker, raw, saves: nil)
      raw = raw.to_s.gsub(COLOUR, '')
      return if raw.strip.empty?
      return keep(:notes, raw, saves) if raw.match?(@own_text) && speaker != :operator
      return keep(speaker, raw, saves) if speaker == :operator || !raw.match?(@own_line)

      own, rest = raw.lines.partition { |l| l.match?(@own_line) }
      keep(:notes, own.join, saves)
      keep(speaker, rest.join, saves)
    end

    def keep(speaker, raw, saves = nil)
      @texts << Text.new(speaker, raw, saves) unless raw.strip.empty?
    end

    # Each of `said` is one thing the human said; `shown` is given their words
    # without what they pasted.
    def say(rec, said, kind)
      said = Array(said).map do |words|
        words.gsub(PASTED) do |m|
          add(:other, m)
          "[pasted: #{m.length} characters]"
        end.strip
      end
      return if said.all?(&:empty?)

      from = @texts.length
      said.each { |words| add(:operator, words) }
      @statements << Statement.new(rec['timestamp'].to_s, said.join("\n"), block_given? ? yield(said) : said.first, kind,
                                   rec['uuid'], @texts[from..], false)
    end

    def origin(holder)
      o = holder['origin']
      o.is_a?(Hash) ? o['kind'] : o
    end

    def take_attachment(rec)
      a = rec['attachment']
      return unless a.is_a?(Hash)
      return say(rec, strings(a['prompt']), 'meanwhile') if a['type'] == 'queued_command' && origin(a) == 'human'

      add(:other, strings(a))
    end

    def take_assistant(rec)
      blocks(rec).each do |b|
        next add(:agent, strings(b['text'] || b['thinking'])) if %w[text thinking].include?(b['type'])
        next @unread_blocks += 1 unless b['type'] == 'tool_use'

        input = strings(b['input'])
        saves = b['input'].is_a?(Hash) && b['name'].to_s.end_with?('context_save') ? b['input']['name'].to_s : nil
        @calls[b['id']] = { own: input.match?(@own_call), saves: saves, name: b['name'] }
        # The save of a handoff is one text of its kind, not lines of two.
        saves&.match?(@own_line) ? keep(:notes, input, saves) : add(:agent, input, saves: saves)
      end
    end

    def take_user(rec)
      if rec['isCompactSummary'] == true
        @summary ||= strings(rec.dig('message', 'content')) unless @boundaries.empty?
        return add(:notes, strings(rec.dig('message', 'content')))
      end
      meta = rec['isMeta'] == true
      result = rec['toolUseResult']
      blocks(rec).each do |b|
        case b['type']
        when 'tool_result' then meta ? add(:other, strings(b['content'])) : tool_result(rec, b, result)
        when 'text' then next
        else @unread_blocks += 1
        end
      end
      text = blocks(rec).select { |b| b['type'] == 'text' }.map { |b| b['text'].to_s }.join("\n")
      return if text.strip.empty?
      return add(:other, text) if meta || !(origin(rec).nil? || origin(rec) == 'human')

      prompt(rec, text)
    end

    def prompt(rec, text)
      if (shell = text[SHELL, 1])
        say(rec, "! #{shell.strip}", 'typed')
      elsif text.match?(COMMAND)
        args = text[%r{<command-args>(.*?)</command-args>}m, 1].to_s.strip
        args.empty? && origin(rec).nil? ? add(:other, text) : say(rec, "#{text[%r{<command-name>(.*?)</command-name>}m, 1]} #{args}", 'typed')
      elsif origin(rec) == 'human'
        say(rec, text, 'typed')
      else
        @unattributed += 1 unless text.match?(/\A\s*[<\[]/)
        add(:other, text)
      end
    end

    # The question is the agent's text; the answer and its note are the operator's,
    # unless a hook answered in their place, as a run's stand-in does. Where the
    # record does not say that a person decided, the answer stays theirs, counted.
    def answers(rec, result)
      notes = result['annotations']
      pairs = result['answers'].map do |q, a|
        note = notes.is_a?(Hash) && notes[q].is_a?(Hash) ? notes[q]['notes'].to_s : ''
        [note.empty? ? strings(a) : "#{strings(a)} / #{note}", q.to_s]
      end
      pairs.each { |_, q| add(:agent, q) }
      decision = rec['permissionDecision']
      source = decision.is_a?(Hash) ? decision['source'].to_s : ''
      if source == 'hook'
        @hook_answers += pairs.length
        return pairs.each { |words, _| add(:other, words) }
      end
      @unsigned_answers += pairs.length unless source.start_with?('user')
      say(rec, pairs.map(&:first), 'answer') do |said|
        said.zip(pairs).map { |words, (_, q)| "#{words} (asked: #{CompactionHandoffCrosscheck.clip(q, 80)})" }.join(' | ')
      end
    end

    def tool_result(rec, block, result)
      call = @calls[block['tool_use_id']] || {}
      return answers(rec, result) if call[:name] == 'AskUserQuestion' && result.is_a?(Hash) &&
                                     result['answers'].is_a?(Hash) && !result['answers'].empty?

      text = strings(block['content'])
      if block['is_error'] == true && (said = text[REFUSAL, 1])
        return say(rec, said, 'refusal')
      end

      call[:own] ? keep(:notes, text, call[:saves]) : add(:tool, text, saves: call[:saves])
    end

    def blocks(rec)
      c = rec.dig('message', 'content')
      return [{ 'type' => 'text', 'text' => c }] if c.is_a?(String)

      c.is_a?(Array) ? c.grep(Hash) : []
    end

    # Every string inside a value, as text rather than as escaped JSON.
    def strings(value)
      case value
      when String then value
      when Array then value.map { |v| strings(v) }.reject(&:empty?).join("\n")
      when Hash
        # The host keeps an image as text; a value read from one is not in it.
        if value['source'].is_a?(Hash) && value['source']['data']
          @unread_blocks += 1
          return ''
        end
        value.values.map { |v| strings(v) }.reject(&:empty?).join("\n")
      when Integer, Float then value.to_s
      else ''
      end
    end
  end

  # Where the sentences of one text begin and end, in the text without spaces.
  class Edges
    def initialize(text)
      @all = +''
      @starts = {}
      @ends = {}
      @sentences = []
      text.to_enum(:scan, SENTENCE).each do
        m = Regexp.last_match
        s = CompactionHandoffCrosscheck.squeeze(m[0])
        next if s.empty?

        item = m[0].strip[/\A#{LIST_MARK}/]
        @starts[@all.length] = true if @all.empty? || @ends[@all.length] || item
        @starts[@all.length + item.length] = true if item
        @sentences << [@all.length, m[0].strip]
        @all << s
        next unless s.match?(/[\u3002\uFF01!.\uFF1F?]\z/) || m.post_match.strip.empty? || m.post_match.match?(LINE_ENDS)

        @ends[@all.length] = true
        # A quote may leave out the mark, but not the one that makes a question.
        bare = s.sub(/[\u3002\uFF01!.]+\z/, '')
        @ends[@all.length - s.length + bare.length] = true
      end
    end

    def whole?(quote)
      at = -1
      while (at = @all.index(quote, at + 1))
        return true if @starts[at] && @ends[at + quote.length]
      end
      false
    end

    # The sentences the quote stands in, with the lines that run on before and after
    # them, cut to `max` characters around the quote.
    def around(parts, max)
      from = to = nil
      at = 0
      parts.each do |p|
        i = @all.index(p, at) or return nil
        from ||= i
        at = to = i + p.length
      end
      last = @sentences.rindex { |start, _| start < to }
      first = @sentences.rindex { |start, _| start <= from }
      first -= 1 while goes_on?(first)
      last += 1 while goes_on?(last + 1)
      base = @sentences[first][0]
      window(@sentences[first..last].map(&:last).join(' '), from - base, to - base - 1, max)
    end

    private

    # Whether that line is there and goes on from the one before.
    def goes_on?(index)
      index.positive? && index < @sentences.length && !@starts[@sentences[index][0]]
    end

    # `from` and `to` count the characters that are no space, as the quote was found.
    def window(text, from, to, max)
      return text if text.length <= max

      at = text.each_char.with_index.filter_map { |c, i| i unless c.match?(/[[:space:]]/) }
      middle = (at[from] + at[to] + 1 - max) / 2
      left = [middle, at[from]].min.clamp(0, text.length - max)
      "#{"\u2026 " if left.positive?}#{text[left, max]}#{" \u2026" if left + max < text.length}"
    end
  end

  # What was said before the compaction, by speaker.
  class Evidence
    def initialize(texts)
      @quotes = {}
      @names = {}
      @raw = texts.group_by(&:speaker).transform_values { |ts| ts.map(&:raw) }
      @squeezed = @raw.transform_values { |ts| ts.map { |t| CompactionHandoffCrosscheck.squeeze(t) } }
      @joined = @raw.transform_values { |ts| ts.join("\n\u0000\n") }
    end

    # [speaker, the operator's own sentences when the quote is not all of them].
    # A quote is found where one text holds all its parts, in order. As the
    # operator's words it counts only when it is one or more whole sentences,
    # their question marks included: anything less may say the opposite, so the
    # original is shown beside it.
    def quote(parts)
      @quotes[parts] ||= place_quote(parts)
    end

    def place_quote(parts)
      place = first { |k| @squeezed[k]&.any? { |t| in_order?(t, parts) } }
      return [place, nil] unless place == :operator
      return [place, nil] if parts.length == 1 && edges.any? { |e| e.whole?(parts.first) }

      [:part, edges.filter_map { |e| e.around(parts, ORIGINAL_MAX - 4) }.first]
    end

    # A figure is the same with and without its thousands separators.
    def name(token)
      @names[token] ||= place_name(token)
    end

    def place_name(token)
      spelt = CompactionHandoffCrosscheck.spellings(token)
      first { |k| spelt.any? { |s| @joined[k]&.include?(s) && CompactionHandoffCrosscheck.stands_in?(s, @joined[k]) } }
    end

    private

    def first
      (SPEAKERS.keys - [:nowhere]).find { |k| yield k } || :nowhere
    end

    def edges
      @edges ||= @raw.fetch(:operator, []).map { |t| Edges.new(t) }
    end

    def in_order?(text, parts)
      at = 0
      parts.all? do |p|
        i = text.index(p, at)
        at = i + p.length if i
        i
      end
    end
  end

  module_function

  def squeeze(text)
    text.to_s.gsub(/[[:space:]]+/, '').tr("\uFF01\uFF1F\u2018\u2019", "!?''")
  end

  def spellings(token)
    whole, point = token.match(/\A([\d,]+)(\.\d+)?\z/)&.captures
    if whole&.match?(/\A\d{1,3}(?:,\d{3})+\z/) then [token, "#{whole.delete(',')}#{point}"]
    elsif whole&.match?(/\A\d{4,}\z/) then [token, "#{whole.reverse.scan(/\d{1,3}/).join(',').reverse}#{point}"]
    else [token]
    end
  end

  def clip(text, max)
    t = text.gsub(/[[:space:]]+/, ' ').strip
    t.length > max ? "#{t[0, max]}\u2026 [#{t.length - max} more characters]" : t
  end

  # Without the mark that ends them, which a quote often leaves out; a question
  # keeps its own.
  def sentences(text)
    text.scan(SENTENCE).map { |s| squeeze(s).sub(/[\u3002\uFF01!.]+\z/, '') }.reject(&:empty?)
  end

  # A name stands in a text on its own, not inside a longer one. A hash may be
  # the start of a longer hash; a number may be followed by a unit's hyphen. A path
  # that says where it starts is another one behind a dot or a tilde, and ./x or ../x
  # behind a slash too. Not so .x/y, a folder's name, nor /x: a URL is taken from its
  # second slash on.
  def stands_in?(token, text)
    hash = token.match?(/\A(?=.*\d)(?=.*[a-f])\h{7,64}\z/)
    number = token.match?(/\A[\d.,]+\z/)
    before = number ? '(?<!\d[.,])' : ('(?<![A-Za-z0-9][-.])' unless hash)
    after = number ? '(?![.,]\d)' : ('(?![-.][A-Za-z0-9])' unless hash)
    start = if token.match?(%r{\A\.\.?/}) then '(?<![.~/])' elsif token.start_with?('.', '/') then '(?<![.~])' end
    text.match?(/(?<![A-Za-z0-9_])#{start}#{before}#{Regexp.escape(token)}#{'\h*' if hash}(?![A-Za-z0-9_])#{after}/)
  end

  # [quotes to look at, number left out as too short]
  def quotes(text)
    all = text.to_enum(:scan, QUOTES).map { Regexp.last_match(0)[1..-2].strip }.uniq
    all.partition { |q| parts(q).sum(&:length) >= MIN_QUOTE }.then { |long, short| [long, short.length] }
  end

  def parts(quote)
    quote.split(GAP).map { |p| squeeze(p).sub(/[\u3002\u3001.,]+\z/, '') }.reject(&:empty?)
  end

  def identifiers(text)
    text.scan(IDENTIFIERS).map { |t| t.sub(%r{[.:\-/]+\z}, '') }.select { |t| telling?(t) }.uniq
  end

  # A path starts like one, ends in a file name, or has a numbered part
  # (fix/clock-ab12); anything else needs a digit or a file name's extension.
  def telling?(token)
    return token.count('0-9') >= 4 if token.match?(/\A[\d.,]+\z/)
    return false if token.length < MIN_IDENTIFIER
    return token.match?(%r{\A[~.]?/}) || token.match?(EXTENSION) || token.match?(/[-_][A-Za-z0-9.]*\d/) if token.include?('/')

    token.match?(/\d/) || token.match?(EXTENSION)
  end

  def counts(placed)
    by = placed.group_by(&:last).transform_values(&:length)
    SPEAKERS.filter_map { |k, label| "#{by[k]} #{label}" if by[k] }.join('; ')
  end

  def listed(lines, items, max)
    items.first(max).each { |i| lines << "  - #{i}" }
    lines << "  (#{items.length - max} more not shown)" if items.length > max
  end

  def quote_section(lines, name, text, evidence, max)
    long, short = quotes(text)
    placed = long.map { |q| [q, evidence.quote(parts(q))] }.map { |q, (k, original)| [original ? "#{clip(q, 100)}\n      they said: #{clip(original, ORIGINAL_MAX)}" : clip(q, 100), k] }
    lines << "Quotes in the #{name}: #{placed.length} looked at, #{short} shorter than #{MIN_QUOTE} characters not. " \
             "#{counts(placed)}".strip
    order = SPEAKERS.keys.reverse
    listed(lines, placed.sort_by.with_index { |(_, k), i| [order.index(k), i] }.map { |q, k| "#{SPEAKERS[k]}: #{q}" }, max)
  end

  # Names found in tool output are only counted: they are the bulk, and support.
  def name_section(lines, name, text, evidence, own, max)
    placed = identifiers(text).reject { |i| own.call(i) }.map { |i| [i, evidence.name(i)] }
    lines << "Names, paths and numbers in the #{name}: #{placed.length} looked at. #{counts(placed)}".strip
    SPEAKERS.keys.reverse.each do |k|
      found = placed.select { |_, pl| pl == k }.map(&:first)
      next if k == :tool || found.empty?

      lines << "  #{SPEAKERS[k]}: #{found.first(max).map { |i| clip(i, 120) }.join(', ')}#{" (#{found.length - max} more)" if found.length > max}"
    end
    placed.reject { |_, pl| %i[agent notes nowhere].include?(pl) }.map(&:first)
  end

  # Sentences long enough not to occur by chance: [in the handoff word for word, all].
  def whole_sentences(words, body)
    parts = sentences(words.gsub(/\[pasted: \d+ characters\]/, "\n")).select { |p| p.length >= MIN_SENTENCE }
    parts.empty? ? 'short' : "#{parts.count { |p| body.include?(p) }}/#{parts.length}"
  end

  def statement_line(number, said, body, saved_at)
    late = begin
      Time.iso8601(said.at) > saved_at
    rescue ArgumentError
      false
    end
    "  #{number}#{'*' if late}. [#{said.at[0, 16]}#{" #{said.kind}" unless %w[typed meanwhile].include?(said.kind)}" \
      "#{' WITHDRAWN' if said.withdrawn}] #{whole_sentences(said.words, body)} #{clip(said.shown, STATEMENT_MAX)}"
  end

  # As many statements as the host will show; the rest with --skip.
  def statement_section(lines, said, body, saved_at, skip)
    lines << "The operator's words between the previous compaction and this one: #{said.length}" \
             "#{" (from number #{skip + 1})" if skip.positive?}. k/n: k of its n sentences of #{MIN_SENTENCE} characters or more are in the handoff word for " \
             'word, if only inside a longer one; the others may be there in other words, or missing. short: too short to tell. * said after the ' \
             'handoff was saved.'
    room = OUTPUT_BYTES - lines.sum { |l| l.bytesize + 1 }
    shown = 0
    said.drop(skip).each_with_index do |s, i|
      line = statement_line(skip + i + 1, s, body, saved_at)
      room -= line.bytesize + 1
      break if room.negative? && shown.positive?

      lines << line
      shown += 1
    end
    left = said.length - skip - shown
    lines << "  (#{left} more: run again with --skip #{skip + shown})" if left.positive?
  end

  def report(reader, boundary, said, evidence, handoff, body, sid, tag, skip, followed)
    lines = ["Handoff #{H.shown(handoff[:name])} (L2 session #{H.shown(handoff[:session])}, saved " \
             "#{handoff[:written_at].iso8601}) against the record before the compaction of #{boundary.at}. Times are UTC.",
             "#{REPORT} what was looked at, not a verdict. A fact missing from both texts " \
             "shows only in the list of the operator's words, and a shortened name counts as nowhere. #{OTHER}",
             'Only these names are looked at, from six characters on: paths of two parts or more that start with / ./ or ~/, end in a ' \
             'file extension or hold a number behind - or _; ids that start with a letter, are joined by _ - . or : and hold a digit or end in a file ' \
             'extension; UUIDs and hashes. Bare numbers and versions count from four digits on; of a date with - or / at most the year. ' \
             'Not looked at: the save of this handoff; its frontmatter; what a heading, a neighbouring sentence or a later message ' \
             'adds to a quoted one; words in quotes other than double curly ones and corner brackets; subagents\' own transcripts; the earlier file of a resumed conversation; ' \
             "#{reader.unread_blocks} images and other blocks without text; #{reader.unreadable} lines that could not be " \
             "read. #{reader.unattributed} prompts have no recorded speaker and are under other records." \
             "#{" #{reader.hook_answers} dialog answers in this transcript came through a hook (a run's stand-in, or a tool that passes on " \
                "a person's answer) and are not in the operator's list." if reader.hook_answers.positive?}" \
             "#{" #{reader.unsigned_answers} dialog answers in this transcript carry no record of who gave them and are counted as the " \
                'operator\'s.' if reader.unsigned_answers.positive?}" \
             "#{' Which prompts the operator withdrew could not be told.' unless followed}", '']
    # Long lists are shortened, never cut off by the host.
    if skip.zero?
      compared = [LIST_MAX, 20, 10, 5].lazy.map { |max| comparison(reader, evidence, handoff, body, sid, tag, max) }
      lines.concat(compared.find { |c| c.sum(&:bytesize) <= COMPARISON_BYTES } || compared.to_a.last)
    end
    statement_section(lines, said, squeeze(body), handoff[:written_at], skip)
    lines.join("\n")
  end

  def comparison(reader, evidence, handoff, body, sid, tag, max)
    lines = []
    # The host's names for this session and its notes are not claims to check.
    own = ->(i) { i.include?(sid) || i == sid[0, 8] || i == handoff[:session] || i.match?(/#{Regexp.escape(tag)}_(?:check_|fallback_)?#{sid[0, 8]}_/) }
    quote_section(lines, 'handoff', body, evidence, max)
    name_section(lines, 'handoff', body, evidence, own, max)
    if reader.summary
      quote_section(lines, 'summary', reader.summary, evidence, max)
      found = name_section(lines, 'summary', reader.summary, evidence, own, max)
      only = found.reject { |i| spellings(i).any? { |s| stands_in?(s, body) } }
      half = [max / 2, 1].max
      lines << "In the summary and the record but not in the handoff: #{only.length}. Most need no place in it."
      lines << "  #{only.first(half).map { |i| clip(i, 120) }.join(', ')}#{" (#{only.length - half} more)" if only.length > half}" if only.any?
    else
      lines << 'No summary was found after the compaction; only the handoff was compared.'
    end
    lines << ''
  end

  # The handoff of the segment: saved after the previous compaction and before this one.
  def handoff_between(found, previous, boundary)
    upto = Time.iso8601(boundary.at)
    from = previous && Time.iso8601(previous.at)
    found.find { |f| f[:written_at] <= upto && (from.nil? || f[:written_at] > from) }
  rescue ArgumentError
    raise H::Unreadable, 'the compaction has no readable time'
  end

  def run(argv)
    opts = { skip: 0 }
    OptionParser.new do |o|
      o.on('--session ID') { |v| opts[:session] = v }
      o.on('--data-dir DIR') { |v| ENV['KAIROS_DATA_DIR'] = v }
      o.on('--transcript FILE') { |v| opts[:transcript] = v }
      o.on('--skip N', Integer) { |v| opts[:skip] = v }
    end.parse!(argv)
    raise H::Unreadable, '--skip must not be negative' if opts[:skip].negative?

    sid = H.session_id({ 'session_id' => opts[:session] })
    dir = H.data_dir
    path = opts[:transcript].to_s
    raise H::Unreadable, 'the transcript cannot be read' unless File.file?(path) && File.readable?(path)

    tag = H.config[:tag]
    reader = Reader.new(sid, tag).read(path)
    boundary = reader.boundaries.last or raise H::Unreadable, 'the transcript records no compaction of this session'
    raise H::Unreadable, 'the transcript is of another session' if boundary.session && boundary.session != sid

    previous = reader.boundaries[-2]
    manager = H.l2(dir)
    found, = H.handoffs(manager, dir, tag, sid)
    handoff = handoff_between(found, previous, boundary) or
      raise H::Unreadable, 'no handoff of this session was saved between the previous compaction and this one'
    body = manager.get_context(handoff[:session], handoff[:name])&.content.to_s
    raise H::Unreadable, 'the handoff has no text' if body.strip.empty?

    followed = reader.mark_withdrawn!(boundary)
    # The text under test is no evidence for itself.
    texts = reader.texts.first(boundary.texts).reject { |t| t.saves == handoff[:name] }
    said = reader.statements[(previous ? previous.statements : 0)...boundary.statements]
    report(reader, boundary, said, Evidence.new(texts), handoff, body, sid, tag, opts[:skip], followed)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    puts CompactionHandoffCrosscheck.run(ARGV.dup)
  rescue H::Unreadable, OptionParser::ParseError => e
    puts "crosscheck could not run: #{e.message[0, 200]}. Nothing was compared."
    exit 1
  rescue StandardError, LoadError => e
    puts "crosscheck could not run: #{e.class}: #{e.message[0, 200]}. Nothing was compared."
    exit 1
  end
end
