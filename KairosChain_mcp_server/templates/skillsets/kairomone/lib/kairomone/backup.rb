# frozen_string_literal: true

require 'openssl'

module Kairomone
  # The host's archive key (design v0.6 M15, option A): 32 random bytes made at
  # the first backup, outside every individual and never in an archive. A
  # backup carries an HMAC-SHA256 under the key (signed_text) and the key's
  # fingerprint; whoever holds the key can sign an archive this host restores
  # without asking. A lost key turns the owner's own backups into unsigned
  # archives, restored at a terminal.
  module ArchiveKey
    PATH = 'kairomone-keys/archive.key'

    module_function

    def load(host_root, create: false)
      path = Paths.checked(host_root, PATH)
      unless File.exist?(path) || File.symlink?(path)
        return nil unless create

        # Made under a lock and renamed into place whole: the key path never
        # holds a partial key, and a concurrent first backup finds the one key.
        Paths.mkdir(host_root, File.dirname(PATH))
        lock = Paths.checked(host_root, "#{File.dirname(PATH)}/.lock")
        Paths.regular_file!(lock, optional: true, limit: 1024)
        File.open(lock, File::RDWR | File::CREAT, 0o600) do |io|
          io.flock(File::LOCK_EX)
          Paths.write(host_root, PATH, SecureRandom.random_bytes(32)) unless File.exist?(path) || File.symlink?(path)
        end
      end
      key = Paths.read(host_root, PATH, limit: 32)
      raise Error, "The archive key #{PATH} is not 32 bytes; inspect it" unless key.bytesize == 32

      key
    end

    def fingerprint(key) = Digest::SHA256.hexdigest(key)

    # What an archive of this version signs. Each version keeps the rule of
    # the Kairomone that wrote it, so no version has two signing rules (the
    # operator's ruling of 2026-11-29 on booklet backup 1: a new version 4
    # rather than a changed version 3). Versions 2 (0.8) and 3 (0.9.0) signed
    # the manifest hash alone, and the archives they wrote still verify that
    # way. Version 4 (0.9.1) signs the archive version and the manifest
    # hash: the version picks the rules an archive is judged by and a restore
    # records it, so a version-4 archive relabelled as 3 or 2 is not signed,
    # nor is a version-2 or -3 archive relabelled as 4. Identity, listing_id,
    # scope and created_at stay outside.
    # The residual, for legacy archives only and as before 0.9.1: versions 2
    # and 3 both sign the bare manifest hash, so a version-3 archive
    # relabelled as 2 still verifies (and a version-2 one relabelled as 3).
    # It is read by the rules of the version it now names: version 2's path
    # set refuses skills/ files.
    def signed_text(manifest_sha256, version)
      return manifest_sha256 if [2, 3].include?(version)

      "#{Instance::ARCHIVE_FORMAT} version #{version} manifest #{manifest_sha256}"
    end

    # The signature value an archive of this version carries: the hex
    # HMAC-SHA256 of signed_text under the key.
    def sign(key, manifest_sha256, version:) = OpenSSL::HMAC.hexdigest('SHA256', key, signed_text(manifest_sha256, version))

    # Whether the key signed the archive by its version's rule (signed_text):
    # versions 2 and 3 by the manifest alone, version 4 by the version and
    # the manifest. So a version-3 backup Kairomone 0.9.0 made verifies here,
    # as a version-2 backup 0.8 made does, and an archive whose version was
    # changed between 4 and an older one does not.
    def valid?(archive, key)
      sig = archive['signature']
      return false unless key && Instance::SIGNED_VERSIONS.include?(archive['version']) && sig.is_a?(Hash) && sig['algorithm'] == 'HMAC-SHA256'
      return false unless sig['key_sha256'] == fingerprint(key) && sig['value'].is_a?(String) && sig['value'].bytesize == 64

      OpenSSL.fixed_length_secure_compare(sig['value'], sign(key, archive['manifest_sha256'].to_s, version: archive['version']))
    end
  end

  class Instance
    ARCHIVE_FORMAT = 'kairomone-owned-backup'
    FILE_LIMIT = 1_048_576
    LEDGER_LIMIT = 16 * 1024 * 1024
    TOTAL_LIMIT = 64 * 1024 * 1024
    ARCHIVE_LIMIT = 96 * 1024 * 1024
    # The files one archive holds at most. The reader admits no more, so the
    # writer refuses an individual that holds more before it writes anything.
    ARCHIVE_FILES_MAX = MAX_ENTRIES * 4 + 4_000
    LEDGER_PATH = 'storage/blockchain.json'
    # One path set serves backup and restore (M15). Lock files, temporary
    # files, backups/, exports/ and l1_history/ are outside it: never carried,
    # never looked at by restore.
    FIXED_PATHS = ['profile.json', 'profession.json', 'growth/state.json', 'growth/runs.json', 'transplants.json',
                   'companion/state.json', 'companion/memory-gate.json', LEDGER_PATH].freeze
    PIECE_DIRS = { 'profile' => '.json', 'professions' => '.json', 'art' => '.svg', 'proposals' => '.json', 'lineage' => '.json',
                   'skills' => '.json' }.freeze
    # The accepted pieces an archive of each version must carry: the kinds
    # its writer knew. An archive is judged by the rules of the version that
    # wrote it, never by newer ones (Inv 1): version 1 (0.6.1) restores with
    # what it holds, version 2 (0.8) must hold the 0.8 kinds, versions 3
    # (0.9.0) and 4 (0.9.1) every kind, skills included.
    # A drawing's form (0.9) is held by the proposal it was accepted from,
    # whose sha256 its record names beside the form's: that proposal is an
    # accepted piece too.
    PIECE_KINDS_08 = { 'kairomone_profile' => 'profile', 'kairomone_profession' => 'professions', 'kairomone_art' => 'art' }.freeze
    PIECE_KINDS = PIECE_KINDS_08.merge('kairomone_skill' => 'skills', 'kairomone_art_form' => 'proposals').freeze
    # The version this Kairomone writes, and the versions whose signature it
    # checks (ArchiveKey.valid?). Version 4 changed only what the signature
    # covers (ArchiveKey.signed_text): its paths and pieces are version 3's.
    ARCHIVE_VERSION = 4
    SIGNED_VERSIONS = [2, 3, 4].freeze
    # Piece directories the 0.8 path set did not hold, by the first version
    # that holds them (each later version holds them too).
    PIECE_DIRS_SINCE = { 'skills' => 3 }.freeze

    # version: the archive version whose path set applies (default: this
    # Kairomone's own).
    def self.backup_path?(relative, version = ARCHIVE_VERSION)
      return false unless relative.is_a?(String)
      return true if FIXED_PATHS.include?(relative)

      parts = relative.split('/')
      if parts.length == 3 && parts[0] == 'knowledge'
        return Paths::ID.match?(parts[1]) && parts[2] == "#{parts[1]}.md"
      end
      if parts.length == 4 && parts[0] == 'context' && [L2_SESSION, CHAT_SESSION].include?(parts[1])
        return Paths::ID.match?(parts[2]) && parts[3] == "#{parts[2]}.md"
      end
      if parts.length == 2 && PIECE_DIRS.key?(parts[0]) && version >= PIECE_DIRS_SINCE.fetch(parts[0], 1)
        return parts[1].match?(/\A[0-9a-f]{64}#{Regexp.escape(PIECE_DIRS[parts[0]])}\z/)
      end
      false
    end

    # The accepted piece kinds an archive of this version must carry
    # (versions 3 and 4: every kind).
    def self.required_piece_kinds(version)
      case version
      when 1 then {}
      when 2 then PIECE_KINDS_08
      else PIECE_KINDS
      end
    end

    # Creates a version-4 backup in this individual's backups/ and verifies
    # the file just written. Refused, listing them, when a piece the ledger
    # records as accepted is absent and not recorded missing. Refused before
    # anything is written when the path set holds more files than an archive
    # may. A file that does not verify is removed, so a backup that is not
    # made leaves nothing in backups/.
    def create_backup
      written = autonomy.synchronize do
        with_lock do
          ensure_initialized!
          raise Error, 'Restored targets are read-only' if @restored
          snapshot = status
          backup_ready!(snapshot)
          ledger = chain
          absent = absent_accepted_pieces(ledger)
          unless absent.empty?
            raise Error, "Backup refused: accepted pieces are absent (#{absent.map { |p| "#{p['kind']} #{p['sha256'][0, 12]}" }.join(', ')}). " \
                         'If they are lost, record them at a terminal: ruby .kairos/skillsets/kairomone/scripts/kairomone.rb backup missing ...'
          end
          paths = backup_paths
          if paths.length > ARCHIVE_FILES_MAX
            raise Error, "Backup refused: this Kairomone holds #{paths.length} files in the backup path set, and an archive holds at most " \
                         "#{ARCHIVE_FILES_MAX}. Nothing was written."
          end
          total = 0
          files = paths.map do |relative|
            bytes = Paths.read(root, relative, limit: relative == LEDGER_PATH ? LEDGER_LIMIT : FILE_LIMIT)
            total += bytes.bytesize
            raise Error, 'Owned backup exceeds the 64 MiB total limit' if total > TOTAL_LIMIT
            { 'path' => relative, 'size' => bytes.bytesize, 'sha256' => Digest::SHA256.hexdigest(bytes), 'content_base64' => Base64.strict_encode64(bytes) }
          end
          key = ArchiveKey.load(host_root, create: true)
          manifest = self.class.manifest_hash(files)
          # identity and listing_id are informational: the signature covers the
          # archive version and the manifest only (ArchiveKey.signed_text), and
          # restore reads the identity from the files.
          signature = ArchiveKey.sign(key, manifest, version: ARCHIVE_VERSION)
          archive = { 'format' => ARCHIVE_FORMAT, 'version' => ARCHIVE_VERSION, 'created_at' => Time.now.utc.iso8601,
                      'identity' => identity(ledger), 'listing_id' => listing_id,
                      'scope' => BACKUP_SCOPE, 'excluded' => BACKUP_EXCLUDED, 'files' => files, 'manifest_sha256' => manifest,
                      'signature' => { 'algorithm' => 'HMAC-SHA256', 'key_sha256' => ArchiveKey.fingerprint(key), 'value' => signature } }
          bytes = JSON.pretty_generate(archive) + "\n"
          raise Error, 'Encoded backup exceeds the 96 MiB limit' if bytes.bytesize > ARCHIVE_LIMIT
          name = "kairomone-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}-#{SecureRandom.hex(4)}.kairomone.json"
          [name, Paths.write(root, "backups/#{name}", bytes)]
        end
      end
      name, path = written
      # Verify the bytes just delivered, not only the in-memory source. The
      # registry lock this takes is never taken while an individual lock is held.
      verified = nil
      begin
        verified = verify_backup(file: name)
      ensure
        # Whatever stopped the verification, the file it did not pass is not
        # a backup. Its name is this call's own, so nothing else is removed.
        File.delete(path) if verified.nil? && File.file?(path)
      end
      verified.merge(success: true, file: name, path: path, scope: BACKUP_SCOPE, excluded: BACKUP_EXCLUDED, kairomone: address)
    end

    # Offline check of one of this individual's backups in a staging area.
    def verify_backup(file:)
      bytes = read_archive_file(file, inbox: false)
      @host.with_registry_lock do
        archive, files = self.class.load_archive(bytes)
        @host.stage do |staged|
          staged.place_archive_files!(files)
          snapshot = staged.status
          staged.send(:backup_ready!, snapshot)
          absent = staged.send(:absent_accepted_pieces, staged.chain, kinds: self.class.required_piece_kinds(archive['version']))
          raise Error, 'The archive lacks accepted pieces its ledger names' unless absent.empty?

          { success: true, verified: true, file: file, file_count: files.length, version: archive['version'],
            manifest_sha256: archive['manifest_sha256'], integrity: snapshot[:integrity],
            signed_by_this_host: ArchiveKey.valid?(archive, ArchiveKey.load(host_root)),
            authenticity: 'SHA-256 consistency, and an HMAC signature when this host made it; the archive is not encrypted' }
        end
      end
    end

    # Restores one of this individual's own backups as a separate listed
    # individual (its twin) under target_id. Only an archive signed with this
    # host's key restores this way.
    def restore_backup(file:, target_id:)
      raise Error, "Name a target_id: this backup's Kairomone (#{identity}) is already listed, so its copy is listed under another ID" if target_id.nil?
      Paths.id!(target_id)
      raise Error, 'Restored targets are read-only' if @restored
      @host.restore(read_archive_file(file, inbox: false), listing_id: target_id, trust: :signed)
    end

    # Restores an archive the owner placed in <data_dir>/kairomone-inbox/. Its
    # identity must be the expected one; it is listed under that identity, or
    # under target_id when the identity is already listed.
    # identity: the identity the archive must hold (dot_id: its name before 0.8).
    def restore_new(file:, identity: nil, dot_id: nil, target_id: nil)
      expected = Instance.renamed_id!(identity, dot_id, 'identity')
      Paths.id!(target_id) if target_id
      raise Error, 'Restored inspection targets cannot activate another instance' if @restored
      result = @host.restore(read_archive_file(file, inbox: true), expected_identity: expected, listing_id: target_id, trust: :signed)
      @root ||= result[:path]
      result
    end

    # Writes archive files into a staging root (no OS extractor: no symlinks,
    # hardlinks, devices, traversal or archive-chosen directories).
    def place_archive_files!(files)
      STORE_DIRS.each { |dir| Paths.mkdir(root, dir) }
      files.each { |relative, bytes| Paths.write(root, relative, bytes) }
    end

    def self.manifest_hash(files)
      Digest::SHA256.hexdigest(JSON.generate(files.map { |entry| entry.slice('path', 'size', 'sha256') }))
    end

    # Integrity only (manifest, every file's hash, path set, sizes, UTF-8):
    # nothing in an archive is judged by rules newer than its data.
    def self.load_archive(bytes)
      archive = JSON.parse(bytes)
      raise Error, 'Unsupported backup format' unless archive.is_a?(Hash) && archive['format'] == ARCHIVE_FORMAT
      # The version picks the rules below and is recorded by a restore, so it
      # is one of the integers a writer wrote: 2.0 equals 2 and is not one.
      # Versions 1 to 4 are read; a later one is refused before its
      # signature is looked at, as a newer Kairomone's.
      raise Error, 'Invalid backup: the archive version is not an integer' unless archive['version'].is_a?(Integer)
      unless archive['version'].between?(1, ARCHIVE_VERSION)
        raise Error, "This backup is archive version #{archive['version'].to_s[0, 16]}; Kairomone #{Kairomone::VERSION} reads versions 1–#{ARCHIVE_VERSION} " \
                     '(a newer Kairomone wrote it: restore it there)'
      end
      files = archive['files']
      raise Error, 'Invalid backup file count' unless files.is_a?(Array) && files.length.between?(1, ARCHIVE_FILES_MAX)
      seen = {}
      total = 0
      decoded = files.map do |entry|
        raise Error, 'Invalid archive entry' unless entry.is_a?(Hash) && entry.keys.sort == %w[content_base64 path sha256 size]
        relative = entry['path']
        raise Error, 'Forbidden or duplicate archive path' unless backup_path?(relative, archive['version']) && !seen[relative]
        seen[relative] = true
        size = entry['size']
        maximum = relative == LEDGER_PATH ? LEDGER_LIMIT : FILE_LIMIT
        raise Error, 'Invalid archive entry size' unless size.is_a?(Integer) && size.between?(0, maximum)
        total += size
        raise Error, 'Backup expands beyond the 64 MiB limit' if total > TOTAL_LIMIT
        encoded = entry['content_base64']
        raise Error, 'Invalid base64 payload' unless encoded.is_a?(String) && encoded.bytesize <= ((maximum + 2) / 3) * 4
        contents = Base64.strict_decode64(encoded)
        raise Error, 'Backup checksum or size mismatch' unless contents.bytesize == size && Digest::SHA256.hexdigest(contents) == entry['sha256']
        raise Error, "Archive file #{relative} is not UTF-8 text" unless contents.dup.force_encoding(Encoding::UTF_8).valid_encoding?
        [relative, contents]
      end
      raise Error, 'Backup holds neither a profile nor a ledger' unless seen['profile.json'] || seen[LEDGER_PATH]
      raise Error, 'Backup manifest checksum mismatch' unless manifest_hash(files) == archive['manifest_sha256']
      [archive, decoded]
    rescue JSON::ParserError, ArgumentError => e
      raise Error, "Invalid backup: #{e.message}"
    end

    # The owner records accepted pieces as lost, at a terminal, so a backup
    # can proceed without them (M15).
    def record_missing_interactive(pieces:, reason:, tty_in:, tty_out:, nonce: self.class.rebaseline_nonce)
      reason = text!(reason, 'reason', 512)
      say = ->(line) { tty_out.puts tty_safe(line) }
      wanted = pieces.map { |p| { 'kind' => p[:kind] || p['kind'], 'sha256' => p[:sha256] || p['sha256'] } }
      # Checked under the locks, shown and answered with no lock held (as the
      # L0 re-baseline does), then checked again under the locks and recorded.
      check = lambda do
        ensure_writable!('L2')
        unknown = wanted - absent_accepted_pieces(chain)
        raise Error, "Not absent accepted pieces: #{unknown.map { |p| "#{p['kind']} #{p['sha256']}" }.join(', ')}" unless unknown.empty? && !wanted.empty?
      end
      autonomy.synchronize { with_lock { check.call } }
      say.call "Kairomone: #{listing_id} (#{name})"
      wanted.each { |p| say.call "  lost #{p['kind']} #{p['sha256']}" }
      say.call "Reason:   #{reason}"
      say.call "上に挙げたファイルを失われたものとして記録するには #{nonce} と入力してください。ほかの入力では取り消しになります。"
      tty_out.print "Type #{nonce} to record these pieces as lost (anything else cancels): "
      tty_out.flush
      unless tty_in.gets.to_s.strip == nonce
        say.call 'Cancelled. Nothing was recorded.'
        say.call '取り消しました。何も記録していません。'
        return { success: false, recorded: false, reason: 'nonce_mismatch' }
      end
      autonomy.synchronize do
        with_lock do
          check.call
          block = Records.append!(chain, [{ 'type' => 'kairomone_missing', 'pieces' => wanted, 'reason' => reason }], -> { chain })
          say.call "Recorded as block ##{block.index}."
          say.call "ブロック ##{block.index} として記録しました。"
          { success: true, recorded: true, block: block.index, pieces: wanted, kairomone: address }
        end
      end
    end

    private

    def read_archive_file(file, inbox:)
      raise Error, 'Backup filename must be a basename ending in .kairomone.json' unless file.is_a?(String) && Paths::BACKUP_NAME.match?(file)
      inbox ? Paths.read(host_root, "kairomone-inbox/#{file}", limit: ARCHIVE_LIMIT) : Paths.read(root, "backups/#{file}", limit: ARCHIVE_LIMIT)
    end

    # Exactly the files of the path set that exist.
    def backup_paths
      paths = FIXED_PATHS.select { |relative| File.exist?(Paths.checked(root, relative)) }
      paths += entry_ids('knowledge').map { |id| "knowledge/#{id}/#{id}.md" }
      [L2_SESSION, CHAT_SESSION].each do |session|
        paths += entry_ids("context/#{session}", optional: true).map { |id| "context/#{session}/#{id}/#{id}.md" }
      end
      PIECE_DIRS.each_key do |dir|
        path = Paths.checked(root, dir)
        next unless File.directory?(path)

        Dir.children(path).sort.each do |name|
          relative = "#{dir}/#{name}"
          paths << relative if self.class.backup_path?(relative) && File.file?(Paths.checked(root, relative))
        end
      end
      paths.sort
    end

    # Accepted pieces (profile versions, professions, drawings and the
    # proposals holding their forms, skills — retired ones too, since
    # versions stay readable) that the files do not hold (piece_held?) and
    # that no kairomone_missing or kairomone_restored record excuses.
    # kinds: the piece kinds to look at (an older archive's own set).
    def absent_accepted_pieces(ledger, kinds: PIECE_KINDS)
      accepted = []
      excused = []
      Records.each(ledger) do |record, _|
        if (dir = kinds[record['type']]) && Progression::SHA.match?(record['sha256'].to_s)
          accepted << { 'kind' => dir, 'sha256' => record['sha256'] }
          if record['type'] == 'kairomone_art' && kinds.key?('kairomone_art_form') && Progression::SHA.match?(record['form_sha256'].to_s) &&
             Progression::SHA.match?(record['proposal_sha256'].to_s)
            accepted << { 'kind' => kinds['kairomone_art_form'], 'sha256' => record['proposal_sha256'] }
          end
        elsif %w[kairomone_missing kairomone_restored].include?(record['type'])
          key = record['type'] == 'kairomone_missing' ? 'pieces' : 'missing'
          Array(record[key]).each { |p| excused << { 'kind' => p['kind'], 'sha256' => p['sha256'] } if p.is_a?(Hash) }
        end
      end
      accepted.uniq.reject { |p| excused.include?(p) || piece_held?(p['kind'], p['sha256']) }
    end

    # Whether the files hold this piece. A piece is content-addressed: its
    # file is named by the sha256 of its bytes (write_piece, accept_art), so
    # a file of that name with other bytes is not the piece, and the piece is
    # absent as if no file were there. Only the hash is asked, never today's
    # shape rules: nothing stored is judged by rules newer than its data.
    def piece_held?(kind, sha)
      relative = "#{kind}/#{sha}#{PIECE_DIRS[kind]}"
      File.file?(Paths.checked(root, relative)) && Digest::SHA256.hexdigest(Paths.read(root, relative, limit: FILE_LIMIT)) == sha
    end

    def backup_ready!(snapshot)
      if snapshot.dig(:chat_memory, :pending_count).to_i.positive?
        raise Error, 'Resolve pending chat summary before backup or restore'
      end
      raise Error, "Cannot back up or restore an unverified instance: #{snapshot[:error]}" if snapshot[:error] || !snapshot[:initialized]
      integrity = snapshot[:integrity]
      state_ok = integrity[:state] == 'readable' || (integrity[:state] == 'absent' && snapshot[:knowledge][:count].zero?)
      raise Error, 'Cannot back up or restore: corrupt, unreadable or unrecorded canonical data' unless state_ok && integrity[:pending_count].zero?
    end
  end

  class Host
    # A staging root that cleanup never meets: the caller holds the registry
    # lock. Nothing in it is listed; it is removed when the block ends.
    def stage
      raise Error, 'Staging needs the registry lock' unless @registry_locked

      Paths.mkdir(host_root, STAGING)
      path = Paths.checked(host_root, "#{STAGING}/s#{SecureRandom.hex(12)}")
      Dir.mkdir(path, 0o700)
      begin
        yield Instance.new(host_root: host_root, root: path)
      ensure
        FileUtils.remove_entry_secure(path) if File.directory?(path) && !File.symlink?(path)
      end
    end

    # Restores an archive as a new listed individual (Inv 1, M15). trust:
    # :signed (MCP and library: only an archive signed with this host's key)
    # or a callable that is shown the archive's free text at a terminal and
    # answers whether the owner confirmed. A trusted archive restores as
    # stored: integrity only, assembled in staging, kairomone_restored
    # appended, live runs ended, listed by one rename.
    def restore(bytes, trust:, listing_id: nil, expected_identity: nil)
      Paths.id!(listing_id) if listing_id
      archive, files = Instance.load_archive(bytes)
      signed = ArchiveKey.valid?(archive, ArchiveKey.load(host_root))
      if !signed && !trust.respond_to?(:call)
        raise Error, 'This archive is not signed with this host\'s archive key (a 0.6.1 backup, another machine\'s, or one signed by a lost key). ' \
                     'The owner restores it in their own terminal, where its free text is shown first: for a file in kairomone-inbox/, ' \
                     'ruby .kairos/skillsets/kairomone/scripts/kairomone.rb backup restore-new --file NAME --identity IDENTITY; for a file in ' \
                     'a Kairomone\'s backups/, ... backup restore --kairomone LISTING_ID --file NAME. Add --target-id NEW_ID when the ' \
                     'identity is already listed.'
      end
      unless signed
        # The owner reads the archive's free text and answers with no lock
        # held; the restore below checks everything again under the lock.
        summary = with_registry_lock do
          stage { |staged| staged.restore_summary(archive, restore_checks(staged, archive, files, listing_id, expected_identity)[:missing]) }
        end
        raise Error, 'Cancelled. Nothing was restored.' unless trust.call(summary)
      end
      with_registry_lock do
        listed = nil
        missing = []
        path = assemble(listing_id) do |staged|
          checked = restore_checks(staged, archive, files, listing_id, expected_identity)
          listed = checked[:listed]
          missing = checked[:missing]
          Records.append!(staged.chain, [{ 'type' => 'kairomone_restored', 'manifest_sha256' => archive['manifest_sha256'],
                                           'archive_version' => archive['version'], 'listing_id' => listed,
                                           'trust' => signed ? 'signed' : 'owner_confirmed', 'missing' => missing }], -> { staged.chain })
          staged.autonomy.end_runs_for_restore!
          listed
        end
        restored = Instance.new(host_root: host_root, root: path)
        integrity = restored.status[:integrity]
        l0 = integrity[:host_l0] || {}
        outcome = { success: true, restored: true, active: true, kairomone: restored.address, path: path,
                    manifest_sha256: archive['manifest_sha256'], archive_version: archive['version'],
                    trust: signed ? 'signed' : 'owner_confirmed', missing: missing, integrity: integrity,
                    warning: 'Backups are unencrypted and may contain private user-authored text. The archived L0 baseline is kept; host L0 is not installed or modified.' }
        outcome[:l0_warning] = "Current host L0 comparison is #{l0[:state]}; growth needs the owner's re-baseline at a terminal" unless l0[:state] == 'unchanged'
        outcome
      end
    end

    private

    # Integrity only: the stored individual must read, hold the expected
    # identity, take a free listing ID, and hold every accepted piece of the
    # kinds its version knew; what it lacks of later kinds (and what a
    # version-1 archive lacks) is reported, never invented.
    def restore_checks(staged, archive, files, listing_id, expected_identity)
      staged.place_archive_files!(files)
      staged.send(:backup_ready!, staged.status)
      identity = staged.identity
      raise Error, "The archive holds #{identity}, not the expected #{expected_identity}" if expected_identity && identity != expected_identity
      listed = listing_id || identity
      raise Error, "#{listed} is already listed on this host; name another listing ID for this restore (its identity stays #{identity})" if listed?(listed)
      required = staged.send(:absent_accepted_pieces, staged.chain, kinds: Instance.required_piece_kinds(archive['version']))
      raise Error, "The archive lacks accepted pieces its ledger names (#{required.length}); refused" unless required.empty?

      { listed: listed, missing: staged.send(:absent_accepted_pieces, staged.chain) }
    end
  end

  class Instance
    # What a terminal restore shows before the owner confirms an unsigned
    # archive (M15; 0.9 Inv 1): profile, direction, personality, the lean in
    # force and its words, the count and titles of chat summaries and of the
    # entries that are not this individual's own growth, the diary's entries,
    # what its walks brought back and what of it was kept, that own growth
    # content appears on the snapshot page, lineage, every skill's name and
    # description, every drawing's form, and the free text of every skill
    # and drawing proposal the archive carries (waiting, answered or
    # superseded) that those lines do not already show.
    def restore_summary(archive, missing)
      ledger = chain
      companion = companion_status[:companion]
      chats = verified_chat_entries.map { |e| e.description.to_s }
      # Only an own growth entry (Instance#own_growth) is left off this
      # screen: an ID, or a cycle record whose entry no longer matches it,
      # does not take an entry off it.
      own = own_growth_entries(own_growth(ledger))
      kinds = l2_kinds(ledger) # a diary entry and a find kept from a walk were not written by the owner
      observed = observation_entries.reject { |e| own.include?(['L2', e['id']]) }
      owned = knowledge_entries(ledger).reject { |e| own.include?(['L1', e['id']]) }.map { |e| "L1 #{e['title']}" } +
              observed.reject { |e| kinds.key?(e['id']) }.map { |e| "L2 #{e['title']}" }
      # The newest ten (Walk::SHOWN, as below) and the number of the rest: an entry a
      # day, or an archive made to, would push the lines above out of the owner's sight.
      written = diary_entries(ledger)
      diaries = written.first(Walk::SHOWN).map { |e| "  - #{e['date']}: #{e['text'].to_s[0, 100]}" }
      diaries << "  - and #{written.length - Walk::SHOWN} older ones, not listed here" if written.length > Walk::SHOWN
      kept_finds = observed.select { |e| kinds[e['id']] == Walk::FIND }.map { |e| "  - #{e['title']}" }
      lineage = Records.of_type(ledger, 'kairomone_lineage').map { |r| "#{r['kind']} from #{Array(r['sources']).map { |s| s['identity'] }.join(' + ')}" }
      lean = lean_view(ledger)
      shown_skills = Set.new
      skills = skill_states(ledger).map do |sha, state|
        piece = skill_piece(sha)
        label = piece ? "#{piece['name']} — #{piece['description']}" : "#{sha[0, 16]}… (its file is absent)"
        shown_skills << label if piece
        "  - #{label}#{state[:accepted] ? '' : ' (retired)'}"
      end
      history = art_history(ledger)
      shown_forms = Set.new(history.filter_map { |d| d['form'] })
      drawings = history.map do |d|
        drawn = d['level'] ? "level #{d['level']}" : "stage #{d['stage'] || 'unknown'}"
        "  - #{d['form'] || '(no form recorded)'} (#{drawn}#{d['missing'] ? ', missing' : ''})"
      end
      # Proposals restore with the archive and reach the composer and the
      # console afterwards, so their free text is shown here too, once.
      said = { 'waiting' => 'waiting', 'accepted' => 'answered', 'chosen' => 'answered', 'superseded' => 'superseded' }
      walk_finds = []
      # The finds of walks over before the newest Walk::SHOWN are counted and not
      # listed: a walk a day would push the lines above out of the owner's sight.
      walks = walk_states(ledger).values
      old_walks = walks[0...-Walk::SHOWN].to_a.map { |s| s[:sha] }
      old_finds = 0
      skill_drafts = []
      drawing_drafts = []
      proposal_items(ledger).sort_by { |sha, doc, _| [doc['proposed_at'].to_s, sha] }.each do |sha, doc, state|
        case doc['kind']
        when 'skill'
          piece = doc['piece'].is_a?(Hash) ? doc['piece'] : {}
          label = "#{piece['name']} — #{piece['description']}"
          skill_drafts << "  - #{label} (#{said[state]})" unless shown_skills.include?(label)
        when 'art'
          next unless doc['form'].is_a?(String) && !shown_forms.include?(doc['form'])

          drawn = doc['level'].is_a?(Integer) ? "level #{doc['level']}" : "stage #{doc['stage'] || 'unknown'}"
          drawing_drafts << "  - #{doc['form']} (#{drawn}, #{said[state]})"
        when Walk::KIND
          next old_finds += Array(doc['finds']).length if state != 'waiting' && old_walks.include?(sha)

          walk = walks.find { |s| s[:sha] == sha }
          now = state == 'waiting' ? 'waiting' : walk && walk_answered?(walk, doc) ? 'answered' : 'ended'
          Array(doc['finds']).each do |f|
            walk_finds << "  - #{f['title']} — #{f['note']} (#{f['url']}) (#{now})" if f.is_a?(Hash)
          end
        end
      end
      skill_drafts.uniq!
      drawing_drafts.uniq!
      cycles = own.count { |layer, _| layer == 'L1' }
      # The copy shown is still staged: its folder, and so its listing ID and
      # the name of one that has none of its own, is a random staging name that
      # says nothing to the owner. The identity stands for both.
      p = profile
      p = p.merge('name' => identity, 'display_name' => identity) unless legacy_profile || current_profile_piece&.dig(:piece, 'name')
      lines = ["Archive version #{archive['version']}, manifest #{archive['manifest_sha256'][0, 16]}…, not signed by this host",
               'このバックアップは、このホストの鍵で署名されていません。',
               "Kairomone: #{identity} (#{p['display_name'] || p['name']})",
               "Profile: #{JSON.generate(p.reject { |k, _| %w[dot_id listing_id display_name host_l0_baseline].include?(k) })}",
               "Direction: #{companion['direction']['preset']} — #{companion['direction']['text']}",
               "Personality: #{companion['personality']}",
               "Lean: #{lean['subjects'].empty? ? 'none' : lean['subjects'].map { |s| s['en'] }.join(', ')}",
               "Lean words: #{lean['owner_words'] || 'none recorded'}",
               "Chat summaries: #{chats.length}"] +
              chats.map { |t| "  - #{t}" } +
              ["Owner-written entries: #{owned.length}"] + owned.map { |t| "  - #{t}" } +
              ["Diary entries: #{written.length}"] + diaries +
              ["Finds kept from walks: #{kept_finds.length}"] + kept_finds +
              ["Finds walks brought back: #{walk_finds.length + old_finds}"] + walk_finds +
              (old_finds.zero? ? [] : ["  - and #{old_finds} of earlier walks, over now, not listed here"]) +
              ["Own growth cycles: #{cycles} — the title, synthesis, finding and source addresses of each appear on the snapshot " \
               'page made for sharing (kairomone_status render_html)',
               # Whose count it is: the archive is unsigned, so nothing in this line may sound checked by this host.
               "このバックアップの記録にある、自分で学んだ回数: #{cycles} 回。各回の題名、まとめ、見つけたこと、出どころのアドレスは、" \
               '人に見せるために作るスナップショットのページに載ります。',
               "Lineage: #{lineage.empty? ? 'none recorded' : lineage.join('; ')}",
               "Skills: #{skills.length}"] + skills +
              ["Skill drafts: #{skill_drafts.length}"] + skill_drafts +
              ["Drawings: #{drawings.length}"] + drawings +
              ["Drawing drafts: #{drawing_drafts.length}"] + drawing_drafts
      lines << "Accepted pieces this archive lacks (restored without them): #{missing.length}" unless missing.empty?
      lines << "このバックアップに入っていない、受け入れた絵やプロフィールなどのファイル: #{missing.length} 個。それらが無いまま復元します。" unless missing.empty?
      lines.map { |l| tty_safe(l) }
    end
  end
end
