# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 4).
#
# A knowledge creation interrupted between its file and its record: the L1
# file landed, its knowledge_update record did not (a storage failure, or the
# server ending between the two writes; the core provider swallows the
# recording error). The guide tells the owner what to do: "Existing content
# is preserved if recording fails. Do not delete it or blindly retry with
# different content; inspect the status and remedy the storage failure", and
# "An identical retry checks the saved data and ledger rather than resetting
# it." Once the storage works again, Instance#create_knowledge
# (instance.rb:321-329) answers that identical retry "pending" every time and
# never records the entry; no other call records it or removes it, so the
# Kairomone's status stays invalid and every later backup is refused.
#
# The package already completes such a record where a growth cycle wrote the
# entry (Instance#growth_write!, through ExistingRecord#record_existing!) and
# where a transplant did; the last test here shows that path working under
# the same simulated failure.
#
# The failing ledger is the one the existing suites use
# (test_kairomone_08_profile.rb, test_kairomone_08_xp.rb). All data is
# synthetic and confined to a temporary host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunPendingKnowledgeTest < Minitest::Test
  include Kairomone09Support

  TEA = { 'id' => 'tea', 'title' => 'Tea', 'content' => 'The owner drinks tea' }.freeze

  # The same individual, served through a ledger that cannot save a knowledge record.
  def flaky(store)
    failing = Class.new(Kairomone::AtomicLedgerBackend) do
      def save_all_blocks(blocks)
        last = blocks.last
        data = last.is_a?(Hash) ? (last[:data] || last['data']) : last.data
        raise KairosMcp::Storage::Error, 'simulated failure' if Array(data).any? { |d| d.include?('"knowledge_update"') }

        super
      end
    end.new(storage_dir: File.join(store.root, 'storage'), blockchain_file: File.join(store.root, 'storage/blockchain.json'),
            action_log_file: File.join(store.root, 'storage/action_log.jsonl'))
    Kairomone::Instance.new(host_root: @host, kairomone: 'momo', backend: failing)
  end

  # The interruption, then the storage working again: every later call here
  # goes through the healthy store or the tools.
  def interrupted
    store = create
    lost = nil
    capture_io { lost = flaky(store).create_knowledge(id: TEA['id'], title: TEA['title'], content: TEA['content']) }
    assert lost[:pending] && lost[:data_written] && !lost[:recorded_on_chain], 'the fixture: the file landed without its record'
    assert_equal 1, store.status[:integrity][:pending_count], 'and the next status says so'
    store
  end

  # Fails on 77be988: the identical retry answers pending, and so does the next one.
  def test_the_identical_retry_completes_the_record_once_the_storage_works_again
    store = interrupted
    again = tool(:Knowledge, TEA.merge('command' => 'create'))
    assert again['success'] && again['recorded_on_chain'],
           "the storage works again, and the identical retry answers success=#{again['success'].inspect} pending=#{again['pending'].inspect}: #{again['error']}"
    assert_equal 0, store.status[:integrity][:pending_count]
    assert store.status[:integrity][:valid]
  end

  # Fails on 77be988: after the calls the guidance gives, and another write
  # that succeeds, the Kairomone still cannot be backed up.
  def test_one_interrupted_knowledge_creation_does_not_end_backups_for_good
    store = interrupted
    tool(:Knowledge, TEA.merge('command' => 'create')) # the identical retry
    other = tool(:Knowledge, 'command' => 'create', 'id' => 'coffee', 'title' => 'Coffee', 'content' => 'The owner also drinks coffee')
    assert other['success'], "the fixture: the storage works again (#{other['error']})"
    backup = tool(:Backup, 'command' => 'create')
    status = store.status[:integrity]
    assert backup['success'],
           "kairomone_backup create answers: #{backup['error']} (status: valid=#{status[:valid]}, pending_count=#{status[:pending_count]})"
  end

  # The neighbouring correct cases.
  def test_an_uninterrupted_creation_is_recorded_and_its_identical_retry_is_preserved
    store = create
    made = tool(:Knowledge, TEA.merge('command' => 'create'))
    assert made['success'] && made['recorded_on_chain'], made['error']
    again = tool(:Knowledge, TEA.merge('command' => 'create'))
    assert again['success'] && again['preserved'] && again['recorded_on_chain'], again['error']
    assert_equal 0, store.status[:integrity][:pending_count]
    assert tool(:Backup, 'command' => 'create')['success']
  end

  def test_a_growth_entry_interrupted_the_same_way_is_completed_by_its_retry
    store = create
    growth = flaky(store).autonomy
    run = growth.run_start(owner_words: 'One cycle', cycles: 1)
    step = { run_id: run[:run_id], token: run[:token] }
    growth.request(**step, request_id: 'one', topic: 'A topic', subjects: SUBJECTS)
    claim = growth.claim(**step, worker_id: 'worker')['claim_token']
    learned = evidence(content: 'Learned once')
    capture_io { assert_raises(Kairomone::Error) { growth.commit(**step, claim_token: claim, evidence: learned) } }
    assert_equal 1, store.status[:integrity][:pending_count], 'the same state: an L1 file without its record'
    assert_equal 'completed', store.autonomy.commit(**step, claim_token: claim, evidence: learned)['state']
    assert_equal 0, store.status[:integrity][:pending_count]
    assert tool(:Backup, 'command' => 'create')['success']
  end
end
