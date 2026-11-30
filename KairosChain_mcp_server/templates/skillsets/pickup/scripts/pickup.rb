# frozen_string_literal: true

# pickup: the receiving half of the handoff SkillSet.
#
# Lists the L2 handoffs whose name, or whose recording session's name, carries
# the word the operator typed after /pickup, newest first, and marks the first
# one for reading when the word selected it through a name. Writes nothing.
#
#   ruby pickup.rb <<'PICKUP_WORDS'
#   <the operator's words, exactly as typed after /pickup>
#   PICKUP_WORDS
#
# Words may also come as arguments (a terminal, the tests). The last line of the
# output is always `selected: <L2 session>/<name>` or `selected: none`, and no
# other line starts with `selected:`.
# Exit status: 0 a list was printed, 2 the words were refused, 1 a fault.

require 'json'

module Pickup
  DEFAULT_LIMIT = 5
  BODY_MARK = '本文も'
  COUNT = /\A(\d+)件\z/
  DATE = /\A\d{8}\z/
  ASCII_WORD = /\A[a-z0-9]+\z/
  L2_NAME = /\A[A-Za-z0-9][A-Za-z0-9_.-]{0,200}\z/
  HANDOFF = 'handoff'
  CONTROL = /[\p{Cc}\p{Cf}\u2028\u2029]/
  SHOWN_MAX = 120

  class Refused < StandardError; end
  class Fault < StandardError; end

  Request = Struct.new(:query, :word, :body, :limit, keyword_init: true)
  Handoff = Struct.new(:session, :name, :path, :mtime, :name_words, :titles, :recorded, keyword_init: true)

  module_function

  # --- text ------------------------------------------------------------------

  def utf8(value)
    value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # Full-width letters, digits and spaces read as their ASCII forms.
  def normal(text)
    utf8(text).unicode_normalize(:nfkc)
  end

  # Lowercased, split at every character that is not a Unicode letter or
  # digit, eight-digit dates left out.
  def words(text)
    normal(text).downcase.split(/[^\p{L}\p{N}]+/).reject { |w| w.empty? || DATE.match?(w) }
  end

  # A handoff's own name also drops its fixed leading `handoff`, which every
  # name has. A session name keeps it.
  def name_words(name)
    list = words(name)
    list.first == HANDOFF ? list.drop(1) : list
  end

  # Text from a name or a word, made safe to print on one line.
  def shown(text)
    line = utf8(text).gsub(CONTROL, ' ').strip
    line.length > SHOWN_MAX ? "#{line[0, SHOWN_MAX]}…" : line
  end

  def quoted(list)
    list.map { |t| "\"#{shown(t)}\"" }.join(', ')
  end

  # --- the operator's words ----------------------------------------------------

  def parse(text)
    tokens = utf8(text).split(/[[:space:]]+/).reject(&:empty?)
    body = false
    counts = []
    queries = []
    tokens.each do |raw|
      token = normal(raw)
      if token == BODY_MARK then body = true
      elsif COUNT.match?(token) then counts << raw
      else queries << raw
      end
    end
    raise Refused, "one count only; received #{quoted(counts)}" if counts.size > 1
    raise Refused, "one word only; received #{quoted(queries)}" if queries.size > 1

    limit = counts.empty? ? DEFAULT_LIMIT : normal(counts.first)[COUNT, 1].to_i
    raise Refused, "a count is at least 1件; received #{quoted(counts)}" if limit < 1

    # The query word is compared whole: one that holds a separator, or that is
    # a date, is never a name word and so hits no name.
    query = queries.first
    Request.new(query: query, word: query && normal(query).downcase, body: body, limit: limit)
  end

  # --- where things are --------------------------------------------------------

  def skillset_dir
    File.expand_path('..', __dir__)
  end

  # The data directory this copy is installed in, unless KAIROS_DATA_DIR names
  # another one (the same rule as the handoff SkillSet's).
  def data_dir
    named = utf8(ENV['KAIROS_DATA_DIR'])
    named.empty? ? File.expand_path('../..', skillset_dir) : File.expand_path(named)
  end

  # --- L2 handoffs ---------------------------------------------------------------

  # Every regular file <context>/<L2 session>/<name>/<name>.md whose name starts
  # with handoff_ and that is really inside the context directory.
  def handoffs(data)
    context = File.join(data, 'context')
    raise Fault, "no L2 context directory at #{context}" unless File.directory?(context)

    inside = File.join(File.realpath(context), '')
    Dir.glob(File.join('*', 'handoff_*', 'handoff_*.md'), base: context).sort.filter_map do |rel|
      session, name, file = rel.split('/')
      next unless file == "#{name}.md" && L2_NAME.match?(session) && L2_NAME.match?(name)

      path = File.join(context, rel)
      next unless File.file?(path) && File.realpath(path).start_with?(inside)

      Handoff.new(session: session, name: name, path: path, mtime: File.mtime(path),
                  name_words: name_words(name), titles: [], recorded: false)
    rescue SystemCallError
      nil
    end
  rescue SystemCallError => e
    raise Fault, "L2 could not be listed: #{e.class}"
  end

  # --- session names (the handoff SkillSet's records and Claude Code formats) ----

  # Ties each recorded handoff to the names of the Claude Code sessions that
  # recorded it, through the handoff SkillSet's records
  # (storage/handoff/<session id>.json, handoffs[].l2_session and .name).
  # Returns how many of those record files could not be read, as a phrase.
  def tie_sessions!(list, data)
    dir = File.join(data, 'storage', 'handoff')
    return unreadable_records(0) unless File.directory?(dir)

    by_key = list.to_h { |h| [[h.session, h.name], h] }
    tied = Hash.new { |hash, sid| hash[sid] = [] }
    unreadable = 0
    Dir.children(dir).sort.each do |entry|
      sid = entry.delete_suffix('.json')
      next unless entry.end_with?('.json') && ClaudeCode.session_id?(sid)

      entries = record_entries(File.join(dir, entry))
      if entries.nil?
        unreadable += 1
        next
      end
      entries.each do |item|
        handoff = by_key[[item['l2_session'], item['name']]]
        next unless handoff

        handoff.recorded = true
        tied[sid] << handoff
      end
    end
    tied.each do |sid, handoffs|
      title = ClaudeCode.session_name(sid)
      handoffs.each { |h| h.titles |= [title] } if title
    end
    unreadable_records(unreadable)
  rescue SystemCallError
    "the handoff SkillSet's record files could not be read"
  end

  def unreadable_records(count)
    "#{count} of the handoff SkillSet's record files could not be read"
  end

  # The handoffs[] entries of one record file, or nil when it cannot be read.
  def record_entries(path)
    record = JSON.parse(File.read(path, encoding: 'UTF-8').scrub)
    return nil unless record.is_a?(Hash)

    Array(record['handoffs']).select { |item| item.is_a?(Hash) && item['name'].is_a?(String) && item['l2_session'].is_a?(String) }
  rescue JSON::ParserError, SystemCallError, EncodingError
    nil
  end

  # Claude Code's own formats, read here and nowhere else.
  module ClaudeCode
    SESSION_ID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

    module_function

    def session_id?(value)
      SESSION_ID.match?(value.to_s)
    end

    def config_dir
      named = Pickup.utf8(ENV['CLAUDE_CONFIG_DIR'])
      named.empty? ? File.join(Pickup.utf8(Dir.home), '.claude') : named
    end

    # The newest name the operator gave the session (claude -n, /rename), from
    # the custom-title rows of its transcript, wherever the session was started;
    # nil when the transcript is gone or holds none. Nothing else is taken.
    def session_name(sid)
      return nil unless session_id?(sid)

      projects = File.join(config_dir, 'projects')
      path = Dir.glob(File.join('*', "#{sid}.jsonl"), base: projects).map { |rel| File.join(projects, rel) }
                .select { |p| File.file?(p) }.max_by { |p| File.mtime(p) }
      return nil unless path

      name = nil
      File.foreach(path, encoding: 'UTF-8') do |line|
        next unless line.include?('"custom-title"')

        row = begin
          JSON.parse(line.scrub)
        rescue JSON::ParserError
          nil
        end
        next unless row.is_a?(Hash) && row['type'] == 'custom-title'

        title = row['customTitle']
        name = title if title.is_a?(String) && !title.strip.empty?
      end
      name
    rescue SystemCallError, EncodingError
      nil
    end
  end

  # --- search -----------------------------------------------------------------------

  # [handoff, [what it hit through]] for every hit.
  def hits(list, req)
    list.filter_map do |h|
      via = []
      via << 'name' if h.name_words.include?(req.word)
      via << 'session name' if h.titles.any? { |t| words(t).include?(req.word) }
      via << 'body' if req.body && body_hit?(h.path, req.word)
      [h, via] unless via.empty?
    end
  end

  # As a whole word when the query is ASCII letters and digits, anywhere
  # otherwise (Japanese text has no spaces between words).
  def body_hit?(path, word)
    text = normal(File.read(path, encoding: 'UTF-8').scrub).downcase
    return text.include?(word) unless ASCII_WORD.match?(word)

    text.match?(/(?<![a-z0-9])#{Regexp.escape(word)}(?![a-z0-9])/)
  rescue SystemCallError, EncodingError
    false
  end

  def newest_first(entries)
    entries.sort_by { |h, _| [-h.mtime.to_f, h.name, h.session] }
  end

  # --- the reply ---------------------------------------------------------------------

  def run(text, out)
    req = parse(text)
    data = data_dir
    list = handoffs(data)
    note = tie_sessions!(list, data)
    recorded = list.count(&:recorded)
    named = list.count { |h| h.recorded && !h.titles.empty? }
    session_line = "session names found for #{named} of #{recorded} recorded handoffs; #{note}"

    unless req.query
      out.puts "pickup: no word given; #{session_line}"
      return fallback(out, list, req)
    end

    searched = ['handoff names', 'session names'] + (req.body ? ['bodies'] : [])
    out.puts "pickup: word \"#{shown(req.query)}\"; searched #{searched.join(', ')} of #{list.size} handoffs; #{session_line}"
    found = newest_first(hits(list, req))
    if found.empty?
      out.puts "nothing hit#{req.body ? '' : ' (bodies were not searched; 本文も searches them)'}."
      return fallback(out, list, req)
    end

    out.puts "#{found.size} hit, newest first, showing #{[found.size, req.limit].min}" \
             "#{req.body ? '; searched with 本文も, so none is read: answer with a number' : ''}:"
    rows(out, found.first(req.limit))
    out.puts(req.body ? 'selected: none' : "selected: #{found.first[0].session}/#{found.first[0].name}")
  end

  def fallback(out, list, req)
    newest = newest_first(list.map { |h| [h, []] }).first(req.limit)
    if newest.empty?
      out.puts 'There is no handoff in L2.'
    else
      out.puts "The #{newest.size} newest handoffs, newest first; none is read: answer with a number:"
      rows(out, newest)
    end
    out.puts 'selected: none'
  end

  def rows(out, entries)
    entries.each_with_index do |(h, via), i|
      out.puts "  #{i + 1}. #{h.mtime.strftime('%Y-%m-%d %H:%M')}  #{h.name}"
      facts = ["L2 session #{h.session}"]
      facts << "session name #{h.titles.map { |t| shown(t) }.join(' / ')}" unless h.titles.empty?
      facts << "hit through #{via.join(', ')}" unless via.empty?
      out.puts "     #{facts.join('; ')}"
    end
  end

  def main(argv, stdin, out, err)
    text = argv.empty? ? utf8(stdin.read) : argv.map { |a| utf8(a) }.join(' ')
    run(text, out)
    0
  rescue Refused => e
    out.puts "pickup: #{e.message}. Nothing was searched."
    out.puts 'selected: none'
    2
  rescue Fault => e
    out.puts "pickup: #{e.message}"
    out.puts 'selected: none'
    1
  rescue StandardError => e
    err.puts "pickup: #{e.class}"
    out.puts 'selected: none'
    1
  end
end

exit Pickup.main(ARGV, $stdin, $stdout, $stderr) if $PROGRAM_NAME == __FILE__
