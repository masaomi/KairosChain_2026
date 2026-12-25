# frozen_string_literal: true

require_relative "common"
require_relative "owl_cases"
require_relative "rdfxml_cases"
require_relative "real_files"

module Rbonto
  module Harness
    # The report of a harness run, as Markdown. It reports what was observed (design S2-5): per test type the
    # four groups, each by W3C's word, and every case outside the first group named with W3C's status of it and
    # with what was missing or wrongly derived. It gives no pass rate and never adds the first two groups.
    #
    # It holds names of cases, counts, grounds, positions and single triples, and no document: whatever comes
    # from a document or a manifest is cut in length before it is written.
    module Report
      TYPE_NAMES = { "PositiveEntailmentTest" => "positive entailment", "NegativeEntailmentTest" => "negative entailment",
                     "ConsistencyTest" => "consistency", "InconsistencyTest" => "inconsistency" }.freeze
      GROUP_NAMES = { reached: "W3C's answer reached", nothing_against: "nothing found against W3C's answer",
                      breaks_must_not: "a MUST NOT broken", not_shown: "not shown" }.freeze
      STATUS = { "Approved" => "approved", "Proposed" => "proposed" }.freeze
      KIND_NAMES = { must_read: "must be read", must_refuse: "must be refused" }.freeze
      NO_EVIDENCE = "\"Nothing found against W3C's answer\" is no evidence of reasoning: a rule set that derived " \
                    "nothing would fill it."
      # The last line of a report. A text without it is not a whole report.
      LAST_LINE = "End of the report: every part above ran to its end."

      module_function

      # result: a Harness::Result, the whole of one run.
      def render(result)
        out = ["# rbonto: W3C's test cases and real files, as run", "",
               "One run of the harness beside the tests (`harness/README.md`). The report holds names of cases, counts, " \
               "grounds, positions and single triples, and no document.", ""]
        out.concat(ran_under_section(result.ran_under))
        out.concat(provisional_section(result))
        out.concat(found_section(result))
        out.concat(owl_section(result.owl))
        out.concat(failures_section(result))
        out.concat(documents_section(result))
        out.concat(round_trip_section(result))
        out.concat(rdfxml_section(result.rdfxml))
        out.concat(real_section(result.real, result.ran_under[:real]))
        out << LAST_LINE
        "#{out.join("\n").rstrip}\n"
      end

      # A name taken from a manifest, as the report shows it.
      def id(name) = Harness.bounded(name, 80)

      # W3C's status of a case: approved, proposed, or none stated.
      def status(c) = c.status.nil? ? "none stated" : STATUS.fetch(c.status) { Harness.bounded(c.status, 40) }

      def seconds(s) = s < 1 ? format("%.3f s", s) : format("%.1f s", s)

      # --- what the run ran under -------------------------------------------------

      def ran_under_section(u)
        pairs = ->(h) { h.map { |k, v| "#{k} #{v}" }.join(", ") }
        ["## What the run ran under", "",
         "- Commit and date, as the command line gave them: #{u[:commit]}, #{u[:date]}.",
         "- Kernel #{u[:kernel]}, Ruby #{u[:ruby]}, REXML #{u[:rexml]}, Prism #{u[:prism]}.",
         "- Budget of every closure#{u[:default_budget] ? ', the default of the library' : ''}: #{pairs.call(u[:budget])}.",
         "- Bounds of the reader: #{pairs.call(u[:limits])}. The harness names none in its loads, so these are the " \
         "reader's defaults.",
         "- The harness's own bounds: the search for an assignment of the blank nodes of a conclusion stops after " \
         "#{u[:search_steps]} steps, the comparison of two graphs after #{u[:compare_steps]}.",
         "- Pinned sets, at the digests they were loaded at: #{u[:pinned].map { |name, digest| "#{name} `#{digest}`" }.join(', ')}.",
         "- Times were measured on one machine, in this one run. They are not a benchmark. The time the XML parser, or the " \
         "reader itself, spends on a text within the bounds is not measured as such: a time to read is given for the real " \
         "files only.", "",
         "Every file of W3C's and every real file was read from outside the repository and accepted only at its sha256:", "",
         "- `#{u[:owl][:name]}` (#{u[:owl][:from]}): `#{u[:owl][:sha256]}`",
         "- the files of #{u[:suite][:from]}: #{u[:suite][:files]} files, each at the sha256 that the harness's list " \
         "`#{u[:suite][:list]}` names for it. That list has sha256 `#{u[:suite][:list_sha256]}`, and the suite's " \
         "`manifest.ttl` has `#{u[:suite][:manifest_sha256]}`. The archive itself (sha256 `#{u[:suite][:archive_sha256]}`, " \
         "as the design records it) is not read by the harness.",
         *u[:real].map { |name, source| "- `#{name}` (#{source[:from]}): `#{source[:sha256]}`" }, "",
         "What says on which side a case falls is the repository's own. This run held it to no sha256 (a test of the " \
         "repository does), and gives the ones it had:", "",
         "- the list of sides `#{u[:sides][:list]}`: `#{u[:sides][:list_sha256]}`; its walker `#{u[:sides][:walker]}`: " \
         "`#{u[:sides][:walker_sha256]}`. This run ran the walker over the #{u[:sides][:documents]} documents of the suite " \
         "and found the list to be what the walker gives. Who wrote the two, and what that context had seen, is in " \
         "`harness/sides/README.md`. The run reads no history, so it cannot say whether a side was changed after the " \
         "reader was first committed: the two digests are what to hold against a later run.", ""]
      end

      # What rests on the five answers the run's stand-in gave in the operator's place (design §7, P1 to P5).
      def provisional_section(result)
        entity = all_refusals(result).count { |r| r.not_carried == :entity_replacement }
        ["## What is provisional", "",
         "Five answers of the design were given by the run's stand-in, which answers in the operator's place during " \
         "a run, and they await the operator (design §7, P1 to P5). What rests on them here:", "",
         "- P1, the real files as a measurement: the section \"Real files\".",
         "- P2, the declared set of the reader, and W3C's RDF/XML cases as a measurement of it: the section on those " \
         "cases, and every refusal for a construct outside the declared set (ground :outside) in this report.",
         "- P3, the library's word for a complete closure with no conflict, `:conflict_free`: nothing. The harness " \
         "does not ask for that word; where this report says \"complete, no conflict\" it read the closure's conflicts " \
         "and whether it stopped.",
         "- P4, the list of sides: on which side of the declared set each RDF/XML case falls, and so every count of " \
         "that section.",
         "- P5, the entity rule (an entity whose replacement text holds \"<\" or \"&\" is refused by name): it is part " \
         "of the declared set. Refusals under it in this run: #{entity}.", ""]
      end

      # --- what the run found, in counts ------------------------------------------

      def all_refusals(result)
        (result.documents.map(&:refused) + result.rdfxml.map(&:refused) + result.real.map(&:refused)).compact
      end

      def all_round_trips(result)
        [result.manifest&.round_trip].compact + (result.documents + result.rdfxml + result.real).filter_map(&:round_trip)
      end

      # [what failed, LibraryFailure] for every failure the library does not name, wherever the run met it.
      def all_failures(result)
        result.owl.select(&:failure).map { |r| ["the OWL case #{id(r.case.identifier)}", r.failure] } +
          result.documents.select(&:failure).map { |d| ["the embedded document #{d.name}", d.failure] } +
          result.rdfxml.select(&:failure).map { |r| ["the RDF/XML case #{id(r.case.name)}", r.failure] } +
          result.real.select(&:failure).map { |m| ["the real file #{m.name}", m.failure] } +
          all_round_trips(result).select(&:failure).map { |c| ["the round trip of #{c.name}", c.failure] }
      end

      def found_section(result)
        counted, apart = result.owl.reject { |r| r.outcomes.empty? }.partition(&:applicable)
        broken = ->(runs) { runs.sum { |r| r.outcomes.count { |o| o.group == :breaks_must_not } } }
        trips = all_round_trips(result)
        real = result.real.map(&:name).join(" and ")
        other_ground = result.rdfxml.select(&:other_ground?)
        ["## What the run found, in counts", "",
         "Defects. Each is named in its section below:", "",
         "- a MUST NOT broken: #{broken.call(counted)}, and #{broken.call(apart)} among the cases marked for the Direct Semantics only",
         "- failures the library does not name: #{all_failures(result).size}",
         "- refusals among the #{result.documents.size} documents embedded in the OWL manifest, the manifest, #{real}: " \
         "#{result.documents.count(&:refused) + result.real.count(&:refused)}",
         "- canonical texts that did not read back at the same digest: #{trips.count { |c| !c.same }} of #{trips.size} checked",
         "- disagreements between the reader and W3C's RDF/XML cases: #{result.rdfxml.count { |r| r.outcome == :disagrees }}; " \
         "comparisons of graphs left undecided: #{result.rdfxml.count { |r| r.outcome == :undecided }}", "",
         "Differences that are named below and are not disagreements:", "",
         "- RDF/XML cases listed outside the declared set that the reader refused on another ground than :outside: " \
         "#{other_ground.size}, of which #{other_ground.count { |r| r.case.kind == :must_read }} are documents that must be " \
         "read (for those it is a wrong ground)",
         "- RDF/XML cases where the reader names another construct than the walker: #{result.rdfxml.count(&:other_construct?)}",
         "- real files whose counts of text values differ from the design's: " \
         "#{result.real.count { |m| text_values_differ?(m, result.ran_under[:real][m.name]) }}", "",
         "What the words alone do not show:", "",
         "- closures of OWL cases that stopped before their fixed point: #{cases_named(result.owl.select(&:stopped))}",
         *over_a_conflict(result.owl), ""]
      end

      # The cases that ask for an entailment and whose closure holds a conflict, with the conflicts.
      def over_a_conflict(runs)
        of = runs.select { |r| r.conflicts&.any? && r.outcomes.any? { |o| o.question == :entailment } }
        ["- cases that ask for an entailment and whose premise closed with a conflict: #{of.size}. An inconsistent premise entails any " \
         "document. The library derives nothing from a conflict, so the word of such a case is that of what was derived"] +
          of.sort_by { |r| r.case.identifier }.map { |r| "  - #{id(r.case.identifier)}: #{r.conflicts.join('; ')}" }
      end

      # How many, and which.
      def cases_named(runs) = "#{runs.size}#{runs.empty? ? '' : " (#{runs.map { |r| id(r.case.identifier) }.sort.join(', ')})"}"

      # --- OWL 2 RL test cases ---------------------------------------------------

      def owl_section(runs)
        with_premise, skipped = runs.partition { |r| !r.outcomes.empty? }
        ran, other_semantics = with_premise.partition(&:applicable)
        by_status = runs.map { |r| status(r.case) }.tally.sort.map { |word, n| "#{word} #{n}" }.join(", ")
        lines = ["## OWL 2 test cases of the RL profile", "",
                 "The manifest holds #{runs.size} cases (W3C's status of them: #{by_status}). #{with_premise.size} have a " \
                 "premise in RDF/XML and were run; #{skipped.size} were not run and are named at the end of this section. " \
                 "The library applies the rules to RDF graphs, which in W3C's terms is the RDF-Based Semantics: " \
                 "#{other_semantics.size} of the cases run are marked by W3C for the Direct Semantics only. They were run " \
                 "and are named and counted apart, so the table of groups counts #{ran.size} cases.", "",
                 "What was observed, and W3C's word for it (OWL 2 Conformance: True, False, Unknown, Error). The rows are " \
                 "tried in order, and the first that applies gives the word:", "",
                 "| | Observed | W3C's word |", "|---|---|---|"]
        OwlCases::RESULT_TABLE.each_with_index { |(observed, word), i| lines << "| #{i + 1} | #{observed} | #{word} |" }
        lines << "" << "A conclusion is derived when one assignment of its blank nodes to terms of the closure puts every " \
                       "one of its triples in the closure. #{OwlCases::RESULT_NOTE} A case in which the library failed in " \
                       "a way it does not name gets Error for each of its types, whatever else was observed, and is named apart."
        outcomes = ran.flat_map { |r| r.outcomes.map { |o| [r, o] } }
        lines << "" << "Per test type, the four groups, each by W3C's word:" << "" <<
          "| Test type, W3C's answer | cases | #{GROUP_NAMES[:reached]} | #{GROUP_NAMES[:nothing_against]} | " \
          "#{GROUP_NAMES[:breaks_must_not]} | not shown, Unknown | not shown, Error |" << "|---|---|---|---|---|---|---|"
        OwlCases::TYPES.each do |type|
          of = outcomes.select { |_, o| o.type == type }
          # A cell S2-5's table leaves empty holds a dash: no result of this type can fall in it.
          cell = lambda do |group, word|
            next "—" unless OwlCases::GROUP.fetch(type).fetch(word) == group

            "#{word} #{of.count { |_, o| o.group == group && o.result == word }}"
          end
          lines << "| #{TYPE_NAMES.fetch(type)}, #{OwlCases::ANSWER.fetch(type)} | #{of.size} | #{cell.call(:reached, 'True')} | " \
                   "#{cell.call(:nothing_against, 'Unknown')} | #{cell.call(:breaks_must_not, 'True')} | " \
                   "#{cell.call(:not_shown, 'Unknown')} | #{cell.call(:not_shown, 'Error')} |"
        end
        lines << "" <<
          "- The first two groups are never added. #{NO_EVIDENCE}" <<
          "- The counts of the types overlap: a case can have two types, so the rows add up to more than the " \
          "#{ran.size} cases." <<
          "- For positive entailment and inconsistency, True is \"W3C's answer reached\", and Unknown and Error are \"not " \
          "shown\". For negative entailment and consistency, True is \"a MUST NOT broken\", Unknown is \"nothing found " \
          "against W3C's answer\" and Error is \"not shown\". A dash marks a cell no result of the type can fall in."
        of_group = ->(group) { outcomes.select { |_, o| o.group == group } }
        lines.concat(named(of_group.call(:breaks_must_not), "### A MUST NOT broken"))
        lines.concat(named(of_group.call(:not_shown), "### Not shown"))
        lines.concat(named(of_group.call(:nothing_against), "### Nothing found against W3C's answer (Unknown)", NO_EVIDENCE))
        lines << "" << "### Cases marked by W3C for the Direct Semantics only (#{other_semantics.size}; run, and not counted above)" << ""
        lines << "None." if other_semantics.empty?
        other_semantics.sort_by { |r| r.case.identifier }.each do |r|
          lines << "- #{id(r.case.identifier)} (W3C's status: #{status(r.case)})"
          r.outcomes.each do |o|
            lines << "  - #{TYPE_NAMES.fetch(o.type)}, #{o.result} (#{GROUP_NAMES.fetch(o.group)}): #{o.observed}"
            o.detail.each { |d| lines << "    - #{d}" }
          end
        end
        lines << "" << "### Cases not run (#{skipped.size})" << ""
        lines << "None." if skipped.empty?
        skipped.each { |r| lines << "- #{id(r.case.identifier)} (W3C's status: #{status(r.case)}): #{r.note}" }
        lines << ""
      end

      # Every case of a group, with W3C's status of it and with what was missing or wrongly derived. Cases of
      # one type that were observed alike, with nothing more to say of each, share a line by status.
      def named(pairs, title, note = nil)
        lines = ["", title, ""]
        lines << note << "" if note
        return lines << "None." if pairs.empty?

        pairs.group_by { |_, o| o.type }.sort_by { |type, _| OwlCases::TYPES.index(type) }.each do |type, of|
          alike = of.size > 1 && of.map { |_, o| [o.result, o.observed] }.uniq.size == 1 && of.all? { |_, o| o.detail.empty? }
          unless alike
            of.sort_by { |r, _| r.case.identifier }.each do |r, o|
              lines << "- #{id(r.case.identifier)} (#{TYPE_NAMES.fetch(type)}; W3C's status: #{status(r.case)}; #{o.result}): #{o.observed}"
              o.detail.each { |d| lines << "  - #{d}" }
            end
            next
          end
          lines << "- #{TYPE_NAMES.fetch(type)}, #{of.size} cases, each #{of.first.last.result}: #{of.first.last.observed}"
          of.group_by { |r, _| status(r.case) }.sort.each do |word, rs|
            lines << "  - W3C's status #{word} (#{rs.size}): #{rs.map { |r, _| id(r.case.identifier) }.sort.join(', ')}"
          end
        end
        lines
      end

      # A case in which the library raised is named apart, as a defect of the library (S2-5).
      def failures_section(result)
        failures = all_failures(result)
        lines = ["## Failures the library does not name", "",
                 "Where the library raised an error in place of a result or a refusal, the error was caught for that one " \
                 "case or document, and the run went on. Each is a defect of the library, unless the place of the raise " \
                 "is under `harness/`: then it is the harness's own.", ""]
        lines << "None." if failures.empty?
        failures.each { |what, failure| lines << "- #{what}: #{failure}" }
        lines << ""
      end

      # --- the documents read whole, and the round trip ---------------------------

      def documents_section(result)
        kinds = { premise: "premises", conclusion: "conclusions", nonconclusion: "non-conclusions", input: "input ontologies" }
        tally = result.documents.map { |d| d.document.kind }.tally
        embedded = "#{result.documents.size} documents embedded in the OWL manifest (#{kinds.filter_map { |k, name| "#{tally[k]} #{name}" if tally[k] }.join(', ')})"
        files = result.real.map { |m| "`#{m.name}`" }.join(" or ")
        refused = result.documents.select(&:refused).map { |d| [d.name, d.refused] } +
                  result.real.select(&:refused).map { |m| ["`#{m.name}`", m.refused] }
        lines = ["## Refusals among the documents read whole", ""]
        if refused.empty?
          lines << "The reader refused none of the #{embedded}, nor the manifest, #{files}. The harness named no base for " \
                   "any of them, and none was refused for want of one."
        else
          lines << "The reader refused #{refused.size} among the #{embedded}, the manifest, #{files}. The harness named " \
                   "no base for any of them. Each refusal is a defect:" << ""
          refused.each { |name, refusal| lines << "- #{name}: #{refusal}" }
        end
        failed = result.documents.count(&:failure) + result.real.count { |m| m.failure && !m.read }
        lines << "" << "#{failed} of them were neither read nor refused: the library failed in a way it does not name." if failed.positive?
        read = result.documents.filter_map(&:triples)
        lines << "" << "The #{read.size} embedded documents that were read gave #{read.sum} triples in all. Nothing here holds that number " \
                       "against another. Where two runs read the same documents, a change of it is a change of what the reader gives."
        lines << ""
      end

      def round_trip_section(result)
        trips = all_round_trips(result)
        failed = trips.reject(&:same)
        read = result.rdfxml.count(&:round_trip)
        lines = ["## Round trip of canonical text", "",
                 "For every set the run loaded from RDF/XML and that was read, the canonical text of the set was loaded " \
                 "again as DSL text under the set's digest. Checked: #{trips.size} sets: the manifest, " \
                 "#{result.documents.count(&:round_trip)} documents embedded in it, #{result.real.count(&:round_trip)} real " \
                 "files, and the #{read} documents of W3C's RDF/XML cases that the reader read.", ""]
        if failed.empty?
          lines << "All #{trips.size} read back at the same digest."
        else
          lines << "#{failed.size} of the #{trips.size} did not read back at the same digest. Each is a defect:" << ""
          failed.each { |c| lines << "- #{id(c.name)}: #{c.failure || c.detail}" }
        end
        lines << ""
      end

      # --- RDF/XML syntax test cases ---------------------------------------------

      def rdfxml_section(runs)
        lines = ["## W3C's RDF/XML syntax test cases, as a measurement of the reader (provisional: P2, P4)", "",
                 "The reader carries a declared part of RDF 1.1 XML Syntax and refuses the rest by name. #{runs.size} cases " \
                 "are listed in the entries of the suite's manifest. On which side of the declared part a document falls " \
                 "is taken from the list of sides, which a walker that is not the reader made, and never from the reader's " \
                 "refusal. The base the harness named for a document is the address the suite's README gives it: " \
                 "`#{RdfxmlCases::HOME}` followed by its path.", "",
                 "| Kind | cases | listed inside | listed outside | listed unreadable |", "|---|---|---|---|---|"]
        KIND_NAMES.each do |kind, name|
          of = runs.select { |r| r.case.kind == kind }
          lines << "| a document that #{name} | #{of.size} | #{%i[inside outside unreadable].map { |s| of.count { |r| r.entry.side == s } }.join(' | ')} |"
        end
        lines << "" << "| Kind | cases | agrees | refused as listed outside | disagrees | comparison undecided |" << "|---|---|---|---|---|---|"
        KIND_NAMES.each do |kind, name|
          of = runs.select { |r| r.case.kind == kind }
          count = ->(outcome) { of.count { |r| r.outcome == outcome } }
          lines << "| a document that #{name} | #{of.size} | #{count.call(:agrees)} | #{count.call(:listed_outside)} | " \
                   "#{count.call(:disagrees)} | #{kind == :must_read ? count.call(:undecided) : '—'} |"
        end
        lines << "" <<
          "- Listed inside, must be read: it agrees when the graph read equals W3C's N-Triples up to a one-to-one " \
          "renaming of blank nodes. Anything else disagrees." <<
          "- Listed inside, must be refused: it agrees when the reader refused it for a fault of the document (ground " \
          ":fault). A refusal on another ground, or a reading, disagrees." <<
          "- Listed outside, either kind: a refusal agrees with the list and is counted apart, as \"refused as listed " \
          "outside\", because W3C's own ground did not decide the case. A reading disagrees." <<
          "- Listed unreadable, must be refused: a refusal for a fault agrees, and so does a refusal for a name the XML " \
          "parser does not read (the walker shares that parser). Listed unreadable, must be read: it disagrees, for " \
          "nothing shows that the document and not the parser is at fault." <<
          "- A refusal by the load that is not its reader's disagrees, on whatever side the document is listed." <<
          "- A disagreement is a defect. An undecided comparison is neither agreement nor disagreement."
        bad = runs.select { |r| r.outcome == :disagrees }
        lines << "" << "### Disagreements" << ""
        lines << "None." if bad.empty?
        bad.each do |r|
          whose = r.refused && (r.refused.ground ? ". The reader's refusal: #{r.refused}" : ". The load's refusal: #{r.refused}")
          lines << "- #{case_name(r)}: #{r.detail}#{whose}#{r.failure ? ": #{r.failure}" : ''}"
        end
        undecided = runs.select { |r| r.outcome == :undecided }
        lines << "" << "### Comparisons left undecided" << ""
        lines << "None." if undecided.empty?
        undecided.each { |r| lines << "- #{case_name(r)}: #{r.detail}" }
        lines.concat(other_grounds(runs)).concat(other_constructs(runs)).concat(refusals_by_ground(runs)) << ""
      end

      def case_name(run)
        listed = run.entry.side == :outside ? "listed outside, by the walker's `#{run.entry.construct}`" : "listed #{run.entry.side}"
        "#{id(run.case.name)} (#{KIND_NAMES.fetch(run.case.kind)}; #{listed})"
      end

      def other_grounds(runs)
        of = runs.select(&:other_ground?)
        wrong = of.count { |r| r.case.kind == :must_read }
        lines = ["", "### Refused as listed outside, on another ground than :outside", "",
                 "The list has these documents outside the declared set, and the reader refused them, but not as outside " \
                 "the set. For a document that must be read that is a wrong ground, since W3C says the document has no " \
                 "fault: #{wrong} of the #{of.size} below. A document that must be refused has a fault, and may be refused " \
                 "for it before the construct outside the set is met.", ""]
        lines << "None." if of.empty?
        of.each { |r| lines << "- #{case_name(r)}: #{r.refused}" }
        lines
      end

      def other_constructs(runs)
        of = runs.select(&:other_construct?)
        lines = ["", "### Refused as listed outside, where the reader names another construct than the walker", "",
                 "The walker names the first construct outside the set in the order of the document; the reader names the " \
                 "one it met first. The two sets of names are set beside each other by one table of the harness " \
                 "(`Sides::NAMES`). A difference is reported here and is not a disagreement: the document is outside the " \
                 "set by either name.", ""]
        lines << "None." if of.empty?
        of.each do |r|
          lines << "- #{id(r.case.name)} (#{KIND_NAMES.fetch(r.case.kind)}): the walker names `#{r.entry.construct}`; the reader " \
                   "names `#{r.refused.not_carried}`#{r.refused.position ? " at #{r.refused.position}" : ''}"
        end
        lines
      end

      # Every refusal, with its ground: the design asks that each be named.
      def refusals_by_ground(runs)
        lines = ["", "### Every refusal, by its ground", ""]
        by = runs.select(&:refused).group_by { |r| [r.refused.ground, r.refused.not_carried || r.refused.bound] }
        lines << "None." if by.empty?
        by.sort_by { |(ground, named), rs| [ground.to_s, -rs.size, named.to_s] }.each do |(ground, named), rs|
          words = ground == :outside ? ": #{RDFXML::NOT_CARRIED.fetch(named, named.to_s)}" : ""
          on = ground ? "ground :#{ground}" : "no ground of a reader"
          lines << "- #{on}#{named ? " (`#{named}`#{words})" : ''}: #{rs.size}"
          lines << "  - #{rs.map { |r| id(r.case.name) + (r.case.kind == :must_refuse ? ' (must be refused)' : '') }.sort.join(', ')}"
        end
        lines
      end

      # --- real files ---------------------------------------------------------------

      def text_values_differ?(m, source)
        walker = source && source[:walker]
        !walker.nil? && !m.text_values.nil? && [m.text_values, m.distinct_text_values] != [walker[:text_values], walker[:distinct_text_values]]
      end

      def real_section(measurements, sources)
        bound = RDFXML::DEFAULT_LIMITS.max_canonical_bytes
        lines = ["## Real files, read end to end (measurements; provisional: P1)", "",
                 "What reasoning over a file gave is reported as measured. Nothing is promised about reasoning over real " \
                 "files. The harness named no base for a file: each names its own or needs none, or it is refused for " \
                 "want of one. The harness handed over no document for an `owl:imports`.", ""]
        measurements.each do |m|
          lines << "### #{m.name}" << "" << "- #{m.bytes} bytes; sha256 `#{m.sha256}`."
          lines.concat(m.triples ? what_was_read(m, sources[m.name], bound) : [not_measured(m)]) << ""
        end
        lines
      end

      def not_measured(m)
        return "- Not read: the reader refused it after #{seconds(m.read_seconds)}, #{m.refused}. A defect." if m.refused

        "- #{m.read ? 'Read, and not measured' : 'Not read'}: the library failed in a way it does not name, #{m.failure}."
      end

      def what_was_read(m, source, bound)
        imports = if m.imports.empty? then "the file states none."
                  else "the file states #{m.imports.size} (#{m.imports.first(5).join(', ')}), and no load satisfied one: the " \
                       "closure answers for the file alone."
                  end
        trip = if m.round_trip.same then "the canonical text read back at the same digest."
               else "the canonical text did not read back at the same digest (#{m.round_trip.failure || m.round_trip.detail}). A defect."
               end
        ["- Read in #{seconds(m.read_seconds)}: #{m.triples} triples, of which #{m.distinct_triples} distinct.",
         "- Canonical text of the set: #{m.canonical_bytes} bytes, beside the bound of #{bound} bytes " \
         "(#{bound / (1024 * 1024)} MiB) on what a reader gives.",
         "- Text values: #{m.text_values}, of which #{m.distinct_text_values} distinct. #{beside_the_walker(m, source)}",
         "- `owl:imports`: #{imports}", "- Round trip: #{trip}", reasoning(m)]
      end

      def beside_the_walker(m, source)
        walker = source && source[:walker]
        return "The design gives no count for this file." if walker.nil?

        "The design's §8 has #{walker[:text_values]}, of which #{walker[:distinct_text_values]} distinct, counted by a walker " \
          "that is not the reader: #{text_values_differ?(m, source) ? 'a difference' : 'the same'}."
      end

      def reasoning(m)
        return "- Reasoning: the library failed in a way it does not name after #{seconds(m.reason_seconds)}, #{m.failure}." if m.failure
        return "- Reasoning: not run." unless m.reasoned

        closure = m.complete ? "the closure completed" : "the closure stopped (#{Harness.bounded(m.stopped_by.join('; '))})"
        "- Reasoning under the budget above: #{m.facts} facts and #{Harness.count(m.conflicts, 'conflict')} in #{seconds(m.reason_seconds)}; " \
          "#{closure}. Counted against the budget: #{m.spent.map { |k, v| "#{k} #{v}" }.join(', ')}."
      end
    end
  end
end
