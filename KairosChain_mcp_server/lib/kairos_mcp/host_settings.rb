# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'open3'
require 'pathname'
require 'tempfile'
require_relative 'path_containment'

module KairosMcp
  # Settings of the host that a SkillSet's function needs (plugin/settings.json).
  #
  # Unlike a hook or a mod, a setting works without the SkillSet and carries no
  # mark of it. So only a command the operator typed places one or takes it
  # back, never a server's start; it goes only into the settings file that is
  # the operator's alone, out of git; and what was placed is recorded here, so
  # that nothing else in that file is ever replaced or removed.
  #
  # Which file that is, which keys may be declared and what outranks them is
  # host knowledge and travels in the host profile (HostProfile#local_settings).
  class HostSettings
    # { "<file, from the data directory>": { "<SkillSet>": { "created": bool, "values": { key: value } } } }
    RECORD = File.join('storage', 'host_settings_placed.json')

    class Unusable < StandardError; end

    def initialize(project_root, data_dir:, profile:)
      @root = project_root
      @data_dir = data_dir
      @profile = profile
      @rules = profile.local_settings
      @rel = @rules && File.join(profile.output_subdir, @rules[:file])
      @file = @rel && File.join(@root, @rel)
    end

    # @param name [String] the SkillSet
    # @param declared [Hash] what it asks for
    # @return [Array<String>] what to tell the operator
    def place(name, declared)
      return [] if declared.empty?
      raise Unusable, "host '#{@profile.key}' names no settings file of the operator's own" unless @rules

      refused = declared.keys - @rules[:keys]
      declared = declared.slice(*@rules[:keys])
      check_place!
      settings = read(@file) || {}
      record = load_record
      entry = record.dig(record_key, name) || { 'created' => !File.exist?(@file), 'values' => {} }
      mine = entry['values']
      said = Hash.new { |h, k| h[k] = [] }

      declared.each do |key, value|
        if !settings.key?(key)
          next said[:taken_out] << key if mine.key?(key)
        elsif !(mine.key?(key) && mine[key] == settings[key])
          next said[settings[key] == value ? :found : :other] << key
        elsif settings[key] == value
          next said[:standing] << key
        end
        said[:placed] << key
        mine[key] = settings[key] = value
      end

      if said[:placed].any?
        keep_out_of_git!
        write(@file, settings)
        (record[record_key] ||= {})[name] = entry
        save_record(record)
      end
      report(said, declared, settings, refused)
    rescue Unusable, SystemCallError => e
      ["Settings of #{name} (#{declared.map { |k, v| "#{k}: #{v.to_json}" }.join(', ')}) not placed: #{e.message}."]
    end

    # Takes back what #place put there for +name+, as far as it still stands.
    # @return [Array<String>] what to tell the operator
    def take_back(name)
      return [] unless @rules

      record = load_record
      entry = record.dig(record_key, name)
      return [] unless entry

      settings = read(@file) || {}
      out, kept = entry['values'].partition { |k, v| settings.key?(k) && settings[k] == v }.map { |pairs| pairs.map(&:first) }
      out.each { |k| settings.delete(k) }
      if out.any?
        settings.empty? && entry['created'] ? File.delete(@file) : write(@file, settings)
      end
      record[record_key].delete(name)
      record.delete(record_key) if record[record_key].empty?
      save_record(record)

      lines = []
      lines << "Settings taken out of #{@rel}: #{out.join(', ')}. #{RESTART}" if out.any?
      lines << "Settings changed or taken out since they were placed, left as they are: #{kept.join(', ')}." if kept.any?
      lines
    rescue Unusable, SystemCallError => e
      ["Settings of #{name} not taken out: #{e.message}."]
    end

    # The declared settings that do not stand in the operator's file as declared.
    def missing(declared)
      return [] unless @rules

      settings = read(@file) || {}
      declared.slice(*@rules[:keys]).reject { |k, v| settings[k] == v }.keys
    rescue Unusable, SystemCallError
      declared.keys
    end

    RESTART = 'A session already open needs a restart.'

    private

    def report(said, declared, settings, refused)
      shown = ->(keys, from) { keys.map { |k| "#{k}: #{from[k].to_json}" }.join(', ') }
      lines = []
      lines << "Settings placed in #{@rel} (yours alone, out of git): #{shown.(said[:placed], declared)}. #{RESTART}" if said[:placed].any?
      lines << "Settings already in #{@rel}, left as they are: #{shown.(said[:found], settings)}." if said[:found].any?
      lines << "Settings in #{@rel} with another value, not replaced: #{shown.(said[:other], settings)} (asked for: #{shown.(said[:other], declared)})." if said[:other].any?
      lines << "Settings taken out of #{@rel} since they were placed, not placed again: #{said[:taken_out].join(', ')}." if said[:taken_out].any?
      lines << "Settings that a SkillSet may not declare, not placed: #{refused.join(', ')}." if refused.any?
      lines + others(settings.slice(*declared.keys))
    end

    # What decides otherwise than the operator's file does, and what no longer
    # decides because of it.
    def others(standing)
      lines = []
      Array(@rules[:outranked_by_env]&.to_a).each do |variable, keys|
        hit = keys & standing.keys
        next if hit.empty? || ENV[variable].to_s.empty?

        lines << "The environment variable #{variable} is set here and decides over #{hit.join(', ')}."
      end
      Array(@rules[:outranked_by_files]).each { |f| differs(f, standing) { |d| lines << "#{f} decides over it: #{d}." } }
      Array(@rules[:outranks_files]).each { |f| differs(f, standing) { |d| lines << "It outranks #{f} in this project: #{d} there no longer holds here." } }
      lines
    end

    def differs(file, standing)
      theirs = JSON.parse(File.read(File.expand_path(file)))
      hit = theirs.is_a?(Hash) ? standing.keys.select { |k| theirs.key?(k) && theirs[k] != standing[k] } : []
      yield hit.map { |k| "#{k}: #{theirs[k].to_json}" }.join(', ') if hit.any?
    rescue SystemCallError, JSON::ParserError
      nil
    end

    # Raises unless the host reads the file at that place for this project, it
    # lies inside the project, and git does not carry it.
    def check_place!
      real = File.realpath(@root)
      dir = File.dirname(@file)
      if (File.symlink?(dir) || File.symlink?(@file)) && !PathContainment.contained?(@root, File.exist?(@file) ? @file : dir)
        raise Unusable, "#{@rel} leads out of the project"
      end

      @repository = repository
      return unless @repository

      read_at = @repository[:main]
      raise Unusable, 'this is a git worktree whose main checkout could not be found' unless read_at
      unless File.realpath(read_at) == real
        raise Unusable, "for this folder the host reads #{@rel} at #{read_at}, outside this project; place them there yourself if you want them"
      end
      raise Unusable, "git carries #{@rel} already, so it is not yours alone" if git('ls-files', '--error-unmatch', '--', @rel)
    end

    # nil outside a repository; else :main, the folder of the main checkout.
    def repository
      out = git('rev-parse', '--path-format=absolute', '--show-toplevel', '--git-dir', '--git-common-dir')
      unless out
        raise Unusable, 'git could not be asked whether it carries the file' if inside_git?

        return nil
      end
      top, dir, common = out.split("\n")
      linked = dir != common
      { main: linked ? (File.dirname(common) if File.basename(common) == '.git') : top }
    end

    def inside_git?
      Pathname.new(File.expand_path(@root)).ascend.any? { |d| File.exist?(File.join(d, '.git')) }
    end

    # Before the file is there, so git never sees it.
    def keep_out_of_git!
      return if @repository.nil? || git('check-ignore', '-q', '--', @rel)

      exclude = git('rev-parse', '--path-format=absolute', '--git-path', 'info/exclude').to_s.strip
      raise Unusable, 'the file could not be kept out of git' if exclude.empty?

      FileUtils.mkdir_p(File.dirname(exclude))
      text = File.exist?(exclude) ? File.read(exclude) : ''
      File.write(exclude, "#{text}#{"\n" unless text.empty? || text.end_with?("\n")}/#{@rel}\n")
    end

    # The output, or nil when git says no or is not there.
    def git(*args)
      env = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR].to_h { |k| [k, nil] }
      out, _, status = Open3.capture3(env, 'git', '-C', @root, *args)
      out if status.success?
    rescue Errno::ENOENT
      nil
    end

    def read(file)
      return nil unless File.exist?(file)

      found = JSON.parse(File.read(file))
      raise Unusable, "#{@rel} is not a JSON object" unless found.is_a?(Hash)

      found
    rescue JSON::ParserError
      raise Unusable, "#{@rel} is not valid JSON"
    end

    def write(file, value)
      FileUtils.mkdir_p(File.dirname(file))
      target = File.exist?(file) ? File.realpath(file) : file
      mode = File.exist?(target) ? File.stat(target).mode & 0o777 : 0o644
      Tempfile.create('.kairos', File.dirname(target)) do |t|
        t.write("#{JSON.pretty_generate(value)}\n")
        t.flush
        File.chmod(mode, t.path)
        File.rename(t.path, target)
      end
    rescue Errno::ENOENT
      raise unless File.exist?(target.to_s) # Tempfile.create cleans up a name that rename took away
    end

    # From the data directory, so the record survives a move of the project.
    def record_key
      Pathname.new(File.expand_path(@file)).relative_path_from(Pathname.new(File.expand_path(@data_dir))).to_s
    end

    def record_path
      File.join(@data_dir, RECORD)
    end

    def load_record
      return {} unless File.exist?(record_path)

      JSON.parse(File.read(record_path))
    rescue JSON::ParserError
      raise Unusable, "the record of placed settings (#{record_path}) is not valid JSON"
    end

    def save_record(record)
      write(record_path, record)
    end
  end
end
