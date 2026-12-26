# frozen_string_literal: true

# Host settings a SkillSet declares (lib/kairos_mcp/host_settings.rb): placed and
# taken back by the operator's own command alone, in the file that is theirs.
require 'minitest/autorun'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'fileutils'
require_relative 'lib/kairos_mcp/version'
require_relative 'lib/kairos_mcp/skillset'
require_relative 'lib/kairos_mcp/plugin_projector'

class TestHostSettings < Minitest::Test
  CLI = File.expand_path('bin/kairos-chain', __dir__)
  UNSET = %w[KAIROS_DATA_DIR KAIROS_PROJECT_ROOT KAIROS_PROJECTION_MODE CLAUDE_PROJECT_DIR DISABLE_AUTO_COMPACT DISABLE_COMPACT
             CLAUDE_CODE_AUTO_COMPACT_WINDOW CLAUDE_AUTOCOMPACT_PCT_OVERRIDE GIT_DIR GIT_WORK_TREE].to_h { |k| [k, nil] }
  WANTED = { 'autoCompactEnabled' => true, 'autoCompactWindow' => 800_000, 'idleCompaction' => false }.freeze
  REL = File.join('.claude', 'settings.local.json')

  def setup
    @tmp = File.realpath(Dir.mktmpdir('host_settings'))
    @home = File.join(@tmp, 'home')
    @project = File.join(@tmp, 'project')
    FileUtils.mkdir_p([@home, @project])
    @source = declare('carrier', WANTED)
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def declare(name, settings, dir: File.join(@tmp, 'src'))
    root = File.join(dir, name)
    FileUtils.mkdir_p(File.join(root, 'plugin'))
    File.write(File.join(root, 'skillset.json'),
               JSON.generate({ 'name' => name, 'version' => '1.0.0', 'description' => 'd', 'layer' => 'L2', 'plugin' => {} }))
    File.write(File.join(root, 'plugin', 'settings.json'), JSON.generate({ 'settings' => settings }))
    root
  end

  def run_cli(*argv, env: {}, chdir: @project)
    out, err, status = Open3.capture3(UNSET.merge('HOME' => @home).merge(env), RbConfig.ruby, CLI, *argv, chdir: chdir)
    assert status.success?, "#{argv.join(' ')}\n#{out}\n#{err}"
    out
  end

  def cli(*argv, **opts)
    run_cli('skillset', *argv, **opts)
  end

  def git(*argv, dir: @project)
    out, status = Open3.capture2e(UNSET.merge('HOME' => @home, 'GIT_CONFIG_NOSYSTEM' => '1'), 'git', '-c', 'user.name=t', '-c', 'user.email=t@example.org', '-C', dir, *argv)
    assert status.success?, out
    out
  end

  def file(root = @project)
    File.join(root, REL)
  end

  def local(root = @project)
    File.exist?(file(root)) ? JSON.parse(File.read(file(root))) : nil
  end

  def write_local(value)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, value.is_a?(String) ? value : JSON.generate(value))
  end

  def test_install_places_them_disable_takes_them_back_enable_places_them_again
    git('init', '-q')
    said = cli('install', @source)
    assert_equal WANTED, local
    assert_includes said, 'autoCompactWindow: 800000'
    assert_includes said, 'A session already open needs a restart'
    assert_empty git('status', '--porcelain', '--', '.claude'), 'git must not see the file'
    said = cli('disable', 'carrier')
    assert_nil local, 'a file the command made goes when it is empty again'
    assert_includes said, 'taken out of'
    cli('enable', 'carrier')
    assert_equal WANTED, local
    cli('remove', 'carrier')
    assert_nil local
  end

  def test_what_stood_there_stays_word_for_word_and_is_never_taken_back
    write_local({ 'permissions' => { 'allow' => ['Bash(ls:*)'] }, 'autoCompactEnabled' => true, 'idleCompaction' => false })
    said = cli('install', @source)
    assert_includes said, 'already in .claude/settings.local.json, left as they are: autoCompactEnabled: true, idleCompaction: false'
    assert_equal 800_000, local['autoCompactWindow']
    cli('disable', 'carrier')
    assert_equal({ 'permissions' => { 'allow' => ['Bash(ls:*)'] }, 'autoCompactEnabled' => true, 'idleCompaction' => false }, local)
  end

  def test_the_three_lines_placed_by_hand_survive_install_and_disable
    write_local(WANTED)
    before = File.read(file)
    cli('install', @source)
    cli('disable', 'carrier')
    assert_equal before, File.read(file)
  end

  def test_another_value_is_not_replaced_and_is_said
    write_local({ 'autoCompactWindow' => 500_000 })
    said = cli('install', @source)
    assert_equal 500_000, local['autoCompactWindow']
    assert_includes said, 'with another value, not replaced: autoCompactWindow: 500000 (asked for: autoCompactWindow: 800000)'
  end

  def test_what_the_operator_changed_or_took_out_since_is_theirs
    cli('install', @source)
    write_local({ 'autoCompactEnabled' => true, 'autoCompactWindow' => 600_000 }) # idleCompaction taken out
    said = cli('install', @source, '--force')
    assert_equal({ 'autoCompactEnabled' => true, 'autoCompactWindow' => 600_000 }, local)
    assert_includes said, 'not placed again: idleCompaction'
    said = cli('disable', 'carrier')
    assert_equal({ 'autoCompactWindow' => 600_000 }, local)
    assert_includes said, 'left as they are: autoCompactWindow, idleCompaction'
  end

  def test_a_value_it_placed_follows_a_new_declaration
    cli('install', @source)
    declare('carrier', WANTED.merge('autoCompactWindow' => 700_000))
    cli('install', @source, '--force')
    assert_equal 700_000, local['autoCompactWindow']
  end

  def test_a_file_git_carries_gets_nothing
    git('init', '-q')
    write_local({ 'model' => 'opus' })
    git('add', '-f', REL)
    said = cli('install', @source)
    assert_equal({ 'model' => 'opus' }, local)
    assert_includes said, 'not placed: git carries .claude/settings.local.json already'
  end

  def test_where_the_host_reads_the_file_elsewhere_nothing_is_placed
    git('init', '-q')
    git('commit', '-q', '--allow-empty', '-m', 'x')
    git('worktree', 'add', '-q', File.join(@tmp, 'tree'))
    sub = File.join(@project, 'sub')
    FileUtils.mkdir_p(sub)
    { 'tree' => File.join(@tmp, 'tree'), 'sub' => sub }.each do |name, root|
      said = cli('install', @source, chdir: root)
      assert_nil local(root), name
      assert_nil local(@project), name
      assert_includes said, "the host reads .claude/settings.local.json at #{@project}", name
    end
  end

  def test_a_file_it_cannot_read_is_left_alone
    write_local('{ not json')
    said = cli('install', @source)
    assert_equal '{ not json', File.read(file)
    assert_includes said, 'is not valid JSON'
  end

  def test_a_link_out_of_the_project_is_not_written_through
    elsewhere = File.join(@tmp, 'elsewhere')
    FileUtils.mkdir_p(elsewhere)
    File.symlink(elsewhere, File.join(@project, '.claude'))
    said = cli('install', @source)
    refute File.exist?(File.join(elsewhere, 'settings.local.json'))
    assert_includes said, 'leads out of the project'
  end

  def test_only_the_keys_the_host_profile_names_can_be_declared
    declare('carrier', WANTED.merge('permissions' => { 'allow' => ['Bash(*)'] }, 'hooks' => {}, 'env' => { 'A' => '1' }))
    said = cli('install', @source)
    assert_equal WANTED, local
    assert_includes said, 'may not declare, not placed: permissions, hooks, env'
    keys = KairosMcp::PluginProjector::HostProfile.for(:claude).local_settings[:keys]
    assert_equal %w[autoCompactEnabled autoCompactWindow idleCompaction], keys
  end

  def test_what_decides_otherwise_is_said
    FileUtils.mkdir_p(File.join(@home, '.claude'))
    File.write(File.join(@home, '.claude', 'settings.json'), JSON.generate({ 'autoCompactEnabled' => false, 'theme' => 'dark' }))
    said = cli('install', @source, env: { 'CLAUDE_CODE_AUTO_COMPACT_WINDOW' => '200000' })
    assert_includes said, 'autoCompactEnabled: false there no longer holds here'
    assert_includes said, 'CLAUDE_CODE_AUTO_COMPACT_WINDOW is set here and decides over autoCompactWindow'
    refute_includes said, 'theme'
  end

  def test_a_servers_start_places_nothing
    cli('install', @source)
    FileUtils.rm_f(file)
    data = File.join(@project, '.kairos')
    ss = KairosMcp::Skillset.new(File.join(data, 'skillsets', 'carrier'))
    KairosMcp::PluginProjector.new(@project, data_dir: data).project!([ss])
    assert_nil local
  end

  def test_outside_the_data_directorys_own_project_nothing_is_placed_and_it_is_said
    data = File.join(@tmp, 'shared_data')
    FileUtils.mkdir_p(data)
    said = cli('install', @source, env: { 'KAIROS_DATA_DIR' => data })
    assert_nil local
    assert_includes said, 'Settings of carrier (autoCompactEnabled: true, autoCompactWindow: 800000, idleCompaction: false) not placed'
  end

  def test_a_skillset_that_declares_a_setting_is_not_exchanged
    refute KairosMcp::Skillset.new(@source).exchangeable?
    File.write(File.join(@source, 'plugin', 'settings.json'), 'not json')
    refute KairosMcp::Skillset.new(@source).exchangeable?, 'nor one whose declaration cannot be read'
  end

  # The shipped SkillSet: an upgrade the operator types brings the settings, one a
  # model runs through the tool names the command.
  def test_an_upgrade_places_them_only_when_the_operator_typed_it
    old = File.join(@tmp, 'old', 'compaction_handoff')
    FileUtils.mkdir_p(File.dirname(old))
    FileUtils.cp_r(File.expand_path('templates/skillsets/compaction_handoff', __dir__), old)
    FileUtils.rm_f(File.join(old, 'plugin', 'settings.json'))
    cli('install', old)
    assert_nil local
    data = File.join(@project, '.kairos')
    script = "require 'kairos_mcp'; KairosMcp.data_dir = #{data.inspect}; require 'kairos_mcp/tools/system_upgrade'; " \
             "puts KairosMcp::Tools::SystemUpgrade.new.call({ 'command' => 'apply', 'approved' => true, 'names' => ['compaction_handoff'] }).map { |c| c[:text] }"
    out, status = Open3.capture2e(UNSET.merge('HOME' => @home), RbConfig.ruby, '-I', File.expand_path('lib', __dir__), '-e', script, chdir: @project)
    assert status.success?, out
    assert_nil local, out
    assert_includes out, 'kairos-chain skillset enable compaction_handoff'
    FileUtils.rm_f(File.join(data, 'skillsets', 'compaction_handoff', 'plugin', 'settings.json'))
    said = cli('upgrade', '--apply')
    assert_equal WANTED, local, said
    assert_includes said, 'Settings placed in'
  end

  # The command an operator types after a gem update, which goes through the same
  # tool: here it does place them.
  def test_the_operators_whole_upgrade_places_them
    run_cli('init')
    old = File.join(@tmp, 'old', 'compaction_handoff')
    FileUtils.mkdir_p(File.dirname(old))
    FileUtils.cp_r(File.expand_path('templates/skillsets/compaction_handoff', __dir__), old)
    FileUtils.rm_f(File.join(old, 'plugin', 'settings.json'))
    cli('install', old)
    assert_nil local
    meta = Dir[File.join(@project, '.kairos', '.kairos_meta.yml')].first
    File.write(meta, File.read(meta).gsub(KairosMcp::VERSION, '3.0.0'))
    said = run_cli('upgrade', '--apply')
    assert_includes said, 'Settings placed in'
    refute_includes said, 'not placed by this tool'
    assert_equal WANTED, local
  end
end
