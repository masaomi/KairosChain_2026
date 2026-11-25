# frozen_string_literal: true

# Kairomone 0.9 pre-beta audit, area "backup" (log/kairomone_audit_20261119/backup_findings.md,
# "What was covered"). These are not findings: every test here passes on
# 77be988. They are the checks behind the report's statement that the round
# trip, the staging discipline, the locks and the archive key held under the
# cases tried, kept runnable so the statement can be checked again.
# All data is synthetic and confined to temporary hosts.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'minitest/autorun'
require_relative 'templates/skillsets/kairomone/test/support_09'

class KairomoneAuditBackupCoveredTest < Minitest::Test
  include Kairomone09Support

  def tree(root, except: [])
    Dir.glob(File.join(root, '**/*'), File::FNM_DOTMATCH).select { |f| File.file?(f) }
       .reject { |f| except.any? { |skip| f.start_with?(File.join(root, skip)) } }
       .to_h { |f| [f.delete_prefix(root + '/'), Digest::SHA256.hexdigest(File.binread(f))] }
  end

  def staging = Dir.children(File.join(@host, 'kairomones/.staging'))

  # Runs the block in n processes started together and returns what each wrote.
  def in_processes(n)
    start = Time.now + 0.5
    children = n.times.map do |i|
      reader, writer = IO.pipe
      pid = fork do
        reader.close
        sleep([start - Time.now, 0].max)
        out = begin
          yield(i).to_s
        rescue StandardError => e
          "refused: #{e.message}"
        end
        writer.write(out)
        writer.close
        exit!(0) # no at_exit: the child must not run the suite again
      end
      writer.close
      [pid, reader]
    end
    children.map do |pid, reader|
      out = reader.read
      Process.wait(pid)
      out
    end
  end

  def test_a_round_trip_keeps_every_archived_file_and_block_and_ends_the_live_run_on_the_copy_only
    store = create
    other = create('other')
    one_cycle(store, 'moss')
    store.observe(title: 'Seen', content: 'An observation')
    growth = store.autonomy
    run = growth.run_start(owner_words: 'Three please', cycles: 3)
    step = { run_id: run[:run_id], token: run[:token] }
    growth.request(**step, request_id: 'open', topic: 'Open topic', subjects: %w[history])
    claim = growth.claim(**step, worker_id: 'worker')

    backup = store.create_backup
    host_before = tree(@host)
    restored = store.restore_backup(file: backup[:file], target_id: 'twin')
    assert_equal [true, 'signed', []], restored.values_at(:success, :trust, :missing)
    assert_equal host_before, tree(@host, except: ['kairomones/twin/']), 'the restore changed nothing but the copy: not its source, not another individual, not the key'
    assert_equal host_before.select { |k, _| k.start_with?('kairomones/other/') }, tree(@host).select { |k, _| k.start_with?('kairomones/other/') }
    assert other.status[:integrity][:valid]

    twin = Kairomone::Instance.new(host_root: @host, kairomone: 'twin')
    archived = archive_of(backup[:path])['files'].to_h { |f| [f['path'], Base64.strict_decode64(f['content_base64'])] }
    copy = Dir.glob(File.join(twin.root, '**/*'), File::FNM_DOTMATCH).select { |f| File.file?(f) }.to_h { |f| [f.delete_prefix(twin.root + '/'), File.binread(f)] }
    assert_equal %w[growth/runs.json storage/blockchain.json], archived.keys.reject { |path| copy[path] == archived[path] }.sort,
                 'every archived file is restored byte for byte, but the run state and the ledger, which the restore appends to'
    assert_empty copy.keys.reject { |path| archived.key?(path) || path.end_with?('.lock') }, 'the copy holds nothing the archive did not carry, but lock files'
    assert(archived.keys.all? { |path| Kairomone::Instance.backup_path?(path) })
    before = JSON.parse(archived['storage/blockchain.json'])
    after = JSON.parse(copy['storage/blockchain.json'])
    assert_equal before, after.first(before.length), 'the archived blocks are kept as they were'
    assert_equal %w[kairomone_restored kairomone_run], after.drop(before.length).flat_map { |b| b['data'].map { |d| JSON.parse(d)['type'] } }

    ends = records(twin, 'kairomone_run').select { |r| r['action'] == 'end' && r['run_id'] == run[:run_id] }
    assert_equal [%w[restored], [1]], [ends.map { |r| r['reason'] }, ends.map { |r| r['claims'] }]
    assert_equal false, twin.autonomy.status['live']
    assert(twin.autonomy.status['ended_runs'].all? { |r| r['archived'] })
    assert_match(/not live/, assert_raises(Kairomone::Error) { twin.autonomy.commit(**step, claim_token: claim['claim_token'], evidence: evidence(content: 'late')) }.message)
    assert_match(/not live/, assert_raises(Kairomone::Error) { twin.autonomy.request(**step, request_id: 'again', topic: 'T', subjects: %w[history]) }.message)
    assert twin.status[:integrity][:valid]

    # The source's run is untouched and goes on.
    assert_equal true, store.autonomy.status['live']
    assert_equal 'completed', store.autonomy.commit(**step, claim_token: claim['claim_token'], evidence: evidence(content: 'The source goes on'))['state']
  end

  def test_a_refused_or_interrupted_restore_leaves_no_staging_no_listing_and_a_free_lock
    store = create
    backup = store.create_backup
    archive = archive_of(backup[:path])
    broken = Marshal.load(Marshal.dump(archive))
    broken['files'] << file_entry('growth/runs.json', '{"not":"a run state"}')
    assert_raises(Kairomone::Error) { Kairomone::Host.new.restore(JSON.generate(resign(broken)), trust: :signed, listing_id: 'one') }
    assert_equal [['momo'], []], [listing, staging]

    unsigned = Marshal.load(Marshal.dump(archive)).tap { |a| a.delete('signature') }
    assert_raises(IOError) { Kairomone::Host.new.restore(JSON.generate(unsigned), trust: ->(_lines) { raise IOError, 'the terminal went away' }, listing_id: 'two') }
    assert_equal [['momo'], []], [listing, staging]

    FileUtils.mkdir_p(File.join(@host, 'kairomones/three')) # a directory that is not an individual holds the name
    assert_match(/nothing was listed/, assert_raises(Kairomone::Error) { store.restore_backup(file: backup[:file], target_id: 'three') }.message)
    assert_equal [['momo'], [], []], [listing, staging, Dir.children(File.join(@host, 'kairomones/three'))]

    assert Thread.new { Kairomone::Host.new.with_registry_lock { :free } }.join(5), 'the registry lock is free'

    # What a killed restore would leave: a staging directory with files in it.
    # The next operation that takes the registry lock removes it.
    left = File.join(@host, 'kairomones/.staging/s0123456789abcdef01234567')
    FileUtils.mkdir_p(File.join(left, 'storage'))
    File.write(File.join(left, 'storage/blockchain.json'), 'half an individual')
    assert store.verify_backup(file: backup[:file])[:verified]
    assert_equal [['momo'], []], [listing, staging]
    assert store.restore_backup(file: backup[:file], target_id: 'four')[:success]
  end

  def test_concurrent_first_backups_in_separate_processes_make_one_key
    ids = %w[aa bb cc dd]
    ids.each { |id| create(id) }
    refute File.exist?(File.join(@host, 'kairomone-keys'))
    made = in_processes(8) do |i|
      backup = Kairomone::Instance.new(host_root: @host, kairomone: ids[i % ids.length]).create_backup
      "#{backup[:verified]}/#{backup[:signed_by_this_host]}"
    end
    assert_equal ['true/true'] * 8, made
    assert_equal %w[.lock archive.key], Dir.children(File.join(@host, 'kairomone-keys')).sort
    key = File.binread(File.join(@host, 'kairomone-keys/archive.key'))
    assert_equal [32, 0o600], [key.bytesize, File.stat(File.join(@host, 'kairomone-keys/archive.key')).mode & 0o777]
    archives = Dir.glob(File.join(@host, 'kairomones/*/backups/*.kairomone.json'))
    assert_equal 8, archives.length
    assert(archives.all? { |file| Kairomone::ArchiveKey.valid?(JSON.parse(File.read(file)), key) }, 'every archive is signed with the one key')
  end

  def test_concurrent_restores_backups_and_verifies_list_each_listing_id_once
    store = create
    backup = store.create_backup
    done = in_processes(12) do |i|
      mine = Kairomone::Instance.new(host_root: @host, kairomone: 'momo')
      case i % 4
      when 0 then "same #{mine.restore_backup(file: backup[:file], target_id: 'same')[:success]}"
      when 1 then "own #{mine.restore_backup(file: backup[:file], target_id: "own#{i}")[:success]}"
      when 2 then "verify #{mine.verify_backup(file: backup[:file])[:verified]}"
      else "backup #{mine.create_backup[:verified]}"
      end
    end
    assert_equal 1, done.count('same true'), done.inspect
    assert_equal 2, done.count { |line| line.start_with?('refused:') && line.include?('same is already listed') }, done.inspect
    assert_equal [3, 3, 3], ['own true', 'verify true', 'backup true'].map { |line| done.count(line) }, done.inspect
    assert_equal %w[momo own1 own5 own9 same], listing
    assert_empty staging
    assert(listing.all? { |id| Kairomone::Instance.new(host_root: @host, kairomone: id).status[:integrity][:valid] })
  end

  def test_a_damaged_archive_key_refuses_everything_and_is_never_replaced
    store = create
    backup = store.create_backup
    key_path = File.join(@host, 'kairomone-keys/archive.key')
    good = File.binread(key_path)
    elsewhere = File.join(@host, 'elsewhere.key')
    File.binwrite(elsewhere, good)
    # An empty key file is not among these: it raises NoMethodError, which is
    # finding 6 (test_kairomone_audit_backup_emptyfile.rb).
    damage = { 'short' => -> { File.binwrite(key_path, good[0, 16]) },
               'one byte' => -> { File.binwrite(key_path, 'x') },
               'long' => -> { File.binwrite(key_path, good + 'x') },
               'a symlink to the right key' => -> { File.symlink(elsewhere, key_path) },
               'a directory' => -> { Dir.mkdir(key_path) } }
    damage.each do |name, apply|
      FileUtils.rm_rf(key_path)
      apply.call
      state = File.lstat(key_path)
      [-> { store.create_backup }, -> { store.verify_backup(file: backup[:file]) }, -> { store.restore_backup(file: backup[:file], target_id: 'twin') },
       -> { Kairomone::Host.new.restore(File.binread(backup[:path]), trust: ->(_lines) { true }, listing_id: 'twin') }].each do |call|
        assert_raises(Kairomone::Error, "key #{name}") { call.call }
      end
      after = File.lstat(key_path)
      assert_equal [state.ftype, state.size, state.ino], [after.ftype, after.size, after.ino], "the key (#{name}) was left as it was found"
      assert_equal ['momo'], listing, "key #{name}"
    end
    # A lost key (documented): the archive is no longer signed, the library
    # path refuses it, and the next backup makes a new key.
    FileUtils.rm_rf(key_path)
    assert_equal false, store.verify_backup(file: backup[:file])[:signed_by_this_host]
    assert_match(/not signed with this host's archive key/, assert_raises(Kairomone::Error) { store.restore_backup(file: backup[:file], target_id: 'twin') }.message)
    refute File.exist?(key_path), 'reading never makes a key'
    assert store.create_backup[:signed_by_this_host]
    refute_equal good, File.binread(key_path)
  end
end
