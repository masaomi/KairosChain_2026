# frozen_string_literal: true

# Kairomone garden page, implementation review round 1, the server side
# (design log/kairomone_garden_20261123/garden_page_design_20261125.md, its
# last section, "Implementation review round 1 (2026-11-26): the rules now in
# force", R7 and R8):
#
#   - art_page lists the newest three waiting drawings that pass the art check
#     and says waiting_more when at least one more that passes waits beyond
#     them; a waiting drawing that fails the check is not counted (R7);
#   - the console's status payload passes waiting_more on as it is (R7);
#   - Session#start! names, on child_started, the one MCP server the child
#     runs as mcp_server, and leaves it out for none or for a name that fails
#     the server-name rule (R8);
#   - the console script hands the project's server name to the Session (R8).
#
# Written from the design memo, not from the code it judges. The page's side
# of both rules is driven in templates/skillsets/kairomone/assets/
# test_console_logic.mjs. All data is synthetic and confined to temporary
# hosts; no `claude` is run and no socket is opened.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone', __dir__)

require 'minitest/autorun'
require 'json'
require 'digest'
require 'tmpdir'
require 'fileutils'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneGardenReviewR1WaitingTest < Minitest::Test
  include Kairomone09Support

  # A distinct drawing that passes the art check.
  def drawing(n) = Kairomone::Art::EGG.sub('Kairomone egg', "Waiting drawing #{n}")

  # A waiting drawing that no longer passes the art check (the rules changed after it was proposed): written as the
  # proposal file propose_art writes, since propose_art refuses such a drawing today.
  def failing_proposal(store, n, proposed_at)
    svg = drawing(n).sub('<title>', '<script>1</script><title>')
    refute Kairomone::Art.valid?(svg), 'fixture: the drawing fails the art check'
    store.send(:write_piece, 'proposals', { 'kind' => 'art', 'svg' => svg, 'sha256' => Digest::SHA256.hexdigest(svg.b), 'stage' => 'egg',
                                             'form' => FORM, 'level' => 1, 'milestone' => Kairomone::Vocabulary.milestone(1),
                                             'proposed_at' => proposed_at })
  end

  def art_page(store) = store.send(:art_page, store.chain, store.progression_status[:level])

  # waiting.art as the console's status payload carries it, after the JSON the page reads.
  def payload_art(id = 'momo') = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, id))).dig('waiting', 'art')

  def test_waiting_more_is_false_with_up_to_three_passing_drawings_and_true_with_four
    store = create
    proposals = []
    0.upto(3) do |n|
      page = art_page(store)
      assert_equal [n, false], [page[:waiting].length, page[:waiting_more]], "#{n} waiting: all listed, no more"
      art = payload_art
      assert art.key?('waiting_more'), 'the payload names waiting_more even when it is false'
      assert_equal [n, false], [art['waiting'].length, art['waiting_more']], "#{n} waiting: the payload passes it on"
      proposals << store.propose_art(svg: drawing(n), form: FORM)[:proposal]
    end
    page = art_page(store)
    assert_equal [3, true], [page[:waiting].length, page[:waiting_more]], 'four waiting: three listed, and more wait'
    assert_empty page[:waiting].map { |w| w[:proposal] } - proposals, 'the three listed are waiting proposals'
    art = payload_art
    assert_equal [3, true], [art['waiting'].length, art['waiting_more']], 'the payload passes waiting_more on'
    store.propose_art(svg: drawing(4), form: FORM)
    assert_equal [3, true], art_page(store).values_at(:waiting, :waiting_more).then { |w, more| [w.length, more] }, 'five waiting: still three listed, and more'
  end

  def test_a_waiting_drawing_that_fails_the_art_check_is_not_counted
    store = create
    passing = 3.times.map { |n| store.propose_art(svg: drawing(n), form: FORM)[:proposal] }
    newest = failing_proposal(store, 10, '2099-01-01T00:00:00Z')
    oldest = failing_proposal(store, 11, '2000-01-01T00:00:00Z')
    page = art_page(store)
    assert_equal passing.sort, page[:waiting].map { |w| w[:proposal] }.sort, 'only the drawings that pass the check are listed'
    refute_includes page[:waiting].map { |w| w[:proposal] }, newest
    refute_includes page[:waiting].map { |w| w[:proposal] }, oldest
    assert_equal false, page[:waiting_more], 'three that pass and two that fail: nothing more waits'
    assert_equal false, payload_art['waiting_more']
    store.propose_art(svg: drawing(3), form: FORM)
    assert_equal true, art_page(store)[:waiting_more], 'a fourth that passes is counted'
    assert_equal true, payload_art['waiting_more']
  end

  def test_waiting_more_comes_whatever_image_is_shown
    store = create
    4.times { |n| store.propose_art(svg: drawing(n), form: FORM) }
    assert_equal ['egg', true], art_page(store).values_at(:shown, :waiting_more), 'beside the egg'
    grow_exactly(store, 5)
    assert_equal ['starter', true], art_page(store).values_at(:shown, :waiting_more), 'beside the starter'
    assert_equal ['starter', true], payload_art.values_at('shown', 'waiting_more')
  end
end

class KairomoneGardenReviewR1SessionTest < Minitest::Test
  KC = Kairomone::Console

  # The child_started event of a Session made with +options+, as the page reads it.
  def started(**options)
    session = KC::Session.new(writer: ->(_message) {}, **options)
    session.start!
    JSON.parse(JSON.generate(session.events_after(0))).find { |e| e['kind'] == 'child_started' } or flunk 'no child_started'
  end

  def test_child_started_names_the_mcp_server_when_its_name_passes_the_rule
    ['kairos-chain', 'kc', 'K_1-x', '42', 'k' * 64].each do |name|
      event = started(server: name)
      assert_equal name, event['mcp_server'], name
      assert_equal [false, 'child_started'], event.values_at('resumed', 'kind'), "#{name}: the event is otherwise as before"
    end
  end

  def test_child_started_names_no_server_for_none_or_a_name_that_fails_the_rule
    refute started.key?('mcp_server'), 'a Session made with no server'
    [nil, '', 'kairos chain', "kairos-chain\n", 'k' * 65, '../x', 'kairos.chain', 'カイロス', 42, :kairos_chain, ['kc']].each do |name|
      event = started(server: name)
      refute event.key?('mcp_server'), "#{name.inspect}: no mcp_server"
      assert_equal 'child_started', event['kind'], "#{name.inspect}: the session still starts"
    end
  end

  def test_a_resumed_session_names_its_server_too
    session = KC::Session.new(writer: ->(_message) {}, server: 'kairos-chain')
    session.start!(resumed: true, session_id: 'resume-session-7f3a')
    event = JSON.parse(JSON.generate(session.events_after(0))).find { |e| e['kind'] == 'child_started' }
    assert_equal ['kairos-chain', true, 'resume-session-7f3a'], event.values_at('mcp_server', 'resumed', 'session_id')
  end
end

class KairomoneGardenReviewR1ScriptTest < Minitest::Test
  SCRIPT = File.expand_path('templates/skillsets/kairomone/scripts/kairomone_console.rb', __dir__)

  # A static reading: the console starts no child here.
  def test_the_console_script_hands_the_projects_server_name_to_the_session
    made = File.read(SCRIPT).lines.select { |line| line.include?('Session.new(') }
    assert_equal 1, made.length, 'the script makes one Session'
    assert_match(/\bserver:\s*project\.server_name\b/, made.first, 'with the .mcp.json server name the project read')
  end
end
