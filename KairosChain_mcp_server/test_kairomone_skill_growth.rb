# frozen_string_literal: true

# Skills a Kairomone proposes by itself, and how many fit (update of
# 2026-12-24). After a learning run it may propose one learning skill
# unasked: only while a place is free, no unasked one waits and an own growth
# entry has no skill; the proposal waits like any other; a newer unasked one
# takes the place of the older in both readers and never that of a draft the
# owner asked for. How many are accepted at once grows with the stage, by one
# table with a free and a paid row; the limit stops only an accept and drops
# no skill. The status says the limit and whether the next stage has room for
# more, never a level. The owner's words: 「Kairomoneのスキルを自動生成するのを
# 次の修正に入れましょう。」 (2026-12-18), 「レベルと共にスキル数上限を増やす仕組みに
# して下さい。…無料枠と有料枠で変えたいです。」 (2026-12-21); the numbers are
# provisional. All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneSkillGrowthTest < Minitest::Test
  include Kairomone09Support

  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  STAGES = %w[egg hatchling young adult legend].freeze

  def entries(store) = store.skill_material[:own_growth_entries]

  def source(store, id, layer: 'L1')
    entries(store).find { |e| e['entry_id'] == "growth_#{id}" && e['layer'] == layer }.slice('entry_id', 'layer', 'sha256')
  end

  def draft(source, name) = { 'name' => name, 'description' => "#{name}, carefully", 'methods' => %w[quantify], 'focus' => %w[botany], 'source' => source }

  def propose(store, source, name, **opts) = store.propose_skill(skill: draft(source, name), **opts)[:proposal]

  def accept(store, source, name) = store.accept_skill(proposal: propose(store, source, name))[:sha256]

  def unasked(store) = store.skill_material[:unasked]

  def state_of(store, proposal) = store.proposals[:proposals].find { |p| p['proposal'] == proposal }['state']

  def console_waiting(host_store)
    payload = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, host_store.listing_id)))
    payload['waiting']['proposals'].select { |p| p['kind'] == 'skill' }
  end

  # Changed 2026-12-24 (additions, C1): the skills' row is the column of the acts' table, under its one name
  # KAIROMONE_PLAN_ROW; the name KAIROMONE_SKILL_ROW, never released, is gone.
  def with_row(word)
    before = ENV.fetch('KAIROMONE_PLAN_ROW', nil)
    ENV['KAIROMONE_PLAN_ROW'] = word
    yield
  ensure
    ENV['KAIROMONE_PLAN_ROW'] = before
  end

  # The page's table of plain-Japanese sentences, and the one it says for a refusal at the limit.
  def plain = JSON.parse(File.read(File.join(PACKAGE, 'assets', 'console.html'))[/var PLAIN = (\[.*?\n  \]);/m, 1])

  def said_at_the_limit(text)
    row = plain.find { |r| r[0] == 'S1' }
    found = Regexp.new(row[2]).match(text) or flunk "S1 does not match: #{text}"
    row[4].gsub(/\{(\d)\}/) { found[Regexp.last_match(1).to_i] }
  end

  # A level inside each stage, from the shipped stage table.
  def at(stage) = Kairomone::Vocabulary.stage_named(stage)['from']

  # --- a skill of its own ----------------------------------------------------------

  def test_one_is_due_only_with_own_growth_without_a_skill_a_free_place_and_none_of_its_own_waiting
    store = create
    assert_equal({ 'due' => false, 'why_not' => 'no own growth entry is without a skill' }, unasked(store), 'nothing learned yet')
    store.create_knowledge(id: 'tea', title: 'Tea', content: 'Owner-written tea notes')
    refute unasked(store)['due'], 'an owner-written entry is no ground for one'
    one_cycle(store, 'moss')
    assert_equal({ 'due' => true, 'why_not' => nil }, unasked(store))
    assert_equal [false, false], entries(store).map { |e| e['used_by_a_skill'] }

    asked = propose(store, source(store, 'moss'), 'Count the moss')
    assert unasked(store)['due'], 'a draft the owner asked for does not stand in the way: the L2 entry has none'
    assert_equal({ 'L1' => true, 'L2' => false }, entries(store).to_h { |e| e.values_at('layer', 'used_by_a_skill') }, 'a waiting draft uses its entry')

    own = propose(store, source(store, 'moss', layer: 'L2'), 'Weigh the moss', unasked: true)
    assert_equal({ 'due' => false, 'why_not' => 'one it proposed by itself still waits for the owner' }, unasked(store))
    assert store.accept_skill(proposal: own)[:accepted]
    assert_equal 'no own growth entry is without a skill', unasked(store)['why_not']
    sha = store.skills_in_force.first[:sha256]
    store.retire_skill(sha256: sha)
    refute unasked(store)['due'], 'the entry of a skill the owner retired is not used again unasked'

    one_cycle(store, 'rock')
    assert unasked(store)['due'], 'a new cycle brings a new entry'
    store.accept_skill(proposal: asked)
    accept(store, source(store, 'rock'), 'Read the strata')
    grow = store.skill_room
    (grow[:cap] - grow[:accepted]).times { |i| accept(store, source(store, 'moss'), "Another #{i}") }
    assert_equal 'no place is free', unasked(store)['why_not']
  end

  # The list is cut, the question is not. Mutation: ask it of the entries listed only.
  def test_an_entry_without_a_skill_beyond_the_list_is_found_and_listed
    store = create
    one_cycle(store, 'moss')
    one_cycle(store, 'rock')
    %w[L1 L2].each { |layer| propose(store, source(store, 'rock', layer: layer), "On the rock #{layer}") }
    material = store.skill_material(limit: 2)
    assert_equal({ 'due' => true, 'why_not' => nil }, material[:unasked])
    assert_equal [%w[growth_rock L1 true], %w[growth_rock L2 true], %w[growth_moss L1 false]],
                 material[:own_growth_entries].map { |e| e.values_at('entry_id', 'layer', 'used_by_a_skill').map(&:to_s) }, 'and the one it can come from is there'
    %w[L1 L2].each { |layer| propose(store, source(store, 'moss', layer: layer), "On the moss #{layer}") }
    material = store.skill_material(limit: 2)
    assert_equal ['no own growth entry is without a skill', 2, 4], [material[:unasked]['why_not'], material[:own_growth_entries].length, material[:own_growth_total]]
  end

  def test_an_unasked_proposal_waits_changes_nothing_and_is_told_apart
    store = create
    one_cycle(store, 'moss')
    answer = store.propose_skill(skill: draft(source(store, 'moss'), 'Count the moss'), unasked: true)
    own = answer[:proposal]
    assert_match(/takes effect only when they accept it/, answer[:note])
    assert_equal [], store.skills_in_force, 'it changes nothing'
    assert_equal [], records(store, 'kairomone_skill')
    assert_equal ['companion', []], store.send(:read_proposal, own).values_at('proposed_by', 'replaces')
    assert_equal [[own, true]], store.skill_list[:waiting].map { |w| w.values_at('proposal', 'unasked') }
    asked = propose(store, source(store, 'moss', layer: 'L2'), 'Weigh the moss')
    refute store.send(:read_proposal, asked).key?('proposed_by'), 'a draft the owner asked for keeps the shape it had'
    assert_equal({ own => true, asked => false }, console_waiting(store).to_h { |p| p.values_at('proposal', 'unasked') })
    # What it is reaches the page with its name (2026-12-24: the name alone stood beside the button that accepts it).
    store.propose_profile(fields: PROFILE.merge('name' => 'Momo II'))
    waiting = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))['waiting']['proposals']
    assert_equal({ 'Count the moss' => 'Count the moss, carefully', 'Weigh the moss' => 'Weigh the moss, carefully', 'Momo II' => '' },
                 waiting.to_h { |p| p.values_at('name', 'description') }, 'as it was stored; a profile has no such words')
    # An archive that is restored can hold a proposal no tool would have stored: what it says stays off the page.
    skill = store.send(:read_proposal, asked)
    calling = Kairomone::Profession.build({ name: 'Moss keeper', description: 'Looks after the moss', habits: Kairomone::Vocabulary::HABITS.transform_values(&:first) },
                                          parents: [], tier: 1, origin: 'import')
    { 'kept' => 'as short as any', 'long' => 'あ' * 5000, 'turned' => "weighs\u202Eit" }.each do |name, words|
      store.send(:write_piece, 'proposals', skill.merge('piece' => skill['piece'].merge('name' => name, 'description' => words)))
      store.send(:write_piece, 'proposals', { 'kind' => 'profession', 'piece' => calling.merge('name' => "#{name} calling", 'description' => words), 'proposed_at' => skill['proposed_at'] })
    end
    shown = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))['waiting']['proposals'].to_h { |p| p.values_at('name', 'description') }
    assert_equal({ 'kept' => 'as short as any', 'long' => '', 'turned' => '', 'kept calling' => 'as short as any', 'long calling' => '', 'turned calling' => '' },
                 shown.slice('kept', 'long', 'turned', 'kept calling', 'long calling', 'turned calling'))
    assert store.accept_skill(proposal: own)[:accepted], 'the owner accepts it as any other'
    assert_equal ['Count the moss'], store.skills_in_force.map { |s| s[:piece]['name'] }
    piece = JSON.parse(File.read(File.join(store.root, "skills/#{store.skills_in_force.first[:sha256]}.json")))
    refute piece.key?('proposed_by'), 'who proposed it is no part of the skill'
  end

  def test_a_newer_unasked_one_takes_the_place_of_the_older_in_both_readers_and_never_that_of_an_asked_one
    store = create
    one_cycle(store, 'moss')
    asked = propose(store, source(store, 'moss', layer: 'L2'), 'Weigh the moss')
    first = propose(store, source(store, 'moss'), 'Count the moss', unasked: true)
    # The same draft again, in the same second: still another proposal, and the newer one.
    second = propose(store, source(store, 'moss'), 'Count the moss', unasked: true)
    third = propose(store, source(store, 'moss'), 'Count the moss twice', unasked: true)
    assert_equal 3, [first, second, third].uniq.length
    assert_equal [asked, third].sort, store.skill_list[:waiting].map { |w| w['proposal'] }.sort
    assert_equal %w[superseded superseded waiting waiting], [first, second, third, asked].map { |p| state_of(store, p) }
    assert_equal [asked, third].sort, console_waiting(store).map { |p| p['proposal'] }.sort, 'the page offers neither of the older'
    store.accept_skill(proposal: third)
    assert_equal [asked], store.skill_list[:waiting].map { |w| w['proposal'] }, 'answered, the newer one does not bring the older back'
    assert_equal %w[superseded superseded accepted waiting], [first, second, third, asked].map { |p| state_of(store, p) }
    # A stored proposal cannot take the place of one the owner asked for by naming it.
    doc = store.send(:read_proposal, third).merge('replaces' => [asked])
    store.send(:with_lock) { store.send(:write_piece, 'proposals', doc) }
    assert_equal 'waiting', state_of(store, asked)
    assert_includes store.skill_list[:waiting].map { |w| w['proposal'] }, asked
  end

  def test_an_unasked_one_whose_entry_changed_since_does_not_stand_in_the_way
    store = create
    one_cycle(store, 'moss')
    one_cycle(store, 'rock')
    own = propose(store, source(store, 'moss'), 'Count the moss', unasked: true)
    refute unasked(store)['due']
    path = File.join(store.root, 'knowledge/growth_moss/growth_moss.md')
    File.write(path, File.read(path).sub('Learned in moss', 'Edited afterwards'))
    assert unasked(store)['due'], 'it can no longer be accepted, so another may be proposed'
    newer = propose(store, source(store, 'rock'), 'Read the strata', unasked: true)
    assert_equal %w[superseded waiting], [own, newer].map { |p| state_of(store, p) }
  end

  def test_an_unasked_one_is_refused_without_a_free_place_or_from_an_entry_a_skill_uses
    store = create
    one_cycle(store, 'moss')
    one_cycle(store, 'rock')
    accept(store, source(store, 'moss'), 'Count the moss')
    error = assert_raises(Kairomone::Error) { propose(store, source(store, 'moss'), 'Count again', unasked: true) }
    assert_match(/comes from an entry no skill uses yet/, error.message)
    propose(store, source(store, 'rock'), 'Read the strata')
    assert_raises(Kairomone::Error, 'a waiting draft the owner asked for uses its entry too') { propose(store, source(store, 'rock'), 'Read more', unasked: true) }
    cap = store.skill_room[:cap]
    (cap - 1).times { |i| accept(store, source(store, 'moss'), "Another #{i}") }
    error = assert_raises(Kairomone::Error) { propose(store, source(store, 'rock', layer: 'L2'), 'Weigh the rock', unasked: true) }
    assert_match(/needs a free place/, error.message)
    assert propose(store, source(store, 'rock', layer: 'L2'), 'Weigh the rock'), 'the owner may ask for a draft at any time'
    assert_raises(Kairomone::Error) { propose(store, source(store, 'rock', layer: 'L2'), 'Weigh', unasked: 'yes') }
  end

  def test_the_tool_passes_it_on_and_a_backup_carries_it
    store = create
    one_cycle(store, 'moss')
    material = tool(:Skill, 'command' => 'material')
    assert_equal [true, 2, 0, true], [material.dig('unasked', 'due'), *material.values_at('cap', 'accepted', 'more_next_stage')]
    own = tool(:Skill, 'command' => 'propose', 'skill' => draft(source(store, 'moss'), 'Count the moss'), 'unasked' => true)
    assert own['success'], own.inspect
    newer = tool(:Skill, 'command' => 'propose', 'skill' => draft(source(store, 'moss'), 'Count more'), 'unasked' => true)
    asked = tool(:Skill, 'command' => 'propose', 'skill' => draft(source(store, 'moss', layer: 'L2'), 'Weigh the moss'))
    waiting = tool(:Skill, 'command' => 'list')['waiting'].to_h { |w| w.values_at('proposal', 'unasked') }
    assert_equal({ newer['proposal'] => true, asked['proposal'] => false }, waiting)
    backup = store.create_backup
    assert backup[:verified]
    store.restore_backup(file: backup[:file], target_id: 'twin')
    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'twin')
    assert_equal waiting, twin.skill_list[:waiting].to_h { |w| w.values_at('proposal', 'unasked') }, 'which one waits travels with it'
  end

  # --- how many fit ------------------------------------------------------------------

  def test_the_table_has_both_rows_for_every_stage_and_grows
    caps = Kairomone::Skill::CAPS
    assert_equal Kairomone::Vocabulary::STAGES.map { |s| s['id'] }, caps.keys
    assert_equal [[1, 2, 3, 5, 8], [2, 4, 8, 12, 16]], %w[free paid].map { |row| caps.values.map { |c| c.fetch(row) } }
    caps.each { |stage, c| assert_operator c['free'], :<, c['paid'], stage }
    assert_equal 16, Kairomone::Skill::IN_FORCE_MAX, 'a reader takes in as many as the largest limit'
    # The paid row when nothing, or an unknown word, says otherwise; the edge of each stage.
    [nil, '', 'paid', 'FREE', 'trial'].each { |word| with_row(word) { assert_equal [2, 2, 4], [1, at('hatchling') - 1, at('hatchling')].map { |l| Kairomone::Skill.cap(l) }, word.inspect } }
    with_row('free') { assert_equal [1, 2, 3, 5, 8], STAGES.map { |s| Kairomone::Skill.cap(at(s)) } }
    assert_equal [true, true, true, true, false], STAGES.map { |s| Kairomone::Skill.cap_grows?(at(s)) }
    assert_equal false, Kairomone::Skill.cap_grows?(Kairomone::Progression::LEVEL_CAP)
    # Changed 2026-12-24 (additions, C1): the one function that reads the row is Plan.row, for skills and acts alike.
    # Changed in the second fix pass of 2026-12-24 (N2): each file is kept under its path below the package. Under its
    # bare name lib/kairomone.rb and scripts/kairomone.rb were one entry, and a second reader of the row in
    # lib/kairomone.rb passed every suite.
    code = Dir[File.join(PACKAGE, '{lib,tools,scripts}/**/*.rb')].to_h { |f| [f.delete_prefix("#{PACKAGE}/"), File.read(f)] }
    assert_equal %w[lib/kairomone.rb scripts/kairomone.rb], code.keys.select { |name| File.basename(name) == 'kairomone.rb' }.sort, 'fixture: both files of that name are read'
    assert_equal ['lib/kairomone/plan.rb'], code.select { |_name, text| text.match?(/KAIROMONE_PLAN_ROW|ENV\[ENV_NAME\]/) }.keys, 'one function reads the row'
    assert_empty code.select { |_name, text| text.include?('KAIROMONE_SKILL_ROW') }.keys, 'the old name is gone'
    assert_empty code.reject { |name, _text| name == 'lib/kairomone/plan.rb' }.select { |_name, text| text.match?(/ENV\[[^\]]*ROW/) }.keys
    with_row('free') { assert_equal %w[free free], [Kairomone::Skill.row, Kairomone::Plan.row] }
    assert_equal %w[paid paid], [Kairomone::Skill.row, Kairomone::Plan.row], 'the same column for both'
  end

  def test_the_limit_stops_only_an_accept_and_follows_the_stage
    store = create
    one_cycle(store, 'moss')
    shas = 2.times.map { |i| accept(store, source(store, 'moss'), "Skill #{i}") }
    third = propose(store, source(store, 'moss'), 'Skill 2')
    error = assert_raises(Kairomone::Error) { store.accept_skill(proposal: third) }
    assert_match(/\AAt most 2 skills are accepted at once at this stage; 2 are accepted, so retire 1 first/, error.message)
    refute_match(/level|hatch|\d{2,}/, error.message, 'no level and no later stage is named')
    grow_to(store, at('hatchling'))
    assert store.accept_skill(proposal: third)[:accepted], 'the same proposal, once the stage has room'
    shas << store.skills_in_force.last[:sha256]
    # A smaller limit afterwards (the free row): nothing is dropped, accepting again changes nothing, another waits.
    with_row('free') do
      assert_equal shas, store.skills_in_force.map { |s| s[:sha256] }
      assert_equal [2, 3, 3], store.skill_list.values_at(:cap, :accepted, :in_force)
      assert_equal %w[in_force], store.skill_list[:skills].map { |s| s['state'] }.uniq
      assert store.accept_skill(proposal: third)[:preserved]
      # Above the limit taking one out makes no room, and the refusal says how many must go.
      error = assert_raises(Kairomone::Error) { accept(store, source(store, 'moss'), 'Skill 3') }
      assert_match(/ 3 are accepted, so retire 2 first /, error.message)
      store.retire_skill(sha256: shas[0])
      error = assert_raises(Kairomone::Error, 'still at the limit') { accept(store, source(store, 'moss'), 'Skill 3') }
      assert_match(/ 2 are accepted, so retire 1 first /, error.message)
      assert_raises(Kairomone::Error, 'nor does the one taken out come back') { accept(store, source(store, 'moss'), 'Skill 0') }
      store.retire_skill(sha256: shas[1])
      assert accept(store, source(store, 'moss'), 'Skill 3')
    end
  end

  # Twelve accepted by a grown one all stay in force and steer the next cycle:
  # the reading bound is the largest limit, not eight and not the stage's own.
  def test_more_than_eight_in_force_all_steer
    store = create
    one_cycle(store, 'moss')
    grow_to(store, at('adult'))
    shas = 12.times.map { |i| accept(store, source(store, 'moss'), "Skill #{i}") }
    assert_equal shas, store.skills_in_force.map { |s| s[:sha256] }
    error = assert_raises(Kairomone::Error) { accept(store, source(store, 'moss'), 'Skill 12') }
    assert_match(/At most 12 /, error.message)
    assert_match(/スキルは 12 個までです。もう 12 個あるので、.*先に 1 個外す必要があります。/, said_at_the_limit(error.message))
    assert_equal 12, store.request_context['skills'].length
    with_row('free') do
      assert_equal shas, store.skills_in_force.map { |s| s[:sha256] }
      error = assert_raises(Kairomone::Error) { accept(store, source(store, 'moss'), 'Skill 12') }
      assert_match(/スキルは 5 個までです。もう 12 個あるので、.*先に 8 個外す必要があります。外したスキルも、空きができるまで戻せません。/, said_at_the_limit(error.message))
    end
  end

  def test_the_status_and_the_page_payload_carry_the_limit_and_no_level
    store = create
    one_cycle(store, 'moss')
    sha = accept(store, source(store, 'moss'), 'Count the moss')
    accept(store, source(store, 'moss', layer: 'L2'), 'Weigh the moss')
    path = File.join(store.root, 'context/kairomone/growth_moss/growth_moss.md')
    File.write(path, File.read(path).sub('A finding', 'Edited'))
    room = store.status[:skills]
    assert_equal({ cap: 2, accepted: 2, in_force: 1, more_next_stage: true }, room, 'one out of force still holds its place')
    payload = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))
    assert_equal({ 'cap' => 2, 'accepted' => 2, 'in_force' => 1, 'more_next_stage' => true }, payload.dig('status', 'skills'))
    assert_equal [sha], payload['skills'].map { |s| s['sha256'] }
    error = assert_raises(Kairomone::Error, 'an accept counts it too') { accept(store, source(store, 'moss'), 'Trace the moss') }
    assert_match(/ 2 are accepted, so retire 1 first /, error.message)
    refute store.status_public.key?('skills'), 'the snapshot made for sharing does not carry it'
  end

  # Unknown is said as unknown, never as zero: with half a ledger neither the status, the page nor the tool gives a count.
  def test_a_ledger_that_cannot_be_read_tells_no_count
    store = create
    one_cycle(store, 'moss')
    accept(store, source(store, 'moss'), 'Count the moss')
    path = File.join(store.root, 'storage/blockchain.json')
    bytes = File.binread(path)
    File.binwrite(path, bytes[0, bytes.bytesize / 2])
    capture_io do
      unknown = { cap: nil, accepted: nil, in_force: nil, more_next_stage: nil }
      assert_equal unknown, store.status[:skills]
      assert_equal unknown, store.skill_list.slice(*unknown.keys)
      assert_equal({ 'due' => false, 'why_not' => 'the ledger cannot be read' }, unasked(store))
      payload = Kairomone::Console::View.payload(@host, 'momo')
      assert_nil payload['skills']
      assert_nil payload.dig('status', :skills, :accepted)
    end
  end

  # A skill stored before L2 sources names its entry and hash alone, and that is an L1.
  def test_an_entry_a_skill_of_the_older_shape_names_is_used
    store = create
    one_cycle(store, 'moss')
    record = { 'type' => 'kairomone_skill', 'sha256' => 'a' * 64, 'source' => source(store, 'moss').slice('entry_id', 'sha256') }
    Kairomone::Records.append!(store.chain, [record], -> { store.chain })
    assert_equal({ 'L1' => true, 'L2' => false }, entries(store).to_h { |e| e.values_at('layer', 'used_by_a_skill') })
    assert_raises(Kairomone::Error) { propose(store, source(store, 'moss'), 'Count the moss', unasked: true) }
  end

  # --- what the companion and the page are told ----------------------------------------

  def test_the_rules_say_when_it_proposes_one_and_that_the_owner_accepts
    skill = File.read(File.join(PACKAGE, 'plugin', 'SKILL.md')).gsub(/\s*\n\s*/, ' ')
    # Said once since 2026-12-24 (it stood in three places, and a small model followed none): "A run's end".
    ['After a `commit` or `fail`, when `remaining_cycles` is 0 or the run is not live, and whenever else you see that a learning run ' \
     'has ended (the owner\'s stop, its end time, a refusal), always call `kairomone_profession status` and `kairomone_skill material` ' \
     'before the report. Then, in that same turn and without being asked: if `branch.due`, offer three professions and show them; if ' \
     '`unasked.due` is true, propose one skill and give it one line in the report, after the professions: ' \
     '「スキルの案『…』も作ったよ（…して学ぶようになる）。」, and nothing else about it.',
     'when `unasked.due` is true: draft one learning skill from an entry no skill uses yet',
     '`propose` it with `unasked: true`',
     'If `unasked.due` is false, say nothing about skills, except when the draft that waits is one the owner refused in this conversation',
     'the owner accepts it with the page\'s answer or in words, and until then nothing changes',
     '`accept` only on the owner\'s words',
     'the limit blocks only an `accept` and never takes a skill away',
     'Before you `retire` one while `accepted` is above `cap`, tell the owner how many must go before another fits, and that the one taken out ' \
     'cannot come back until then',
     'if that is refused, `propose` it without `unasked`',
     'then, at the end of the next run, propose one from another entry with `unasked: true`, which takes its place',
     'Never name the level at which more skills fit'].each { |sentence| assert_includes skill, sentence }
    assert_equal 1, skill.scan('always call `kairomone_profession status`').length
    description = TOOLS::Skill.new(nil).description
    assert_match(/unasked: true/, description)
    refute_match(/at most eight/, skill + description)
    assert_equal 'boolean', TOOLS::Skill.new(nil).input_schema.dig(:properties, :unasked, :type)
  end

  def test_the_page_has_a_sentence_for_each_refusal_the_code_writes
    store = create
    one_cycle(store, 'moss')
    accept(store, source(store, 'moss'), 'A')
    used = assert_raises(Kairomone::Error) { propose(store, source(store, 'moss'), 'B', unasked: true) }.message
    accept(store, source(store, 'moss'), 'B')
    full = assert_raises(Kairomone::Error) { propose(store, source(store, 'moss', layer: 'L2'), 'C', unasked: true) }.message
    cap = assert_raises(Kairomone::Error) { accept(store, source(store, 'moss'), 'C') }.message
    rows = [cap, used, full].map { |text| plain.find { |row| %w[text tool].include?(row[1]) && Regexp.new(row[2]).match?(text) }&.first }
    assert_equal %w[S1 S2 S2], rows
  end
end
