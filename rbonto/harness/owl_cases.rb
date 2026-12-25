# frozen_string_literal: true

require "digest"
require "rbonto"
require_relative "common"
require_relative "assignment"
require_relative "round_trip"

module Rbonto
  module Harness
    # The W3C OWL 2 test cases of the RL profile, run as a host would run them (design S2-5): each case is loaded
    # and reasoned over through the library's public interface, and what was observed is mapped to W3C's four
    # results by the table below. The cases and the expected results are W3C's; this runner and its table are
    # the author's.
    #
    # The manifest is one RDF/XML file. It is read whole from a path outside the repository, only at the sha256
    # the caller names, by the library's own RDF/XML reader.
    module OwlCases
      TEST = "http://www.w3.org/2007/OWL/testOntology#"
      TYPES = %w[PositiveEntailmentTest NegativeEntailmentTest ConsistencyTest InconsistencyTest].freeze
      EVOLVE = "Evolve(deny: :all)"
      SEMANTICS = "RDF-BASED"
      # The name the harness gives a text in a load. A refusal writes it before its line and its column.
      SOURCE = "document"
      # How many triples a report names for one case. The rest are counted, so no report holds a document.
      NAMED = 10

      class SourceError < RunError; end

      # What the design's §8 measured in the manifest. The harness holds the counts it takes from a manifest
      # against these before it runs a case; a difference is an error of the run.
      W3C_COUNTS = {
        cases: 91,
        types: { "ConsistencyTest" => 76, "PositiveEntailmentTest" => 30, "InconsistencyTest" => 14, "NegativeEntailmentTest" => 6 },
        rdfxml_premise: 86,
        rdfxml_premise_types: { "ConsistencyTest" => 75, "InconsistencyTest" => 11, "PositiveEntailmentTest" => 29,
                                "NegativeEntailmentTest" => 6 },
        direct_only: 2,
        status: { "Approved" => 70, "Proposed" => 4, nil => 17 },
        documents: { premise: 86, conclusion: 29, nonconclusion: 6, input: 3 }
      }.freeze

      # status: the local name of W3C's status of the case (Approved, Proposed), nil when the manifest states
      # none. input: the RDF/XML document a case gives as its input ontology. imports: [[IRI, RDF/XML text]].
      Case = Data.define(:iri, :identifier, :types, :status, :semantics, :premise, :conclusion, :nonconclusion,
                         :imports, :input, :functional_premise)

      # The manifest as read: its cases, how many triples it gave, and whether the canonical text of its set
      # read back at the same digest.
      Manifest = Data.define(:cases, :triples, :round_trip)

      # One RDF/XML document the manifest embeds. kind: :premise, :conclusion, :nonconclusion or :input (an
      # input ontology: a document a case imports, or the input of a case that has no premise).
      Document = Data.define(:case, :kind, :label, :text)
      # What reading one embedded document by itself gave: a refusal, or its triples and its round trip.
      DocumentRead = Data.define(:document, :refused, :triples, :round_trip, :failure) do
        def name = "#{Harness.bounded(document.case, 80)}, #{document.label}"
      end

      # question: :entailment (of the conclusion or non-conclusion) or :consistency (of the premise).
      # result: W3C's word. "True" for a consistency question means that the premise entails the inconsistent
      # ontology, that is, a conflict was found.
      # group: one of GROUPS. observed: what was observed, in one line. detail: the triples that were missing
      # or wrongly derived, or the conflicts behind the word, as lines for the report.
      Outcome = Data.define(:type, :question, :result, :group, :observed, :detail)
      # applicable: false for a case W3C marks for the Direct Semantics only. The library applies the rules to
      # RDF graphs, which is the RDF-Based Semantics, so such a case is run, named and counted apart.
      # failure: the LibraryFailure of a case in which the library failed in a way it does not name.
      # Of the closure, kept whatever word the case got (S2-5), and nil where there was none: facts, how many it
      # holds; stopped, why it stopped before its fixed point, nil too when it is complete; conflicts, the lines that
      # conflict_lines gives for them: one for each of the first ten, and one that counts the rest.
      Run = Data.define(:case, :outcomes, :seconds, :note, :applicable, :failure, :facts, :stopped, :conflicts) do
        def initialize(failure: nil, facts: nil, stopped: nil, conflicts: nil, **rest) = super
      end

      # What was observed -> W3C's word. The rows are tried in order and the first that applies gives the word.
      # Printed in the report (S2-5).
      RESULT_TABLE = [
        ["an input was refused: the premise, an imported document, or the document asked about; or the case gives " \
         "no RDF/XML of an imported document or of the document asked about", "Error"],
        ["a text value of an input has a datatype outside the supported map", "Error"],
        ["the conclusion asked about is derived; or, where consistency is asked, the closure holds a conflict", "True"],
        ["the closure stopped before its fixed point; or the search for an assignment of the blank nodes asked " \
         "about was cut short, and nothing asked about is known to be missing", "Error"],
        ["the closure is complete, and no row above applies", "Unknown"]
      ].freeze
      RESULT_NOTE = "False is never returned and \"consistent\" is never said: the harness does not establish " \
                    "the conditions of Theorem PR1 under which OWL 2 Conformance calls False safe."

      # W3C's answer for each test type: what OWL 2 Conformance says a checker should return. A consistency or
      # an inconsistency case is run as the entailment of the inconsistent ontology.
      ANSWER = { "PositiveEntailmentTest" => "True", "NegativeEntailmentTest" => "False", "ConsistencyTest" => "False",
                 "InconsistencyTest" => "True" }.freeze

      # The four groups of S2-5: W3C's answer reached; nothing found against W3C's answer; a MUST NOT broken;
      # not shown.
      GROUPS = %i[reached nothing_against breaks_must_not not_shown].freeze
      # Result -> group, per test type (S2-5's table). The harness never answers False.
      GROUP = {
        "PositiveEntailmentTest" => { "True" => :reached, "Unknown" => :not_shown, "Error" => :not_shown },
        "NegativeEntailmentTest" => { "True" => :breaks_must_not, "Unknown" => :nothing_against, "Error" => :not_shown },
        "ConsistencyTest" => { "True" => :breaks_must_not, "Unknown" => :nothing_against, "Error" => :not_shown },
        "InconsistencyTest" => { "True" => :reached, "Unknown" => :not_shown, "Error" => :not_shown }
      }.freeze

      module_function

      # The manifest at a path, accepted only at the digest named.
      def read_manifest(path, sha256:)
        bytes = Harness.read_at(path, sha256: sha256, error: SourceError)
        manifest_of(bytes.force_encoding(Encoding::UTF_8))
      end

      def cases_of(text) = manifest_of(text).cases

      # The manifest is loaded as a fact set of its own and read as triples. The harness names no base for it.
      # A manifest that is not read gives no case, so it is an error of the run.
      def manifest_of(text)
        out = Harness.guard do
          KnowledgeBase.new(sink: MemorySink.new).load("manifest", text: text, source: SOURCE, syntax: :rdfxml, evolve: EVOLVE)
        end
        raise SourceError, "the library failed while it read the manifest: #{out}" if out.is_a?(LibraryFailure)
        raise SourceError, "the manifest was refused: #{Harness.refused(out.record, SOURCE)}" unless out.effective

        triples = out.kb.triples("manifest")
        by_s = {}
        triples.each { |s, p, o| ((by_s[s] ||= {})[p] ||= []) << o }
        values = ->(node, name) { by_s.dig(node, name.include?(":") ? name : "#{TEST}#{name}") || [] }
        text_of = ->(node, name) { values.call(node, name).grep(Literal).first&.lexical }
        local = ->(terms) { terms.grep(String).map { |i| i.delete_prefix(TEST) } }
        cases = by_s.keys.select { |s| values.call(s, V::TYPE).include?("#{TEST}TestCase") }.map do |iri|
          imports = values.call(iri, "importedOntology").map do |o|
            [values.call(o, "importedOntologyIRI").first, text_of.call(o, "rdfXmlInputOntology")]
          end
          Case.new(iri: iri, identifier: text_of.call(iri, "identifier") || iri.to_s,
                   types: local.call(values.call(iri, V::TYPE)) & TYPES, status: local.call(values.call(iri, "status")).first,
                   semantics: local.call(values.call(iri, "semantics")).sort,
                   premise: text_of.call(iri, "rdfXmlPremiseOntology"),
                   conclusion: text_of.call(iri, "rdfXmlConclusionOntology"),
                   nonconclusion: text_of.call(iri, "rdfXmlNonConclusionOntology"),
                   imports: imports, input: text_of.call(iri, "rdfXmlInputOntology"),
                   functional_premise: !text_of.call(iri, "fsPremiseOntology").nil?)
        end
        Manifest.new(cases: cases.sort_by(&:identifier), triples: triples.size,
                     round_trip: RoundTrip.of_set(out.kb, "manifest", name: "the OWL manifest"))
      end

      # A case that names no semantics is taken as open to both.
      def applicable?(c) = c.semantics.empty? || c.semantics.include?(SEMANTICS)

      # --- the counts, held against the design's ------------------------------------

      def counts(cases)
        with_premise = cases.reject { |c| c.premise.nil? }
        by_type = ->(of) { of.flat_map(&:types).tally }
        { cases: cases.size, types: by_type.call(cases), rdfxml_premise: with_premise.size,
          rdfxml_premise_types: by_type.call(with_premise), direct_only: cases.count { |c| !applicable?(c) },
          status: cases.map(&:status).tally, documents: documents(cases).map(&:kind).tally }
      end

      # Raises when the counts taken from the manifest are not the expected ones; names each that differs.
      def check_counts(cases, expected = W3C_COUNTS)
        got = flat(counts(cases))
        want = flat(expected)
        differing = (got.keys | want.keys).reject { |k| got.fetch(k, 0) == want.fetch(k, 0) }
        return counts(cases) if differing.empty?

        raise SourceError, "the manifest gives other counts than the design's §8: " +
                           differing.map { |k| "#{k} #{got.fetch(k, 0)}, not #{want.fetch(k, 0)}" }.join("; ")
      end

      def flat(counts)
        counts.flat_map do |key, value|
          value.is_a?(Hash) ? value.map { |k, n| ["#{key} #{k.nil? ? '(none stated)' : k}:", n] } : [["#{key}:", value]]
        end.to_h
      end

      # --- the embedded documents, each read by itself -------------------------------

      def documents(cases)
        cases.flat_map do |c|
          own = { premise: ["premise", c.premise], conclusion: ["conclusion", c.conclusion],
                  nonconclusion: ["non-conclusion", c.nonconclusion], input: ["input ontology", c.input] }
          own.reject { |_, (_, text)| text.nil? }.map { |kind, (label, text)| Document.new(case: c.identifier, kind: kind, label: label, text: text) } +
            c.imports.each_with_index.reject { |(_, text), _| text.nil? }.map do |(_, text), i|
              Document.new(case: c.identifier, kind: :input, label: "imported ontology #{i + 1}", text: text)
            end
        end
      end

      # Every document the manifest embeds, read alone: whether it was refused, and whether the
      # canonical text of its set reads back at the same digest. The harness names no base for any of them.
      def read_documents(documents)
        documents.map do |d|
          got = Harness.guard do
            out = KnowledgeBase.new(sink: MemorySink.new).load("doc", text: d.text, source: SOURCE, syntax: :rdfxml, evolve: EVOLVE)
            if out.effective
              read = DocumentRead.new(document: d, refused: nil, triples: out.kb.triples("doc").size, round_trip: nil, failure: nil)
              read.with(round_trip: RoundTrip.of_set(out.kb, "doc", name: read.name))
            else
              DocumentRead.new(document: d, refused: Harness.refused(out.record, SOURCE), triples: nil, round_trip: nil, failure: nil)
            end
          end
          got.is_a?(LibraryFailure) ? DocumentRead.new(document: d, refused: nil, triples: nil, round_trip: nil, failure: got) : got
        end
      end

      # --- the cases -----------------------------------------------------------------

      # Runs the cases whose premise is RDF/XML. `kb` is a knowledge base holding the pinned sets; the harness
      # names its sink and its grants like any other host. `max_steps` bounds the search for an assignment of
      # the blank nodes of a document asked about.
      def run(cases, kb: KnowledgeBase.standard(sink: MemorySink.new), budget: Engine::DEFAULT_BUDGET,
              max_steps: Assignment::MAX_STEPS)
        cases.map { |c| run_case(c, kb, budget, max_steps) }
      end

      # One case. Whatever the library raises in it is caught for this case: each of its types gets Error and
      # the case is named apart as a defect of the library.
      def run_case(c, kb, budget, max_steps = Assignment::MAX_STEPS)
        applicable = applicable?(c)
        return Run.new(case: c, outcomes: [], seconds: nil, note: not_run_reason(c), applicable: applicable) if c.premise.nil? || c.types.empty?

        note = applicable ? nil : "marked by W3C for the #{Harness.bounded(c.semantics.join(' and '), 60)} semantics only"
        t0 = Harness.clock
        observed = Harness.guard { observe(c, kb, budget, max_steps) }
        seconds = Harness.clock - t0
        if observed.is_a?(LibraryFailure)
          outcomes = c.types.map { |type| outcome(type, "Error", "the library failed in a way it does not name") }
          observed = { outcomes: outcomes, failure: observed }
        end
        Run.new(case: c, seconds: seconds, note: note, applicable: applicable, **observed)
      end

      def not_run_reason(c)
        return "no premise: a profile-identification test only" if c.premise.nil? && !c.functional_premise
        return "the premise exists in functional-style syntax only" if c.premise.nil?

        "no entailment or consistency type"
      end

      # What a Run holds of what the library gave: the outcomes, and what is kept of the closure. All of it is taken
      # here, inside the guard. The premise and each document the case imports are loaded as sets of one status, each
      # handed over as a load of its own; the harness names no base for them.
      def observe(c, kb, budget, max_steps)
        sets = []
        refused = nil
        documents = [["premise", c.premise]] + c.imports.each_with_index.map { |(_, text), i| ["import#{i + 1}", text] }
        documents.each do |name, text|
          which = name == "premise" ? "the premise" : "the imported document #{name.delete_prefix('import')}"
          break refused = "the case gives no RDF/XML of #{which}" if text.nil?

          out = kb.load(name, text: text, source: SOURCE, syntax: :rdfxml, evolve: EVOLVE, grant: kb.scale.first)
          break refused = "#{which} was refused: #{Harness.refused(out.record, SOURCE)}" unless out.effective

          kb = out.kb
          sets << name
        end
        closure = refused ? nil : kb.reason(facts: sets, budget: budget)
        outcomes = c.types.map do |type|
          if refused then outcome(type, "Error", refused)
          elsif type.end_with?("EntailmentTest") then entailment(type, c, kb, closure, sets, max_steps)
          else consistency(type, kb, closure, sets)
          end
        end
        { outcomes: outcomes, facts: closure&.graph&.size, stopped: (stopped(closure) unless closure.nil? || closure.complete?),
          conflicts: closure && conflict_lines(closure.conflicts) }
      end

      def outcome(type, result, observed, detail = [])
        Outcome.new(type: type, question: type.end_with?("EntailmentTest") ? :entailment : :consistency, result: result,
                    group: GROUP.fetch(type).fetch(result), observed: observed, detail: detail)
      end

      # The rows of RESULT_TABLE, in order, where consistency is asked.
      def consistency(type, kb, closure, sets)
        bad = unsupported(closure, sets.flat_map { |s| kb.triples(s) })
        return outcome(type, "Error", "a text value has a datatype outside the supported map: #{bad}") if bad
        return outcome(type, "True", conflicts_of(closure), conflict_lines(closure.conflicts)) unless closure.conflicts.empty?
        return outcome(type, "Error", "the closure stopped before its fixed point: #{stopped(closure)}") unless closure.complete?

        outcome(type, "Unknown", "complete, no conflict")
      end

      # The rows of RESULT_TABLE, in order, where a conclusion or a non-conclusion is asked about. Its triples
      # without a blank node are looked up; for those that hold one an assignment is searched (Assignment).
      #
      # A conflict in the closure is named and gives no word here, as S2-5's table has it. An inconsistent premise does
      # entail any document, but the library derives nothing from a conflict (INV-2), and True for one would count a
      # conflict falsely found as an entailment reached.
      def entailment(type, c, kb, closure, sets, max_steps)
        positive = type.start_with?("Positive")
        word = positive ? "conclusion" : "non-conclusion"
        text = positive ? c.conclusion : c.nonconclusion
        return outcome(type, "Error", "the case gives no RDF/XML of the #{word}") if text.nil?

        side = KnowledgeBase.new(sink: MemorySink.new).load("asked", text: text, source: SOURCE, syntax: :rdfxml, evolve: EVOLVE)
        return outcome(type, "Error", "the #{word} was refused: #{Harness.refused(side.record, SOURCE)}") unless side.effective

        asked = side.kb.triples("asked").uniq
        bad = unsupported(closure, sets.flat_map { |s| kb.triples(s) } + asked)
        return outcome(type, "Error", "a text value has a datatype outside the supported map: #{bad}") if bad

        ground, open = asked.partition { |t| t.none?(Blank) }
        absent = ground.reject { |t| closure.holds?(t) }
        search = Assignment.search(closure.graph, open, max_steps: max_steps)
        found = what_was_asked(ground, open, absent, search)
        found += "; the closure holds #{conflicts_of(closure)}" unless closure.conflicts.empty?
        if absent.empty? && search.verdict == :found
          return outcome(type, "True", "the #{word} is derived: #{found}", triple_lines(asked, "derived: "))
        end
        # With every triple that can be looked up present, a search that was cut short leaves the question open.
        if absent.empty? && search.verdict == :cut_short
          return outcome(type, "Error", "whether the #{word} is derived is not known: #{found}")
        end

        missing = triple_lines(absent, "absent: ") + triple_lines(search.unplaced, "with no one assignment for its group: ")
        said = "the #{word} is not derived: #{found}"
        unless closure.complete?
          return outcome(type, "Error", "the closure stopped before its fixed point: #{stopped(closure)}; in what it holds, #{said}", missing)
        end

        outcome(type, "Unknown", "complete, #{said}", missing)
      end

      # What was found of a document asked about: of its triples without a blank node, how many are absent;
      # of those that hold one, whether an assignment exists. So a conclusion that is not derived has its
      # absent triples named, or is said to have those present and no assignment.
      def what_was_asked(ground, open, absent, search)
        without = if ground.empty? then "none"
                  elsif absent.empty? then "#{ground.size}, all in the closure"
                  else "#{ground.size}, of which #{absent.size} absent"
                  end
        with = case search.verdict
               when :found then "#{open.size}, all in the closure under one assignment of its #{Harness.count(blanks(open), 'blank node')}"
               when :cut_short then "#{open.size}, and the search for an assignment was cut short after #{Harness.count(search.steps, 'step')}"
               else "#{open.size}, of which #{search.unplaced.size} in groups that no one assignment puts in the closure"
               end
        "triples without a blank node: #{without}; triples that hold one: #{open.empty? ? 'none' : with}"
      end

      def blanks(triples) = triples.flatten.grep(Blank).uniq.size

      def triple_lines(triples, label)
        lines = triples.first(NAMED).map { |t| "#{label}#{Harness.bounded(Terms.show_triple(t), 240)}" }
        triples.size > NAMED ? lines << "and #{triples.size - NAMED} more, not listed" : lines
      end

      def conflict_lines(conflicts)
        lines = conflicts.first(NAMED).map do |c|
          from = c.premises.first(4).map { |t| Harness.bounded(Terms.show_triple(t), 240) }
          "#{c.rule}, from #{from.join(' and ')}#{c.premises.size > 4 ? " and #{c.premises.size - 4} more" : ''}"
        end
        conflicts.size > NAMED ? lines << "and #{conflicts.size - NAMED} more, not listed" : lines
      end

      def stopped(closure) = Harness.bounded(closure.incomplete.join("; "))

      def conflicts_of(closure)
        "#{Harness.count(closure.conflicts.size, 'conflict')}, by #{closure.conflicts.map(&:rule).uniq.sort.join(', ')}"
      end

      # The datatypes outside the supported map among the text values of the triples, or nil when there is none.
      def unsupported(closure, triples)
        bad = triples.flatten.grep(Literal).reject { |l| l.lang || closure.supported_datatype?(l.datatype) }
                     .map { |l| Harness.bounded(Terms.show(l.datatype), 120) }.uniq.sort
        return nil if bad.empty?

        bad.size > 5 ? "#{bad.first(5).join(', ')} and #{bad.size - 5} more" : bad.join(", ")
      end
    end
  end
end
