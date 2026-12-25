# frozen_string_literal: true

require "digest"
require "rbonto"
require_relative "common"
require_relative "ntriples"
require_relative "graph_compare"
require_relative "round_trip"
require_relative "sides_list"

module Rbonto
  module Harness
    # W3C's RDF/XML syntax test cases as a measurement of the RDF/XML reader (design §5 step 2). The reader
    # carries a declared part of the Recommendation. On which side of that part a case's document falls is said
    # by the list of sides (Sides), never by the reader's refusal: so a reader that wrongly refuses a document
    # inside its own declared set disagrees, and is not counted as having refused. The cases and expected graphs
    # are W3C's; this runner is the author's.
    #
    # The cases are files outside the repository. Each file is read only at the sha256 a committed list names
    # for it, and the manifest (Turtle) is read with patterns, since the library reads no Turtle.
    module RdfxmlCases
      HOME = "http://www.w3.org/2013/RDFXMLTests/"
      EVOLVE = "Evolve(deny: :all)"
      KINDS = { "TestXMLEval" => :must_read, "TestXMLNegativeSyntax" => :must_refuse }.freeze

      # What the design's §8 measured in the suite's manifest: the cases it lists in its entries. The harness
      # holds the counts it takes against these before it runs a case; a difference is an error of the run.
      W3C_COUNTS = { listed: 162, must_read: 122, must_refuse: 40 }.freeze

      class SourceError < RunError; end

      Case = Data.define(:name, :kind, :action, :result)
      # A case ready to run: its document, the graph W3C expects (nil for a document that must be refused) and
      # its line of the list of sides. Whatever can be an error of the run is met while these are made.
      Prepared = Data.define(:case, :text, :expected, :entry)
      # entry: the line of the list of sides. outcome: :agrees, :listed_outside (refused, as the list has the
      # document outside the declared set: counted apart in both kinds), :disagrees, or :undecided when the
      # comparison of two graphs ran out of steps. refused: the refusal, nil when the document was read.
      Run = Data.define(:case, :entry, :outcome, :refused, :triples, :detail, :round_trip, :failure) do
        # Refused as listed outside, but not as "outside": the reader gave another ground than the list's.
        def other_ground? = outcome == :listed_outside && refused.ground != :outside

        # Refused as outside, where the reader names another construct than the walker did.
        def other_construct?
          outcome == :listed_outside && refused.ground == :outside && !Sides.same_construct?(entry.construct, refused.not_carried)
        end
      end

      module_function

      # sha256 by relative path, from the committed list ("<sha256>  <path>" per line).
      def digests(list_path)
        name = File.basename(list_path)
        raise SourceError, "the list of digests #{name} is absent" unless File.file?(list_path)

        lines = File.readlines(list_path, chomp: true, encoding: "UTF-8").reject { |l| l.empty? || l.start_with?("#") }
        list = lines.to_h do |line|
          well = line.valid_encoding? && line.match(/\A(\h{64})\s+(\S.*)\z/)
          raise SourceError, "the list of digests #{name} has a line that is no digest and path" unless well

          [well[2], well[1]]
        end
        raise SourceError, "the list of digests #{name} names a file twice" unless list.size == lines.size

        list
      end

      def read_file(dir, relative, digests)
        want = digests[relative] or raise SourceError, "#{relative} is not in the list of digests"
        Harness.read_at(File.join(dir, relative), sha256: want, name: relative, error: SourceError).force_encoding(Encoding::UTF_8)
      end

      # Every file of the list, at its digest: none is absent and none has another. Returns how many.
      def verify(dir, digests)
        digests.each_key { |relative| read_file(dir, relative, digests) }.size
      end

      # The cases the manifest lists in mf:entries. An entry the manifest comments out is not a case.
      def cases(dir, digests)
        manifest = read_file(dir, "manifest.ttl", digests)
        listed = manifest[/mf:entries\s*\((.*?)\)\s*\./m, 1] or raise SourceError, "manifest.ttl has no mf:entries list"
        names = listed.lines.map(&:strip).reject { |l| l.start_with?("#") }.join(" ").scan(/<#([^>]+)>/).flatten
        defined = manifest.scan(/^<#([^>]+)> a rdft:(\w+);(.*?)(?=^#?<#|\z)/m).to_h { |name, kind, body| [name, [kind, body]] }
        names.map do |name|
          entry = defined[name] or raise SourceError, "manifest.ttl lists #{name} and does not define it"
          kind, body = entry
          c = Case.new(name: name, kind: KINDS.fetch(kind) { raise SourceError, "#{name} has the unknown type #{kind}" },
                       action: body[/mf:action\s+<([^>]+)>/, 1], result: body[/mf:result\s+<([^>]+)>/, 1])
          raise SourceError, "manifest.ttl names no document for #{name}" if c.action.nil?
          raise SourceError, "manifest.ttl names no expected graph for #{name}" if c.kind == :must_read && c.result.nil?

          c
        end
      end

      def counts(cases)
        { listed: cases.size, must_read: cases.count { |c| c.kind == :must_read }, must_refuse: cases.count { |c| c.kind == :must_refuse } }
      end

      # Raises when the counts taken from the suite's manifest are not the expected ones.
      def check_counts(cases, expected = W3C_COUNTS)
        got = counts(cases)
        differing = expected.reject { |key, n| got[key] == n }
        return got if differing.empty?

        raise SourceError, "the suite's manifest gives other counts than the design's §8: " +
                           differing.map { |key, n| "#{key} #{got[key]}, not #{n}" }.join("; ")
      end

      # The cases, each with its document, its expected graph and its side. `sides` is what Sides.read gives.
      # A count that differs, a file that is absent or has another digest, a case the list of sides does not
      # name and an expected graph that cannot be read are errors of the run, met here before a case is run.
      def prepare(dir, digests, sides, counts: W3C_COUNTS)
        listed = cases(dir, digests)
        check_counts(listed, counts)
        listed.map do |c|
          entry = sides[c.action] or raise SourceError, "the list of sides has no line for #{c.action}, the document of #{c.name}"
          Prepared.new(case: c, text: read_file(dir, c.action, digests), expected: c.kind == :must_read ? expected_graph(dir, c, digests) : nil,
                       entry: entry)
        end
      end

      def expected_graph(dir, c, digests)
        NTriples.read(read_file(dir, c.result, digests))
      rescue NTriples::Error => e
        raise SourceError, "the expected graph #{c.result} cannot be read as N-Triples: #{e.message}"
      end

      def run(prepared, kb: KnowledgeBase.new(sink: MemorySink.new), max_steps: GraphCompare::MAX_STEPS)
        prepared.map { |p| run_case(p, kb, max_steps) }
      end

      # One case. The library raising is no refusal and no reading: it is counted as a disagreement and named
      # as a failure the library does not name.
      def run_case(p, kb, max_steps = GraphCompare::MAX_STEPS)
        got = Harness.guard { observe(p, kb, max_steps) }
        return got unless got.is_a?(LibraryFailure)

        Run.new(case: p.case, entry: p.entry, outcome: :disagrees, refused: nil, triples: nil,
                detail: "the library failed in a way it does not name", round_trip: nil, failure: got)
      end

      # The base of a document is the IRI it is retrieved from (the suite's README, after RFC 3986 §5.1.3).
      def observe(p, kb, max_steps)
        c = p.case
        out = kb.load("doc", text: p.text, source: c.action, syntax: :rdfxml, evolve: EVOLVE, base: "#{HOME}#{c.action}")
        run = { case: c, entry: p.entry, refused: nil, triples: nil, round_trip: nil, failure: nil }
        unless out.effective
          refused = Harness.refused(out.record, c.action)
          outcome, detail = when_refused(c.kind, p.entry.side, refused)
          return Run.new(**run, outcome: outcome, detail: detail, refused: refused)
        end

        got = out.kb.triples("doc")
        run = run.merge(triples: got.uniq.size, round_trip: RoundTrip.of_set(out.kb, "doc", name: c.name))
        outcome, detail = when_read(c.kind, p.entry, got, p.expected, max_steps)
        Run.new(**run, outcome: outcome, detail: detail)
      end

      # The outcome of a document that was refused, by the side the list gives it.
      def when_refused(kind, side, refused)
        ground = refused.ground
        return [:disagrees, "refused by the load for a reason that is not its reader's"] if ground.nil?

        case side
        when :outside then [:listed_outside, "refused, as the list has it outside the declared set"]
        when :unreadable
          # The walker could not walk the document. The reader, on the same XML parser, calls that a fault, or
          # names the one construct the walker cannot see (Sides::READER_ONLY). Where W3C says the document must
          # be read, neither says anything for the reader: the parser they share may be what is wrong.
          if kind == :must_read then [:disagrees, "refused, and W3C says it must be read; the list has it unreadable"]
          elsif ground == :fault then [:agrees, "refused for a fault, as the list has it unreadable"]
          elsif ground == :outside && Sides::READER_ONLY.include?(refused.not_carried)
            [:agrees, "refused for a construct the XML parser does not read, as the list has it unreadable"]
          else [:disagrees, "refused on another ground than a fault, and the list has it unreadable"]
          end
        else
          if kind == :must_read then [:disagrees, "refused, and the list has it inside the declared set and W3C says it must be read"]
          elsif ground == :fault then [:agrees, "refused for a fault of the document"]
          else [:disagrees, "refused on another ground than a fault of the document, and the list has it inside the declared set"]
          end
        end
      end

      # The outcome of a document that was read. Only a document the list has inside the set and W3C says must
      # be read may be read: its graph is then held against W3C's, up to a one-to-one renaming of blank nodes.
      def when_read(kind, entry, got, want, max_steps)
        size = Harness.count(got.uniq.size, "triple")
        return [:disagrees, "read (#{size}), and the list has it outside the declared set, by #{entry.construct}"] if entry.side == :outside
        return [:disagrees, "read (#{size}), and the list has it unreadable"] if entry.side == :unreadable
        return [:disagrees, "read (#{size}), and W3C says it must be refused"] if kind == :must_refuse

        compared = GraphCompare.compare(got, want, max_steps: max_steps)
        case compared.verdict
        when :same then [:agrees, size]
        when :undecided then [:undecided, "the comparison of the two graphs stopped after #{Harness.count(compared.steps, 'step')}"]
        else
          hint = one_sided("only read", compared.only_in_first) + one_sided("only expected", compared.only_in_second)
          [:disagrees, ["read #{size}, W3C gives #{want.uniq.size}", *hint].join("; ")]
        end
      end

      # The triples without a blank node that one of two graphs lacks: two of them, and how many more there are.
      def one_sided(label, triples)
        lines = triples.first(2).map { |t| "#{label}: #{Harness.bounded(Terms.show_triple(t), 240)}" }
        triples.size > 2 ? lines << "#{label}: #{triples.size - 2} more" : lines
      end
    end
  end
end
