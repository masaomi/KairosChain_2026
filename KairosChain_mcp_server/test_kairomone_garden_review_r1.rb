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
# Implementation review round 4 (the memo's last section, R13, in force over
# the earlier rules where they disagree):
#
#   - two words for two facts: accept_reason and the refusals of send_message
#     and request_mode say stopped after the console's own stop, child_exited
#     after a Claude Code that exited while the console runs on, and stopped
#     after a stop that follows an exit, which is a new accepting event (the
#     R12 session case on stopped is adjusted to this and says so);
#   - a mode word has a letter, number, punctuation mark or symbol: format
#     characters (a zero-width space, U+FEFF, U+2060), marks, controls and
#     separators alone are no report on any path, every other word reports as
#     it is, and bytes that are not valid UTF-8 are reported as before;
#   - the pending transplant's own note says that asking again tries to
#     complete it and that it stays pending while the host chain does not show
#     its record; it promises no completion, and the tool description and the
#     guide say the same and no longer say that a repeat completes it.
#
# Control state design v0.8 (log/kairomone_garden_20261123/console_control_state_design_20261126.md, §4 and §8; in
# force over R12 and R13 where they disagree). Adjusted by its test author (2026-11-28), in the cases written in
# rounds R11 to R13 that §8 names and in no other:
#
#   - mode_unconfirmed {target} is removed; its fact is mode_request_closed with the outcome unconfirmed. The cases
#     that expected the event now expect that close, and the cases that expected its absence now expect the close
#     with the outcome the answer has (confirmed, or other_word);
#   - the events that open and close a mode request carry a name the console gives. The cases that compare what two
#     sessions add leave the name out, as they leave out the random part of a written request ID.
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
    # Control state v0.8: a mode request's name is left out, as the random part of a written request ID is below.
    [events.drop(events_before).map { |e| e.except('seq', 'at', *(%w[mode_request mode_request_closed].include?(e['kind']) ? ['request'] : [])) },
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
    # Control state v0.8, in force over R12 here: the session closes the request it opened at the start with the
    # outcome unconfirmed (mode_request_closed; R12's mode_unconfirmed {target} is removed), together with N12 (in
    # either order).
    build
    refused = effects do
      feed('type' => 'control_response', 'response' => { 'subtype' => 'error', 'request_id' => mode_requests.first['request_id'], 'error' => 'refused' })
    end
    assert_equal [[{ 'kind' => 'mode_request_closed', 'target' => 'default', 'by' => 'console', 'outcome' => 'unconfirmed' }, { 'kind' => 'notice', 'text' => N12 }], []],
                 [refused[0].sort_by(&:inspect), refused[1]], 'fixture: a refused answer gives N12 and closes the console\'s request for the asking mode as unconfirmed'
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
# exited, and on an exit it emits child_exited first; R13 (review round 4) makes an exit say child_exited, and the case on
# it below is adjusted to that. Lines follow the shapes of KairomoneGardenReviewR2ModeWordTest.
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
    # Control state v0.8: a mode request's name is left out, as the random part of a written request ID is below.
    [events.drop(events_before).map { |e| e.except('seq', 'at', *(%w[mode_request mode_request_closed].include?(e['kind']) ? ['request'] : [])) },
     @writes.drop(writes_before).map { |w| w.key?('request_id') ? w.merge('request_id' => w['request_id'].sub(/-\h{8}\z/, '')) : w }]
  end

  # N12 and the close, as unconfirmed, of the request +by+ opened for +target+ (control state v0.8; R12's
  # mode_unconfirmed {target} is removed), in either order, and nothing written.
  def unconfirmed(target, by)
    [[{ 'kind' => 'mode_request_closed', 'target' => target, 'by' => by, 'outcome' => 'unconfirmed' }, { 'kind' => 'notice', 'text' => N12 }], []]
  end
  def sorted((added, written)) = [added.sort_by(&:inspect), written]
  def kinds(added) = added.map { |e| e['kind'] }

  def test_a_blank_word_in_an_answer_is_no_report_and_ends_the_request
    NOT_WORDS.each do |what, word|
      # The console's own first request, for the asking mode.
      build
      got = effects { feed(answer(mode_requests.first['request_id'], word)) }
      assert_equal unconfirmed('default', 'console'), sorted(got), "#{what} (#{word.inspect}) answering the first request: N12 and its close as unconfirmed, no mode"
      assert_nil @session.mode_word, "#{what}: no mode is reported"
      refute @session.accepting?, "#{what}: nothing is accepted"
      # The owner's switch to auto: the request it answers is over, so the owner can choose again.
      confirmed
      assert_equal :sent, @session.request_mode('auto')
      got = effects { feed(answer(mode_requests.last['request_id'], word)) }
      assert_equal unconfirmed('auto', 'owner'), sorted(got), "#{what} answering the owner's switch to auto"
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
      # Control state v0.8: none of these words is the asking word, so the console's first request closes as other_word.
      assert_equal [['other_word', word]], added.select { |e| e['kind'] == 'mode_request_closed' }.map { |e| e.values_at('outcome', 'word') },
                   "#{what} in an answer: the request closes as answered with another word, not as unconfirmed"
      refute_includes added.map { |e| e['text'] }, N12, "#{what} in an answer: and it is not N12"
      { 'init' => ->(w) { init('permissionMode' => w) }, 'status' => ->(w) { status(w) } }.each do |source, line|
        confirmed
        added, = effects { feed(line.call(word)) }
        assert_equal [[word, source]], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }, "#{what} on the #{source} line"
        assert_equal word, added.find { |e| e['kind'] == 'mode_mismatch' }&.dig('reported'), "#{what} on the #{source} line is reported as it is"
      end
    end
  end

  # Adjusted by the control state test author (2026-11-28; design v0.8, §4 and §8): the fact R12 said with
  # mode_unconfirmed {target} is said by mode_request_closed with the outcome unconfirmed, and a success with a mode
  # word closes the request as confirmed or as other_word. The case was named
  # test_a_failed_mode_answer_emits_mode_unconfirmed_with_n12_and_a_successful_one_does_not.
  def test_a_failed_mode_answer_closes_its_request_as_unconfirmed_with_n12_and_a_successful_one_does_not
    build
    assert_equal unconfirmed('default', 'console'), sorted(effects { feed(refusal(mode_requests.first['request_id'])) }), 'the console\'s first request, refused'
    confirmed
    assert_equal :sent, @session.request_mode('auto')
    assert_equal unconfirmed('auto', 'owner'), sorted(effects { feed(refusal(mode_requests.last['request_id'])) }), 'the owner\'s switch to auto, refused'
    confirmed
    assert_equal :sent, @session.request_mode('auto')
    bare = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => mode_requests.last['request_id'] } }
    assert_equal unconfirmed('auto', 'owner'), sorted(effects { feed(bare) }), 'the owner\'s switch to auto, a success with no mode word'
    in_auto
    assert_equal :sent, @session.request_mode('ask')
    assert_equal unconfirmed('default', 'owner'), sorted(effects { feed(refusal(mode_requests.last['request_id'])) }), 'the owner\'s switch to asking, refused'
    # A success with a mode word is no failure: the request closes as confirmed or as answered with another word, never
    # as unconfirmed, and there is no N12, whether it is the word asked for or not.
    { 'the word asked for' => 'auto', 'another word' => 'plan' }.each do |what, word|
      confirmed
      assert_equal :sent, @session.request_mode('auto')
      added, = effects { feed(answer(mode_requests.last['request_id'], word)) }
      assert_equal [word == 'auto' ? 'confirmed' : 'other_word'], added.select { |e| e['kind'] == 'mode_request_closed' }.map { |e| e['outcome'] },
                   "answered with #{what}: the request closes, and not as unconfirmed"
      refute_includes added.map { |e| e['text'] }, N12, "answered with #{what}: no N12"
      assert_equal [[word, 'echo']], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }, "answered with #{what}: its echo"
    end
  end

  # Adjusted by the R13 test author (2026-11-26), because R13 changes two things this case pinned: an exit now says
  # child_exited, not stopped, and a stop after an exit is a new accepting event that says stopped. R12's order stays: on
  # an exit, child_exited comes first. The R13 cases themselves are in KairomoneGardenReviewR4SessionTest below.
  def test_on_an_exit_child_exited_comes_first_and_the_reason_names_which_of_the_two_facts_holds
    # The child exits: child_exited, then accepting, which says child_exited (R13; R12 said stopped). Since design
    # 2026-12-20 the same refresh first says that no model or effort change is taken any more (choosing).
    confirmed
    added, = effects { @session.child_exited(0) }
    assert_equal ['child_exited', 'choosing', 'accepting'], kinds(added), 'an exit: child_exited first, then accepting'
    assert_equal({ 'kind' => 'accepting', 'value' => false, 'reason' => 'child_exited' }, added.last, 'an exit says child_exited (R13)')
    # Its own stop while the child runs: stopped, with no child_exited.
    confirmed
    added, = effects { @session.stop!(by: 'page') }
    assert_includes added, { 'kind' => 'accepting', 'value' => false, 'reason' => 'stopped' }, 'its own stop says stopped'
    refute_includes kinds(added), 'child_exited', 'while the child still runs'
    # The child it stopped exits afterwards: child_exited, and stopped is not said again.
    added, = effects { @session.child_exited(0) }
    assert_equal ['child_exited'], kinds(added), 'the stopped child\'s exit adds child_exited alone'
    # After an exit, its own stop is a new accepting event that says stopped (R13; R12 said nothing new about accepting).
    confirmed
    @session.child_exited(0)
    added, = effects { @session.stop!(by: 'term') }
    assert_equal [{ 'kind' => 'accepting', 'value' => false, 'reason' => 'stopped' }], added.select { |e| e['kind'] == 'accepting' },
                 'a stop after an exit says stopped, as a new accepting event (R13)'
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

# Implementation review round 4 (the memo's last section, "Implementation review round 4 (2026-11-26): R13, mechanisms
# instead of patches"; where R13 and an earlier rule disagree, R13 is in force). Two words for two facts: the session's
# refusal says stopped only for the console's own stop, and child_exited for a Claude Code that exited while the console
# runs on (Session#refusal, request_mode). So accept_reason and what send_message and request_mode refuse with name the
# fact that holds, and a console stopped after an exit sends stopped as a new reason. After the console's own stop the
# console no longer runs on, so a child that exits after it leaves the reason at stopped. R12's order stays: on an exit
# child_exited comes first. Written from the memo's R13 bullets, not from the code. Lines follow the shapes of
# KairomoneGardenReviewR3SessionTest.
class KairomoneGardenReviewR4SessionTest < Minitest::Test
  KC = Kairomone::Console
  STOPPED = { 'kind' => 'accepting', 'value' => false, 'reason' => 'stopped' }.freeze
  EXITED = { 'kind' => 'accepting', 'value' => false, 'reason' => 'child_exited' }.freeze
  # The states a stop or an exit can find the session in: a mode confirmed and nothing in progress, a turn in progress,
  # and no mode confirmed yet (the console's first request unanswered).
  STATES = %i[idle turn unconfirmed].freeze

  def from(state)
    @writes = []
    @session = KC::Session.new(writer: ->(message) { @writes << JSON.parse(JSON.generate(message)) })
    @session.start!
    feed(answer(mode_requests.first.fetch('request_id'), 'default')) unless state == :unconfirmed
    case state
    when :idle then assert @session.accepting?, 'fixture: confirmed and idle'
    when :turn
      assert_equal :accepted, @session.send_message('a turn in progress')
      assert_equal 'turn_in_progress', @session.accept_reason, 'fixture: a turn in progress'
    when :unconfirmed then assert_equal 'mode_unconfirmed', @session.accept_reason, 'fixture: no mode confirmed yet'
    end
  end

  def feed(line) = @session.handle_line("#{JSON.generate(line)}\n")
  def events = JSON.parse(JSON.generate(@session.events_after(0)))
  def mode_requests = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' }
  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }

  # The events one step adds, without their number and time.
  def added
    before = events.length
    yield
    events.drop(before).map { |e| e.except('seq', 'at') }
  end

  def stop = @session.stop!(by: 'page')
  def exit_child = @session.child_exited(0)
  # child_exited and the accepting events among +list+, in order: an accepting event whole, child_exited by its kind.
  def told(list) = list.filter_map { |e| e['kind'] == 'accepting' ? e : (e['kind'] == 'child_exited' ? 'child_exited' : nil) }
  # The reason the session gives, and what it refuses a message and either mode change with.
  def refusals = [@session.accept_reason, @session.send_message('anyone there?'), @session.request_mode('auto'), @session.request_mode('ask')]
  def all(word) = [word, [:refused, word], [:refused, word], [:refused, word]]

  def test_after_the_consoles_own_stop_the_reason_and_every_refusal_say_stopped
    STATES.each do |state|
      from(state)
      got = added { stop }
      assert_equal [STOPPED], told(got), "#{state}: the stop is one accepting event, stopped, and no child_exited (the child still runs)"
      assert_equal all('stopped'), refusals, "#{state}: after the console's own stop"
      assert_equal ['child_exited'], told(added { exit_child }), "#{state}: the stopped child's exit adds child_exited alone"
      assert_equal all('stopped'), refusals, "#{state}: a stop, then the exit: the console does not run on, so still stopped"
    end
  end

  def test_after_a_child_exit_with_no_stop_the_reason_and_every_refusal_say_child_exited
    STATES.each do |state|
      from(state)
      assert_equal ['child_exited', EXITED], told(added { exit_child }), "#{state}: child_exited first, then accepting with child_exited"
      refute @session.stopped?, "#{state}: the console runs on"
      assert_equal all('child_exited'), refusals, "#{state}: after the exit, never stopped"
    end
  end

  def test_a_stop_after_an_exit_says_stopped_with_a_new_accepting_event
    STATES.each do |state|
      from(state)
      exit_child
      assert_equal 'child_exited', @session.accept_reason, "fixture (#{state}): the exit was said"
      assert_equal [STOPPED], told(added { stop }), "#{state}: the stop after the exit is a new accepting event, stopped, and the exit is not said again"
      assert_equal all('stopped'), refusals, "#{state}: an exit, then a stop"
    end
  end

  def test_the_accepting_events_in_each_order
    {
      'a stop alone' => [%i[stop], [STOPPED], 'stopped'],
      'an exit alone' => [%i[exit], ['child_exited', EXITED], 'child_exited'],
      'a stop, then the exit' => [%i[stop exit], [STOPPED, 'child_exited'], 'stopped'],
      'an exit, then a stop' => [%i[exit stop], ['child_exited', EXITED, STOPPED], 'stopped']
    }.each do |what, (steps, expected, word)|
      STATES.each do |state|
        from(state)
        got = added { steps.each { |step| step == :stop ? stop : exit_child } }
        assert_equal expected, told(got), "#{what} (#{state}): child_exited and the accepting events, in order"
        assert_equal all(word), refusals, "#{what} (#{state}): the reason that holds at the end"
      end
    end
  end
end

# R13: a mode word has a letter, number, punctuation mark or symbol (/[\p{L}\p{N}\p{P}\p{S}]/). A word of separators,
# format characters such as a zero-width space, or controls alone is no report of a mode, on each path R11 set (N12 on
# an answer, with mode_unconfirmed since R12; the mismatch path on init; nothing on status). A combining mark alone is no
# report either: a mark (Unicode category M) is none of the four classes R13 names, so a word of marks alone has no
# letter, number, punctuation mark or symbol. Every other word is reported as it is (R12's amendment holds), and bytes
# that are not valid UTF-8 are reported as before. Lines follow the shapes of KairomoneGardenReviewR3SessionTest.
class KairomoneGardenReviewR4ModeWordTest < Minitest::Test
  KC = Kairomone::Console
  FIXTURE = File.expand_path('templates/skillsets/kairomone/assets/fixtures/plain_samples.json', __dir__)
  N12 = JSON.parse(File.read(FIXTURE)).fetch('samples').find { |s| s['row'] == 'N12' }.fetch('text')
  NOT_WORDS = {
    'a zero-width space (U+200B)' => "\u200B", 'a zero-width no-break space (U+FEFF)' => "\uFEFF", 'a word joiner (U+2060)' => "\u2060",
    'a soft hyphen (U+00AD)' => "\u00AD", 'a zero-width joiner (U+200D)' => "\u200D", 'format characters together' => "\u200B\uFEFF\u2060\u200B",
    'a combining acute accent alone (U+0301)' => "\u0301", 'combining marks alone' => "\u0301\u0308\u20DD",
    'a NUL' => "\u0000", 'a bell' => "\u0007", 'a delete (U+007F)' => "\u007F", 'a C1 control (U+0085)' => "\u0085", 'controls alone' => "\u0001\t\n\u001F",
    'a no-break space (U+00A0)' => "\u00A0", 'an em space (U+2003)' => "\u2003", 'a line separator (U+2028)' => "\u2028",
    'a paragraph separator (U+2029)' => "\u2029", 'separators alone' => "\u00A0\u2003\u3000 ",
    'a format character, a mark, a control and a separator' => "\u200B\u0301\u0007\u00A0"
  }.freeze
  WORDS = {
    'a letter' => 'x', 'a letter of another script' => "\u3042", 'a number' => '7', 'a number of another script (U+0663)' => "\u0663",
    'a letter number (U+2167)' => "\u2167", 'a dash' => '-', 'an exclamation mark' => '!', 'an opening bracket' => '(', 'a plus sign' => '+',
    'a currency sign' => '$', 'a modifier symbol' => '^', 'a copyright sign' => "\u00A9", 'an emoji' => "\u{1F642}",
    'a letter with a combining mark' => "e\u0301", 'a symbol with a combining mark' => "+\u0301",
    'a word padded with zero-width spaces' => "\u200Bdefault\u200B", 'a zero-width joiner inside a word' => "de\u200Dfault",
    'a word after a control' => "\u0007auto", 'a word between separators' => "\u00A0auto\u2028"
  }.freeze
  BROKEN = '"\udc00"' # JSON text: Ruby's parser turns it into bytes that are not valid UTF-8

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

  def feed(line) = @session.handle_line("#{line.is_a?(String) ? line : JSON.generate(line)}\n")
  def events = JSON.parse(JSON.generate(@session.events_after(0)))
  def mode_requests = @writes.select { |w| w['type'] == 'control_request' && w.dig('request', 'subtype') == 'set_permission_mode' }
  def answer(id, word) = { 'type' => 'control_response', 'response' => { 'subtype' => 'success', 'request_id' => id, 'response' => { 'mode' => word } } }
  def init(fields) = { 'type' => 'system', 'subtype' => 'init', 'session_id' => 'r13-session' }.merge(fields)
  def status(word) = { 'type' => 'system', 'subtype' => 'status', 'status' => nil, 'permissionMode' => word }
  def raw(line, word) = JSON.generate(line.call('WORD-PLACEHOLDER')).sub('"WORD-PLACEHOLDER"', word)

  # What one step adds: its events without their number and time, and what the console writes to Claude Code, a request
  # ID without its random part.
  def effects
    events_before, writes_before = events.length, @writes.length
    yield
    # Control state v0.8: a mode request's name is left out, as the random part of a written request ID is below.
    [events.drop(events_before).map { |e| e.except('seq', 'at', *(%w[mode_request mode_request_closed].include?(e['kind']) ? ['request'] : [])) },
     @writes.drop(writes_before).map { |w| w.key?('request_id') ? w.merge('request_id' => w['request_id'].sub(/-\h{8}\z/, '')) : w }]
  end

  # N12 and the close, as unconfirmed, of the request +by+ opened for +target+ (control state v0.8; R12's
  # mode_unconfirmed {target} is removed), in either order, and nothing written.
  def unconfirmed(target, by)
    [[{ 'kind' => 'mode_request_closed', 'target' => target, 'by' => by, 'outcome' => 'unconfirmed' }, { 'kind' => 'notice', 'text' => N12 }], []]
  end
  def sorted((added, written)) = [added.sort_by(&:inspect), written]
  def kinds(added) = added.map { |e| e['kind'] }
  def modes(added) = added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('word', 'source') }

  def test_a_word_with_no_letter_number_punctuation_mark_or_symbol_is_no_report_in_an_answer
    NOT_WORDS.each do |what, word|
      build
      got = effects { feed(answer(mode_requests.first['request_id'], word)) }
      assert_equal unconfirmed('default', 'console'), sorted(got), "#{what} (#{word.inspect}) answering the first request: N12 and its close as unconfirmed, no mode"
      assert_nil @session.mode_word, "#{what}: no mode is reported"
      refute @session.accepting?, "#{what}: nothing is accepted"
      confirmed
      assert_equal :sent, @session.request_mode('auto')
      got = effects { feed(answer(mode_requests.last['request_id'], word)) }
      assert_equal unconfirmed('auto', 'owner'), sorted(got), "#{what} (#{word.inspect}) answering the owner's switch to auto"
      assert_equal 'default', @session.mode_word, "#{what}: the last word reported stays"
    end
  end

  def test_a_word_with_no_letter_number_punctuation_mark_or_symbol_on_the_init_line_takes_the_path_of_no_word
    confirmed
    without = effects { feed(init({})) }
    assert(without[0].any? { |e| e['kind'] == 'mode_mismatch' && e['reported'].nil? }, 'fixture: an init line with no word takes the mismatch path and reports no word')
    NOT_WORDS.each do |what, word|
      confirmed
      got = effects { feed(init('permissionMode' => word)) }
      assert_equal without, got, "#{what} (#{word.inspect}) on init: the path of an init line with no word"
      assert_equal 'default', @session.mode_word, "#{what} on init: the last word reported stays"
      refute @session.accepting?, "#{what} on init: nothing is accepted until a mode is confirmed"
    end
  end

  def test_a_word_with_no_letter_number_punctuation_mark_or_symbol_on_a_status_line_is_ignored
    NOT_WORDS.each do |what, word|
      confirmed
      assert_equal [[], []], effects { feed(status(word)) }, "#{what} (#{word.inspect}) on status: no event and nothing written"
      assert @session.accepting?, "#{what} on status: the box stays open"
      assert_equal 'default', @session.mode_word, "#{what} on status"
    end
  end

  def test_a_word_with_a_letter_number_punctuation_mark_or_symbol_reports_as_it_is_from_each_source
    WORDS.each do |what, word|
      build
      added, = effects { feed(answer(mode_requests.first['request_id'], word)) }
      assert_equal [[word, 'echo']], modes(added), "#{what} (#{word.inspect}) in an answer: reported as it is"
      # Control state v0.8: none of these words is the asking word, so the console's first request closes as other_word.
      assert_equal [['other_word', word]], added.select { |e| e['kind'] == 'mode_request_closed' }.map { |e| e.values_at('outcome', 'word') },
                   "#{what} in an answer: the request closes as answered with another word, not as unconfirmed"
      refute_includes added.map { |e| e['text'] }, N12, "#{what} in an answer: and it is not N12"
      { 'init' => ->(w) { init('permissionMode' => w) }, 'status' => ->(w) { status(w) } }.each do |source, line|
        confirmed
        added, = effects { feed(line.call(word)) }
        assert_equal [[word, source]], modes(added), "#{what} (#{word.inspect}) on the #{source} line: reported as it is"
        assert_equal word, added.find { |e| e['kind'] == 'mode_mismatch' }&.dig('reported'), "#{what} on the #{source} line: the mismatch names it as it is"
      end
    end
  end

  def test_bytes_that_are_not_valid_utf8_are_reported_as_before_on_each_path
    build
    added, = effects { feed(raw(->(w) { answer(mode_requests.first['request_id'], w) }, BROKEN)) }
    assert_equal [['echo', false]], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('source', 'asking') },
                 'in an answer: reported, as a mode that does not ask'
    # Control state v0.8: the request closes as answered with another word (what the close carries as that word is not asked here).
    assert_equal ['other_word'], added.select { |e| e['kind'] == 'mode_request_closed' }.map { |e| e['outcome'] },
                 'in an answer: the request is answered with another word, not unconfirmed'
    refute_includes added.map { |e| e['text'] }, N12, 'in an answer: not N12'
    { 'init' => ->(w) { init('permissionMode' => w) }, 'status' => ->(w) { status(w) } }.each do |source, line|
      confirmed
      added, = effects { feed(raw(line, BROKEN)) }
      assert_equal [[source, false]], added.select { |e| e['kind'] == 'mode' }.map { |e| e.values_at('source', 'asking') },
                   "on the #{source} line: reported, as a mode that does not ask"
      assert_includes kinds(added), 'mode_mismatch', "on the #{source} line: a mismatch, as before"
      refute @session.accepting?, "on the #{source} line: nothing is accepted until a mode is confirmed"
    end
  end
end

# R13: the transplant's own note no longer promises. A pending result's note says 「Asking for the same transplant again
# tries to complete it; it stays pending while the host chain does not show its record」 (transplant.rb:101), matching P6.
# What the note says is then held against what a repeat does: asked again while the host chain still does not show the
# record, it stays pending with the same note; asked again once the record can be shown, it completes.
class KairomoneGardenReviewR4TransplantTest < Minitest::Test
  include Kairomone09Support

  NOTE = 'Asking for the same transplant again tries to complete it; it stays pending while the host chain does not show its record'

  # The host provider's recording path made to fail as the core lets it fail: the entry file lands, the record does not
  # (test_kairomone_08_transplant.rb's shape). The stand-in keeps the core's keywords, so a repeat can ask it to complete
  # the record of the entry already written and still finds no record.
  def with_host_recording_lost
    Kairomone::HostKnowledgeProvider.class_eval do
      alias_method :__r13_record, :record_hash_reference
      define_method(:record_hash_reference) { |name:, action:, prev_hash:, next_hash:, reason: nil, **_rest| nil }
    end
    yield
  ensure
    Kairomone::HostKnowledgeProvider.class_eval do
      alias_method :record_hash_reference, :__r13_record
      remove_method :__r13_record
    end
  end

  def test_the_pending_results_note_says_a_repeat_tries_and_promises_no_completion
    store = create
    store.create_knowledge(id: 'tea', title: 'Tea notes', content: 'Green tea is steamed.')
    first = with_host_recording_lost { store.transplant_knowledge(id: 'tea') }
    assert_equal [false, true], first.values_at(:success, :pending), "fixture: the transplant is pending: #{first.inspect}"
    assert_includes first[:note], NOTE, 'the note says what R13 gives'
    refute_match(/\bcompletes\b|\bwill complete\b/, first[:note], 'the note promises no completion')
    again = with_host_recording_lost { store.transplant_knowledge(id: 'tea') }
    assert_equal [false, true, first[:host_name]], again.values_at(:success, :pending, :host_name),
                 "asked again while the host chain shows no record, it stays pending, as the note says: #{again.inspect}"
    assert_equal first[:note], again[:note], 'with the same note'
    done = store.transplant_knowledge(id: 'tea')
    assert_equal [true, true, first[:host_name]], done.values_at(:success, :transplanted, :host_name), "asked again once the record can be shown, it completes: #{done.inspect}"
  end

  # R13: the tool description (kairomone_tools.rb:157) and the guide (kairomone_guide.md:170) say the same as the note.
  # Where either speaks of a transplant asked again, it says the repeat tries to complete it and that the transplant stays
  # pending while the host chain does not show its record, and neither says any longer that a repeat completes it. The
  # guide's wrapped lines are joined before it is read; the description is the tool's own, as the server lists it.
  GUIDE = File.expand_path('templates/skillsets/kairomone/knowledge/kairomone_guide/kairomone_guide.md', __dir__)

  # The sentences and clauses of +text+ (wrapped lines joined) that speak of a transplant asked again.
  def repeat_clauses(text)
    text.gsub(/\s+/, ' ').split(/(?<=[.;])\s+/).select { |s| s.match?(/transplant/i) && s.match?(/\b(?:again|retr(?:y|ies|ied)|repeat\w*)\b/i) }
  end

  def test_the_tool_description_and_the_guide_no_longer_say_that_a_repeat_completes_the_transplant
    { 'the tool description' => TOOLS::Knowledge.new(nil).description, 'the guide' => File.read(GUIDE) }.each do |what, text|
      clauses = repeat_clauses(text)
      refute_empty clauses, "#{what} still speaks of a transplant asked again"
      clauses.each do |clause|
        refute_match(/\bcomplete[sd]\b|\bwill complete\b/i, clause, "#{what} no longer says that a repeat completes the transplant: #{clause}")
        assert_match(/\btr(?:ies|y) to complete it\b/i, clause, "#{what} says that a repeat tries to complete it: #{clause}")
        assert_match(/\bstay(?:s|ing) pending while the host chain does not show\b/i, clause,
                     "#{what} says that it stays pending while the host chain does not show the record: #{clause}")
      end
    end
  end
end
