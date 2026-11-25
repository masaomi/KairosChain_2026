# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area "backup" (log/kairomone_audit_20261119/backup_findings.md,
# finding 3). An accepted piece is a content-addressed file: profile/<sha256>.json
# is the profile version whose bytes hash to that name. Backup, verify and
# restore ask only whether a file of that name exists
# (Instance#absent_accepted_pieces), while every reader asks whether the file
# holds the piece (profile_piece, art_text, read_proposal, skill_piece). So a
# file of the right name with other bytes counts as "held": a backup is made
# and verified without the piece, and a restore reports nothing missing.
#
# The two tests named "..._holds_other_bytes" fail on 77be988. The two
# "..._file_is_gone" tests are the neighbouring correct cases and pass.
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditBackupPiecesTest < Minitest::Test
  include Kairomone09Support

  OTHER_BYTES = "{\"not\": \"the accepted profile version\"}\n"

  # A Kairomone whose second profile version (a new name) is in force.
  def renamed
    store = create
    sha = store.accept_profile(proposal: store.propose_profile(fields: PROFILE.merge('name' => 'Renamed'))[:proposal])[:sha256]
    assert_equal 'Renamed', store.name
    [store, sha]
  end

  def backups(store) = Dir.children(File.join(store.root, 'backups')).sort

  def test_a_backup_is_refused_when_an_accepted_piece_holds_other_bytes
    store, sha = renamed
    File.write(File.join(store.root, "profile/#{sha}.json"), OTHER_BYTES) # same name, other bytes: the version is lost
    refute_equal sha, Digest::SHA256.hexdigest(OTHER_BYTES)
    assert_equal 'Momo', store.name, 'fixture: the reader already treats the version as lacking and falls back to the one before'
    before = backups(store)
    made = begin
      store.create_backup
    rescue Kairomone::Error => e
      e
    end
    if made.is_a?(Hash)
      flunk "a backup was made without the accepted profile version #{sha[0, 12]} and reported #{made.slice(:verified, :signed_by_this_host)}; " \
            "absent_accepted_pieces says #{store.send(:absent_accepted_pieces, store.chain).inspect}"
    end
    assert_equal before, backups(store)
  end

  # The neighbouring correct case: the same loss with the file gone.
  def test_a_backup_is_refused_when_the_accepted_pieces_file_is_gone
    store, sha = renamed
    File.delete(File.join(store.root, "profile/#{sha}.json"))
    assert_equal 'Momo', store.name
    error = assert_raises(Kairomone::Error) { store.create_backup }
    assert_match(/accepted pieces are absent \(profile #{sha[0, 12]}\)/, error.message)
  end

  # The same hole on the reading side, apart from create_backup: an archive
  # whose profile/<sha>.json entry holds other bytes. Signed here with the
  # host's key (the library and MCP path). The terminal path runs the same
  # restore_checks.
  def archive_with(store, sha)
    archive = archive_of(store.create_backup[:path])
    yield archive['files'], "profile/#{sha}.json"
    JSON.generate(resign(archive))
  end

  def test_a_restore_is_refused_when_an_accepted_piece_holds_other_bytes
    store, sha = renamed
    bytes = archive_with(store, sha) do |files, path|
      files[files.index { |f| f['path'] == path }] = file_entry(path, OTHER_BYTES)
    end
    restored = begin
      Kairomone::Host.new.restore(bytes, trust: :signed, listing_id: 'copy')
    rescue Kairomone::Error => e
      e
    end
    if restored.is_a?(Hash)
      copy = Kairomone::Instance.new(host_root: @host, kairomone: 'copy')
      flunk "an archive without the accepted profile version #{sha[0, 12]} restored (trust #{restored[:trust]}) with " \
            "missing: #{restored[:missing].inspect}; the copy is named #{copy.name.inspect}, the archived Kairomone was Renamed"
    end
    assert_match(/lacks accepted pieces/, restored.message)
    assert_equal ['momo'], listing
  end

  # The neighbouring correct case: the same archive with the entry left out.
  def test_a_restore_is_refused_when_the_accepted_pieces_file_is_gone
    store, sha = renamed
    bytes = archive_with(store, sha) { |files, path| files.reject! { |f| f['path'] == path } }
    error = assert_raises(Kairomone::Error) { Kairomone::Host.new.restore(bytes, trust: :signed, listing_id: 'copy') }
    assert_match(/lacks accepted pieces/, error.message)
    assert_equal ['momo'], listing
  end
end
