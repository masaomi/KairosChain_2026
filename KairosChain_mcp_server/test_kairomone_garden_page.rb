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
#   - the consent text, the alerts and the visible statement of what buttons send
#     (until the design of 2026-11-30: that buttons only place text) are never
#     folded (Inv 4);
#   - the plain-Japanese table is two JSON values in a fixed shape, its rows
#     are the design's, its sentences claim no more than Inv 10 allows, and
#     the stale-table guard of the fixture still finds every anchor in the
#     package as many times as it says.
#
# Brought to the rules of implementation review round 1 (the memo's last
# section, R1-R9, which overrides the earlier sections where they disagree):
# 93 rows (K3a removed), the console's own notices in a channel of their own,
# F3 a write to check, the guard pinning the sources every changed row rests
# on, and the parts of R7 and R9 only the style sheet shows (the tag's class,
# the two-line name headings, the もも colouring). R10, which closes
# neighbouring cases by removing a claim: the sentences of L5 and G13, G24
# anchored at its end (that end pinned by the guard), and the wardrobe caption.
# Implementation review round 2 (R11, in force over the earlier rules where
# they disagree): the sentences of N12, G13, G17, P10 and P11, the L0 hint and
# the wardrobe caption, and the grounds of G13 and G17 pinned by the guard.
# Implementation review round 3 (R12, in force over the earlier rules where
# they disagree): the sentences of P3, P6 and G24 and the policy line, the
# wait card's first words, and the grounds of P3, P6 and G24 pinned by the
# guard. Implementation review round 4 (R13, in force over the earlier rules
# where they disagree): the composer's reason while a mode is unconfirmed, the
# sentence the mode detail adds after mode_unconfirmed, one reason word per
# fact, and P6's ground moved to the transplant's reworded note.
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
  # Six since the design of 2026-11-30: the create card, for the row's button shown while the host lists nobody.
  JUMP_TARGETS = %w[convo wait learn record top create].freeze
  # R4: the console's own notices have a channel of their own.
  CHANNELS = %w[text notice refused reason turn exit tool].freeze
  CLASSES = %w[refusal fault written_pending other].freeze
  # §8, the rows in table order (the order matching takes): id => [channel, class, jump]. R4 moves N1-N24 to the
  # notice channel, R2 makes F3 written_pending (its record jump kept), R6 removes K3a: 93 rows. The update of
  # 2026-12-24 adds S1 and S2, what a skill's limit and a skill proposed unasked are refused for: 95 rows.
  ROWS = {
    'P1' => %w[text written_pending], 'P2' => %w[text written_pending], 'P3' => %w[text written_pending], 'P4' => %w[text written_pending],
    'P5' => %w[text written_pending], 'P6' => %w[text written_pending], 'P7' => %w[text written_pending],
    'P8' => %w[text written_pending record], 'P9' => %w[text written_pending record], 'P10' => %w[text written_pending],
    'P11' => %w[text written_pending], 'P12' => %w[text written_pending], 'P13' => %w[text written_pending],
    'N1' => %w[notice fault], 'N2' => %w[notice fault], 'N3' => %w[notice refusal], 'N4' => %w[notice other], 'N5' => %w[notice refusal],
    'N6' => %w[notice refusal], 'N7' => %w[notice refusal], 'N8' => %w[notice other], 'N9' => %w[notice refusal], 'N10' => %w[notice fault],
    'N12' => %w[notice other], 'N13' => %w[notice fault], 'N16' => %w[notice other], 'N17' => %w[notice other], 'N18' => %w[notice other],
    'N19' => %w[notice fault], 'N20' => %w[notice fault], 'N22' => %w[notice other], 'N23' => %w[notice other], 'N24' => %w[notice other],
    'D1' => %w[refused refusal], 'D2' => %w[refused refusal], 'D3' => %w[refused refusal],
    'G1' => %w[refused refusal], 'G2' => %w[refused refusal], 'G3' => %w[refused refusal], 'G4' => %w[refused refusal],
    'C1' => %w[reason refusal], 'C2' => %w[reason refusal], 'C3' => %w[reason refusal], 'C4' => %w[reason refusal],
    'C5' => %w[reason refusal], 'C6' => %w[reason fault], 'C7' => %w[reason refusal], 'C8' => %w[reason refusal],
    'T1' => %w[turn other], 'T2' => %w[turn fault], 'T3' => %w[turn other], 'T4' => %w[turn fault], 'X1' => %w[exit fault],
    'K1' => %w[text refusal], 'K2' => %w[text refusal], 'K3' => %w[text other], 'K10' => %w[text refusal],
    'K16' => %w[text refusal], 'L3' => %w[text other], 'L4' => %w[text refusal], 'L5' => %w[text fault], 'L6' => %w[text other],
    'F1' => %w[text fault record], 'F3' => %w[text written_pending record], 'F4' => %w[text fault], 'F5' => %w[text fault],
    'B3' => %w[text fault], 'B6' => %w[text refusal], 'B7' => %w[text fault record], 'E5' => %w[text refusal], 'E7' => %w[text refusal],
    'Q1' => %w[text refusal wait], 'Q3' => %w[text fault], 'S1' => %w[text refusal], 'S2' => %w[text refusal], 'A2' => %w[text fault], 'A4' => %w[text refusal],
    'G10' => %w[text refusal], 'G12' => %w[text refusal], 'G13' => %w[text refusal], 'G14' => %w[text other], 'G17' => %w[text refusal],
    'G18' => %w[text refusal], 'G23' => %w[text refusal], 'G24' => %w[text fault], 'G15' => %w[text other], 'N30' => %w[text refusal],
    'M3' => %w[text refusal], 'M5' => %w[text refusal], 'M7' => %w[text refusal],
    # The walk's and the diary's refusals (update of 2026-12-24).
    'W1' => %w[text refusal], 'W2' => %w[text refusal], 'W3' => %w[text refusal], 'W4' => %w[text refusal], 'W5' => %w[text refusal],
    # What the free and the paid column refuse (additions of 2026-12-24): a second walk of the day where the column binds
    # every walk, and the four refusals of a week's reflection.
    'W6' => %w[text refusal], 'W7' => %w[text refusal], 'W8' => %w[text refusal], 'W9' => %w[text refusal], 'W10' => %w[text refusal],
    # The fifth refusal of a week's reflection, which the library gives beyond the four of the note: a week named that is
    # still to come (added at the closing of the additions).
    'W11' => %w[text refusal],
    'O1' => %w[text other], 'O2' => %w[text other],
    'Z1' => %w[tool refusal], 'Z2' => %w[tool refusal], 'Z3' => %w[tool refusal]
  }.freeze
  FALLBACKS = { 'P0' => %w[written_pending], 'Z9' => %w[other record], 'Z8' => %w[fault], 'D0' => %w[refusal], 'N0' => %w[other] }.freeze
  # Inv 10 and §8 "What a sentence may say": who may say that nothing ran, changed or was exported, and who
  # may mention doing it again without first asking for a check.
  NOTHING = /何も(?:実行されていません|変わっていません|書き出していません)/
  MAY_SAY_NOTHING = %w[N1 N2 N3 N5 N6 N9 D1 D2 D3 G1 G2 G4 C5 K1 K2 E5 E7].freeze
  REPEAT = /もう一度(?!届)|頼み直|送り直|打ち直/ # 「もう一度届きました」 reports a repeat, it does not suggest one
  # R2: F3's record may have landed, so it asks for a check before naming a repeat.
  CHECK_FIRST = %w[F3 N16 N17 N20 C6 T2].freeze
  REPEAT_WITHOUT_CHECK = %w[K1 N7 N10 N12 N13 C1 C3 C4 N30].freeze
  # The rows whose sentence or matching review round 1 changed (R2, R3, R4, R6): the guard pins the source of each.
  # N0, N23 and N24 changed too, only to stop saying the original is English; they claim nothing a source could break.
  CHANGED_IN_R1 = %w[F3 P3 P11 N12 G12 K3 G15].freeze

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
        # One condition may head several blocks (2026-12-24): a new rule stands in a block of its own beside the long one,
        # as the diary card's order does, and adds to the first.
        (media[rest[at + 6...open].strip] ||= +'') << rest[open + 1...close]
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
        assert_match(/\A\.(?:k-[a-z]+|looks) \.wiggle\z/, s, 'the wiggle group moves only by its kind\'s rule or the picture library\'s') unless body.values.all? { |v| v.start_with?('none') }
      end
    end
    # A figure of the picture library names its own point, in even numbers from 10 to 90 (looks.rb, block): each has its
    # class once, and the one rule reads them.
    library = declarations(top, '.looks .wiggle')
    assert_equal ['var(--px) var(--py)', 'flutter'], [library['transform-origin'], library.fetch('animation').split.first]
    %w[x y].each do |axis|
      assert_equal (10..90).step(2).map { |n| [n.to_s, "--p#{axis}:#{n}%"] }, css.scan(/\.p#{axis}-(\d+)\{([^}]*)\}/), axis
    end
    assert_operator css.index('.looks .wiggle{'), :>, css.index('.k-monster .wiggle{'), 'after the kinds\' rules'
    %w[sway bob].each { |frames| assert_match(/@keyframes #{frames}\s*\{/, css, "#{frames} stays") }
  end

  def milliseconds(token)
    value = css.match(/#{Regexp.escape(token)}:\s*(\d*\.?\d+)(ms|s)\s*;/) or flunk "no #{token} token"
    value[2] == 's' ? Float(value[1]) * 1000 : Float(value[1])
  end

  def test_nothing_animates_under_reduced_motion
    _, media = split_css
    block = media['(prefers-reduced-motion:reduce)'] or flunk 'no reduced-motion rule'
    stop = declarations(block, '*')
    assert_equal ['none!important', 'none!important', 'auto!important'], stop.values_at('animation', 'transition', 'scroll-behavior')
    %w[*::before *::after].each { |s| assert_equal 'none!important', declarations(block, s)['animation'], s }
    assert_equal 1, css.scan('prefers-reduced-motion').length, 'one rule, which covers the whole page'
  end

  # The figure's own motion (2026-12-24, ported from the night of 2026-12-09). The hop class a fresh reply puts on the
  # picture stays on longer than the hop it starts; the hop is lifted by at most 8px, for in three columns the left
  # column clips 21px above the picture and in a turn the hop rides on the bob.
  def test_the_hop_is_low_and_its_class_outlasts_it
    class_ms = Integer(script[/\bHOP_MS = (\d+)/, 1] || flunk('no HOP_MS in the script'))
    assert_operator class_ms, :>, milliseconds('--motion-hop'), 'HOP_MS outlasts --motion-hop'
    frames = css[/@keyframes hop\{((?:[^{}]*\{[^{}]*\})+)\}/, 1] or flunk 'no hop keyframes'
    assert_equal ['0 0', '0 max(-6%,-8px)'], frames.scan(/translate:([^}]+)\}/).flatten,
                 'up by 6% of the picture and 8px at most, and back: a higher hop is cut at the column\'s edge'
  end

  # The hop is named beside the sway or the bob for both pictures: the one image (#art: the egg, an accepted drawing) and
  # the layered figure's sway group. A rule that is gone, or that forgets the motion it rides on, would show nowhere else.
  def test_either_picture_hops_at_rest_and_in_a_turn
    top, = split_css
    { '.creature.hop' => 'sway', '.creature.busy.hop' => 'bob', '.figure.hop .sway' => 'sway', '.figure.busy.hop .sway' => 'bob' }.each do |selector, under|
      names = declarations(top, selector)['animation'].to_s.split(/,(?![^(]*\))/).map { |one| one[/\A\s*([\w-]+)/, 1] }
      assert_equal [under, 'hop'], names, "#{selector} hops, and goes on with the #{under}"
    end
  end

  # The sizes per stage: each a little more than the one before. All eight shipped starters were looked at as legends at
  # the top of a hop that meets the top of the bob (2026-12-24): seven stay inside the frame, and the plant's flower goes
  # past its upper edge, which is what the 14px are for (at 10px its tip was cut). The scene that shows a transformation
  # keeps the size of the stage before by the same rules.
  def test_each_stage_is_a_little_larger_and_the_clip_leaves_room_for_the_tallest
    top, = split_css
    sizes = %w[young adult legend].map do |stage|
      rule = declarations(top, ".figure.grown-#{stage}>.sway")
      assert_equal rule['scale'], declarations(top, ".moment-figure>.grown-#{stage}")['scale'], "#{stage}: the scene's copy has the same size"
      clip = declarations(top, ".figure.grown-#{stage}")
      assert_equal %w[clip 14px], clip.values_at('overflow', 'overflow-clip-margin'), "#{stage}: the scaled boxes make nothing scroll"
      Float(rule['scale'])
    end
    assert_equal [1.06, 1.1, 1.12], sizes
    listed = script[/var GROWN_KINDS = \{([^}]*)\}/, 1].to_s.scan(/(\w+): true/).flatten
    assert_equal JSON.parse(File.read(MANIFEST))['kinds'].keys.sort, listed.sort, 'the sizes are the shipped starters\' own, and every one of them has them'
  end

  # A press's steps and the turn back to the front each have the time their transition takes.
  def test_the_steps_of_a_press_and_the_turn_back_outlast_their_transitions
    top, = split_css
    assert_equal 'rotate .11s ease-out', declarations(top, '.figure .sway')['transition']
    assert_operator Integer(script[/\bPOKE_MS = (\d+)/, 1]), :>=, 110, 'a step of the rocking'
    assert_operator Integer(script[/\bSPIN_BACK_MS = (\d+)/, 1]), :>, milliseconds('--motion-quick'), 'the turn back'
    steps = Integer(script[/\bSPIN_STEPS = (\d+)/, 1])
    assert_equal 360, steps * 20, 'the last step is one full turn'
    assert_equal((1..steps).map { |i| "y #{i * 20}deg" }, (1..steps).map { |i| declarations(top, ".spin-#{i}")['rotate'] }, 'every step has its angle')
  end

  # The grab hand and the sideways drag are the picture's only where the frame says that it turns (paintTurns), and the
  # words that say so stand in the script alone: the markup promises nothing before the page knows.
  def test_the_turn_is_offered_only_through_the_frames_class_and_promises_no_view_from_behind
    grabs = all_rules.select { |_, body| body['cursor'] == 'grab' || body.key?('touch-action') }.map(&:first)
    assert_equal ['.frame.turns .creature,.frame.turns .figure'], grabs
    %w[art figure].each { |id| refute_match(/\btitle=/, markup[/<[^>]*\bid="#{id}"[^>]*>/], "##{id} carries no tooltip of its own") }
    hint = script[/var TURN_HINT = '([^']+)'/, 1] or flunk 'no TURN_HINT'
    assert_match(/後ろ姿の絵はない/, hint)
    assert_match(/左右逆/, hint)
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
    # What a rule's subject can be is read from its last compound: a class one of the held box's ancestors carries
    # (the view's and the app's state marks among them), an ancestor's id, the root elements, or anything at all
    # (`*`, or a compound that names no element, class or id of its own).
    held = %w[view usual app asking layout convo left side]
    ids = %w[view app]
    reaches = lambda do |last|
      bare = last.gsub(/::?[\w-]+(\([^()]*(\([^()]*\)[^()]*)*\))?/, '').gsub(/\[[^\]]*\]/, '')
      bare.empty? || bare == '*' || bare.match?(/\A(?:html|body)\b/) || ids.any? { |i| bare.match?(/##{i}(?![\w-])/) } ||
        held.any? { |k| bare.match?(/\.#{k}(?![\w-])/) }
    end
    assert reaches.call('*') && reaches.call('#view') && reaches.call('.view.usual') && reaches.call('.app:not(.asking)') && reaches.call(':not(.x)') &&
           reaches.call('html') && reaches.call('body'), 'the guard reads a rule that reaches an ancestor of the held box'
    refute reaches.call('.hero') || reaches.call('.pending') || reaches.call('#viewer') || reaches.call('.apple'), 'and no other'
    seen = []
    all_rules.each do |selectors, body|
      selectors.split(',').map(&:strip).each do |s|
        last = s.split(/\s+|>|\+|~/).reject(&:empty?).last.to_s
        next unless reaches.call(last)

        seen << s
        # translate, rotate, scale and perspective too: the figure's own motion uses the first three (2026-12-24).
        %w[transform translate rotate scale perspective filter contain will-change].each do |property|
          refute body.key?(property) && body[property].sub(/\s*!\s*important\z/, '') != 'none', "#{s} sets #{property}: the held box would be fixed to it, not to the window"
        end
      end
    end
    assert_includes seen, '.usual .app:not(.asking) *', 'the rule that gives everything its room is among the rules read'
  end

  def test_elements_of_one_layout_are_hidden_in_the_other
    top, media = split_css
    assert_equal 'none!important', declarations(top, '[hidden]')['display'], 'hidden wins over every display rule (the wear items rely on it)'
    assert_equal 'none', declarations(top, '.foot')['display'], 'the footer is one column only'
    refute_equal 'none', declarations(media[one_column], '.foot').fetch('display', 'none')
    assert_equal 'none', declarations(top, '.kbd-hint')['display'], 'the shortcut sentence is three columns only'
    refute_equal 'none', declarations(media[three_columns], '.kbd-hint').fetch('display', 'none')
  end

  def test_consent_alerts_and_the_statement_of_what_buttons_send_are_never_folded
    {
      /class="[^"]*\bmode-help\b/ => 'the mode\'s consent text', /class="[^"]*\bpending-help\b/ => 'the waiting requests\' consent text',
      /id="st-warn"/ => 'the alerts', /<p class="[^"]*\bhint\b/ => 'the statement of what buttons send', /id="mode-badge"/ => 'the mode',
      /id="conn"/ => 'the connection', /id="pending"/ => 'the waiting requests', /この画面が書かないもの/ => 'what the page never writes'
    }.each do |needle, what|
      at = markup =~ needle or flunk "#{what} (#{needle.source}) is not in the page"
      refute folded?(at), "#{what} is in view, not folded"
    end
    hint = markup[%r{<p class="[^"]*\bhint\b[^"]*">(.*?)</p>}m, 1].to_s.gsub(/<[^>]+>/, '')
    # Design 2026-11-30 U2, U3: buttons send, so the visible statement says what a press sends and what no button
    # sends (it said until then that buttons only place text and that the owner sends). Design 2026-12-17 V1
    # (log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md): answer buttons accept or choose, at
    # once; consent to remember is never a button (until then: no button sent an acceptance or a choice).
    assert_match(/押すとその文をすぐ送ります/, hint, 'it says that a request button sends its sentence at once')
    assert_match(/頼みごとのボタンと返事のボタンは、押すとその文をすぐ送ります/, hint, 'that an answer button sends its acceptance or choice at once')
    assert_match(/会話を覚えてよいという返事は、ボタンでは送りません/, hint, 'and that consent to remember is never a button')
    refute_match(/受け入れる返事や、選ぶ返事は、ボタンでは送りません/, hint, 'it no longer says that no button accepts or chooses')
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
    # 100 since the update of 2026-12-24: S1 and S2 of the skills, and W1-W5, a walk's three refusals and the diary's
    # two, all of the text channel. 105 since the additions of the same day (100 and 57 text rows until then): W6, the
    # walk a column refuses, and W7-W10, the four refusals of a week's reflection; without a row of its own each would
    # be read as the catch-all sentence that something went wrong. 106 and 63 text rows since the closing of those
    # additions (105 and 62 until then): W11, the refusal the library gives beyond the note's four when the week named is
    # still to come (a made-up name, or a clock that went back), so that every refusal of a week's reflection has its row.
    assert_equal 106, ROWS.length, 'the design keeps 93 rows (R6 removed K3a), and the update of 2026-12-24 adds the skills\' 2, the walk\'s and diary\'s 5 and the columns\' 6'
    assert_equal ROWS.keys, plain.map(&:first), 'the 106 rows, in the order matching takes them'
    plain.each { |id, channel, _pattern, klass, _japanese, jump| assert_equal ROWS[id], [channel, klass, jump].compact, id }
    assert_equal({ 'text' => 63, 'notice' => 20, 'refused' => 7, 'reason' => 8, 'turn' => 4, 'exit' => 1, 'tool' => 3 },
                 plain.map { |r| r[1] }.tally, 'the channel counts R4 gives, with the rows added since')
    # Each of the six is anchored at the beginning of the refusal as the library words it (the fixture holds each whole;
    # that each is the sentence the library raises is held in test_kairomone_shipped_rules.rb).
    { 'W6' => "^This Kairomone has taken today's walk; on this host's plan it walks once a day",
      'W7' => "^A week's reflection is not part of this host's plan", 'W8' => "^This week's reflection is already written",
      'W9' => '^This week has fewer than two diary entries', 'W10' => '^That week is over', 'W11' => '^That week has not begun' }.each do |id, pattern|
      assert_equal pattern, plain.find { |r| r[0] == id }[2], id
      sample = fixture.fetch('samples').find { |s| s['row'] == id } or flunk "no sample for #{id}"
      assert_match Regexp.new(pattern), sample['text'], "#{id}: its sample is the refusal it reads"
    end
    assert_equal ROWS.keys.grep(/\AN\d+\z/) - ['N30'], plain.select { |r| r[1] == 'notice' }.map(&:first),
                 'the notice channel is the console\'s own notices, N1-N24 (N30 is a Kairomone message)'
    refute_includes plain.map(&:first), 'K3a', 'none is a valid listing ID: no row says nobody is shown'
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

  # R2: the written_pending class is held by the P rows and F3.
  def test_the_written_pending_class_is_held_by_the_p_rows_and_f3
    plain.each { |id, _, _, klass| assert_equal id.match?(/\AP\d+\z/) || id == 'F3', klass == 'written_pending', id }
    assert_equal 'record', plain.find { |r| r[0] == 'F3' }[5], 'F3 keeps its record jump'
  end

  # R7 and R9, as only the style sheet shows them.
  def test_the_tag_name_headings_and_peach_follow_review_round_one
    top, = split_css
    # R7: the written_pending tag is .plain-tag.check, never .pending, the held permission box's class.
    refute_empty declarations(top, '.plain-tag.check'), 'the written_pending tag has its own rule'
    all_rules.each do |selectors, _body|
      selectors.split(',').map(&:strip).each { |s| refute_match(/\.plain-tag\.pending\b|\.pending\.plain-tag\b/, s, 'a tag never takes the held box\'s class') }
    end
    refute_match(/written_pending:\s*'pending'/, script, 'and the script never gives it that class')
    # R7: the two name headings show at most two lines; the full name stays in the page.
    { '.identity h1' => 'kairomone-name', '.hero h2' => 'st-name' }.each do |selector, id|
      assert_match(/<#{selector.split.last}\b[^>]*\bid="#{id}"/, markup, "##{id} is the #{selector}")
      rule = declarations(top, selector)
      assert_equal ['-webkit-box', 'vertical', '2', 'hidden'], rule.values_at('display', '-webkit-box-orient', '-webkit-line-clamp', 'overflow'),
                   "#{selector} shows at most two lines"
      all_rules.each do |selectors, body|
        next unless selectors.split(',').map(&:strip).include?(selector)

        refute body.key?('-webkit-line-clamp') && body['-webkit-line-clamp'] != '2', "#{selector}: no rule lifts the clamp"
        refute body.key?('display') && body['display'] != '-webkit-box', "#{selector}: no rule takes the clamp's display away"
      end
    end
    # R9: もも is a filter on the wear images only; こけ is no filter and そら is unchanged.
    assert_equal 'sepia(1) hue-rotate(-54deg) saturate(2.2) brightness(.95)', declarations(top, '.wear.tint-peach')['filter'], 'もも'
    assert_equal 'hue-rotate(115deg)', declarations(top, '.wear.tint-sky')['filter'], 'そら'
    refute_match(/tint-moss/, css, 'こけ takes no filter')
  end

  # R10: L5 and G13 are closed by removing a claim, each sentence §8's with that claim taken out. L5 says only that the
  # baseline cannot be read from the ledger and points to the original (a live run goes on against its own stored
  # baseline); G13 no longer advises a new run (its source is raised also while another run is live). G24 is anchored
  # at the end of the policy file's own refusals, so their claim-time form reaches G15; the guard pins that end. G13's
  # sentence is R11's, which is in force over R10's (it no longer says the run has ended).
  def test_review_round_one_r10_takes_the_claims_out_of_l5_and_g13_and_anchors_g24_at_its_end
    assert_equal 'ホストの土台の設定（L0）の基準を、記録帳から読めません。理由は原文を見てください。', sentence('L5'),
                 'L5 without 「学習は止まっています」'
    assert_equal '学習 {1} は、いま動いている学習ではありません。終わった学習は再開しません。', sentence('G13'), 'G13 without the advice to start a new run'
    g24 = plain.find { |r| r[0] == 'G24' }[2]
    assert g24.start_with?('^The operator policy file is present but '), "G24 still opens with the policy file's refusal: #{g24}"
    assert g24.end_with?('; every claim is refused$'), "G24 is anchored at the end of the policy file's own refusals: #{g24}"
    ends = fixture.fetch('guard').select { |e| e['row'] == 'G24' && e['anchor'] == '; every claim is refused' }
    assert_equal 1, ends.length, 'the guard pins the end G24 is anchored at (its count is checked with every anchor below)'
  end

  # R10: the wardrobe caption names every case that resets the look, closing the tab and a fresh console address (a
  # restart included), and still says that a reload keeps it.
  def test_the_wardrobe_caption_names_every_case_that_resets_the_look
    fold = markup[%r{<details\b[^>]*\bid="wardrobe"[^>]*>.*?</details>}m] or flunk 'no #wardrobe fold'
    captions = fold.scan(%r{<p\b[^>]*\bclass="[^"]*\bcaption\b[^"]*"[^>]*>(.*?)</p>}m).flatten.map { |t| t.gsub(/<[^>]+>/, '') }
    caption = captions.find { |t| t.start_with?('着せ替えはこの画面の中だけの飾りです') } or flunk "no wardrobe caption among #{captions.inspect}"
    assert_includes caption, 'タブを閉じたときと、コンソールの新しいアドレスを開いたとき（コンソールを起動し直したときを含みます）は、元に戻ります。',
                    'the cases that reset the look'
    assert_includes caption, '再読み込みしても残ります', 'a reload keeps the look'
    refute_includes caption, 'タブを閉じるか、コンソールを起動し直すと元に戻ります', 'the earlier list, which left a fresh address out, is gone'
  end

  # R11 (the memo's last section, "Implementation review round 2 (2026-11-26): R11, the rules added", in force where it
  # and an earlier rule disagree): what the page says when it cannot know, as the table and the markup hold it. Where the
  # memo quotes a sentence only in part, the part it leaves out is the earlier rule's (N12's opening from R3, P10's
  # ending from §8); the L0 hint is held to its opening, which is all R11 quotes. The sources G13 and G17 rest on (step!
  # raises G13 for any ID that is not the live run's; admissible? is false when the cycles are used or the end time has
  # passed) are pinned by the guard, as are those of the other rows R11 rewords.
  R11_SENTENCES = {
    'N12' => '確認あり／確認なしの切り替えを Claude Code が受け付けたかどうか、確かめられませんでした。いまのモードは確かめられていません。' \
             'スイッチが押せるときは、もう一度選んでください。押せないときは、コンソールを止めて起動し直してください。それまでメッセージは送れません。',
    'G13' => '学習 {1} は、いま動いている学習ではありません。終わった学習は再開しません。',
    'G17' => 'この学習では、これ以上の回を始められません。',
    'P10' => 'あなたの判断の記録を、記録帳で確かめられませんでした。記録が残ったかどうかは分かりません。' \
             'もう一度する前に、さっきの判断が記録に残ったか確かめるよう Claude に頼んでください。',
    'P11' => '観察の書き込みを、読み直して確かめられませんでした。「保存された観察」を見てください。'
  }.freeze

  def test_review_round_two_r11_says_only_what_the_page_can_know
    R11_SENTENCES.each { |id, japanese| assert_equal japanese, sentence(id), "#{id} as R11 gives it" }
    %w[P10 P11].each { |id| refute_match(/書きましたが/, sentence(id), "#{id} does not say the write happened") }
    refute_match(/は終わっています/, sentence('G13'), 'G13 does not say the run has ended')
    refute_match(/使い切|時刻|ください/, sentence('G17'), 'G17 names no cause and gives no advice')
    hint = markup[%r{<p\b[^>]*\bid="st-l0-hint"[^>]*>(.*?)</p>}m, 1] or flunk 'no #st-l0-hint'
    hint = hint.gsub(/<[^>]+>/, '')
    # 段階 is the word for the companion's growth, so a run's step is not called one (2026-12-24; R11 and R12 said 段階).
    assert hint.start_with?('新しい学習は始められず、動いている学習も次の区切りで止まります。'), "the L0 hint as R11 gives it: #{hint}"
    refute_match(/次の段階|取りかかる段階/, html, 'no step of a run is called 段階')
    refute_includes hint, '止まっています', 'the hint does not say that learning has stopped'
    fold = markup[%r{<details\b[^>]*\bid="wardrobe"[^>]*>.*?</details>}m] or flunk 'no #wardrobe fold'
    caption = fold.scan(%r{<p\b[^>]*\bclass="[^"]*\bcaption\b[^"]*"[^>]*>(.*?)</p>}m).flatten.map { |t| t.gsub(/<[^>]+>/, '') }
                  .find { |t| t.start_with?('着せ替えはこの画面の中だけの飾りです') } or flunk 'no wardrobe caption'
    assert_includes caption, '絵の案を受け入れると', 'a received drawing ends the starter the same way'
    refute_includes caption, '自分の絵を受け入れると'
    guard = fixture.fetch('guard')
    assert_empty R11_SENTENCES.keys - guard.map { |e| e['row'] }, 'every row R11 rewords has the source it rests on pinned'
    %w[G13 G17].each { |id| assert guard.any? { |e| e['row'] == id && e['note'].to_s.include?('R11') }, "#{id}'s ground under R11 is pinned" }
  end

  # R12 (the memo's last section, "Implementation review round 3 (2026-11-26): R12, the rules added", in force where it
  # and an earlier rule disagree). A repeat tries; it does not promise: P3 and P6 end with R12's sentences (P3 opens with
  # R2's sentences and §8's check, P6 with §8's sentences up to its check). A claim is refused, a request may be taken: G24
  # and the policy line say R12's words where §8 and R11 said 「学習の依頼はすべて断られます」, which nothing says now.
  # Nothing read is unknown, not none: the wait card's markup says 「未確認」. The sources each reworded row rests on (the
  # commit needs the run and the cycle's claim; a transplant that still finds no host record stays pending; the request
  # path queues without reading the policy, which the claim reads) are pinned by the guard.
  R12_WORDS = '学習の依頼を受け付けても、取りかかるところですべて断られます'
  R12_SENTENCES = {
    'P3' => '学習の結果を知識として書き、記録帳で確かめるところまで、うまくいったと確かめられませんでした。知識が書かれたかどうかも、記録が残ったかどうかも分かりません。' \
            '先に、保留中の記録を確かめるよう Claude に頼んでください。そのあと同じ学習の確定をもう一度頼むと、記録を仕上げ直そうとします（学習とその回がまだ続いている場合に限ります）。',
    'P6' => '知識「{1}」はホストの知識に書かれましたが、ホストの記録帳にはまだ載っていません。この子の側には何も記録していません。' \
            '先に、保留中の移植を確かめるよう Claude に頼んでください。そのあと同じ移植をもう一度頼むと、仕上げ直そうとします（ホストの記録帳に載らなければ、保留のまま残ります）。',
    'G24' => "このホストの運用上限の設定ファイルが読めないので、#{R12_WORDS}。設定した人に直してもらってください。"
  }.freeze

  def test_review_round_three_r12_a_repeat_tries_a_request_may_be_taken_and_nothing_read_is_unknown
    R12_SENTENCES.each { |id, japanese| assert_equal japanese, sentence(id), "#{id} as R12 gives it" }
    %w[P3 P6].each { |id| refute_match(/仕上がります/, sentence(id), "#{id} promises nothing") }
    lead = "このホストの運用上限の設定か、使った回数の記録を読めないため、#{R12_WORDS}"
    assert_equal 1, script.scan(lead).length, 'the policy line says R12\'s words after R11\'s opening'
    refute_includes html, '学習の依頼はすべて断られます', 'nothing says that every request is refused'
    list = markup[%r{<ul\b[^>]*\bid="wait-list"[^>]*>(.*?)</ul>}m, 1] or flunk 'no #wait-list'
    assert_equal ['未確認'], list.scan(%r{<li\b[^>]*>(.*?)</li>}m).flatten.map { |t| t.gsub(/<[^>]+>/, '').strip },
                 'the wait card\'s markup says 「未確認」 until the first status answer'
    guard = fixture.fetch('guard')
    %w[P3 P6 G24].each { |id| assert guard.any? { |e| e['row'] == id && e['note'].to_s.include?('R12') }, "#{id}'s ground under R12 is pinned" }
  end

  # R13 (the memo's last section, "Implementation review round 4 (2026-11-26): R13, mechanisms instead of patches", in
  # force where it and an earlier rule disagree), as the script holds it: the composer's reason while a mode is
  # unconfirmed names what the page waits for. As amended, REASONS keeps the sentence that names the asking mode, for the
  # console's first request and an owner's switch back to asking (memo §9.2's mode badge case pins that it names
  # 確認あり), and the script holds the sentence for an owner's switch to auto that is pending. Which sentence the page
  # gives when, the two after mode_unconfirmed included, is driven in assets/test_console_logic.mjs. A first draft of R13
  # used one sentence for every case and removed the asking one; this case had pinned that draft and was brought into
  # line with the amendment. Also as the script holds them: the sentence the mode detail adds after mode_unconfirmed; one
  # reason word per fact (stopped for the console's own stop, child_exited for a Claude Code that exited). P6's ground is
  # now the pending transplant's own note, which no longer promises: the guard pins it, and no anchor pins the old
  # promise. The note itself, the tool description and the guide are read in test_kairomone_garden_review_r1.rb.
  R13_ASKING = '「確認あり」になったと Claude Code が報告するまで、メッセージは送れません。'
  R13_AUTO = '確認なし（auto）への切り替えを Claude Code が確かめるまで、メッセージは送れません。'
  R13_DOUBT = 'この報告のあとの切り替えは、受け付けられたかどうか確かめられていません。'

  def test_review_round_four_r13_one_word_per_fact_an_unconfirmed_switch_and_p6s_ground
    reasons = script[/var REASONS = \{(.*?)\n  \};/m, 1] or flunk 'no REASONS table'
    assert_includes reasons, "mode_unconfirmed: '#{R13_ASKING}'",
                    'REASONS keeps the sentence naming the asking mode, for the console\'s first request and an owner\'s switch back to asking (R13 as amended)'
    assert_equal 1, script.scan(R13_AUTO).length, 'the sentence for an owner\'s switch to auto that is pending is written once (R13 as amended)'
    assert_includes reasons, "stopped: 'コンソールは停止しています。'", 'stopped says the console stopped'
    assert_includes reasons, "child_exited: 'Claude Code は終了しています。'", 'child_exited says Claude Code exited'
    assert_equal 1, script.scan(R13_DOUBT).length, 'the sentence the mode detail adds is written once'
    guard = fixture.fetch('guard')
    ground = guard.select { |e| e['row'] == 'P6' && e['ground'] == true && e['note'].to_s.include?('R13') }
    assert_equal 1, ground.length, 'P6\'s ground under R13, the pending transplant\'s own note, is pinned once'
    assert ground.first['anchor'].start_with?('Asking for the same transplant again tries to complete it'), "on R13's words: #{ground.first['anchor']}"
    refute(guard.any? { |e| e['anchor'].to_s.match?(/asked again completes it/i) }, 'no anchor pins the note\'s old promise')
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
    claims = ROWS.select { |_, (_, klass)| klass == 'written_pending' }.keys + MAY_SAY_NOTHING
    assert_empty claims - covered, 'every row that claims something about writes (the written_pending rows: the P rows and F3) has an anchor'
    assert_empty CHANGED_IN_R1 - covered, 'every row review round 1 changed has the source it rests on pinned'
    %w[P3 P6].each { |id| assert guard.any? { |e| e['row'] == id && e['ground'] == true }, "#{id}'s repeat has its ground pinned" }
    %w[F3 P3].each do |id|
      assert guard.count { |e| e['row'] == id && e['ground'] == true && e['note'].to_s.include?('R2') } == 1, "#{id}'s uncertainty (R2) has its ground pinned"
    end
  end
end
