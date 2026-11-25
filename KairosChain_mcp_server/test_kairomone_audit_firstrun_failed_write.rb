# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area firstrun (log/kairomone_audit_20261119/firstrun_findings.md, finding 6).
#
# One kairomone_knowledge create or kairomone_observe whose file write fails
# part-way. The core parser makes the entry's directory first
# (AnthropicSkillParser.create: FileUtils.mkdir_p) and then writes the file
# (atomic_write: File.write, File.rename). When the write raises — a full
# disk, a quota, the server ending there — the directory stays, empty.
# Instance#entry_ids (instance.rb:582-593) then refuses the whole store with
# "Unexpected entry shape: <id>", and it is asked by nearly every call:
# status, observe, knowledge create/get/list, the companion context, the
# growth request and the backup. Nothing the package offers removes the
# empty directory, so one failed write leaves a Kairomone the owner cannot go
# on with. For a chat summary the package does handle this very state
# (Instance#recover_companion_memory removes "only a verified empty, owned
# directory").
#
# The failure is simulated at the one place a full disk makes it happen: the
# core parser's atomic_write raises Errno::ENOSPC for the length of a block.
# Nothing else is replaced. All data is synthetic and confined to a temporary host.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditFirstrunFailedWriteTest < Minitest::Test
  include Kairomone09Support

  TEA = { 'command' => 'create', 'id' => 'tea', 'title' => 'Tea', 'content' => 'The owner drinks tea' }.freeze

  def with_a_failing_file_write
    parser = KairosMcp::AnthropicSkillParser.singleton_class
    parser.send(:alias_method, :audit_real_atomic_write, :atomic_write)
    parser.send(:define_method, :atomic_write) { |*_args| raise Errno::ENOSPC, 'simulated full disk' }
    yield
  ensure
    parser.send(:alias_method, :atomic_write, :audit_real_atomic_write)
    parser.send(:remove_method, :audit_real_atomic_write)
  end

  def observe(title) = tool(:Observe, 'title' => title, 'content' => "Seen: #{title}")

  # The entry directories under a store directory that do not hold exactly their file.
  def broken(store, relative)
    Dir.children(File.join(store.root, relative)).reject { |id| Dir.children(File.join(store.root, relative, id)) == ["#{id}.md"] }
  end

  # What the owner's next calls answer, once the disk has room again.
  def next_calls
    { status: tool(:Status, {}), observe: observe('After'), other: tool(:Knowledge, TEA.merge('id' => 'coffee', 'title' => 'Coffee')),
      list: tool(:Knowledge, 'command' => 'list'), context: tool(:Companion, 'command' => 'context', 'arguments' => { 'query' => 'tea' }) }
  end

  def assert_the_owner_can_go_on(answers, after_what)
    said = answers.map { |call, r| "#{call}: #{r['error'] || 'ok'}" }.join('; ')
    assert_nil answers[:status]['error'], "after #{after_what}, the next calls answer — #{said}"
    assert answers[:status].key?('progression'), 'the status is whole'
    assert answers[:observe]['success'], said
    assert answers[:other]['success'], said
    assert answers[:list]['success'], said
    assert answers[:context]['success'], said
  end

  # Fails on 77be988: every next call answers "Unexpected entry shape: tea".
  def test_one_failed_knowledge_write_leaves_a_kairomone_the_owner_can_go_on_with
    store = create
    assert observe('Before')['success']
    failed = with_a_failing_file_write { tool(:Knowledge, TEA) }
    assert_equal false, failed['success'], 'the fixture: the write failed'
    assert_equal ['tea'], broken(store, 'knowledge'), 'the fixture: the failed write left its entry directory without its file'
    assert_the_owner_can_go_on(next_calls, 'one knowledge write that failed')
    again = tool(:Knowledge, TEA)
    assert again['success'], "and the same creation, asked again, answers: #{again['error']}"
  end

  # Fails on 77be988: every next call answers "Unexpected entry shape: obs_…".
  def test_one_failed_observation_write_leaves_a_kairomone_the_owner_can_go_on_with
    store = create
    assert observe('Before')['success']
    failed = with_a_failing_file_write { observe('Lost') }
    assert_equal false, failed['success'], 'the fixture: the write failed'
    assert_equal 1, broken(store, 'context/kairomone').length, 'the fixture: the failed write left its entry directory without its file'
    assert_the_owner_can_go_on(next_calls, 'one observation write that failed')
  end

  # The neighbouring correct cases. Without the failure the same calls work.
  def test_the_same_calls_work_when_no_write_failed
    store = create
    assert observe('Before')['success']
    assert tool(:Knowledge, TEA)['success']
    assert_empty broken(store, 'knowledge')
    assert_the_owner_can_go_on(next_calls, 'no failure')
  end

  # And the empty directory is the whole cause: taken away by hand, which no
  # call of the package does, the same calls work again.
  def test_the_empty_directory_is_what_stops_every_call
    store = create
    assert observe('Before')['success']
    with_a_failing_file_write { tool(:Knowledge, TEA) }
    assert_match(/Unexpected entry shape: tea/, tool(:Status, {})['error'].to_s)
    Dir.rmdir(File.join(store.root, 'knowledge/tea')) # only an empty directory can be removed this way
    assert_the_owner_can_go_on(next_calls, 'removing the empty directory by hand')
    assert tool(:Knowledge, TEA)['success']
  end
end
