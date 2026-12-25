# frozen_string_literal: true

# Kairomone egg lottery, step one: an individual made by kairomone_create or
# kairomone_init is drawn for once, its pattern and a random value drawn apart
# from it are recorded in the block that opens its ledger, and the egg of its
# pattern is shown wherever the built-in egg was shown. Nothing else about an
# individual depends on its birth, and nothing names the pattern. Each test
# states the property it keeps and a change to the code that must make it
# fail. All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone', __dir__)

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneEggBirthTest < Minitest::Test
  include Kairomone09Support

  BIRTH = Kairomone::Birth
  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  EGGS = File.join(PACKAGE, 'templates/eggs')
  VALUE_A = 'a' * 64
  VALUE_B = '0123456789abcdef' * 4
  # Kairomone 0.9.1, the code before step one, for the birthless fixture.
  BASE_091 = 'f57976d'
  # The names the shipped eggs take their ids from, shared by all ten.
  EGG_IDS = (1..8).map { |n| "e#{n}" }.freeze
  # The approved names of the patterns. ひび and つの are left out of the text
  # search: both are ordinary kana sequences (ひとつの, ...), so a substring
  # search for them fails correct text.
  PATTERN_NAMES = %w[帯つき 水玉 足あと マフラー縞 石目 光の輪 金の卵 星空の卵].freeze
  # What I8 hides, in words: the odds' shares (as "percent", "one in fifty",
  # "N out of 700", "N/700" or N分のM) and the English words for what the
  # rares depict. Words that only say a lottery exists or that eggs differ
  # ("lottery", "drawn", "chance", "rare", くじ, 抽選) are not hidden by the
  # design and are not scanned. A bare "%" is not scanned: the page
  # templates use it for CSS sizes.
  ODDS_WORDS = /\b(?:golden|gold|starry|percent)\b|\bone (?:egg )?in (?:fifty|twenty|ten|a hundred|\d+)\b|\b\d+\s*(?:\/|out of)\s*700\b|\d+分の\d+/i
  # Keys whose values are computed over a whole ledger or its head (I8's
  # exception: latest_hash, ledger_head, file_sha256, manifest_sha256, the
  # fusion material's heads and the fusion plan's ID), the egg image itself
  # (data_uri, svg), and per-call times and tokens (generated_at, run_id,
  # token).
  SCRUB = %w[generated_at latest_hash ledger_head data_uri svg file_sha256 manifest_sha256 heads plan run_id token].freeze
  # The random part of a backup's or an exchange file's name
  # (SecureRandom.hex(4)), which differs for every file written.
  RANDOM_NAME = /-[0-9a-f]{8}(?=\.kairomone(?:-exchange)?\.json)/

  def teardown
    super
    (@extra_hosts || []).each { |h| FileUtils.remove_entry_secure(h) if File.directory?(h) }
  end

  # -- helpers ---------------------------------------------------------------

  def birth_record(pattern, value: VALUE_A, odds: 'animal')
    { 'type' => BIRTH::TYPE, 'pattern' => pattern, 'odds' => odds, 'odds_version' => 1, 'value' => value }
  end

  # [record, block index] of every record of the birth's type, and the index
  # of the block that holds the identity.
  def births(store) = Kairomone::Records.each(store.chain).select { |r, _i| r['type'] == BIRTH::TYPE }
  def opening(store) = Kairomone::Records.each(store.chain).find { |r, _i| r['type'] == 'kairomone_identity' }.last
  def opening_data(store) = store.chain.chain[opening(store)].data

  def created(id = 'momo', roll:, value: VALUE_A, profile: PROFILE)
    with_draws(roll: roll, value: value) { create(id, profile: profile) }
  end

  # The same, as 0.10.0 made it: a birth without a look of the picture library.
  # Changed for the library: the tests that say which shipped egg a pattern
  # shows, or that the value chooses nothing, say it of these. What a look
  # adds is test_kairomone_looks.rb's.
  def created_classic(...) = classic_births { created(...) }

  # An individual as Host#create assembles it, with the opening block's birth
  # (and a second record in it, passed as lineage) given by the test.
  def crafted(id, birth: nil, second: nil, later: nil, profile: PROFILE)
    piece = Kairomone::Profile.build(profile.merge('name' => id.capitalize), origin: 'create')
    host = Kairomone::Host.new(host_root: @host)
    host.with_registry_lock do
      host.assemble(id) do |s|
        s.open_new!(identity: id, origin: 'create', listing_id: id, profile_piece: piece,
                    material: { 'material_kind' => 'free_text', 'material_sha256' => nil }, birth: birth, lineage: second)
      end
    end
    store = Kairomone::Instance.new(host_root: @host, kairomone: id)
    Kairomone::Records.append!(store.chain, [later], -> { store.chain }) if later
    store
  end

  # A listed individual whose ledger holds exactly these blocks (each an
  # array of records), written by hand, not by open_new!.
  def handmade(id, blocks)
    host = Kairomone::Host.new(host_root: @host)
    host.with_registry_lock do
      host.assemble(id) do |s|
        Kairomone::Instance::STORE_DIRS.each { |dir| Kairomone::Paths.mkdir(s.root, dir) }
        blocks.each { |records| Kairomone::Records.append!(s.chain, records, -> { s.chain }) }
      end
    end
    Kairomone::Instance.new(host_root: @host, kairomone: id)
  end

  def with_egg_dir(dir)
    original = BIRTH::DIR
    BIRTH.send(:remove_const, :DIR)
    BIRTH.const_set(:DIR, dir)
    yield
  ensure
    BIRTH.send(:remove_const, :DIR)
    BIRTH.const_set(:DIR, original)
  end

  def egg_copy
    dir = Dir.mktmpdir('kairomone-eggs-')
    (@extra_hosts ||= []) << dir
    Dir.children(EGGS).each { |f| FileUtils.cp(File.join(EGGS, f), dir) }
    dir
  end

  # A second host, as fresh_host makes one; the current host becomes it.
  def another_host
    (@extra_hosts ||= []) << @host
    fresh_host
  end

  def frozen_time
    original = Time.method(:now)
    fixed = Time.utc(2026, 12, 2, 9, 0, 0)
    Time.define_singleton_method(:now) { fixed }
    yield
  ensure
    Time.define_singleton_method(:now, original)
  end

  # keep: keys of SCRUB to keep (the images, where no egg is shown).
  def scrub(value, keep: [])
    roots = [@host, File.realpath(@host)].uniq.sort_by { |r| -r.length }
    case value
    when Hash then value.each_with_object({}) { |(k, v), h| h[k.to_s] = scrub(v, keep: keep) unless (SCRUB - keep).include?(k.to_s) }
    when Array then value.map { |v| scrub(v, keep: keep) }
    when String then roots.reduce(value) { |s, r| s.gsub(r, '<host>') }.gsub(RANDOM_NAME, '-<random>')
    else value
    end
  end

  # What every surface the owner, the hosted assistant or a friend reads gives
  # for one listed individual on the current host.
  def surfaces(id, keep_images: false)
    store = Kairomone::Instance.new(host_root: @host, kairomone: id)
    out = read_tools(id).to_h { |key, klass, args| [key, tool(klass, args)] }.merge(
      'status_public' => store.status_public,
      'owner_page' => JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, id)))
    )
    scrub(JSON.parse(JSON.generate(out)), keep: keep_images ? %w[data_uri svg] : [])
  end

  # What the write tools give back for one listed individual, and the
  # exchange file a friend receives: knowledge create and transplant,
  # exchange preview and export, backup create, verify and twin restore,
  # fusion material and proposal with a birthless mate.
  def writes(id)
    named = { 'kairomone' => id }
    mate = crafted('mate')
    mate.create_knowledge(id: 'fern', title: 'Ferns', content: 'Ferns spread by spores.')
    out = { 'knowledge' => tool('Knowledge', named.merge('command' => 'create', 'id' => 'tea', 'title' => 'Tea', 'content' => 'Green tea is steamed.')) }
    out['transplant'] = tool('Knowledge', named.merge('command' => 'transplant', 'id' => 'tea'))
    out['exchange_preview_written'] = tool('Exchange', named.merge('command' => 'preview', 'include' => %w[owner_written]))
    out['exchange_export'] = tool('Exchange', named.merge('command' => 'export', 'file_sha256' => out['exchange_preview_written']['file_sha256']))
    out['exchange_file'] = JSON.parse(File.read(out['exchange_export']['path']))
    out['backup'] = tool('Backup', named.merge('command' => 'create'))
    out['backup_verify'] = tool('Backup', named.merge('command' => 'verify', 'file' => out['backup']['file']))
    out['restore'] = tool('Backup', named.merge('command' => 'restore', 'file' => out['backup']['file'], 'target_id' => 'twin'))
    material = tool('Fusion', { 'command' => 'material', 'parents' => [id, 'mate'] })
    fern = material['items'].find { |i| i['item'] == 'entry' && i['parent'] == 'mate' && i['id'] == 'fern' }
    out['fusion_material'] = material
    out['fusion_propose'] = tool('Fusion', { 'command' => 'propose', 'parents' => [id, 'mate'], 'kairomone' => 'pip',
                                             'profile' => PROFILE.merge('name' => 'Pip'), 'heads' => material['heads'],
                                             'candidates' => %w[Gardener Herbalist Forager].map { |n| CRAFT.merge('name' => n) },
                                             'entries' => [{ 'id' => 'fern', 'title' => 'Ferns', 'content' => 'Ferns spread by spores.', 'mode' => 'keep',
                                                             'sources' => [{ 'parent' => 'mate', 'entry_id' => 'fern', 'sha256' => fern && fern['sha256'] }] }] })
    out
  end

  # The egg image as the owner, the assistant and a friend receive it: the
  # markup from kairomone_art get, the snapshot's image, the owner page's.
  def egg_images(id)
    store = Kairomone::Instance.new(host_root: @host, kairomone: id)
    [store.art_get[:svg], store.status_public['drawing']['data_uri'],
     Kairomone::Console::View.payload(@host, id).dig('waiting', 'art', 'data_uri')]
  end

  def shipped_texts
    tools = TOOLS.constants.map { |c| TOOLS.const_get(c) }.select { |k| k.is_a?(Class) && k < TOOLS::Base }
    { 'tools' => tools.map { |k| t = k.new(nil); [t.name, t.description, t.input_schema] },
      'plugin' => File.read(File.join(PACKAGE, 'plugin/SKILL.md')),
      'guide' => File.read(File.join(PACKAGE, 'knowledge/kairomone_guide/kairomone_guide.md')),
      'snapshot_page' => File.read(File.join(PACKAGE, 'assets/status.html')),
      'owner_page' => File.read(File.join(PACKAGE, 'assets/console.html')),
      'characters' => Kairomone::Vocabulary.characters,
      'profile_material_host' => Kairomone::Host.new(host_root: @host).profile_material,
      'profession_subjects' => tool('Profession', { 'command' => 'subjects' }) }
  end

  # -- I1 --------------------------------------------------------------------

  # Property: kairomone_init and kairomone_create each leave exactly one birth
  # record, in the block that holds the identity; an import and a fusion leave
  # none; a creation draws each of the two once. Mutations: append the record
  # in a second block; draw inside open_new! for every origin; draw twice in
  # a creation.
  def test_a_creation_leaves_one_birth_in_the_opening_block_and_an_import_or_a_fusion_none
    classic_births { with_draws(roll: 0, value: VALUE_A) { Kairomone::Instance.new(bind: false).init(kairomone_id: 'solo', display_name: 'Solo') } }
    assert_equal({ pattern: 1, value: 1 }, @draws, 'kairomone_init draws each once')
    solo = Kairomone::Instance.new(host_root: @host, kairomone: 'solo')
    alpha = created_classic('alpha', roll: 0)
    assert_equal({ pattern: 1, value: 1 }, @draws, 'kairomone_create draws each once')
    beta = created_classic('beta', roll: 0, value: VALUE_B)
    { solo => 'flat', alpha => 'animal', beta => 'animal' }.each do |store, odds|
      found = births(store)
      assert_equal 1, found.length, store.listing_id
      assert_equal [1, 1], [opening(store), found.first.last], 'the birth stands in the block that opens the ledger, with the identity'
      assert_equal %w[type pattern odds odds_version value], found.first.first.keys
      assert_equal [odds, 1], found.first.first.values_at('odds', 'odds_version')
    end
    assert_equal %w[kairomone_identity kairomone_baseline kairomone_birth kairomone_profile], types(alpha)

    alpha.create_knowledge(id: 'tea', title: 'Tea', content: 'Green tea is steamed.')
    preview = alpha.exchange_preview(include: %w[owner_written])
    out = alpha.exchange_export(file_sha256: preview[:file_sha256])
    FileUtils.mkdir_p(File.join(@host, 'kairomone-inbox'))
    FileUtils.cp(out[:path], File.join(@host, 'kairomone-inbox', out[:file]))
    assert Kairomone::Host.new.import_exchange(file: out[:file], listing_id: 'guest')[:imported]
    assert_empty births(Kairomone::Instance.new(host_root: @host, kairomone: 'guest')), 'an import is not drawn for'

    beta.create_knowledge(id: 'fern', title: 'Ferns', content: 'Ferns spread by spores.')
    host = Kairomone::Host.new
    first = host.fusion_material(parents: %w[alpha beta])
    items = first[:items] + (2..first[:pages]).flat_map { |n| host.fusion_material(parents: %w[alpha beta], page: n)[:items] }
    entries = items.select { |i| i['item'] == 'entry' }.to_h { |i| [[i['parent'], i['id']], i] }
    plan = host.fusion_propose(parents: %w[alpha beta], child: 'pip',
                               profile: PROFILE.merge('name' => 'Pip', 'kind' => 'imaginary', 'kind_label' => 'Mossling'),
                               candidates: %w[Gardener Herbalist Forager].map { |n| CRAFT.merge('name' => n) },
                               entries: [{ 'id' => 'fern', 'title' => 'Ferns', 'content' => 'Ferns spread by spores.', 'mode' => 'keep',
                                           'sources' => [{ 'parent' => 'beta', 'entry_id' => 'fern', 'sha256' => entries[%w[beta fern]]['sha256'] }] }],
                               heads: first[:heads])
    assert host.fusion_accept(plan: plan[:plan], candidate: 0)[:fused]
    assert_empty births(Kairomone::Instance.new(host_root: @host, kairomone: 'pip')), 'a fusion is not drawn for'
  end

  # -- I1 --------------------------------------------------------------------

  # Property: nothing draws for an individual that has a ledger. A retried
  # creation, a second kairomone_init, a restore, a twin restore, an accepted
  # profile of another kind and later writes call neither draw and leave the
  # opening block byte for byte; the restored copies carry the original's
  # birth. Mutation: draw inside the restore (and throw the result away).
  def test_nothing_draws_again_for_an_individual_that_has_a_ledger
    store = created('alpha', roll: 0)
    before = opening_data(store)
    record = births(store).first.first
    backup = store.create_backup
    inbox = File.join(@host, 'kairomone-inbox')
    FileUtils.mkdir_p(inbox)
    FileUtils.cp(File.join(store.root, 'backups', backup[:file]), inbox)
    calls = with_draws do
      assert create('alpha'), 'the retry finds the individual it made'
      store.restore_backup(file: backup[:file], target_id: 'twin')
      store.restore_new(file: backup[:file], identity: 'alpha', target_id: 'copy')
      store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('kind' => 'insect', 'kind_label' => 'Ladybug'))[:proposal])
      store.create_knowledge(id: 'later', title: 'Later', content: 'Written after birth')
      store.observe(id: 'later_obs', title: 'Later', content: 'Observed after birth')
      @draws
    end
    assert_equal 0, calls.values.sum, "no draw was made: #{calls.inspect}"
    assert_equal before, opening_data(store), 'the opening block is unchanged by later writes'
    %w[twin copy].each do |id|
      assert_equal [record], births(Kairomone::Instance.new(host_root: @host, kairomone: id)).map(&:first), "#{id} carries the original's birth"
    end

    another_host
    with_draws(roll: 0, value: VALUE_B) { Kairomone::Instance.new(bind: false).init(kairomone_id: 'solo', display_name: 'Solo') }
    solo = Kairomone::Instance.new(host_root: @host, kairomone: 'solo')
    first = opening_data(solo)
    again = with_draws do
      assert Kairomone::Instance.new(bind: false).init(kairomone_id: 'solo', display_name: 'Solo')[:preserved]
      @draws
    end
    assert_equal 0, again.values.sum, 'a second kairomone_init draws nothing'
    assert_equal first, opening_data(solo)
  end

  # -- I2 --------------------------------------------------------------------

  # Property: the draw is chance shaped only by the kind. Over every roll the
  # frequencies are the weights; a home kind reads its odds, unknown and other
  # the flat odds; every table sums to 700 with the same rare weight; through
  # kairomone_create and kairomone_init the kind selects the odds and no other
  # creation field reaches either draw. Mutations: read the pattern from the
  # profile; let the listing ID reach the draw.
  def test_the_draw_is_chance_shaped_only_by_the_kind
    odds = BIRTH.odds!
    kinds = Kairomone::Vocabulary.characters.map { |k| k['kind'] }
    (kinds + %w[unknown other]).each do |kind|
      name, table = BIRTH.table(odds, kind)
      assert_equal 700, table.sum(&:last), kind
      assert_equal [14, 14], table.last(2).map(&:last), "#{kind}: the rares' weight is the same under every odds"
      counts = Hash.new(0)
      700.times { |roll| counts[with_draws(roll: roll) { BIRTH.draw(kind) }['pattern']] += 1 }
      assert_equal table.to_h, counts, kind
      if kinds.include?(kind)
        assert_equal kind, name
        assert_equal 350, table.to_h.values.max
      else
        assert_equal 'flat', name, "#{kind} reads the flat odds"
        assert_equal [84] * 8, table.first(8).map(&:last)
      end
    end

    # The same roll draws by the kind and by nothing else.
    roll = 349 # the home pattern under a home kind's odds; p05 under the flat odds
    expected = { 'plant' => 'p01', 'insect' => 'p02', 'other' => 'p05', 'unknown' => 'p05' }
    expected.each do |kind, pattern|
      made = with_draws(roll: roll) { tool('Create', { 'kairomone' => "k#{kind}", 'profile' => PROFILE.merge('kind' => kind, 'kind_label' => 'X') }) }
      assert made['success'], made.inspect
      assert_equal pattern, births(Kairomone::Instance.new(host_root: @host, kairomone: "k#{kind}")).first.first['pattern'], kind
    end
    seen = []
    patterns = [['n1', PROFILE, 'none'], ['other2', PROFILE.merge('name' => 'Zed', 'appearance' => 'Tall', 'voice' => 'Low'), 'free_text'],
                ['x3', PROFILE.merge('personality' => %w[calm], 'interests' => %w[rain]), 'none']].map do |id, profile, material|
      args = []
      with_draws(roll: roll) do
        fixed = BIRTH.method(:pattern_roll)
        BIRTH.define_singleton_method(:pattern_roll) { |*a| args << a; fixed.call(*a) }
        Kairomone::Host.new.create(listing_id: id, profile: profile, material_kind: material)
      end
      seen << args
      births(Kairomone::Instance.new(host_root: @host, kairomone: id)).first.first['pattern']
    end
    assert_equal ['p04'] * 3, patterns, 'another listing ID, name, field or material does not move the draw'
    assert_equal [[[700]]] * 3, seen, 'the pattern draw receives the total of the odds and nothing else'
    assert_equal [[:req, :total]], BIRTH.method(:pattern_roll).parameters
    assert_empty BIRTH.method(:value_roll).parameters, 'the value draw takes no input'
    source = File.read(File.join(PACKAGE, 'lib/kairomone/birth.rb'))
    refute_match(/ENV|data_dir|host_root|ARGV/, source, 'no environment, data directory or argument reaches a draw')
    # The code that runs on the creation path, as it is loaded now, reads no
    # environment, clock or other source of its own: the call sites in
    # host.rb, open_new!, and every step of the draw.
    creation_path = [Kairomone::Host.instance_method(:create), Kairomone::Host.instance_method(:init),
                     Kairomone::Instance.instance_method(:open_new!)] +
                    %i[draw table odds! odds_valid? pattern_roll value_roll].map { |m| BIRTH.method(m) }
    creation_path.each do |method|
      body = loaded_source(method)
      refute_match(/\bENV\b|\bTime\b|\bProcess\b|clock|\brand\b|\bRandom\b|\bARGV\b|data_dir/, body, "#{method.name} reads nothing but its arguments")
    end
  end

  # The text of a method as it is loaded: from its first line to the line
  # that closes it (a one-line method is its own line).
  def loaded_source(method)
    path, line = method.source_location
    assert path && File.file?(path), "#{method.name} has readable source (#{path.inspect})"
    lines = File.readlines(path)[(line - 1)..]
    indent = lines.first[/\A\s*/].length
    body = [lines.first]
    lines.drop(1).each do |l|
      break body << l if l.strip.match?(/\A(end|\})/) && l[/\A\s*/].length <= indent
      break if !l.strip.empty? && l[/\A\s*/].length <= indent

      body << l
    end
    body.join
  end

  # Property: the real sources are chance and wide. With the clock held
  # still, 7000 draws through the shipped pattern source fall on every
  # pattern near its weight (home 50%, each other normal 46/700, each rare
  # 2%), and 7000 shipped values are all different, vary at every one of
  # their 64 hex places, and never repeat a quarter of themselves.
  # Mutations: the pattern source always 0; never reaching the rares; read
  # from the clock; the value read from the clock; 32 bits padded to 64 hex.
  def test_the_real_draws_are_chance_and_wide
    births = frozen_clock { 7000.times.map { BIRTH.draw('animal') } }
    counts = births.map { |b| b['pattern'] }.tally
    expected = BIRTH.table(BIRTH.odds!, 'animal').last.to_h.transform_values { |w| 7000.0 * w / 700 }
    expected.each do |pattern, mean|
      sd = Math.sqrt(mean * (1 - mean / 7000))
      assert_in_delta mean, counts.fetch(pattern, 0), 6 * sd, "#{pattern} is drawn near its weight (#{counts.fetch(pattern, 0)} of 7000)"
    end
    values = births.map { |b| b['value'] }
    assert_equal 7000, values.uniq.length, 'no two values are the same'
    64.times { |i| assert_operator values.map { |v| v[i] }.uniq.length, :>, 1, "hex place #{i} varies" }
    values.each { |v| assert_equal 4, v.scan(/.{16}/).uniq.length, "#{v} repeats no quarter of itself" }
  end

  # Property: the two draws are the secure source itself. pattern_roll(total)
  # gives back what SecureRandom.random_number(total) gave, and value_roll
  # what SecureRandom.hex(VALUE_BYTES) gave, each from exactly one call with
  # nothing else in between. Mutations: a pattern draw that counts 0, 1, 2 …
  # modulo the total; a value that is the SHA-256 of 64 random bits.
  def test_the_draws_are_the_secure_source_itself
    calls = []
    number = SecureRandom.method(:random_number)
    hex = SecureRandom.method(:hex)
    SecureRandom.define_singleton_method(:random_number) { |*args| calls << [:random_number, args]; 417 }
    SecureRandom.define_singleton_method(:hex) { |*args| calls << [:hex, args]; 'f0' * 32 }
    begin
      pattern = BIRTH.pattern_roll(700)
      pattern_calls = calls.dup
      calls.clear
      value = BIRTH.value_roll
      value_calls = calls.dup
    ensure
      SecureRandom.define_singleton_method(:random_number, number)
      SecureRandom.define_singleton_method(:hex, hex)
    end
    assert_equal [417, [[:random_number, [700]]]], [pattern, pattern_calls], 'pattern_roll is SecureRandom.random_number(total)'
    assert_equal ['f0' * 32, [[:hex, [BIRTH::VALUE_BYTES]]]], [value, value_calls], 'value_roll is SecureRandom.hex(VALUE_BYTES)'
  end

  # Holds Time.now and Process.clock_gettime still for the block.
  def frozen_clock
    time = Time.method(:now)
    clock = Process.method(:clock_gettime)
    fixed = Time.utc(2026, 12, 2, 9, 0, 0)
    Time.define_singleton_method(:now) { fixed }
    Process.define_singleton_method(:clock_gettime) { |*_| 1_000_000 }
    yield
  ensure
    Time.define_singleton_method(:now, time)
    Process.define_singleton_method(:clock_gettime, clock)
  end

  # Property: a creation that cannot read the shipped odds lists nothing and
  # leaves no staging directory; it is not made birthless. Mutation: a draw
  # that answers nil when the odds cannot be read.
  def test_a_creation_whose_odds_cannot_be_read_lists_nothing
    empty = Dir.mktmpdir('kairomone-no-odds-')
    (@extra_hosts ||= []) << empty
    with_egg_dir(empty) do
      assert_raises(Kairomone::Error) { create('alpha') }
      assert_raises(Kairomone::Error) { Kairomone::Instance.new(bind: false).init(kairomone_id: 'solo', display_name: 'Solo') }
    end
    assert_empty listing
    staging = File.join(@host, 'kairomones/.staging')
    assert(!File.directory?(staging) || Dir.children(staging).empty?, 'no staging directory is left')
    bad = egg_copy
    # The flat odds no longer sum to the total every kind's odds sum to.
    File.write(File.join(bad, 'odds.json'), File.read(File.join(EGGS, 'odds.json')).sub('"flat": 84', '"flat": 85'))
    with_egg_dir(bad) { assert_raises(Kairomone::Error) { create('beta') } }
    assert_empty listing, 'malformed odds list nothing either'

    # Odds naming a pattern that is not shipped, or leaving one out, are
    # malformed: no individual is listed whose birth no reader would take.
    shipped = File.read(File.join(EGGS, 'odds.json'))
    { 'renamed' => shipped.sub('"p10"', '"p11"'), 'reordered' => shipped.sub('"p01"', '"pXX"').sub('"p02"', '"p01"').sub('"pXX"', '"p02"') }.each do |name, text|
      dir = egg_copy
      File.write(File.join(dir, 'odds.json'), text)
      with_egg_dir(dir) { assert_raises(Kairomone::Error, name) { create("odds_#{name}") } }
    end
    # A home kind whose name a birth record's odds field could not hold (here
    # a kind with a digit and an underscore) makes the odds malformed, so no
    # record is written that would read as no birth.
    characters = Kairomone::Vocabulary.method(:characters)
    Kairomone::Vocabulary.define_singleton_method(:characters) { characters.call + [{ 'kind' => 'sea_2' }] }
    begin
      dir = egg_copy
      File.write(File.join(dir, 'odds.json'), shipped.sub('"home": "monster"', '"home": "sea_2"'))
      with_egg_dir(dir) { assert_raises(Kairomone::Error) { BIRTH.draw('sea_2') } }
    ensure
      Kairomone::Vocabulary.define_singleton_method(:characters, characters)
    end
    assert_empty listing, 'no malformed odds listed anything'
  end

  # -- I3 --------------------------------------------------------------------

  # Property: a birth is self-contained. Once born, an individual's pattern
  # and egg do not read the shipped odds; another value of the form and width
  # a birth writes changes no step-one result; the value is its own draw, of
  # at least 128 bits; the value a creation writes is the value draw's
  # output. Mutations: look the egg up by kind; record the pattern's own draw
  # as the value; the egg follows the shipped odds when they changed; the
  # egg follows the value; a creation records a constant, or a value made
  # from the listing ID, the kind or the pattern.
  def test_a_birth_is_self_contained_and_its_value_is_its_own_draw
    store = created_classic('momo', roll: roll_for('animal', 'p05'))
    record = births(store).first.first
    original = BIRTH.method(:odds!)
    BIRTH.define_singleton_method(:odds!) { |*| raise Kairomone::Error, 'odds withdrawn' }
    begin
      assert_equal ['egg', egg_of('p05')], store.art_get.values_at(:shown, :svg), 'the egg is the recorded pattern\'s, read without the odds'
      assert_equal record, BIRTH.of(store.chain)
      assert_nil store.status[:error]
    ensure
      BIRTH.define_singleton_method(:odds!, original)
    end
    # The shipped odds changed in a copy of the package (a new version, homes
    # swapped): the living individual's record and egg stay as they were.
    changed = egg_copy
    odds = JSON.parse(File.read(File.join(EGGS, 'odds.json')))
    odds['version'] = 2
    odds['patterns'][3]['home'], odds['patterns'][5]['home'] = odds['patterns'][5]['home'], odds['patterns'][3]['home'] # animal's home is now p06
    File.write(File.join(changed, 'odds.json'), JSON.generate(odds))
    with_egg_dir(changed) do
      assert_equal 2, BIRTH.odds!['version'], 'the changed odds are the ones in force'
      assert_equal ['egg', egg_of('p05')], store.art_get.values_at(:shown, :svg), 'changed odds leave a living egg as it was'
      assert_equal record, BIRTH.of(store.chain)
    end

    another_host
    a = frozen_time { created_classic('momo', roll: roll_for('animal', 'p05'), value: VALUE_A) && [surfaces('momo'), egg_images('momo')] }
    another_host
    b = frozen_time { created_classic('momo', roll: roll_for('animal', 'p05'), value: VALUE_B) && [surfaces('momo'), egg_images('momo')] }
    assert_equal a, b, 'another usable value changes no step-one result'
    assert_equal [egg_of('p05')] + [Kairomone::Art.data_uri(egg_of('p05'))] * 2, b.last, 'nor the egg'

    # The value a creation writes is the value draw's output, through
    # kairomone_create and kairomone_init, fixed or left to chance.
    another_host
    fixed = with_draws(value: VALUE_B) { create('fixed') }
    assert_equal VALUE_B, births(fixed).first.first['value'], 'kairomone_create records the value draw\'s output'
    drawn = []
    real = BIRTH.method(:value_roll)
    BIRTH.define_singleton_method(:value_roll) { real.call.tap { |v| drawn << v } }
    begin
      chance = create('chance')
    ensure
      BIRTH.define_singleton_method(:value_roll, real)
    end
    assert_equal drawn, births(chance).first.first.values_at('value'), 'what was drawn is what was written'
    another_host
    with_draws(value: VALUE_A) { Kairomone::Instance.new(bind: false).init(kairomone_id: 'solo', display_name: 'Solo') }
    assert_equal VALUE_A, births(Kairomone::Instance.new(host_root: @host, kairomone: 'solo')).first.first['value'], 'kairomone_init records the value draw\'s output'
    another_host
    drawn = []
    BIRTH.define_singleton_method(:value_roll) { real.call.tap { |v| drawn << v } }
    begin
      Kairomone::Instance.new(bind: false).init(kairomone_id: 'luck', display_name: 'Luck')
    ensure
      BIRTH.define_singleton_method(:value_roll, real)
    end
    assert_equal drawn, births(Kairomone::Instance.new(host_root: @host, kairomone: 'luck')).first.first.values_at('value'),
                 'kairomone_init writes what was drawn'

    roll = roll_for('animal', 'p06')
    fixed_pattern = 3.times.map { with_draws(roll: roll) { BIRTH.draw('animal') } }
    assert_equal ['p06'] * 3, fixed_pattern.map { |r| r['pattern'] }
    assert_equal 3, fixed_pattern.map { |r| r['value'] }.uniq.length, 'with the pattern fixed the value still varies'
    fixed_value = [0, 400, 690].map { |r| with_draws(roll: r, value: VALUE_B) { BIRTH.draw('animal') } }
    assert_equal [VALUE_B] * 3, fixed_value.map { |r| r['value'] }, 'the value is the value draw\'s, whatever the pattern'
    assert_equal %w[p01 p04 p10], fixed_value.map { |r| r['pattern'] }
    assert_operator BIRTH::VALUE_BYTES * 8, :>=, 128
    assert_match(/\A[0-9a-f]{64}\z/, record['value'])
  end

  # -- I4 --------------------------------------------------------------------

  # Lib of the code before step one, from git, as support_08's lib_061 does.
  def lib_091
    @@lib_091 ||= begin
      repo = File.expand_path('..', __dir__)
      prefix = 'KairosChain_mcp_server/templates/skillsets/kairomone/'
      names, status = Open3.capture2('git', '-C', repo, 'ls-tree', '-r', '--name-only', BASE_091, "#{prefix}lib", "#{prefix}templates", "#{prefix}tools")
      raise "git cannot read #{BASE_091}" unless status.success? && !names.empty?

      dir = Dir.mktmpdir('kairomone-091-')
      names.split("\n").each do |name|
        body, ok = Open3.capture2('git', '-C', repo, 'show', "#{BASE_091}:#{name}")
        raise "git show #{name} failed" unless ok.success?

        target = File.join(dir, name.delete_prefix(prefix))
        FileUtils.mkdir_p(File.dirname(target))
        File.write(target, body)
      end
      File.join(dir, 'lib')
    end
  rescue StandardError => e
    skip "0.9.1 code unavailable: #{e.message}"
  end

  def with_091(script)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('lib', __dir__), '-I', lib_091, '-e',
                                      "require 'kairomone'; require 'json'; host = ARGV[0]; KairosMcp.data_dir = host; #{script}", @host)
    raise "0.9.1 run failed: #{out} #{err}" unless status.success?

    JSON.parse(out)
  end

  # The read tools of surfaces, as [key, tool class, arguments], so that the
  # same calls can be made under 0.9.1's code.
  def read_tools(id)
    named = { 'kairomone' => id }
    [['list', 'List', {}], ['status', 'Status', named], ['profile_get', 'Profile', named.merge('command' => 'get')],
     ['profile_material', 'Profile', named.merge('command' => 'material')], ['profile_material_host', 'Profile', { 'command' => 'material' }],
     ['profile_history', 'Profile', named.merge('command' => 'history')], ['profile_proposals', 'Profile', named.merge('command' => 'proposals')],
     ['art_get', 'Art', named.merge('command' => 'get')], ['art_material', 'Art', named.merge('command' => 'material')],
     ['art_history', 'Art', named.merge('command' => 'history')], ['knowledge_list', 'Knowledge', named.merge('command' => 'list')],
     ['profession_status', 'Profession', named.merge('command' => 'status')], ['profession_material', 'Profession', named.merge('command' => 'material')],
     ['profession_subjects', 'Profession', { 'command' => 'subjects' }], ['skill_list', 'Skill', named.merge('command' => 'list')],
     ['skill_material', 'Skill', named.merge('command' => 'material')], ['companion_status', 'Companion', named.merge('command' => 'status')],
     ['growth_status', 'Growth', named.merge('command' => 'status')], ['exchange_preview', 'Exchange', named.merge('command' => 'preview')]]
  end

  # A second data directory beside the current host, which stays current.
  def side_host
    dir = Dir.mktmpdir('kairomone-side-')
    (@extra_hosts ||= []) << dir
    FileUtils.mkdir_p(File.join(dir, 'skills'))
    File.write(File.join(dir, 'skills/kairos.rb'), '# synthetic L0 rules')
    File.write(File.join(dir, 'skills/kairos.md'), '# synthetic philosophy')
    dir
  end

  # Property: an individual without a birth shows and does what 0.9.1 shows
  # and does, and no operation draws or writes a birth for it; a ledger with
  # a birth keeps it when 0.9.1 code writes to it. Status and every read
  # tool's result are compared without the package version and the time they
  # were made, so a version change alone does not fail it. Mutations: add a
  # birth at the first write; a read tool that gives a birthless individual
  # something 0.9.1 did not.
  def test_an_individual_without_a_birth_is_shown_as_0_9_1_shows_it_and_is_never_given_one
    calls = read_tools('momo').map { |key, klass, args| "#{key.inspect} => call_tool.call(#{klass.inspect}, #{args.inspect})" }.join(', ')
    old = with_091(<<~RUBY)
      require 'kairos_mcp/tools/base_tool'
      require #{File.join(File.dirname(lib_091), 'tools/kairomone_tools').inspect}
      Kairomone::Host.new.create(listing_id: 'momo', profile: #{PROFILE.inspect}, material_kind: 'free_text')
      s = Kairomone::Instance.new(kairomone: 'momo')
      tools = KairosMcp::SkillSets::KairomoneSkillSet::Tools
      call_tool = ->(klass, args) { JSON.parse(tools.const_get(klass).new(nil).call(args).first[:text]) }
      puts JSON.generate({ 'status' => s.status, 'art' => s.art_get, 'public' => s.status_public, 'tools' => { #{calls} } })
    RUBY
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'momo')
    assert_empty births(store), 'the fixture was written by 0.9.1'
    now = JSON.parse(JSON.generate({ 'status' => store.status, 'art' => store.art_get, 'public' => store.status_public,
                                     'tools' => read_tools('momo').to_h { |key, klass, args| [key, tool(klass, args)] } }))
    # Changed for the owner's words of 2026-12-21 (a limit on skills that
    # grows with the level) and 2026-12-18 (skills it proposes by itself):
    # the status has a key 'skills', and the skill tool says the limit of the
    # stage instead of the fixed one and whether an unasked skill is due. None
    # of it is about a birth, so these keys are read here and then set aside;
    # everything else is compared as before.
    room = { 'cap' => 2, 'accepted' => 0, 'in_force' => 0, 'more_next_stage' => true }
    assert_equal [room, room], [now['status'].delete('skills'), now['tools']['status'].delete('skills')]
    %w[skill_list skill_material].each do |key|
      assert_equal room, now['tools'][key].slice(*room.keys), key
      [old, now].each { |r| r['tools'][key].reject! { |k, _| %w[in_force_max cap accepted more_next_stage unasked note].include?(k) } }
    end
    # What the update of 2026-12-24 adds, empty here, is named and taken out: the walk that waits and the diary in the
    # status, and the diary in what an export leaves out (its count, and its place in the sentence of what never goes in).
    [now['status'], now['tools']['status']].each do |status|
      assert_equal [nil, { 'count' => 0, 'written_today' => false, 'entries' => [] }], [status.fetch('walk'), status['diary']]
      status.delete('walk')
      status.delete('diary')
    end
    # The names of the figures of the picture library (same update): the host's material lists them and says how to use them,
    # that of an individual without a birth does neither.
    host_material = now['tools']['profile_material_host']
    assert_equal Kairomone::Vocabulary.kinds.length - 2, host_material.delete('figures').length, 'every kind but unknown and other'
    host_material['note'] = host_material['note'].delete_suffix(" #{Kairomone::Looks::NAMES_NOTE}")
    left_out = now['tools']['exchange_preview']['left_out']
    assert_equal 0, left_out.delete('diary_entries')
    left_out['never'] = left_out['never'].sub(' diary entries, walks and their finds,', '')
    # Set aside: the package version, wherever a result states it (key
    # 'version'), and exchange_preview's 'exported_at', the time of the call
    # to the second (exchange.rb, Time.now), which differs whenever the 0.9.1
    # call and this one fall in different seconds; besides what scrub sets
    # aside (times, ledger hashes); and, since 2026-12-24, what the progression
    # says of the rule: 'level_progress' (new) and the sentence 'basis'. The
    # numbers themselves are still compared.
    drop = lambda do |value|
      case value
      when Hash then value.each_with_object({}) { |(k, v), h| h[k] = drop.call(v) unless %w[version exported_at level_progress basis].include?(k) }
      when Array then value.map { |v| drop.call(v) }
      else value
      end
    end
    old_art_svg = old['art']['svg']
    assert_equal drop.call(scrub(old)), drop.call(scrub(now)), 'status, egg view, snapshot and every read tool as 0.9.1 gives them'
    assert_equal [Kairomone::Art::EGG, Kairomone::Art::EGG], [old_art_svg, now['art']['svg']]
    # The image scrub set aside above is, for an individual without a birth,
    # the built-in egg under both versions: in the art tool's result and on
    # the snapshot.
    assert_equal [Kairomone::Art::EGG] * 2, [old, now].map { |r| r['tools']['art_get']['svg'] }, 'the art tool gives the built-in egg, as 0.9.1 does'
    assert_equal [Kairomone::Art.data_uri(Kairomone::Art::EGG)] * 2, [old, now].map { |r| r['public']['drawing']['data_uri'] }, 'the snapshot carries the built-in egg, as 0.9.1 does'
    assert_equal Kairomone::Art.data_uri(Kairomone::Art::EGG), now['public']['drawing']['data_uri']

    elsewhere = side_host
    calls = with_draws do
      store.create_knowledge(id: 'first', title: 'First', content: 'A first write')
      store.observe(id: 'obs', title: 'Seen', content: 'An observation')
      store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('kind' => 'plant', 'kind_label' => 'Fern'))[:proposal])
      # Still in the egg stage after its writes, and before any drawing is
      # accepted: an individual without a birth shows the built-in egg.
      assert_equal ['egg', 'egg', Kairomone::Art::EGG], [store.art_get[:stage], store.art_get[:shown], store.art_get[:svg]],
                   'without a birth, after its writes, the built-in egg'
      store.accept_art(proposal: store.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'Mine'), form: FORM)[:proposal])
      assert store.transplant_knowledge(id: 'first')[:transplanted]
      one_cycle(store, 'c1')
      source = store.skill_material[:own_growth_entries].find { |e| e['layer'] == 'L1' }.slice('entry_id', 'sha256')
      skill = { 'name' => 'Count the moss', 'description' => 'Measure before believing', 'methods' => %w[quantify], 'focus' => %w[botany], 'source' => source }
      assert store.accept_skill(proposal: store.propose_skill(skill: skill)[:proposal])[:accepted]
      store.status(render_html: true)
      backup = store.create_backup
      store.restore_backup(file: backup[:file], target_id: 'twin')
      # Restored on another host, unsigned there, as its owner confirms it.
      far = Kairomone::Host.new(host_root: elsewhere).restore(File.binread(File.join(store.root, 'backups', backup[:file])),
                                                             trust: ->(_summary) { true }, listing_id: 'far')
      assert far[:restored] || far[:success], far.inspect
      assert Kairomone::Instance.new(bind: false).init(kairomone_id: 'momo', display_name: 'Momo')[:preserved]
      @draws
    end
    assert_equal 0, calls.values.sum, 'nothing drew for it'
    assert_empty births(store), 'nothing wrote a birth for it'
    assert_empty births(Kairomone::Instance.new(host_root: @host, kairomone: 'twin'))
    assert_empty births(Kairomone::Instance.new(host_root: elsewhere, kairomone: 'far'))

    # 0.9.1 code writing to a ledger that holds a birth keeps the record, and
    # its writes land.
    born = created_classic('born', roll: roll_for('animal', 'p09'))
    first = opening_data(born)
    blocks = born.chain.chain.length
    with_091(<<~RUBY)
      s = Kairomone::Instance.new(kairomone: 'born')
      s.create_knowledge(id: 'old_code', title: 'Old code', content: 'Written by 0.9.1')
      s.observe(id: 'old_obs', title: 'Old', content: 'Observed by 0.9.1')
      puts JSON.generate(s.art_get)
    RUBY
    again = Kairomone::Instance.new(host_root: @host, kairomone: 'born')
    assert_operator again.chain.chain.length, :>, blocks, 'the 0.9.1 writes landed'
    assert_includes again.list_knowledge[:items].map { |i| i['id'] }, 'old_code'
    assert_equal first, opening_data(again), 'the birth survives 0.9.1 writes'
    assert_equal 'p09', BIRTH.of(again.chain)['pattern']
    assert_equal egg_of('p09'), again.art_get[:svg]
  end

  # -- I8 --------------------------------------------------------------------

  # Property: what differs between births is unnamed. Two individuals created
  # alike, drawn to a rare and to a normal pattern, and one with no birth,
  # give the same result on every surface once the egg image and the values
  # computed over a whole ledger or its head are set aside. Shipped text names
  # no pattern, holds nothing of the odds and says nothing of the egg shown
  # that a birth makes untrue. Mutations: add the pattern to the status; put
  # the odds into an entry of the kinds list; leave the kairomone_art
  # description as it was.
  def test_no_surface_names_the_pattern_or_differs_by_birth
    create_args = { 'kairomone' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text' }
    results = %w[p09 p01].map do |pattern|
      another_host unless pattern == 'p09'
      frozen_time do
        made = with_draws(roll: roll_for('animal', pattern)) { tool('Create', create_args) }
        surfaces('momo').merge('create' => scrub(made), 'writes' => scrub(writes('momo')))
      end
    end
    # The same creation with no birth: the draw answers nothing, as a 0.9.1
    # creation would leave it.
    another_host
    original = BIRTH.method(:draw)
    BIRTH.define_singleton_method(:draw) { |_kind| nil }
    begin
      results << frozen_time { tool('Create', create_args).then { |made| surfaces('momo').merge('create' => scrub(made), 'writes' => scrub(writes('momo'))) } }
    ensure
      BIRTH.define_singleton_method(:draw, original)
    end
    %w[transplant exchange_export backup restore fusion_propose].each do |key|
      assert results[0]['writes'][key]['success'], "#{key}: #{results[0]['writes'][key].inspect}"
    end
    # What a creation, a read or a write gives back, and the exchange file,
    # name no pattern and carry no birth: not its type, its value or a word
    # of the odds, for the rare, the normal and the birthless individual.
    given = JSON.generate(results)
    BIRTH::PATTERNS.each { |id| refute_match(/(?<![A-Za-z0-9_])#{id}(?![A-Za-z0-9_])/, given, "results: #{id}") }
    PATTERN_NAMES.each { |name| refute_includes given, name, 'results' }
    [BIRTH::TYPE, VALUE_A, 'odds_version'].each { |word| refute_includes given, word, 'results' }
    refute_match(ODDS_WORDS, given, 'results: nothing of the odds')
    assert_empty births(Kairomone::Instance.new(host_root: @host, kairomone: 'momo'))
    assert_equal results[0], results[1], 'a rare and a normal birth give the same results'
    # Changed 2026-12-24: one born with the picture library is told the names of the figures it can be shown as, all of them
    # and never which one it has; one without a birth is not. Taken out here, everything else is compared as before.
    results.first(2).each do |r|
      material = r['profile_material']
      assert_equal material.delete('figures'), r['profile_material_host']['figures']
      material['note'] = material['note'].delete_suffix(" #{Kairomone::Looks::NAMES_NOTE}")
    end
    assert_equal results[0], results[2], 'a birth and no birth give the same results'

    inits = %w[p09 p01].map do |pattern|
      another_host
      frozen_time { scrub(with_draws(roll: roll_for('unknown', pattern)) { tool('Init', { 'kairomone_id' => 'solo', 'display_name' => 'Solo' }) }) }
    end
    assert_equal inits[0], inits[1], 'kairomone_init gives the same result whatever it drew'
    # The init results are scanned as the results above are.
    given = JSON.generate(inits)
    BIRTH::PATTERNS.each { |id| refute_match(/(?<![A-Za-z0-9_])#{id}(?![A-Za-z0-9_])/, given, "init results: #{id}") }
    PATTERN_NAMES.each { |name| refute_includes given, name, 'init results' }
    [BIRTH::TYPE, VALUE_A, 'odds_version'].each { |word| refute_includes given, word, 'init results' }
    refute_match(ODDS_WORDS, given, 'init results: nothing of the odds')

    text = JSON.generate(shipped_texts)
    BIRTH::PATTERNS.each { |id| refute_match(/(?<![A-Za-z0-9_])#{id}(?![A-Za-z0-9_])/, text, id) }
    PATTERN_NAMES.each { |name| refute_includes text, name }
    refute_match(/odds|"rare"|odds_version/i, text, 'nothing of the odds file')
    refute_match(ODDS_WORDS, text, 'no shipped text states the odds\' shares or names a rare pattern in words')
    refute_match(/built-in egg/i, text, 'no shipped text says the built-in egg is what is shown')
    # The kinds list handed out whole holds exactly the fields it shipped
    # with, so no number of the odds can ride in an entry.
    assert_equal [%w[kind kind_label starter]], Kairomone::Vocabulary.characters.map { |k| k.keys.sort }.uniq, 'kinds entries carry only their own fields'
    assert_equal JSON.parse(File.read(File.join(PACKAGE, 'templates/characters.json')))['kinds'], shipped_texts['profile_material_host'][:kinds]
  end

  # Property: a shipped egg's markup tells nothing of what is drawn: its ids
  # come from one list shared by the ten eggs, its only text is the shared
  # title, it holds no comment, and its attribute values carry no words beyond
  # SVG keywords. The markup is read as XML, so every quoting of an attribute
  # is read. Mutations: ship an approved drawing with its ids unchanged;
  # rename only the prefixes of an approved drawing's ids; a word in an
  # attribute value, in double or single quotes; an approved id kept in
  # single quotes.
  def test_every_shipped_egg_tells_nothing_of_what_is_drawn
    require 'rexml/document'
    keywords = %w[http www w org svg userSpaceOnUse none round url rotate translate scale e]
    BIRTH::PATTERNS.each do |pattern|
      text = File.read(File.join(BIRTH::DIR, "#{pattern}.svg"))
      ids = []
      values = []
      titles = []
      others = []
      walk = lambda do |element|
        element.attributes.each_attribute do |attribute|
          if attribute.expanded_name == 'id' then ids << attribute.value
          elsif !%w[d points].include?(attribute.expanded_name) then values << attribute.value
          end
        end
        # All the text the element holds, every text node and CDATA section.
        held = element.texts.map(&:value).join
        if element.name == 'title' then titles << held
        elsif !held.strip.empty? then others << "text in #{element.name}"
        end
        element.children.each do |child|
          case child
          when REXML::Element then (others << child.name if %w[desc text].include?(child.name)); walk.call(child)
          when REXML::Comment then others << 'comment'
          end
        end
      end
      document = REXML::Document.new(text)
      others << 'comment' if document.children.any?(REXML::Comment)
      walk.call(document.root)
      assert_equal EGG_IDS.first(ids.length), ids, "#{pattern}: ids from the shared list, in order"
      assert_equal ['Kairomone egg'], titles, pattern
      assert_empty others, "#{pattern}: no desc, text or comment"
      words = values.join(' ').gsub(/#[0-9a-fA-F]{3,8}\b/, ' ').gsub(/url\(#e[1-9]\)/, 'url').scan(/[A-Za-z]+/).uniq
      assert_empty words - keywords, "#{pattern}: no word in its attribute values"
    end
  end

  # -- I9 --------------------------------------------------------------------

  # Property: the egg of the record is shown wherever an egg is what is shown
  # (the egg stage, a hatched individual with no starter figure, one whose
  # accepted drawings all fail), checked each time it is given out; an
  # accepted drawing and a starter figure come first; a missing or failing egg
  # file and every ledger in which no birth is read show the built-in egg and
  # still answer on status, the owner page and the snapshot; nothing writes
  # an art record for an egg. Mutations: skip the check for eggs; build the
  # egg's path from the stored pattern without judging it.
  def test_the_egg_of_the_record_is_shown_where_an_egg_is_shown
    Dir.children(EGGS).select { |f| f.end_with?('.svg') }.sort.each do |file|
      text = File.read(File.join(EGGS, file), encoding: 'UTF-8')
      assert_equal text, Kairomone::Art.check!(text), file
      assert Kairomone::Snapshot.public_text?(text), "#{file} passes the snapshot's check"
    end
    assert_equal (BIRTH::PATTERNS.map { |p| "#{p}.svg" } + ['odds.json']).sort, Dir.children(EGGS).sort

    store = created_classic('momo', roll: roll_for('animal', 'p08'))
    horns = egg_of('p08')
    assert_equal ['egg', horns], store.art_get.values_at(:shown, :svg), 'the egg stage'
    assert_equal(-1, store.send(:art_shown, store.chain)[2], 'an egg shown as an egg answers no milestone')
    assert_equal Kairomone::Art.data_uri(horns), store.status_public['drawing']['data_uri']
    assert_equal Kairomone::Art.data_uri(horns), store.send(:art_page, store.chain, 1)[:data_uri]
    grow_exactly(store, 5)
    assert_equal 'starter', store.art_get[:shown], 'a starter figure comes before the egg'
    odd = created_classic('odd', roll: roll_for('other', 'p03'), profile: PROFILE.merge('kind' => 'other', 'kind_label' => 'Teapot'))
    grow_exactly(odd, 10)
    assert_equal ['egg', egg_of('p03'), true], odd.art_get.values_at(:shown, :svg, :due), 'hatched with no starter figure'
    assert_equal(-1, odd.send(:art_shown, odd.chain)[2], 'an egg shown as an egg answers no milestone')
    proposal = odd.propose_art(svg: Kairomone::Art::EGG.sub('Kairomone egg', 'Mine'), form: FORM)[:proposal]
    assert_equal [proposal], odd.send(:art_page, odd.chain, 10)[:waiting].map { |w| w[:proposal] }, 'a drawing proposed while the egg is shown waits'
    sha = odd.accept_art(proposal: proposal)[:sha256]
    assert_equal 'drawing', odd.art_get[:shown], 'an accepted drawing comes before the egg'
    File.write(File.join(odd.root, 'art', "#{sha}.svg"), 'not a drawing')
    assert_equal ['egg', egg_of('p03')], odd.art_get.values_at(:shown, :svg), 'accepted drawings that all fail'
    assert_equal 1, records(odd, 'kairomone_art').length, 'only the acceptance wrote an art record'
    assert_empty records(store, 'kairomone_art'), 'creating and showing write no art record'

    # A missing or failing egg file shows the built-in egg, and the
    # individual then looks as one without a birth does.
    bare = crafted('bare')
    failing = egg_copy
    File.write(File.join(failing, 'p08.svg'), horns.sub('<title>', '<script>1</script><title>'))
    missing = egg_copy
    File.delete(File.join(missing, 'p08.svg'))
    { 'failing' => failing, 'missing' => missing }.each do |id, dir|
      with_egg_dir(dir) do
        fresh = created_classic(id, roll: roll_for('animal', 'p08'))
        assert_equal ['egg', Kairomone::Art::EGG], fresh.art_get.values_at(:shown, :svg)
        page = fresh.send(:art_page, fresh.chain, 1)
        assert_equal bare.send(:art_page, bare.chain, 1).except(:data_uri), page.except(:data_uri)
        assert_equal 'egg_stage', page[:egg_reason]
      end
    end

    # Ledgers in which no birth is read.
    cases = {
      'unknown' => { birth: birth_record('p99') },
      'number' => { birth: birth_record(5) },
      'path' => { birth: birth_record('../starters/animal') },
      'nofield' => { birth: birth_record('p08').except('value') },
      'badvalue' => { birth: birth_record('p08', value: 'not-hex') },
      'upper' => { birth: birth_record('p08', value: 'A' * 64) },
      'twice' => { birth: birth_record('p08'), second: birth_record('p09') },
      'later' => { later: birth_record('p08') },
      'mixed' => { birth: birth_record('p08'), second: birth_record('p09', value: 'not-hex') },
      'short' => { birth: birth_record('p08', value: 'a' * 63) },
      'long' => { birth: birth_record('p08', value: 'a' * 66) },
      'noodds' => { birth: birth_record('p08').except('odds') },
      'oddsform' => { birth: birth_record('p08', odds: 'Flat') },
      'noversion' => { birth: birth_record('p08').except('odds_version') },
      'version0' => { birth: birth_record('p08').merge('odds_version' => 0) },
      'notfirst' => { handmade: [[{ 'type' => 'kairomone_baseline', 'files' => {} }],
                                 [{ 'type' => 'kairomone_identity', 'identity' => 'notfirst', 'origin' => 'create', 'listing_id' => 'notfirst' },
                                  birth_record('p09')]] }
    }
    cases.each do |id, args|
      bad = args.key?(:handmade) ? handmade(id, args[:handmade]) : crafted(id, **args)
      assert_nil BIRTH.of(bad.chain), id
      assert_equal ['egg', Kairomone::Art::EGG], bad.art_get.values_at(:shown, :svg), id
      status = bad.status
      assert_nil status[:error], id
      assert_equal Kairomone::Art.data_uri(Kairomone::Art::EGG), bad.status_public['drawing']['data_uri'], id
      payload = Kairomone::Console::View.payload(@host, id)
      assert_nil payload['error'], id
      assert_equal 'egg', payload.dig('waiting', 'art', 'shown'), id
    end
    good = crafted('good', birth: birth_record('p08'))
    assert_equal egg_of('p08'), good.art_get[:svg], 'the same ledger with a usable record shows its egg'
    kept = crafted('kept', birth: birth_record('p08'), later: birth_record('p09'))
    assert_equal birth_record('p08'), BIRTH.of(kept.chain), 'a later record of the type changes no birth'
    assert_equal egg_of('p08'), kept.art_get[:svg]
    nameless = handmade('nameless', [[{ 'type' => 'kairomone_baseline', 'files' => {} }, birth_record('p08')]])
    assert_nil BIRTH.of(nameless.chain), 'a ledger with no identity record has no birth'
  end

  # Property: the snapshot gives a birth's egg out only through the check it
  # gives a drawing: an egg file whose text names a local path is withheld and
  # counted there, while the owner's own surfaces still show it. Mutation: the
  # snapshot sends the egg straight to an image, as it does the built-in egg.
  def test_the_snapshot_holds_a_birth_egg_to_the_drawing_check
    leaky = egg_copy
    File.write(File.join(leaky, 'p02.svg'), egg_of('p02').sub('</title>', "</title><desc>drawn in #{@host}/notes</desc>"))
    with_egg_dir(leaky) do
      store = created_classic('momo', roll: roll_for('animal', 'p02'))
      assert Kairomone::Art.valid?(store.art_get[:svg]), 'it passes the art check'
      public_status = store.status_public
      assert_equal({ 'shown' => 'egg' }, public_status['drawing'])
      assert_equal 1, public_status['withheld']
    end
  end

  # -- I12 -------------------------------------------------------------------

  # Property: a birth changes which egg is shown and nothing else. Five
  # individuals alike but for their births (two rares and two normal
  # patterns, under different values and odds names, and one with no birth)
  # are written to alike up to level 10. While they are, nothing but
  # egg_text, library_parts and library_names reads a birth (changed for the
  # picture library: the second gives the figure of one born with it, the third
  # the names of all the figures there are for it, and these five were not);
  # and no file of the package but birth.rb and the suites names the
  # birth, and only host.rb calls into Birth (the draw). After it, every
  # surface with its images (at level 10 none of them is an egg), the level,
  # the profession and the offer it makes, the request of a growth cycle, the
  # tool list and the console gate's answers are identical. Mutations: a
  # bonus that follows a rare, the value or the odds name; a lower entry
  # limit for a rare; a starter figure that follows the birth.
  def test_a_birth_changes_nothing_but_the_egg
    package_names = Dir[File.join(PACKAGE, '**', '*')].select { |f| File.file?(f) }
                                                       .reject { |f| f.start_with?(File.join(PACKAGE, 'test') + '/', File.join(PACKAGE, 'assets/test_')) || f.end_with?('lib/kairomone/birth.rb') }
                                                       .flat_map { |f| File.read(f, encoding: 'BINARY').scan(/Birth\.\w+|Birth::\w+|kairomone_birth/).map { |m| [f.delete_prefix("#{PACKAGE}/"), m] } }
    assert_equal [['lib/kairomone/host.rb', 'Birth.draw']] * 2, package_names, 'only host.rb calls into Birth, and only to draw'

    births = { 'p09' => birth_record('p09', value: VALUE_A, odds: 'animal'), 'p10' => birth_record('p10', value: VALUE_B, odds: 'flat'),
               'p01' => birth_record('p01', value: 'c' * 64, odds: 'flat'), 'p04' => birth_record('p04', value: '5' * 64, odds: 'animal'),
               'none' => nil }
    readers = []
    reader = BIRTH.method(:of)
    BIRTH.define_singleton_method(:of) { |ledger| readers << caller_locations(1, 1).first.label; reader.call(ledger) }
    begin
      results = births.each_with_index.map do |(name, birth), i|
        another_host unless i.zero?
        frozen_time do
          store = crafted('momo', birth: birth)
          surfaces('momo') # read while it is an egg
          grow_exactly(store, 10)
          offer = store.offer_professions(candidates: candidates('Craft'))
          growth = store.autonomy
          run = growth.run_start(owner_words: 'One cycle', cycles: 1)
          request = growth.request(run_id: run[:run_id], token: run[:token], request_id: 'r1', topic: 'A topic', subjects: %w[geology])
          gate = [['Read', { 'file_path' => 'x' }], ['mcp__kairos-chain__kairomone_backup', { 'command' => 'restore' }], ['WebFetch', {}]].map do |tool_name, input|
            Kairomone::Console::Gate.decide({ 'hook_event_name' => 'PreToolUse', 'tool_name' => tool_name, 'tool_input' => input }, server: 'kairos-chain')
          end
          tools = TOOLS.constants.map { |c| TOOLS.const_get(c) }.select { |k| k.is_a?(Class) && k < TOOLS::Base }
                       .map { |k| t = k.new(nil); [t.name, t.description, t.input_schema] }
          [name, scrub(JSON.parse(JSON.generate({ 'surfaces' => surfaces('momo', keep_images: true), 'progression' => store.progression_status,
                                                  'profession' => store.profession_status, 'offer' => offer, 'request' => request,
                                                  'gate' => gate, 'tools' => tools })), keep: %w[data_uri svg])]
        end
      end
    ensure
      BIRTH.define_singleton_method(:of, reader)
    end
    refute_nil readers.find { |label| label.end_with?('egg_text') }, 'egg_text read the births while they were eggs'
    assert_empty readers.reject { |label| label.end_with?('egg_text', 'library_parts', 'library_names') }.uniq, 'nothing but what is about pictures reads a birth'
    first = results.first.last
    assert_equal 10, first['progression']['level']
    refute_nil first['offer'], 'an offer is made at level 10'
    assert_equal 'starter', first['surfaces']['art_get']['shown'], 'at level 10 the image shown is no egg'
    results.drop(1).each { |name, r| assert_equal first, r, "#{name} differs from p09" }
  end

  # Property: the shipped patterns are a closed list that is never withdrawn
  # or renamed: a living individual's birth names one of them for good. No ID
  # is a kind's name or the forbidden older name. The approved assignment is
  # pinned literally (design section 4): each ID's home kind or rare, the four
  # weights, and each packaged egg by its sha256, so that a shipped file that
  # departs from the approval fails here. Mutations: rename a pattern; swap
  # two home kinds; swap two egg files; make the gold egg a normal pattern.
  def test_the_shipped_patterns_are_pinned
    assert_equal %w[p01 p02 p03 p04 p05 p06 p07 p08 p09 p10], BIRTH::PATTERNS
    assert_equal BIRTH::PATTERNS, BIRTH.odds!['patterns'].map { |p| p['id'] }
    assert_empty BIRTH::PATTERNS & Kairomone::Vocabulary.kinds
    BIRTH::PATTERNS.each { |id| refute_match(/\bdots?\b/, id) }
    approved = { 'schema_version' => 1, 'version' => 1, 'weights' => { 'home' => 350, 'normal' => 46, 'flat' => 84, 'rare' => 14 },
                 'patterns' => [{ 'id' => 'p01', 'home' => 'plant' }, { 'id' => 'p02', 'home' => 'insect' }, { 'id' => 'p03', 'home' => 'imaginary' },
                                { 'id' => 'p04', 'home' => 'animal' }, { 'id' => 'p05', 'home' => 'human' }, { 'id' => 'p06', 'home' => 'stone' },
                                { 'id' => 'p07', 'home' => 'angel' }, { 'id' => 'p08', 'home' => 'monster' },
                                { 'id' => 'p09', 'rare' => true }, { 'id' => 'p10', 'rare' => true }] }
    assert_equal approved, BIRTH.odds!, 'the shipped odds are the approved ones'
    eggs = { 'p01' => '329f2748e1311bb1ba727e037f2ebdf0547afdb5ac3a51927c514e60126bc998', 'p02' => 'a2c29bc713942e6992e1fc746eef615de3ac4b2844f5e5827b98cab2c18b4afb',
             'p03' => '73a95726ae034a8f7728c5e439583a8135b7bf0385719188a6c377c545f438e4', 'p04' => '1e4c32aca53a5b548e5db04b0ef6e2045c5c888dc0c9bdd7a04fb8f665b07fce',
             'p05' => 'c450841405e7f969c9a6600619a4c5a611f0e187347c72101f9313768111b773', 'p06' => 'f4e353b89752714464ecaccca5b79b4b5d127b3930da98efc8fbeccaacc857ce',
             'p07' => '60273a45b2ee49e2e13d9f4ce68c41e9d96ff66e1d25e1c7c9ccbb69fe65fb15', 'p08' => '8a38dc00de020bf73efbcf06b067167e8b57d41f01891fa36c85437d2348f189',
             'p09' => 'fcca0eb4b8bc405734245f4802eb0a6a2978a813880c4e809a9f91f019b5ed60', 'p10' => '565cac7574b93c23504ea586a5d8f5d6552956f8b688c033c4601afa4d0d66f4' }
    assert_equal eggs, BIRTH::PATTERNS.to_h { |p| [p, Digest::SHA256.file(File.join(BIRTH::DIR, "#{p}.svg")).hexdigest] }, 'each egg is the approved drawing of its pattern'
  end
end
