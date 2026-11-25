# frozen_string_literal: true

# Kairomone garden page, a static reading of the console page (design
# log/kairomone_garden_20261123/garden_page_design_20261125.md §3, §4, §5.4,
# §8, §9.3):
#
#   - the per-kind pivot and motion of the moving part are written once, in a
#     .k-<kind> rule, and agree with §5.4, which this file holds as its data;
#   - the script writes no style, the new ids sit in their containers, the
#     jump buttons name only the fixed targets and no link uses a fragment;
#   - one column caps the content at 760 px and nothing gives the held box
#     another containing block; motion stops under reduced motion;
#   - the consent text, the alerts and the visible statement that buttons only
#     place text are never folded (Inv 4);
#   - the plain-Japanese table is two JSON values in a fixed shape, its rows
#     are the design's, its sentences claim no more than Inv 10 allows, and
#     the stale-table guard of the fixture still finds every anchor in the
#     package as many times as it says.
#
# Written from the design memo, not from the page it judges. How the page
# applies the table is driven in assets/test_console_logic.mjs, and how it
# lays out in Chromium in assets/test_console_browser.mjs.
require 'minitest/autorun'
require 'json'

class KairomoneGardenPageTest < Minitest::Test
  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  PAGE = File.join(PACKAGE, 'assets', 'console.html')
  FIXTURE = File.join(PACKAGE, 'assets', 'fixtures', 'plain_samples.json')
  MANIFEST = File.join(PACKAGE, 'templates', 'starters', 'layers.json')

  # §5.4: the moving part's pivot in the 200 x 200 frame and its motion, per kind.
  PIVOTS = {
    'animal' => [134, 150, 'wag'], 'plant' => [99, 66, 'flutter'], 'insect' => [100, 70, 'flutter'], 'human' => [98, 72, 'flutter'],
    'imaginary' => [167, 104, 'wag'], 'stone' => [104, 68, 'flutter'], 'angel' => [100, 125, 'flap'], 'monster' => [100, 72, 'flutter']
  }.freeze
  JUMP_TARGETS = %w[convo wait learn record top].freeze
  CHANNELS = %w[text refused reason turn exit tool].freeze
  CLASSES = %w[refusal fault written_pending other].freeze
  # §8, the rows in table order (the order matching takes): id => [channel, class, jump].
  ROWS = {
    'P1' => %w[text written_pending], 'P2' => %w[text written_pending], 'P3' => %w[text written_pending], 'P4' => %w[text written_pending],
    'P5' => %w[text written_pending], 'P6' => %w[text written_pending], 'P7' => %w[text written_pending],
    'P8' => %w[text written_pending record], 'P9' => %w[text written_pending record], 'P10' => %w[text written_pending],
    'P11' => %w[text written_pending], 'P12' => %w[text written_pending], 'P13' => %w[text written_pending],
    'N1' => %w[text fault], 'N2' => %w[text fault], 'N3' => %w[text refusal], 'N4' => %w[text other], 'N5' => %w[text refusal],
    'N6' => %w[text refusal], 'N7' => %w[text refusal], 'N8' => %w[text other], 'N9' => %w[text refusal], 'N10' => %w[text fault],
    'N12' => %w[text other], 'N13' => %w[text fault], 'N16' => %w[text other], 'N17' => %w[text other], 'N18' => %w[text other],
    'N19' => %w[text fault], 'N20' => %w[text fault], 'N22' => %w[text other], 'N23' => %w[text other], 'N24' => %w[text other],
    'D1' => %w[refused refusal], 'D2' => %w[refused refusal], 'D3' => %w[refused refusal],
    'G1' => %w[refused refusal], 'G2' => %w[refused refusal], 'G3' => %w[refused refusal], 'G4' => %w[refused refusal],
    'C1' => %w[reason refusal], 'C2' => %w[reason refusal], 'C3' => %w[reason refusal], 'C4' => %w[reason refusal],
    'C5' => %w[reason refusal], 'C6' => %w[reason fault], 'C7' => %w[reason refusal], 'C8' => %w[reason refusal],
    'T1' => %w[turn other], 'T2' => %w[turn fault], 'T3' => %w[turn other], 'T4' => %w[turn fault], 'X1' => %w[exit fault],
    'K1' => %w[text refusal], 'K2' => %w[text refusal], 'K3a' => %w[text other], 'K3' => %w[text other], 'K10' => %w[text refusal],
    'K16' => %w[text refusal], 'L3' => %w[text other], 'L4' => %w[text refusal], 'L5' => %w[text fault], 'L6' => %w[text other],
    'F1' => %w[text fault record], 'F3' => %w[text fault record], 'F4' => %w[text fault], 'F5' => %w[text fault],
    'B3' => %w[text fault], 'B6' => %w[text refusal], 'B7' => %w[text fault record], 'E5' => %w[text refusal], 'E7' => %w[text refusal],
    'Q1' => %w[text refusal wait], 'Q3' => %w[text fault], 'A2' => %w[text fault], 'A4' => %w[text refusal],
    'G10' => %w[text refusal], 'G12' => %w[text refusal], 'G13' => %w[text refusal], 'G14' => %w[text other], 'G17' => %w[text refusal],
    'G18' => %w[text refusal], 'G23' => %w[text refusal], 'G24' => %w[text fault], 'G15' => %w[text other], 'N30' => %w[text refusal],
    'M3' => %w[text refusal], 'M5' => %w[text refusal], 'M7' => %w[text refusal], 'O1' => %w[text other], 'O2' => %w[text other],
    'Z1' => %w[tool refusal], 'Z2' => %w[tool refusal], 'Z3' => %w[tool refusal]
  }.freeze
  FALLBACKS = { 'P0' => %w[written_pending], 'Z9' => %w[other record], 'Z8' => %w[fault], 'D0' => %w[refusal], 'N0' => %w[other] }.freeze
  # Inv 10 and §8 "What a sentence may say": who may say that nothing ran, changed or was exported, and who
  # may mention doing it again without first asking for a check.
  NOTHING = /何も(?:実行されていません|変わっていません|書き出していません)/
  MAY_SAY_NOTHING = %w[N1 N2 N3 N5 N6 N9 D1 D2 D3 G1 G2 G4 C5 K1 K2 E5 E7].freeze
  REPEAT = /もう一度(?!届)|頼み直|送り直|打ち直/ # 「もう一度届きました」 reports a repeat, it does not suggest one
  CHECK_FIRST = %w[N16 N17 N20 C6 T2].freeze
  REPEAT_WITHOUT_CHECK = %w[K1 N7 N10 N12 N13 C1 C3 C4 N30].freeze

  def html = @html ||= File.read(PAGE)
  def css = @css ||= html[%r{<style>(.*?)</style>}m, 1].gsub(%r{/\*.*?\*/}m, '')
  def script = @script ||= html[%r{<script>(.*)</script>}m, 1]
  def markup = @markup ||= html.sub(%r{<script>.*</script>}m, '').sub(%r{<style>.*</style>}m, '')
  def fixture = @fixture ||= JSON.parse(File.read(FIXTURE))

  # The style sheet outside every @media block, and the body of each block by its condition (as
  # test_kairomone_09_owner_layout.rb reads it).
  def split_css
    @split_css ||= begin
      top = +''
      media = {}
      rest = css.dup
      until rest.empty?
        at = rest.index('@media')
        if at.nil?
          top << rest
          break
        end
        top << rest[0...at]
        open = rest.index('{', at)
        depth = 0
        close = (open...rest.length).find do |i|
          depth += 1 if rest[i] == '{'
          depth -= 1 if rest[i] == '}'
          depth.zero?
        end
        media[rest[at + 6...open].strip] = rest[open + 1...close]
        rest = rest[close + 1..]
      end
      [top, media]
    end
  end

  # The declarations of the rules whose selector list names +selector+, later ones winning.
  def declarations(sheet, selector)
    found = {}
    sheet.scan(/([^{}]+)\{([^{}]*)\}/) do |selectors, body|
      next unless selectors.split(',').map(&:strip).include?(selector)

      body.split(';').each do |pair|
        name, value = pair.split(':', 2)
        found[name.strip] = value.strip if value
      end
    end
    found
  end

  # Every rule anywhere in the sheet, media blocks included: [selector list, declarations].
  def all_rules
    css.scan(/([^{}]+)\{([^{}]*)\}/).map do |selectors, body|
      [selectors.strip, body.split(';').filter_map { |pair| pair.split(':', 2).map(&:strip) if pair.include?(':') }.to_h]
    end
  end

  def one_column
    _, media = split_css
    media.keys.find { |k| k.start_with?('not all and ') } or flunk 'no one-column rule'
  end

  def three_columns
    _, media = split_css
    media.keys.find { |k| k.match?(/\A\(min-width:\d+px\) and \(min-height:\d+px\)\z/) } or flunk 'no three-column rule'
  end

  # The JSON value after +name+ = in +text+, read by bracket depth outside strings.
  def json_after(text, name)
    at = text =~ /\bvar #{Regexp.escape(name)}\s*=\s*/ or flunk "no var #{name}"
    start = at + Regexp.last_match(0).length
    flunk "var #{name} is not a JSON array or object" unless '[{'.include?(text[start])
    depth = 0
    quoted = escaped = false
    (start...text.length).each do |i|
      c = text[i]
      if quoted
        if escaped then escaped = false
        elsif c == '\\' then escaped = true
        elsif c == '"' then quoted = false
        end
      elsif c == '"' then quoted = true
      elsif '[{'.include?(c) then depth += 1
      elsif ']}'.include?(c)
        depth -= 1
        return JSON.parse(text[start..i]) if depth.zero?
      end
    end
    flunk "var #{name} does not close"
  end

  def table_section
    assert_equal [1, 1], [script.scan('// plain-table:begin').length, script.scan('// plain-table:end').length], 'one pair of markers'
    script[%r{// plain-table:begin(.*?)// plain-table:end}m, 1] or flunk 'the markers are out of order'
  end

  def plain = @plain ||= json_after(table_section, 'PLAIN')
  def fallback = @fallback ||= json_after(table_section, 'PLAIN_FALLBACK')
  def sentence(id) = (row = plain.find { |r| r[0] == id }) ? row[4] : fallback.fetch(id)[1]

  # Whether +index+ in the markup lies inside an open <details>.
  def folded?(index)
    before = markup[0...index]
    before.scan(/<details\b/).length > before.scan(%r{</details>}).length
  end

  def container(klass) = markup[%r{<aside class="#{klass}".*?</aside>}m] || flunk("no aside.#{klass}")

  # --- motion and the moving part ------------------------------------------------

  def test_each_kinds_pivot_and_motion_are_written_once_and_agree_with_the_design
    top, = split_css
    kinds = JSON.parse(File.read(MANIFEST))['kinds'].keys
    assert_equal PIVOTS.keys.sort, kinds.sort, 'the design names a pivot for every kind the manifest lists'
    kinds.each do |kind|
      x, y, motion = PIVOTS.fetch(kind)
      rule = declarations(top, ".k-#{kind} .wiggle")
      origin = rule['transform-origin'] or flunk "no .k-#{kind} .wiggle rule with a transform-origin"
      assert_equal [x / 2.0, y / 2.0], origin.split.map { |v| Float(v[/\A(-?\d+(?:\.\d+)?)%\z/, 1] || flunk("#{kind}: not a percentage: #{v}")) },
                   "#{kind}: the pivot (#{x},#{y}) is #{x / 2.0}% #{y / 2.0}%"
      assert_equal motion, rule.fetch('animation').split.first, "#{kind}: the motion"
      assert_match(/@keyframes #{motion}\s*\{/, css, "#{kind}: #{motion} has its keyframes")
    end
    all_rules.each do |selectors, body|
      next unless body.key?('animation') || body.key?('animation-name')

      selectors.split(',').map(&:strip).select { |s| s.include?('.wiggle') }.each do |s|
        assert_match(/\A\.k-[a-z]+ \.wiggle\z/, s, 'the wiggle group moves only by its kind\'s rule') unless body.values.all? { |v| v.start_with?('none') }
      end
    end
    %w[sway bob].each { |frames| assert_match(/@keyframes #{frames}\s*\{/, css, "#{frames} stays") }
  end

  def test_nothing_animates_under_reduced_motion
    _, media = split_css
    block = media['(prefers-reduced-motion:reduce)'] or flunk 'no reduced-motion rule'
    stop = declarations(block, '*')
    assert_equal ['none!important', 'none!important', 'auto!important'], stop.values_at('animation', 'transition', 'scroll-behavior')
    %w[*::before *::after].each { |s| assert_equal 'none!important', declarations(block, s)['animation'], s }
    assert_equal 1, css.scan('prefers-reduced-motion').length, 'one rule, which covers the whole page'
  end

  # --- script and markup -----------------------------------------------------------

  def test_the_script_writes_no_style
    refute_match(/\.style\b/, script, 'no style property is read or written: pivots and motion come by class')
    refute_match(/setAttribute\(\s*['"]style['"]/, script)
    refute_match(/cssText/, script)
  end

  def test_the_new_ids_stay_in_their_containers
    left = container('left')
    %w[figure st-stages st-now wait-note wardrobe wear-head wear-neck wear-tint wear-reset data-dir session-info art st-form st-warn].each do |id|
      assert_includes left, "id=\"#{id}\"", "##{id} is in aside.left"
    end
    header = markup[%r{<header\b.*?</header>}m] or flunk 'no header'
    %w[data-dir session-info].each { |id| refute_includes header, "id=\"#{id}\"", "##{id} moved out of the header" }
    %w[kairomone-name kairomone-select kairomone-id mode-badge conn].each { |id| assert_includes header, "id=\"#{id}\"", "##{id} stays in the header" }
    assert_equal 1, markup.scan('<section class="convo"').length, 'the conversation section is found by its class'
  end

  def test_jump_buttons_name_only_the_fixed_targets_and_no_link_uses_a_fragment
    refute_includes html, 'href="#', 'the page fragment carries the bootstrap token'
    targets = markup.scan(/data-jump="([^"]*)"/).flatten
    refute_empty targets
    assert_empty targets - JUMP_TARGETS, 'every jump target is in the fixed table'
    header = markup[%r{<header\b.*?</header>}m]
    row = header.scan(%r{<button\b[^>]*class="[^"]*\bjump\b[^"]*"[^>]*>(.*?)</button>}m).flatten.map { |t| t.gsub(/<[^>]+>/, '').strip }
    assert_equal %w[会話 案 学習 記録], row.map { |t| t.split.first }, 'the row of four in the header'
    assert_equal %w[convo wait learn record], header.scan(/<button\b[^>]*data-jump="([^"]*)"/).flatten
    note = markup[/<[^>]*\bid="wait-note"[^>]*>/] or flunk 'no #wait-note'
    assert_match(/\A<button\b/, note)
    assert_match(/data-jump="wait"/, note)
    assert_match(/class="[^"]*\bjump\b/, note)
    assert_match(/data-jump="top"/, markup, 'the footer goes back to the top')
    PLAIN_JUMPS.each { |jump| assert_includes JUMP_TARGETS, jump }
  end
  PLAIN_JUMPS = %w[record wait].freeze

  def test_one_column_caps_the_content_and_nothing_gives_the_held_box_another_containing_block
    _, media = split_css
    one = media[one_column]
    %w[.top .layout .foot].each do |selector|
      rule = declarations(one, selector)
      assert_equal '760px', rule['max-width'], "#{selector} is capped at 760 px in one column"
      assert_equal 'auto', rule['margin-inline'], "#{selector} is centred"
    end
    held = %w[app layout convo left side]
    all_rules.each do |selectors, body|
      selectors.split(',').map(&:strip).each do |s|
        last = s.split(/\s+|>|\+|~/).reject(&:empty?).last.to_s
        next unless held.any? { |k| last.match?(/\.#{k}(?![\w-])/) }

        %w[transform filter contain will-change].each do |property|
          refute body.key?(property) && body[property] != 'none', "#{s} sets #{property}: the held box would be fixed to it, not to the window"
        end
      end
    end
  end

  def test_elements_of_one_layout_are_hidden_in_the_other
    top, media = split_css
    assert_equal 'none!important', declarations(top, '[hidden]')['display'], 'hidden wins over every display rule (the wear items rely on it)'
    assert_equal 'none', declarations(top, '.foot')['display'], 'the footer is one column only'
    refute_equal 'none', declarations(media[one_column], '.foot').fetch('display', 'none')
    assert_equal 'none', declarations(top, '.kbd-hint')['display'], 'the shortcut sentence is three columns only'
    refute_equal 'none', declarations(media[three_columns], '.kbd-hint').fetch('display', 'none')
  end

  def test_consent_alerts_and_the_place_only_statement_are_never_folded
    {
      /class="[^"]*\bmode-help\b/ => 'the mode\'s consent text', /class="[^"]*\bpending-help\b/ => 'the waiting requests\' consent text',
      /id="st-warn"/ => 'the alerts', /<p class="[^"]*\bhint\b/ => 'the statement that buttons only place text', /id="mode-badge"/ => 'the mode',
      /id="conn"/ => 'the connection', /id="pending"/ => 'the waiting requests', /この画面が書かないもの/ => 'what the page never writes'
    }.each do |needle, what|
      at = markup =~ needle or flunk "#{what} (#{needle.source}) is not in the page"
      refute folded?(at), "#{what} is in view, not folded"
    end
    hint = markup[%r{<p class="[^"]*\bhint\b[^"]*">(.*?)</p>}m, 1].to_s.gsub(/<[^>]+>/, '')
    assert_match(/置くだけ/, hint, 'it says the buttons only place text')
    assert_match(/送るのはあなた/, hint, 'and that the owner sends')
    refute_match(/左右のパネル/, hint, 'not untrue in one column')
    weak = markup.scan(%r{<summary\b[^>]*>(.*?)</summary>}m).flatten.map { |t| t.gsub(/<[^>]+>/, '') }.find { |t| t.include?('この画面の弱さ') } or
      flunk 'the weaknesses fold has no summary naming it'
    assert_match(/シェル/, weak, 'its summary names the riskiest weakness, the shell')
    assert_includes markup, 'l0 rebaseline', 'the terminal step stays in the page'
  end

  # --- the plain-Japanese table ------------------------------------------------------

  def test_the_table_is_two_json_values_of_a_fixed_shape
    assert_kind_of Array, plain
    assert_kind_of Hash, fallback
    plain.each do |row|
      assert_includes [5, 6], row.length, row.inspect
      id, channel, pattern, klass, japanese, jump = row
      assert_includes CHANNELS, channel, id
      assert_includes CLASSES, klass, id
      assert pattern.is_a?(String) && !pattern.empty?, "#{id} has a pattern"
      assert japanese.is_a?(String) && !japanese.empty?, "#{id} has a sentence"
      assert_includes %w[record wait], jump, id if row.length == 6
    end
    fallback.each do |id, line|
      assert_includes [2, 3], line.length, "#{id} is [class, japanese, jump?] with no pattern"
      assert_includes CLASSES, line[0], id
      assert line[1].is_a?(String) && !line[1].empty?, id
      assert_includes %w[record wait], line[2], id if line.length == 3
    end
    ids = plain.map(&:first) + fallback.keys
    assert_equal ids.uniq, ids, 'ids are unique'
  end

  def test_the_rows_and_fallback_lines_are_the_designs_in_its_order
    assert_equal ROWS.keys, plain.map(&:first), 'the 94 rows, in the order matching takes them'
    plain.each { |id, channel, _pattern, klass, _japanese, jump| assert_equal ROWS[id], [channel, klass, jump].compact, id }
    assert_equal FALLBACKS.keys.sort, fallback.keys.sort
    fallback.each { |id, (klass, _japanese, jump)| assert_equal FALLBACKS[id], [klass, jump].compact, id }
    refute_includes plain.map(&:first), 'C11', 'a refusal word no row names is shown as today'
    plain.select { |r| r[1] == 'reason' }.each { |id, _, pattern| assert_match(/\A\^\(?[a-z_|]+\)?\$\z/, pattern.delete('\\'), "#{id} matches exact words only") }
    plain.select { |r| r[1] == 'tool' }.each { |id, _, pattern| assert pattern.start_with?('^'), "#{id} is anchored at the start" }
  end

  def test_every_pattern_compiles_and_no_row_says_dot
    plain.each do |row|
      Regexp.new(row[2])
    rescue RegexpError => e
      flunk "#{row[0]}: #{e.message}"
    end
    (plain + fallback.to_a).each { |row| refute_match(/\bdots?\b/i, row.flatten.join(' '), row.first) }
  end

  # Inv 10: a sentence that says nothing ran, changed or was exported is reachable only from text Kairomone or the
  # console wrote with that meaning, or from a refusal before acting.
  def test_only_the_rows_whose_source_shows_it_say_that_nothing_happened
    plain.each do |id, channel, _pattern, _klass, japanese|
      next unless japanese.match?(NOTHING)

      assert_includes MAY_SAY_NOTHING, id, "#{id} says that nothing happened: #{japanese}"
      refute_equal 'tool', channel, "#{id}: an argument complaint does not say nothing changed"
    end
    fallback.each { |id, line| refute_match(NOTHING, line[1], "the fallback line #{id} claims nothing ran or changed") }
    %w[P0 Z9].each { |id| assert_match(/分かりません/, sentence(id), "#{id} says what the page cannot know") }
    assert_match(/分かりません/, sentence('X1'), 'X1 says the page cannot tell who sent the signal')
  end

  # Inv 10: where a write or a delivery may have happened, the sentence asks for a check before any repeat.
  def test_a_repeat_comes_after_a_check_wherever_a_write_or_a_delivery_may_have_happened
    check_first = plain.map(&:first).grep(/\AP\d+\z/) + CHECK_FIRST + ['P0']
    (plain.map { |r| [r[0], r[4]] } + fallback.map { |id, line| [id, line[1]] }).each do |id, japanese|
      next unless japanese.match?(REPEAT)

      assert_includes check_first + REPEAT_WITHOUT_CHECK, id, "#{id} mentions a repeat: #{japanese}"
      next unless check_first.include?(id)

      japanese.to_enum(:scan, REPEAT).map { Regexp.last_match }.each do |m|
        framed = japanese[m.begin(0), 12].match?(/\A(?:もう一度(?:頼む|する)|頼み直す|送り直す)前に/)
        checked = japanese[0...m.begin(0)].include?('確かめ')
        assert framed || checked, "#{id}: the repeat at #{m.begin(0)} comes before any check: #{japanese}"
      end
    end
    %w[P3 P6].each { |id| assert_match(/先に、.*確かめる.*もう一度頼むと/, sentence(id), "#{id} names the repeat only after the check") }
    refute_match(/もう一度頼むと|仕上がり/, sentence('P7'), 'P7 does not say that asking again completes it')
  end

  def test_the_written_pending_class_is_the_p_rows_own
    plain.each { |id, _, _, klass| assert_equal id.match?(/\AP\d+\z/), klass == 'written_pending', id }
  end

  # --- the fixture and the stale-table guard -----------------------------------------

  SUBJECTS = %w[tool_error refused failed notice status_field reason turn exit].freeze

  def test_the_fixture_has_a_real_message_for_every_row_and_fallback_line
    samples = fixture.fetch('samples')
    ids = plain.map(&:first) + fallback.keys
    assert_empty ids - samples.map { |s| s['row'] }, 'every row and fallback line has a sample'
    assert_empty samples.map { |s| s['row'] } - ids, 'every sample names a row or fallback line'
    samples.each do |s|
      assert_includes SUBJECTS, s['subject'], s.inspect
      assert s['text'].is_a?(String) && !s['text'].empty?, s.inspect
      assert s['source'].is_a?(String) && !s['source'].empty?, "#{s['row']} says where its text is written"
    end
  end

  def package_text
    @package_text ||= Dir[File.join(PACKAGE, '{lib,tools,scripts}', '**', '*')].select { |f| File.file?(f) }.sort.map { |f| File.read(f) }
  end

  def test_every_anchor_of_the_guard_is_in_the_package_as_many_times_as_it_says
    guard = fixture.fetch('guard')
    guard.each do |entry|
      found = package_text.sum { |text| text.scan(entry.fetch('anchor')).length }
      assert_equal entry.fetch('count'), found,
                   "#{entry['row']}: #{entry['anchor'].inspect} occurs #{found} times under lib, tools and scripts. A message was reworded or a new " \
                   'site writes it: read the row again before changing the count'
    end
    covered = guard.map { |e| e['row'] }
    claims = plain.map(&:first).grep(/\AP\d+\z/) + MAY_SAY_NOTHING
    assert_empty claims - covered, 'every row that claims something about writes has an anchor'
    %w[P3 P6].each { |id| assert guard.any? { |e| e['row'] == id && e['ground'] == true }, "#{id}'s repeat has its ground pinned" }
  end
end
