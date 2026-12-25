# frozen_string_literal: true

# Conversation memories (update of 2026-12-24, log/kairomone_update_20261224/design/PROGRAM.md, stream "memory"):
# the owner sees what is kept of their conversations and deletes one of them, whatever the switch says and whatever
# stopped the deletion before; the text earns nothing afterwards; a Kairomone made here starts with the switch on,
# and one that was imported, fused, restored or lives already keeps its own. The other two gates, typed consent for
# the conversation and approval of the text, are the companion's rules and stay. All data is synthetic and confined
# to temporary hosts.
#
# Piece "xp" of the same update: keeping a summary earns 5 points, at most once a day, and its text still counts
# nowhere. Three cases below take that into account; the day is fixed where two summaries are kept.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'
require_relative 'templates/skillsets/kairomone/lib/kairomone/console'

class KairomoneMemoriesTest < Minitest::Test
  include Kairomone09Support

  PACKAGE = File.expand_path('templates/skillsets/kairomone', __dir__)
  TEXT = 'The owner grows moss on the north wall.'

  def remember(store, id = 'mem_one', text = TEXT, revision: 1)
    store.remember_companion(request_id: id, conversation_id: 'cc_one', message_ids: ["#{id}_m1"], consent_revision: revision,
                             summary: text, memory_enabled: true)
  end

  def companion(command, arguments = {}, id = 'momo')
    tool('Companion', { 'kairomone' => id, 'command' => command, 'arguments' => arguments })
  end

  def state_path(store) = File.join(store.root, 'companion/state.json')
  def state_of(store) = JSON.parse(File.read(state_path(store)))
  def receipt(store, id = 'mem_one') = state_of(store)['memories'][id]
  def folder(store, id = 'mem_one') = File.join(store.root, 'context/kairomone_chat', "chat_#{Digest::SHA256.hexdigest(id)[0, 40]}")
  def view(id = 'momo') = JSON.parse(JSON.generate(Kairomone::Console::View.payload(@host, id)))
  def l2(enabled: true, mutable: true)
    File.write(File.join(@host, 'skills/config.yml'),
               { 'layers' => { 'L1' => { 'enabled' => true, 'mutable' => true }, 'L2' => { 'enabled' => enabled, 'mutable' => mutable } } }.to_yaml)
  end

  # The nth call of a method on an object is where the process stops.
  class Stopped < StandardError; end

  def stopping(object, method, nth: 1)
    original = object.method(method)
    calls = 0
    object.define_singleton_method(method) do |*args, **kwargs, &block|
      calls += 1
      raise Stopped, method.to_s if calls == nth

      original.call(*args, **kwargs, &block)
    end
    yield
  ensure
    object.singleton_class.send(:remove_method, method)
    object.define_singleton_method(method, original) if [File, Dir].include?(object)
  end

  # -- Seeing them ---------------------------------------------------------------

  def test_the_saved_memories_are_listed_newest_first_with_their_text_and_the_id_forget_takes
    store = create
    12.times { |i| remember(store, "mem_#{i}", "Summary number #{i}") }
    # The receipts carry the second they were made in; these are given minutes.
    state = state_of(store)
    state['memories'].each_value.with_index { |m, i| m['at'] = format('2026-12-24T10:%02d:00Z', i) }
    File.write(state_path(store), JSON.generate(state))
    first = companion('memories')
    assert_equal [true, 12, 1, 2, true], first.values_at('success', 'count', 'page', 'pages', 'memory_enabled')
    assert_equal (2..11).to_a.reverse.map { |i| ["mem_#{i}", "Summary number #{i}"] }, first['memories'].map { |m| m.values_at('request_id', 'text') }
    assert_equal ['2026-12-24T10:11:00Z', 'cc_one', 'Summary number 11'.bytesize, 'completed'], first['memories'].first.values_at('at', 'conversation_id', 'bytes', 'state')
    assert_equal %w[mem_1 mem_0], companion('memories', 'page' => 2)['memories'].map { |m| m['request_id'] }
    assert_equal false, companion('memories', 'page' => 0)['success']
    several = create('pip')
    assert several
    assert_equal true, tool('Companion', { 'command' => 'memories' })['several'], 'a read without a name returns the list'
    assert_equal false, tool('Companion', { 'command' => 'forget', 'arguments' => { 'request_id' => 'mem_0' } })['success'], 'a deletion must name its Kairomone'
  end

  def test_the_console_view_carries_the_memories_and_one_that_cannot_be_read_hides_no_other
    store = create
    assert_equal({ 'count' => 0, 'list' => [] }, view['memories'], 'none is known to be none')
    remember(store)
    remember(store, 'mem_two', 'The owner likes ferns.')
    payload = view
    assert_equal 2, payload.dig('memories', 'count')
    assert_equal [%w[at request_id state text]], payload.dig('memories', 'list').map { |m| m.keys.sort }.uniq
    assert_equal [TEXT, 'The owner likes ferns.'], payload.dig('memories', 'list').map { |m| m['text'] }.sort
    assert_nil payload['error']
    # Changed by hand, one makes the whole status fail: it is still listed, without a text, and can still be deleted.
    path = Dir[File.join(folder(store), '*.md')].first
    File.write(path, File.read(path).sub('moss', 'gold'))
    broken = view
    assert broken.dig('status', 'error'), 'fixture: the status fails'
    assert_equal [nil, 'The owner likes ferns.'], broken.dig('memories', 'list').map { |m| m['text'] }.sort_by(&:to_s)
    assert store.forget_companion_memory(request_id: 'mem_one')[:forgotten]
    assert_nil view.dig('status', 'error'), 'and the status is whole again'
    File.write(state_path(store), '{')
    assert_nil view['memories'], 'not read is not none'
    assert_match(/memories could not be read/, view['error'])
  end

  # Damaged in a way core cannot parse or open, a summary raises where a changed one only fails its hash.
  def test_a_summary_core_cannot_read_hides_no_other_and_can_be_deleted_from_what_is_listed
    damage = { 'bytes that are not UTF-8' => ->(path) { File.binwrite(path, "\xff\xfe garbage".b) },
               'broken front matter' => ->(path) { File.write(path, "---\nname: [\n---\nx") },
               'a file that cannot be opened' => ->(path) { File.chmod(0, path) } }
    store = create
    remember(store, 'mem_good', 'The owner likes ferns.')
    damage.each_with_index do |(what, harm), i|
      id = "mem_#{i}"
      remember(store, id, "Summary #{i}")
      harm.call(File.join(folder(store, id), "#{File.basename(folder(store, id))}.md"))
      expected = { 'mem_good' => 'The owner likes ferns.', id => nil }
      page = view
      assert_equal expected, page.dig('memories', 'list').to_h { |m| m.values_at('request_id', 'text') }, "#{what}: the page"
      refute_match(/memories could not be read/, page['error'].to_s, what)
      listed = companion('memories')
      assert_equal [true, expected], [listed['success'], listed['memories'].to_h { |m| m.values_at('request_id', 'text') }], "#{what}: the command"
      assert companion('forget', 'request_id' => id)['forgotten'], what
      assert_nil view.dig('status', 'error'), "#{what}: the status is whole again"
    end
  end

  def test_the_console_view_carries_the_newest_fifty_and_says_how_many_there_are
    store = create
    51.times { |i| remember(store, "mem_#{i}", "Summary #{i}") }
    state = state_of(store)
    state['memories'].each_value.with_index { |m, i| m['at'] = (Time.utc(2026, 1, 1) + i * 60).iso8601 }
    File.write(state_path(store), JSON.generate(state))
    memories = view['memories']
    assert_equal [51, (1..50).to_a.reverse.map { |i| "mem_#{i}" }], [memories['count'], memories['list'].map { |m| m['request_id'] }]
  end

  # -- Deleting one --------------------------------------------------------------

  def test_forget_deletes_the_text_keeps_the_receipt_and_says_what_it_does_not_reach
    store = create
    remember(store)
    remember(store, 'mem_two', 'The owner likes ferns.')
    done = companion('forget', 'request_id' => 'mem_one')
    assert_equal [true, true, false, 1], done.values_at('success', 'forgotten', 'preserved', 'memory_count')
    assert_match(/backup made earlier still holds the text/, done['remains'])
    assert_match(/Claude Code keeps its own transcript/, done['remains'])
    assert_equal 'momo', done.dig('kairomone', 'listing_id')
    refute File.exist?(folder(store))
    assert_empty Dir.glob(File.join(store.root, '**', '*'), File::FNM_DOTMATCH).select { |f| File.file?(f) && File.binread(f).include?('north wall') }, 'no file of this Kairomone holds the text'
    assert_equal 'cancelled', receipt(store)['state']
    assert_equal ['mem_two'], companion('memories')['memories'].map { |m| m['request_id'] }
    refute(store.companion_context(query: 'moss north wall')[:references].any? { |r| r[:content].include?('north wall') })
    status = store.status
    assert_nil status[:error]
    assert_equal 1, status[:chat_memory][:count]
    assert store.create_backup[:verified]
    assert_equal true, companion('forget', 'request_id' => 'mem_one')['preserved'], 'asked again, it is already gone'
    assert_match(/Unknown memory request/, companion('forget', 'request_id' => 'never')['error'])
  end

  def test_forget_works_while_memory_is_off_and_while_it_is_revoked_and_not_while_the_host_locks_l2
    store = create
    %w[one two three].each { |n| remember(store, "mem_#{n}", "Summary #{n}") }
    store.configure_companion(request_id: 'off', expected_revision: 1, memory_enabled: false)
    assert companion('forget', 'request_id' => 'mem_one')['forgotten']
    store.configure_companion(request_id: 'on', expected_revision: 2, memory_enabled: true)
    store.revoke_companion_memory
    assert companion('forget', 'request_id' => 'mem_two')['forgotten']
    assert_equal false, companion('memories')['memory_enabled'], 'deleting does not turn it on again'
    l2(mutable: false)
    assert_match(/locks L2/, companion('forget', 'request_id' => 'mem_three')['error'])
    assert_equal 'completed', receipt(store, 'mem_three')['state'], 'and nothing was begun'
  end

  # Every point at which the process can stop: before the first write, before the file goes, between the file and its
  # folder, and before the last write. Asked again, the deletion is finished.
  def test_a_deletion_stopped_anywhere_is_finished_by_the_next_one
    store = create
    stops = { 'before the first write' => [store, :save_companion, 1, 'completed', true, true],
              'before the file goes' => [File, :unlink, 1, 'reserved', true, true],
              'between the file and its folder' => [Dir, :rmdir, 1, 'reserved', false, true],
              'before the last write' => [store, :save_companion, 2, 'reserved', false, false] }
    stops.each_with_index do |(where, (object, method, nth, state, file, dir)), i|
      id = "mem_#{i}"
      remember(store, id, "Summary #{i}")
      assert_raises(Stopped, where) { stopping(object, method, nth: nth) { store.forget_companion_memory(request_id: id) } }
      assert_equal [state, file, dir], [receipt(store, id)['state'], !Dir[File.join(folder(store, id), '*.md')].empty?, Dir.exist?(folder(store, id))], "fixture: #{where}"
      listed = view.dig('memories', 'list')
      assert_equal [id], listed.map { |m| m['request_id'] }, "#{where}: the page still lists it, so the owner can ask again"
      again = store.forget_companion_memory(request_id: id)
      assert_equal [true, true, 0], again.values_at(:success, :forgotten, :memory_count), where
      assert_equal ['cancelled', false], [receipt(store, id)['state'], Dir.exist?(folder(store, id))], where
      assert_nil store.status[:error], where
      assert store.create_backup[:verified], where
    end
  end

  # Core writes an entry through a temporary file beside it; a process that ended there leaves part of the text.
  def test_what_an_interrupted_save_left_is_deleted_and_a_strange_file_is_not
    store = create
    remember(store)
    state = state_of(store)
    state['memories']['mem_one']['state'] = 'reserved'
    File.write(state_path(store), JSON.generate(state))
    file = Dir[File.join(folder(store), '*.md')].first
    File.rename(file, "#{file}.tmp.123.0a1b2c3d")
    assert store.forget_companion_memory(request_id: 'mem_one')[:forgotten]
    refute File.exist?(folder(store))
    remember(store, 'mem_two', 'Another summary')
    strange = File.join(folder(store, 'mem_two'), 'my own notes.txt')
    File.write(strange, 'mine')
    assert_match(/manual recovery/, companion('forget', 'request_id' => 'mem_two')['error'])
    assert_equal ['completed', 'mine'], [receipt(store, 'mem_two')['state'], File.read(strange)], 'nothing was begun'
  end

  def test_a_deleted_text_earns_nothing_and_its_request_is_not_replayed
    store = create
    store.define_singleton_method(:chat_day) { '2026-12-24' }
    remember(store)
    store.forget_companion_memory(request_id: 'mem_one')
    before = store.progression_status[:total_xp]
    store.observe(id: 'copy', title: 'Copy', content: TEXT)
    store.create_knowledge(id: 'copy_l1', title: 'Copy', content: TEXT)
    assert_equal before, store.progression_status[:total_xp]
    assert_match(/Cancelled summary requires a new request/, assert_raises(Kairomone::Error) { remember(store) }.message)
    assert remember(store, 'mem_again')[:success], 'a new request with the owner\'s consent may keep it again'
    assert_equal before, store.progression_status[:total_xp]
  end

  def test_an_earlier_backup_still_holds_a_deleted_memory_as_the_result_says
    store = create
    remember(store)
    backup = store.create_backup
    store.forget_companion_memory(request_id: 'mem_one')
    store.restore_backup(file: backup[:file], target_id: 'twin')
    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'twin')
    assert_equal [TEXT], twin.companion_memories[:memories].map { |m| m[:text] }
    assert_equal 0, store.companion_memories[:count]
  end

  # -- Full receipts -------------------------------------------------------------

  # Fills the state with cancelled receipts, as remember and forget leave them, one minute apart.
  def full_state(store, count = 200)
    state = state_of(store)
    count.times do |i|
      id = "old_#{i}"
      sha = Digest::SHA256.hexdigest("Old summary #{i}")
      state['memories'][id] = { 'id' => "chat_#{Digest::SHA256.hexdigest(id)[0, 40]}", 'conversation_id' => 'cc_old', 'message_ids' => ['m1'],
                                'consent_revision' => 1, 'sha256' => sha, 'request_hash' => Digest::SHA256.hexdigest(JSON.generate(['cc_old', ['m1'], 1, sha])),
                                'at' => (Time.utc(2026, 1, 1) + i * 60).iso8601, 'state' => 'cancelled', 'preexisting_content' => false }
    end
    File.write(state_path(store), JSON.generate(state))
  end

  def test_with_the_receipts_full_the_oldest_deleted_one_makes_room_and_what_it_guarded_stays_guarded
    store = create
    full_state(store)
    assert remember(store)[:success]
    xp = store.progression_status[:total_xp] # with the points for keeping this one
    memories = state_of(store)['memories']
    assert_equal [200, false, true, 'completed'], [memories.length, memories.key?('old_0'), memories.key?('old_1'), memories['mem_one']['state']]
    dropped = records(store, 'kairomone_chat_dropped')
    assert_equal [{ 'type' => 'kairomone_chat_dropped', 'request_id' => 'old_0', 'sha256' => Digest::SHA256.hexdigest('Old summary 0'), 'xp_excluded' => true }], dropped
    store.observe(id: 'copy', title: 'Copy', content: 'Old summary 0')
    assert_equal xp, store.progression_status[:total_xp], 'the dropped one\'s text still earns nothing'
    assert_match(/Cancelled summary requires a new request/, assert_raises(Kairomone::Error) { remember(store, 'old_0', 'Old summary 0') }.message)
    # A stop between the record and the settings leaves the same receipt to go next, recorded once.
    assert_raises(Stopped) { stopping(store, :save_companion) { remember(store, 'mem_two', 'Second') } }
    assert remember(store, 'mem_two', 'Second')[:success]
    assert_equal %w[old_0 old_1], records(store, 'kairomone_chat_dropped').map { |r| r['request_id'] }
    assert_nil store.status[:error]
    assert store.create_backup[:verified]
  end

  # A text that was an ordinary entry before it was remembered had earned its points; deleting the memory, and later
  # its receipt, takes none of them away.
  def test_a_dropped_receipt_takes_no_points_the_owner_had_earned
    store = create
    store.observe(id: 'moss', title: 'Moss', content: TEXT)
    earned = store.progression_status[:total_xp]
    assert_operator earned, :>, 0, 'fixture: the entry earned something'
    remember(store)
    assert_equal true, receipt(store)['preexisting_content'], 'fixture'
    store.forget_companion_memory(request_id: 'mem_one')
    full_state(store, 199)
    state = state_of(store)
    state['memories']['mem_one']['at'] = '2025-01-01T00:00:00Z' # the oldest, so the next to go
    File.write(state_path(store), JSON.generate(state))
    assert_equal earned, store.progression_status[:total_xp]
    assert remember(store, 'mem_two', 'Second')[:success]
    assert_equal [{ 'type' => 'kairomone_chat_dropped', 'request_id' => 'mem_one', 'sha256' => Digest::SHA256.hexdigest(TEXT), 'xp_excluded' => false }],
                 records(store, 'kairomone_chat_dropped')
    assert_equal earned + 5, store.progression_status[:total_xp], 'what was earned stays earned, beside the 5 for keeping the second'
  end

  def test_with_the_receipts_full_and_none_deleted_the_limit_is_said_and_deleting_makes_room
    store = create
    full_state(store)
    state = state_of(store)
    state['memories'].each { |id, m| m['state'] = 'reserved' unless id == 'none' }
    File.write(state_path(store), JSON.generate(state))
    assert_match(/Chat memory limit reached/, assert_raises(Kairomone::Error) { remember(store) }.message)
    store.forget_companion_memory(request_id: 'old_7')
    assert remember(store)[:success]
    refute state_of(store)['memories'].key?('old_7')
  end

  # -- The switch from birth -----------------------------------------------------

  def switch(store) = [store.companion_status[:companion]['memory_enabled'], store.companion_status[:companion]['revision']]

  def test_a_kairomone_made_here_starts_with_the_switch_on_as_a_real_first_revision
    tool('Init', { 'kairomone_id' => 'first', 'display_name' => 'First' })
    first = Kairomone::Instance.new(host_root: @host, kairomone: 'first')
    made = create('momo')
    draft = tool('Create', { 'command' => 'propose', 'kairomone' => 'pip', 'profile' => PROFILE.merge('name' => 'Pip') })['draft']
    assert tool('Create', { 'draft' => draft })['created']
    pip = Kairomone::Instance.new(host_root: @host, kairomone: 'pip')
    [first, made, pip].each do |store|
      assert_equal [true, 1], switch(store), store.listing_id
      history = store.companion_history[:history]
      assert_equal [['birth_memory_on', true]], history.map { |h| [h['request_id'], h['settings']['memory_enabled']] }
      assert_empty records(store, 'kairomone_companion'), 'the switch adds no ledger record'
      assert_equal 0, store.companion_memories[:count], 'and keeps nothing by itself'
      assert store.create_backup[:verified]
    end
    # The switch is only the first gate: no consent revision, or an old one, still keeps nothing.
    assert_raises(Kairomone::Error) { remember(made, revision: 0) }
    assert_raises(Kairomone::Error) { made.remember_companion(request_id: 'x', conversation_id: 'c', message_ids: %w[m1], consent_revision: 1, summary: TEXT) }
    # A retry of the creation finds it, and settings changed since stay.
    made.configure_companion(request_id: 'off', expected_revision: 1, memory_enabled: false)
    again = tool('Create', { 'kairomone' => 'momo', 'profile' => PROFILE, 'material_kind' => 'free_text' })
    assert_equal true, again['preserved']
    assert_equal [false, 2], switch(made)
  end

  def test_creation_still_works_while_the_host_locks_or_disables_l2
    { 'locked' => { mutable: false }, 'disabled' => { enabled: false } }.each do |id, rule|
      l2(**rule)
      assert_equal [false, 0], switch(create(id)), id
    end
  end

  def test_the_one_constant_turns_the_start_off_again
    host = Kairomone::Host
    host.send(:remove_const, :MEMORY_FROM_BIRTH)
    host.const_set(:MEMORY_FROM_BIRTH, false)
    assert_equal [false, 0], switch(create)
  ensure
    host.send(:remove_const, :MEMORY_FROM_BIRTH)
    host.const_set(:MEMORY_FROM_BIRTH, true)
  end

  def test_imported_fused_restored_and_living_ones_keep_their_own_switch
    living = make('alpha') # as it was made before the switch came with birth
    assert_equal [false, 0], switch(living)
    living.create_knowledge(id: 'tea', title: 'Tea', content: 'Green tea is steamed.')
    momo = create('momo')
    momo.create_knowledge(id: 'moss', title: 'Moss', content: 'Moss holds water.')
    momo.configure_companion(request_id: 'off', expected_revision: 1, memory_enabled: false)
    momo.restore_backup(file: momo.create_backup[:file], target_id: 'twin')
    assert_equal [false, 2], switch(Kairomone::Instance.new(host_root: @host, kairomone: 'twin')), 'restored'
    preview = living.exchange_preview(include: %w[owner_written])
    out = living.exchange_export(file_sha256: preview[:file_sha256])
    FileUtils.mkdir_p(File.join(@host, 'kairomone-inbox'))
    FileUtils.cp(File.join(@host, 'kairomone-outbox', out[:file]), File.join(@host, 'kairomone-inbox'))
    host = Kairomone::Host.new
    host.import_exchange(file: out[:file], listing_id: 'copy')
    assert_equal [false, 0], switch(Kairomone::Instance.new(host_root: @host, kairomone: 'copy')), 'imported'
    material = host.fusion_material(parents: %w[alpha momo])
    entry = material[:items].find { |i| i['item'] == 'entry' }
    plan = host.fusion_propose(parents: %w[alpha momo], child: 'child', profile: PROFILE.merge('name' => 'Child'), candidates: candidates('Craft'), heads: material[:heads],
                               entries: [{ 'id' => 'kept', 'mode' => 'keep', 'sources' => [{ 'parent' => entry['parent'], 'entry_id' => entry['id'], 'sha256' => entry['sha256'] }] }])
    assert host.fusion_accept(plan: plan[:plan], candidate: 0)[:fused]
    assert_equal [false, 0], switch(Kairomone::Instance.new(host_root: @host, kairomone: 'child')), 'fused'
  end

  # -- The rules and the words -----------------------------------------------------

  def test_the_terminal_command_knows_both
    store = create
    remember(store)
    cli = File.join(PACKAGE, 'scripts/kairomone.rb')
    run = lambda do |command, input|
      out, _err, status = Open3.capture3({ 'KAIROS_DATA_DIR' => @host }, RbConfig.ruby, cli, 'companion', command, '--json-stdin', stdin_data: JSON.generate(input))
      assert status.success?, out
      JSON.parse(out)
    end
    assert_equal [TEXT], run.call('memories', {})['memories'].map { |m| m['text'] }
    assert_equal true, run.call('forget', { request_id: 'mem_one' })['forgotten']
  end

  def test_the_companions_rules_keep_the_two_gates_offer_once_and_read_the_delete_buttons_text
    skill = File.read(File.join(PACKAGE, 'plugin/SKILL.md')).gsub(/\s*\n\s*/, ' ')
    sent = File.read(File.join(PACKAGE, 'assets/console.html'))[/var FORGET = '([^']*)';/, 1] or flunk 'the page has no text for a deletion'
    assert_equal 'Kairomone {kid} の会話の記憶 {id} を消して', sent
    assert_empty sent.scan(/\{(\w+)\}/).flatten - %w[kid id], 'identifiers only'
    [sent, 'The switch alone keeps nothing', 'consent for this conversation (step 2) and approval of the text (step 3), each in words they type',
     'Ask no more than once in a conversation', 'Do not press: silence or another topic is a no',
     'needs no consent to remember', '`recover` is right only when the owner says they want to keep a memory listed as `reserved`', 'a backup made earlier still holds it', 'Claude Code keeps its own transcript', 'Never tell the owner that every copy is gone',
     # Two that alone tie a deletion to the owner's word, and that the delete text is none of the six answers.
     'Call it only when the owner asks for that memory to be deleted; when their words do not say which one, show the list and ask.',
     'with any other words of the owner in the message, ask first', 'a request of its own and none of the six',
     'never `recover`, which would keep the text: after a `forget`, `recover` is right only when',
     'delete exactly that memory', 'Consent to remember a conversation is never a button'].each { |sentence| assert_includes skill, sentence }
    refute_includes skill, 'Chat memory is off by default'
    answers = skill[/Each sends one of six texts.*?Such a text, standing alone/] or flunk 'no list of the answer texts'
    assert_equal 6, answers.scan(/`[^`]*(?:Kairomone|新しい)[^`]*`/).length
    assert_operator skill.index('Apart from those six texts'), :<, skill.index('The delete button beside a memory'), 'and "those six" follows the six'
    page = File.read(File.join(PACKAGE, 'assets/console.html'))
    # The notes: which button asks first (stopping and the switch to auto ask too, and send nothing), and that auto deletes unasked.
    ['頼みごとを送るボタンのうち、「この記憶を消す」だけは、押すと、本当に消すかを先に尋ねます。', '会話を覚えることと、その記憶を消すこと'].each { |words| assert_includes page, words }
  end
end
