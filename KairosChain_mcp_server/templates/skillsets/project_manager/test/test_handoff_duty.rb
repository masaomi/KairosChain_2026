# frozen_string_literal: true

# The handoff duty: `pm_item command: handoff` and the skill text that asks for it.
# Run from the skillset root:
#   ruby -Ilib test/test_handoff_duty.rb
#
# The cases drive the real PmItem tool against a store file in a temporary
# data dir and read the file back, so what is checked is what was saved. The
# repeat case also drives Store#record_handoff with an explicit clock, because
# timestamps have one-second resolution and a byte comparison alone cannot see
# a re-stamped marker.

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'json'
require 'time'
require 'yaml'

module KairosMcp
  class << self
    attr_accessor :test_data_dir

    def data_dir = test_data_dir || Dir.tmpdir
  end
end

module KairosMcp
  module Tools
    class BaseTool
      def text_content(str) = str
    end
  end
end

require 'project_manager/store'
require 'project_manager/tool_helpers'
load File.expand_path('../tools/pm_item.rb', __dir__)

class TestHandoffDuty < Minitest::Test
  Tools = KairosMcp::SkillSets::ProjectManagerSkillSet::Tools
  SKILL_MD = File.expand_path('../plugin/SKILL.md', __dir__)
  OLD_MARK = '2026-01-01T00:00:00Z'
  NAME = 'handoff_demo_20261129'
  SESSION = 'session_20261129_100000_aaaaaaaa'

  def setup
    @data = Dir.mktmpdir('pm_handoff')
    KairosMcp.test_data_dir = @data
    @prj = ProjectManager::Store.new.register_project(name: 'p')['id']
    @store_path = File.join(@data, 'pm', 'store.json')
    @pm_item = Tools::PmItem.new
  end

  def teardown
    KairosMcp.test_data_dir = nil
    FileUtils.remove_entry(@data)
  end

  def new_item(status: nil, notes: nil)
    attrs = { status: status, notes: notes }.compact
    ProjectManager::Store.new.add_item(project_id: @prj, title: 't', mechanical: true, touched_at: OLD_MARK,
                                       **attrs)['id']
  end

  def add_dep(id, kind:, ref:, resolved: false)
    store = ProjectManager::Store.new
    store.add_dep(id, kind: kind, ref: ref, mechanical: true)
    store.resolve_dep(id, ref: ref) if resolved
  end

  def handoff(id, **args)
    call = { 'command' => 'handoff', 'id' => id, 'handoff_name' => NAME, 'handoff_session' => SESSION,
             'next_action' => 'run the review' }.merge(args.transform_keys(&:to_s))
    JSON.parse(@pm_item.call(call))
  end

  def stored(id) = JSON.parse(File.read(@store_path))['items'][id]

  def open_deps(id) = stored(id)['deps'].reject { |d| d['resolved'] }

  def test_a_handoff_without_a_reading_links_and_advances_the_marker
    id = new_item(status: 'active')
    out = handoff(id)
    item = stored(id)
    assert_equal true, out['linked']
    assert_equal 1, item['provenance'].size
    link = item['provenance'].first
    assert_equal ['l2', NAME, SESSION, 'next: run the review'],
                 [link['kind'], link['ref'], link['session'], link['note']]
    assert_operator Time.parse(item['touched_at']), :>, Time.parse(OLD_MARK)
    assert_equal 'active', item['status']
    assert_empty item['deps']
  end

  def test_a_call_without_a_reading_never_changes_the_status
    %w[open active awaiting_gate done dropped].each do |status|
      id = new_item(status: status)
      handoff(id)
      assert_equal status, stored(id)['status'], status
    end
  end

  def test_finished_moves_an_open_or_active_item_to_awaiting_gate_and_says_so
    %w[open active].each do |status|
      id = new_item(status: status)
      out = handoff(id, reading: 'finished', basis: 'tests pass')
      assert_equal 'awaiting_gate', stored(id)['status'], status
      assert_equal [status, 'awaiting_gate'], [out['status_before'], out['status_after']]
      assert_equal "next: run the review; session reading: finished (was #{status}) — tests pass",
                   stored(id)['provenance'].first['note']
    end
  end

  # The session looked while the item was active; another writer closed it
  # since. The tool judges against the status it writes over.
  def test_finished_keeps_a_status_set_since_the_session_last_looked
    id = new_item(status: 'active')
    assert_equal 'active', JSON.parse(@pm_item.call('command' => 'get', 'id' => id))['status']
    ProjectManager::Store.new.update_item(id, { 'status' => 'done' })
    handoff(id, reading: 'finished', basis: 'tests pass')
    assert_equal 'done', stored(id)['status']
    assert_includes stored(id)['provenance'].first['note'], '(was done)'
  end

  def test_finished_never_sets_done_and_leaves_other_statuses_alone
    %w[awaiting_gate done dropped].each do |status|
      id = new_item(status: status)
      handoff(id, reading: 'finished', basis: 'b')
      assert_equal status, stored(id)['status'], status
    end
  end

  def test_stuck_adds_one_marked_dependency_and_keeps_the_status
    id = new_item(status: 'active')
    out = handoff(id, reading: 'stuck', basis: 'no reply yet', blocker: 'reply from Marius')
    assert_equal true, out['dependency_added']
    assert_equal [{ 'kind' => 'world_event', 'ref' => 'reply from Marius',
                    'note' => 'session reading: no reply yet', 'resolved' => false }], stored(id)['deps']
    assert_equal 'active', stored(id)['status']
    assert_equal 'next: run the review; session reading: stuck on reply from Marius (was active) — no reply yet',
                 stored(id)['provenance'].first['note']
  end

  def test_a_later_stuck_handoff_does_not_stack_the_same_dependency
    id = new_item(status: 'active')
    handoff(id, reading: 'stuck', basis: 'no reply yet', blocker: 'reply from Marius')
    second = handoff(id, handoff_session: 'session_20261130_090000_bbbbbbbb', reading: 'stuck',
                         basis: 'still waiting', blocker: 'reply from Marius')
    assert_equal false, second['dependency_added']
    assert_equal 1, stored(id)['deps'].size
    assert_equal 'active', stored(id)['status']
    assert_equal 2, stored(id)['provenance'].size, 'the second reading is still recorded on its own link'
  end

  # resolve_dep matches on ref alone, so any unresolved dependency with the
  # same ref, whatever its kind and however its ref is padded, stops a second.
  def test_no_second_dependency_with_the_same_ref_of_any_kind
    id = new_item(status: 'active')
    add_dep(id, kind: 'item', ref: 'itm_feedface')
    add_dep(id, kind: 'world_event', ref: 'reply from Marius ')
    handoff(id, reading: 'stuck', basis: 'b', blocker: 'itm_feedface')
    handoff(id, handoff_session: 'session_2', reading: 'stuck', basis: 'b', blocker: 'reply from Marius')
    assert_equal 2, open_deps(id).size
    assert_equal 'active', stored(id)['status']
  end

  def test_stuck_never_changes_an_open_or_active_status
    %w[open active].each do |status|
      id = new_item(status: status)
      handoff(id, reading: 'stuck', basis: 'b', blocker: 'x')
      assert_equal status, stored(id)['status'], status
    end
  end

  def test_a_resolved_or_different_blocker_does_not_suppress_a_new_dependency
    id = new_item(status: 'awaiting_gate')
    add_dep(id, kind: 'world_event', ref: 'reply from Marius', resolved: true)
    handoff(id, reading: 'stuck', basis: 'asked again', blocker: 'reply from Marius')
    handoff(id, handoff_session: 'session_2', reading: 'stuck', basis: 'b', blocker: 'licence decision')
    assert_equal ['licence decision', 'reply from Marius'], open_deps(id).map { |d| d['ref'] }.sort
    assert_equal 'awaiting_gate', stored(id)['status']
  end

  def test_stuck_on_a_closed_item_adds_no_dependency_and_keeps_the_status
    %w[done dropped].each do |status|
      id = new_item(status: status)
      out = handoff(id, reading: 'stuck', basis: 'b', blocker: 'x')
      assert_equal false, out['dependency_added'], status
      assert_empty stored(id)['deps'], status
      assert_equal status, stored(id)['status'], status
    end
  end

  # A retry: same name, session and arguments. The first call already moved
  # the item to awaiting_gate, so a key built from the note ("was active" vs
  # "was awaiting_gate") would miss it; the key is the arguments.
  def test_a_retry_writes_nothing_even_after_the_first_call_moved_the_status
    id = new_item(status: 'active')
    handoff(id, reading: 'finished', basis: 'b')
    assert_equal 'awaiting_gate', stored(id)['status']
    before = File.read(@store_path)
    out = handoff(id, handoff_session: " #{SESSION} ", next_action: ' run the review ', reading: 'finished',
                      basis: 'b ')
    assert_equal false, out['linked']
    assert_equal before, File.read(@store_path)

    t1 = Time.utc(2026, 11, 29, 10)
    store_id = new_item(status: 'active')
    ProjectManager::Store.new.record_handoff(store_id, handoff_name: NAME, handoff_session: SESSION,
                                                       next_action: 'n', now: t1)
    ProjectManager::Store.new.record_handoff(store_id, handoff_name: NAME, handoff_session: SESSION,
                                                       next_action: 'n', now: t1 + (90 * 86_400))
    assert_equal t1.utc.iso8601, stored(store_id)['touched_at'], 'a repeat must not move the marker'
  end

  # Handoff names repeat across L2 sessions; a later handoff with the same name
  # is a different handoff and is recorded.
  def test_the_same_name_in_another_session_is_a_different_handoff
    id = new_item(status: 'active')
    handoff(id, reading: 'stuck', basis: 'b', blocker: 'x')
    out = handoff(id, handoff_session: 'session_20261215_080000_cccccccc', reading: 'finished', basis: 'done now')
    assert_equal true, out['linked']
    assert_equal 2, stored(id)['provenance'].size
    assert_equal 'awaiting_gate', stored(id)['status']
  end

  # context_save updates (session, name) in place, so a handoff re-saved in
  # the same session with a new reading is a new record, not a retry.
  def test_a_handoff_re_saved_in_the_same_session_with_a_new_reading_is_recorded
    id = new_item(status: 'active')
    handoff(id, reading: 'stuck', basis: 'waiting', blocker: 'x')
    out = handoff(id, next_action: 'ship it', reading: 'finished', basis: 'reply came')
    assert_equal true, out['linked']
    assert_equal 2, stored(id)['provenance'].size
    assert_equal 'awaiting_gate', stored(id)['status']
    assert_equal 'next: ship it; session reading: finished (was active) — reply came',
                 stored(id)['provenance'].last['note']
  end

  # The same name and the same arguments in another L2 session are still
  # another handoff: only name, session and arguments together make a retry.
  def test_the_same_arguments_in_another_session_are_recorded
    id = new_item(status: 'active')
    handoff(id)
    out = handoff(id, handoff_session: 'session_20261201_090000_dddddddd')
    assert_equal true, out['linked']
    assert_equal [SESSION, 'session_20261201_090000_dddddddd'], stored(id)['provenance'].map { |p| p['session'] }
  end

  # Only the latest link of a handoff decides a retry: a reading that returns
  # to an earlier one (stuck, finished, stuck) is recorded each time.
  def test_a_reading_that_returns_to_an_earlier_one_is_recorded
    id = new_item(status: 'active')
    handoff(id, reading: 'stuck', basis: 'waiting', blocker: 'x')
    handoff(id, reading: 'finished', basis: 'reply came')
    out = handoff(id, reading: 'stuck', basis: 'waiting', blocker: 'x')
    assert_equal true, out['linked']
    assert_equal 3, stored(id)['provenance'].size
    assert_includes stored(id)['provenance'].last['note'], 'session reading: stuck on x'
  end

  # Several handoffs live in one L2 session under different names.
  def test_two_names_in_one_session_are_two_handoffs
    id = new_item(status: 'active')
    handoff(id)
    out = handoff(id, handoff_name: 'handoff_other_20261129')
    assert_equal true, out['linked']
    assert_equal [NAME, 'handoff_other_20261129'], stored(id)['provenance'].map { |p| p['ref'] }
  end

  # Every argument is part of the retry key on its own: a re-save that changes
  # only one of them is recorded, and the new link carries the new value.
  def test_each_argument_on_its_own_makes_a_new_record
    id = new_item(status: 'active')
    base = { next_action: 'n', reading: 'stuck', basis: 'b', blocker: 'x' }
    handoff(id, **base)
    [{ next_action: 'n2' }, { basis: 'b2' }, { blocker: 'y' }].each do |change|
      links = stored(id)['provenance'].size
      out = handoff(id, **base, **change)
      assert_equal true, out['linked'], change.inspect
      assert_equal links + 1, stored(id)['provenance'].size, change.inspect
      key = { next_action: 'next' }.fetch(change.keys.first, change.keys.first.to_s)
      assert_equal change.values.first, stored(id)['provenance'].last['input'][key], change.inspect
      handoff(id, **base)
    end
    out = handoff(id, next_action: 'n')
    assert_equal true, out['linked'], 'dropping the reading is a new record'
  end

  # A failed re-save leaves the earlier link of the same handoff in place, so
  # reading the item cannot tell whether the call landed. Repeating the
  # identical call can: it writes the call that did not land.
  def test_a_repeat_after_a_failed_re_save_writes_it
    id = new_item(status: 'active')
    handoff(id, next_action: 'first')
    blocker_dir = "#{@store_path}.tmp"
    Dir.mkdir(blocker_dir)
    failed = handoff(id, next_action: 'second')
    assert failed['error']
    assert_equal ['next: first'], stored(id)['provenance'].map { |p| p['note'] }
    Dir.rmdir(blocker_dir)
    out = handoff(id, next_action: 'second')
    assert_equal true, out['linked']
    assert_equal 'next: second', stored(id)['provenance'].last['note']
    again = handoff(id, next_action: 'second')
    assert_equal false, again['linked'], 'a repeat of a call that landed writes nothing'
  end

  # A control character (BEL, DEL, a C1 control) shows nothing; an argument of
  # only such characters is missing, and an optional one counts as not given.
  def test_control_characters_are_not_visible
    id = new_item(status: 'active')
    before = File.read(@store_path)
    [{ next_action: "\u0007" }, { handoff_name: "\u007F" }, { handoff_session: "\u009F" },
     { reading: 'finished', basis: "\u001B" }].each do |bad|
      out = handoff(id, **bad)
      assert out['error'], bad.inspect
      assert_equal before, File.read(@store_path), bad.inspect
    end
    out = handoff(id, reading: "\u0007")
    assert_equal true, out['linked']
    assert_equal 'active', stored(id)['status']
  end

  def test_arguments_are_trimmed_and_blank_optional_arguments_count_as_not_given
    id = new_item(status: 'active')
    out = handoff(id, next_action: "  check the log\u200B ", reading: '', basis: '  ', blocker: '')
    assert_equal true, out['linked']
    assert_equal 'next: check the log', stored(id)['provenance'].first['note']
    assert_equal 'active', stored(id)['status']
    handoff(id, handoff_session: 'session_2', reading: 'stuck', basis: 'b', blocker: " licence\u3000")
    assert_equal ['licence'], open_deps(id).map { |d| d['ref'] }
  end

  # A padded ref suppresses the new dependency; the note names that exact ref,
  # because resolve_dep matches exactly and the operator will need it.
  def test_a_padded_existing_ref_is_named_exactly_in_the_note
    id = new_item(status: 'active')
    add_dep(id, kind: 'world_event', ref: 'reply from A ')
    handoff(id, reading: 'stuck', basis: 'b', blocker: 'reply from A')
    assert_equal 1, open_deps(id).size
    assert_includes stored(id)['provenance'].first['note'], 'stuck on reply from A  (was active)'
  end

  def test_a_refused_call_writes_nothing
    id = new_item(status: 'active')
    before = File.read(@store_path)
    [{ reading: 'finished' }, { reading: 'stuck', basis: 'b' }, { reading: 'stuck', blocker: 'x' },
     { reading: 'done', basis: 'b' }, { handoff_name: '  ' }, { handoff_name: "\u3000" }, { handoff_name: "\u200E" },
     { handoff_name: "\u0000" }, { handoff_name: "\u{E0020}\u{E0041}" }, { handoff_name: "\u3164" }, { handoff_session: nil }, { handoff_session: '  ' }, { next_action: nil },
     { next_action: "\u00AD" }, { reading: 'finished', basis: 123 }, { reading: 5 },
     { basis: 'b' }, { blocker: 'x' }, { reading: 'finished', basis: 'b', blocker: 'x' }].each do |bad|
      out = handoff(id, **bad)
      assert out['error'], bad.inspect
      assert_equal before, File.read(@store_path), bad.inspect
    end
  end

  def test_the_operators_notes_are_never_touched
    id = new_item(status: 'active', notes: 'the operator wrote this')
    handoff(id, reading: 'finished', basis: 'b')
    handoff(id, handoff_session: 'session_2', reading: 'stuck', basis: 'b', blocker: 'x')
    assert_equal 'the operator wrote this', stored(id)['notes']
  end

  def test_the_schema_offers_every_argument_the_command_reads
    props = @pm_item.input_schema[:properties]
    assert_includes props[:command][:enum], 'handoff'
    %i[id handoff_name handoff_session next_action reading basis blocker].each { |k| assert props.key?(k), k }
    assert_equal %w[finished stuck], props[:reading][:enum]
  end

  # The handoff SkillSet knows nothing of project_manager; this declaration is
  # the whole link. The description is what a session sees in the skill listing.
  def test_the_skill_declares_the_handoff_duty_and_its_limits
    text = File.read(SKILL_MD)
    description = YAML.safe_load(text[/\A---\n(.*?)\n---\n/m, 1])['description']
    assert_match(/handoff/i, description)
    section = text[/^## At handoff\n(.*?)(?=^## )/m, 1]
    refute_nil section
    ['command: handoff', 'handoff_session', 'not through the secretary', 'Make no other pm write',
     'An id seen in a listing does not qualify', 'repeat the identical call once',
     'not known whether it was written'].each { |phrase| assert_includes section, phrase }
  end
end
