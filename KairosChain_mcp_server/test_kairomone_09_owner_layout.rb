# frozen_string_literal: true

# Kairomone 0.9, the console page's rule for a waiting request (finding F1 of
# the owner's test, 2026-11-03): with a request waiting, its Allow and Deny
# are never hidden or covered. The page keeps that by five things its style
# sheet and script say, and this file reads them there:
#
#   - Allow and Deny are the last row of a request's card, and that row stays
#     in view while any part of the card is (position: sticky), resting where
#     it rests when the card ends at the box's lower edge;
#   - what became of an answer is said in that row, above the buttons;
#   - the box of waiting requests has no padding under its cards and may
#     shrink, with a floor;
#   - while a request waits the page is marked, and in three columns the
#     quick requests give their room away and the line naming who a message
#     goes to leaves sight, kept for assistive technology;
#   - every window size takes exactly one of the two layouts: one column is
#     written as the negation of three columns, and there the box is held at
#     the window's lower edge.
#
# This is a reading of the rules, not of a rendered page: whether a browser
# lays the page out so is checked in assets/test_console_browser.mjs
# ("with a request waiting, ..."), which needs Chromium. The page's script is
# driven in assets/test_console_logic.mjs, which test_kairomone_08_console.rb runs.
require 'minitest/autorun'

class Kairomone09OwnerLayoutTest < Minitest::Test
  ASSETS = File.expand_path('templates/skillsets/kairomone/assets', __dir__)
  PAGE = File.join(ASSETS, 'console.html')

  def html = @html ||= File.read(PAGE)
  def css = @css ||= html[%r{<style>(.*?)</style>}m, 1].gsub(%r{/\*.*?\*/}m, '')
  def script = @script ||= html[%r{<script>(.*)</script>}m, 1]

  # The style sheet outside every @media block, and the body of each block by its condition.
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

  def px(value) = Integer(value[/\A(-?\d+)px\z/, 1] || flunk("not a pixel length: #{value.inspect}"))

  def test_allow_and_deny_are_the_last_row_of_a_card_and_stay_in_view
    top, = split_css
    request = declarations(top, '.request')
    actions = declarations(top, '.actions')
    pad_top, pad_side, pad_bottom = request.fetch('padding').split.then { |p| [p[0], p[1], p[2] || p[0]] }.map { |v| px(v) }
    border = px(request.fetch('border').split.first)
    assert_equal 'sticky', actions['position']
    assert_equal pad_bottom + border, px(actions.fetch('bottom')),
                 'the row rests above the box edge by the card\'s lower padding and border: where it is when the card ends there'
    assert_equal "0 -#{pad_side}px", actions['margin'], 'the row spans the card between its side borders'
    assert_match(/\A\d+px #{pad_side}px 0\z/, actions.fetch('padding'))
    assert actions['background'], 'the row is opaque: the card scrolls under it'
    assert_match(/\A0 #{pad_bottom}px 0 [^,]+,0 #{pad_bottom + border}px 0 /, actions.fetch('box-shadow'),
                 'the shadow closes the card under the row: its padding, then its border')
    assert_equal 'clip', request['overflow'], 'the shadow stays inside the card\'s corners'
    assert_equal '0', request['margin'], 'no margin under a card: nothing of the box lies below the last card\'s row but the card itself'
    assert_operator pad_top, :>, 0

    card = script[/function requestCard\(ev, id\) \{.*?\n  \}\n/m] or flunk 'no requestCard'
    appended = card.scan(/root\.appendChild\((.*?)\);\n/).flatten
    assert_equal 'actions', appended.last, 'Allow and Deny are appended last'
    assert_operator appended.index("el('p', 'request-id', '依頼 ID: ' + id)"), :<, appended.index('actions')
    # What became of an answer is said in that row, on a line of its own above the buttons, so it is in
    # view whenever they are.
    assert_equal %w[box.msg box.allow box.deny], card.scan(/actions\.appendChild\((.*?)\);\n/).flatten
    assert_equal '1 1 100%', declarations(top, '.request-msg')['flex']
    assert_equal 'wrap', actions['flex-wrap']
  end

  def test_the_box_of_waiting_requests_can_shrink_and_has_nothing_under_its_cards
    top, = split_css
    pending = declarations(top, '.pending')
    assert_equal '0 1 auto', pending['flex'], 'the box gives way when the column is short'
    assert_equal 'auto', pending['overflow-y']
    assert_equal '0', pending.fetch('padding').split[2], 'no padding under the cards'
    assert_operator px(pending.fetch('min-height')), :>=, 160, 'the floor still holds a card\'s head and its row of buttons'
    assert pending['max-height']
    log = declarations(top, '.log')
    assert_equal '1 1 auto', log['flex'], 'the log gives way first'
  end

  def test_a_waiting_request_marks_the_page_and_every_window_size_takes_exactly_one_layout
    top, media = split_css
    three = media.keys.find { |k| k.match?(/\A\(min-width:\d+px\) and \(min-height:\d+px\)\z/) } or flunk 'no three-column rule'
    one = media.keys.find { |k| k.start_with?('not all and ') } or flunk 'no one-column rule'
    assert_equal "not all and #{three}", one,
                 'one column is the negation of three columns: no size, whole or fractional, takes both or neither'
    # Measured in Chromium (2026-11-11, 2026-11-12): under 1280 px of width a long data path and name push
    # Send, Interrupt and Stop below the column's fold, and under 721 px of height the column cannot hold a
    # request's buttons. Lowering either floor needs that measurement again.
    assert_operator px(three[/min-width:(\d+px)/, 1]), :>=, 1280
    assert_operator px(three[/min-height:(\d+px)/, 1]), :>=, 721

    asking = media[three]
    assert_equal 'none', declarations(asking, '.asking .quick')['display'], 'the quick requests are closed with the box'
    # Two since the additions of 2026-12-24 (one until then): the line under the 返事 row, which says what the boxes of the
    # waiting creation draft start, is laid out exactly when that row is, and the row is one of the quick rows.
    assert_equal 'none', declarations(asking, '.asking .reply-says')['display'], 'the line under the 返事 row goes with its row'
    assert_equal 2, asking.scan('display:none').length, 'nothing but the quick requests and that line is removed from the page'
    assert_equal declarations(top, '.sr'), declarations(asking, '.asking .send-to'),
                 'the line naming who a message goes to leaves sight the way .sr does: it stays for assistive technology'
    assert_empty asking.scan(/\.asking \.mode-help/), 'the mode\'s explanation stays in view'
    assert_operator px(declarations(asking, '.asking .log').fetch('min-height')), :<, 120

    held = declarations(media[one], '.pending')
    assert_equal %w[fixed 0 0 0], held.values_at('position', 'left', 'right', 'bottom'), 'one column: held at the window\'s lower edge'
    assert held['z-index']
    assert_equal held['max-height'], declarations(media[one], '.app.asking')['padding-bottom'],
                 'the page can scroll its end clear of the held box'
    assert_empty media[one].scan(/\.asking \.(?:quick|send-to|mode-help)/), 'one column hides nothing'

    assert_includes script, "$('app').className = pending.size ? 'app asking' : 'app';"
    assert_includes html, '<div class="app" id="app">'
    # What the three-column rule takes away is closed while a request waits: the quick requests are
    # off with the box. Since design 2026-12-17 V3 (§5, §10) a request button is turned off by its look
    # (aria-disabled, styled as disabled), so that a press on it still says why it sent nothing; it is off
    # whenever `ready` is false, and `ready` holds only while the box is open.
    assert_includes script, 'var ready = open && state.reachable && !state.sending && performance.now() >= state.stillAt;'
    assert_includes script, "askers().forEach(function (button) { looksOff(button, !ready || ownCondition(button) !== ''); });"
    assert_includes script[/function askers\(\) \{(.*?)\n  \}/m, 1].to_s, "document.querySelectorAll('button.q')", 'the quick requests among them'
  end

  def test_a_drawing_cannot_grow_past_its_place
    top, = split_css
    %w[.creature .avatar].each do |selector|
      rule = declarations(top, selector)
      assert rule['max-height'], "#{selector} has a height limit"
      assert_equal 'contain', rule['object-fit'], selector
    end
    ['.history img', '.wait-list img'].each do |selector|
      rule = declarations(top, selector)
      assert rule['max-height'], "#{selector} has a height limit"
      assert_equal 'contain', rule['object-fit'], selector
    end
  end

  # A waiting drawing seen large (night candidate drawing-zoom, ported on 2026-12-24): a layer over the page that takes
  # no room in it, over everything but the box of waiting requests; it changes no size over time and in no pointed-at
  # state, and it asks, places, scrolls and stores nothing.
  def test_a_waiting_drawing_seen_large_takes_no_room_and_stays_under_the_waiting_requests
    top, media = split_css
    layer = declarations(top, '.zoom')
    assert_equal %w[fixed 0], layer.values_at('position', 'inset'), 'over the whole window, out of the flow'
    three = media.keys.find { |k| k == '(min-width:1280px) and (min-height:721px)' }
    one = media.keys.find { |k| k == 'not all and (min-width:1280px) and (min-height:721px)' }
    held = declarations(media[one], '.pending')
    assert_operator layer.fetch('z-index').to_i, :<, held.fetch('z-index').to_i, 'one column: under the held box'
    assert_operator layer.fetch('z-index').to_i, :>, css.scan(/position:sticky;top:0;z-index:(\d+)/).flatten.map(&:to_i).max, 'and over the hero that stays at the top'
    lifted = declarations(media[three], '.asking .pending')
    assert_equal ['relative', held.fetch('z-index')], lifted.values_at('position', 'z-index'), 'three columns: the box in its place is lifted over the layer'
    assert_includes declarations(media[one], '.asking .zoom').fetch('padding-bottom'), held.fetch('max-height'), 'the picture keeps out of the held box\'s room'
    assert_match(%r{</aside>\s*</div>\s*<div id="zoom" class="zoom"[^>]* hidden>}, html, 'beside the columns, not in a card')
    css.scan(/([^{}]*(?:\.zoom|\.cell)[^{}]*)\{([^{}]*)\}/).each do |selector, body|
      refute_match(/:hover|:active/, selector, 'no pointed-at state changes the pictures')
      refute_match(/(?:\A|;)\s*(?:transition|animation|transform)/, body, "#{selector.strip}: no size changes over time")
    end
    %w[compareCell openZoom closeZoom keepZoom zoomKey].each do |name|
      body = script[/  function #{name}\([^)]*\) \{(.*?)\n  \}/m, 1] or flunk "no #{name}"
      refute_match(/askKey|\bask\(|\bplace\(|\bsend\(|\bapi\(|fetch|scrollInto|scrollTo|Storage|\.style\b|\.src\s*=[^=]/, body,
                   "#{name}: asks, places, sends, scrolls and stores nothing")
    end
  end

  def test_the_conversation_is_the_main_landmark
    assert_includes html, '<section class="convo" role="main" aria-label="会話">'
    assert_equal 1, html.scan(/role="main"|<main\b/).length
  end

  # The browser harness takes the console's URL through --open and the test
  # opener, never from its output (finding F3): the console prints its URL
  # only to a terminal, and a test harness is not one.
  def test_the_browser_harness_starts_the_console_with_open_and_a_recording_opener
    harness = File.read(File.join(ASSETS, 'test_console_browser.mjs'))
    assert_includes harness, "spawn(RUBY, ['-I', CORE_LIB, entry, '--open', ...args]"
    assert_includes harness, 'KAIROMONE_CONSOLE_BROWSER: host.opener'
    refute_match(/con\.text\.matchAll\(URL_RE\)/, harness, 'no URL is read from the console\'s output')
    console = File.read(File.expand_path('templates/skillsets/kairomone/scripts/kairomone_console.rb', __dir__))
    assert_includes console, 'unless options[:open] || $stdout.tty?', 'the console\'s own refusal stands'
  end
end
