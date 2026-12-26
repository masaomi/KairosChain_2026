#!/usr/bin/env ruby
# frozen_string_literal: true

# A SkillSet's Claude Code parts are in force exactly while it is enabled, and
# its mod is one of them (design log/compaction_handoff_design_v0.6.md,
# INV-18..21, 23, 24). Every case runs in a temp folder with a clean environment.

$LOAD_PATH.unshift File.expand_path('lib', __dir__)
require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'json'
require 'open3'
require 'kairos_mcp'
require 'kairos_mcp/plugin_projector'
require 'kairos_mcp/skillset_manager'

module ModFixtures
  MANIFEST = KairosMcp::Skillset::PLUGIN_MANIFEST

  def setup
    @tmp = File.realpath(Dir.mktmpdir('projected_mods'))
    @project = File.join(@tmp, 'project')
    @data = File.join(@project, '.kairos')
    @skillsets = File.join(@data, 'skillsets')
    FileUtils.mkdir_p([@skillsets, File.join(@project, '.claude')])
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def skillset(name, dir: @skillsets, mod: nil, declare: mod && 'mod', skill: false, hooks: false, extra: {})
    root = File.join(dir, name)
    FileUtils.mkdir_p(root)
    plugin = {}
    if mod
      folder = File.join(root, declare.is_a?(String) && !declare.include?('..') ? declare : 'mod')
      FileUtils.mkdir_p([File.join(folder, '.claude-plugin'), File.join(folder, 'hooks')])
      File.write(File.join(folder, MANIFEST), JSON.generate('name' => mod, 'version' => '1.0.0'))
      File.write(File.join(folder, 'hooks', 'register.ts'), "export const register = () => {}\n")
    end
    plugin['mod'] = declare if declare
    if skill
      FileUtils.mkdir_p(File.join(root, 'plugin'))
      File.write(File.join(root, 'plugin', 'SKILL.md'), "---\nname: #{name}\ndescription: d\n---\n# #{name}\n")
      plugin['skill_md'] = 'plugin/SKILL.md'
    end
    if hooks
      FileUtils.mkdir_p(File.join(root, 'plugin'))
      File.write(File.join(root, 'plugin', 'hooks.json'),
                 JSON.generate('hooks' => { 'Stop' => [{ 'hooks' => [{ 'type' => 'command', 'command' => "kairos-#{name}" }] }] }))
      plugin['hooks'] = 'plugin/hooks.json'
    end
    json = { 'name' => name, 'version' => '1.0.0', 'layer' => 'L2', 'depends_on' => [] }.merge(extra)
    json['plugin'] = plugin unless plugin.empty?
    File.write(File.join(root, 'skillset.json'), JSON.generate(json))
    KairosMcp::Skillset.new(root)
  end

  def project(*sets, mode: :project, host: :claude)
    outputs = nil
    _, @said = capture_io do
      outputs = KairosMcp::PluginProjector.new(@project, mode: mode, data_dir: @data, host: host).project!(sets)
    end
    outputs
  end

  def link(name = 'my-mod')
    File.join(@project, '.claude', 'skills', name)
  end

  def verify
    KairosMcp::PluginProjector.new(@project, mode: :project, data_dir: @data).verify
  end
end

class TestProjectedMods < Minitest::Test
  include ModFixtures

  def test_a_declared_mod_is_linked_under_the_name_the_host_knows_it_by
    ss = skillset('carrier', mod: 'my-mod')
    outputs = project(ss)
    assert File.symlink?(link)
    assert_equal '../../.kairos/skillsets/carrier/mod', File.readlink(link)
    assert_equal File.join(@skillsets, 'carrier', 'mod'), File.realpath(link)
    assert_equal({ 'type' => 'mod', 'skillset' => 'carrier' }, outputs[link].slice('type', 'skillset'))
    assert_equal({ valid: true, missing: [], orphaned: [] }, verify)
  end

  def test_a_mod_alone_is_enough_to_be_projected
    refute Dir.exist?(File.join(@skillsets, 'carrier', 'plugin'))
    assert_equal ['mod'], skillset('carrier', mod: 'my-mod').plugin_parts
  end

  def test_projecting_again_leaves_the_link_untouched
    ss = skillset('carrier', mod: 'my-mod')
    project(ss)
    before = File.lstat(link).ino
    project(ss)
    assert_equal before, File.lstat(link).ino
  end

  def test_the_link_goes_when_its_skillset_is_no_longer_enabled_and_the_mod_stays
    ss = skillset('carrier', mod: 'my-mod')
    project(ss)
    project
    refute File.symlink?(link)
    assert File.file?(File.join(ss.mod_dir, 'hooks', 'register.ts'))
  end

  def test_a_link_the_operator_made_to_the_same_folder_is_taken_over
    ss = skillset('carrier', mod: 'my-mod')
    FileUtils.mkdir_p(File.dirname(link))
    File.symlink(ss.mod_dir, link)
    project(ss)
    assert_equal ss.mod_dir, File.readlink(link), 'kept as it stands'
    assert_empty @said
    project
    refute File.symlink?(link)
  end

  def test_anything_else_at_that_place_stays_and_is_named
    ss = skillset('carrier', mod: 'my-mod')
    other = File.join(@tmp, 'other')
    FileUtils.mkdir_p([other, File.dirname(link)])
    File.symlink(other, link)
    assert_empty project(ss).select { |_, o| o['type'] == 'mod' }
    assert_includes @said, "something else stands at '#{link}'"
    project
    assert_equal other, File.readlink(link)

    File.unlink(link)
    FileUtils.mkdir_p(link)
    File.write(File.join(link, 'mine'), 'x')
    project(ss)
    project
    assert_equal 'x', File.read(File.join(link, 'mine'))
  end

  def test_a_link_someone_re_pointed_is_theirs_from_then_on
    ss = skillset('carrier', mod: 'my-mod')
    project(ss)
    theirs = File.join(@tmp, 'theirs')
    FileUtils.mkdir_p(theirs)
    File.unlink(link)
    File.symlink(theirs, link)
    assert_equal [link], verify[:missing]
    project(ss)
    assert_equal theirs, File.readlink(link)
    project
    assert_equal theirs, File.readlink(link)
  end

  def test_the_recorded_link_follows_a_folder_that_moved
    project(skillset('carrier', mod: 'my-mod', declare: 'mod'))
    FileUtils.rm_rf(File.join(@skillsets, 'carrier'))
    ss = skillset('carrier', mod: 'my-mod', declare: 'host_mod')
    project(ss)
    assert_equal File.join(@skillsets, 'carrier', 'host_mod'), File.realpath(link)
    assert_equal ['my-mod'], Dir.children(File.dirname(link)), 'nothing left from the exchange of the links'
  end

  def test_two_mods_of_one_name_leave_the_first
    a = skillset('a_first', mod: 'my-mod')
    b = skillset('b_second', mod: 'my-mod')
    2.times do
      project(a, b)
      assert_equal a.mod_dir, File.realpath(link)
      assert_includes @said, 'the mod of b_second is not placed'
    end
  end

  def test_a_skill_of_the_same_name_keeps_its_place
    carrier = skillset('carrier', mod: 'my-mod')
    outputs = project(carrier, skillset('my-mod', skill: true))
    refute File.symlink?(link)
    assert File.file?(File.join(link, 'SKILL.md'))
    assert_empty outputs.select { |_, o| o['type'] == 'mod' }
    assert_includes @said, 'the mod of carrier is not placed'
  end

  def test_a_link_that_cannot_be_made_stops_nothing_else
    File.write(File.join(@project, '.claude', 'skills'), 'a file')
    outputs = project(skillset('carrier', mod: 'my-mod', hooks: true))
    assert_includes @said, 'the link could not be made'
    assert_equal ['hooks_settings_merge'], outputs.values.map { |o| o['type'] }
  end

  # 3.109.0 deleted the whole file here: one stray comma in settings.json, and
  # the next server start took the user's permissions and hooks with it.
  def test_a_shared_file_that_cannot_be_read_is_never_deleted
    ss = skillset('carrier', mod: 'my-mod', hooks: true)
    project(ss)
    settings = File.join(@project, '.claude', 'settings.json')
    File.write(settings, '{ "permissions": {}, }')
    [[ss], []].each do |enabled|
      project(*enabled)
      assert_equal '{ "permissions": {}, }', File.read(settings)
      assert_includes @said, 'has invalid JSON'
    end
    refute File.symlink?(link), 'what is the projector\'s own still goes'
  end

  def test_a_mod_folder_nobody_declared_is_not_linked
    ss = skillset('carrier', mod: 'my-mod', declare: nil, skill: true)
    project(ss)
    refute File.symlink?(link)
    assert_empty @said
  end

  def test_a_declaration_that_names_no_usable_mod_is_said
    outside = File.join(@skillsets, 'elsewhere', 'mod')
    FileUtils.mkdir_p(File.join(outside, '.claude-plugin'))
    File.write(File.join(outside, MANIFEST), JSON.generate('name' => 'my-mod'))
    [['../elsewhere/mod', 'my-mod'], ['', 'my-mod'], [7, 'my-mod'], ['mod', '../../evil'], ['mod', ''], ['mod', 5]].each do |declared, name|
      FileUtils.rm_rf(File.join(@skillsets, 'carrier'))
      ss = skillset('carrier', mod: name, declare: declared, skill: true)
      assert_empty(project(ss).select { |_, o| o['type'] == 'mod' }, [declared, name].inspect)
      assert_includes @said, 'the mod of carrier is not placed', [declared, name].inspect
    end
    refute File.symlink?(link)
  end

  def test_a_manifest_that_is_not_json_is_said
    ss = skillset('carrier', mod: 'my-mod')
    File.write(File.join(ss.mod_dir, MANIFEST), '[1,')
    project(ss)
    assert_includes @said, 'the mod of carrier is not placed'
  end

  def test_nothing_is_written_or_deleted_inside_a_mod_through_its_link
    carrier = skillset('carrier', mod: 'my-mod')
    project(carrier)
    project(carrier, skillset('my-mod', skill: true))
    refute File.exist?(File.join(carrier.mod_dir, 'SKILL.md'))
    assert_includes @said, 'the skill of my-mod is not placed'

    # A skill of that name was projected once; its folder has since become the mod's link.
    File.write(File.join(carrier.mod_dir, 'SKILL.md'), "the mod's own")
    manifest = File.join(@data, 'projection_manifest.json')
    m = JSON.parse(File.read(manifest))
    m['outputs'][File.join(link, 'SKILL.md')] = { 'type' => 'skill', 'skillset' => 'my-mod' }
    File.write(manifest, JSON.generate(m))
    project(carrier)
    assert_equal "the mod's own", File.read(File.join(carrier.mod_dir, 'SKILL.md'))
  end

  def test_the_link_is_absolute_where_the_skills_folder_is_itself_a_link
    real = File.join(@tmp, 'dotfiles', 'deep', 'skills')
    FileUtils.mkdir_p(real)
    File.symlink(real, File.join(@project, '.claude', 'skills'))
    ss = skillset('carrier', mod: 'my-mod')
    project(ss)
    assert_equal ss.mod_dir, File.readlink(link)
    assert_equal ss.mod_dir, File.realpath(link)
  end

  def test_a_host_that_loads_no_mods_and_plugin_mode_get_none_and_say_so
    ss = skillset('carrier', mod: 'my-mod')
    profile = KairosMcp::PluginProjector::HostProfile.new(
      key: 'modless', output_subdir: '.modless', context_file: 'M.md', instruction_mode_delivery: :inline,
      manifest_suffix: 'modless', skill_projection: :own, agents_subdir: 'agents'
    )
    project(ss, host: profile)
    assert_includes @said, "host 'modless' takes no mods"
    project(ss, mode: :plugin)
    assert_includes @said, 'a plugin root takes no mods'
    assert_empty Dir[File.join(@project, '**', 'my-mod')]
  end
end

class TestSkillsetFiles < Minitest::Test
  include ModFixtures

  def manager
    KairosMcp::SkillSetManager.new(skillsets_dir: @skillsets)
  end

  def test_the_hash_of_a_skillset_without_a_mod_does_not_move
    ss = skillset('plain', skill: true)
    File.write(File.join(ss.path, '.DS_Store'), 'x')
    old = Dir[File.join(ss.path, '**', '*')].select { |f| File.file?(f) }.sort.to_h do |f|
      [f.sub("#{ss.path}/", ''), Digest::SHA256.hexdigest(File.read(f))]
    end
    assert_equal Digest::SHA256.hexdigest(old.to_json), ss.content_hash
    refute_includes ss.file_list, '.DS_Store'
  end

  def test_an_upgrade_delivers_the_mods_manifest
    shipped = skillset('carrier', dir: File.join(@tmp, 'gem'), mod: 'my-mod')
    installed = skillset('carrier', mod: 'my-mod')
    manifest = File.join('mod', MANIFEST)
    assert_equal shipped.content_hash, installed.content_hash
    assert_empty manager.send(:diff_files, shipped.path, installed.path)

    File.write(File.join(shipped.path, manifest), JSON.generate('name' => 'my-mod', 'version' => '2.0.0'))
    assert_equal [manifest], manager.send(:diff_files, shipped.path, installed.path)
    refute_equal shipped.content_hash, installed.content_hash
    FileUtils.rm(File.join(installed.path, manifest))
    assert_equal [manifest], manager.send(:diff_files, shipped.path, installed.path)
  end

  def test_an_archive_holds_every_file_the_hash_counts
    ss = skillset('sample', mod: 'example', declare: nil, skill: true)
    packed = manager.package('sample')
    assert_includes packed[:file_list], File.join('mod', MANIFEST)
    receiver = KairosMcp::SkillSetManager.new(skillsets_dir: File.join(@tmp, 'receiver'))
    assert_equal ss.content_hash, receiver.install_from_archive(packed)[:content_hash]
  end

  def test_a_skillset_with_a_mod_is_not_exchanged
    ss = skillset('carrier', mod: 'my-mod')
    refute ss.knowledge_only?
    refute ss.exchangeable?
    assert_raises(SecurityError) { manager.package('carrier') }

    # A sender that does not ask: the receiver refuses, usable mod or not.
    [ss, skillset('broken', mod: 'my-mod', declare: 7)].each do |sent|
      archive = { name: sent.name, archive_base64: Base64.strict_encode64(manager.send(:create_tar_gz, sent.path, sent.name)) }
      receiver = KairosMcp::SkillSetManager.new(skillsets_dir: File.join(@tmp, 'receiver'))
      assert_raises(SecurityError) { receiver.install_from_archive(archive) }
      refute Dir.exist?(File.join(@tmp, 'receiver', sent.name))
    end
  end
end

# The commands, as the operator types them.
class TestSkillsetCommands < Minitest::Test
  include ModFixtures

  CLI = File.expand_path('bin/kairos-chain', __dir__)
  UNSET = %w[KAIROS_DATA_DIR KAIROS_PROJECT_ROOT KAIROS_PROJECTION_MODE CLAUDE_PROJECT_DIR].to_h { |k| [k, nil] }

  def setup
    super
    FileUtils.rm_rf(File.join(@project, '.claude'))
    @home = File.join(@tmp, 'home')
    FileUtils.mkdir_p(@home)
    @source = skillset('carrier', dir: File.join(@tmp, 'src'), mod: 'my-mod', hooks: true).path
  end

  def cli(*argv, env: {}, chdir: @project)
    out, err, status = Open3.capture3(UNSET.merge('HOME' => @home).merge(env), RbConfig.ruby, CLI, 'skillset', *argv, chdir: chdir)
    assert status.success?, err
    @said = err
    out
  end

  def hooks(root = @project)
    path = File.join(root, '.claude', 'settings.json')
    return [] unless File.exist?(path)

    (JSON.parse(File.read(path))['hooks'] || {}).values.flatten.flat_map { |g| g['hooks'].map { |h| h['command'] } }
  end

  def test_install_disable_enable_and_remove_put_the_parts_in_place_and_take_them_out
    out = cli('install', @source)
    assert_equal ['kairos-carrier'], hooks
    assert_equal File.join(@skillsets, 'carrier', 'mod'), File.realpath(link)
    assert_includes out, 'in place in'
    assert_includes out, 'hooks, mod'

    FileUtils.mkdir_p(File.join(@project, '.claude'))
    settings = File.join(@project, '.claude', 'settings.json')
    mine = JSON.parse(File.read(settings))
    mine['model'] = 'opus'
    mine['hooks']['Stop'] << { 'hooks' => [{ 'type' => 'command', 'command' => 'my own' }] }
    File.write(settings, JSON.generate(mine))

    assert_includes cli('disable', 'carrier'), 'taken out of'
    assert_equal ['my own'], hooks
    refute File.symlink?(link)

    cli('enable', 'carrier')
    assert_equal ['kairos-carrier', 'my own'], hooks.sort
    assert File.symlink?(link)

    assert_includes cli('remove', 'carrier'), 'taken out of'
    assert_equal ['my own'], hooks
    refute File.symlink?(link)
    assert_equal 'opus', JSON.parse(File.read(settings))['model']
  end

  def test_a_mod_that_was_refused_is_not_reported_as_placed
    FileUtils.mkdir_p(link)
    out = cli('install', @source)
    assert_includes out, 'in place in'
    assert_match(/: hooks\. /, out)
    assert_includes out, 'Not placed: mod'
    assert_includes @said, 'something else stands at'
  end

  def test_a_settings_file_that_cannot_be_read_is_left_alone_and_said
    settings = File.join(@project, '.claude', 'settings.json')
    cli('install', @source)
    File.write(settings, '{ broken')
    out = cli('disable', 'carrier')
    assert_includes out, 'Still there: hooks'
    out = cli('enable', 'carrier')
    assert_includes out, 'Not placed: hooks'
    assert_match(/: mod\. /, out)
    assert_equal '{ broken', File.read(settings)
  end

  def test_the_folder_the_command_is_typed_in_does_not_decide_the_form
    plugin_repo = File.join(@tmp, 'some_plugin')
    FileUtils.mkdir_p([File.join(plugin_repo, '.claude-plugin'), File.join(plugin_repo, '.git')])
    File.write(File.join(plugin_repo, MANIFEST), '{}')
    cli('--data-dir', @data, 'install', @source, chdir: plugin_repo)
    assert File.symlink?(link)
    assert_equal %w[.claude-plugin .git], Dir.children(plugin_repo).sort
    refute Dir.exist?(File.join(@project, 'hooks'))
  end

  def test_a_skillset_with_nothing_for_claude_code_creates_no_claude_folder
    out = cli('install', skillset('plain', dir: File.join(@tmp, 'src')).path)
    refute Dir.exist?(File.join(@project, '.claude'))
    refute_includes out, 'Claude Code'
  end

  def test_taking_out_creates_no_claude_folder_either
    FileUtils.cp_r(@source, @skillsets)
    cli('disable', 'carrier')
    refute Dir.exist?(File.join(@project, '.claude'))
  end

  def test_only_the_data_directorys_own_project_gets_the_parts
    elsewhere = File.join(@tmp, 'elsewhere')
    FileUtils.mkdir_p(File.join(elsewhere, '.claude'))
    cli('--data-dir', @data, 'install', @source, chdir: elsewhere)
    assert File.symlink?(link)
    assert_empty hooks(elsewhere)
    assert_empty Dir.children(File.join(elsewhere, '.claude'))
  end

  def test_the_home_folder_never_gets_them
    FileUtils.mkdir_p([File.join(@home, '.claude'), File.join(@home, '.kairos')])
    out = cli('install', @source, chdir: @home)
    assert_includes out, 'in the home folder they would act in every project'
    assert_empty Dir.children(File.join(@home, '.claude'))
  end

  def test_a_data_directory_of_another_shape_gets_a_hint_instead
    shared = File.join(@tmp, 'server', 'data')
    FileUtils.mkdir_p(shared)
    out = cli('--data-dir', shared, 'install', @source)
    assert_includes out, "is not a project's .kairos"
    assert_includes out, 'run kairos-plugin-project'
    refute Dir.exist?(File.join(@tmp, 'server', '.claude'))
    refute Dir.exist?(File.join(@project, '.claude'))
  end

  def test_an_explicitly_named_project_is_used
    named = File.join(@tmp, 'named')
    FileUtils.mkdir_p(named)
    shared = File.join(@tmp, 'server', 'data')
    FileUtils.mkdir_p(shared)
    cli('install', @source, env: { 'KAIROS_DATA_DIR' => shared, 'KAIROS_PROJECT_ROOT' => named })
    path = File.join(named, '.claude', 'skills', 'my-mod')
    assert_equal File.join(shared, 'skillsets', 'carrier', 'mod'), File.realpath(path)
  end

  def test_the_shipped_compaction_handoff_needs_nothing_but_the_install
    cli('install', File.expand_path('templates/skillsets/compaction_handoff', __dir__))
    scripts = hooks.map { |c| c[%r{compaction_handoff/hooks/(\w+)\.rb}, 1] }.compact.sort
    assert_equal %w[after_compact pre_compact turn_start], scripts
    mod = File.join(@project, '.claude', 'skills', 'compaction-handoff')
    assert File.file?(File.join(mod, 'hooks', 'register.ts'))
    # The path the mod itself uses, resolved by the kernel through the link.
    assert File.file?("#{mod}/../hooks/probe.rb")
    assert File.file?("#{mod}/../hooks/crosscheck.rb")
  end
end
