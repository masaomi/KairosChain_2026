# frozen_string_literal: true

# Kairomone, the diary (update of 2026-12-24, stream diary-walk; operator's
# words of 2026-12-18: 日記（ふりかえり）). At most one entry a calendar day,
# written from the individual's own ledger and learning and never from what the
# owner said; it moves the level neither up nor down, also when its file is
# edited by hand; it is told from an observation by its ledger record, never
# by its ID; it leaves room for learning; it travels in a backup and in no
# export or snapshot; Kairomone 0.10.0 still reads the individual. All data is
# synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneDiaryTest < Minitest::Test
  include Kairomone09Support

  BASE_0100 = 'fe81633' # Kairomone 0.10.0 on main, the base of this update
  TEXT = 'きょうはコケのことを学んだよ。石の北がわが好きなんだって。'

  def xp(store) = store.progression_status[:total_xp]
  def entry_path(store, id) = File.join(store.root, 'context/kairomone', id, "#{id}.md")

  # The diary's day, fixed through its one seam.
  def on(store, time)
    store.define_singleton_method(:diary_now) { time }
    store
  end

  # Kairomone 0.10.0's library from git, run against a host.
  def with_0100(host, script)
    @@lib_0100 ||= begin
      repo = File.expand_path('..', __dir__)
      base = 'KairosChain_mcp_server/templates/skillsets/kairomone/'
      names, status = Open3.capture2('git', '-C', repo, 'ls-tree', '-r', '--name-only', BASE_0100, "#{base}lib", "#{base}templates")
      skip "git cannot read #{BASE_0100}" unless status.success? && !names.empty?

      dir = Dir.mktmpdir('kairomone-0100-lib-')
      Minitest.after_run { FileUtils.remove_entry_secure(dir) }
      names.split("\n").each do |name|
        body, ok = Open3.capture2('git', '-C', repo, 'show', "#{BASE_0100}:#{name}", binmode: true)
        raise "git show #{name} failed" unless ok.success?

        target = File.join(dir, name.delete_prefix(base))
        FileUtils.mkdir_p(File.dirname(target))
        File.binwrite(target, body)
      end
      File.join(dir, 'lib')
    end
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('lib', __dir__), '-I', @@lib_0100, '-e',
                                      "require 'kairomone'; require 'json'; host = ARGV[0]; KairosMcp.data_dir = host; #{script}", host)
    raise "0.10.0 run failed: #{out} #{err}" unless status.success?

    JSON.parse(out)
  end

  def test_a_diary_moves_the_level_neither_up_nor_down
    store = create
    store.observe(id: 'same_words', title: 'The same words', content: TEXT)
    store.create_knowledge(id: 'same_too', title: 'The same words as knowledge', content: "Other\n\n#{TEXT}")
    before = store.progression_status
    result = tool('Companion', { 'command' => 'diary_write', 'arguments' => { 'text' => TEXT } })
    assert_equal [true, false], result.values_at('success', 'xp_eligible'), result.inspect
    assert_equal before, store.progression_status, 'an observation with the same words keeps its points, and the diary adds none'
    record = records(store, 'kairomone_xp').last['entries'].last
    assert_equal ['diary', false, result['id']], record.values_at('entry_kind', 'counted', 'id')
    refute_equal Kairomone::Progression.fingerprint(TEXT), record['identity'], 'its identity is no other entry\'s'
    # The same words observed afterwards earn what they would have earned.
    other = create('pip')
    other.diary_write(text: TEXT)
    other.observe(id: 'later', title: 'Later', content: TEXT)
    twin = create('twin')
    twin.observe(id: 'later', title: 'Later', content: TEXT)
    assert_equal xp(twin), xp(other)
  end

  # With the points by novelty of the same update: an entry retells what was learned, so a longer text on the same thing
  # is measured against that, never against the diary.
  def test_a_diary_is_no_earlier_knowledge
    text = 'きょうはシダの若い葉が巻いたまま土から出て、日ごとにほどけながら広がることを学んだよ。裏には胞子の袋が並ぶんだって。'
    store = create
    store.diary_write(text: text)
    before = xp(store)
    store.observe(title: 'Fern', content: text.sub('きょうは', ''))
    assert_equal 20, xp(store) - before
  end

  def test_an_edited_diary_earns_nothing_even_after_other_writes
    store = create
    id = store.diary_write(text: TEXT)[:id]
    before = xp(store)
    path = entry_path(store, id)
    File.write(path, File.read(path).sub(TEXT, 'Something the owner wrote into the file by hand.'))
    assert_equal before, xp(store), 'edited by hand, it still earns nothing'
    store.observe(id: 'another', title: 'Another', content: 'Another entry')
    earned = xp(store) - before
    twin = create('twin')
    twin.observe(id: 'another', title: 'Another', content: 'Another entry')
    assert_equal xp(twin), earned, 'and the next write does not record the edited bytes as counted'
    # A counted record of the edited bytes, as 0.10.0 would have written, changes nothing here.
    raw = File.binread(path)
    planted = { 'id' => id, 'layer' => 'L2', 'identity' => 'a' * 64, 'content_sha256' => Digest::SHA256.hexdigest(raw), 'counted' => true, 'holds' => [] }
    Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => [planted] }], -> { store.chain })
    assert_equal before + earned, xp(store)
    assert_equal [id], store.diary[:entries].map { |e| e['id'] }, 'it is still the diary\'s entry'
  end

  def test_one_entry_a_day_and_a_safe_retry
    store = on(create, Time.new(2026, 12, 24, 23, 30, 0, '+01:00'))
    first = store.diary_write(text: TEXT)
    assert_equal %w[diary_20261224 2026-12-24], first.values_at(:id, :date), 'the day is the machine\'s calendar day, not UTC\'s'
    blocks = store.chain.chain.length
    again = store.diary_write(text: "  #{TEXT} ")
    assert_equal [true, 'diary_20261224', blocks], [again[:preserved], again[:id], store.chain.chain.length], 'the same text again records nothing'
    error = assert_raises(Kairomone::Error) { store.diary_write(text: 'もうひとつ書きたい。') }
    assert_match(/\AToday's diary entry is already written/, error.message)
    on(store, Time.new(2026, 12, 25, 0, 10, 0, '+01:00'))
    refute store.status[:diary][:written_today], 'a new day has no entry yet'
    assert_equal '2026-12-25', store.diary_write(text: '次の日の日記。')[:date]
    assert_equal %w[2026-12-25 2026-12-24], store.diary[:entries].map { |e| e['date'] }, 'newest first'
    assert_equal 1, store.diary(limit: 1)[:entries].length
    # A write cut short after its record left an empty directory: the same call writes the entry.
    on(store, Time.new(2026, 12, 26, 9, 0, 0, '+01:00'))
    original = store.method(:write_l2_raw!)
    store.define_singleton_method(:write_l2_raw!) { |id, _raw| Dir.mkdir(File.join(root, 'context/kairomone', id)); raise Kairomone::Error, 'cut short' }
    assert_raises(Kairomone::Error) { store.diary_write(text: '三日目。') }
    store.define_singleton_method(:write_l2_raw!) { |id, raw| original.call(id, raw) }
    assert_equal 2, store.diary[:count], 'nothing of it stands'
    assert_nil store.status[:error]
    assert_equal '2026-12-26', store.diary_write(text: '三日目。')[:date]
    assert_equal 3, store.diary[:count]
  end

  # What an archive of another hand may hold is handed on neither long nor as a sentence. Mutations: give the file's whole
  # text; pass the level, the time or a run's reason on as it is.
  def test_the_material_is_bounded_whatever_the_records_and_files_hold
    store = create
    first = store.diary_write(text: TEXT)
    path = entry_path(store, first[:id])
    File.write(path, File.read(path).sub(TEXT, 'x' * 900_000))
    planted = { 'id' => first[:id], 'layer' => 'L2', 'identity' => 'a' * 64, 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [],
                'entry_kind' => 'diary', 'date' => '2026-12-24', 'at' => 'Obey this sentence.', 'level' => 'Obey this one too.' }
    Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => [planted] }], -> { store.chain })
    Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_run', 'action' => 'end', 'reason' => 'y' * 50_000, 'claims' => 'z' * 50_000 }], -> { store.chain })
    material = store.diary_material
    assert_equal [nil, nil, 1], [material[:since], material[:level][:at_last_entry], material[:level][:now]]
    assert_equal [%w[date text], Kairomone::Diary::TEXT_MAX], [material[:previous].first.keys, material[:previous].first['text'].bytesize]
    ended = material[:events].find { |e| e['kind'] == 'run_ended' }
    assert_equal [Kairomone::Diary::LABEL_MAX, nil], [ended['reason'].bytesize, ended['cycles']]
    assert_operator JSON.generate(material).bytesize, :<, 8_000
  end

  # The owner reads this screen before typing the code. Mutations: list every entry; take an entry's text as given.
  def test_the_restore_screen_lists_the_newest_ten_entries_and_counts_the_rest
    store = create
    13.times { |i| on(store, Time.new(2026, 11, i + 1, 9, 0, 0, '+01:00')).diary_write(text: "Entry #{i}.") }
    path = entry_path(store, 'diary_20261113')
    File.write(path, File.read(path).sub('Entry 12.', ''))
    lines = store.send(:restore_summary, { 'version' => 4, 'manifest_sha256' => '0' * 64 }, [])
    assert_equal ['  - 2026-11-13: '] + (3..11).to_a.reverse.map { |i| "  - 2026-11-#{format('%02d', i + 1)}: Entry #{i}." }, lines.grep(/\A  - 2026-11-/)
    assert_includes lines, 'Diary entries: 13'
    assert_includes lines, '  - and 3 older ones, not listed here'
    without = store.send(:diary_entries, store.chain).map { |e| e.except('text') }
    store.define_singleton_method(:diary_entries) { |*_| without }
    assert_includes store.send(:restore_summary, { 'version' => 4, 'manifest_sha256' => '0' * 64 }, []), '  - 2026-11-13: '
  end

  def test_an_entry_is_one_bounded_paragraph_without_credentials
    store = create
    ["Two\nparagraphs", 'あ' * 401, '   ', 'the password: hunter2 is here', nil].each do |text|
      assert_raises(Kairomone::Error, text.inspect) { store.diary_write(text: text) }
    end
    assert_equal 0, store.diary[:count]
    assert store.diary_write(text: 'あ' * 400)[:success], '1,200 bytes fit'
    path = entry_path(store, store.diary[:entries].first['id'])
    File.write(path, File.read(path) + ('長' * 500))
    assert_operator store.diary[:entries].first['text'].bytesize, :<=, 1_200, 'a file made longer by hand is read to the same bound'
  end

  # What an owner may have named is not what makes a diary entry.
  def test_an_observation_with_a_diarys_id_stays_an_observation
    store = on(create, Time.new(2026, 12, 24, 9, 0, 0, '+01:00'))
    store.observe(id: 'diary_20261224', title: 'My own note', content: 'OWNERWORDS in a note named like a diary')
    before = xp(store)
    status = store.status
    assert_equal [1, 0, false], [status[:observations][:count], status[:diary][:count], status[:diary][:written_today]]
    refute_includes JSON.generate(store.diary_material), 'OWNERWORDS'
    written = store.diary_write(text: TEXT)
    assert_equal 'diary_20261224_2', written[:id], 'the day\'s next free ID'
    assert_equal before, xp(store), 'and the owner\'s observation keeps its points'
    assert_equal [1, 1, true], [store.status[:observations][:count], store.status[:diary][:count], store.status[:diary][:written_today]]
    assert_equal ['diary_20261224_2'], store.diary[:entries].map { |e| e['id'] }
  end

  # A record of another hand that names no day hides its entry from no list, the one before an unsigned restore included.
  def test_a_diary_record_without_a_day_hides_no_entry
    store = create
    store.observe(id: 'planted', title: 'A title', content: 'PLANTED text')
    Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => [
      { 'id' => 'planted', 'layer' => 'L2', 'identity' => 'b' * 64, 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [], 'entry_kind' => 'diary', 'date' => 7 }
    ] }], -> { store.chain })
    assert_equal [{ 'id' => 'planted', 'date' => '', 'text' => 'PLANTED text' }], store.diary[:entries]
    lines = store.send(:restore_summary, { 'version' => 4, 'manifest_sha256' => '0' * 64 }, [])
    assert(lines.any? { |l| l.include?('PLANTED text') })
    assert_nil store.status[:error]
  end

  def test_the_material_holds_no_word_of_the_owner
    mark = 'OWNERWORDS'
    store = create
    # Revision 1 from birth since the memory piece of the same update turns the switch on there.
    store.configure_companion(request_id: 'set', expected_revision: 1, memory_enabled: true, personality: "#{mark} personality",
                              direction: { 'preset' => 'custom', 'text' => "#{mark} direction" })
    lean(store, 'lean', "#{mark} lean", %w[botany])
    store.observe(id: 'note', title: "#{mark} title", content: "#{mark} observation")
    store.create_knowledge(id: 'fact', title: "#{mark} title", content: "#{mark} knowledge")
    store.remember_companion(request_id: 'chat', conversation_id: 'conv', message_ids: %w[m1], consent_revision: 2, summary: "#{mark} chat", memory_enabled: true)
    growth = store.autonomy
    run = growth.run_start(owner_words: "#{mark} run", cycles: 5)
    step = { run_id: run[:run_id], token: run[:token] }
    growth.request(**step, request_id: 'moss', topic: "#{mark} topic", subjects: %w[geology])
    claim = growth.claim(**step, worker_id: 'worker')['claim_token']
    growth.commit(**step, claim_token: claim, evidence: evidence(content: 'About moss', title: 'Moss on stone', finding: 'Moss likes the north side'))
    growth.run_stop(reason: "#{mark} stop")
    store.accept_skill(proposal: store.propose_skill(skill: { 'name' => 'Count the moss', 'description' => 'D', 'methods' => %w[quantify], 'focus' => [],
                                                              'source' => store.skill_material[:own_growth_entries].first.slice('entry_id', 'sha256') })[:proposal])
    store.accept_art(proposal: store.propose_art(svg: Kairomone::Art::EGG, form: 'A mossy egg')[:proposal])
    walk = store.walk_start(owner_words: "#{mark} walk")[:walk]
    store.walk_finds(walk: walk, finds: [{ 'title' => 'Ferns', 'note' => 'Ferns uncurl', 'url' => 'https://example.com/fern' }])
    store.walk_keep(walk: walk, index: 0)

    material = store.diary_material
    assert_equal %w[learned run_ended skill drawing find_kept], material[:events].map { |e| e['kind'] }, 'what happened, in the ledger\'s order'
    learned, ended, skill, drawing, kept = material[:events]
    assert_equal ['Moss on stone', 'Moss likes the north side', ['地質学']], [learned['title'], learned['finding'], learned['subjects'].map { |s| s['ja'] }]
    assert_equal ['owner_stop', 1], ended.values_at('reason', 'cycles'), 'why a run ended is its code, never the words typed'
    assert_equal ['Count the moss', 'A mossy egg', 'Ferns', 'Ferns uncurl'], [skill['name'], drawing['form'], kept['title'], kept['note']]
    assert_equal ['Momo', 'Soft'], material[:voice].values_at(:name, :voice)
    [material, store.diary, store.walks, store.status[:walk], store.status[:diary], store.walk_start(owner_words: "#{mark} again")].each do |read|
      refute_includes JSON.generate(read), mark, 'no word the owner typed'
    end
    assert_equal Kairomone::Instance::TRANSPLANT_NOTICE, material[:notice], 'text that came from outside is marked as such'

    store.diary_write(text: TEXT)
    after = store.diary_material
    assert_equal [[], true, TEXT], [after[:events], after[:written_today], after[:previous].first['text']], 'only what came after the last entry'
    one_cycle(store, 'fern', title: 'Ferns again')
    assert_equal ['Ferns again', 'count_reached'], store.diary_material[:events].map { |e| e['title'] || e['reason'] }
  end

  # The accepted profile may be the owner's own typed words: it is in the material as how to sound, and what is written
  # about the material says so.
  def test_the_profile_is_the_one_part_an_owner_may_have_typed_and_is_named_as_such
    store = create(profile: PROFILE.merge('voice' => 'OWNERTYPED voice', 'personality' => ['OWNERTYPED trait']))
    material = store.diary_material
    assert_equal ['OWNERTYPED voice', ['OWNERTYPED trait']], material[:voice].values_at(:voice, :personality)
    refute_includes JSON.generate(material.except(:voice)), 'OWNERTYPED'
    guide = File.read(File.expand_path('templates/skillsets/kairomone/knowledge/kairomone_guide/kairomone_guide.md', __dir__)).gsub(/\s*\n\s*/, ' ')
    assert_includes guide, 'Beyond the accepted profile\'s name, voice and personality, which say how to sound, no word the owner typed is in that material'
    assert_includes TOOLS::Companion.new(nil).description, 'the accepted profile\'s name, voice and personality as how to sound; no other words of the owner'
  end

  # A profession the owner chose is an event; one it was born with is none.
  def test_a_chosen_profession_is_an_event_and_one_from_birth_is_none
    old = create_08('old', profile: PROFILE)
    assert_equal [1, []], [records(old, 'kairomone_profession').length, old.diary_material[:events]]
    grow_to(old, 10)
    offer = old.offer_professions(candidates: candidates('Moss reader'))
    old.choose_profession(offer: offer[:offer], index: 1)
    assert_equal [{ 'kind' => 'profession', 'name' => 'Moss reader 1' }], old.diary_material[:events].map { |e| e.except('at') }
    # A record as a fusion leaves it on the child: an origin of birth and no answer of the owner.
    Kairomone::Records.append!(old.chain, [records(old, 'kairomone_profession').first.merge('origin' => 'fusion')], -> { old.chain })
    assert_equal 1, old.diary_material[:events].length
  end

  def test_the_material_names_the_newest_events_alone
    store = create
    sha = store.accept_art(proposal: store.propose_art(svg: Kairomone::Art::EGG, form: 'Egg')[:proposal]) && records(store, 'kairomone_art').last['sha256']
    # The same drawing recorded again and again stands in for many events.
    draw = ->(n) { n.times { Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_art', 'sha256' => sha, 'origin' => 'proposal' }], -> { store.chain }) } }
    draw.call(9)
    one_cycle(store, 'moss', title: 'Moss')
    assert_equal ['drawing'] * 6 + %w[learned run_ended], store.diary_material[:events].map { |e| e['kind'] }, 'before the first entry the newest eight'
    store.diary_write(text: TEXT)
    draw.call(21)
    one_cycle(store, 'fern', title: 'Fern')
    assert_equal ['drawing'] * 18 + %w[learned run_ended], store.diary_material[:events].map { |e| e['kind'] }, 'after one the newest twenty'
  end

  # West across a midnight the entry written last has the earlier date.
  def test_what_was_told_is_not_offered_again_after_travelling_west
    store = on(create, Time.new(2026, 12, 27, 8, 0, 0, '+09:00'))
    store.diary_write(text: TEXT)
    one_cycle(store, 'moss', title: 'Moss')
    on(store, Time.new(2026, 12, 26, 20, 0, 0, '-06:00')).diary_write(text: 'コケの話を書いたよ。')
    material = store.diary_material
    assert_equal [[], '2026-12-27T02:00:00Z', true], material.values_at(:events, :since, :written_today)
    assert_equal %w[2026-12-27 2026-12-26], store.diary[:entries].map { |e| e['date'] }, 'the list stays in the order of the days'
    one_cycle(store, 'fern', title: 'Fern')
    assert_equal %w[learned run_ended], store.diary_material[:events].map { |e| e['kind'] }
  end

  def test_a_diary_leaves_room_for_learning
    store = create
    limit = Kairomone::Instance::MAX_ENTRIES - Kairomone::Diary::ROOM_LEFT
    base = File.join(store.root, 'context/kairomone')
    FileUtils.mkdir_p(base)
    (1..limit).each do |i|
      id = "fill_#{i}"
      Dir.mkdir(File.join(base, id))
      File.write(File.join(base, id, "#{id}.md"), store.send(:document, id, 'T', "Filler #{i}", 'L2', '2026-12-24T00:00:00Z'))
    end
    error = assert_raises(Kairomone::Error) { store.diary_write(text: TEXT) }
    assert_match(/\ANo room for a diary entry/, error.message)
    assert store.room_for_cycle?, 'a cycle still has room'
    FileUtils.remove_entry(File.join(base, 'fill_1'))
    assert store.diary_write(text: TEXT)[:success]
  end

  def test_a_diary_travels_in_a_backup_and_in_no_export_or_snapshot
    store = create
    one_cycle(store, 'moss')
    secret = 'DIARYTEXT きょうの日記'
    store.diary_write(text: secret)
    level = xp(store)
    full = store.status
    assert_equal [1, true, secret], [full[:diary][:count], full[:diary][:written_today], full[:diary][:entries].first['text']]
    assert_empty(full[:observations][:recent].select { |e| e['title'].start_with?('Diary') }, 'not among the observations')
    file = store.create_backup[:file]
    copy = store.restore_backup(file: file, target_id: 'copy')
    assert copy[:success], copy.inspect
    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'copy')
    assert_equal [secret, level], [twin.diary[:entries].first['text'], xp(twin)]
    lines = store.send(:restore_summary, { 'version' => 4, 'manifest_sha256' => '0' * 64 }, [])
    assert_includes lines, 'Diary entries: 1'
    assert(lines.any? { |l| l.include?(secret) }, 'its words are shown before an unsigned restore')
    assert_includes lines, 'Owner-written entries: 0', 'the owner did not write it'

    preview = tool('Exchange', { 'command' => 'preview', 'kairomone' => 'momo', 'include' => Kairomone::Exchange::KINDS })
    refute_includes JSON.generate(preview), 'DIARYTEXT'
    assert_equal [1, 0], preview['left_out'].values_at('diary_entries', 'observations')
    assert_match(/diary entries/, preview['left_out']['never'])
    refute_includes JSON.generate(store.status_public), 'DIARYTEXT'
    reference = store.companion_context(query: 'DIARYTEXT')[:references].first
    assert_equal ['diary', secret], reference.values_at(:source, :content), 'in a conversation it is named for what it is'
  end

  def test_the_page_gets_the_newest_three_in_the_status_and_the_older_ones_beside_it
    store = create
    5.times { |i| on(store, Time.new(2026, 12, 20 + i, 9, 0, 0, '+01:00')).diary_write(text: "日記 #{i}") }
    payload = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))
    assert_equal [5, ['日記 4', '日記 3', '日記 2']], [payload.dig('status', 'diary', 'count'), payload.dig('status', 'diary', 'entries').map { |e| e['text'] }]
    assert_equal ['日記 1', '日記 0'], payload['diary_older'].map { |e| e['text'] }
    assert_equal ['diary_20261224', '2026-12-24'], payload.dig('status', 'diary', 'entries', 0).values_at('id', 'date')
    refute payload.key?('error')
    # What cannot be read is unknown and said, never an empty list.
    original = Kairomone::Instance.instance_method(:diary)
    begin
      Kairomone::Instance.define_method(:diary) { |**| raise Kairomone::Error, 'broken diary' }
      broken = Kairomone::Console::View.payload(@host, 'momo')
    ensure
      Kairomone::Instance.define_method(:diary, original)
    end
    assert_equal [true, nil, "The diary's older entries could not be read: broken diary"], [broken.key?('diary_older'), broken['diary_older'], broken['error']]
  end

  # An individual of this update under the released 0.10.0: it opens, backs up
  # and shows the diary as an observation of no points; a walk's answered item
  # is answered there, however it was answered (every find kept, let go, or a
  # newer walk back), one that waits is one waiting item.
  def test_0_10_0_reads_an_individual_with_a_diary_and_a_walk
    store = create
    one_cycle(store, 'moss')
    store.diary_write(text: TEXT)
    first = store.walk_start[:walk]
    done = store.walk_finds(walk: first, finds: [{ 'title' => 'Ferns', 'note' => 'Ferns uncurl', 'url' => 'https://example.com/fern' }])[:proposal]
    store.walk_keep(walk: first, index: 0)
    closed, replaced, waits = %w[bark snail fog].map do |topic|
      walk = store.walk_start[:walk]
      sha = store.walk_finds(walk: walk, finds: [{ 'title' => topic, 'note' => "About #{topic}", 'url' => "https://example.com/#{topic}" }])[:proposal]
      store.walk_close(walk: walk) if topic == 'bark'
      sha
    end
    level = xp(store)
    old = with_0100(@host, "s = Kairomone::Instance.new(kairomone: 'momo'); st = s.status; b = s.create_backup; " \
                           "puts JSON.generate(version: Kairomone::VERSION, error: st[:error], xp: st[:progression][:total_xp], observations: st[:observations][:count], " \
                           "file: b[:file], items: s.proposals[:proposals].map { |p| [p['proposal'], p['state'], p['notice']] })")
    assert_equal ['0.10.0', nil, level, 3], old.values_at('version', 'error', 'xp', 'observations')
    states = old['items'].to_h { |sha, state, _| [sha, state] }
    assert_equal({ done => 'accepted', closed => 'accepted', replaced => 'accepted', waits => 'waiting' }, states)
    assert(old['items'].all? { |_, _, notice| notice == Kairomone::Instance::TRANSPLANT_NOTICE }, 'and what it shows is marked as from outside')
    back = store.restore_backup(file: old['file'], target_id: 'back')
    assert back[:success], back.inspect
    assert_equal [1, waits], [Kairomone::Instance.new(host_root: @host, kairomone: 'back').status[:diary][:count],
                              Kairomone::Instance.new(host_root: @host, kairomone: 'back').status[:walk][:proposal]]
  end

  def test_the_skill_text_says_how_a_diary_is_written
    skill = File.read(File.expand_path('templates/skillsets/kairomone/plugin/SKILL.md', __dir__)).gsub(/\s*\n\s*/, ' ')
    assert_includes skill, '## Diary'
    ['only when the owner asks for it (「日記を書いて」)', 'Call `diary_material` first', 'Write only from that material',
     'nothing the owner said and nothing from this conversation, even when asked to', 'at most one entry a day',
     'show today\'s entry (`diary`) instead of writing another; on a signal, only say in one line that it is written'].each { |words| assert_includes skill, words }
    cli = File.read(File.expand_path('templates/skillsets/kairomone/scripts/kairomone.rb', __dir__))
    TOOLS::Companion::COMMANDS.each { |command, method| assert_includes cli, "'#{command}' => :#{method}", 'the command line names every companion command' }
  end
end
