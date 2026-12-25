# frozen_string_literal: true

# Shared fixtures for the Kairomone 0.8 suites (test_kairomone_08_*.rb).
$LOAD_PATH.unshift File.expand_path('../../../../lib', __dir__)
$LOAD_PATH.unshift File.expand_path('../lib', __dir__)
require 'kairomone'
require 'minitest'
require 'tmpdir'
require 'open3'
require 'kairos_mcp/tools/base_tool'
require_relative '../tools/kairomone_tools'
require_relative 'legacy_fixture'

module Kairomone08Support
  TOOLS = KairosMcp::SkillSets::KairomoneSkillSet::Tools
  BASE_061 = 'ba6ef0a' # Kairomone 0.6.1 on branch kairomone-claude-code

  def fresh_host
    @host = Dir.mktmpdir('kairomone-08-')
    KairosMcp.data_dir = @host
    FileUtils.mkdir_p(File.join(@host, 'skills'))
    File.write(File.join(@host, 'skills/kairos.rb'), '# synthetic L0 rules')
    File.write(File.join(@host, 'skills/kairos.md'), '# synthetic philosophy')
  end

  # What kairomone_create will do: assemble under the registry lock, list by one rename.
  def make(id, name = id.capitalize)
    host = Kairomone::Host.new(host_root: @host)
    host.with_registry_lock { host.assemble(id) { |s| s.open_new!(identity: id, origin: 'create', listing_id: id, name: name) } }
    Kairomone::Instance.new(host_root: @host, kairomone: id)
  end

  # An individual as Kairomone 0.8's kairomone_create left it: the profile and
  # a first profession (a template, or a drafted one) accepted at creation.
  # 0.9 creates without a profession (design 0.9 N4); individuals 0.8 made
  # keep theirs, so suites about professions in force start from this.
  def create_08(id, profile:, template: 'researcher', profession: nil, material_kind: 'free_text')
    piece = Kairomone::Profile.build(profile, origin: 'create')
    first = if profession
              Kairomone::Profession.build(profession, parents: [], tier: 0, origin: 'create')
            else
              t = Kairomone::Vocabulary.template(template) or raise "no template #{template}"
              Kairomone::Profession.from_template(t).merge('origin' => 'create', 'parents' => ["template:#{t['id']}"])
            end
    host = Kairomone::Host.new(host_root: @host)
    host.with_registry_lock do
      host.assemble(id) do |s|
        s.open_new!(identity: id, origin: 'create', listing_id: id, profile_piece: piece, profession_piece: first,
                    material: { 'material_kind' => material_kind, 'material_sha256' => nil })
      end
    end
    Kairomone::Instance.new(host_root: @host, kairomone: id)
  end

  # A 0.6 template selection, written as 0.6 wrote profession.json (0.9 makes
  # none; one already made still reads as its template).
  def select_06(store, id)
    File.write(File.join(store.root, 'profession.json'),
               JSON.pretty_generate({ 'schema_version' => 1, 'selected_id' => id, 'selected_at' => Time.now.utc.iso8601 }) + "\n", perm: 0o600)
  end

  # Subjects a request declares (0.9 N3); none is in a template's focus.
  SUBJECTS = %w[geology].freeze

  def tool(klass, args)
    JSON.parse(TOOLS.const_get(klass).new(nil).call(args).first[:text])
  end

  def listing = Kairomone::Host.new(host_root: @host).listing.map { |l| l[:listing_id] }

  def types(store) = store.chain.chain.drop(1).flat_map { |b| b.data.map { |d| JSON.parse(d)['type'] } }

  # Fixes the two draws of a birth through their one seam (Birth.pattern_roll
  # and Birth.value_roll) for the block and counts the calls in @draws; a nil
  # leaves that draw to chance. Returns the block's value.
  def with_draws(roll: nil, value: nil)
    birth = Kairomone::Birth
    originals = %i[pattern_roll value_roll].to_h { |m| [m, birth.method(m)] }
    calls = @draws = Hash.new(0)
    birth.define_singleton_method(:pattern_roll) do |total|
      calls[:pattern] += 1
      roll.nil? ? originals[:pattern_roll].call(total) : roll
    end
    birth.define_singleton_method(:value_roll) do
      calls[:value] += 1
      value.nil? ? originals[:value_roll].call : value
    end
    yield
  ensure
    originals&.each { |m, original| birth.define_singleton_method(m, original) }
  end

  # Creations in the block are made as 0.9.1 made them: the draw answers
  # nothing, so the individual has no birth. Returns the block's value.
  def birthless
    original = Kairomone::Birth.method(:draw)
    Kairomone::Birth.define_singleton_method(:draw) { |_kind| nil }
    yield
  ensure
    Kairomone::Birth.define_singleton_method(:draw, original) if original
  end

  # Creations in the block are made as 0.10.0 made them: with a birth, and
  # without a look of the picture library. What a suite says of the shipped
  # starters and eggs is said of these. Returns the block's value.
  def classic_births
    original = Kairomone::Looks.method(:birth_version)
    Kairomone::Looks.define_singleton_method(:birth_version) { nil }
    yield
  ensure
    Kairomone::Looks.define_singleton_method(:birth_version, original) if original
  end

  # The roll at which the shipped odds for this kind draw this pattern.
  def roll_for(kind, pattern)
    _name, table = Kairomone::Birth.table(Kairomone::Birth.odds!, kind)
    table.take_while { |id, _weight| id != pattern }.sum(&:last)
  end

  # The egg a birth of this pattern shows.
  def egg_of(pattern) = Kairomone::Birth.egg(pattern) || flunk("no shipped egg #{pattern}")

  # The 0.6.1 SkillSet library, from git, for compatibility checks.
  def lib_061
    @@lib_061 ||= begin
      repo = File.expand_path('../../../../..', __dir__)
      names, status = Open3.capture2('git', '-C', repo, 'ls-tree', '-r', '--name-only', BASE_061, 'KairosChain_mcp_server/templates/skillsets/kairomone/lib')
      raise "git cannot read #{BASE_061}" unless status.success? && !names.empty?

      dir = Dir.mktmpdir('kairomone-061-lib-')
      names.split("\n").each do |name|
        body, ok = Open3.capture2('git', '-C', repo, 'show', "#{BASE_061}:#{name}")
        raise "git show #{name} failed" unless ok.success?

        target = File.join(dir, name.delete_prefix('KairosChain_mcp_server/templates/skillsets/kairomone/'))
        FileUtils.mkdir_p(File.dirname(target))
        File.write(target, body)
      end
      File.join(dir, 'lib')
    end
  rescue StandardError => e
    skip "0.6.1 code unavailable: #{e.message}"
  end

  # Runs Ruby under the 0.6.1 library against a host; returns the parsed JSON it prints.
  def with_061(host, script)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('../../../../lib', __dir__), '-I', lib_061, '-e',
                                      "require 'kairomone'; require 'json'; host = ARGV[0]; KairosMcp.data_dir = host; #{script}", host)
    raise "0.6.1 run failed: #{out} #{err}" unless status.success?

    JSON.parse(out)
  end
end
