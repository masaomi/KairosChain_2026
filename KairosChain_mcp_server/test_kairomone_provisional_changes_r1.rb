# frozen_string_literal: true

# Kairomone provisional changes (log/kairomone_garden_20261123/provisional_changes_spec_20261129.md):
# the run's answers to implementation review round 1. The cases were written
# before the fixes, from the spec and the round-1 findings, by a context that
# has not read the implementation.
#
# C1, answered by the operator's ruling of 2026-11-29 (「二つ目（版 4）でお願いします。」):
# booklet backup 1, choice 丙, a new archive version 4. It replaces choice
# 甲, which changed version 3's signature in place, so that version 3 had two
# signing rules and the backups Kairomone 0.9.0 made stopped verifying. This
# Kairomone writes archive version 4, signed with the hex HMAC-SHA256, under
# this host's archive key, of
# "kairomone-owned-backup version 4 manifest <manifest_sha256>". Versions 2
# and 3 keep the rule of the version that wrote them: the HMAC of the bare
# manifest_sha256. So a version-3 archive signed the way 0.9.0 signed every
# archive verifies as signed by this host and restores through the library
# without terminal confirmation, its kairomone_restored record saying
# archive_version 3. A version-4 archive relabelled to 3 or to 2 is not
# signed, and neither is a 0.9.0-signed version-3 archive relabelled to 4.
# The residual, for legacy archives only, is as before: a version-3 archive
# relabelled to 2 still verifies, both versions signing the bare manifest.
# Every expected HMAC here is built with OpenSSL from text written out in the
# test, never through the package's signing helper, so the forms stay fixed
# whatever the package does. The C1 cases were rewritten for the ruling by a
# context that had read the implementation at ee84d46, before the fix, but
# not the fix.
#
# C5, the second guard: an identical retry completes a knowledge record that
# never landed only when the entry's identity record names the bytes as
# stored. Here the entry's file is edited by hand after the interruption: a
# frontmatter field is added, so the title and content read the same and the
# retry is identical, but the bytes differ. That entry stays pending, and no
# knowledge_update is recorded for it. An unedited sibling interrupted the
# same way is completed by its own retry, which shows that the edit is what
# holds the first entry back.
#
# C3, recent by instant: observations.recent is ordered by the instant of
# created_at, not by its text, so "<date>T10:00:00+02:00" (08:00Z) is older
# than "<date>T09:00:00Z". A created_at that the frontmatter parser reads as
# a Time does not make status fail. A frozen one does not either: converting
# a frozen non-UTC Time in place (Time#utc) raises FrozenError. The core
# parser returns Times that are not frozen, so that case wraps the parser to
# freeze the Time it returns.
#
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require 'minitest/mock'
require 'openssl'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneProvisionalChangesR1Test < Minitest::Test
  include Kairomone09Support

  # --- C1 ---

  def archive_key = File.binread(File.join(@host, 'kairomone-keys/archive.key'))

  # Signs as Kairomone 0.9.0 signed every archive: the hex HMAC-SHA256 of the
  # bare manifest_sha256 under this host's archive key. Everything else stays
  # as given.
  def signed_as_090(archive)
    copy = Marshal.load(Marshal.dump(archive))
    copy['signature'] = copy['signature'].merge('value' => OpenSSL::HMAC.hexdigest('SHA256', archive_key, copy['manifest_sha256']))
    copy
  end

  def place(store, name, archive)
    File.write(File.join(store.root, 'backups', name), JSON.generate(archive))
    name
  end

  # A backup this host makes, as it wrote it.
  def written(store)
    archive = archive_of(store.create_backup[:path])
    assert_equal 4, archive['version'], 'the fixture: this host writes version 4'
    archive
  end

  # Fails at ee84d46 on the fixture: this host writes version 3.
  def test_c1_a_version_3_archive_signed_as_090_signed_it_verifies_and_restores_as_signed
    store = create
    old = signed_as_090(written(store).merge('version' => 3)) # an archive as Kairomone 0.9.0 wrote and signed it
    as_2 = place(store, 'as_090_relabelled_2.kairomone.json', old.merge('version' => 2))
    assert_equal true, store.verify_backup(file: as_2)[:signed_by_this_host],
                 'the fixture: the HMAC built here is the manifest-only form, which version 2 verifies by too (the residual)'
    file = place(store, 'as_090.kairomone.json', old)
    assert_equal true, store.verify_backup(file: file)[:signed_by_this_host], 'verify counts it as signed by this host'
    restored = store.restore_backup(file: file, target_id: 'twin') # the library's restore: trust :signed, no terminal is asked
    assert_equal [true, 'signed', 3], restored.values_at(:success, :trust, :archive_version)
    record = records(Kairomone::Instance.new(host_root: @host, kairomone: 'twin'), 'kairomone_restored').last
    assert_equal [3, 'signed'], record.values_at('archive_version', 'trust')
  end

  # Fails at ee84d46 on the fixture: this host writes version 3.
  def test_c1_the_version_4_signature_this_host_writes_is_the_hmac_of_its_version_and_manifest
    archive = written(create)
    text = "kairomone-owned-backup version 4 manifest #{archive['manifest_sha256']}" # written out here, not taken from the package
    assert_equal OpenSSL::HMAC.hexdigest('SHA256', archive_key, text), archive['signature']['value']
  end

  # Fails at ee84d46 on the fixture: this host writes version 3.
  def test_c1_a_version_4_archive_relabelled_to_3_or_to_2_is_not_signed
    store = create
    archive = written(store)
    [3, 2].each do |version|
      file = place(store, "relabelled_#{version}.kairomone.json", archive.merge('version' => version)) # the signature as this host made it
      assert_equal false, store.verify_backup(file: file)[:signed_by_this_host], "relabelled to #{version}, verify does not count it as signed"
      error = assert_raises(Kairomone::Error, "relabelled to #{version}") { store.restore_backup(file: file, target_id: "twin_#{version}") }
      assert_match(/not signed with this host's archive key/, error.message, "relabelled to #{version}, the refusal is the unsigned one")
    end
    assert_equal ['momo'], listing, 'nothing was restored'
  end

  # Fails at ee84d46 on the fixture: this host writes version 3.
  def test_c1_a_version_3_archive_signed_as_090_signed_it_and_relabelled_to_4_is_not_signed
    store = create
    old = signed_as_090(written(store).merge('version' => 3))
    assert_equal true, store.verify_backup(file: place(store, 'as_090.kairomone.json', old))[:signed_by_this_host],
                 'the fixture: as version 3, the archive built here verifies'
    file = place(store, 'as_090_relabelled_4.kairomone.json', old.merge('version' => 4))
    assert_equal false, store.verify_backup(file: file)[:signed_by_this_host], 'relabelled to 4, verify does not count it as signed'
    error = assert_raises(Kairomone::Error) { store.restore_backup(file: file, target_id: 'twin') }
    assert_match(/not signed with this host's archive key/, error.message, 'the refusal is the unsigned one')
    assert_equal ['momo'], listing, 'nothing was restored'
  end

  # --- C5 ---

  # The same individual, served through a ledger that cannot save a knowledge
  # record (as in test_kairomone.rb's swallowed-failure check).
  def flaky(store)
    failing = Class.new(Kairomone::AtomicLedgerBackend) do
      def save_all_blocks(blocks)
        last = blocks.last
        data = last.is_a?(Hash) ? (last[:data] || last['data']) : last.data
        raise KairosMcp::Storage::Error, 'simulated disk write failure' if Array(data).any? { |d| d.include?('"knowledge_update"') }

        super
      end
    end.new(storage_dir: File.join(store.root, 'storage'), blockchain_file: File.join(store.root, 'storage/blockchain.json'),
            action_log_file: File.join(store.root, 'storage/action_log.jsonl'))
    Kairomone::Instance.new(host_root: @host, kairomone: 'momo', backend: failing)
  end

  def knowledge_updates(store, id)
    store.chain.chain.drop(1).flat_map { |b| b.data.map { |d| JSON.parse(d) } }
         .select { |r| r['type'] == 'knowledge_update' && r['knowledge_id'] == id }
  end

  # Passes at 372ff54.
  def test_c5_an_unrecorded_entry_whose_file_was_edited_stays_pending_through_an_identical_retry
    store = create
    capture_io do
      %w[tea coffee].each do |id|
        lost = flaky(store).create_knowledge(id: id, title: id.capitalize, content: "The owner drinks #{id}")
        assert lost[:pending] && lost[:data_written] && !lost[:recorded_on_chain], "the fixture: #{id} landed without its record (#{lost.inspect})"
      end
    end
    md = File.join(store.root, 'knowledge/tea/tea.md')
    stored = File.binread(md)
    assert stored.start_with?("---\n"), 'the fixture: the entry opens with its frontmatter'
    edited = "---\nedited_by: the owner\n#{stored.delete_prefix("---\n")}" # one frontmatter field added by hand
    File.binwrite(md, edited)
    read = store.read_knowledge(id: 'tea')
    assert_equal ['Tea', 'The owner drinks tea'], [read[:title], read[:content]], 'the fixture: the edit leaves the title and content as they read'
    assert_equal 2, store.status[:integrity][:pending_count], 'the fixture: both entries are pending'
    # The storage works again: both retries go through the healthy store.
    again = store.create_knowledge(id: 'tea', title: 'Tea', content: 'The owner drinks tea')
    assert again[:pending] && !again[:success] && !again[:recorded_on_chain], "the identical retry of the edited entry answers #{again.inspect}"
    sibling = store.create_knowledge(id: 'coffee', title: 'Coffee', content: 'The owner drinks coffee')
    assert sibling[:success] && sibling[:recorded_on_chain],
           "the fixture: the unedited sibling is completed by its identical retry, so the edit is what holds tea back (#{sibling.inspect})"
    assert_equal [], knowledge_updates(store, 'tea'), 'no knowledge_update is recorded for the edited entry'
    assert_equal 1, knowledge_updates(store, 'coffee').length
    assert_equal edited, File.binread(md), 'the retry leaves the edited bytes as they stand'
    assert_equal 1, store.status[:integrity][:pending_count], 'the edited entry stays pending'
    assert_raises(Kairomone::Error) { store.create_backup }
  end

  # --- C3 ---

  # Rewrites the created_at line of an L2 entry's frontmatter; returns the file.
  def stamp(store, id, value)
    path = File.join(store.root, "context/kairomone/#{id}/#{id}.md")
    bytes = File.binread(path)
    changed = bytes.sub(/^created_at: .*$/, "created_at: #{value}")
    refute_equal bytes, changed, "the fixture: #{id} has a created_at line"
    File.binwrite(path, changed)
    path
  end

  def observe_stamped(store, id, value)
    assert store.observe(id: id, title: "Stamped #{id}", content: "Stamped #{value}")[:success], "the fixture: #{id} is written"
    stamp(store, id, value)
  end

  def recent_of(answer) = answer.fetch('observations').fetch('recent')

  # Fails at 372ff54: the +02:00 entry is listed first.
  def test_c3_recent_is_newest_first_by_the_instant_of_created_at
    store = create
    # Written, stamped and named so that write order, the text of created_at
    # and the ID all put the +02:00 entry first; only its instant does not.
    observe_stamped(store, 'stamp_a_utc', "'2020-01-15T09:00:00Z'")
    observe_stamped(store, 'stamp_b_plus_two', "'2020-01-15T10:00:00+02:00'")
    listed = recent_of(tool(:Status, {}))
    assert_equal %w[stamp_a_utc stamp_b_plus_two], listed.map { |e| e['id'] },
                 "recent, newest first, lists #{listed.map { |e| "#{e['id']} (#{e['created_at']})" }.join(', ')}"
  end

  # Passes at 372ff54.
  def test_c3_a_created_at_the_parser_reads_as_a_time_does_not_make_status_fail
    store = create
    observe_stamped(store, 'stamp_utc', "'2020-01-15T09:00:00Z'")
    dir = File.dirname(observe_stamped(store, 'stamp_time', '2020-01-15 10:30:00 +02:00'))
    assert_kind_of Time, KairosMcp::AnthropicSkillParser.parse(dir).frontmatter['created_at'], 'the fixture: the frontmatter parser reads it as a Time'
    status = store.status
    assert_nil status[:error]
    assert_includes status[:observations][:recent].map { |e| e['id'] }, 'stamp_time'
    answer = tool(:Status, {})
    assert_nil answer['error']
    assert_includes recent_of(answer).map { |e| e['id'] }, 'stamp_time'
  end

  # Fails at 372ff54: status answers "can't modify frozen Time" and lists no recent entry.
  def test_c3_a_frozen_time_created_at_does_not_make_status_fail
    store = create
    observe_stamped(store, 'stamp_time', '2020-01-15 10:30:00 +02:00')
    original = KairosMcp::AnthropicSkillParser.method(:extract_frontmatter)
    handed = 0
    freezing = lambda do |content|
      front, body = original.call(content)
      if (at = front['created_at']).is_a?(Time) && !at.utc?
        front['created_at'] = at.freeze
        handed += 1
      end
      [front, body]
    end
    status = answer = nil
    KairosMcp::AnthropicSkillParser.stub(:extract_frontmatter, freezing) do
      status = store.status
      answer = tool(:Status, {})
    end
    assert_operator handed, :>, 0, 'the fixture: status read the entry through the frontmatter parser'
    assert_nil status[:error]
    assert_includes status[:observations][:recent].map { |e| e['id'] }, 'stamp_time'
    assert_nil answer['error']
    assert_includes recent_of(answer).map { |e| e['id'] }, 'stamp_time'
  end
end
