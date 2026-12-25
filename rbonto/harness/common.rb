# frozen_string_literal: true

require "digest"

module Rbonto
  module Harness
    # An error of the harness run (design S2-5): an input that is absent or has another digest, a count that
    # differs from the design's, a list of sides that is not what its walker gives. It names what was wrong. A
    # run that meets one ends there with a non-zero exit and writes no report: an input is never skipped and
    # never counted as zero cases.
    class RunError < StandardError; end

    # The library failed in a way it does not name: it raised where a host gets a result or a refusal.
    # where: the place of the raise, as a path inside this tree or the name of a file outside it.
    LibraryFailure = Data.define(:error_class, :message, :where) do
      def to_s = "#{error_class}: #{message} (raised at #{where})"
    end

    # A load that was refused, as its record keeps it. ground, not_carried and bound are those of the reader
    # (RDFXML::GROUNDS), and the load gives them for a size it refuses itself too. ground is nil for every other refusal:
    # one for a reason of the load's own, and one for an error the load caught, which its reader may have raised. So a
    # report says that something was refused and on which ground, and not by whom.
    # position: the line and column the refusal names, nil when it names none.
    Refused = Data.define(:ground, :not_carried, :bound, :position, :message) do
      def to_s
        named = { outside: not_carried, bound: bound }[ground]
        on = ground ? "ground :#{ground}#{named ? " (#{named})" : ''}" : "no ground of a reader"
        "#{on}#{position ? " at #{position}" : ''}: #{message}"
      end
    end

    ROOT = File.expand_path("..", __dir__)
    # What a report shows of anything taken from a document or a manifest is cut to this many characters.
    SHOWN = 160

    module_function

    # A text taken from a document, a manifest or an error, as a report may show it: on one line and cut.
    def bounded(text, length = SHOWN)
      s = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?").gsub(/\s+/, " ").strip
      s.length > length ? "#{s[0, length]}..." : s
    end

    # The bytes of an input, accepted only at the sha256 named for it.
    def read_at(path, sha256:, name: File.basename(path.to_s), error: RunError)
      raise error, "the input #{name} is absent: there is no file at the path given for it" unless path && File.file?(path)

      bytes = File.binread(path)
      got = Digest::SHA256.hexdigest(bytes)
      raise error, "the input #{name} has sha256 #{got}, not #{sha256}" unless got == sha256

      bytes
    end

    # The lines of a list the harness keeps: UTF-8, whatever encodings the host reads files in. A line that is not UTF-8
    # comes as it is, for the reader of the list to refuse.
    def lines_of(path) = File.binread(path).force_encoding(Encoding::UTF_8).lines(chomp: true)

    # What a host would run, run so that one failure does not end the run: whatever is raised inside comes
    # back as a LibraryFailure. An error of the run itself and a request to stop are passed on. The harness's
    # own code runs inside too, so the place of the raise is kept: a place under harness/ is the harness's.
    def guard
      yield
    rescue RunError, SystemExit, SignalException
      raise
    rescue Exception => e
      LibraryFailure.new(error_class: e.class.name.to_s, message: bounded(e.message, 200), where: place(e))
    end

    def place(error)
      frames = Array(error.backtrace_locations).map { |l| [(l.absolute_path || l.path).to_s, l.lineno] }
      return "a place the error does not give" if frames.empty?

      inside = ->(path) { path.start_with?("#{ROOT}/") }
      shown = ->((path, line)) { "#{inside.call(path) ? path.delete_prefix("#{ROOT}/") : File.basename(path)}:#{line}" }
      first = frames.first
      ours = frames.find { |path, _| inside.call(path) }
      ours.nil? || ours == first ? shown.call(first) : "#{shown.call(first)}, reached from #{shown.call(ours)}"
    end

    # What the record of a refused load says. `source` is the name the load gave the text: the reader writes
    # it, with the line and the column, before its message.
    def refused(record, source)
      why = record[:why].to_s
      at = why.match(/\A#{Regexp.escape(source)}:(\d+):(\d+): /)
      Refused.new(ground: record[:ground], not_carried: record[:not_carried], bound: record[:bound],
                  position: at && "line #{at[1]}, column #{at[2]}", message: bounded(at ? at.post_match : why))
    end

    # "1 triple", "3 triples".
    def count(n, word) = "#{n} #{word}#{n == 1 ? '' : 's'}"

    def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
