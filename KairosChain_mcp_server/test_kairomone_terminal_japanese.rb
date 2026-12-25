# frozen_string_literal: true

# The owner's three terminal rulings (the L0 re-baseline, the record of lost
# pieces, the restore of an unsigned archive) print one Japanese line for
# each fixed English sentence: directly under it, or for a prompt directly
# above it, so the English prompt stays the last thing printed before input.
# Night candidate bilingual-terminal-rulings (2026-12-10), a proposal beyond
# owner idea 5 (「解説文も含めて自然な日本語、英語になるようにお願いします。」),
# offered for the owner to adopt or drop.
#
# A Japanese line carries only generated values (the typed code, a run ID, a
# block index, a count), never a name, reason, path or archive text. The
# English lines, the typed code, what is recorded and the printed JSON do not
# change. All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require 'stringio'
require 'pty'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneTerminalJapaneseTest < Minitest::Test
  include Kairomone09Support # 08's fixtures, plus one_cycle and archive_of(path)

  CLI = File.expand_path('templates/skillsets/kairomone/scripts/kairomone.rb', __dir__)
  CODE = 'k7m3xp'
  NAME = 'Alpha'
  REASON = 'synthetic upgrade'
  JAPANESE = /[\p{Hiragana}\p{Katakana}\p{Han}]/

  # Each pair: the English line as printed before this change, then the
  # Japanese line that now follows it.
  UNCHANGED = ['Nothing to re-baseline: host L0 matches the baseline in force. Nothing was recorded.',
               '受け入れ直すものはありません。ホストの L0 は、いまの基準と同じです。何も記録していません。'].freeze
  NOT_LIVE = ['Growth:   no run is live. A re-baseline never revives an ended run.',
              '動いている学習はありません。基準を受け入れ直しても、終わった学習は再開しません。'].freeze
  RECORDS = ["This records, on this Kairomone's own ledger, that you accept the host L0 above as its reference.",
             '上のホストの L0 を基準として受け入れたことを、この Kairomone 自身の記録帳に記録します。'].freeze
  NO_COPY = ['It does not copy, install or change any L0 file.',
             'L0 のファイルを写したり、インストールしたり、変えたりはしません。'].freeze
  CANCELLED = ['Cancelled. Nothing was recorded.', '取り消しました。何も記録していません。'].freeze
  RULING_PROMPT = "この判断を記録するには #{CODE} と入力してください。ほかの入力では取り消しになります。".freeze
  LOST_PROMPT = "上に挙げたファイルを失われたものとして記録するには #{CODE} と入力してください。ほかの入力では取り消しになります。".freeze
  UNSIGNED = 'このバックアップは、このホストの鍵で署名されていません。'
  RESTORE_CANCELLED = '取り消しました。何も復元していません。'
  # The console's label for the lifetime count (console.html:549), which it
  # shows as 不明 when the count cannot be established (console.html:2694-2700).
  LIFETIME_LABEL = 'これまでに学習した回数'

  # The line under 'Own growth cycles: N — …'. N counts the cycles the
  # archive's records establish as this individual's own, as the English line
  # does, which is not the lifetime count when that is unknown. The archive is
  # not signed by this host, so the label says whose count it is and claims no
  # check (review of 2026-12-13, P1 6).
  def growth_line(n) = "このバックアップの記録にある、自分で学んだ回数: #{n} 回。各回の題名、まとめ、見つけたこと、出どころのアドレスは、" \
                       '人に見せるために作るスナップショットのページに載ります。'

  # A tty_in that must not be read: the prompt is never shown.
  class NeverRead
    def gets = raise('the code prompt must not be shown')
  end

  def setup = fresh_host
  def teardown = FileUtils.remove_entry_secure(@host)

  # Lines as the terminal shows them. A StringIO has no echo, so a prompt and
  # the line printed after the answer share one line; a pty ends lines with \r\n.
  def lines_of(text) = text.dup.force_encoding(Encoding::UTF_8).split(/\r?\n/)

  def rule(store, typed:, tty_in: nil)
    out = StringIO.new
    result = store.rebaseline_l0_interactive(tty_in: tty_in || StringIO.new("#{typed}\n"), tty_out: out, reason: REASON, nonce: CODE)
    [result, out.string]
  end

  # The index of the line that is the English sentence, or that ends with it
  # after a prompt (no echo).
  def index_of(lines, english)
    i = lines.index { |l| l == english || l.end_with?("(anything else cancels): #{english}") }
    assert i, "#{english.inspect} is not printed: #{lines.inspect}"
    i
  end

  def assert_followed(lines, english, japanese)
    assert_equal japanese, lines[index_of(lines, english) + 1], "the line after #{english.inspect}"
  end

  # The English prompt's line, whose line above is the Japanese prompt.
  def prompt_index(lines, english_start, japanese)
    i = lines.index { |l| l.start_with?(english_start) }
    assert i, "#{english_start.inspect} is not printed: #{lines.inspect}"
    assert_equal japanese, (lines[i - 1] if i.positive?), "the line above #{english_start.inspect}"
    i
  end

  # Nothing printed needed escaping, and no stored text reached a Japanese line.
  def assert_only_generated_values(text, *stored)
    text = text.dup.force_encoding(Encoding::UTF_8)
    refute_includes text, '\\u', 'no line was escaped'
    lines_of(text).grep(JAPANESE).each { |line| stored.each { |s| refute_includes line, s, line } }
  end

  def change_l0 = File.write(File.join(@host, 'skills/kairos.md'), '# synthetic philosophy v2')

  # 1
  def test_an_unchanged_l0_says_so_in_japanese_too
    alpha = make('alpha', NAME)
    result, out = rule(alpha, typed: nil, tty_in: NeverRead.new)
    assert_equal 'unchanged', result[:reason]
    assert_followed lines_of(out), *UNCHANGED
    assert_only_generated_values out, NAME, REASON
  end

  # 2
  def test_a_wrong_code_shows_each_fixed_line_in_japanese_and_records_nothing
    alpha = make('alpha', NAME)
    change_l0
    blocks = alpha.chain.chain.length
    [CODE[0, 4], "#{CODE}x"].each { |near| assert_equal 'nonce_mismatch', rule(alpha, typed: near)[0][:reason], 'the code is compared whole' }
    result, out = rule(alpha, typed: 'nope00')
    assert_equal({ success: false, recorded: false, reason: 'nonce_mismatch' }, result)
    assert_equal blocks, alpha.chain.chain.length
    lines = lines_of(out)
    [NOT_LIVE, RECORDS, NO_COPY, CANCELLED].each { |english, japanese| assert_followed lines, english, japanese }
    prompt = prompt_index(lines, "Type #{CODE} to record this ruling", RULING_PROMPT)
    assert_includes lines[prompt - 1], CODE
    assert_only_generated_values out, NAME, REASON
  end

  # 3
  def test_the_right_code_records_the_same_event_and_says_so_in_japanese
    alpha = make('alpha', NAME)
    change_l0
    result, out = rule(alpha, typed: CODE)
    assert result[:recorded]
    assert_followed lines_of(out), "Recorded as block ##{result[:block]} on the dedicated Kairomone ledger.",
                    "この Kairomone 専用の記録帳に、ブロック ##{result[:block]} として記録しました。"
    refute_includes out, '取り消しました'
    event = JSON.parse(alpha.chain.chain.last.data.first)
    assert_equal Kairomone::Instance::REBASELINE_KEYS.sort, event.keys.sort
    refute_match JAPANESE, JSON.generate(event), 'the record holds no Japanese'
    assert_only_generated_values out, NAME, REASON
  end

  # 4
  def test_a_live_run_is_named_in_the_japanese_growth_line
    alpha = make('alpha', NAME)
    run = alpha.autonomy.run_start(owner_words: 'Synthetic owner words', cycles: 3)
    change_l0
    result, out = rule(alpha, typed: 'nope00')
    refute result[:recorded]
    lines = lines_of(out)
    i = lines.index { |l| l.start_with?("Growth:   run #{run[:run_id]} is live;") }
    assert i, lines.inspect
    assert_equal "学習 #{run[:run_id]} が動いています。ホストの L0 が、この学習を始めたときの基準と違います。" \
                 'そのため、この学習は次に進もうとしたときに終わります。基準を受け入れ直しても、終わった学習は再開しません。', lines[i + 1]
    [lines[i], lines[i + 1]].each { |line| refute_includes line, '段階', 'a run step is not a growth stage' }
    assert_only_generated_values out, NAME, REASON, 'Synthetic owner words'
  end

  # 5
  def test_recording_lost_pieces_shows_the_japanese_prompt_cancel_and_record
    alpha = make('alpha', NAME)
    sha = alpha.current_profile_piece[:sha256]
    File.delete(File.join(alpha.root, "profile/#{sha}.json"))
    reason = 'Lost in a disk failure'
    refused_out = StringIO.new
    refused = alpha.record_missing_interactive(pieces: [{ kind: 'profile', sha256: sha }], reason: reason,
                                               tty_in: StringIO.new("nope00\n"), tty_out: refused_out, nonce: CODE)
    refute refused[:recorded]
    lines = lines_of(refused_out.string)
    prompt = prompt_index(lines, "Type #{CODE} to record these pieces as lost", LOST_PROMPT)
    assert_equal "Type #{CODE} to record these pieces as lost (anything else cancels): #{CANCELLED[0]}", lines[prompt]
    assert_equal CANCELLED[1], lines[prompt + 1]
    assert_only_generated_values refused_out.string, NAME, reason
    recorded_out = StringIO.new
    recorded = alpha.record_missing_interactive(pieces: [{ kind: 'profile', sha256: sha }], reason: reason,
                                                tty_in: StringIO.new("#{CODE}\n"), tty_out: recorded_out, nonce: CODE)
    assert recorded[:recorded]
    assert_followed lines_of(recorded_out.string), "Recorded as block ##{recorded[:block]}.", "ブロック ##{recorded[:block]} として記録しました。"
    refute_includes recorded_out.string, '取り消しました'
    assert_only_generated_values recorded_out.string, NAME, reason
  end

  # 6
  def test_the_unsigned_summary_carries_the_japanese_header_growth_and_missing_lines
    alpha = make('alpha', NAME)
    alpha.create_knowledge(id: 'owned', title: 'An owner-written title', content: 'Body')
    archive = archive_of(alpha.create_backup[:path])
    archive.delete('signature') # as from another machine
    shown = nil
    assert_raises(Kairomone::Error) { Kairomone::Host.new.restore(JSON.generate(archive), trust: ->(lines) { shown = lines; false }, listing_id: 'copy') }
    assert_match(/, not signed by this host\z/, shown[0])
    assert_equal UNSIGNED, shown[1]
    i = shown.index { |l| l.start_with?('Own growth cycles: ') }
    cycles = shown[i][/\AOwn growth cycles: (\d+) /, 1]
    assert_equal growth_line(cycles), shown[i + 1]
    refute_match(/確かめられた|確認済み/, shown.join, 'nothing in an unsigned summary sounds checked')
    assert_equal 1, shown.count { |l| l.include?('An owner-written title') }, 'archive text is shown once'
    assert_only_generated_values shown.join("\n"), NAME, 'An owner-written title'
    lacking = alpha.restore_summary({ 'version' => 3, 'manifest_sha256' => 'a' * 64 }, [{ 'kind' => 'profile', 'sha256' => 'b' * 64 }])
    assert_equal ['Accepted pieces this archive lacks (restored without them): 1',
                  'このバックアップに入っていない、受け入れた絵やプロフィールなどのファイル: 1 個。それらが無いまま復元します。'], lacking.last(2)
    complete = alpha.restore_summary({ 'version' => 3, 'manifest_sha256' => 'a' * 64 }, [])
    refute(complete.any? { |l| l.include?('Accepted pieces this archive lacks') || l.include?('このバックアップに入っていない') })
  end

  # 7
  def test_the_terminal_restore_prints_the_japanese_prompt_above_the_english_and_cancels_in_both
    alpha = make('alpha', NAME)
    archive = archive_of(alpha.create_backup[:path])
    archive.delete('signature') # as from another machine
    Dir.mktmpdir('kairomone-terminal-ja-') do |other|
      FileUtils.cp_r(File.join(@host, 'skills'), other)
      FileUtils.mkdir_p(File.join(other, 'kairomone-inbox'))
      File.write(File.join(other, 'kairomone-inbox/moved.kairomone.json'), JSON.generate(archive))
      at_tty = lambda do |answer, env = {}|
        output = +''
        code = nil
        PTY.spawn({ 'KAIROS_DATA_DIR' => other }.merge(env), RbConfig.ruby, '-I', File.expand_path('lib', __dir__), CLI,
                  'backup', 'restore-new', '--file', 'moved.kairomone.json', '--dot-id', 'alpha') do |reader, writer, pid|
          begin
            output << reader.readpartial(4096) until output =~ /Type (\w{6}) to restore/
            code = Regexp.last_match(1)
            writer.puts(answer.call(code))
            loop { output << reader.readpartial(4096) }
          rescue Errno::EIO, EOFError
            nil
          end
          Process.wait(pid)
        end
        [output.dup.force_encoding(Encoding::UTF_8), code]
      end
      cancelled_at = lambda do |env, answer = ->(_code) { 'wrong' }|
        output, code = at_tty.call(answer, env)
        lines = lines_of(output)
        prompt = prompt_index(lines, "Type #{code} to restore this archive as a new Kairomone",
                              "このバックアップを新しい Kairomone として復元するには #{code} と入力してください。ほかの入力では取り消しになります。")
        assert_equal RESTORE_CANCELLED, lines[prompt + 1], 'the Japanese cancel follows the answer'
        assert_includes output, 'Cancelled. Nothing was restored.'
        assert_includes output, UNSIGNED
        assert_only_generated_values output, NAME
        assert_empty Kairomone::Host.new(host_root: other).listing
      end
      cancelled_at.call({})
      # The C locale (cron, launchd) writes the same lines: Ruby does not
      # transcode what it writes when no internal encoding is set.
      cancelled_at.call({ 'LC_ALL' => 'C', 'LANG' => 'C' })
      # The code is compared whole (review of 2026-12-13, P1 9): its first four
      # characters, and the code with one character more, both cancel.
      cancelled_at.call({}, ->(code) { code[0, 4] })
      cancelled_at.call({}, ->(code) { "#{code}x" })
      restored, = at_tty.call(->(code) { code })
      refute_includes restored, '取り消しました'
      assert_includes restored, '"trust": "owner_confirmed"'
      assert_only_generated_values restored, NAME
      assert_equal ['alpha'], Kairomone::Host.new(host_root: other).listing.map { |l| l[:listing_id] }
    end
  end

  # 9 (review round 1). The growth line's count is the cycles established as
  # this individual's own (backup.rb restore_summary: own_growth_entries drops
  # own_growth's :unknown), which is the lifetime count only when that count is
  # known. Fixture of test_kairomone_09_learned.rb:230-237: the 0.6 growth state
  # cannot be read, so the console shows 不明 under its lifetime label, while
  # this screen counts the one 0.8 cycle it can establish, in both languages.
  def test_the_growth_line_counts_the_established_cycles_under_its_own_label
    legacy = KairomoneLegacyFixture.slot!(@host, dot_id: 'old_one', display_name: 'Old one')
    one_cycle(legacy, 'new_one')
    File.write(File.join(legacy.root, 'growth/state.json'), '{"schema_version": 1, "unexpected": true}')
    status = legacy.status[:growth]
    assert_equal [nil, 1], [status['lifetime_cycles'], status.dig('lifetime_unknown', 'at_least')], 'the lifetime count is unknown'
    archive = archive_of(legacy.create_backup[:path])
    archive.delete('signature') # as from another machine
    shown = nil
    assert_raises(Kairomone::Error) { Kairomone::Host.new.restore(JSON.generate(archive), trust: ->(lines) { shown = lines; false }, listing_id: 'copy') }
    i = shown.index { |l| l.start_with?('Own growth cycles: ') }
    assert_match(/\AOwn growth cycles: 1 — /, shown[i], 'the English line counts the established cycle, as before')
    assert_equal growth_line(1), shown[i + 1]
    refute(shown.any? { |l| l.start_with?(LIFETIME_LABEL) }, "no line borrows the console's label for the lifetime count")
    assert_only_generated_values shown.join("\n"), 'Old one'
  end
end
