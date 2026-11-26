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
# Implementation review round 2 (the memo's last section, R11, in force over
# the earlier rules where they disagree):
#
#   - a mode word is a non-empty string: an empty one in Claude Code's answer
#     gives N12 and no mode event, on the init line takes the mismatch path,
#     and on a status line is ignored, while a non-empty word still reports a
#     mode from each source;
#   - the status payload's policy says declared and not readable for an
#     unreadable claim counter as for an unreadable policy file, the shapes
#     the page's policy line reads (Policy#status, policy.rb:55-64).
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

# Implementation review round 2 (the memo's last section, "Implementation review round 2 (2026-11-26): R11, the rules
# added"): a mode word is a non-empty string. The session reports a mode only for a non-empty string from Claude Code's
# answer, its init line or its status line; an empty one is no report: N12 on an answer, the mismatch path on init,
# nothing on status. Lines follow the shapes of test_kairomone_console.rb's ConsoleLines.
class KairomoneGardenReviewR2ModeWordTest < Minitest::Test
  KC = Kairomone::Console
  FIXTURE = File.expand_path('templates/skillsets/kairomone/assets/fixtures/plain_samples.json', __dir__)
  # The notice the page's N12 row translates, as the fixture holds it from the package's source.
  N12 = JSON.parse(File.read(FIXTURE)).fetch('samples').find { |s| s['row'] == 'N12' }.fetch('text')

  def build
    @writes = []
    @session = KC::Session.new(writer: ->(message) { @writes << JSON.parse(JSON.generate(message)) })
    @session.start!
  end

  # Started and confirmed in the asking mode: the console's first mode request answered with default.
  def confirmed
    build
    feed(answer(mode_requests.first.fetch('request_id'), 'default'))
    assert @session.accepting?, 'fixture: confirmed in the asking mode'
  end

  def feed(line) = @session.handle_line("#{JSON.generate(line)}\n")
  def events = JSON.parse(JSON.generate(@session.events_after(0)))
  def of(kind) = events.select { |e| e['kind'] == kind }
  def requests(subtype) = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == subtype }
  def mode_requests = requests('set_permission_mode')
  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }
  def init(fields) = { 'type' => 'system', 'subtype' => 'init', 'session_id' => 'r11-session' }.merge(fields)
  def status(word) = { 'type' => 'system', 'subtype' => 'status', 'status' => nil, 'permissionMode' => word }

  # What one line adds: its events without their number and time, and what the console writes to Claude Code, a
  # request ID without its random part.
  def effects
    events_before, writes_before = events.length, @writes.length
    yield
    [events.drop(events_before).map { |e| e.except('seq', 'at') },
     @writes.drop(writes_before).map { |w| w.key?('request_id') ? w.merge('request_id' => w['request_id'].sub(/-\h{8}\z/, '')) : w }]
  end

  def test_an_empty_word_in_a_success_answer_is_no_report_and_gives_n12
    build
    feed(answer(mode_requests.first.fetch('request_id'), ''))
    assert_empty of('mode'), 'no mode event'
    assert_equal [N12], of('notice').map { |e| e['text'] }, 'N12\'s notice'
    assert_nil @session.mode_word, 'no mode is reported'
    refute @session.accepting?
    assert_equal 'mode_unconfirmed', @session.accept_reason
    assert_equal :sent, @session.request_mode('ask'), 'N12 asks the owner to choose again, so the request it answers is closed'
    # The path an answer that is not a success takes, and no other: so for any value that is not a non-empty string.
    build
    refused = effects do
      feed('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => mode_requests.first['request_id'], 'error' => 'refused' })
    end
    assert_equal [[{ 'kind' => 'notice', 'text' => N12 }], []], refused, 'fixture: a refused answer gives N12 alone'
    ['', nil, 42, [], {}].each do |word|
      build
      assert_equal refused, effects { feed(answer(mode_requests.first['request_id'], word)) }, "#{word.inspect} in a success answer: the refused answer's path"
    end
  end

  def test_an_empty_word_on_the_init_line_takes_the_mismatch_path
    confirmed
    added, written = effects { feed(init('permissionMode' => '')) }
    assert_empty added.select { |e| e['kind'] == 'mode' }, 'no mode event'
    mismatch = added.find { |e| e['kind'] == 'mode_mismatch' } or flunk 'no mode_mismatch: the mismatch path was not taken'
    assert_equal({ 'expected' => 'default', 'reported' => nil }, mismatch.slice('expected', 'reported'), 'the mismatch reports no word')
    assert_equal ['interrupt', 'set_permission_mode'], written.map { |w| w.dig('request', 'subtype') }, 'the turn is interrupted and the asking mode asked for'
    assert_equal 'manual', written.last.dig('request', 'mode')
    refute @session.accepting?
    assert_equal 'mode_unconfirmed', @session.accept_reason
    assert_equal 'default', @session.mode_word, 'the last word reported stays: an empty one is no report'
    # The same path as an init line that carries no mode word at all.
    confirmed
    without = effects { feed(init({})) }
    ['', nil, 42, ['default']].each do |word|
      confirmed
      assert_equal without, effects { feed(init('permissionMode' => word)) }, "#{word.inspect} on init: the path of an init line with no word"
    end
  end

  def test_an_empty_word_on_a_status_line_is_ignored
    confirmed
    assert_equal [[], []], effects { feed(status('')) }, 'no event and nothing written'
    assert @session.accepting?, 'the box stays open'
    assert_equal 'default', @session.mode_word
    # While a switch back to asking waits for the status to agree, an empty one neither confirms nor mismatches.
    assert_equal :sent, @session.request_mode('auto')
    feed(answer(mode_requests.last['request_id'], 'auto'))
    feed(status('auto'))
    assert @session.accepting?, 'fixture: confirmed in auto'
    assert_equal :sent, @session.request_mode('ask')
    feed(answer(mode_requests.last['request_id'], 'default'))
    refute @session.accepting?, 'fixture: the switch back waits for the status'
    assert_equal [[], []], effects { feed(status('')) }, 'an empty status: no event and nothing written'
    refute @session.accepting?, 'still waiting'
    feed(status('default'))
    assert @session.accepting?, 'the real status confirms the switch'
  end

  def test_a_non_empty_word_still_reports_a_mode_from_each_source
    build
    feed(answer(mode_requests.first['request_id'], 'default'))
    assert_equal [%w[default echo]], of('mode').map { |e| e.values_at('word', 'source') }, 'from the answer'
    assert @session.accepting?
    feed(init('permissionMode' => 'default'))
    assert_equal %w[default init], of('mode').last.values_at('word', 'source'), 'from the init line'
    assert_empty of('mode_mismatch'), 'the confirmed word on init is no mismatch'
    feed(status('default'))
    assert_equal %w[default status], of('mode').last.values_at('word', 'source'), 'from the status line'
    # The shortest mode word, one character, is a report from each source.
    build
    feed(answer(mode_requests.first['request_id'], 'x'))
    assert_equal [%w[x echo]], of('mode').map { |e| e.values_at('word', 'source') }, 'x in an answer'
    refute_includes of('notice').map { |e| e['text'] }, N12, 'and it is not N12'
    { 'init' => ->(word) { init('permissionMode' => word) }, 'status' => ->(word) { status(word) } }.each do |source, line|
      confirmed
      feed(line.call('x'))
      assert_equal ['x', source], of('mode').last.values_at('word', 'source'), "x on the #{source} line"
      assert_equal 'x', of('mode_mismatch').last&.dig('reported'), "x on the #{source} line is reported as it is"
    end
  end
end

# R11: the policy line names both causes, because Policy#status returns readable: false for an unreadable claim counter
# as it does for an unreadable policy file (policy.rb:55-64); the console's status payload carries that shape as the
# page reads it (autonomy.policy). Without a policy no claim is refused, and the shape says no policy is declared.
class KairomoneGardenReviewR2PolicyTest < Minitest::Test
  include Kairomone09Support

  def policy = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo'))).dig('status', 'autonomy', 'policy')

  def write(name, text)
    path = File.join(@host, 'kairomone-policy', name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def test_the_status_says_declared_and_not_readable_for_an_unreadable_counter_as_for_an_unreadable_policy_file
    create
    write('policy.json', JSON.generate('max_claims' => 5, 'window' => 'month'))
    assert_equal [true, true], policy.values_at('declared', 'readable'), 'fixture: a readable policy, no counter yet'
    write('counter.json', 'not json')
    counter = policy
    assert_equal [true, false], counter.values_at('declared', 'readable'), 'an unreadable counter under a policy'
    assert_match(/\AThe host claim counter is unreadable\b/, counter['error'])
    write('policy.json', 'not json')
    settings = policy
    assert_equal [true, false], settings.values_at('declared', 'readable'), 'an unreadable policy file'
    assert_match(/\AThe operator policy file is present but .*; every claim is refused\z/, settings['error'])
    FileUtils.rm(File.join(@host, 'kairomone-policy', 'policy.json'))
    none = policy
    assert_equal [false, false], none.values_at('declared', 'readable'), 'no policy and an unreadable counter: no policy is declared'
    assert_match(/\AThe host claim counter is unreadable\b/, none['error'])
  end
end
