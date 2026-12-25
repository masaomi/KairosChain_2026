# frozen_string_literal: true

module Kairomone
  # Raised when a call names no Kairomone and the host lists more than one.
  class AmbiguousError < Error
    attr_reader :listing

    def initialize(listing)
      @listing = listing
      super("#{listing.length} Kairomones live on this host; name one with kairomone: " + listing.map { |l| l[:listing_id] }.join(', '))
    end
  end

  # The host side of "many individuals" (design v0.6 Inv 1, M1, M2). A host
  # lists the individual made before 0.8 in its legacy slot (<data_dir>/kairomone,
  # listed under its identity) and every directory under <data_dir>/kairomones/.
  # An individual enters the host only whole: it is assembled under
  # kairomones/.staging/ while the registry lock is held and becomes listed by
  # one rename. Lock order: registry, then individuals in listing-ID order, and
  # within one individual the growth lock before the instance lock; the policy
  # lock is a leaf; the registry is never taken while an individual lock is
  # held. 0.8 never creates the legacy slot.
  class Host
    LEGACY = 'kairomone'
    REGISTRY = 'kairomones'
    STAGING = 'kairomones/.staging'
    REGISTRY_LOCK = 'kairomones/.registry.lock'
    # Creation drafts (check fixes 2026-12-17, V2): one file per draft, named
    # by the sha256 of its bytes. Only the newest waits, for a day at most.
    DRAFTS = 'kairomone-drafts'
    DRAFT_FILE = /\A[0-9a-f]{64}\.json\z/
    DRAFT_WAIT = 24 * 3600
    DRAFT_LIMIT = 64 * 1024
    # How often a read of the drafts is repeated when their files changed under it.
    DRAFT_RESCANS = 3
    # Whether a Kairomone made here starts with its chat memory switch on
    # (update of 2026-12-24, P3: provisional). false brings back the start
    # with it off; those already made keep the setting they have either way.
    MEMORY_FROM_BIRTH = true

    attr_reader :host_root

    def initialize(host_root: KairosMcp.data_dir)
      @host_root = Host.real_root(host_root)
    end

    # The real path of a data directory, whether or not it exists yet. The
    # owner names the data directory and may reach it through a linked folder
    # (/tmp on macOS, a folder that is itself a link); every path below it is
    # then derived from this real path and checked to hold no link
    # (Paths.checked). For a directory still to be made, that is the real path
    # of the nearest folder that exists followed by the part to be made, which
    # is where with_registry_lock makes it. So a host is read and written
    # under one path before and after its first write.
    def self.real_root(path)
      existing = File.expand_path(path)
      to_make = []
      until File.exist?(existing)
        parent = File.dirname(existing)
        break if parent == existing

        to_make.unshift(File.basename(existing))
        existing = parent
      end
      File.join(File.realpath(existing), *to_make)
    end

    # [{ listing_id:, root:, legacy: }], sorted by listing ID. Directories that
    # are not individuals (no recognisable identity) are not listed.
    def listing
      found = []
      legacy_root = Paths.checked(host_root, LEGACY)
      if File.file?(Paths.checked(host_root, "#{LEGACY}/profile.json"))
        identity = Instance.legacy_identity(legacy_root)
        found << { listing_id: identity, root: legacy_root, legacy: true } if identity
      end
      registry = Paths.checked(host_root, REGISTRY)
      if File.directory?(registry) && !File.symlink?(registry)
        Dir.children(registry).sort.each do |name|
          next unless Paths::ID.match?(name)

          root = Paths.checked(host_root, "#{REGISTRY}/#{name}")
          next unless File.directory?(root) && !File.symlink?(root)
          # An individual has a ledger (or, restored from 0.6.1, a profile).
          next unless %w[storage/blockchain.json profile.json].any? { |f| File.file?(Paths.checked(host_root, "#{REGISTRY}/#{name}/#{f}")) }

          found << { listing_id: name, root: root, legacy: false }
        end
      end
      ids = found.map { |l| l[:listing_id] }
      raise Error, "Two individuals are listed as #{(ids.select { |i| ids.count(i) > 1 }).uniq.join(', ')}; inspect #{host_root}" unless ids.uniq.length == ids.length

      found.sort_by { |l| l[:listing_id] }
    end

    def listed?(listing_id) = listing.any? { |l| l[:listing_id] == listing_id }

    # The root of the named individual, or of the only one when none is named.
    # Returns nil when the host lists none and none is named.
    def root_for(listing_id = nil)
      all = listing
      if listing_id
        Paths.id!(listing_id)
        found = all.find { |l| l[:listing_id] == listing_id } or raise Error, "No Kairomone is listed as #{listing_id} on this host"
        return found[:root]
      end
      return nil if all.empty?
      raise AmbiguousError, all.map { |l| l.slice(:listing_id, :legacy) } if all.length > 1

      all.first[:root]
    end

    # What the composer may draft a new Kairomone's profile from (M9): the
    # host's instruction mode, read only, and the character starters. Seeds
    # belong to an individual (its profile material).
    def profile_material
      figures = Looks.names
      { success: true, instruction_mode: Profile.instruction_mode_material(host_root),
        kinds: Vocabulary.characters, material_kinds: Profile::MATERIAL_KINDS, figures: figures, kairomones: summaries,
        note: ['Draft a profile from this material and show it to the owner in full; a new Kairomone is made only from the ' \
               'profile they accept (kairomone_create), with no profession until its first branch offer. Name a Kairomone for its ' \
               'own material and seeds.', *(figures && Looks::NAMES_NOTE)].join(' ') }.compact
    end

    # Summary of every listed individual, for reads that name none.
    def summaries
      listing.map do |l|
        store = Instance.new(host_root: host_root, root: l[:root])
        base = { listing_id: l[:listing_id], legacy_slot: l[:legacy] }
        begin
          base.merge(identity: store.identity, name: store.name)
        rescue StandardError => e
          base.merge(error: e.message)
        end
      end
    end

    # kairomone_init: the one-individual shorthand. It makes this host's first
    # individual through the registry, preserves an individual already listed
    # under that ID with that identity, and refuses when other individuals live
    # here (several are made with kairomone_create).
    def init(kairomone_id:, display_name:)
      Paths.id!(kairomone_id)
      with_registry_lock do
        all = listing
        if (same = all.find { |l| l[:listing_id] == kairomone_id })
          store = Instance.new(host_root: host_root, root: same[:root])
          raise Error, "#{kairomone_id} is listed for another identity (#{store.identity}); choose another ID" unless store.identity == kairomone_id

          next { success: true, initialized: false, preserved: true, root: same[:root], profile: store.profile }
        end
        unless all.empty?
          raise Error, "kairomone_init makes only a host's first Kairomone, and #{all.length} already live here " \
                       "(#{all.map { |l| l[:listing_id] }.join(', ')})"
        end
        legacy = Paths.checked(host_root, LEGACY)
        if File.exist?(legacy) || File.symlink?(legacy)
          raise Error, "#{legacy} exists but is not readable as a Kairomone made before 0.8; nothing was made. Inspect it first"
        end
        name = ComposedText.field!(display_name, 'display_name', Profile::NAME_MAX)
        ComposedText.guard!([name])
        root = assemble(kairomone_id) do |staged|
          # Its profile is the initial one, whose kind has no home pattern:
          # the flat odds are read.
          birth = Birth.draw(Profile.initial(name: name, origin: 'create')['kind'])
          staged.open_new!(identity: kairomone_id, origin: 'create', listing_id: kairomone_id, name: name, birth: birth)
          memory_from_birth!(staged)
        end
        store = Instance.new(host_root: host_root, root: root)
        { success: true, initialized: true, preserved: false, root: root, profile: store.profile }
      end
    end

    # kairomone_create: a new Kairomone from the profile the owner accepted in
    # the conversation (creation is their acceptance). It has no profession:
    # its first comes from its first branch offer (0.9 Inv 5, N4).
    def create(listing_id:, profile:, material_kind: 'none', material_sha256: nil)
      Paths.id!(listing_id)
      Profile.material!(material_kind, material_sha256)
      piece = Profile.build(profile, origin: 'create', material_sha256: material_sha256)
      ComposedText.guard!(Profile.texts(piece))
      with_registry_lock do
        # A retry after a lost acknowledgement finds the Kairomone it made:
        # same identity and profile (times aside).
        if (same = listing.find { |l| l[:listing_id] == listing_id })
          made = Instance.new(host_root: host_root, root: same[:root])
          if made.created_with?(listing_id, piece)
            next { success: true, created: false, preserved: true, kairomone: made.address, profile: made.profile,
                   profession: made.profession_status[:current] }
          end
        end
        root = assemble(listing_id) do |staged|
          staged.open_new!(identity: listing_id, origin: 'create', listing_id: listing_id, profile_piece: piece,
                           material: { 'material_kind' => material_kind, 'material_sha256' => material_sha256 },
                           birth: Birth.draw(piece['kind']))
          memory_from_birth!(staged)
        end
        store = Instance.new(host_root: host_root, root: root)
        { success: true, created: true, kairomone: store.address, profile: store.profile, profession: store.profession_status[:current] }
      end
    end

    # kairomone_create propose (check fixes V2): stores a new Kairomone's
    # drafted profile as a creation draft of this host, which makes nothing.
    # The fields are judged as creation judges them; a listing ID already
    # listed is refused under the registry lock, and so is any draft while
    # host governance disables or locks L2, as every proposal is. An ID whose
    # folder stands without being a listed Kairomone is refused too: the
    # assembly refuses to list over it, so its draft could never be made.
    # Storing a draft deletes the earlier ones, which can never wait again.
    def propose_creation(listing_id:, profile:, material_kind: 'none', material_sha256: nil)
      Paths.id!(listing_id)
      Profile.material!(material_kind, material_sha256)
      piece = Profile.build(profile, origin: 'create', material_sha256: material_sha256)
      ComposedText.guard!(Profile.texts(piece))
      with_registry_lock do
        governed!('L2')
        raise Error, "#{listing_id} is already listed on this host; choose another listing ID" if listed?(listing_id)
        if File.exist?(Paths.checked(host_root, "#{REGISTRY}/#{listing_id}"))
          raise Error, "#{REGISTRY}/#{listing_id} already exists on this host but is not a listed Kairomone; nothing was stored. Choose another listing ID"
        end

        # The draft stored last is the newest, whatever the clock did since
        # the one before it.
        at = Time.now.utc.floor(6)
        newest = creation_drafts.first
        at = newest[:at] + Rational(1, 1_000_000) if newest && newest[:at] >= at
        doc = { 'listing_id' => listing_id, 'profile' => profile.transform_keys(&:to_s), 'material_kind' => material_kind,
                'material_sha256' => material_sha256, 'proposed_at' => at.utc.iso8601(6) }
        bytes = JSON.pretty_generate(doc) + "\n"
        sha = Digest::SHA256.hexdigest(bytes)
        Paths.write(host_root, "#{DRAFTS}/#{sha}.json", bytes)
        begin
          remove_creation_drafts!(keep: sha)
        rescue SystemCallError => e
          # The new draft is stored and is the newest, but no Kairomone can be
          # made while an earlier one cannot be deleted (assemble): said now,
          # not first when the owner accepts.
          stuck = "An earlier draft in #{File.join(host_root, DRAFTS)} could not be deleted (#{e.message}). Until the owner has " \
                  'removed it, no Kairomone can be made on this host: tell them now.'
        end
        figure = Looks.name_for(doc['profile'])
        borrowed = 'No figure is named by this kind_label (figure: null), so the page will show one of the same kind, borrowed by ' \
                   'chance, until the first accepted drawing: tell the owner in a sentence.'
        { success: true, draft: sha, listing_id: listing_id, profile: doc['profile'], material_kind: material_kind,
          material_sha256: material_sha256, proposed_at: doc['proposed_at'], figure: figure,
          note: ['Show the owner this draft in full, with its record number on a last line. It makes nothing: the Kairomone is made ' \
                 '(kairomone_create with draft) only on their acceptance, typed or pressed, while it waits. Only the newest draft ' \
                 'waits, for a day at most, and none waits once any Kairomone is made on this host.',
                 *(figure.nil? && Looks.names&.key?(piece['kind']) ? borrowed : nil), *stuck].join(' ') }
      end
    end

    # The creation draft that waits (check fixes V2), or nil: the newest
    # draft, while it is not older than a day and its listing ID is not
    # listed. An older draft never waits. figure is the name of the figure its
    # kind_label chooses ({ ja, en }), or nil when it names none. The tool and the console view read
    # it here, without the lock; creating from a draft reads it again under
    # the registry lock. Reading writes nothing.
    def waiting_draft
      newest = creation_drafts.first or return nil
      return nil if Time.now - newest[:at] > DRAFT_WAIT || listed?(newest[:doc]['listing_id'])

      { 'draft' => newest[:draft] }.merge(newest[:doc].slice('listing_id', 'profile', 'material_kind', 'material_sha256', 'proposed_at'),
                                          'figure' => Looks.name_for(newest[:doc]['profile']))
    end

    # kairomone_create from a draft (check fixes V2): the owner's acceptance,
    # typed or pressed, of the draft that waits. Whether it waits is decided
    # again under the registry lock; the creation then runs the path every
    # creation runs, with the draft's fields. Its assembly removes every
    # draft before the Kairomone is listed, so the same draft never makes a
    # second one.
    def create_from_draft(draft:)
      raise Error, 'draft must be a draft sha256' unless Progression::SHA.match?(draft.to_s)

      with_registry_lock do
        waiting = waiting_draft
        unless waiting && waiting['draft'] == draft
          raise Error, "The creation draft #{draft[0, 8]} does not wait: a Kairomone was made on this host since it was stored, a " \
                       'newer draft replaced it, it is more than a day old, or its listing ID is listed. Nothing was made; ' \
                       'kairomone_list shows whether the Kairomone exists.'
        end
        create(listing_id: waiting['listing_id'], profile: waiting['profile'], material_kind: waiting['material_kind'],
               material_sha256: waiting['material_sha256']).merge(draft: draft)
      end
    end

    # Assembles an individual under kairomones/.staging/<random>/ and lists it
    # as kairomones/<listing_id>/ by one rename. Must be called with the
    # registry lock held. The block receives the staged Instance (and, when no
    # listing ID is given, returns the one to use); anything it raises leaves
    # nothing listed and no ID used.
    def assemble(listing_id = nil)
      raise Error, 'Assembly needs the registry lock' unless @registry_locked
      if listing_id
        Paths.id!(listing_id)
        raise Error, "#{listing_id} is already listed on this host; choose another listing ID" if listed?(listing_id)
      end

      Paths.mkdir(host_root, STAGING)
      stage = Paths.checked(host_root, "#{STAGING}/s#{SecureRandom.hex(12)}")
      Dir.mkdir(stage, 0o700)
      begin
        staged = Instance.new(host_root: host_root, root: stage)
        chosen = yield staged
        listing_id ||= chosen
        Paths.id!(listing_id)
        target = Paths.checked(host_root, "#{REGISTRY}/#{listing_id}")
        raise Error, "#{listing_id} is already listed on this host; nothing was listed" if listed?(listing_id)
        raise Error, "#{REGISTRY}/#{listing_id} already exists on this host but is not a listed Kairomone; nothing was listed" if File.exist?(target) || File.symlink?(target)

        # No creation draft outlives an individual made on this host, by any
        # path (check fixes V2): the drafts go before the rename that lists
        # it, so an assembly that fails there loses them and never leaves one
        # beside the individual.
        remove_creation_drafts!
        File.rename(stage, target)
        target
      ensure
        FileUtils.remove_entry_secure(stage) if File.directory?(stage) && !File.symlink?(stage)
      end
    end

    # Holds the registry lock. Staging directories left by an interrupted
    # assembly are removed under the same lock, so cleanup never meets a live
    # assembly. Re-entrant within one Host object.
    def with_registry_lock
      return yield if @registry_locked

      FileUtils.mkdir_p(host_root, mode: 0o700)
      Paths.mkdir(host_root, REGISTRY)
      lock = Paths.checked(host_root, REGISTRY_LOCK)
      Paths.regular_file!(lock, optional: true, limit: 1024)
      File.open(lock, File::RDWR | File::CREAT, 0o600) do |io|
        io.flock(File::LOCK_EX)
        @registry_locked = true
        begin
          remove_stale_staging!
          yield
        ensure
          @registry_locked = false
        end
      end
    end

    private

    # Turns the memory switch on as a real first revision of the settings, in
    # the staged individual of a creation. The default stays off (revision 0
    # is no consent), so an individual that was imported, fused or restored,
    # or lives already, keeps its own. It is only the switch: remembering a
    # conversation still needs the owner's consent for it and their approval
    # of the text. A host that disables or locks L2 still creates, with the
    # switch off.
    def memory_from_birth!(staged)
      return unless MEMORY_FROM_BIRTH && KairosMcp::SkillsConfig.layer_enabled?('L2') && KairosMcp::SkillsConfig.layer_mutable?('L2')

      staged.configure_companion(request_id: 'birth_memory_on', expected_revision: 0, memory_enabled: true)
    end

    # Every file under kairomone-drafts/ that reads as a draft, newest first:
    # [{ draft:, doc:, at: }]. A file whose name is not the sha256 of its
    # bytes, or that does not hold a listing ID, a profile and a time, is no
    # draft. A drafts directory that is a link holds none.
    # Drafts are read without the lock too, so a file may go or come during
    # the scan, and what is left could show a replaced draft as the newest.
    # A scan whose files changed under it is therefore repeated, at most
    # DRAFT_RESCANS times; when they never hold still, no draft is found.
    def creation_drafts
      (DRAFT_RESCANS + 1).times do
        names = draft_names
        found = read_drafts(names)
        return found if draft_names == names
      end
      []
    end

    def draft_names
      dir = File.join(host_root, DRAFTS)
      return [] unless File.directory?(dir) && !File.symlink?(dir)

      Dir.children(dir).select { |name| DRAFT_FILE.match?(name) }.sort
    end

    def read_drafts(names)
      found = names.filter_map do |name|
        sha = name.delete_suffix('.json')
        bytes = Paths.read(host_root, "#{DRAFTS}/#{name}", limit: DRAFT_LIMIT)
        next unless Digest::SHA256.hexdigest(bytes) == sha

        doc = JSON.parse(bytes)
        next unless doc.is_a?(Hash) && Paths::ID.match?(doc['listing_id'].to_s) && doc['profile'].is_a?(Hash)

        { draft: sha, doc: doc, at: Time.iso8601(doc['proposed_at'].to_s) }
      rescue Error, JSON::ParserError, ArgumentError, SystemCallError
        next
      end
      found.sort_by { |d| [d[:at], d[:draft]] }.reverse
    end

    # Called under the registry lock. By assemble: every draft file goes, the
    # waiting one and any older one alike. By propose_creation, with the draft
    # just stored as keep: every other one goes. A file that does not read as
    # a draft goes first, then the drafts from the oldest to the newest, so
    # a removal cut short never leaves an older draft as the only one, to
    # wait in the newest one's place.
    def remove_creation_drafts!(keep: nil)
      raise Error, 'Removing creation drafts needs the registry lock' unless @registry_locked

      names = draft_names - ["#{keep}.json"]
      aged = creation_drafts.reverse.map { |d| "#{d[:draft]}.json" } & names
      ((names - aged) + aged).each do |name|
        path = File.join(host_root, DRAFTS, name)
        File.delete(path) if File.symlink?(path) || File.file?(path)
      rescue Errno::ENOENT
        next
      end
    end

    def remove_stale_staging!
      staging = Paths.checked(host_root, STAGING)
      return unless File.directory?(staging) && !File.symlink?(staging)

      Dir.children(staging).each do |name|
        path = File.join(staging, name)
        FileUtils.remove_entry_secure(path) if File.directory?(path) && !File.symlink?(path)
      end
    end
  end
end
