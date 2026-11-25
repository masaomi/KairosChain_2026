# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area "backup" (log/kairomone_audit_20261119/backup_findings.md,
# finding 6). Paths.read reads with io.read(limit + 1), which returns nil for
# a file of no bytes, and then asks nil for its bytesize: every read of an
# empty file raises NoMethodError. Backup and restore stand on Paths.read.
# The code states what a damaged file does in three places: a key that is
# not 32 bytes is refused by name, an archive that does not parse is an
# invalid backup, and an accepted version whose file is not well formed falls
# back to the one before. An empty file does none of these. It raises an
# untyped error that no `rescue Kairomone::Error` meets.
#
# The three tests named "..._an_empty_..." fail on 77be988. The three
# "..._a_one_byte_..." tests are the neighbouring correct cases (the same
# damage with one byte left) and pass.
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditBackupEmptyfileTest < Minitest::Test
  include Kairomone09Support

  # What the call raised, or nil.
  def raised
    yield
    nil
  rescue StandardError => e
    e
  end

  # --- the archive key (ArchiveKey.load: "is not 32 bytes; inspect it")

  def key_of(bytes)
    store = create
    backup = store.create_backup
    File.binwrite(File.join(@host, 'kairomone-keys/archive.key'), bytes)
    [store, backup]
  end

  def assert_key_refused_by_name(store, backup)
    { 'create' => -> { store.create_backup }, 'verify' => -> { store.verify_backup(file: backup[:file]) },
      'restore' => -> { store.restore_backup(file: backup[:file], target_id: 'twin') } }.each do |name, call|
      error = raised { call.call }
      assert_kind_of Kairomone::Error, error, "backup #{name} with this key raised #{error.class}: #{error&.message}"
      assert_match(/archive key .* is not 32 bytes; inspect it/, error.message)
    end
    assert_equal ['momo'], listing
  end

  def test_an_empty_archive_key_is_refused_as_not_32_bytes
    assert_key_refused_by_name(*key_of(''))
  end

  def test_a_one_byte_archive_key_is_refused_as_not_32_bytes
    assert_key_refused_by_name(*key_of('x'))
  end

  # --- an archive file (load_archive: "Invalid backup: ...")

  def inbox_archive_error(bytes)
    FileUtils.mkdir_p(File.join(@host, 'kairomone-inbox'))
    File.binwrite(File.join(@host, 'kairomone-inbox/cut.kairomone.json'), bytes) # as a copy that was cut short leaves it
    raised { Kairomone::Instance.new(host_root: @host, bind: false).restore_new(file: 'cut.kairomone.json', identity: 'momo') }
  end

  def test_an_empty_archive_file_is_refused_as_an_invalid_backup
    error = inbox_archive_error('')
    assert_kind_of Kairomone::Error, error, "restore_new of an empty archive raised #{error.class}: #{error&.message}"
    assert_match(/Invalid backup/, error.message)
  end

  def test_a_one_byte_archive_file_is_refused_as_an_invalid_backup
    error = inbox_archive_error('x')
    assert_kind_of Kairomone::Error, error
    assert_match(/Invalid backup/, error.message)
  end

  # --- an accepted piece (profile.rb: "the latest accepted profile version
  # whose file is present and well formed, or nil. A version the ledger
  # accepts but the files lack falls back to the one before it (M15)")

  def renamed_with_piece_of(bytes)
    store = create
    sha = store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('name' => 'Renamed'))[:proposal])[:sha256]
    assert_equal 'Renamed', store.name
    File.binwrite(File.join(store.root, "profile/#{sha}.json"), bytes)
    store
  end

  def assert_falls_back(store)
    error = raised { store.name }
    assert_nil error, "reading the name raised #{error.class}: #{error&.message}"
    assert_equal 'Momo', store.name, 'the version before is in force'
    assert_nil store.status[:error]
  end

  def test_an_empty_accepted_profile_version_falls_back_to_the_one_before
    assert_falls_back(renamed_with_piece_of(''))
  end

  def test_a_one_byte_accepted_profile_version_falls_back_to_the_one_before
    assert_falls_back(renamed_with_piece_of('x'))
  end
end
