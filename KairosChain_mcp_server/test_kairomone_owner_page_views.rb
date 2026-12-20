#!/usr/bin/env ruby
# frozen_string_literal: true

# Kairomone owner page after the owner's first trial (design
# log/kairomone_owner_page_20261130/owner_page_usual_view_design_v0.4_20261130.md): the two views, read from the
# page's style sheet and markup, and the console's start mode, driven on a Session.
#
#   - U2, U4: the usual view is a layout. What a `.usual` rule takes out of the layout is a closed list, and none of
#     it is a reply, a notice, an alert, the held box, the mode row, the composer's controls or the hero's warning;
#     the script moves no assistant text and writes no class to the mode row.
#   - U1: in one column the usual view's hero stays at the window's top, and is in the flow while a request waits or
#     it holds a warning; the room it takes is the scroll margin of everything under it, none while a request
#     waits; three columns set nothing of it; and none of this is said through :has().
#   - U3: a request button sends through the one send(), a press with the owner's words in the box places, the row
#     of what can be done now holds no request that stops a run, and the request buttons are off for the wait of a
#     permission card after the page moved one of them, whatever moved it (one observer, no list of drawings).
#   - V3 of the fixes after the owner's local check (log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md):
#     a press is never silent. Every press of a request button reaches one handler; one that cannot send looks so
#     (aria-disabled, styled as disabled) and says beside itself the first reason that holds.
#   - V1 and V7 of the same fixes: answer buttons, made in one place, stand after the request buttons of the wait card
#     and the create card and in the 返事 row that heads the composer, which holds nothing else; an answer's text never
#     enters the box; the requests' row ends with the request for a due branch's candidates; the visible sentence says
#     what an answer button sends and that consent to remember is never a button.
#   - U5: the session asks for the mode it was started with; a request for auto that Claude Code answers without
#     confirming is followed by one request for the asking mode and a notice of its own, an owner's is not, and the
#     start script chooses auto unless --ask.
#
# How a browser lays the views out is checked in assets/test_console_browser.mjs; how the page's script behaves, in
# assets/test_console_logic.mjs. All data is synthetic; no `claude` is run.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'
require 'json'
require 'minitest/autorun'

class KairomoneOwnerPageViewsTest < Minitest::Test
  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  PAGE = File.join(PACKAGE, 'assets', 'console.html')

  # What the usual view may take out of the layout, and nothing else.
  USUAL_HIDES = ['.usual #sec-record.fine', '.usual #sec-wait.none', '.usual .full-only', '.usual .hero .eyebrow', '.usual .log>li.line',
                 '.usual .log>li.turn-end', '.usual .wardrobe'].freeze
  # What is laid out in both views whatever the state (U1, U2): by id, then by class. The 返事 row, the branch notice
  # and its request since the fixes after the owner's local check (design 2026-12-17 V1, V7).
  ALWAYS_IDS = %w[view-toggle mode-badge conn gate kairomone-name kairomone-select hero art figure st-name st-form st-stages st-brief st-now
                  wait-note st-warn mode-row auto-switch mode-detail mode-note log thinking pending pending-list message reason send-msg
                  send interrupt stop sec-learn learn-topic learn-cycles learn-start learn-stop learn-msg st-growth st-used st-max st-remaining
                  st-lifetime st-policy st-learned q-create q-learn q-wait q-status q-recent q-backup q-draw
                  reply-row branch-note q-offer].freeze
  ALWAYS_CLASSES = %w[mode-help pending-help hint quick composer].freeze
  # Laid out unless a fact says there is nothing in them for the owner: only by the two rules above.
  BY_FACT = { 'sec-wait' => 'none', 'sec-record' => 'fine' }.freeze

  def html = @html ||= File.read(PAGE)
  def css = @css ||= html[%r{<style>(.*?)</style>}m, 1].gsub(%r{/\*.*?\*/}m, '')
  def script = @script ||= html[%r{<script>(.*)</script>}m, 1]
  def markup = @markup ||= html.sub(%r{<script>.*</script>}m, '').sub(%r{<style>.*</style>}m, '')

  # [[media condition or nil, selector, {property => value}], ...] for every rule of the sheet.
  def rules
    @rules ||= begin
      out = []
      rest = css.dup
      scan = lambda do |sheet, media|
        sheet.scan(/([^{}]+)\{([^{}]*)\}/) do |selectors, body|
          declared = body.split(';').filter_map { |pair| pair.split(':', 2).map(&:strip) if pair.include?(':') }.to_h
          selectors.split(',').map(&:strip).each { |s| out << [media, s, declared] }
        end
      end
      top = +''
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
        scan.call(rest[open + 1...close], rest[at + 6...open].strip)
        rest = rest[close + 1..]
      end
      scan.call(top, nil)
      out
    end
  end

  # The markup as a tree of [tag, attrs, children], text left out.
  def tree
    @tree ||= begin
      root = ['#root', {}, []]
      stack = [root]
      void = %w[img input br hr meta link path circle ellipse rect line]
      markup.scan(%r{<!--.*?-->|<(/?)([a-zA-Z][\w-]*)((?:\s+[^\s=>/]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(/?)>}m) do |close, name, raw, self_close|
        next if name.nil?

        tag = name.downcase
        if close == '/'
          at = stack.rindex { |n| n[0] == tag }
          stack.slice!(at..) if at&.positive?
          next
        end
        attrs = raw.to_s.scan(/([^\s=>\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/).to_h { |k, a, b, c| [k.downcase, a || b || c || ''] }
        node = [tag, attrs, []]
        stack.last[2] << node
        stack << node unless void.include?(tag) || self_close == '/'
      end
      root
    end
  end

  # => [[node, [ancestors, outermost first]], ...]
  def nodes(node = tree, above = [])
    node[2].flat_map { |child| [[child, above + [node]]] + nodes(child, above + [node]) }
  end

  def classes(node) = node[1].fetch('class', '').split

  def test_the_usual_view_takes_out_of_the_layout_a_closed_list_and_nothing_of_what_needs_the_owner
    hides = rules.select { |_, selector, body| selector.include?('.usual') && body['display'] == 'none' }.map { |_, s, _| s }.sort
    assert_equal USUAL_HIDES, hides, 'what a .usual rule takes out of the layout'
    # The line naming who a message goes to leaves sight the way .sr does, and stays for assistive technology.
    sr = rules.find { |media, selector, _| media.nil? && selector == '.sr' }[2]
    assert_equal sr, rules.find { |media, selector, _| media.nil? && selector == '.usual .send-to' }[2]
    # Nothing else of the usual view hides by another road.
    # (The style sheet cannot be proved to hide nothing by reading it: that a notice, a line that warns and a turn
    # that did not end as a success are in sight in the usual view is checked in a browser, test_console_browser.mjs.)
    rules.select { |_, selector, _| selector.include?('.usual') }.each do |_, selector, body|
      next if selector == '.usual .send-to'

      refute_includes %w[hidden collapse], body['visibility'], selector
      refute_equal '0', body['opacity'], selector
      %w[clip clip-path content-visibility transform font-size].each { |property| refute body.key?(property), "#{selector} sets #{property}" }
      refute_includes %w[absolute fixed], body['position'], "#{selector} is taken out of the flow"
      %w[width height max-width].each { |property| refute_match(/\A0|\A1px/, body[property].to_s, "#{selector} is given no room") }
      refute_match(/\A0/, body['max-height'].to_s, "#{selector} is given no room")
    end
    # Of the log, only the lines that narrate the machinery: a line that warns, a line marked to be kept (a resumed
    # session, the child's exit), and a turn that Claude Code marked as an error or that did not end as a success
    # are laid out again by a later rule of the same weight or more.
    shown = rules.select { |_, selector, body| selector.include?('.usual') && body['display'] == 'flex' }.map { |_, s, _| s }.sort
    assert_equal ['.usual .log>li.line.keep', '.usual .log>li.line.warn', '.usual .log>li.turn-end.bad', '.usual .log>li.turn-end.keep'], shown
    turn = script[/function handleTurnEnd\(ev\) \{(.*?)\n  \}/m, 1] or flunk 'no handleTurnEnd'
    assert_includes turn, "cut = !!subtype && subtype !== 'success';", 'a turn that did not end as a success'
    assert_includes turn, "el('li', 'turn-end' + (ev.is_error === true ? ' bad' : cut ? ' keep' : ''))", 'is marked to be laid out, whatever is_error says'
    assert_includes script, "addLine('line keep', 'Claude Code が終了しました（終了の状態: 0）。', ev.at)", 'and so is the child\'s exit'
    assert_operator css.index('.usual .log>li.line.warn'), :>, css.index('.usual .log>li.line,'), 'the rule that shows them comes after the one that hides'
    USUAL_HIDES.each { |selector| refute_match(/\.(?:msg|notice|alert|work|pending|mode-row|composer|warn-box|request)\b/, selector, selector) }
  end

  def test_what_needs_the_owner_carries_no_mark_of_the_detailed_view
    all = nodes
    by_id = all.to_h { |node, above| [node[1]['id'], [node, above]] }
    ALWAYS_IDS.each do |id|
      node, above = by_id.fetch(id) { flunk "##{id} is not in the page" }
      ([node] + above).each { |n| refute_includes classes(n), 'full-only', "##{id} is laid out in both views (#{n[0]}.#{classes(n).join('.')})" }
      assert_empty above.map { |n| n[1]['id'] } & BY_FACT.keys, "##{id} is not inside a card a fact can take out of the usual view"
    end
    ALWAYS_CLASSES.each do |cls|
      found = all.select { |node, _| classes(node).include?(cls) }
      refute_empty found, ".#{cls} is in the page"
      found.each { |node, above| ([node] + above).each { |n| refute_includes classes(n), 'full-only', ".#{cls} is laid out in both views" } }
    end
    # The two cards a fact can take out of the usual view start laid out: before the first status answer nothing is
    # known, and a card leaves the usual view only when it is known that nothing waits or that all is fine (U2).
    # They carry no other mark, and the script is the only writer of their class.
    BY_FACT.each do |id, word|
      node, = by_id.fetch(id)
      refute_includes classes(node), word, "##{id} is laid out until a fact says otherwise"
      refute_includes classes(node), 'full-only', id
    end
    # (After a switch of the individual the facts are drawn empty, which lays the record card out: driven in the logic tests.)
    assert_match(/function waitCard\(none\) \{\s*var cls = none \? 'card panel none' : 'card panel';/, script)
    assert_match(/function recordCard\(fine\) \{\s*var cls = fine \? 'card fine' : 'card';/, script)
    # A failed read lays the record card out: what it shows is then older than now.
    failed = script[/\}\)\.catch\(function \(\) \{(.*?)\}\)\.then\(function \(\) \{\s*state\.statusBusy = false;/m, 1] or flunk 'no failed-read branch'
    assert_includes failed, 'recordCard(false);'
    assert_equal 10, all.count { |node, _| classes(node).include?('full-only') }, 'the parts only the detailed view lays out (a new one is a decision)'
  end

  def test_no_assistant_text_is_moved_and_the_mode_row_is_laid_out_by_the_style_sheet_alone
    reply = script[/function addReply\(ev\) \{(.*?)\n  \}/m, 1] or flunk 'no addReply'
    assert_match(/append\(li\);\s*\z/, reply, 'a reply is appended to the log, and that is all')
    refute_match(/interim|foldReplies|turnReplies/, script, 'no rule moves a reply into a work group')
    card = script[/function toolCard\(id, name, at\) \{(.*?)\n  \}/m, 1] or flunk 'no toolCard'
    assert_equal 1, card.scan('group.list.appendChild').length, 'a work group takes tool cards and nothing else'
    refute_match(/\$\('mode-row'\)/, script, 'the script writes nothing to the mode row')
    row = rules.select { |_, selector, _| selector.match?(/\.mode-row\b/) && selector.include?('.usual') }
    assert_equal ['.usual .mode-row'], row.map { |_, s, _| s }
    refute row.first[2].key?('display'), 'the usual view lays the mode row out'
    assert_equal '1', row.first[2]['order'], 'at the foot of the conversation'
  end

  def test_the_usual_views_hero_stays_in_view_in_one_column_and_gives_way_to_a_request_and_to_a_warning
    one = rules.select { |media, _, _| media.to_s.start_with?('not all and ') }
    three = rules.select { |media, _, _| media.to_s.match?(/\A\(min-width:\d+px\) and \(min-height:\d+px\)\z/) }
    refute_empty one
    refute_empty three
    stuck = '.usual .app:not(.asking) .hero:not(.alert)'
    hero = one.find { |_, selector, _| selector == stuck } or flunk 'no rule for the usual view\'s hero at the window\'s top in one column'
    assert_equal %w[sticky 0], hero[2].values_at('position', 'top')
    assert_operator Integer(hero[2].fetch('z-index')), :<, Integer(one.find { |_, selector, _| selector == '.pending' }[2].fetch('z-index')),
                    'the held box of waiting requests lies over the hero, never under it'
    # The hero is at the top through that one selector alone, which names the states in which it is not: a request
    # waits, or it holds a warning.
    sticky = rules.select { |_, _, body| body['position'] == 'sticky' }.map { |media, selector, _| [media.to_s.start_with?('not all and '), selector] }
    assert_equal [[true, stuck]], sticky.select { |_, selector| selector.include?('.hero') }, 'nothing else makes the hero stay'
    plain = one.find { |_, selector, _| selector == '.usual .hero' } or flunk 'no compact hero'
    refute plain[2].key?('position'), 'the compact hero itself is in the flow'
    assert_empty rules.select { |_, selector, _| selector.match?(/\.usual \.asking \.hero|\.usual \.hero\.alert/) }, 'no rule has to take the hero back into the flow'
    assert_empty three.select { |_, selector, _| selector.include?('.usual') }, 'three columns do not scroll the page: nothing of the usual view is set there'
    # One value is the room the hero may take at the window's top: its own bound, and the scroll margin of everything
    # under the same ancestors, so that whatever a jump, a focus moved by the keyboard or the browser brings into view
    # comes to rest below it. While a request waits there is no margin: nothing is pushed down under the held box.
    room = rules.select { |_, _, body| body.key?('--hero-room') }.map { |media, selector, body| [media.to_s.start_with?('not all and ') ? 'one column' : media, selector, body['--hero-room']] }
    assert_equal [['one column', '.usual .app', '50vh'], ['(max-height:480px)', '.usual .app', '0px']], room, 'half the window at most, and none in a low window'
    assert_equal 'var(--hero-room)', hero[2].fetch('max-height'), 'the hero takes at most that room'
    assert_equal 'auto', hero[2].fetch('overflow-y'), 'and what does not fit scrolls inside it'
    margins = rules.select { |_, _, body| body.key?('scroll-margin-top') }.map { |media, selector, body| [media.to_s.start_with?('not all and '), selector, body['scroll-margin-top']] }
    assert_equal [[true, '.usual .app:not(.asking) *', 'var(--hero-room)'], [true, '.usual .app:not(.asking) .hero *', '0']], margins,
                 'everything under the hero\'s ancestors keeps the room clear, except while a request waits; what is inside the hero keeps none'
    assert_empty rules.select { |_, _, body| body.key?('scroll-padding-top') }
    # Where the hero is at the top and what keeps clear of it is never said through :has(): WebKit keeps the style of
    # a rule on the root after the :has() it hangs on stopped matching (measured 2026-11-30 with
    # log/kairomone_owner_page_20261130/tools/sticky_check.mjs), which left a landing under the held box.
    (rules.select { |_, _, body| body['position'] == 'sticky' || body.key?('--hero-room') || body.key?('scroll-margin-top') } +
     rules.select { |media, _, _| media == '(max-height:480px)' }).each do |_, selector, _|
      refute_includes selector, ':has(', "#{selector}: the stuck hero's state is carried by class selectors"
    end
    # No selector that needs :has shares a rule with one that does not: a browser without :has drops the whole rule.
    css.scan(/([^{}]+)\{[^{}]*\}/).flatten.each do |selectors|
      list = selectors.sub(/\A.*@media[^{]*\z/m, '').split(',').map(&:strip).reject(&:empty?)
      next if list.length < 2

      assert(list.none? { |selector| selector.include?(':has(') }, "#{selectors.strip[0, 80]}: a selector with :has stands in a list")
    end
    assert_includes script, "var cls = on ? 'card hero alert' : 'card hero';"
    # A low window: the hero is in the flow, so wherever it stays at the top at least half the window is left under it.
    low = rules.select { |media, _, _| media == '(max-height:480px)' }
    assert_equal [['.usual .app', nil], [stuck, 'static']], low.map { |_, selector, body| [selector, body['position']] },
                 'and does not stick, and keeps no room, in a window at most 480 px high'
    assert_equal %w[none visible], low.last[2].values_at('max-height', 'overflow')
    assert_operator css.index('@media (max-height:480px)'), :>, css.index(stuck + '{position:sticky'), 'that rule comes after the one it overrides'
    assert_includes markup, '<section id="hero" class="card hero"'
    app = nodes.find { |node, _| node[1]['id'] == 'app' } or flunk 'no #app'
    assert_equal %w[view], app[1].map { |n| n[1]['id'] }.compact, 'the page\'s app, which carries the asking mark, is inside the view'
  end

  def test_a_request_button_sends_through_the_one_send_and_never_the_owners_words
    # Design 2026-12-17 (log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md) V3, §10: ask()'s two
    # returns, silent until then, each write their reason beside the press; HELD_NOTE goes beside the press as well as
    # beside Send; an answer button never places its text. What is pinned below moved there from those three pins.
    ask = script[/function ask\(value, note\) \{(.*?)\n  \}/m, 1] or flunk 'no ask(value, note) function'
    assert_match(/var typed = current !== state\.placed \? current\.trim\(\) !== '' : state\.prefix !== '';/, ask,
                 'the owner\'s words are whatever no button placed, the words typed before an earlier placed text included')
    # Design 2026-12-17 V1 (the answer buttons' part): an answer's text never enters the box, so with the owner's words
    # there it sends nothing and says so beside the press, and otherwise send() takes its text as it is, the box left as
    # it was whatever becomes of the send (it was placed, then sent, until then).
    assert_match(/if \(isAnswer\(note\)\) \{ if \(typed\) noteSay\(note, ANSWER_HELD, 'held'\); else send\(note, value\); return; \}\s*place\(value, !typed\);/, ask,
                 'an answer button never places its text: with the owner\'s words in the box it sends nothing and says so beside the press')
    assert_match(/if \(typed\) \{ setSendMsg\(HELD_NOTE\); noteSay\(note, HELD_NOTE, 'held'\); return; \}\s*send\(note\);\s*\z/, ask,
                 'with them in the box a request press places, says so beside Send and beside the press, and sends nothing')
    assert_equal 1, script.scan(%r{'/message'}).length, 'one place sends a message'
    send = script[/function send\(note, text\) \{(.*?)\n  \}/m, 1] or flunk 'no send(note, text) function'
    assert_includes send, "var box = $('message'), boxed = text === undefined, value = boxed ? box.value : String(text);",
                    'the box as the owner left it, or an answer\'s own text'
    assert_includes send, "if (res.status === 202) { if (boxed) { if (box.value === value) box.value = ''; state.placed = ''; state.prefix = ''; } }",
                    'a text that was sent from the box is no longer a placed one; an answer\'s send leaves the box as it was'
    # 202 is the message taken, whatever sent it: the sentences for a refusal, and for a status at which the console
    # may or may not have acted, are reached only at another status (an answer's 202 once fell through to the last).
    assert_match(/if \(res\.status === 202\) \{ if \(boxed\) \{[^\n]*\} \}\s*else if \(res\.status === 409\)[^\n]*\s*else if \(res\.status === 413\)[^\n]*\s*(?:\/\/[^\n]*\n\s*)*else if \(res\.status !== 403\)/, send,
                 'no sentence is said of a 202, from the box or from an answer')
    assert_includes send, "var said = function (words) { setSendMsg(words); noteSay(note, words, 'sent'); };",
                    'what becomes of a send is said beside Send and in the note of the press that sent it'
    assert_includes send, 'if (res.status === 202) sentWell(note);', 'a send that succeeds takes its press\'s note'
    refute_match(/placeKey\(/, script, 'no control only places its text any more')
    # A press counts on a request button that stood still. How the hold behaves is driven in the logic and browser
    # tests; what is read here is its shape: one observer of the whole document and no list of drawings, the request
    # buttons being exactly the controls refreshControls turns on and off by `ready`, and `ready` including the hold.
    assert_match(/\A\s*(?:\/\/[^\n]*\n\s*)*if \(performance\.now\(\) < state\.stillAt\) \{ noteSay\(note, HOLD_SAID, 'off'\); return; \}\s*if \(state\.sending\) \{ noteSay\(note, ON_ITS_WAY, 'off'\); return; \}\s*var current/, ask,
                 'a held press, then a press while a message is on its way, returns before anything is placed or sent and says why beside the press, the hold first')
    assert_equal 1, script.scan('state.stillAt = performance.now() + ARM_MS;').length, 'one place holds, by the wait of a permission card'
    refute_match(/\bdrawn\(|MOVED_NOTE|state\.ready\b/, script, 'no bracket around a list of drawings, and no exemption for a drawing made while no button was ready')
    controls = script[/function refreshControls\(\) \{(.*?)\n  \}/m, 1] or flunk 'no refreshControls'
    # Design 2026-12-17 §5, §10: the request and answer buttons are turned off with aria-disabled, styled as disabled is,
    # instead of the disabled attribute, so that every press reaches the page; the console out of reach turns them off too.
    assert_includes controls, 'var ready = open && state.reachable && !state.sending && performance.now() >= state.stillAt;',
                    'the request buttons are off while one has just moved, and while the console cannot be reached'
    assert_includes controls, "askers().forEach(function (button) { looksOff(button, !ready || ownCondition(button) !== ''); });",
                    'every control whose place is read is turned on and off by `ready` (and its own condition), and no other'
    refute_match(/\.disabled = !ready\b|button\.disabled = (?:!ready|!open|true)\b/, controls, 'and none of them by the disabled attribute')
    asker_ids = script[/var ASKER_IDS = \[(.*?)\];/, 1].to_s.scan(/'([\w-]+)'/).flatten
    askers = script[/function askers\(\) \{(.*?)\n  \}/m, 1] or flunk 'no askers function'
    assert_equal %w[button.answer button.place button.q], askers.scan(/document\.querySelectorAll\('(button\.[\w-]+)'\)/).flatten.sort,
                 'the row\'s buttons, each card\'s and the answer buttons'
    assert_includes askers, 'ASKER_IDS.map($)'
    refute_match(/\$\('(?:#{asker_ids.join('|')})'\)\.disabled\b/, script, 'no request button of the cards is turned off by the disabled attribute')
    needs = script[/var OWN_NEEDS_SHOWN = \[(.*?)\];/, 1].to_s.scan(/'([\w-]+)'/).flatten
    assert_empty needs - asker_ids, 'a control\'s own condition is one of a request button\'s'
    places = script[/function places\(\) \{(.*?)\n  \}/m, 1] or flunk 'no places function'
    assert_includes places, 'askers().forEach('
    # A place is where a button stands and, for a button of the wait card, the item it asks for: the list is drawn
    # anew with every status answer, and the same place asking for another item is a move as well.
    assert_includes places, "+ '=' + (button.getAttribute('data-asks') || '')"
    wait_button = script[/function waitButton\(label, key, values\) \{(.*?)\n  \}/m, 1] or flunk 'no waitButton(label, key, values)'
    assert_includes wait_button, "button.setAttribute('data-asks', key + ' ' + Object.keys(values).map(function (k) { return values[k]; }).join(' '));"
    assert_includes wait_button, 'onPress(button, function (note) { askKey(key, values, note); });',
                    'what the button keeps as its item is what its press asks for, through the one handler (its own listener until 2026-12-17)'
    # Since design 2026-12-17 §4 the create card's request to see the waiting creation draft is made the same way.
    assert_equal 4, script.scan(/\bwaitButton\('[^']+', '(?:drawing|proposal|offer|draftShow)', \{/).length, 'every request button of the wait card and the draft\'s is made that way'
    assert_equal 5, script.scan(/\bwaitButton\(/).length
    # Design 2026-12-17 V1: each item of the wait card gains its answer button after its request button, the draft
    # likewise; an answer button is made in one place, keeps what it answers as a wait card's button does, sends its
    # own text through the one handler and ask(), and starts off by its look.
    answer = script[/function answerButton\(key, values, name\) \{(.*?)\n  \}/m, 1] or flunk 'no answerButton(key, values, name)'
    assert_includes answer, "if (!keys.every(function (k) { return answerValue(k, values[k]); })) return null;", 'a value that fails its pattern makes no button'
    assert_includes answer, "button = el('button', 'answer', fill(ANSWER_LABEL[key], shown));", 'its label is set as text'
    assert_includes answer, "button.setAttribute('data-asks', key + ' ' + keys.map(function (k) { return values[k]; }).join(' '));"
    assert_includes answer, 'looksOff(button, true);'
    assert_includes answer, 'onPress(button, function (note) { ask(text, note); });'
    assert_equal 1, script.scan(/el\('button', 'answer'/).length, 'one place makes an answer button'
    waiting = script[/function renderWaiting\(waiting, failed\) \{(.*?)\n  \}/m, 1] or flunk 'no renderWaiting'
    assert_match(/waitButton\('見せてもらう', 'drawing', .*?\n(?:\s*\/\/[^\n]*\n)*\s*var answer = drawn && state\.shown \? answerButton\('drawing', /m, waiting,
                 'a drawing\'s answer after its request, only where its picture is shown')
    assert_match(/waitButton\('見せてもらう', 'proposal', .*?\n\s*var answer = state\.shown \? proposalAnswer\(p\) : null;/m, waiting)
    assert_match(/waitButton\('くわしく聞く', 'offer', .*?\n\s*if \(choices\[i\]\) li\.appendChild\(choices\[i\]\);/m, waiting)
    draft = script[/function renderDraft\(d\) \{(.*?)\n  \}/m, 1] or flunk 'no renderDraft'
    assert_match(/waitButton\('見せてもらう', 'draftShow', \{ draft: d\.draft \}\)\);\s*if \(answer\) li\.appendChild\(answer\);/, draft)
    settle = script[/function settle\(\) \{(.*?)\n  \}/m, 1] or flunk 'no settle function'
    assert_match(/var now = places\(\);\s*if \(now === state\.seen\) return;\s*state\.seen = now;\s*state\.stillAt = performance\.now\(\) \+ ARM_MS;\s*held\(\);\s*setTimeout\(held, ARM_MS \+ 20\);/, settle)
    held = script[/function held\(\) \{(.*?)\n  \}/m, 1] or flunk 'no held function'
    assert_match(/refreshControls\(\);\s*if \(state\.watcher\) state\.watcher\.takeRecords\(\);\s*state\.seen = places\(\);/, held,
                 'turning the buttons off or on is not a move of the page\'s: the hold cannot feed itself')
    boot = script[/function boot\(\) \{(.*)\n  \}\n\n  boot\(\);/m, 1] or flunk 'no boot function'
    assert_includes boot, 'state.watcher = new MutationObserver(settle);'
    assert_includes boot, 'state.watcher.observe(document.body, { childList: true, subtree: true, attributes: true, characterData: true });'
    # An element's load and error events never reach the window (the DOM gives a document no parent for a load
    # event): the listener for an image stands on the document and captures.
    assert_includes boot, "document.addEventListener('load', settle, true);"
    assert_includes boot, "document.addEventListener('error', settle, true);"
    refute_match(/window\.addEventListener\('(?:load|error)'/, script, 'no listener on the window stands for an image')
    assert_includes boot, "window.addEventListener('scroll', look, true);"
    assert_includes boot, "window.addEventListener('resize', look);"
    assert_match(/function look\(\) \{ state\.seen = places\(\); \}/, script, 'the owner\'s own scroll and resize only refresh the reading')
    # Only those two listeners take the reading anew without holding: a drawing of the page's that did so would
    # pass its own move off as the owner's.
    refute_match(/\blook\(\);/, script, 'no drawing of the page calls look()')
    assert_equal 2, script.scan(/addEventListener\('\w+', look\b/).length
    # Two rows: the buttons that move the page, and the requests a press sends. A button that sends never stands where
    # one that moves stood, the requests shown by a fact come last in their row, and no request stops a run. Design
    # 2026-12-17 (V1, §4 Where, §8): the 返事 row heads the composer above them and holds answer buttons only, which the
    # script makes (the markup holds none); the request for a due branch's candidates, q-offer, comes last.
    rows = nodes.select { |node, _| classes(node).include?('quick') }.map { |node, _| [classes(node), node[2].select { |n| n[0] == 'button' }, node] }
    assert_equal [%w[quick reply], %w[quick go], %w[quick]], rows.map(&:first)
    replies, moves, sends = rows.map { |row| row[1] }
    reply_row = rows.first[2]
    assert_equal ['reply-row', '返事'], reply_row[1].values_at('id', 'aria-label')
    assert reply_row[1].key?('hidden'), 'the 返事 row takes no room until it holds a button'
    assert_empty reply_row[2], 'the markup puts nothing in the 返事 row: the script fills it with answer buttons only'
    assert_empty replies
    composer = nodes.find { |node, _| classes(node).include?('composer') }&.first or flunk 'no composer'
    assert_equal reply_row, composer[2].first, 'the 返事 row heads the composer'
    fill = script[/function renderReplies\(\) \{(.*?)\n  \}/m, 1] or flunk 'no renderReplies'
    # The row is drawn from the answers alone, and only when that changes it (implementation review 2026-12-18: a button
    # replaced under a press takes the press with it): the buttons are gathered, then handed to the one place that draws.
    assert_match(/buttons\.forEach\(function \(button\) \{ if \(button\) fresh\.push\(button\); \}\);/, fill)
    assert_match(/drawList\(row, fresh\);\s*row\.hidden = !row\.firstChild;/, fill, 'drawn through drawList, which leaves alone what would not change')
    refute_match(/clear\(row\)|row\.appendChild/, fill, 'the row is neither emptied nor filled outside drawList')
    assert_equal ['draftAnswer(read.draft)', 'choiceAnswers(read.offer)', 'map(proposalAnswer)'], fill.scan(/draftAnswer\(read\.draft\)|choiceAnswers\(read\.offer\)|map\(proposalAnswer\)/),
                 'what the row appends is answer buttons, made from the latest read, and nothing else'
    assert_equal [%w[q-create create], %w[q-learn learn], %w[q-wait wait]], moves.map { |b| b[1].values_at('id', 'data-jump') }
    assert(moves.none? { |b| b[1].key?('data-place') || classes(b).include?('q') }, 'no button of the first row sends')
    assert_equal [%w[q-status status], %w[q-recent recent], %w[q-backup backup], %w[q-draw draw], %w[q-offer offerAsk]],
                 sends.map { |b| b[1].values_at('id', 'data-place') }
    assert(sends.none? { |b| b[1].key?('data-jump') }, 'no button of the second row moves the page')
    labels = markup.scan(%r{<button\b[^>]*\bid="(q-[a-z]+)"[^>]*>([^<]*)</button>}).to_h
    %w[q-create q-learn q-wait].each { |id| assert_match(/へ\z/, labels.fetch(id), "#{id} moves the page, and its label says so") }
    assert_equal 'いまの姿の絵の案を描いて見せて', labels.fetch('q-draw'), 'the label is the sentence the press sends'
    assert_equal '職業の候補を出して', labels.fetch('q-offer')
    # No label, summary or caption still says that a button places text.
    refute_match(/頼む文を置く|依頼の文を置く|文を置くだけ|送るのはあなた/, markup)
    hint = markup[%r{<p class="hint">(.*?)</p>}m, 1].to_s.gsub(/<[^>]+>/, '')
    assert_match(/押すとその文をすぐ送ります/, hint, 'the visible sentence says what a press sends')
    # Design 2026-12-17 V1: answer buttons accept or choose, at once; consent to remember is never a button (until then
    # the sentence said that no button sent an acceptance or a choice).
    assert_match(/案を受け入れる・作る・候補を選ぶボタンも、押すとその返事をすぐ送ります/, hint, 'what an answer button sends')
    assert_match(/会話を覚えてよいという返事は、ボタンでは送りません/, hint, 'and what no button sends')
  end

  # Design 2026-12-17 V3, §5 (log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md): a press is never
  # silent. Its shape as the script and the style sheet hold it; what a press says when is driven in the logic tests.
  def test_every_press_of_a_request_button_reaches_one_handler_and_a_button_that_cannot_send_looks_so
    asker_ids = script[/var ASKER_IDS = \[(.*?)\];/, 1].to_s.scan(/'([\w-]+)'/).flatten
    pressed = script[/function pressed\(button, act\) \{(.*?)\n  \}/m, 1] or flunk 'no pressed(button, act)'
    assert_match(/\A\s*var note = pressNote\(button\);\s*if \(isOff\(button\)\) \{ noteSay\(note, offWhy\(button\), 'off'\); return; \}\s*act\(note\);\s*\z/, pressed,
                 'the look decides: a press on a button that looks off sends nothing and says the first reason that holds')
    assert_includes script, "function onPress(button, act) { button.addEventListener('click', function () { pressed(button, act); }); }"
    assert_includes script, "function isOff(button) { return button.getAttribute('aria-disabled') === 'true'; }"
    bind = script[/function bind\(\) \{(.*?)\n  \}\n\n  boot\(\);/m, 1] or flunk 'no bind function'
    asker_ids.each { |id| assert_includes bind, "onPress($('#{id}'), ", "#{id}: its press goes through the one handler" }
    refute_match(/\$\('(?:#{asker_ids.join('|')})'\)\.addEventListener\('click'/, script, 'and through no listener of its own')
    assert_includes bind, "onPress(button, function (note) { if (has(PLACE, button.getAttribute('data-place'))) askKey(button.getAttribute('data-place'), null, note); });",
                    'the row\'s request buttons too'
    assert_includes bind, "$('send').addEventListener('click', function () { send(); });", 'the owner\'s own Send passes no note'
    # The first reason that holds, in the memo's order: the hold, #reason's sentence, the control's own condition, a
    # message on its way; else the page is settling. The two sentences the memo gives are the page's, as it gives them.
    reasons = script[/function namedReasons\(button\) \{(.*?)\n  \}/m, 1] or flunk 'no namedReasons(button)'
    assert_match(/\[performance\.now\(\) < state\.stillAt \? HOLD_SAID : '', \$\('reason'\)\.hidden \? '' : \$\('reason'\)\.textContent, ownCondition\(button\),\s*state\.sending \? ON_ITS_WAY : ''\]/,
                 reasons)
    assert_includes script, 'function offWhy(button) { return namedReasons(button)[0] || SETTLING; }'
    assert_includes script, "var HOLD_SAID = '画面が動いた直後だったので、送りませんでした。いまそこにあるボタンを確かめてください。';"
    assert_includes script, "var SETTLING = '画面を整えています。少し待ってください。';"
    controls = script[/function refreshControls\(\) \{(.*?)\n  \}/m, 1] or flunk 'no refreshControls'
    assert_match(/else if \(state\.consoleStopped\) reason = REASONS\.stopped;\s*else if \(state\.stopping\) reason = REASONS\.stopping;\s*(?:\/\/[^\n]*\n\s*)*else if \(!state\.reachable\) reason = REASONS\.unreachable;/,
                 controls, '#reason has a sentence for the page stopping the console and for a console out of reach')
    assert_match(/\$\('reason'\)\.hidden = !reason;\s*sweepNotes\(\);/, controls, 'a note about a button that was off is weighed against the reasons once #reason is written')
    # Each press's own note: a p.press-note, announced, made with the page's own element and set as text.
    assert_includes script, "note.node = el('p', 'press-note');"
    assert_includes script, "note.node.setAttribute('role', 'status');"
    assert_includes script, 'note.node.textContent = words;'
    # The look is styled as disabled is, and every request button starts off by its look, never by the attribute.
    off = rules.select { |media, selector, _| media.nil? && ['button:disabled', 'button[aria-disabled="true"]'].include?(selector) }
    assert_equal 2, off.length, 'one rule styles both'
    assert_equal off.first[2], off.last[2]
    (asker_ids + %w[q-status q-recent q-backup q-draw q-offer]).each do |id|
      node, = nodes.find { |n, _| n[1]['id'] == id } || flunk("##{id} is not in the page")
      assert_equal 'true', node[1]['aria-disabled'], "##{id} starts off by its look"
      refute node[1].key?('disabled'), "##{id} never carries the disabled attribute"
    end
    # Jump buttons are never off and are unchanged.
    jumps = nodes.select { |node, _| node[0] == 'button' && classes(node).include?('jump') }
    refute_empty jumps
    jumps.each { |node, _| refute(node[1].key?('aria-disabled') || node[1].key?('disabled'), "#{node[1]['id'] || node[1]['data-jump']} is never off") }
    jump_button = script[/function jumpButton\(key, label, cls\) \{(.*?)\n  \}/m, 1] or flunk 'no jumpButton'
    refute_match(/aria-disabled|looksOff|onPress/, jump_button)
  end
end

class KairomoneOwnerPageStartModeTest < Minitest::Test
  KC = Kairomone::Console
  FALLBACK = 'Claude Code did not confirm auto mode, so the console asked for the asking mode instead.'
  N12 = 'Claude Code did not confirm the mode change; choose the mode again.'

  def build(mode: nil)
    @writes = []
    @session = KC::Session.new(writer: ->(message) { @writes << JSON.parse(JSON.generate(message)) }, clock: -> { Time.utc(2031, 2, 3) })
    mode ? @session.start!(mode: mode) : @session.start!
    @session
  end

  def events(kind = nil) = @session.events_after(0).select { |e| kind.nil? || e['kind'] == kind }
  def mode_writes = @writes.select { |w| w.dig('request', 'subtype') == 'set_permission_mode' }
  def notices = events('notice').map { |e| e['text'] }
  def feed(line) = @session.handle_line("#{JSON.generate(line)}\n")
  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }
  def refuse(id) = { 'type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'no' } }

  def test_the_session_asks_first_for_the_mode_it_was_started_with_and_accepts_nothing_before_a_confirmation
    build
    assert_equal ['manual'], mode_writes.map { |w| w.dig('request', 'mode') }, 'without a mode, the asking mode as before'
    build(mode: 'ask')
    assert_equal ['manual'], mode_writes.map { |w| w.dig('request', 'mode') }
    build(mode: 'auto')
    assert_equal ['auto'], mode_writes.map { |w| w.dig('request', 'mode') }
    opened = events('mode_request')
    assert_equal [%w[auto console]], opened.map { |e| e.values_at('target', 'by') }
    assert_equal [false, 'mode_unconfirmed'], [@session.accepting?, @session.accept_reason]
    assert_equal [:refused, 'mode_unconfirmed'], @session.send_message('hello'), 'nothing is accepted before Claude Code confirms'
    feed(answer(mode_writes.first['request_id'], 'auto'))
    assert_equal ['confirmed'], events('mode_request_closed').map { |e| e['outcome'] }
    assert_equal [true, 'auto', false], [@session.accepting?, @session.mode_word, @session.asking?]
    assert_empty notices
    assert_raises(ArgumentError) { KC::Session.new(writer: ->(_) {}).start!(mode: 'bypass') }
  end

  def test_an_answer_that_does_not_confirm_the_consoles_request_for_auto_is_followed_by_one_request_for_the_asking_mode
    { 'an error answer' => ->(id) { refuse(id) }, 'another word' => ->(id) { answer(id, 'default') } }.each do |what, reply|
      build(mode: 'auto')
      feed(reply.call(mode_writes.first['request_id']))
      assert_equal %w[auto manual], mode_writes.map { |w| w.dig('request', 'mode') }, "#{what}: one request for the asking mode follows"
      assert_equal [FALLBACK], notices, "#{what}: the console says what it did, and not that the owner should choose again"
      assert_equal [%w[auto console], %w[default console]], events('mode_request').map { |e| e.values_at('target', 'by') }, what
      assert_equal false, @session.accepting?, "#{what}: still nothing is accepted"
      feed(answer(mode_writes.last['request_id'], 'default'))
      assert_equal [true, true], [@session.accepting?, @session.asking?], "#{what}: the asking mode, confirmed"
      assert_equal 2, mode_writes.length, "#{what}: and no third request"
    end
    # The fallback's own failure is today's: N12, and no further request.
    build(mode: 'auto')
    feed(refuse(mode_writes.first['request_id']))
    feed(refuse(mode_writes.last['request_id']))
    assert_equal [FALLBACK, N12], notices
    assert_equal 2, mode_writes.length
    assert_equal false, @session.accepting?
  end

  # Claude Code answers the request for auto with a word that does not ask. The request for the asking mode that
  # follows is then one "back from a mode that does not ask": as for an owner's switch back, Claude Code's answer
  # alone does not confirm it, its status report must agree. Until that report nothing is accepted and nothing more
  # is asked (no time limit ends a mode request: declared open in the design's U5).
  def test_a_fallback_after_a_word_that_does_not_ask_is_confirmed_only_by_the_status_report
    build(mode: 'auto')
    feed(answer(mode_writes.first['request_id'], 'acceptEdits'))
    assert_equal %w[auto manual], mode_writes.map { |w| w.dig('request', 'mode') }
    assert_equal [FALLBACK], notices
    assert_equal ['other_word'], events('mode_request_closed').map { |e| e['outcome'] }
    feed(answer(mode_writes.last['request_id'], 'default'))
    assert_equal ['other_word'], events('mode_request_closed').map { |e| e['outcome'] }, 'the answer alone leaves the request open'
    assert_equal [false, 'mode_unconfirmed'], [@session.accepting?, @session.accept_reason]
    assert_equal [:refused, 'mode_unconfirmed'], @session.send_message('hello')
    feed('type' => 'system', 'subtype' => 'status', 'permissionMode' => 'default')
    assert_equal %w[other_word confirmed], events('mode_request_closed').map { |e| e['outcome'] }
    assert_equal [true, true], [@session.accepting?, @session.asking?], 'the status report confirms the asking mode'
    assert_equal 2, mode_writes.length, 'and no third request was made on the way'
    assert_equal [FALLBACK], notices
  end

  def test_only_the_consoles_own_request_falls_back
    # An owner's request for auto that is not confirmed is the owner's to make again.
    build(mode: 'ask')
    feed(answer(mode_writes.first['request_id'], 'default'))
    assert_equal :sent, @session.request_mode('auto')
    feed(refuse(mode_writes.last['request_id']))
    assert_equal [N12], notices
    assert_equal %w[manual auto], mode_writes.map { |w| w.dig('request', 'mode') }, 'no request follows an owner\'s'
    # The child's exit closes the console's request; nothing is asked of a child that is gone.
    build(mode: 'auto')
    @session.child_exited(1)
    assert_equal ['child_exited'], events('mode_request_closed').map { |e| e['outcome'] }
    assert_equal ['auto'], mode_writes.map { |w| w.dig('request', 'mode') }
    # A console that stopped asks for nothing more.
    build(mode: 'auto')
    @session.stop!(by: 'test')
    feed(refuse(mode_writes.first['request_id']))
    assert_equal ['auto'], mode_writes.map { |w| w.dig('request', 'mode') }
  end

  def test_the_start_script_chooses_auto_unless_ask
    console = File.read(File.expand_path('templates/skillsets/kairomone/scripts/kairomone_console.rb', __dir__))
    assert_includes console, "session.start!(resumed: !options[:resume].nil?, session_id: options[:resume], mode: options[:ask] ? 'ask' : 'auto')"
    assert_includes console, "p.on('--ask',"
    assert_match(/options\[:stop\] && \(.*\|\| options\[:ask\]\)/, console, '--stop takes no --ask')
    child = File.read(File.expand_path('templates/skillsets/kairomone/lib/kairomone/console/child.rb', __dir__))
    assert_includes child, "'--permission-mode', 'manual'", 'the child still starts in the asking mode: auto comes only by Claude Code\'s own confirmation'
    session = File.read(File.expand_path('templates/skillsets/kairomone/lib/kairomone/console/session.rb', __dir__))
    assert_includes session, "def start!(resumed: false, session_id: nil, mode: 'ask')", 'the session\'s own default is the asking mode'
  end
end
