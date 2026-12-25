# frozen_string_literal: true

# Kairomone, the diary (update of 2026-12-24, stream diary-walk; operator's
# words of 2026-12-18: 日記（ふりかえり）). At most one entry a calendar day,
# written from the individual's own ledger and learning and never from what the
# owner said; it moves the level neither up nor down, also when its file is
# edited by hand; it is told from an observation by its ledger record, never
# by its ID; it leaves room for learning; it travels in a backup and in no
# export or snapshot; Kairomone 0.10.0 still reads the individual. All data is
# synthetic and confined to temporary hosts.
#
# The week's reflection (addition of the same day, W1 to W4 of its note): one
# for an ISO week, a diary entry marked with its week and never the entry of a
# day; written in its own week, where the plan has one and the week has two
# daily entries or more; due by itself as the week ends; its material bounded.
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

  WEEK_TEXT = '今週はコケとシダのことを学んで、石の北がわを見に行ったよ。'
  PLAN_ROW = Kairomone::Plan::ENV_NAME

  # The column in use is the process's own word: a runner's environment decides no case here.
  def setup
    super
    @row = ENV.delete(PLAN_ROW)
  end

  def teardown
    @row ? ENV[PLAN_ROW] = @row : ENV.delete(PLAN_ROW)
    super
  end

  # The diary's day, fixed through its one seam.
  def on(store, time)
    store.define_singleton_method(:diary_now) { time }
    store
  end

  # The block runs in the column that has no week's reflection.
  def free_column
    ENV[PLAN_ROW] = 'free'
    yield
  ensure
    ENV.delete(PLAN_ROW)
  end

  # A time on this machine's calendar, one hour east of Greenwich unless said otherwise.
  def at(year, month, day, hour = 9, minute = 0, zone: '+01:00') = Time.new(year, month, day, hour, minute, 0, zone)

  # One daily entry on each of these days; the diary's clock stays at the last.
  def days(store, *times) = times.each { |time| on(store, time).diary_write(text: day_text(time)) }
  def day_text(time) = "#{time.month}月#{time.day}日の日記。"

  # What the block records is stamped as of this time: a ledger's block takes the machine's clock.
  def stamped(time)
    original = Time.method(:now)
    Time.define_singleton_method(:now) { time.dup } # the chain reads Time.now.utc, which turns its receiver
    yield
  ensure
    Time.define_singleton_method(:now, original)
  end

  # The diary's clock for every Kairomone the block builds: a tool call builds its own.
  def everywhere_on(time)
    original = Kairomone::Instance.instance_method(:diary_now)
    Kairomone::Instance.define_method(:diary_now) { time }
    yield
  ensure
    Kairomone::Instance.define_method(:diary_now, original)
    Kairomone::Instance.send(:private, :diary_now)
  end

  def week_of(store) = store.diary_material(span: 'week')
  def reflect(store, week, text = WEEK_TEXT) = store.diary_write(text: text, span: 'week', week: week)
  def refusal(&block) = assert_raises(Kairomone::Error, &block).message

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
    # Moved with the week's reflection: every entry handed out says its span, and one whose record says none is a day's.
    assert_equal [{ 'id' => 'planted', 'date' => '', 'span' => 'day', 'text' => 'PLANTED text' }], store.diary[:entries]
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

  # -- The week's reflection ---------------------------------------------------

  # W1, W2. Mutations: leave the mark off the record; date the record by the week's first day; hand an entry out without
  # its span.
  def test_a_weeks_reflection_is_a_diary_entry_marked_with_its_week
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 23))
    material = week_of(on(store, at(2026, 12, 26, 21)))
    assert_equal ['week', '2026-W52', '2026-12-26', false, true], material.values_at(:span, :week, :date, :written, :due), 'the Saturday of the week that began on Monday the 21st'
    assert_equal [{ 'date' => '2026-12-21', 'text' => '12月21日の日記。' }, { 'date' => '2026-12-23', 'text' => '12月23日の日記。' }], material[:entries], 'the week\'s daily entries, oldest first'
    assert_equal [1, 1, 'Momo'], [material[:level][:now], material[:level][:at_first_entry], material[:voice][:name]]
    assert_includes material[:note], 'diary_write (span "week", week "2026-W52")'
    before = store.progression_status
    result = reflect(store, material[:week])
    assert_equal [true, 'diary_week_2026w52', '2026-12-26', 'week', '2026-W52', false], result.values_at(:success, :id, :date, :span, :week, :xp_eligible)
    assert_equal before, store.progression_status, 'it earns nothing'
    record = records(store, 'kairomone_xp').last['entries'].last
    assert_equal ['diary', false, 'week', '2026-W52', '2026-12-26'], record.values_at('entry_kind', 'counted', 'span', 'week', 'date'), 'a diary record with the mark, dated the day it was written'
    listed = store.diary[:entries]
    assert_equal({ 'id' => 'diary_week_2026w52', 'date' => '2026-12-26', 'span' => 'week', 'week' => '2026-W52', 'text' => WEEK_TEXT }, listed.first)
    assert_equal [[%w[id date span text]], %w[day]], [listed.drop(1).map(&:keys).uniq, listed.drop(1).map { |e| e['span'] }.uniq], 'a day\'s entry says so and names no week'
    status = store.status
    assert_equal [3, 0, nil], [status[:diary][:count], status[:observations][:count], status[:error]], 'counted with the diary, never among the observations'
    after = week_of(store)
    assert_equal [true, false], after.values_at(:written, :due)
    assert_match(/\AThis week's reflection is written/, after[:note])
    # Added in the second fix pass of 2026-12-24 (N2): the reflection is no daily entry of its week. The readers of
    # today's entry, of the last entry and of the two before were held to that, and the reader of the week's own
    # entries was not. Mutation: read the week's entries from every diary entry.
    assert_equal %w[2026-12-21 2026-12-23], after[:entries].map { |e| e['date'] }, 'the week\'s material lists days\' entries only'
    assert_equal 'Diary, week 2026-W52', store.context_manager.get_context('kairomone', 'diary_week_2026w52').description
  end

  # W3. Mutations: let a second one through; let one through with one daily entry; write for a week that is over, or
  # compare the week named with the clock's by its year alone; take any text as a week's name, or one that a line end
  # closes; answer the same text again as a second one; call a week that has not begun over.
  def test_one_reflection_a_week_in_its_own_week_with_two_daily_entries
    store = create
    days(store, at(2026, 12, 21))
    on(store, at(2026, 12, 22))
    assert_equal 'This week has fewer than two diary entries; a week\'s reflection needs two or more', refusal { reflect(store, '2026-W52') }
    assert_match(/\AThis week has fewer than two diary entries/, week_of(store)[:note])
    days(store, at(2026, 12, 22))
    first = reflect(store, '2026-W52')
    blocks = store.chain.chain.length
    again = reflect(store, '2026-W52', "  #{WEEK_TEXT} ")
    assert_equal [true, first[:id], 'week', '2026-W52', blocks], [*again.values_at(:preserved, :id, :span, :week), store.chain.chain.length], 'the same text again records nothing'
    assert_equal 'This week\'s reflection is already written; a Kairomone writes one a week', refusal { reflect(store, '2026-W52', 'もうひとつ書きたい。') }
    # Five minutes into the next week: each call reads the clock at its own moment.
    on(store, at(2026, 12, 28, 0, 5))
    assert_equal [true, first[:id], '2026-12-22'], reflect(store, '2026-W52').values_at(:preserved, :id, :date), 'a retry that comes back after midnight is still a retry'
    assert_equal 'That week is over; a week\'s reflection is written in its own week', refusal { reflect(store, '2026-W52', 'もうひとつ書きたい。') }
    assert_equal 'That week has not begun; a week\'s reflection is written in its own week', refusal { reflect(store, '2027-W10') }
    assert_equal [3, blocks], [store.diary[:count], store.chain.chain.length], 'no refusal wrote anything'
    [nil, 52, 'W52', '2026-52', '2026-W00', '2026-W54', '2026-w52', "2026-W52\n", '02026-W52', ''].each do |name|
      assert_match(/\Aweek must be the week diary_material named/, refusal { reflect(store, name) }, name.inspect)
    end
    assert_match(/\Aspan must be "day" or "week"/, refusal { store.diary_write(text: WEEK_TEXT, span: 'month') })
    assert_match(/\Aspan must be "day" or "week"/, refusal { store.diary_material(span: nil) })
    # Moved in the fix pass after the reviews (W-b): the refusal is worded with "must be", which the owner's page reads
    # as a value the tool was given wrongly. As "week is given only with ..." it read there as the page's catch-all.
    assert_equal 'week must be given only with span "week"', refusal { store.diary_write(text: WEEK_TEXT, week: '2026-W53') }
    assert_equal 3, store.diary[:count]
  end

  # Only a week that exists in its ISO year is a week's name: 2026 has a week 53 (2027-01-01 lies in it), 2027 and 2025
  # end with their week 52. Mutation: take every name of the shape, as the pattern alone does.
  def test_a_week_53_is_a_weeks_name_only_in_a_year_that_has_one
    assert_equal ['2026-W53', '2020-W53', '2027-W52', nil, nil], %w[2026-W53 2020-W53 2027-W52 2027-W53 2025-W53].map { |name| Kairomone::Diary.week_named(name) }
    store = on(create, at(2027, 12, 30))
    %w[2027-W53 2025-W53].each { |name| assert_match(/\Aweek must be the week diary_material named/, refusal { reflect(store, name) }, name) }
    # A record of another hand under such a name is a reflection of no week, as under any other text.
    %w[2027-W53 2026-W53].each_with_index do |name, i|
      store.observe(id: "planted_#{i}", title: 'A title', content: "planted #{i}")
      entry = { 'id' => "planted_#{i}", 'layer' => 'L2', 'identity' => Digest::SHA256.hexdigest(name), 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [],
                'entry_kind' => 'diary', 'date' => '2027-12-30', 'span' => 'week', 'week' => name }
      Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => [entry] }], -> { store.chain })
    end
    assert_equal [['planted_1', 'week', '2026-W53'], ['planted_0', 'week', '']], store.diary[:entries].map { |e| e.values_at('id', 'span', 'week') }
    assert_nil store.status[:error]
  end

  # Known and accepted (K4 of the fix pass): a reflection stands by its file. A write that was cut between its record and
  # its file is finished by the same call inside its week. After that week the same call is refused as over, and the
  # week then has no reflection. Pinned so that a change to either half is made on purpose. Mutation: take a write for
  # a week that is over when no reflection stands for it.
  def test_a_reflection_cut_between_its_record_and_its_file_is_finished_only_inside_its_week
    cut = lambda do |store|
      original = store.method(:write_l2_raw!)
      store.define_singleton_method(:write_l2_raw!) { |id, _raw| Dir.mkdir(File.join(root, 'context/kairomone', id)); raise Kairomone::Error, 'cut short' }
      assert_raises(Kairomone::Error) { reflect(store, '2026-W52') }
      store.define_singleton_method(:write_l2_raw!) { |id, raw| original.call(id, raw) }
      assert_equal [%w[diary week 2026-W52], 2, nil], [records(store, 'kairomone_xp').last['entries'].last.values_at('entry_kind', 'span', 'week'), store.diary[:count], store.status[:error]],
                   'its record is on the ledger, and no reflection stands'
    end
    inside = create
    days(inside, at(2026, 12, 21), at(2026, 12, 22))
    cut.call(on(inside, at(2026, 12, 26)))
    assert_equal [true, nil, 'diary_week_2026w52', '2026-W52'], reflect(on(inside, at(2026, 12, 26, 9, 5)), '2026-W52').values_at(:success, :preserved, :id, :week), 'the same call five minutes later'
    assert_equal [3, true], [inside.diary[:count], week_of(inside)[:written]]
    late = create('pip')
    days(late, at(2026, 12, 21), at(2026, 12, 22))
    cut.call(on(late, at(2026, 12, 27, 23, 59)))
    assert_equal 'That week is over; a week\'s reflection is written in its own week', refusal { reflect(on(late, at(2026, 12, 28, 0, 1)), '2026-W52') }, 'the same call two minutes later'
    assert_equal [2, []], [late.diary[:count], late.diary[:entries].select { |e| e['span'] == 'week' }], 'that week has no reflection'
  end

  # W2: every reader that means the entry of a day. Mutations: take any diary entry of today's date as today's; give the
  # newest two entries, whatever their span, as the previous ones.
  def test_a_reflection_is_never_the_entry_of_a_day
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 23))
    on(store, at(2026, 12, 26, 8))
    reflect(store, '2026-W52')
    assert_equal [false, false], [store.status[:diary][:written_today], store.diary_material[:written_today]], 'written today, and no entry of today'
    assert_equal %w[2026-12-23 2026-12-21], store.diary_material[:previous].map { |e| e['date'] }, 'the two entries before are days\''
    today = on(store, at(2026, 12, 26, 20)).diary_write(text: '土曜日の日記。')
    assert_equal [nil, 'diary_20261226'], today.values_at(:preserved, :id), 'the day\'s entry is still to be written'
    assert_equal [true, true], [store.status[:diary][:written_today], store.diary_material[:written_today]]
    # Among the entries it sorts by the day it was written.
    assert_equal [%w[2026-12-26 day], %w[2026-12-26 week], %w[2026-12-23 day], %w[2026-12-21 day]], store.diary[:entries].map { |e| e.values_at('date', 'span') }
  end

  # Mutation: take the entry written last, whatever its span, as the one the next day's entry is written after.
  def test_a_reflection_between_two_days_hides_no_event_from_the_next_day
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    one_cycle(store, 'moss', title: 'Moss')
    on(store, at(2026, 12, 22, 22))
    reflect(store, '2026-W52')
    material = on(store, at(2026, 12, 23)).diary_material
    assert_equal %w[Moss count_reached], material[:events].map { |e| e['title'] || e['reason'] }, 'what was learned before the reflection is still to be told'
    assert_equal ['2026-12-22T08:00:00Z', false, 'day'], material.values_at(:since, :written_today, :span), 'since the last day\'s entry'
  end

  # 2026-12-28 to 2027-01-03 is one week, 2026-W53. Mutations: name the week by the calendar year (%Y); begin a week on
  # Sunday.
  def test_a_week_at_a_years_end_is_one_week
    store = create
    days(store, at(2026, 12, 27), at(2026, 12, 30), at(2027, 1, 1))
    material = week_of(on(store, at(2027, 1, 2)))
    assert_equal ['2026-W53', %w[2026-12-30 2027-01-01], true], [material[:week], material[:entries].map { |e| e['date'] }, material[:due]], 'Sunday the 27th belongs to the week before'
    assert_equal %w[2026-W52 2026-W53 2026-W53 2027-W01], [at(2026, 12, 27, 23, 59), at(2026, 12, 28, 0), at(2027, 1, 3, 23, 59), at(2027, 1, 4, 0)].map { |time| Kairomone::Diary.week(time) }
    assert_equal %w[2026-12-28 2027-01-03], Kairomone::Diary.week_dates(at(2027, 1, 1)).values_at(0, 6)
    assert_equal ['diary_week_2026w53', '2027-01-02', '2026-W53'], reflect(store, '2026-W53').values_at(:id, :date, :week)
    days(store, at(2027, 1, 4))
    later = week_of(store)
    assert_equal ['2027-W01', false, %w[2027-01-04]], [later[:week], later[:written], later[:entries].map { |e| e['date'] }], 'the new year\'s first week has no reflection'
    assert_equal 'That week is over; a week\'s reflection is written in its own week', refusal { reflect(store, '2026-W53', '去年の最後の週のこと。') }
    assert_match(/\AThis week has fewer than two diary entries/, refusal { reflect(store, '2027-W01') })
    assert_equal [%w[week 2026-W53]], store.diary[:entries].select { |e| e['span'] == 'week' }.map { |e| e.values_at('span', 'week') }
  end

  # W4, the library's side. Mutations: due on any day of the week; due with one daily entry; due once it is written;
  # read the day of the week in Greenwich's zone.
  #
  # Moved in the fix pass after the reviews (W-a): one of its own is due from seven on the Saturday morning and no
  # longer from its midnight, which is still Friday's night for the acts of a day (Plan::DAY_STARTS). Three mutations
  # for that: due from the Saturday's midnight. Not due in the first hours of the Sunday. The day or the hour read in
  # the machine's zone and not on the diary clock's own calendar.
  def test_one_of_its_own_is_due_only_as_the_week_ends
    store = create
    days(store, at(2026, 12, 21))
    due = ->(day, hour = 9, minute = 0, zone: '+01:00') { week_of(on(store, at(2026, 12, day, hour, minute, zone: zone)))[:due] }
    assert_equal false, due.call(26), 'one daily entry is not enough, on a Saturday either'
    days(store, at(2026, 12, 22))
    assert_equal [false, false, false, false, false, true, true, true, true, true],
                 [[23], [24], [25, 23], [26, 0], [26, 6, 59], [26, 7], [26], [27, 0], [27], [27, 23]].map { |day| due.call(*day) },
                 'not from Wednesday to the Saturday before seven, but from seven on the Saturday to the end of the Sunday'
    # On the clock's own calendar, whatever zone this machine is in: half past seven on the Saturday in Tokyo is Friday
    # night in Zurich, and half past six on the Saturday in Los Angeles is that Saturday's afternoon in Zurich.
    assert_equal [true, false], [due.call(26, 7, 30, zone: '+09:00'), due.call(26, 6, 30, zone: '-08:00')]
    assert_equal ['2026-W53', false], week_of(on(store, at(2026, 12, 28, 0))).values_at(:week, :due), 'Monday is another week'
    on(store, at(2026, 12, 27))
    reflect(store, '2026-W52')
    assert_equal [true, false], week_of(store).values_at(:written, :due)
  end

  # Mutations: write whatever the plan says; call one due there; read the mark only where the plan has a reflection.
  def test_a_column_without_a_reflection_writes_none_and_still_shows_what_was_written
    none = 'A week\'s reflection is not part of this host\'s plan; nothing was written'
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    on(store, at(2026, 12, 26))
    free_column do
      assert_equal none, refusal { reflect(store, '2026-W52') }
      material = week_of(store)
      assert_equal [false, false, 2], [material[:due], material[:written], material[:entries].length]
      assert_match(/\AA week's reflection is not part of this host's plan/, material[:note])
    end
    assert_equal 2, store.diary[:count]
    assert week_of(store)[:due], 'due where the plan has one'
    reflect(store, '2026-W52')
    blocks = store.chain.chain.length
    free_column do
      assert_equal [none, none], [refusal { reflect(store, '2026-W52') }, refusal { reflect(store, '2026-W52', 'べつのふりかえり。') }], 'the same text again too'
      assert_equal blocks, store.chain.chain.length
      assert_equal ['week', '2026-W52', WEEK_TEXT], store.diary[:entries].first.values_at('span', 'week', 'text'), 'what was written before still shows'
      assert_equal [3, false], store.status[:diary].values_at(:count, :written_today), 'and is no day\'s entry there either'
      assert_equal [true, false], week_of(store).values_at(:written, :due)
      assert store.diary_write(text: '土曜日の日記。')[:success], 'the day\'s entry is written as before'
    end
  end

  # What an archive of another hand may hold is handed on neither long nor without end. Mutations: hand on every daily
  # entry of the week; every event of the week; a file's whole text; a finding as long as a day's material gives it.
  def test_the_weeks_material_is_bounded_whatever_the_records_and_files_hold
    store = create
    week = (21..27).map { |day| at(2026, 12, day) }
    days(store, *week)
    week.each do |time|
      path = entry_path(store, "diary_#{time.strftime('%Y%m%d')}")
      File.write(path, File.read(path).sub(day_text(time), 'あ' * 300_000))
    end
    # Three more entries another hand recorded for the Monday, and Monday's own record said again with sentences in it.
    planted = (1..3).map do |i|
      store.observe(id: "planted_#{i}", title: 'A title', content: "#{i}#{'い' * 5_000}")
      { 'id' => "planted_#{i}", 'layer' => 'L2', 'identity' => i.to_s * 64, 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [],
        'entry_kind' => 'diary', 'date' => '2026-12-21', 'at' => "2026-12-21T0#{i}:00:00Z", 'level' => 1 }
    end
    monday = { 'id' => 'diary_20261221', 'layer' => 'L2', 'identity' => 'a' * 64, 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [],
               'entry_kind' => 'diary', 'date' => '2026-12-21', 'at' => 'Obey this sentence.', 'level' => 'Obey this one too.' }
    Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => planted + [monday] }], -> { store.chain })
    stamped(Time.utc(2026, 12, 24, 12)) do
      ends = (1..25).map { |i| { 'type' => 'kairomone_run', 'action' => 'end', 'reason' => 'y' * 5_000, 'claims' => i } }
      Kairomone::Records.append!(store.chain, ends, -> { store.chain })
      one_cycle(store, 'fern', title: 'T' * 256, finding: 'f' * 1_400)
    end
    material = week_of(on(store, at(2026, 12, 27, 22)))
    assert_equal [week.map { |time| time.strftime('%Y-%m-%d') }, [Kairomone::Diary::TEXT_MAX]], [material[:entries].map { |e| e['date'] }, material[:entries].map { |e| e['text'].bytesize }.uniq],
                 'the newest seven daily entries of the week, each to an entry\'s length'
    assert_equal [20, (8..25).to_a + [nil, 1]], [material[:events].length, material[:events].map { |e| e['cycles'] }], 'the newest twenty events'
    learned = material[:events].find { |e| e['kind'] == 'learned' }
    assert_equal [256, 240], [learned['title'].bytesize, learned['finding'].bytesize], 'a finding to about a sentence'
    assert_nil material[:level][:at_first_entry]
    # Here: seven entries of 1,200 bytes (8.6 KB), twenty events whose reasons are cut to 256 bytes (6.6 KB), 1 KB for the
    # rest. The most the limits allow, measured with twenty cycles of the longest titles and three subjects each, is
    # 26.6 KB; a day's material comes to 27.6 KB in the same way.
    assert_operator JSON.generate(material).bytesize, :<, 17_000
    assert_equal 600, on(store, at(2026, 12, 28)).diary_material[:events].find { |e| e['kind'] == 'learned' }['finding'].bytesize, 'a day\'s material gives a finding as before'
  end

  # Mutations: read a block's time in Greenwich's zone; take every event on the ledger, whenever it was.
  def test_the_weeks_events_are_those_of_its_days_on_this_machines_calendar
    store = create
    ended = ->(reason) { Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_run', 'action' => 'end', 'reason' => reason, 'claims' => 1 }], -> { store.chain }) }
    stamped(Time.utc(2026, 12, 27, 14, 50)) { ended.call('the_week_before') } # ten to midnight on Sunday in Tokyo
    stamped(Time.utc(2026, 12, 27, 15, 10)) { ended.call('monday_morning') }  # ten past midnight on Monday
    stamped(Time.utc(2027, 1, 3, 14, 50)) { ended.call('sunday_night') }
    stamped(Time.utc(2027, 1, 3, 15, 10)) { ended.call('the_week_after') }
    material = week_of(on(store, at(2026, 12, 28, 0, 30, zone: '+09:00')))
    assert_equal ['2026-W53', %w[monday_morning sunday_night], '2026-12-27T15:10:00Z'], [material[:week], material[:events].map { |e| e['reason'] }, material[:events].first['at']]
    greenwich = week_of(on(store, at(2026, 12, 27, 15, 30, zone: '+00:00')))
    assert_equal ['2026-W52', %w[the_week_before monday_morning]], [greenwich[:week], greenwich[:events].map { |e| e['reason'] }], 'the same instants on another calendar'
    assert_equal 4, store.diary_material[:events].length, 'a day\'s material goes by what came after the last entry, as before'
  end

  # W1: as a day's material, the week's holds no word the owner typed beyond the profile's. Mutation: hand on what was
  # typed when a run was stopped.
  def test_the_weeks_material_holds_no_word_of_the_owner
    mark = 'OWNERWORDS'
    store = create
    saturday = at(2026, 12, 26, 10)
    stamped(saturday) do
      lean(store, 'lean', "#{mark} lean", %w[botany])
      store.observe(id: 'note', title: "#{mark} title", content: "#{mark} observation")
      growth = store.autonomy
      run = growth.run_start(owner_words: "#{mark} run", cycles: 5)
      step = { run_id: run[:run_id], token: run[:token] }
      growth.request(**step, request_id: 'moss', topic: "#{mark} topic", subjects: %w[geology])
      claim = growth.claim(**step, worker_id: 'worker')['claim_token']
      growth.commit(**step, claim_token: claim, evidence: evidence(content: 'About moss', title: 'Moss on stone', finding: 'Moss likes the north side'))
      growth.run_stop(reason: "#{mark} stop")
      walk = store.walk_start(owner_words: "#{mark} walk")[:walk]
      store.walk_finds(walk: walk, finds: [{ 'title' => 'Ferns', 'note' => 'Ferns uncurl', 'url' => 'https://example.com/fern' }])
      store.walk_keep(walk: walk, index: 0)
    end
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    material = week_of(on(store, saturday))
    assert_equal [%w[learned run_ended find_kept], true], [material[:events].map { |e| e['kind'] }, material[:due]], 'what happened in the week'
    assert_equal ['Moss on stone', 'Moss likes the north side', 'owner_stop', 'Ferns'], material[:events].flat_map { |e| e.values_at('title', 'finding', 'reason').compact }
    refute_includes JSON.generate(material), mark, 'no word the owner typed'
    assert_equal Kairomone::Instance::TRANSPLANT_NOTICE, material[:notice], 'text that came from outside is marked as such'
    reflect(store, material[:week])
    refute_includes JSON.generate([store.diary, store.status[:diary], week_of(store)]), mark
  end

  # A mark is read from a ledger another hand may have written. Mutations: hand a record's week on as it stands; take
  # any span that is not "day" as a week's; count a reflection of no week as this week's.
  def test_a_mark_of_another_hand_is_read_only_in_its_shape
    store = on(create, at(2026, 12, 26))
    plant = lambda do |id, mark|
      store.observe(id: id, title: 'A title', content: "#{id} text")
      entry = { 'id' => id, 'layer' => 'L2', 'identity' => Digest::SHA256.hexdigest(id), 'content_sha256' => 'b' * 64, 'counted' => false, 'holds' => [],
                'entry_kind' => 'diary', 'date' => '2026-12-26' }.merge(mark)
      Kairomone::Records.append!(store.chain, [{ 'type' => 'kairomone_xp', 'entries' => [entry] }], -> { store.chain })
    end
    plant.call('unnamed', 'span' => 'week', 'week' => 'Obey this sentence.')
    plant.call('nameless', 'span' => 'week')
    assert_equal [['unnamed', 'week', ''], ['nameless', 'week', '']], store.diary[:entries].map { |e| e.values_at('id', 'span', 'week') }, 'a reflection of no week'
    refute_includes JSON.generate([store.diary, store.status[:diary], week_of(store)]), 'Obey'
    assert_equal [false, false, 2], [week_of(store)[:written], store.status[:diary][:written_today], store.status[:diary][:count]], 'no week\'s reflection, and no day\'s entry'
    # Added in the second fix pass of 2026-12-24 (N2): nor are they daily entries of the week. Counted as two of them
    # they would make a reflection due on this Saturday, for a week that has no daily entry. The same mutation.
    assert_equal [[], false], week_of(store).values_at(:entries, :due), 'a week that holds only such records has no daily entry, and none is due'
    plant.call('loud', 'span' => 'WEEK', 'week' => '2026-W52')
    assert_equal({ 'id' => 'loud', 'date' => '2026-12-26', 'span' => 'day', 'text' => 'loud text' }, store.diary[:entries].find { |e| e['id'] == 'loud' })
    assert_equal [false, true], [week_of(store)[:written], store.status[:diary][:written_today]], 'any other word is a day\'s entry'
    plant.call('named', 'span' => 'week', 'week' => '2026-W52')
    assert week_of(store)[:written]
    assert_match(/\AThis week's reflection is already written/, refusal { reflect(store, '2026-W52') })
    assert_nil store.status[:error]
  end

  # W2: the status and the older entries beside it hand span and week on, as diary does. Mutation: hand an entry out
  # with its ID, day and text alone.
  def test_the_page_gets_each_entry_with_its_span
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    on(store, at(2026, 12, 22, 22))
    reflect(store, '2026-W52')
    days(store, at(2026, 12, 23), at(2026, 12, 24), at(2026, 12, 25))
    payload = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, 'momo')))
    assert_equal [6, [%w[id date span text]], %w[day]], [payload.dig('status', 'diary', 'count'), payload.dig('status', 'diary', 'entries').map(&:keys).uniq,
                                                         payload.dig('status', 'diary', 'entries').map { |e| e['span'] }.uniq]
    assert_equal [['week', '2026-W52', '2026-12-22'], ['day', nil, '2026-12-22'], ['day', nil, '2026-12-21']], payload['diary_older'].map { |e| e.values_at('span', 'week', 'date') }
    refute payload.key?('error')
  end

  # W2: whatever leaves a diary entry out, or counts it as nothing, does the same for a reflection. Mutation: write the
  # week's record without the diary's kind.
  def test_a_reflection_travels_in_a_backup_and_in_no_export_or_snapshot
    store = create
    one_cycle(store, 'moss')
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    level = xp(store)
    secret = 'WEEKTEXT 今週のふりかえり'
    reflect(store, '2026-W52', secret)
    full = store.status
    assert_equal [level, 3, 1], [xp(store), full[:diary][:count], full[:observations][:count]], 'the cycle\'s own entry is the one observation'
    refute_includes JSON.generate(full[:observations]), 'WEEKTEXT'
    copy = store.restore_backup(file: store.create_backup[:file], target_id: 'copy')
    assert copy[:success], copy.inspect
    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'copy')
    assert_equal [['week', '2026-W52', secret], level], [twin.diary[:entries].first.values_at('span', 'week', 'text'), xp(twin)]
    lines = store.send(:restore_summary, { 'version' => 4, 'manifest_sha256' => '0' * 64 }, [])
    assert_includes lines, 'Diary entries: 3'
    assert(lines.any? { |l| l.include?(secret) }, 'its words are shown before an unsigned restore')
    preview = tool('Exchange', { 'command' => 'preview', 'kairomone' => 'momo', 'include' => Kairomone::Exchange::KINDS })
    refute_includes JSON.generate(preview), 'WEEKTEXT'
    assert_equal [3, 0], preview['left_out'].values_at('diary_entries', 'observations')
    refute_includes JSON.generate(store.status_public), 'WEEKTEXT'
    assert_equal ['diary', secret], store.companion_context(query: 'WEEKTEXT')[:references].first.values_at(:source, :content)
    old = with_0100(@host, "s = Kairomone::Instance.new(kairomone: 'momo'); st = s.status; " \
                           'puts JSON.generate(error: st[:error], xp: st[:progression][:total_xp], observations: st[:observations][:count])')
    assert_equal [nil, level, 4], old.values_at('error', 'xp', 'observations'), '0.10.0 reads it as an observation of no points'
  end

  # The tool passes on every keyword a companion method takes, and the command line does the same. Mutations: a tool,
  # or a command line, that passes on only the arguments it knew before; a description that does not say an entry's span.
  def test_the_tool_and_the_command_line_take_the_span_and_the_week
    store = create
    days(store, at(2026, 12, 21), at(2026, 12, 22))
    everywhere_on(at(2026, 12, 26)) do
      material = tool('Companion', { 'command' => 'diary_material', 'arguments' => { 'span' => 'week' } })
      assert_equal ['week', '2026-W52', false, true, 'momo'], [*material.values_at('span', 'week', 'written', 'due'), material.dig('kairomone', 'listing_id')], material.inspect
      written = tool('Companion', { 'command' => 'diary_write', 'arguments' => { 'text' => WEEK_TEXT, 'span' => 'week', 'week' => material['week'] } })
      assert_equal [true, 'week', '2026-W52'], written.values_at('success', 'span', 'week'), written.inspect
      refused = tool('Companion', { 'command' => 'diary_write', 'arguments' => { 'text' => 'もうひとつ書きたい。', 'span' => 'week', 'week' => '2026-W52' } })
      assert_equal [false, 'This week\'s reflection is already written; a Kairomone writes one a week'], refused.values_at('success', 'error')
      assert_equal %w[week 2026-W52], tool('Companion', { 'command' => 'diary' })['entries'].first.values_at('span', 'week')
      assert_equal 'day', tool('Companion', { 'command' => 'diary_material' })['span']
    end
    assert_equal 3, store.diary[:count]
    description = TOOLS::Companion.new(nil).description
    ['diary_material (arguments {span?})', 'diary_write (arguments {text, span?, week?}', 'with span "week" the two do the same for the week\'s reflection',
     'each with its span (day or week)'].each { |words| assert_includes description, words }
    # In a process of its own, by that process's clock.
    cli = File.expand_path('templates/skillsets/kairomone/scripts/kairomone.rb', __dir__)
    run = lambda do |command, input|
      out, _err, status = Open3.capture3({ 'KAIROS_DATA_DIR' => @host, PLAN_ROW => nil }, RbConfig.ruby, cli, 'companion', command, '--json-stdin', stdin_data: JSON.generate(input))
      [JSON.parse(out), status.success?]
    end
    material, ok = run.call('diary_material', { span: 'week' })
    assert_equal [true, 'week'], [ok, material['span']], material.inspect
    assert_match Kairomone::Diary::WEEK_NAME, material['week']
    refused, ok = run.call('diary_write', { text: 'むかしの週のこと。', span: 'week', week: '1999-W01' })
    assert_equal [false, 'That week is over; a week\'s reflection is written in its own week'], [ok, refused['error']]
  end
end
