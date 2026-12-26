# frozen_string_literal: true

require 'json'
require 'digest'
require_relative 'path_containment'

module KairosMcp
  # Represents a single SkillSet plugin installed in .kairos/skillsets/{name}/
  #
  # A SkillSet is an independent package containing tools, libraries, knowledge,
  # and configuration. The layer declaration determines governance policy
  # (blockchain recording level, approval requirements, RAG indexing).
  class Skillset
    REQUIRED_FIELDS = %w[name version].freeze
    VALID_LAYERS = %i[L0 L1 L2].freeze
    EXECUTABLE_EXTENSIONS = %w[.rb .py .sh .js .ts .pl .lua .exe .so .dylib .dll .class .jar .wasm].freeze

    # The manifest that makes a folder a Claude Code plugin. It lies in a
    # dot-folder, which '**/*' does not enter.
    PLUGIN_MANIFEST = File.join('.claude-plugin', 'plugin.json').freeze

    attr_reader :name, :path, :metadata

    # Every file that makes up the SkillSet stored at +root+ (absolute paths,
    # sorted). One list for the content hash, the upgrade's comparison and the
    # exchange archive, so that none of them leaves out a file another counts.
    # Dot-files stay out (.DS_Store and the like), except a mod's manifest,
    # without which the rest of the mod is not loaded.
    def self.content_files(root)
      (Dir[File.join(root, '**', '*')] + Dir[File.join(root, '**', PLUGIN_MANIFEST)])
        .select { |f| File.file?(f) }.sort
    end

    def initialize(path)
      @path = File.expand_path(path)
      @metadata = load_metadata
      @name = @metadata['name']
      @loaded = false
    end

    # Layer as symbol (:L0, :L1, :L2), with override support
    def layer
      @layer_override || default_layer
    end

    def layer=(sym)
      sym = sym.to_sym
      raise ArgumentError, "Invalid layer: #{sym}. Valid: #{VALID_LAYERS}" unless VALID_LAYERS.include?(sym)

      @layer_override = sym
    end

    def default_layer
      raw = @metadata['layer'] || 'L1'
      raw.to_sym
    end

    def version
      @metadata['version']
    end

    def description
      @metadata['description'] || ''
    end

    def author
      @metadata['author'] || ''
    end

    def depends_on
      parsed_depends_on.map { |d| d[:name] }
    end

    # Detailed dependency info with version constraints
    # Each element: { name: String, version: String|nil }
    def depends_on_with_versions
      parsed_depends_on
    end

    def provides
      @metadata['provides'] || []
    end

    def tool_class_names
      @metadata['tool_classes'] || []
    end

    # 24/7 v0.4 §2.3 — LifecycleHook declarations.
    # Returns a Hash of { hook_name(String) => class_name(String) }.
    # Non-Hash values and entries with non-string values are coerced away
    # so downstream registration never encounters malformed input.
    def lifecycle_hooks
      raw = @metadata['lifecycle_hooks'] || {}
      return {} unless raw.is_a?(Hash)
      raw.each_with_object({}) do |(k, v), acc|
        next unless k.is_a?(String) && v.is_a?(String) && !k.empty? && !v.empty?
        acc[k] = v
      end
    end

    def config_files
      @metadata['config_files'] || []
    end

    # Files a release takes out of an installed copy (relative paths). An
    # upgrade copies changed files and never deletes; a SkillSet that drops
    # files names them here so system_upgrade archives them instead of
    # leaving them to be loaded (Skillset#load requires every tools/*.rb).
    def removed_files
      Array(@metadata['removed_files']).select do |rel|
        rel.is_a?(String) && !rel.empty? && !rel.start_with?('/') && !rel.split('/').include?('..')
      end
    end

    # Files outside the instance that an earlier version left at user level
    # and that this version cannot remove itself (e.g. a personal skill that
    # shadows the project's): each { "path": "~/...", "pattern": "regex",
    # "note": "..." }. Upgrade reports the ones present; the operator moves
    # them.
    def user_level_conflicts
      Array(@metadata['user_level_conflicts']).select do |c|
        c.is_a?(Hash) && c['path'].is_a?(String) && c['path'].start_with?('~/') && !c['path'].split('/').include?('..')
      end
    end

    # Optional fail-closed activation hook: a fully-qualified class name
    # whose `activate_on_load!` runs at skillset-load time, independent of
    # whether any of the SkillSet's tools are instantiated. Used by
    # fail-closed regimes (confidentiality_guard) so an enabled guard
    # registers its enforcement even if no tool is ever constructed.
    def activation_hook
      name = @metadata['activation_hook']
      name.is_a?(String) && !name.empty? ? name : nil
    end

    def knowledge_dir_names
      @metadata['knowledge_dirs'] || []
    end

    # Place extension declarations for PlaceRouter integration.
    # Returns Array of Hashes, each with 'class', 'require', 'route_actions'.
    def place_extensions
      @metadata['place_extensions'] || []
    end

    def index_knowledge?
      return @metadata['index_knowledge'] == true if @metadata.key?('index_knowledge')

      # Default: L0 and L1 are indexed, L2 is not
      %i[L0 L1].include?(layer)
    end

    # Load the SkillSet code (require lib/ and tools/)
    def load!
      return if @loaded
      return false unless version_compatible?

      lib_dir = File.join(@path, 'lib')
      $LOAD_PATH.unshift(lib_dir) if File.directory?(lib_dir) && !$LOAD_PATH.include?(lib_dir)

      # Require lib entry point if it exists
      entry_point = Dir[File.join(lib_dir, '*.rb')].first
      require entry_point if entry_point

      # Ensure BaseTool is available before loading SkillSet tools
      require_relative 'tools/base_tool'

      # Require all tool files
      tools_dir = File.join(@path, 'tools')
      if File.directory?(tools_dir)
        Dir[File.join(tools_dir, '*.rb')].sort.each { |f| require f }
      end

      @loaded = true
    end

    def loaded?
      @loaded
    end

    # Full path to knowledge directories
    def knowledge_dirs
      knowledge_dir_names.map { |d| File.join(@path, d) }.select { |d| File.directory?(d) }
    end

    def has_knowledge?
      !knowledge_dirs.empty?
    end

    # Plugin projection support: Claude Code plugin artifacts in plugin/
    # directory, and a mod in the folder the declaration names
    def plugin_config
      @metadata['plugin']
    end

    def has_plugin?
      return false unless plugin_config
      Dir.exist?(File.join(@path, 'plugin')) || !mod_dir.nil?
    end

    # True when skillset.json names a mod: `"plugin": { "mod": "<folder>" }`.
    # A mod is code a host runs in every session of the project.
    def declares_mod?
      plugin_config.is_a?(Hash) && plugin_config.key?('mod')
    end

    # The declared mod's folder, or nil when it lies outside the SkillSet or
    # holds no plugin manifest.
    def mod_dir
      rel = declares_mod? ? plugin_config['mod'] : nil
      return nil unless rel.is_a?(String) && !rel.empty?

      dir = File.join(@path, rel)
      dir if File.file?(File.join(dir, PLUGIN_MANIFEST)) && PathContainment.contained?(@path, dir)
    end

    # Settings of the host this SkillSet's function needs, from
    # plugin/settings.json: `{ "settings": { "<key>": <value> } }`. A command of
    # the operator's places them (HostSettings), never the projection.
    SETTINGS_FILE = File.join('plugin', 'settings.json').freeze

    def declares_settings?
      File.exist?(File.join(@path, SETTINGS_FILE))
    end

    def declared_settings
      return {} unless declares_settings?

      found = JSON.parse(File.read(File.join(@path, SETTINGS_FILE)))['settings']
      found.is_a?(Hash) ? found : {}
    rescue JSON::ParserError, SystemCallError, NoMethodError, TypeError
      {}
    end

    # What projecting this SkillSet can place, in the operator's terms.
    def plugin_parts
      return [] unless has_plugin?

      dir = File.join(@path, 'plugin')
      parts = []
      parts << 'skill' if File.exist?(File.join(dir, 'SKILL.md'))
      parts << 'agents' if Dir[File.join(dir, 'agents', '*.md')].any?
      parts << 'hooks' if File.exist?(File.join(dir, 'hooks.json'))
      parts << 'mod' if mod_dir
      parts
    end

    # Compute content hash of all files in the SkillSet
    def content_hash
      Digest::SHA256.hexdigest(all_file_hashes.to_json)
    end

    # Hash of each file for full blockchain recording (L0)
    def all_file_hashes
      hashes = {}
      self.class.content_files(@path).each do |file|
        relative = file.sub("#{@path}/", '')
        hashes[relative] = Digest::SHA256.hexdigest(File.read(file))
      end
      hashes
    end

    # True if the SkillSet contains no executable code (tools/ or lib/) and
    # declares neither a mod nor a host setting. Checks for executable
    # extensions (.rb, .py, .sh, etc.) and shebang lines
    def knowledge_only?
      tools_dir = File.join(@path, 'tools')
      lib_dir = File.join(@path, 'lib')
      no_tools = !File.directory?(tools_dir) ||
        Dir[File.join(tools_dir, '**', '*')].none? { |f|
          File.file?(f) && (executable_extension?(f) || has_shebang?(f))
        }
      no_lib = !File.directory?(lib_dir) ||
        Dir[File.join(lib_dir, '**', '*')].none? { |f|
          File.file?(f) && (executable_extension?(f) || has_shebang?(f))
        }
      no_tools && no_lib && !declares_mod? && !declares_settings?
    end

    # Only knowledge-only SkillSets are safe to exchange over the network
    def exchangeable?
      knowledge_only? && valid?
    end

    # Sorted list of relative file paths within the SkillSet
    def file_list
      self.class.content_files(@path).map { |f| f.sub("#{@path}/", '') }.sort
    end

    def to_h
      {
        name: @name,
        version: version,
        description: description,
        author: author,
        layer: layer,
        depends_on: depends_on,
        provides: provides,
        tool_classes: tool_class_names,
        knowledge_only: knowledge_only?,
        exchangeable: exchangeable?,
        path: @path,
        loaded: @loaded
      }
    end

    def valid?
      REQUIRED_FIELDS.all? { |f| @metadata[f] && !@metadata[f].to_s.strip.empty? }
    rescue StandardError
      false
    end

    # Check if the SkillSet is compatible with the current core version
    def version_compatible?
      min_version = @metadata['min_core_version']
      return true unless min_version

      current = KairosMcp::VERSION
      if Gem::Version.new(current) < Gem::Version.new(min_version)
        warn "[SkillSet] '#{@name}' requires core >= #{min_version}, current: #{current} — skipping"
        return false
      end
      true
    rescue ArgumentError
      warn "[SkillSet] '#{@name}' has invalid min_core_version: #{min_version} — ignoring"
      true
    end

    private

    def executable_extension?(filepath)
      EXECUTABLE_EXTENSIONS.include?(File.extname(filepath).downcase)
    end

    # Normalize depends_on entries to { name:, version: } format
    # Supports: ["mmp"]  (old format, no version constraint)
    #           [{ "name": "mmp", "version": ">= 1.0.0" }]  (new format)
    #           Mixed arrays of both formats
    def parsed_depends_on
      raw = @metadata['depends_on'] || []
      raw.map do |dep|
        case dep
        when String
          { name: dep, version: nil }
        when Hash
          { name: dep['name'], version: dep['version'] }
        else
          raise ArgumentError, "Invalid depends_on entry: #{dep.inspect}"
        end
      end
    end

    def has_shebang?(filepath)
      File.binread(filepath, 2) == '#!'
    rescue StandardError
      false
    end

    def load_metadata
      json_path = File.join(@path, 'skillset.json')
      raise ArgumentError, "skillset.json not found in #{@path}" unless File.exist?(json_path)

      JSON.parse(File.read(json_path))
    rescue JSON::ParserError => e
      raise ArgumentError, "Invalid skillset.json in #{@path}: #{e.message}"
    end
  end
end
