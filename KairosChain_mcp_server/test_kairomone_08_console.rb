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
  ACCEPTANCE = /受け入れ|受入|承認|承諾|同意|許可|了承|決定|選ぶ|選び|選択|にします|accept|approv|consent|agree|confirm|choose|choice|allow/i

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
    # count): the property kept is that the logic suite runs completely, every case to its end.
    assert_equal 139, out.scan(/^PASS: /).length, out
  rescue Errno::ENOENT
    skip 'node is not available here'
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
    # draft, and `offerAsk` asks for a due branch's candidates. The rule below holds for them as for every other.
    assert_equal %w[status recent learn backup learnRun learnStop leanClear skillDraft proposal drawing offer create exportPreview draw
                    draftShow offerAsk].sort, table.keys.sort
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
    # V1: acceptance and choice are the answer buttons' own four texts. Each is an acceptance or a choice, and names
    # the item by identifiers only: never {who}, which carries the stored name.
    answers = answer_table
    assert_equal %w[choose create drawing proposal], answers.keys.sort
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
