# frozen_string_literal: true

require "digest"
require "rbonto"
require_relative "common"
require_relative "round_trip"

module Rbonto
  module Harness
    # A real ontology file read end to end, and what reasoning over it gave, as measured (design §5 step 2).
    # Nothing here is a promise about reasoning over real files: the figures are reported, not judged.
    module RealFiles
      EVOLVE = "Evolve(deny: :all)"
      SOURCE = "file"
      IMPORTS = "#{NS::OWL}imports".freeze

      class SourceError < RunError; end

      FIELDS = %i[name sha256 bytes read refused triples distinct_triples text_values distinct_text_values canonical_bytes
                  read_seconds imports round_trip reasoned facts conflicts complete stopped_by reason_seconds spent failure].freeze

      # read: whether the reader read the file; refused: its refusal when it did not. canonical_bytes: the bytes
      # of the canonical text of the set. imports: the IRIs the file states with owl:imports; the harness hands
      # over no document for any of them. failure: the LibraryFailure when the library failed in a way it does
      # not name, while it read, while the set was measured or while it reasoned. A field that was not measured
      # is nil.
      Measurement = Data.define(*FIELDS) do
        def initialize(**given) = super(**FIELDS.to_h { |f| [f, nil] }, **given)
      end

      module_function

      # `sha256` is the digest the file must have; `reason` false measures the reading only. The harness names
      # no base for the file: it names its own or needs none, or the reader refuses it for want of one.
      def measure(path, sha256:, kb: KnowledgeBase.standard(sink: MemorySink.new), budget: Engine::DEFAULT_BUDGET,
                  reason: true)
        bytes = Harness.read_at(path, sha256: sha256, error: SourceError)
        m = { name: File.basename(path), sha256: sha256, bytes: bytes.bytesize, read: false, reasoned: false }
        t0 = Harness.clock
        out = Harness.guard do
          kb.load("file", text: bytes.force_encoding(Encoding::UTF_8), source: SOURCE, syntax: :rdfxml, evolve: EVOLVE, grant: kb.scale.first)
        end
        m[:read_seconds] = Harness.clock - t0
        return Measurement.new(**m, failure: out) if out.is_a?(LibraryFailure)
        return Measurement.new(**m, refused: Harness.refused(out.record, SOURCE)) unless out.effective

        m[:read] = true
        read = Harness.guard { m.merge(what_was_read(out.kb, m[:name])) }
        return Measurement.new(**m, failure: read) if read.is_a?(LibraryFailure)
        return Measurement.new(**read) unless reason

        t0 = Harness.clock
        reasoned = Harness.guard { what_reasoning_gave(out.kb.reason(facts: ["file"], budget: budget)) }
        read[:reason_seconds] = Harness.clock - t0
        return Measurement.new(**read, failure: reasoned) if reasoned.is_a?(LibraryFailure)

        Measurement.new(**read, **reasoned)
      end

      def what_reasoning_gave(closure)
        { reasoned: true, facts: closure.graph.size, conflicts: closure.conflicts.size, complete: closure.complete?,
          stopped_by: closure.incomplete, spent: closure.spent }
      end

      def what_was_read(kb, name)
        triples = kb.triples("file")
        texts = triples.map(&:last).grep(Literal)
        { triples: triples.size, distinct_triples: triples.uniq.size, text_values: texts.size,
          distinct_text_values: texts.uniq.size, canonical_bytes: kb.text("file").bytesize,
          imports: triples.select { |t| t[1] == IMPORTS }.map { |t| Harness.bounded(Terms.show(t[2]), 120) }.uniq,
          round_trip: RoundTrip.of_set(kb, "file", name: name) }
      end
    end
  end
end
