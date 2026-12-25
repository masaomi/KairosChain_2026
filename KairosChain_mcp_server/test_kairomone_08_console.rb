# frozen_string_literal: true

# Kairomone 0.8, the console (design log/kairomone_core_0_8_design_v0.6_FROZEN_20261023.md,
# Inv 10, M2, M3, M12): the console still writes nothing; it lists the
# individuals and, for the one the page asks for, shows its status, its
# drawing as an image and what waits for the owner, with the IDs and hashes
# the page places; the page's placed text names the individual and carries
# no acceptance or consent; the page names every tool M3 lists. Runs without
# loopback servers or processes. All data is synthetic and confined to
# temporary hosts.
#
# Changed for Kairomone 0.9 (design log/kairomone_0_9_screens_and_generated_growth_design_v0.2_20261102.md,
# N2, N4, N5, N7): create makes a 0.9 individual (no profession); a drawing
# is proposed with its form; the payload drops the profession templates (no
# fixed list is offered) and the creation panel asks for no template; the
# page's placed texts gain the learn, stop, lean, and skill-draft requests;
# every image source goes through one checked setter. The 0.9 additions
# themselves are tested in test_kairomone_09_console.rb.
#
# Changed by the fixes after the owner's local check (design
# log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md, V1):
# the placed texts still carry no acceptance; the answer buttons' four texts
# (ANSWER) are the acceptances and choices, and name no one by {who}.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_08'
require 'kairomone/console'

class Kairomone08ConsoleTest < Minitest::Test
  include Kairomone08Support

  PAGE = File.expand_path('templates/skillsets/kairomone/assets/console.html', __dir__)
  PROFILE = { 'name' => 'Momo', 'kind' => 'animal', 'kind_label' => 'Fox', 'appearance' => 'A small round fox',
              'personality' => %w[curious], 'voice' => 'Soft', 'interests' => %w[stories] }.freeze
  ACCEPTANCE = /受け入れ|受入|承認|承諾|同意|許可|了承|決定|選ぶ|選び|選択|にします|残す|残さない|accept|approv|consent|agree|confirm|choose|choice|allow/i

  Res = Struct.new(:status, :body, :keep_alive) do
    def []=(_name, _value); end
  end
  Req = Struct.new(:query)

  def setup = fresh_host
  def teardown = FileUtils.remove_entry_secure(@host)

  def create(id, name = id.capitalize)
    Kairomone::Host.new.create(listing_id: id, profile: PROFILE.merge('name' => name), material_kind: 'free_text')
    Kairomone::Instance.new(host_root: @host, kairomone: id)
  end

  def view(kairomone = nil) = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, kairomone)))

  def script = File.read(PAGE)[%r{<script>(.*)</script>}m, 1]

  # The PLACE table of the page: key => template.
  def place_table
    body = script[/var PLACE = \{(.*?)\n  \};/m, 1] or flunk 'the page has no PLACE table'
    body.scan(/^\s+(\w+): '([^']*)'/).to_h
  end

  def test_the_page_lists_every_individual_and_shows_the_one_it_asks_for
    create('momo')
    create('pip', 'Pip')
    first = view
    assert_equal %w[momo pip], first['kairomones'].map { |k| k['listing_id'] }
    assert_equal 'momo', first['shown'], 'without a choice the page shows the first listed'
    assert_equal 'momo', first.dig('status', 'kairomone', 'listing_id')
    other = view('pip')
    assert_equal ['pip', 'Pip'], [other['shown'], other.dig('status', 'profile', 'display_name')]
    gone = view('nobody')
    assert_equal ['momo', 'nobody is not listed on this host; showing momo'], gone.values_at('shown', 'notice'), 'an ID no longer listed falls back'
    assert_equal 'momo', view('../momo')['shown']
  end

  def test_a_failure_for_the_one_shown_still_lists_every_individual
    create('momo')
    create('pip', 'Pip')
    original = Kairomone::Console::View.method(:waiting)
    Kairomone::Console::View.define_singleton_method(:waiting) { |*| raise Kairomone::Error, 'a damaged proposal' }
    payload = view('pip')
    assert_equal [%w[momo pip], 'pip', nil], [payload['kairomones'].map { |k| k['listing_id'] }, payload['shown'], payload['waiting']]
    assert_match(/a damaged proposal/, payload['error'])
    assert_equal 'Pip', payload.dig('status', 'profile', 'display_name'), 'its status still comes'
  ensure
    Kairomone::Console::View.define_singleton_method(:waiting, original) if original
  end

  def test_the_page_logic_on_a_stand_in_dom
    out, status = Open3.capture2e('node', File.expand_path('templates/skillsets/kairomone/assets/test_console_logic.mjs', __dir__))
    assert status.success?, out
    # 14 cases, 9 for the garden page (design log/kairomone_garden_20261123/garden_page_design_20261125.md §9.1), 14
    # for its implementation review round 1 (the memo's R1-R10 sections: 10 for R1-R9, 4 for R10), 7 for its
    # implementation review round 2 (R11), 6 for its implementation review round 3 (R12) and 8 for its implementation
    # review round 4 (the memo's last section, R13; 3 of them for the composer's reason as R13 was amended), 31 for
    # the console's control state (design log/kairomone_garden_20261123/console_control_state_design_20261126.md v0.8,
    # §7 Replay, Sentences, Orders and Closing; its §8 also adjusts 6 of the R12 and R13 cases in place, which does not
    # move the count), and 1 for the provisional changes of 2026-11-29
    # (log/kairomone_garden_20261123/provisional_changes_spec_20261129.md, C8: a throw in api()'s success handler reaches
    # the caller), and 6 for the owner page after the owner's first trial
    # (log/kairomone_owner_page_20261130/owner_page_usual_view_design_v0.4_20261130.md: the two views, no assistant text
    # folded, what a press sends, the row of what can be done now, jumps and the hero's warning; that design also
    # adjusts earlier cases in place, which does not move the count), and 1 for its implementation review round 3
    # (a refused request's text that the owner edited back to the same words is the owner's draft), and 8 for the
    # fixes after the owner's local check (log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md: 6
    # for V3, a press is never silent; 1 for V1's rule that an answer button never places its text; 1 for V8, the
    # creation panel's trait names; that design also moves earlier cases onto an open page and reads a request
    # button's look from aria-disabled, which does not move the count), and 10 more for the same design's answer
    # buttons and branch notice (9 for V1: their texts and labels, their patterns, two labels alike and a name's
    # marks, the 返事 row, its replay from event 0, a failed read and a switch, the box never taking an answer, the
    # hold, and the creation draft with nobody listed; 1 for V7's page part; it also adds q-offer to the requests'
    # row in place, which does not move the count), and 5 more for the same design's V4, the companion's words in
    # their markdown form (the elements built, hostile words as text, every character in its order, numbered items'
    # own numbers, and the 64 KiB bound with the fallbacks; two earlier cases now read a reply's body whatever its
    # tag, which does not move the count), and 11 more for the same design's V5 and V6, growth moments and their sounds
    # (no moment where none is due, a level-up, a transformation, what ends a scene and its sound, moments held while
    # the page is hidden, reduced motion, a scene's end, the 効果音 switch, no context before a press, one motif per
    # moment, and no control moved; the hold's case now also names the moments' own listeners, which does not move the
    # count), and 2 more from the same design's browser QA, where U3 meets V3 (a press's note that goes as the hold
    # passes moves the buttons under it, and they are held again; a hold that passes while the owner's own scroll has
    # not reached the page yet is not started again), and 2 more from the adversarial checks of that implementation
    # (an answer the console took says nothing beside Send; a press told that the page is still settling keeps a
    # sentence when its own note starts the hold; the case of moments held while the page is hidden now also reads
    # that a read with no known level does not drop one, which does not move the count), and 2 more from the
    # implementation review of 2026-12-18 (a status read that changes nothing replaces no button; a press's note
    # goes at a switch and with a button no longer shown; three earlier cases read more, which does not move the
    # count), and 2 more from the model and effort choice of 2026-12-20 (the selects show the start values, a change
    # posts its word alone and the row and the log show what Claude Code named; a refused call is said and the select
    # goes back, the selects are off during a turn, another value is said), and 4 more from the memory card of
    # 2026-12-24 (what it shows of the switch and of what is kept, and that unread is never none; the delete button's
    # question before its text is sent; what a press said stays with its memory; a read and a switch), and 1 more
    # from the skills of 2026-12-24 (the skills card shows how many skills are accepted of how many the growth stage
    # allows, and a skill proposed unasked says so), and 2 more from the points by novelty of 2026-12-24 (the bar
    # to the next level; a moment's words count the levels gained, which also changes the words earlier cases read), and 4 more
    # from the walk and the diary of 2026-12-24 (the finds in the wait card, their answers in the 返事 row, もっと学ぶ,
    # the diary card), and 9 more from the turns the console starts
    # and 「自分からすること」 of 2026-12-24 (a signal's own header and whose replies follow it, the 返事 row through a
    # signalled turn, the switches, the request for learning at intervals, why it sends nothing, the line of the signals,
    # what a poll says of the page, the words over open requests, and a run whose end nothing has recorded yet), and 9 more
    # from the small corrections of the page of 2026-12-24 (an empty host; the hero's warning written only when it changes; the branch notice at a
    # switch; the kind おまかせ; a table before a list; a held moment after a fall; a level-up during a transformation;
    # a change of the model or effort when the page closes; a step with no worker; six earlier cases read what those
    # corrections changed, which does not move the count), and 10 more from the page improvements of the
    # night of 2026-12-09 as ported on 2026-12-24 (log/kairomone_update_20261224/understand/read_night-port.md: the
    # conversation's first sentence; 6 for the log that follows its end, the last for a detail the owner opened; the
    # first-run screen; the topic being learned; a waiting drawing seen large), and 2 more from its review of 2026-12-24
    # (a detail opened and closed inside another; the first sentence kept in sight at the start), and 7 more for the
    # figure's own motion of 2026-12-24 (the size of a stage; the hop at a fresh reply; the rocking at a press; the turn of a
    # drag; the last two together; where they meet a growth scene, a rebuilt figure and a closed page; the turn said
    # only where it happens; three earlier cases now also read the class of the egg's size, which does not move the
    # count), and 8 more from the presses of 2026-12-24
    # (a read draws only the items that changed; a lost press says so, the space key's too; what goes when the
    # individual shown changes; no second press before the page has read the first; the view goes to the conversation
    # in one column; Interrupt and Stop in the held box's head; any edit makes a refused text the owner's), and 9 more from
    # 2026-12-24, a reply shown while it is written (one entry that grows and is finished in place; a page opened in the middle; what comes
    # meanwhile; a turn the owner interrupted, in a calm line; the two announced lines written only on change; words that
    # never got a finished text; a page that closes; the words spread over the time to the next answer; the log
    # following them; that case and the hop's also read where the pieces of that night meet, which does not move the
    # count), and 1 more where two pieces of that night meet (a turn the console stopped at its time limit ends in a calm
    # line), and 4 more for the picture library of 2026-12-24 (a figure is built whole or not at all; one face at a time;
    # what a growth scene copies and what an ornament covers; the switch between an accepted drawing and the figure),
    # and 2 more from the fixes of what is laid out where, 2026-12-24 (which figure is shown and whether it is borrowed;
    # what an empty host shows first), and 1 more from the last polish of 2026-12-24 (a waiting creation draft says what
    # it would hatch as; sixteen earlier cases read what that polish changed, which does not move the count), and 6
    # more from the two additions of 2026-12-24 (log/kairomone_update_20261224/design/ADDITIONS.md: the boxes of a
    # waiting creation draft on a host that lists nobody, drawn only for what the console holds; a box's press posts one
    # tick and is no part of a message; the card's sentences and the line under the 返事 row; that line brought into
    # view with its row; the captions' numbers from the console's column; a week's reflection in the diary card), and
    # 7 more from the fix pass on those additions, 2026-12-24, one case each: the boxes off while a turn is open, the
    # line under the 返事 row only under the draft's creation answer, the status read at once at the end of a turn that
    # stored a draft, a call for one box kept until it has settled, the draft's item as the list's first element, the
    # diary's refusal of a week without its span read as an argument refusal, and no box and no line once Claude Code
    # has exited. Five earlier cases read what that pass changed, which does not move the count. And 1 more from the
    # second fix pass, 2026-12-24: the hero's waiting line speaks of a creation draft that waits alone also where
    # somebody is listed, and leads to its card. Four earlier cases read more in that pass (the card's sentence about
    # when the three run, and four lines of the page that no case held), which does not move the count. And 3 more
    # from the third fix pass, 2026-12-24, one case each: after a turn's end the two answers to a waiting creation
    # draft wait for the console's word on its boxes (the wait and its three ends), which status read can end that
    # wait, and both answers held while a tick is on its way to the console. The property kept is that the logic
    # suite runs completely, every case to its end.
    assert_equal 232, out.scan(/^PASS: /).length, out
  rescue Errno::ENOENT
    skip 'node is not available here'
  end

  # The page tells a listing that was not read from an empty one by the status beside it (2026-12-24): an empty host
  # whose drafts cannot be read still comes with its status, and the error says what could not be read.
  def test_an_empty_host_whose_drafts_cannot_be_read_is_still_read
    Kairomone::Host.alias_method(:checked_waiting_draft, :waiting_draft)
    Kairomone::Host.define_method(:waiting_draft) { raise Kairomone::Error, 'unreadable drafts' }
    payload = view
    assert_equal [[], nil, nil, false], [payload['kairomones'], payload['shown'], payload['creation_draft'], payload.dig('status', 'initialized')]
    assert_match(/The creation draft could not be read: unreadable drafts/, payload['error'])
  ensure
    Kairomone::Host.alias_method(:waiting_draft, :checked_waiting_draft)
    Kairomone::Host.remove_method(:checked_waiting_draft)
  end

  def test_a_host_without_individuals_shows_none
    payload = view
    assert_equal [[], nil, false], [payload['kairomones'], payload['shown'], payload.dig('status', 'initialized')]
    refute payload.key?('waiting')
    assert payload['kinds'].any?, 'the creation panel still has its starters'
    refute payload.key?('templates'), 'no fixed profession list is offered (0.9 N4)'
  end

  def test_the_drawing_and_what_waits_come_with_their_ids_and_hashes
    store = create('momo')
    waiting_art = store.propose_art(svg: Kairomone::Art::EGG.sub('rx="34"', 'rx="30"'), form: 'An egg')
    drafted = store.propose_profile(fields: PROFILE.merge('name' => 'Momo II'))
    w = view('momo')['waiting']
    assert_match(%r{\Adata:image/svg\+xml;base64,}, w.dig('art', 'data_uri'))
    drawing = w.dig('art', 'waiting').first
    assert_equal [waiting_art[:proposal], waiting_art[:sha256]], drawing.values_at('proposal', 'sha256')
    profile = w['proposals'].find { |p| p['kind'] == 'profile' }
    assert_equal drafted[:proposal], profile['proposal']
    doc = JSON.parse(File.read(File.join(store.root, 'proposals', "#{drafted[:proposal]}.json")))
    assert_equal Digest::SHA256.hexdigest(JSON.pretty_generate(doc['piece']) + "\n"), profile['sha256'], 'the hash the accepted piece will have'
    assert_nil w['offer']
  end

  def test_an_open_branch_offer_comes_with_its_id_and_candidates
    store = create('momo')
    4.times { |i| store.create_knowledge(id: "n#{i}", title: "N#{i}", content: "Note #{i}") }
    craft = { 'description' => 'Learns', 'focus' => %w[ecology], 'habits' => { 'sources' => 'primary', 'depth' => 'deep', 'reflection' => 'narrative', 'stance' => 'practical' } }
    offer = store.offer_professions(candidates: %w[Gardener Herbalist Forager].map { |n| craft.merge('name' => n) })
    w = view('momo')['waiting']
    assert_equal [offer[:offer], %w[Gardener Herbalist Forager]], [w.dig('offer', 'offer'), w.dig('offer', 'candidates').map { |c| c['name'] }]
  end

  def test_reading_the_view_writes_nothing
    store = create('momo')
    store.propose_art(svg: Kairomone::Art::EGG, form: 'An egg')
    before = Dir.glob(File.join(@host, '**', '*'), File::FNM_DOTMATCH).reject { |f| File.basename(f).end_with?('.lock') }.sort
                .map { |f| [f, File.file?(f) ? Digest::SHA256.file(f).hexdigest : nil] }
    view('momo')
    view
    after = Dir.glob(File.join(@host, '**', '*'), File::FNM_DOTMATCH).reject { |f| File.basename(f).end_with?('.lock') }.sort
               .map { |f| [f, File.file?(f) ? Digest::SHA256.file(f).hexdigest : nil] }
    assert_equal before, after
  end

  def test_the_status_route_passes_the_shown_individual_and_refuses_another_shape
    seen = []
    server = Kairomone::Console::Server.allocate
    server.instance_variable_set(:@status_reader, ->(kairomone = nil) { seen << kairomone; { 'ok' => true } })
    res = server.send(:status, Req.new({ 'kairomone' => 'pip' }), Res.new)
    assert_equal [200, ['pip']], [res.status, seen]
    server.send(:status, Req.new({}), Res.new)
    assert_equal ['pip', nil], seen
    assert_raises(Kairomone::Console::Server::BadRequest) { server.send(:status, Req.new({ 'kairomone' => '../pip' }), Res.new) }
    legacy = Kairomone::Console::Server.allocate
    legacy.instance_variable_set(:@status_reader, -> { { 'ok' => true } })
    assert_equal 200, legacy.send(:status, Req.new({ 'kairomone' => 'pip' }), Res.new).status, 'a reader without an argument still serves'
  end

  # The ANSWER table of the page (design log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md V1, §4):
  # key => the text an answer button sends.
  def answer_table
    body = script[/var ANSWER = \{(.*?)\n  \};/m, 1] or flunk 'the page has no ANSWER table'
    body.scan(/^\s+(\w+): '([^']*)'/).to_h
  end

  def test_placed_text_names_the_individual_and_never_accepts
    table = place_table
    # 14 keys since the design of 2026-11-30: `draw` asks for a drawing proposal when one is due. 16 since the fixes
    # after the owner's local check (design 2026-12-17 §4, §8): `draftShow` asks to see the host's waiting creation
    # draft, and `offerAsk` asks for a due branch's candidates. 19 since 2026-12-24: `walkNow` asks for a walk, and
    # `learnEvery` and `learnEveryTopic` for learning at intervals (console/scheduler.rb reads those two). The rule below holds for them as for every other.
    assert_equal %w[status recent learn backup learnRun learnStop leanClear skillDraft proposal drawing offer create exportPreview draw
                    draftShow offerAsk walkNow learnEvery learnEveryTopic].sort, table.keys.sort
    table.each do |key, template|
      refute_match ACCEPTANCE, template, "#{key}: #{template}"
      # A creation draft belongs to the host: the text that asks to see it names its ID, not the one shown.
      assert_includes template, '{who}', key unless %w[create draftShow].include?(key)
    end
    %w[proposal drawing].each { |key| assert(%w[{proposal} {hash}].all? { |k| table[key].include?(k) }, key) }
    assert_includes table['offer'], '{offer}'
    assert_equal '新しい Kairomone の案 {draft} を全部見せて', table['draftShow']
    assert_equal '{who}の職業の候補を出して', table['offerAsk']
    # The words filled in come from fixed tables with the same rule.
    words = script[/var KIND_WORDS = \{(.*?)\};/m, 1] + script[/var PIECE_WORDS = \{(.*?)\};/m, 1]
    refute_match ACCEPTANCE, words
    # V1: acceptance and choice are the answer buttons' own texts: four, and since the update of 2026-12-24 two more, to
    # keep a find of a walk and to let the rest go. Each is an acceptance or a choice, and names
    # the item by identifiers only: never {who}, which carries the stored name.
    answers = answer_table
    assert_equal %w[choose create drawing proposal walkClose walkKeep], answers.keys.sort
    assert_equal ['Kairomone {kid} の散歩 {proposal} の {n} 番目を残す', 'Kairomone {kid} の散歩 {proposal} はもう残さない'], answers.values_at('walkKeep', 'walkClose')
    answers.each do |key, template|
      assert_match ACCEPTANCE, template, "#{key}: #{template}"
      refute_includes template, '{who}', key
    end
  end

  def test_the_tools_take_what_the_page_offers
    exchange = Kairomone08Support::TOOLS::Exchange.new(nil).input_schema
    assert_equal Kairomone::Exchange::KINDS, exchange.dig(:properties, :include, :items, :enum)
    assert_includes Kairomone::Exchange::KINDS, 'received'
    fusion = Kairomone08Support::TOOLS::Fusion.new(nil).input_schema
    assert_equal 'boolean', fusion.dig(:properties, :bodies, :type)
    create('alpha').create_knowledge(id: 'tea', title: 'Tea', content: 'Green tea is steamed.')
    create('beta')
    light = tool('Fusion', { 'command' => 'material', 'parents' => %w[alpha beta], 'bodies' => false })
    entries = light['items'].select { |i| i['item'] == 'entry' }
    assert_equal [[false, true]], entries.map { |e| [e.key?('body'), e['bytes'].positive?] }, 'the tool passes bodies: false through'
  end

  def test_the_page_names_every_tool_and_no_dot
    names = Kairomone08Support::TOOLS.constants.map { |c| Kairomone08Support::TOOLS.const_get(c) }
                                     .select { |k| k.is_a?(Class) && k < KairosMcp::Tools::BaseTool && k.method_defined?(:name) && k.instance_method(:name).owner == k }
                                     .map { |k| k.new(nil).name }.sort
    assert_equal 15, names.length, names.inspect
    labels = script[/var TOOL_LABELS = \{(.*?)\n  \};/m, 1].scan(/(kairomone_\w+):/).flatten.sort
    assert_equal names, labels
    refute_match(/\bdots?\b/i, File.read(PAGE).gsub(/data:[^'"]*/, ''), 'the page says Kairomone, not dot')
  end

  def test_the_page_shows_drawings_only_as_checked_data_images
    page = File.read(PAGE)
    assert_equal 1, page.scan(/<img\b/).length, 'one image element in the markup: the drawing shown'
    assert_match(%r{var DATA_SVG = /\^data:image\\/svg\\\+xml;base64,}, script)
    assert_equal 1, script.scan(/\.src = /).length, 'one place sets an image source'
    setter = script[/function setImage\(img, uri\) \{(.*?)\n  \}/m, 1] or flunk 'the page has no image setter'
    assert_match(/if \(typeof uri === 'string' && DATA_SVG\.test\(uri\)\) \{\s*img\.src = uri;/, setter, 'every image source is tested first')
    assert_equal 0, script.gsub(setter, '').scan(/\.src\b/).length, 'no image source is set anywhere else'
    refute_match(/innerHTML|outerHTML|insertAdjacentHTML|document\.write/, script)
  end
end
