# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area "backup" (log/kairomone_audit_20261119/backup_findings.md,
# finding 4). The signature is HMAC-SHA256(host archive key, manifest_sha256),
# and the manifest is the files' paths, sizes and hashes. The archive's
# "version" is outside it, yet it is the field that picks the rules an
# archive is judged by (Instance.backup_path?, Instance.required_piece_kinds)
# and it is written to the restored Kairomone's ledger. So an archive this
# host wrote and signed as version 3 still restores as "signed" after its
# version is changed to 2, and its kairomone_restored record says version 2.
#
# The test named "..._whose_version_was_changed_..." fails on 77be988. The
# other is the neighbouring correct case and passes.
#
# Changed for the operator's ruling of 2026-11-29 (「二つ目（版 4）でお願いします。」,
# booklet backup 1, archive version 4): this Kairomone writes archive version
# 4, signed over "kairomone-owned-backup version 4 manifest <manifest_sha256>",
# while versions 2 and 3 keep the manifest-only signature they were written
# with. So the archive as written is version 4. The relabel case changes that
# 4 to 2 and keeps its meaning: a signed archive whose version was changed
# does not restore as signed. The neighbouring case is renamed from
# ..._version_3 to ..._version_4 and expects version 4 in the answer and in
# the kairomone_restored record.
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditBackupVersionTest < Minitest::Test
  include Kairomone09Support

  def place(store, name, archive)
    File.write(File.join(store.root, 'backups', name), JSON.generate(archive))
    name
  end

  def test_a_signed_archive_whose_version_was_changed_does_not_restore_as_signed
    store = create
    archive = archive_of(store.create_backup[:path])
    assert_equal 4, archive['version']
    signature = archive['signature'].dup
    relabelled = archive.merge('version' => 2) # one field; the manifest and the signature are as this host made them
    assert_equal signature, relabelled['signature']
    file = place(store, 'relabelled.kairomone.json', relabelled)
    restored = begin
      store.restore_backup(file: file, target_id: 'twin')
    rescue Kairomone::Error => e
      e
    end
    if restored.is_a?(Hash)
      record = records(Kairomone::Instance.new(host_root: @host, kairomone: 'twin'), 'kairomone_restored').last
      flunk "an archive this host wrote and signed as version 4 restored with trust #{restored[:trust].inspect} after its version " \
            "was changed to 2; its ledger now records archive_version #{record['archive_version'].inspect}, trust #{record['trust'].inspect}"
    end
    assert_equal ['momo'], listing
  end

  # The neighbouring correct case: the archive as it was written.
  def test_the_archive_as_written_restores_as_signed_version_4
    store = create
    backup = store.create_backup
    restored = store.restore_backup(file: backup[:file], target_id: 'twin')
    assert_equal [true, 'signed', 4], restored.values_at(:success, :trust, :archive_version)
    record = records(Kairomone::Instance.new(host_root: @host, kairomone: 'twin'), 'kairomone_restored').last
    assert_equal [4, 'signed'], record.values_at('archive_version', 'trust')
  end
end
