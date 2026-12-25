# frozen_string_literal: true

# Kairomone 0.9, a new owner's first hour: the kinds of input that the fixes
# for the pre-beta audit cover (log/kairomone_audit_20261119/firstrun_fixes.md,
# findings 6, 2 and 3) and that the audit's own tests
# (test_kairomone_audit_firstrun_*.rb) do not reach.
#
# Finding 6, an entry write that fails part-way: which directories count as an
# interrupted write's and which do not (an empty one the ledger does not
# account for, one that holds something); who removes one (the next writer of
# its store, never a read); a growth commit interrupted at either of its two
# writes; an observation asked again under the same ID; and the store of chat
# summaries, which its own call settles as before.
# Finding 2: a data directory several levels below a link, read before it
# exists and made where the link leads.
# Finding 3: the other reads of an entry that is not held.
#
# A failed write is simulated as in the audit's tests, at the one place a full
# disk makes it happen: the core parser's atomic_write raises Errno::ENOSPC
# for the length of a block. All data is synthetic and confined to temporary
# hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class Kairomone09FirstrunTest < Minitest::Test
  include Kairomone09Support

  TEA = { 'command' => 'create', 'id' => 'tea', 'title' => 'Tea', 'content' => 'The owner drinks tea' }.freeze
  SYSTEM_ERROR = /No such file or directory|rb_file_s_lstat|Errno::/

  # The core parser's file write raises: every one, or only those under a store directory.
  def with_failing_writes(under = '')
    parser = KairosMcp::AnthropicSkillParser.singleton_class
    parser.send(:alias_method, :firstrun_real_atomic_write, :atomic_write)
    parser.send(:define_method, :atomic_write) do |target, content|
      raise Errno::ENOSPC, 'simulated full disk' if target.include?(under)

      firstrun_real_atomic_write(target, content)
    end
    yield
  ensure
    parser.send(:alias_method, :atomic_write, :firstrun_real_atomic_write)
    parser.send(:remove_method, :firstrun_real_atomic_write)
  end

  # An empty directory is removed only when the ledger shows this Kairomone
  # began to write that entry. One that nothing accounts for closes the store
  # as before, and the refusal says where to look.
  def test_an_empty_directory_the_ledger_does_not_account_for_is_refused_and_left_alone
    store = create
    stray = File.join(store.root, 'knowledge/stray')
    Dir.mkdir(stray)
    answers = { status: tool(:Status, {}), list: tool(:Knowledge, 'command' => 'list'), another: tool(:Knowledge, TEA),
                'the same ID' => tool(:Knowledge, TEA.merge('id' => 'stray')) }
    answers.each do |call, answer|
      assert_match(/\AUnexpected entry shape: stray\. /, answer['error'], call)
      assert_includes answer['error'], "inspect #{stray} in your own terminal", "#{call}: the refusal says what the owner can do"
    end
    assert_equal [], Dir.children(stray), 'no call removed it or wrote into it'
    Dir.rmdir(stray)
    assert_nil tool(:Status, {})['error'], 'and what the refusal names is what lets the owner go on'
  end

  # A write killed between its temporary file and its rename leaves the
  # directory holding that file, which holds part of what the owner wrote.
  def test_a_directory_that_holds_something_is_refused_and_what_it_holds_is_kept
    store = create
    with_failing_writes { tool(:Knowledge, TEA) }
    partial = File.join(store.root, 'knowledge/tea/tea.md.tmp.4242.0a1b2c3d')
    File.write(partial, 'part of what the owner wrote')
    [tool(:Status, {}), tool(:Knowledge, TEA), tool(:Knowledge, TEA.merge('id' => 'coffee'))].each do |answer|
      assert_match(/\AUnexpected entry shape: tea\. /, answer['error'])
    end
    assert_equal 'part of what the owner wrote', File.read(partial)
  end

  def test_reads_pass_over_an_interrupted_writes_directory_and_the_next_writer_of_its_store_removes_it
    store = create
    with_failing_writes { tool(:Knowledge, TEA) }
    left = File.join(store.root, 'knowledge/tea')
    assert_equal [], Dir.children(left), 'the fixture: the failed write left its entry directory empty'
    assert_nil tool(:Status, {})['error']
    assert_equal [], tool(:Knowledge, 'command' => 'list')['items'], 'it is no entry'
    assert tool(:Backup, 'command' => 'create')['success'], 'a backup can be made'
    assert tool(:Observe, 'title' => 'Seen', 'content' => 'Seen once')['success']
    assert File.directory?(left), 'no read removed it, and no write to the other store'
    assert tool(:Knowledge, TEA.merge('id' => 'coffee'))['success']
    refute File.exist?(left), 'the next knowledge write removed it'
    status = tool(:Status, {})
    assert_equal [nil, 1, 0, true], [status['error'], status['knowledge']['count'], status['integrity']['pending_count'], status['integrity']['valid']]
  end

  # A cycle's commit writes its evidence (L2), then its knowledge (L1).
  def test_a_growth_commit_interrupted_at_either_write_is_completed_by_its_retry
    store = create
    growth = store.autonomy
    run = growth.run_start(owner_words: 'One cycle', cycles: 1)
    step = { run_id: run[:run_id], token: run[:token] }
    growth.request(**step, request_id: 'one', topic: 'A topic', subjects: SUBJECTS)
    claim = growth.claim(**step, worker_id: 'worker')['claim_token']
    learned = evidence(content: 'Learned once')
    commit = -> { store.autonomy.commit(**step, claim_token: claim, evidence: learned) }

    assert_raises(StandardError) { with_failing_writes { commit.call } }
    assert_equal [], Dir.children(File.join(store.root, 'context/kairomone/growth_one')), 'the fixture: the evidence write left its directory'
    assert_nil tool(:Status, {})['error']

    assert_raises(StandardError) { with_failing_writes('/knowledge/') { commit.call } }
    assert_equal ['growth_one.md'], Dir.children(File.join(store.root, 'context/kairomone/growth_one')), 'the evidence landed this time'
    assert_equal [], Dir.children(File.join(store.root, 'knowledge/growth_one')), 'the fixture: the knowledge write left its directory'
    assert_nil tool(:Status, {})['error']

    assert_equal 'completed', commit.call['state']
    status = tool(:Status, {})
    assert_equal [nil, 1, 1, 0, true],
                 [status['error'], status['knowledge']['count'], status['observations']['count'], status['integrity']['pending_count'], status['integrity']['valid']]
  end

  # kairomone_observe names each entry anew, so only a caller that chooses the
  # ID meets its own directory again.
  def test_an_observation_asked_again_under_the_same_id_is_written
    store = create
    assert_raises(StandardError) { with_failing_writes { store.observe(id: 'note', title: 'Note', content: 'A note') } }
    assert_equal [], Dir.children(File.join(store.root, 'context/kairomone/note')), 'the fixture: the failed write left its entry directory empty'
    assert store.observe(id: 'note', title: 'Note', content: 'A note')[:success]
    assert_equal ['note'], store.observation_entries.map { |entry| entry['id'] }
  end

  # A chat summary has a receipt, not an identity record: its directory is not
  # passed over, and recover_companion_memory settles it as before.
  def test_a_chat_summarys_directory_is_still_settled_only_by_its_own_call
    store = create
    # Since 2026-12-24 a new Kairomone starts with its memory switch on, as revision 1.
    consent = store.companion_status[:companion]['revision']
    assert_raises(StandardError) do
      with_failing_writes do
        store.remember_companion(request_id: 'mem', conversation_id: 'conv', message_ids: %w[m1], consent_revision: consent,
                                 summary: 'A summary', memory_enabled: true)
      end
    end
    assert_match(/\AUnexpected entry shape: chat_[0-9a-f]{40}\z/, tool(:Status, {})['error'])
    assert_equal 'cancelled', store.recover_companion_memory(request_id: 'mem')[:state]
    assert_nil tool(:Status, {})['error']
  end

  # The audit's tests make one missing level below the link; the first write
  # makes every missing level.
  def test_a_data_directory_several_levels_below_a_link_is_read_before_it_exists_and_made_where_the_link_leads
    base = File.realpath(Dir.mktmpdir('kairomone-09-firstrun-')) # no link anywhere in this path
    Dir.mkdir(File.join(base, 'real'))
    File.symlink(File.join(base, 'real'), File.join(base, 'link'))
    KairosMcp.data_dir = File.join(base, 'link/a/b/data')
    assert_equal({ 'success' => true, 'kairomones' => [] }, tool(:List, {}))
    assert_equal [false, nil], tool(:Status, {}).values_at('initialized', 'error')
    assert_equal [], Dir.children(File.join(base, 'real')), 'reading made nothing'
    made = tool(:Init, 'kairomone_id' => 'momo', 'display_name' => 'Momo')
    assert made['success'] && made['initialized'], made['error']
    assert File.directory?(File.join(base, 'real/a/b/data/kairomones/momo')), 'it lives where the link leads'
    assert_equal ['momo'], tool(:List, {})['kairomones'].map { |k| k['listing_id'] }, 'and is read there under the same name'
  ensure
    KairosMcp.data_dir = @host
    FileUtils.remove_entry_secure(base) if base
  end

  def test_the_other_reads_of_an_entry_that_is_not_held_refuse_in_the_packages_own_words
    store = create
    with_failing_writes { tool(:Knowledge, TEA) }
    refusals = { 'a transplant of an unknown ID' => [tool(:Knowledge, 'command' => 'transplant', 'id' => 'nope'), 'nope'],
                 "a get of an interrupted write's ID" => [tool(:Knowledge, 'command' => 'get', 'id' => 'tea'), 'tea'] }
    refusals.each do |what, (answer, id)|
      assert_equal false, answer['success'], what
      assert_match(/\ANo knowledge entry is held as #{id} /, answer['error'], what)
      assert_includes answer['error'], 'kairomone_knowledge list', "#{what}: the refusal says what the owner can do"
      refute_match SYSTEM_ERROR, answer['error'], what
      refute_includes answer['error'], store.host_root, what
    end
  end
end
