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
# Implementation review round 3 (the memo's last section, R12, in force over
# the earlier rules where they disagree):
#
#   - a mode word is one to 64 visible characters: an empty, blank or padded
#     word, a longer one, or one that is not text is no report of a mode on
#     any path (N12 on an answer, the mismatch path on init, nothing on
#     status), while a word of 1 and of 64 visible characters reports;
#   - a mode answer that fails emits mode_unconfirmed {target} together with
#     N12, and an answer that is a success with a mode word emits neither;
#   - the session says stopped for its own stop and for a child that exited,
#     and on an exit emits child_exited first (the order the page reads).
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
    # R12, in force over R11 here: the session emits mode_unconfirmed {target} together with N12 (in either order).
    build
    refused = effects do
      feed('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => mode_requests.first['request_id'], 'error' => 'refused' })
    end
    assert_equal [[{ 'kind' => 'mode_unconfirmed', 'target' => 'default' }, { 'kind' => 'notice', 'text' => N12 }], []],
                 [refused[0].sort_by(&:inspect), refused[1]], 'fixture: a refused answer gives N12 and mode_unconfirmed for the asking mode'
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

# Implementation review round 3 (the memo's last section, "Implementation review round 3 (2026-11-26): R12, the rules
# added"; where R12 and an earlier rule disagree, R12 is in force). A mode word is one to 64 visible characters
# (/\A[[:graph:]]{1,64}\z/); an empty, blank or padded word is no report of a mode, on each path R11 set (N12 on an
# answer, the mismatch path on init, nothing on status). A mode request the console could not confirm is over: the
# session emits mode_unconfirmed {target} with N12. The session says stopped for its own stop and for a child that
# exited, and on an exit it emits child_exited first. Lines follow the shapes of KairomoneGardenReviewR2ModeWordTest.
class KairomoneGardenReviewR3SessionTest < Minitest::Test
  KC = Kairomone::Console
  FIXTURE = File.expand_path('templates/skillsets/kairomone/assets/fixtures/plain_samples.json', __dir__)
  N12 = JSON.parse(File.read(FIXTURE)).fetch('samples').find { |s| s['row'] == 'N12' }.fetch('text')
  # R12 as amended (adjusted by the fixer, 2026-11-26, because a pinned browser case reports a long mode word with
  # spaces): an empty or blank word is no report of a mode.
  NOT_WORDS = {
    'empty' => '', 'one space' => ' ', 'blank' => '   ', 'a tab' => "\t", 'an ideographic space' => "\u3000", 'spaces and a tab' => " \t "
  }.freeze
  # Any word with a visible character is the CLI's own word and reports as it is, padded, spaced or long alike.
  WORDS = { '1 character' => 'x', '64 characters' => 'k' * 64, '64 wide characters' => 'あ' * 64, 'padded before' => '  default',
            'padded after' => 'default ', 'padded on both sides' => ' default ', 'a newline after' => "default\n",
            'an ideographic space before' => "\u3000default", 'a space inside' => 'de fault', '65 characters' => 'x' * 65,
            '65 wide characters' => 'あ' * 65 }.freeze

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

  # Confirmed in auto: the owner's switch answered with auto and the status agreeing.
  def in_auto
    confirmed
    assert_equal :sent, @session.request_mode('auto')
    feed(answer(mode_requests.last['request_id'], 'auto'))
    feed(status('auto'))
    assert @session.accepting?, 'fixture: confirmed in auto'
  end

  def feed(line) = @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line)}\n")
  def events = JSON.parse(JSON.generate(@session.events_after(0)))
  def requests(subtype) = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == subtype }
  def mode_requests = requests('set_permission_mode')
  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }
  def refusal(id) = { 'type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => id, 'error' => 'refused' } }
  def init(fields) = { 'type' => 'system', 'subtype' => 'init', 'session_id' => 'r12-session' }.merge(fields)
  def status(word) = { 'type' => 'system', 'subtype' => 'status', 'status' => nil, 'permissionMode' => word }

  # What one step adds: its events without their number and time, and what the console writes to Claude Code, a request
  # ID without its random part.
  def effects
    events_before, writes_before = events.length, @writes.length
    yield
    [events.drop(events_before).map { |e| e.except('seq', 'at') },
     @writes.drop(writes_before).map { |w| w.key?('request_id') ? w.merge('request_id' => w['request_id'].sub(/-\h{8}\z/, '')) : w }]
  end

  # N12 and mode_unconfirmed for +target+, in either order, and nothing written.
  def unconfirmed(target) = [[{ 'kind' => 'mode_unconfirmed', 'target' => target }, { 'kind' => 'notice', 'text' => N12 }], []]
  def sorted((added, written)) = [added.sort_by(&:inspect), written]
  def kinds(added) = added.map { |e| e['kind'] }

  def test_a_blank_word_in_an_answer_is_no_report_and_ends_the_request
    NOT_WORDS.each do |what, word|
      # The console's own first request, for the asking mode.
      build
      got = effects { feed(answer(mode_requests.first['request_id'], word)) }
      assert_equal unconfirmed('default'), sorted(got), "#{what} (#{word.inspect}) answering the first request: N12 and mode_unconfirmed, no mode"
      assert_nil @session.mode_word, "#{what}: no mode is reported"
      refute @session.accepting?, "#{what}: nothing is accepted"
      # The owner's switch to auto: the request it answers is over, so the owner can choose again.
      confirmed
      assert_equal :sent, @session.request_mode('auto')
      got = effects { feed(answer(mode_requests.last['request_id'], word)) }
      assert_equal unconfirmed('auto'), sorted(got), "#{what} answering the owner's switch to auto"
      assert_equal 'default', @session.mode_word, "#{what}: the last word reported stays"
      assert_equal :sent, @session.request_mode('auto'), "#{what}: the request is over, so the owner can choose again"
    end
  end

  def test_a_blank_word_on_the_init_line_takes_the_mismatch_path
    confirmed
    without = effects { feed(init({})) }
    mismatch = without[0].find { |e| e['kind'] == 'mode_mismatch' } or flunk 'fixture: an init line with no word takes the mismatch path'
    assert_nil mismatch['reported'], 'fixture: and reports no word'
    NOT_WORDS.each do |what, word|
      confirmed
      got = effects { feed(init('permissionMode' => word)) }
      assert_equal without, got, "#{what} (#{word.inspect}) on init: the path of an init line with no word"
      assert_empty kinds(got[0]) & ['mode'], "#{what} on init: no mode event"
      assert_equal 'default', @session.mode_word, "#{what} on init: the last word reported stays"
      refute @session.accepting?, "#{what} on init: nothing is accepted until a mode is confirmed"
    end
  end

  def test_a_blank_word_on_a_status_line_is_ignored
    NOT_WORDS.each do |what, word|
      confirmed
      assert_equal [[], []], effects { feed(status(word)) }, "#{what} (#{word.inspect}) on status: no event and nothing written"
      assert @session.accepting?, "#{what} on status: the box stays open"
      assert_equal 'default', @session.mode_word, "#{what} on status"
    end
    # While a switch back to asking waits for the status to agree, such a word neither confirms nor mismatches.
    NOT_WORDS.each do |what, word|
      in_auto
      assert_equal :sent, @session.request_mode('ask')
      feed(answer(mode_requests.last['request_id'], 'default'))
      refute @session.accepting?, 'fixture: the switch back waits for the status'
      assert_equal [[], []], effects { feed(status(word)) }, "#{what} on status while the switch back waits"
      feed(status('default'))
      assert @session.accepting?, "#{what}: the real status still confirms the switch"
    end
  end

  def test_a_word_with_a_visible_character_reports_as_it_is_from_each_source
    WORDS.each do |what, word|
      build
      added, = effects { feed(answer(mode_requests.first['request_id'], word)) }
      assert_equal [[word, 'echo']], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }, "#{what} in an answer"
      assert_empty kinds(added) & ['mode_unconfirmed'], "#{what} in an answer: the request is not unconfirmed"
      refute_includes added.map { |e| e['text'] }, N12, "#{what} in an answer: and it is not N12"
      { 'init' => ->(w) { init('permissionMode' => w) }, 'status' => ->(w) { status(w) } }.each do |source, line|
        confirmed
        added, = effects { feed(line.call(word)) }
        assert_equal [[word, source]], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }, "#{what} on the #{source} line"
        assert_equal word, added.find { |e| e['kind'] == 'mode_mismatch' }&.dig('reported'), "#{what} on the #{source} line is reported as it is"
      end
    end
  end

  def test_a_failed_mode_answer_emits_mode_unconfirmed_with_n12_and_a_successful_one_does_not
    build
    assert_equal unconfirmed('default'), sorted(effects { feed(refusal(mode_requests.first['request_id'])) }), 'the console\'s first request, refused'
    confirmed
    assert_equal :sent, @session.request_mode('auto')
    assert_equal unconfirmed('auto'), sorted(effects { feed(refusal(mode_requests.last['request_id'])) }), 'the owner\'s switch to auto, refused'
    confirmed
    assert_equal :sent, @session.request_mode('auto')
    bare = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_requests.last['request_id'] } }
    assert_equal unconfirmed('auto'), sorted(effects { feed(bare) }), 'the owner\'s switch to auto, a success with no mode word'
    in_auto
    assert_equal :sent, @session.request_mode('ask')
    assert_equal unconfirmed('default'), sorted(effects { feed(refusal(mode_requests.last['request_id'])) }), 'the owner\'s switch to asking, refused'
    # A success with a mode word is no failure: neither mode_unconfirmed nor N12, whether it is the word asked for or not.
    { 'the word asked for' => 'auto', 'another word' => 'plan' }.each do |what, word|
      confirmed
      assert_equal :sent, @session.request_mode('auto')
      added, = effects { feed(answer(mode_requests.last['request_id'], word)) }
      assert_empty kinds(added) & ['mode_unconfirmed'], "answered with #{what}: no mode_unconfirmed"
      refute_includes added.map { |e| e['text'] }, N12, "answered with #{what}: no N12"
      assert_equal [[word, 'echo']], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }, "answered with #{what}: its echo"
    end
  end

  def test_the_session_says_stopped_for_its_own_stop_and_for_an_exit_and_on_an_exit_emits_child_exited_first
    # The child exits: child_exited, then stopped.
    confirmed
    added, = effects { @session.child_exited(0) }
    assert_equal ['child_exited', 'accepting'], kinds(added), 'an exit: child_exited first, then accepting'
    assert_equal({ 'kind' => 'accepting', 'value' => false, 'reason' => 'stopped' }, added.last, 'an exit says stopped')
    # Its own stop while the child runs: stopped, with no child_exited.
    confirmed
    added, = effects { @session.stop!(by: 'page') }
    assert_includes added, { 'kind' => 'accepting', 'value' => false, 'reason' => 'stopped' }, 'its own stop says stopped'
    refute_includes kinds(added), 'child_exited', 'while the child still runs'
    # The child it stopped exits afterwards: child_exited, and stopped is not said again.
    added, = effects { @session.child_exited(0) }
    assert_equal ['child_exited'], kinds(added), 'the stopped child\'s exit adds child_exited alone'
    # After an exit, its own stop adds no accepting event: the page sees no new stopped.
    confirmed
    @session.child_exited(0)
    added, = effects { @session.stop!(by: 'term') }
    assert_empty kinds(added) & ['accepting'], 'a stop after an exit says nothing new about accepting'
  end

  # A word that is not text at all (bytes that are not valid UTF-8, which Claude Code's JSON can carry as a lone
  # surrogate escape) is not one to 64 visible characters either, so it is no report on each path as any other.
  BROKEN = '"\udc00"' # JSON text: Ruby's parser turns it into bytes that are not valid UTF-8

  def raw(line, word) = JSON.generate(line.call('WORD-PLACEHOLDER')).sub('"WORD-PLACEHOLDER"', word)

  # Written by the fixer, not the test author (2026-11-26): R12 as amended. A word that is not valid UTF-8 keeps the
  # behaviour test_kairomone_audit_console_unshowable_name.rb pins (reported as a mode that does not ask, then a
  # mismatch); what R12 adds is that no path raises on it, so the line is never dropped.
  def test_a_word_that_is_not_valid_utf8_is_reported_as_before_and_no_path_drops_the_line
    dropped = ->(evs) { evs.any? { |e| e['kind'] == 'notice' && e['text'].to_s.start_with?('The console could not process a line') } }
    build
    feed(raw(->(w) { answer(mode_requests.first['request_id'], w) }, BROKEN))
    refute dropped.call(@session.events_after(0)), 'in an answer: the line is read, not dropped'
    assert_equal false, @session.events_after(0).select { |e| e['kind'] == 'mode' }.last['asking'], 'in an answer: shown as a mode that does not ask'
    refute @session.accepting?, 'in an answer: nothing is accepted until a mode is confirmed'
    confirmed
    before = @session.last_seq
    feed(raw(->(w) { init('permissionMode' => w) }, BROKEN))
    after = @session.events_after(before)
    refute dropped.call(after), 'on init: the line is read, not dropped'
    assert(after.any? { |e| e['kind'] == 'mode_mismatch' }, 'on init: a mismatch, as the audit test pins')
    refute @session.accepting?, 'on init: nothing is accepted until a mode is confirmed'
    confirmed
    before = @session.last_seq
    feed(raw(->(w) { status(w) }, BROKEN))
    refute dropped.call(@session.events_after(before)), 'on status: the line is read, not dropped'
  end
end
