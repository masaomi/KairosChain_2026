# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area "backup" (log/kairomone_audit_20261119/backup_findings.md,
# finding 5). Instance.load_archive admits at most MAX_ENTRIES * 4 + 4_000
# (8,000) files. Instance#create_backup writes however many the path set
# holds. Proposals are never removed and have no cap, so an individual can
# hold more. Past that count create_backup writes and signs an archive, then
# refuses it as unreadable ("Invalid backup file count") and leaves it in
# backups/. No backup of that individual can be made again.
#
# The fixture writes the proposal files directly, each with the bytes
# write_piece would give a profile draft (JSON.pretty_generate + "\n", named
# by their sha256): the same files 8,000 kairomone_profile propose calls
# leave, without their 8,000 fsyncs.
#
# The test named "..._more_files_than_the_reader_admits_..." fails on
# 77be988. The other is the neighbouring correct case and passes.
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditBackupFilecountTest < Minitest::Test
  include Kairomone09Support

  READER_LIMIT = Kairomone::Instance::MAX_ENTRIES * 4 + 4_000

  # Brings the number of files in the individual's path set to total.
  def fill(store, total)
    dir = File.join(store.root, 'proposals')
    FileUtils.mkdir_p(dir)
    piece = Kairomone::Profile.build(PROFILE, origin: 'proposal')
    base = store.send(:backup_paths).length # what the new individual holds: its ledger and its profile version
    (total - base).times do |i|
      doc = { 'kind' => 'profile', 'piece' => piece.merge('name' => "Draft #{i}"), 'material_kind' => 'none', 'proposed_at' => Time.now.utc.iso8601 }
      bytes = JSON.pretty_generate(doc) + "\n"
      File.write(File.join(dir, "#{Digest::SHA256.hexdigest(bytes)}.json"), bytes, perm: 0o600)
    end
    assert_equal total, store.send(:backup_paths).length
    assert_equal total - base, store.proposals[:waiting_total], 'fixture: the files read as waiting profile proposals'
  end

  def test_an_individual_with_more_files_than_the_reader_admits_gets_no_unreadable_backup
    store = create
    fill(store, READER_LIMIT + 1)
    made = begin
      store.create_backup
    rescue Kairomone::Error => e
      e
    end
    left = Dir.children(File.join(store.root, 'backups'))
    if made.is_a?(Hash)
      assert made[:verified]
    else
      assert_empty left, "create_backup wrote and signed an archive of #{READER_LIMIT + 1} files, then refused it (#{made.message}) " \
                         "and left it in backups/ (#{left.length} file, #{left.sum { |f| File.size(File.join(store.root, 'backups', f)) }} bytes)"
    end
  end

  # The neighbouring correct case: one file fewer.
  def test_at_the_readers_limit_the_backup_is_made_and_verified
    store = create
    fill(store, READER_LIMIT)
    made = store.create_backup
    assert_equal [true, READER_LIMIT], made.values_at(:verified, :file_count)
  end
end
