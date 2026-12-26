# frozen_string_literal: true

require_relative '../kairos_mcp'
require_relative 'plugin_projector'
require_relative 'host_settings'

module KairosMcp
  # Puts the enabled SkillSets' host parts (skill, agents, hooks, mod) in place
  # right after a command that changed which SkillSets are enabled, so that
  # "installed" means "in force" and "disabled" means "out" without waiting for
  # a later server start.
  #
  # It acts only in the project the data directory belongs to. The command may
  # be typed anywhere, and what it places runs in every session of the project
  # it lands in; in the home folder that is every project of the user.
  module SkillSetPlacement
    MANUAL = 'run kairos-plugin-project in the project that should have them'

    module_function

    # @param manager [SkillSetManager] after the change
    # @param parts [Array<String>] Skillset#plugin_parts of the SkillSet the
    #   command named (taken before a removal)
    # @param name [String] that SkillSet's name
    # @param in_force [Boolean] true after install / enable, false after
    #   disable / remove
    # @param settings [Hash] Skillset#declared_settings of that SkillSet
    # @return [String, nil] what to tell the operator, nil when there is
    #   nothing to say
    def apply(manager, name:, parts:, in_force:, settings: {})
      lines = [parts_in_place(manager, name, parts, in_force)]
      lines.concat(in_force ? place_settings(name, settings) : take_settings_back(name))
      lines.compact!
      lines.empty? ? nil : lines.join("\n")
    end

    # Places the settings of every enabled SkillSet that declares some: after an
    # upgrade the operator typed, which may have brought a declaration.
    # @return [Array<String>] what to tell the operator
    def settings_after_upgrade(manager)
      settings_missing(manager).flat_map { |name| place_settings(name, manager.find_skillset(name).declared_settings) }
    end

    # The names of enabled SkillSets whose declared settings do not stand; for
    # whoever may not place them (a tool a model called).
    def settings_missing(manager)
      target = settings_target.first
      manager.enabled_skillsets.select(&:declares_settings?)
             .select { |ss| target.nil? || target.missing(ss.declared_settings).any? }.map(&:name)
    end

    def place_settings(name, settings)
      return [] if settings.empty?

      target, why_not = settings_target
      return target.place(name, settings) if target

      ["Settings of #{name} (#{settings.map { |k, v| "#{k}: #{v.to_json}" }.join(', ')}) not placed: #{why_not}."]
    end

    def take_settings_back(name)
      settings_target.first&.take_back(name) || []
    end

    def settings_target
      root, why_not = own_project
      return [nil, why_not] unless root
      return [nil, 'a plugin root has no settings file of the operator\'s own'] if KairosMcp.projection_mode(root) == :plugin

      projector = PluginProjector.new(root, mode: :project, data_dir: KairosMcp.data_dir)
      [HostSettings.new(root, data_dir: KairosMcp.data_dir, profile: projector.host), nil]
    rescue StandardError => e
      [nil, e.message]
    end

    def parts_in_place(manager, name, parts, in_force)
      root, why_not = own_project
      unless root
        return parts.empty? ? nil : "Claude Code: #{parts.join(', ')} not #{in_force ? 'placed' : 'taken out'}: #{why_not}; #{MANUAL}."
      end
      # A project that does not use Claude Code gets no .claude/ from a
      # SkillSet that has nothing to put there.
      return nil if !File.directory?(File.join(root, '.claude')) && (parts.empty? || !in_force)

      mode = KairosMcp.projection_mode(root)
      projector = PluginProjector.new(root, mode: mode, data_dir: KairosMcp.data_dir)
      outputs = projector.project!(manager.enabled_skillsets, knowledge_entries: KairosMcp.collect_knowledge_entries)
      parts.empty? ? nil : report(projector, outputs, name, parts, in_force)
    rescue StandardError => e
      "Claude Code: #{parts.empty? ? 'parts' : parts.join(', ')} not brought up to date (#{e.message}); #{MANUAL}."
    end

    # The project the data directory belongs to, or nil with the reason.
    def own_project
      data_dir = File.expand_path(KairosMcp.data_dir)
      root = if %i[explicit_cli explicit_env].include?(KairosMcp.consumer_project_root_source)
               KairosMcp.consumer_project_root
             elsif File.basename(data_dir) == '.kairos'
               File.dirname(data_dir)
             end
      return [nil, "the data directory #{data_dir} is not a project's .kairos"] unless root
      return [nil, 'in the home folder they would act in every project'] if home?(root)

      [root, nil]
    end

    def home?(root)
      File.realpath(root) == File.realpath(Dir.home)
    rescue SystemCallError, ArgumentError
      false
    end

    # Says what was done, not what was meant: a mod may have been refused, and
    # a settings file that is not valid JSON is left alone.
    def report(projector, outputs, name, parts, in_force)
      done, left = parts.partition do |part|
        if part == 'hooks'
          projector.mode == :plugin || outputs.any? { |_, o| o['type'].to_s.start_with?('hooks') }
        else
          !in_force || outputs.any? { |_, o| o['skillset'] == name && o['type'] == part.delete_suffix('s') }
        end
      end
      said = []
      if done.any?
        said << "#{in_force ? 'in place in' : 'taken out of'} #{projector.output_root}: #{done.join(', ')}."
        said << 'New sessions have them; an open one takes them up with /reload-plugins.' if in_force
      end
      said << "#{in_force ? 'Not placed' : 'Still there'}: #{left.join(', ')} (see the warning above)." if left.any?
      "Claude Code: #{said.join(' ')}"
    end
  end
end
