# frozen_string_literal: true

# Kairomone fixes after the owner's local check, the server side (design
# log/kairomone_check_fixes_20261216/check_fixes_design_v0.3_20261217.md, V2, V8, §4, §8, §10).
#
# V2: a new Kairomone's drafted profile is a record of the host. kairomone_create propose stores
# it under kairomone-drafts/ and makes nothing; only the newest draft waits, for a day at most,
# never one whose listing ID is listed; every creation removes the drafts before the rename that
# lists its individual; creating from the waiting draft makes exactly the drafted individual, is
# decided again under the registry lock and never makes a second; the tool and the console view
# read the waiting draft through one rule, whether or not anyone is listed; the typed path stays.
# V8: every trait a starter names has a Japanese name of its own, and the view hands the page each
# trait as its word and its name. All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require 'yaml'
require_relative 'templates/skillsets/kairomone/test/support_09'
require 'kairomone/console'

class KairomoneCheckFixesServerTest < Minitest::Test
  include Kairomone09Support

  PACKAGE = Kairomone::PACKAGE_ROOT
  POPO = PROFILE.merge('name' => 'Popo', 'kind_label' => '子ぎつね').freeze
  KIKI = PROFILE.merge('name' => 'Kiki', 'kind' => 'insect', 'kind_label' => 'てんとう虫').freeze
  DAY = 24 * 3600
  # The Japanese names agreed for the starters' traits (check fixes V8, the owner's finding F1).
  TRAIT_NAMES = {
    'curious' => '好奇心旺盛', 'gentle' => 'おだやか', 'patient' => 'しんぼう強い', 'animals' => '動物', 'stories' => 'お話',
    'calm' => '落ち着いている', 'steady' => 'こつこつ型', 'observant' => 'よく気がつく', 'seasons' => '季節', 'gardens' => '庭',
    'busy' => '働き者', 'cheerful' => 'ほがらか', 'precise' => 'きちょうめん', 'small things' => '小さなもの', 'patterns' => 'もよう',
    'earnest' => 'まじめ', 'kind' => '親切', 'studious' => '勉強好き', 'books' => '本', 'questions' => '問いかけ',
    'playful' => '遊び好き', 'dreamy' => '夢見がち', 'brave' => '勇敢', 'myths' => '神話', 'the sky' => '空',
    'reliable' => '頼りになる', 'quiet' => '物静か', 'time' => '時の流れ', 'the earth' => '大地',
    'caring' => '思いやりがある', 'honest' => '正直', 'hopeful' => '前向き', 'music' => '音楽', 'helping' => '人助け',
    'bold' => '大胆', 'funny' => 'ひょうきん', 'loyal' => '一途', 'food' => '食べもの', 'adventures' => '冒険'
  }.freeze

  def teardown
    super
    (@other_hosts || []).each { |dir| FileUtils.remove_entry_secure(dir) if File.directory?(dir) }
  end

  def propose(id = 'popo', profile: POPO, **extra)
    tool('Create', { 'command' => 'propose', 'kairomone' => id, 'profile' => profile, 'material_kind' => 'free_text' }
                     .merge(extra.transform_keys(&:to_s)))
  end

  def waiting_by_tool = tool('Create', { 'command' => 'drafts' })['waiting']
  def view(kairomone = nil) = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, kairomone)))
  def draft_files = Dir.glob(File.join(@host, 'kairomone-drafts', '*')).map { |f| File.basename(f) }.sort
  def drafts_dir = File.join(@host, 'kairomone-drafts')

  # A draft file written by hand, named by the sha256 of its bytes as the
  # package names one (a draft no Kairomone path writes).
  def place_draft(doc)
    bytes = JSON.pretty_generate(doc) + "\n"
    sha = Digest::SHA256.hexdigest(bytes)
    FileUtils.mkdir_p(drafts_dir)
    File.write(File.join(drafts_dir, "#{sha}.json"), bytes, perm: 0o600)
    sha
  end

  def at_time(time)
    original = Time.method(:now)
    Time.define_singleton_method(:now) { time }
    yield
  ensure
    Time.define_singleton_method(:now, original)
  end

  # A second temporary host for the block; the first is the current one again after it.
  def on_another_host
    first = @host
    fresh_host
    (@other_hosts ||= []) << @host
    yield
  ensure
    @host = first
    KairosMcp.data_dir = first
  end

  # Spies on the rename that lists an individual (a staging directory moved
  # into kairomones/) and returns, for each, how many draft files existed then.
  def drafts_at_listing
    seen = []
    original = File.method(:rename)
    dir = drafts_dir
    File.define_singleton_method(:rename) do |from, to|
      listing_rename = File.basename(File.dirname(from.to_s)) == '.staging' && File.basename(File.dirname(to.to_s)) == 'kairomones'
      seen << Dir.glob(File.join(dir, '*.json')).length if listing_rename
      original.call(from, to)
    end
    yield
    seen
  ensure
    File.define_singleton_method(:rename, original)
  end

  def every_file
    Dir.glob(File.join(@host, '**', '*'), File::FNM_DOTMATCH).select { |f| File.file?(f) }.sort.to_h { |f| [f, File.binread(f)] }
  end

  # -- V2: propose ------------------------------------------------------------

  def test_propose_stores_a_draft_named_by_its_bytes_and_makes_nothing
    result = propose('popo', material_kind: 'instruction_mode', material_sha256: 'a' * 64)
    assert result['success'], result.inspect
    draft = result['draft']
    assert_match(/\A[0-9a-f]{64}\z/, draft)
    assert_equal ["#{draft}.json"], draft_files, 'one file per draft under kairomone-drafts/'
    bytes = File.binread(File.join(drafts_dir, "#{draft}.json"))
    assert_equal draft, Digest::SHA256.hexdigest(bytes), 'named by the sha256 of its bytes'
    doc = JSON.parse(bytes)
    assert_equal %w[listing_id material_kind material_sha256 profile proposed_at], doc.keys.sort
    assert_equal ['popo', POPO, 'instruction_mode', 'a' * 64], doc.values_at('listing_id', 'profile', 'material_kind', 'material_sha256'),
                 'the listing ID, the profile fields as given, the material kind and hash'
    assert_in_delta Time.now.to_f, Time.iso8601(doc['proposed_at']).to_f, 60, 'and the time'
    assert_equal [draft, 'popo', POPO, doc['proposed_at']], result.values_at('draft', 'listing_id', 'profile', 'proposed_at')
    assert_empty listing, 'a draft makes nothing'
    refute File.exist?(File.join(@host, 'kairomones', 'popo'))
    assert_equal draft, waiting_by_tool['draft']
  end

  def test_propose_judges_the_fields_as_creation_does
    cases = {
      'a listing ID that is no ID' => ['Popo', POPO, 'free_text', nil],
      'a control character in the name' => ['popo', POPO.merge('name' => "Po\u0007po"), 'free_text', nil],
      'a kind the vocabulary does not hold' => ['popo', POPO.merge('kind' => 'dragon'), 'free_text', nil],
      'a field a profile does not have' => ['popo', POPO.merge('profession' => 'Gardener'), 'free_text', nil],
      'a credential' => ['popo', POPO.merge('voice' => 'api_key=abcdefgh123'), 'free_text', nil],
      'a hash beside no material' => ['popo', POPO, 'none', 'b' * 64],
      'an unknown material kind' => ['popo', POPO, 'a_rumour', nil],
      'no profile at all' => ['popo', nil, 'free_text', nil]
    }
    cases.each do |label, (id, profile, kind, sha)|
      args = { 'kairomone' => id, 'profile' => profile, 'material_kind' => kind }
      args['material_sha256'] = sha if sha
      proposed = tool('Create', args.merge('command' => 'propose'))
      created = tool('Create', args)
      assert_equal false, proposed['success'], label
      assert_equal false, created['success'], label
      assert_equal created['error'], proposed['error'], "#{label}: refused in creation's own words"
    end
    assert_empty draft_files, 'nothing refused was stored'
    assert_empty listing
  end

  def test_propose_is_refused_while_host_governance_disables_or_locks_l2
    config = File.join(@host, 'skills', 'config.yml')
    { 'L2 disabled' => { 'enabled' => false, 'mutable' => true }, 'L2 locked' => { 'enabled' => true, 'mutable' => false } }.each do |label, l2|
      File.write(config, { 'layers' => { 'L1' => { 'enabled' => true, 'mutable' => true }, 'L2' => l2 } }.to_yaml)
      refused = propose('popo')
      assert_equal false, refused['success'], label
      assert_match(/Host governance disables or locks L2/, refused['error'], label)
      assert_empty draft_files, label
      assert_nil waiting_by_tool, label
    end
    File.delete(config)
    assert propose('popo')['success'], 'stored again once host governance lets L2 be written'
  end

  # -- V2: which draft waits ---------------------------------------------------

  def test_only_the_newest_draft_waits_and_for_a_day_at_most
    start = Time.utc(2026, 12, 17, 9, 0, 0)
    older = at_time(start) { propose('popo')['draft'] }
    newer = at_time(start + 60) { propose('kiki', profile: KIKI)['draft'] }
    at_time(start + 120) do
      assert_equal newer, waiting_by_tool['draft'], 'the newer draft waits'
      assert_equal newer, view.dig('creation_draft', 'draft')
      refused = tool('Create', { 'draft' => older })
      assert_equal false, refused['success'], 'an older draft never waits'
    end
    at_time(start + 60 + DAY) { assert_equal newer, waiting_by_tool['draft'], 'a day after it was stored it still waits' }
    at_time(start + 61 + DAY) do
      assert_nil waiting_by_tool, 'past a day nothing waits, the older draft not either'
      assert_nil view['creation_draft']
      refused = tool('Create', { 'draft' => newer })
      assert_equal false, refused['success'], 'and creating from it is refused'
      assert_match(/does not wait/, refused['error'])
    end
    assert_empty listing
    assert_equal ["#{newer}.json", "#{older}.json"].sort, draft_files, 'drafts that no longer wait stay on disk until a creation removes them'
  end

  def test_the_draft_stored_last_is_the_newest_even_when_the_clock_goes_back
    start = Time.utc(2026, 12, 17, 9, 0, 0)
    at_time(start) { propose('popo') }
    later = at_time(start - 3600) { propose('kiki', profile: KIKI) }
    still = at_time(start) { propose('lulu', profile: POPO.merge('name' => 'Lulu')) }
    at_time(start + 1) do
      assert_equal still['draft'], waiting_by_tool['draft'], 'a clock standing still or set back does not reorder the drafts'
    end
    assert_operator Time.iso8601(later['proposed_at']), :>, start
    assert_operator Time.iso8601(still['proposed_at']), :>, Time.iso8601(later['proposed_at'])
  end

  def test_a_draft_whose_listing_id_is_listed_never_waits
    create('momo')
    refused = propose('momo')
    assert_equal false, refused['success']
    assert_match(/momo is already listed on this host/, refused['error'])
    assert_empty draft_files
    # A draft of a listed ID is written by no Kairomone path; placed by hand, it never waits.
    sha = place_draft({ 'listing_id' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text', 'material_sha256' => nil,
                        'proposed_at' => Time.now.utc.iso8601(6) })
    assert_nil waiting_by_tool
    assert_nil view('momo')['creation_draft']
    made = tool('Create', { 'draft' => sha })
    assert_equal false, made['success']
    assert_equal ['momo'], listing, 'nothing more was made'
  end

  def test_a_file_that_does_not_read_as_a_draft_is_no_draft
    draft = propose('popo')['draft']
    later = (Time.now + 5).utc.iso8601(6)
    FileUtils.mkdir_p(drafts_dir)
    # Newer than the draft, but its name is not the sha256 of its bytes.
    File.write(File.join(drafts_dir, "#{'e' * 64}.json"), JSON.generate({ 'listing_id' => 'kiki', 'profile' => KIKI, 'proposed_at' => later }))
    # Named by its bytes, but holding no profile.
    place_draft({ 'listing_id' => 'kiki', 'proposed_at' => later })
    assert_equal draft, waiting_by_tool['draft']
    assert_equal draft, view.dig('creation_draft', 'draft')
  end

  # -- V2: creating from a draft ----------------------------------------------

  def test_creating_from_the_draft_makes_exactly_the_drafted_individual_and_again_is_refused
    profile = POPO.merge('name' => '  Popo  ', 'personality' => %w[好奇心旺盛 おだやか])
    at = Time.utc(2026, 12, 17, 9, 0, 0)
    made = at_time(at) do
      draft = propose('popo', profile: profile, material_kind: 'instruction_mode', material_sha256: 'c' * 64)['draft']
      result = tool('Create', { 'draft' => draft })
      assert_equal [true, true, draft], result.values_at('success', 'created', 'draft'), result.inspect
      result
    end
    assert_equal ['popo'], listing
    assert_equal({ 'listing_id' => 'popo', 'identity' => 'popo' }, made['kairomone'])
    assert_nil made['profession'], 'made, as every creation, without a profession'
    store = Kairomone::Instance.new(host_root: @host, kairomone: 'popo')
    from_draft = records(store, 'kairomone_profile').first
    # The same fields typed, on another host at the same moment, make the same profile.
    typed = on_another_host do
      at_time(at) do
        assert tool('Create', { 'kairomone' => 'popo', 'profile' => profile, 'material_kind' => 'instruction_mode', 'material_sha256' => 'c' * 64 })['created']
      end
      records(Kairomone::Instance.new(host_root: @host, kairomone: 'popo'), 'kairomone_profile').first
    end
    assert_equal typed, from_draft, 'that listing ID and that profile: the same profile piece and material record as typed'
    assert_equal %w[create instruction_mode] + ['c' * 64], from_draft.values_at('origin', 'material_kind', 'material_sha256')
    assert_equal 'Popo', store.name
    assert_empty draft_files, 'the draft is gone once the individual is made'

    again = tool('Create', { 'draft' => made['draft'] })
    assert_equal false, again['success'], 'creating from the same draft again is refused'
    assert_match(/does not wait.*Nothing was made.*kairomone_list/m, again['error'])
    assert_equal ['popo'], listing, 'never two'
  end

  def test_a_draft_that_is_not_the_waiting_one_is_refused_and_changes_nothing
    older = propose('popo')['draft']
    newer = propose('kiki', profile: KIKI)['draft']
    [older, 'f' * 64].each do |draft|
      refused = tool('Create', { 'draft' => draft })
      assert_equal false, refused['success'], draft
      assert_match(/does not wait: .*Nothing was made/, refused['error'])
    end
    ['F' * 64, 'f' * 63, 'popo', ''].each do |bad|
      assert_match(/draft must be a draft sha256/, tool('Create', { 'draft' => bad })['error'], bad.inspect)
    end
    assert_empty listing
    assert_equal newer, waiting_by_tool['draft'], 'the refusals left the waiting draft as it was'
    assert tool('Create', { 'draft' => newer })['created']
    assert_equal ['kiki'], listing
  end

  def test_a_draft_is_given_alone
    draft = propose('popo')['draft']
    { 'kairomone' => 'popo', 'profile' => POPO, 'material_kind' => 'free_text', 'material_sha256' => 'a' * 64 }.each do |key, value|
      refused = tool('Create', { 'draft' => draft, key => value })
      assert_equal false, refused['success'], key
      assert_match(/draft is given alone/, refused['error'], key)
    end
    %w[propose drafts].each do |command|
      refused = tool('Create', { 'command' => command, 'draft' => draft, 'kairomone' => 'kiki', 'profile' => KIKI })
      assert_match(/draft is given only to create/, refused['error'], command)
    end
    assert_match(/Expected propose, create or drafts/, tool('Create', { 'command' => 'make' })['error'])
    assert_match(/takes no profession/, tool('Create', { 'draft' => draft, 'profession' => CRAFT.merge('name' => 'Gardener') })['error'])
    assert_empty listing
    assert_equal [draft], [waiting_by_tool['draft']], 'every refusal left the draft waiting'
  end

  # Waiting is decided again under the registry lock: a creation that holds
  # the lock while a press on the draft waits for it takes the draft away.
  def test_creating_from_a_draft_decides_again_under_the_registry_lock
    draft = propose('popo')['draft']
    holder = Kairomone::Host.new(host_root: @host)
    inside = Queue.new
    release = Queue.new
    assembler = Thread.new do
      holder.with_registry_lock do
        inside << true
        release.pop
        holder.assemble('alpha') { |s| s.open_new!(identity: 'alpha', origin: 'create', listing_id: 'alpha', name: 'Alpha') }
      end
    end
    inside.pop
    assert_equal draft, waiting_by_tool['draft'], 'read without the lock, the draft still waits'
    creator = Thread.new { tool('Create', { 'draft' => draft }) }
    sleep 0.3
    assert creator.alive?, 'creating from the draft waits for the registry lock'
    release << true
    assembler.join
    result = creator.value
    assert_equal false, result['success'], 'the other creation removed the draft; the press makes nothing'
    assert_equal ['alpha'], listing
  ensure
    release&.push(true)
    assembler&.join
    creator&.join
  end

  # -- V2: every creation removes the drafts -----------------------------------

  # From the implementation review's audit of the tests: a creation that removed only the waiting draft passed every
  # case, because each case held one draft when its creation ran. Every draft goes, the older ones too, and the
  # newest goes last, so that a removal cut short never leaves an older draft waiting in its place.
  def test_a_creation_removes_every_draft_the_older_ones_too_and_the_newest_last
    older = propose('popo')['draft']
    newer = propose('kiki', profile: KIKI)['draft']
    assert_equal [older, newer].map { |sha| "#{sha}.json" }.sort, draft_files, 'fixture: two drafts stored, the newer one waiting'
    assert_equal newer, waiting_by_tool['draft']
    removed = []
    original = File.method(:delete)
    File.define_singleton_method(:delete) do |*paths|
      removed.concat(paths.map { |path| File.basename(path.to_s) }.grep(/\A[0-9a-f]{64}\.json\z/))
      original.call(*paths)
    end
    begin
      assert tool('Create', { 'kairomone' => 'momo', 'profile' => PROFILE.merge('name' => 'Momo'), 'material_kind' => 'free_text' })['created']
    ensure
      File.define_singleton_method(:delete, original)
    end
    assert_equal ["#{older}.json", "#{newer}.json"], removed, 'the older draft goes first and the newest last'
    assert_empty draft_files, 'every draft is gone, not only the one that waited'
    assert_nil waiting_by_tool, 'none waits'
    refused = tool('Create', { 'draft' => older })
    assert_equal false, refused['success'], 'and the older draft makes nobody'
    assert_equal %w[momo], Kairomone::Host.new(host_root: @host).listing.map { |l| l[:listing_id] }, 'one individual, the one the owner made'
  end

  def test_every_creation_path_removes_the_drafts_before_it_lists_its_individual
    propose('popo')
    assert_equal [0], drafts_at_listing { Kairomone::Instance.new(bind: false).init(kairomone_id: 'alpha', display_name: 'Alpha') }, 'init'
    assert_empty draft_files
    propose('popo')
    typed = drafts_at_listing { assert tool('Create', { 'kairomone' => 'beta', 'profile' => PROFILE.merge('name' => 'Beta'), 'material_kind' => 'free_text' })['created'] }
    assert_equal [0], typed, 'the typed create'
    assert_empty draft_files
    alpha = Kairomone::Instance.new(host_root: @host, kairomone: 'alpha')
    beta = Kairomone::Instance.new(host_root: @host, kairomone: 'beta')

    alpha.create_knowledge(id: 'tea', title: 'Tea', content: 'Green tea is steamed.')
    preview = alpha.exchange_preview(include: %w[owner_written])
    out = alpha.exchange_export(file_sha256: preview[:file_sha256])
    inbox = File.join(@host, 'kairomone-inbox')
    FileUtils.mkdir_p(inbox)
    FileUtils.cp(out[:path], File.join(inbox, out[:file]))
    propose('popo')
    assert_equal [0], drafts_at_listing { assert Kairomone::Host.new.import_exchange(file: out[:file], listing_id: 'guest')[:imported] }, 'import'
    assert_empty draft_files

    beta.create_knowledge(id: 'fern', title: 'Ferns', content: 'Ferns spread by spores.')
    host = Kairomone::Host.new
    first = host.fusion_material(parents: %w[alpha beta])
    items = first[:items] + (2..first[:pages]).flat_map { |n| host.fusion_material(parents: %w[alpha beta], page: n)[:items] }
    fern = items.find { |i| i['item'] == 'entry' && i['parent'] == 'beta' && i['id'] == 'fern' }
    plan = host.fusion_propose(parents: %w[alpha beta], child: 'pip', profile: PROFILE.merge('name' => 'Pip'), heads: first[:heads],
                               candidates: %w[Gardener Herbalist Forager].map { |n| CRAFT.merge('name' => n) },
                               entries: [{ 'id' => 'fern', 'mode' => 'keep', 'sources' => [{ 'parent' => 'beta', 'entry_id' => 'fern', 'sha256' => fern['sha256'] }] }])
    propose('popo')
    assert_equal [0], drafts_at_listing { assert host.fusion_accept(plan: plan[:plan], candidate: 0)[:fused] }, 'fusion'
    assert_empty draft_files

    backup = alpha.create_backup
    propose('popo')
    assert_equal [0], drafts_at_listing { assert alpha.restore_backup(file: backup[:file], target_id: 'twin')[:restored] }, 'restore'
    assert_empty draft_files
    FileUtils.cp(File.join(alpha.root, 'backups', backup[:file]), inbox)
    propose('popo')
    restored = drafts_at_listing do
      result = tool('Backup', { 'command' => 'restore_new', 'file' => backup[:file], 'identity' => 'alpha', 'target_id' => 'copy' })
      assert result['success'], result.inspect
    end
    assert_equal [0], restored, 'restore_new'
    assert_empty draft_files

    draft = propose('popo')['draft']
    assert_equal [0], drafts_at_listing { assert tool('Create', { 'draft' => draft })['created'] }, 'a creation from the draft'
    assert_empty draft_files
    assert_equal %w[alpha beta copy guest pip popo twin], listing
  end

  def test_an_assembly_that_fails_at_its_listing_loses_the_drafts_and_lists_nothing
    propose('popo')
    original = File.method(:rename)
    File.define_singleton_method(:rename) do |from, to|
      raise Errno::EIO, 'power cut at the listing' if File.basename(File.dirname(from.to_s)) == '.staging'

      original.call(from, to)
    end
    begin
      result = tool('Create', { 'kairomone' => 'beta', 'profile' => PROFILE.merge('name' => 'Beta'), 'material_kind' => 'free_text' })
    ensure
      File.define_singleton_method(:rename, original)
    end
    assert_equal false, result['success']
    assert_empty listing
    assert_empty draft_files, 'the draft is lost, never left beside an individual'
    assert_nil waiting_by_tool
  end

  # -- V2: the view and the tool ------------------------------------------------

  def test_the_view_and_the_tool_read_the_waiting_draft_by_one_rule
    agree = lambda do |label|
      waiting = waiting_by_tool
      shown = view['creation_draft']
      if waiting.nil?
        assert_nil shown, label
      else
        named = { 'draft' => waiting['draft'], 'listing_id' => waiting['listing_id'], 'name' => waiting.dig('profile', 'name').strip,
                  'kind_label' => waiting.dig('profile', 'kind_label').to_s.strip }
        assert_equal named, shown, label
      end
    end
    agree.call('nothing proposed')
    older = propose('popo')['draft']
    agree.call('one draft')
    newer = propose('kiki', profile: KIKI.merge('name' => ' Kiki '))['draft']
    agree.call('a newer draft')
    tool('Create', { 'draft' => older })
    agree.call('after the older draft was refused')
    at_time(Time.now + DAY + 1) { agree.call('a day later') }
    tool('Create', { 'draft' => newer })
    agree.call('after the creation')

    # Both read through Host#waiting_draft: a rule changed there is the rule of both.
    fixed = { 'draft' => 'c' * 64, 'listing_id' => 'zed', 'profile' => { 'name' => 'Zed', 'kind_label' => 'Owl' },
              'material_kind' => 'none', 'material_sha256' => nil, 'proposed_at' => Time.now.utc.iso8601(6) }
    Kairomone::Host.alias_method(:checked_waiting_draft, :waiting_draft)
    Kairomone::Host.define_method(:waiting_draft) { fixed }
    begin
      assert_equal 'c' * 64, waiting_by_tool['draft']
      assert_equal({ 'draft' => 'c' * 64, 'listing_id' => 'zed', 'name' => 'Zed', 'kind_label' => 'Owl' }, view['creation_draft'])
    ensure
      Kairomone::Host.alias_method(:waiting_draft, :checked_waiting_draft)
      Kairomone::Host.remove_method(:checked_waiting_draft)
    end
  end

  def test_the_payload_carries_the_draft_whether_or_not_anyone_is_listed
    payload = view
    assert payload.key?('creation_draft')
    assert_nil payload['creation_draft'], 'none waits: null'
    draft = propose('popo')['draft']
    before = every_file
    payload = view
    assert_equal before, every_file, 'reading the view writes nothing'
    assert_nil payload['shown'], 'nobody is listed'
    assert_equal({ 'draft' => draft, 'listing_id' => 'popo', 'name' => 'Popo', 'kind_label' => '子ぎつね' }, payload['creation_draft'])
    refute payload.key?('error')

    create('momo')
    assert_nil view('momo')['creation_draft'], 'the creation removed the draft'
    draft = propose('popo')['draft']
    payload = view('momo')
    assert_equal 'momo', payload['shown']
    assert_equal({ 'draft' => draft, 'listing_id' => 'popo', 'name' => 'Popo', 'kind_label' => '子ぎつね' }, payload['creation_draft'],
                 'whoever is shown')

    # A draft that cannot be read is said, and the rest of the payload still comes.
    Kairomone::Host.alias_method(:checked_waiting_draft, :waiting_draft)
    Kairomone::Host.define_method(:waiting_draft) { raise Kairomone::Error, 'unreadable drafts' }
    begin
      [nil, 'momo'].each do |shown|
        broken = view(shown)
        assert_nil broken['creation_draft']
        assert_match(/The creation draft could not be read: unreadable drafts/, broken['error'])
        assert_equal 'momo', broken['shown']
        refute_nil broken['status']
      end
    ensure
      Kairomone::Host.alias_method(:waiting_draft, :checked_waiting_draft)
      Kairomone::Host.remove_method(:checked_waiting_draft)
    end
  end

  def test_the_typed_create_path_is_unchanged
    args = { 'kairomone' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text' }
    made = tool('Create', args)
    assert_equal [true, true], made.values_at('success', 'created'), made.inspect
    assert_equal %w[created kairomone profession profile success], made.keys.sort, 'the result names what it named before'
    assert_nil made['profession']
    again = tool('Create', args.merge('command' => 'create'))
    assert_equal [true, false, true], again.values_at('success', 'created', 'preserved'), 'a retry finds the Kairomone it made, as before'
    refused = tool('Create', args.merge('kairomone' => 'other', 'profession' => CRAFT.merge('name' => 'Gardener')))
    assert_match(/kairomone_create takes no profession/, refused['error'])
    assert_equal ['momo'], listing
  end

  # -- V8 ---------------------------------------------------------------------

  def test_every_starter_trait_has_a_japanese_name_and_no_two_share_one
    data = JSON.parse(File.read(File.join(PACKAGE, 'templates', 'characters.json')))
    words = data['kinds'].flat_map { |k| Array(k.dig('starter', 'personality')) + Array(k.dig('starter', 'interests')) }.uniq
    names = data['trait_labels'].transform_values { |v| v['ja'] }
    assert_equal 39, words.length, 'the starters name 39 words'
    assert_equal words.sort, names.keys.sort, 'a name for every word a starter lists, and for no other'
    assert_equal names.length, names.values.uniq.length, 'no two words share a name'
    names.each { |word, name| assert_match(/\A[\p{Han}\p{Hiragana}\p{Katakana}ー]+\z/, name, word) }
    assert_equal TRAIT_NAMES, names, 'the names agreed'
  end

  def test_the_view_hands_each_trait_as_its_word_and_name
    kinds = Kairomone::Console::View.kinds
    assert_equal Kairomone::Vocabulary.characters.map { |k| k['kind'] }, kinds.map { |k| k['kind'] }
    kinds.each do |kind|
      starter = Kairomone::Vocabulary.characters.find { |c| c['kind'] == kind['kind'] }['starter']
      assert_equal starter['personality'] + starter['interests'], kind['traits'].map { |t| t['word'] }, kind['kind']
      kind['traits'].each do |trait|
        assert_equal %w[label word], trait.keys.sort
        assert_equal TRAIT_NAMES.fetch(trait['word']), trait['label'], trait['word']
      end
    end
    assert_equal '動物', kinds.find { |k| k['kind'] == 'animal' }['label'], 'the kind keeps its Japanese label'
    assert_equal JSON.parse(JSON.generate(kinds)), view['kinds'], 'the payload hands the page the same'
  end

  # -- The companion's rules name what the page sends ---------------------------

  def test_the_skill_text_names_the_four_answer_texts_the_drafts_and_typed_consent
    skill = File.read(File.join(PACKAGE, 'plugin', 'SKILL.md')).gsub(/\s*\n\s*/, ' ')
    ['新しい Kairomone の案 {draft}（識別子: {id}）を受け入れて作って', 'Kairomone {kid} の絵の案 {proposal} を受け入れる',
     'Kairomone {kid} の{プロフィール|職業|スキル}の案 {proposal} を受け入れる',
     'Kairomone {kid} の職業の候補（offer {offer}）の {N} 番目を選ぶ'].each { |text| assert_includes skill, text }
    assert_includes skill, '`kairomone-drafts/`', 'among the places no tool may reach by other means'
    assert_match(/passed as `index` N − 1/, skill)
    assert_match(/Consent to remember a conversation is never a button/, skill)
    assert_match(/When you see a learning run end — by its count, the owner's stop, its end time or a refusal — read `kairomone_profession status`/, skill)
    # From the implementation review's audit of the tests: the sentences that keep the companion to the item and the
    # individual an answer text names, and the unasked offer of the operator's ruling, were pinned by no case.
    ['offer them in that same turn without being asked',
     'With any other words of the owner in the same message, act on those words as typed and ask before accepting',
     'if the ID line names another, do nothing and say so',
     'an item that is not listed there with `state: "waiting"` is not acted on',
     'with the identifiers the text names and never with one read elsewhere',
     'given alone (no `kairomone`, although the ID line names one)',
     'if the draft that waits is not the one the text names, say so before showing it'].each { |sentence| assert_includes skill, sentence }
    # The operator's ruling at the hands-on check of 2026-12-18: a profession's name is short, and what it studies
    # goes into its description. The three examples are the operator's own.
    ['Give each profession a short name: in Japanese three to five characters (for example 哲学者, 観察天使, 心の語り部), ' \
     'in another language one or two words.',
     'What it studies and how it works goes into the description, not the name.'].each { |sentence| assert_includes skill, sentence }
    assert_match(/Never tell the owner when a branch comes/, TOOLS::Profession.new(nil).description, 'the tool sentence stays as it is')
  end
end
