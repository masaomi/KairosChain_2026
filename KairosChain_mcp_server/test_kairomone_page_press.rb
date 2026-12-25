# frozen_string_literal: true

# The owner page's presses of 2026-12-24 (log/kairomone_update_20261224), as far as they can be read in the page itself:
# what must agree between its style sheet, its markup and its script. What a press does is driven in
# assets/test_console_logic.mjs and, with a real pointer, in assets/test_console_browser.mjs.
require 'minitest/autorun'

class KairomonePagePressTest < Minitest::Test
  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)

  def html = @html ||= File.read(PAGE)
  def css = @css ||= html[%r{<style>(.*?)</style>}m, 1].gsub(%r{/\*.*?\*/}m, '')
  def script = @script ||= html[%r{<script>(.*)</script>}m, 1]
  def markup = @markup ||= html.sub(%r{<script>.*</script>}m, '').sub(%r{<style>.*?</style>}m, '')

  def test_the_script_asks_for_three_columns_by_the_condition_the_style_sheet_lays_them_out_by
    asked = script[/var THREE_COLUMNS = '([^']+)';/, 1] or flunk 'no THREE_COLUMNS'
    assert_includes css, "@media #{asked}{", 'the three-column rule'
    assert_includes css, "@media not all and #{asked}{", 'and its negation, one column'
  end

  def test_the_held_box_has_its_own_interrupt_and_stop_in_one_column_only_and_they_act_through_the_same_functions
    head = markup[%r{<div class="pending-head">(.*?)</div></div>}m, 1] or flunk 'no pending-head'
    assert_equal [%w[held-interrupt 中断], %w[held-stop 停止]], head.scan(%r{<button type="button" id="([\w-]+)" class="\w+" disabled>([^<]+)</button>})
    assert_match(/<section id="pending".*?>\s*<div class="pending-top">\s*<div class="pending-head">/m, markup, 'at the head of the held box')
    top = markup[%r{<div class="pending-top">(.*?)\n        </div>}m, 1] or flunk 'no pending-top'
    assert_includes top, '<p id="held-msg"', 'what became of a press stays in view with the pair'
    assert_match(/^\.held-turn,\.held-msg\{display:none\}/, css, 'three columns show the pair beside Send')
    one = css.scan(/@media not all and \(min-width:1280px\) and \(min-height:721px\)\{(.*)\}$/).flatten.find { |body| body.include?('.held-turn') } or flunk 'no one-column rule'
    assert_match(/\.held-turn\{display:flex\b/, one)
    assert_match(/\.pending-top\{position:sticky;top:0;/, one, 'in view while the box is scrolled')
    %w[interrupt stop].each do |name|
      assert_includes script, "$('#{name}').addEventListener('click', #{name});"
      assert_includes script, "$('held-#{name}').addEventListener('click', heldPress(#{name}));"
    end
  end

  # While the page moves itself to the conversation nothing of it takes the pointer but what does not move or has a hold of
  # its own: the held box, the layer of a picture shown large (a press on it must not reach an answer button under it), and
  # exactly the request buttons the script holds (askers).
  def test_the_pages_own_move_leaves_the_pointer_to_the_held_box_the_large_picture_and_the_request_buttons_alone
    assert_includes css, '.app[data-moving="true"]{pointer-events:none}'
    left = css[/^\.app\[data-moving="true"\] :is\(([^)]*)\)\{pointer-events:auto\}/, 1] or flunk 'no exceptions'
    asks = script[/function askers\(\) \{(.*?)\n  \}/m, 1].scan(/querySelectorAll\('([^']+)'\)/).flatten
    ids = script[/var ASKER_IDS = \[([^\]]*)\];/, 1].scan(/'([^']+)'/).flatten.map { |id| "##{id}" }
    assert_equal ['.pending', '.zoom', *asks, *ids].sort, left.split(',').sort
  end

  def test_the_hint_says_that_the_view_moves_and_only_where_it_does
    hint = markup[%r{<p class="hint">(.*?)</p>}m, 1].to_s
    assert_match(%r{<span class="column-hint">送ると、返事が見えるように、この会話の欄へ画面が移ります。</span>}, hint)
    assert_match(/^\.kbd-hint,\.column-hint\{display:none/, css)
    assert_equal 1, css.scan('.column-hint{display:inline}').length
    assert_equal 1, script.scan('carry();').length, 'one place moves the view: a message the console took'
    # From the box too since the fixes of 2026-12-24: the hero held at the top covered the reply to what was typed there.
    # Not once the owner has done something since the press: the page may have shown them the message before this answer.
    assert_includes script, 'if (res.status === 202 && state.touched === touched) carry();'
  end
end
