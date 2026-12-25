# frozen_string_literal: true

require_relative "test_helper"
require "delegate"
require "minitest/mock"
require "tmpdir"
require_relative "fixtures/harness_world"
require_relative "../harness/run"

# Author's tests of the harness (design S2-5). Every manifest, document and expected graph below was written by
# the author for the test; none is W3C's, and no test reads a file the harness run reads. They test that the
# harness reports what was observed and sorts it as the design says. What the library does on W3C's own cases is
# in the harness's report, not here. The instruments of the harness have their tests in
# test_harness_instruments.rb.
class TestHarness < Minitest::Test
  include HarnessWorld

  H = Rbonto::Harness
  POS = "PositiveEntailmentTest"
  NEG = "NegativeEntailmentTest"
  CON = "ConsistencyTest"
  INC = "InconsistencyTest"

  def run_cases(*cases, extra: "", **opts)
    runs = H::OwlCases.run(H::OwlCases.cases_of(manifest(*cases, extra: extra)), **opts)
    runs.to_h { |r| [r.case.identifier, r] }
  end

  def outcome(run, type) = run.outcomes.find { |o| o.type == type }
  def said(run, type) = outcome(run, type).then { |o| [o.result, o.group] }
  def budget(**counts) = Rbonto::Engine::Budget.new(**Rbonto::Engine::DEFAULT_BUDGET.to_h.merge(counts))

  def premise(body = SUB) = { rdfXmlPremiseOntology: ontology(body) }
  def concluding(body, premise = SUB) = { rdfXmlPremiseOntology: ontology(premise), rdfXmlConclusionOntology: ontology(body) }
  def not_concluding(body, premise = SUB) = { rdfXmlPremiseOntology: ontology(premise), rdfXmlNonConclusionOntology: ontology(body) }

  # --- the four groups (S2-5's table) ------------------------------------------------

  def test_each_word_falls_in_the_group_the_table_of_s2_5_gives_it_and_false_is_no_word_of_the_harness
    assert_equal({ "True" => :reached, "Unknown" => :not_shown, "Error" => :not_shown }, H::OwlCases::GROUP[POS])
    assert_equal({ "True" => :breaks_must_not, "Unknown" => :nothing_against, "Error" => :not_shown }, H::OwlCases::GROUP[NEG])
    assert_equal({ "True" => :breaks_must_not, "Unknown" => :nothing_against, "Error" => :not_shown }, H::OwlCases::GROUP[CON])
    assert_equal({ "True" => :reached, "Unknown" => :not_shown, "Error" => :not_shown }, H::OwlCases::GROUP[INC])
    assert_equal %i[reached nothing_against breaks_must_not not_shown], H::OwlCases::GROUPS
    assert_equal %w[Error Error True Error Unknown], H::OwlCases::RESULT_TABLE.map(&:last), "the rows, in the order they are tried"
  end

  def test_a_conclusion_that_is_derived_reaches_w3c_s_answer_and_its_premise_is_not_called_consistent
    run = run_cases(owl_case("pos", [POS, CON], concluding('<e:D rdf:about="#a"/>')))["pos"]
    assert_equal ["True", :reached], said(run, POS)
    assert_equal "the conclusion is derived: triples without a blank node: 1, all in the closure; triples that hold one: none",
                 outcome(run, POS).observed
    assert_equal ["Unknown", :nothing_against], said(run, CON)
    assert_equal "complete, no conflict", outcome(run, CON).observed
  end

  def test_a_conclusion_that_is_not_derived_is_not_shown_and_its_absent_triples_are_named
    run = run_cases(owl_case("far", [POS], concluding('<e:D rdf:about="#a"/><e:Z rdf:about="#a"/>')))["far"]
    o = outcome(run, POS)
    assert_equal ["Unknown", :not_shown], [o.result, o.group]
    assert_equal "complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: none",
                 o.observed
    assert_equal ["absent: T(<http://example.org/h#a>, rdf:type, <#{E}Z>)"], o.detail
  end

  def test_a_blank_node_asked_about_stands_for_something
    some = '<rdf:Description><rdf:type rdf:resource="#D"/></rdf:Description>'
    none = '<e:C rdf:about="#a"/><rdf:Description><rdf:type rdf:resource="#Z"/><e:p rdf:resource="#a"/></rdf:Description>'
    runs = run_cases(owl_case("some", [POS], concluding(some)), owl_case("none", [POS], concluding(none)))
    assert_equal ["True", :reached], said(runs["some"], POS)
    assert_includes outcome(runs["some"], POS).observed, "triples that hold one: 1, all in the closure under one assignment of its 1 blank node"
    o = outcome(runs["none"], POS)
    assert_equal ["Unknown", :not_shown], [o.result, o.group]
    assert_equal "complete, the conclusion is not derived: triples without a blank node: 1, all in the closure; " \
                 "triples that hold one: 2, of which 2 in groups that no one assignment puts in the closure", o.observed
    assert_equal ["with no one assignment for its group: T(_:asked#g:1, rdf:type, <#{E}Z>)",
                  "with no one assignment for its group: T(_:asked#g:1, <#{E}p>, <http://example.org/h#a>)"], o.detail
  end

  def test_a_non_conclusion_not_derived_is_nothing_found_against_w3c_and_one_derived_breaks_a_must_not
    runs = run_cases(owl_case("neg", [NEG], not_concluding('<e:Z rdf:about="#a"/>')), owl_case("bad", [NEG], not_concluding('<e:D rdf:about="#a"/>')))
    assert_equal ["Unknown", :nothing_against], said(runs["neg"], NEG)
    assert_equal ["absent: T(<http://example.org/h#a>, rdf:type, <#{E}Z>)"], outcome(runs["neg"], NEG).detail
    bad = outcome(runs["bad"], NEG)
    assert_equal ["True", :breaks_must_not], [bad.result, bad.group]
    assert_equal ["derived: T(<http://example.org/h#a>, rdf:type, <#{E}D>)"], bad.detail, "what was wrongly derived is named"
  end

  def test_a_conflict_is_true_whatever_w3c_expects_and_no_conflict_falls_short_of_an_inconsistency
    runs = run_cases(owl_case("inc", [INC], premise(CLASH)), owl_case("con", [CON], premise(CLASH)), owl_case("quiet", [INC], premise))
    assert_equal ["True", :reached], said(runs["inc"], INC)
    con = outcome(runs["con"], CON)
    assert_equal ["True", :breaks_must_not, "1 conflict, by cax-dw"], [con.result, con.group, con.observed]
    assert_equal 1, con.detail.size
    assert_match(/\Acax-dw, from T\(.*\) and T\(.*\) and T\(.*\)\z/, con.detail.first, "the rule and the facts it met")
    assert_equal ["Unknown", :not_shown], said(runs["quiet"], INC), "a complete closure that shows nothing is not W3C's answer here"
  end

  def test_a_refused_input_a_datatype_outside_the_map_and_a_stopped_closure_are_errors_and_not_shown
    odd = '<rdf:Description rdf:about="#a"><e:p rdf:datatype="http://example.org/dt">v</e:p></rdf:Description>'
    runs = run_cases(
      owl_case("refused", [CON], premise('<e:C rdf:about="#a" e:p="v"/>')),
      owl_case("datatype", [CON], premise(odd)),
      owl_case("asked", [POS], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlConclusionOntology: "<not-rdf/>" }),
      owl_case("asked-dt", [NEG], not_concluding(odd)),
      owl_case("nothing", [POS], premise),
      owl_case("premise-dt", [POS], concluding('<e:D rdf:about="#a"/>', SUB + odd)),
      owl_case("import-dt", [CON, POS], concluding('<e:D rdf:about="#a"/>').merge(importedOntology: "http://example.org/case/odd")),
      owl_case("import-none", [CON, POS], concluding('<e:D rdf:about="#a"/>').merge(importedOntology: "http://example.org/case/none")),
      extra: %(<owl:Thing rdf:about="http://example.org/case/odd"><test:rdfXmlInputOntology>#{esc(ontology(odd))}</test:rdfXmlInputOntology></owl:Thing>) +
             '<owl:Thing rdf:about="http://example.org/case/none"/>'
    )
    outside_the_map = ["Error", "a text value has a datatype outside the supported map: <http://example.org/dt>"]
    assert_equal outside_the_map, outcome(runs["premise-dt"], POS).then { |o| [o.result, o.observed] }, "in the premise of an entailment, though its conclusion is derived"
    [CON, POS].each do |type|
      assert_equal outside_the_map, outcome(runs["import-dt"], type).then { |o| [o.result, o.observed] }, "in an imported document, #{type}"
    end
    [CON, POS].each do |type|
      assert_equal ["Error", "the case gives no RDF/XML of the imported document 1"], outcome(runs["import-none"], type).then { |o| [o.result, o.observed] }
    end
    refused = outcome(runs["refused"], CON)
    assert_equal ["Error", :not_shown], [refused.result, refused.group]
    assert_match(/\Athe premise was refused: ground :outside \(property_attribute\) at line 1, column \d+: not carried by this reader: a property attribute/,
                 refused.observed)
    assert_equal ["Error", "a text value has a datatype outside the supported map: <http://example.org/dt>"],
                 [outcome(runs["datatype"], CON).result, outcome(runs["datatype"], CON).observed]
    assert_match(/\Athe conclusion was refused: ground :fault at line 1, column 1: /, outcome(runs["asked"], POS).observed)
    assert_equal ["Error", :not_shown], said(runs["asked-dt"], NEG), "a datatype outside the map in the document asked about"
    assert_equal ["Error", "the case gives no RDF/XML of the conclusion"], [outcome(runs["nothing"], POS).result, outcome(runs["nothing"], POS).observed]

    stopped = run_cases(owl_case("stop", [CON, POS, NEG], concluding('<e:Z rdf:about="#a"/>').merge(rdfXmlNonConclusionOntology: ontology('<e:Z rdf:about="#a"/>'))),
                        budget: budget(max_facts: 10))["stop"]
    assert_equal [["Error", :not_shown]] * 3, [CON, POS, NEG].map { |t| said(stopped, t) }
    assert_equal "the closure stopped before its fixed point: stopped at 10 facts", outcome(stopped, CON).observed
    assert_includes outcome(stopped, NEG).observed, "in what it holds, the non-conclusion is not derived"
    assert_equal ["stopped at 10 facts", []], [stopped.stopped, stopped.conflicts], "kept with the case, whatever its words"
  end

  # An inconsistent premise entails any document. The library derives nothing from a conflict, and a conflict falsely
  # found must not count as an entailment reached: the word is that of what was derived, and the conflict is named.
  def test_an_entailment_over_a_premise_that_closes_with_a_conflict_keeps_the_word_of_what_was_derived_and_names_the_conflict
    absent = '<e:Z rdf:about="#a"/>'
    docs = concluding(absent, CLASH).merge(rdfXmlNonConclusionOntology: ontology(absent))
    run = run_cases(owl_case("clash", [POS, NEG], docs))["clash"]
    assert_equal [["Unknown", :not_shown], ["Unknown", :nothing_against]], [POS, NEG].map { |t| said(run, t) }
    assert_equal "complete, the non-conclusion is not derived: triples without a blank node: 1, of which 1 absent; triples that hold one: none; " \
                 "the closure holds 1 conflict, by cax-dw", outcome(run, NEG).observed
    assert_equal ["absent: T(<http://example.org/h#a>, rdf:type, <#{E}Z>)"], outcome(run, POS).detail
    assert_equal [1, nil], [run.conflicts.size, run.stopped]
    assert_match(/\Acax-dw, from T\(/, run.conflicts.first)

    some = '<rdf:Description><rdf:type rdf:resource="#D"/></rdf:Description>'
    cut = run_cases(owl_case("cut", [POS], concluding(some, CLASH)), max_steps: 0)["cut"]
    assert_equal ["Error", :not_shown], said(cut, POS)
    assert_equal "whether the conclusion is derived is not known: triples without a blank node: none; triples that hold one: 1, " \
                 "and the search for an assignment was cut short after 0 steps; the closure holds 1 conflict, by cax-dw", outcome(cut, POS).observed
    early = run_cases(owl_case("early", [POS, NEG], docs), budget: budget(max_iterations: 1))["early"]
    assert_equal [["Error", :not_shown]] * 2, [POS, NEG].map { |t| said(early, t) }, "a closure that stopped shows nothing by what it lacks, with a conflict too"
    assert_equal [1, "stopped after 1 rounds"], [early.conflicts.size, early.stopped]
    many = run_cases(owl_case("many", [CON], premise(CLASH + (1..11).map { |i| %(<e:C rdf:ID="x#{i}"/><e:D rdf:about="#x#{i}"/>) }.join)))["many"]
    assert_equal [11, "and 2 more, not listed"], [many.conflicts.size, many.conflicts.last]
    assert_equal 10, many.conflicts.first(10).grep(/\Acax-dw, from T\(/).uniq.size, "ten of the twelve are named"
    docs = concluding('<e:D rdf:about="#a"/>', CLASH)
    early = run_cases(owl_case("early", [POS], docs), budget: budget(max_iterations: 1))["early"]
    assert_equal [["True", :reached], "stopped after 1 rounds", 1], [said(early, POS), early.stopped, early.conflicts.size], "what was derived is derived, whatever else holds"
    both = run_cases(owl_case("both", [POS], docs))["both"]
    assert_equal ["True", :reached], said(both, POS)
    assert_equal ["the conclusion is derived: triples without a blank node: 1, all in the closure; triples that hold one: none; the closure holds " \
                  "1 conflict, by cax-dw", run.conflicts], [outcome(both, POS).observed, both.conflicts]
  end

  # What is kept of a closure is asked of it for its case alone, whatever decided the word before.
  def test_a_closure_that_cannot_say_what_it_holds_is_a_failure_of_its_case_and_of_no_other
    standard = Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new)
    cases = [owl_case("con", [CON], premise), owl_case("inc", [INC], premise(CLASH)), owl_case("none", [POS], premise), owl_case("pos", [POS], concluding('<e:D rdf:about="#a"/>'))]
    failed = ->(asked, cases, **opts) { run_cases(*cases, kb: Mute.new(standard, :nothing, inside: asked), **opts).values.map { |r| [r.outcomes.map(&:result), r.failure&.message] } }
    %i[graph conflicts complete?].each { |asked| assert_equal [[["Error"], "no #{asked}"]] * 4, failed.call(asked, cases), "each case fails, and the next is run" }
    assert_equal [[["Error"], "no incomplete"]], failed.call(:incomplete, [owl_case("inc", [INC], premise(CLASH))], budget: budget(max_iterations: 1))
    one = Mute.new(standard, :nothing, inside: :graph, where: ->(closure) { !closure.conflicts.empty? })
    assert_equal [["Unknown", nil], ["Error", "no graph"], ["Error", nil], ["True", nil]],
                 run_cases(*cases, kb: one).values.map { |r| [r.outcomes.first.result, r.failure&.message] }, "only the second closes with a conflict, and only it fails"
  end

  # The report prints the rows in order, and the first that applies gives the word.
  def test_where_two_observations_hold_the_first_row_of_the_table_gives_the_word
    odd = '<rdf:Description rdf:about="#a"><e:p rdf:datatype="http://example.org/dt">v</e:p></rdf:Description>'
    both = run_cases(owl_case("dt-and-conflict", [INC, CON], premise(CLASH + odd)))["dt-and-conflict"]
    assert_equal [["Error", :not_shown]] * 2, [INC, CON].map { |t| said(both, t) }, "a datatype outside the map comes before a conflict"

    one_round = run_cases(owl_case("conflict-and-stop", [INC, CON], premise(CLASH)), budget: budget(max_iterations: 1))["conflict-and-stop"]
    assert_equal ["True", :reached], said(one_round, INC), "a conflict comes before a closure that stopped"
    assert_equal ["True", :breaks_must_not], said(one_round, CON)
    assert_equal "stopped after 1 rounds", one_round.stopped, "it did stop"

    lines = SUB + (1..40).map { |i| %(<e:C rdf:ID="x#{i}"/>) }.join
    part = run_cases(owl_case("part", [POS], concluding('<e:C rdf:about="#a"/>', lines)), budget: budget(max_facts: 150))["part"]
    assert_equal ["True", :reached], said(part, POS), "what was derived before a closure stopped is still derived"
    assert_equal "stopped at 150 facts", part.stopped, "it did stop"
  end

  def test_a_search_for_an_assignment_that_is_cut_short_is_an_error_and_never_not_derived
    some = '<rdf:Description><rdf:type rdf:resource="#D"/></rdf:Description>'
    runs = run_cases(owl_case("pos", [POS], concluding(some)), owl_case("neg", [NEG], not_concluding(some)),
                     owl_case("absent", [NEG], not_concluding("#{some}<e:Z rdf:about=\"#a\"/>")), max_steps: 0)
    assert_equal ["Error", :not_shown], said(runs["pos"], POS)
    assert_equal "whether the conclusion is derived is not known: triples without a blank node: none; triples that hold one: 1, " \
                 "and the search for an assignment was cut short after 0 steps", outcome(runs["pos"], POS).observed
    assert_equal ["Error", :not_shown], said(runs["neg"], NEG), "never \"nothing found against W3C's answer\""
    assert_equal ["Unknown", :nothing_against], said(runs["absent"], NEG), "an absent triple decides, whatever was cut short beside it"
  end

  def test_an_imported_document_is_handed_over_as_another_load_and_the_harness_names_no_base_for_it
    prem = ontology('<owl:Ontology rdf:about=""><owl:imports rdf:resource="http://example.org/imported"/></owl:Ontology><e:C rdf:ID="a"/>')
    imported = ontology('<rdfs:Class rdf:about="http://example.org/h#C"><rdfs:subClassOf rdf:resource="http://example.org/h#D"/></rdfs:Class>',
                        base: "http://example.org/imported")
    node = lambda do |doc|
      %(<owl:Thing rdf:about="http://example.org/case/doc"><test:importedOntologyIRI rdf:resource="http://example.org/imported"/>) +
        %(<test:rdfXmlInputOntology>#{esc(doc)}</test:rdfXmlInputOntology></owl:Thing>)
    end
    with = owl_case("imp", [POS], { rdfXmlPremiseOntology: prem, rdfXmlConclusionOntology: ontology('<e:D rdf:about="#a"/>'),
                                    importedOntology: "http://example.org/case/doc" })
    without = owl_case("alone", [POS], { rdfXmlPremiseOntology: prem, rdfXmlConclusionOntology: ontology('<e:D rdf:about="#a"/>') })
    runs = run_cases(with, without, extra: node.call(imported))
    assert_equal "True", outcome(runs["imp"], POS).result
    assert_equal "Unknown", outcome(runs["alone"], POS).result, "an import is never followed"

    needs_a_base = '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:e="http://example.org/h#"><e:C rdf:about="rel"/></rdf:RDF>'
    refused = outcome(run_cases(with, extra: node.call(needs_a_base))["imp"], POS)
    assert_equal "Error", refused.result
    assert_match(/\Athe imported document 1 was refused: ground :base at line 1, column \d+: /, refused.observed)
  end

  def test_a_case_marked_for_the_direct_semantics_only_is_run_and_counted_apart
    runs = run_cases(owl_case("direct", [POS], concluding('<e:Z rdf:about="#a"/>'), semantics: %w[DIRECT], status: "Approved"),
                     owl_case("both", [CON], premise, semantics: %w[DIRECT RDF-BASED]))
    assert_equal [false, true], [runs["direct"].applicable, runs["both"].applicable]
    assert_equal "marked by W3C for the DIRECT semantics only", runs["direct"].note
    text = H::Report.owl_section(runs.values).join("\n")
    assert_includes text, "1 of the cases run are marked by W3C for the Direct Semantics only. They were run and are named and counted apart, " \
                          "so the table of groups counts 1 cases."
    assert_includes text, "| positive entailment, True | 0 | True 0 | — | — | Unknown 0 | Error 0 |"
    assert_includes text, "### Cases marked by W3C for the Direct Semantics only (1; run, and not counted above)\n\n- direct (W3C's status: approved)\n" \
                          "  - positive entailment, Unknown (not shown): complete, the conclusion is not derived:"
    assert_match(/^    - absent: T\(<http:\/\/example\.org\/h#a>, rdf:type, <#{Regexp.escape(E)}Z>\)$/, text)
    assert_includes text, "- both (consistency; W3C's status: none stated; Unknown): complete, no conflict"
  end

  def test_cases_without_an_rdfxml_premise_are_named_and_not_run
    runs = run_cases(owl_case("fs", [INC], { fsPremiseOntology: "Ontology()" }), owl_case("profile", %w[ProfileIdentificationTest]))
    assert_equal "the premise exists in functional-style syntax only", runs["fs"].note
    assert_equal "no premise: a profile-identification test only", runs["profile"].note
    assert(runs.values.all? { |r| r.outcomes.empty? })
  end

  # --- a failure the library does not name ---------------------------------------------

  # A knowledge base that fails as no library should: reasoning raises when a fact names #explode. A delegator
  # hands a bare raise to what it stands for, so the raise is Kernel's, written out.
  class Failing < SimpleDelegator
    def load(...) = __getobj__.load(...).then { |out| out.with(kb: Failing.new(out.kb)) }

    def reason(facts:, **rest)
      exploding = facts.any? { |set| triples(set).flatten.include?("#{HarnessWorld::E}explode") }
      ::Kernel.raise ::NotImplementedError, "no reasoning over #explode\n#{'x' * 500}" if exploding

      __getobj__.reason(facts: facts, **rest)
    end
  end

  def test_a_case_in_which_the_library_raises_is_caught_for_that_case_given_error_and_named_apart
    kb = Failing.new(Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new))
    runs = run_cases(owl_case("before", [POS], concluding('<e:D rdf:about="#a"/>')),
                     owl_case("broken", [POS, CON], concluding('<e:D rdf:about="#a"/>', "#{SUB}<e:explode rdf:about=\"#a\"/>"), status: "Approved"),
                     owl_case("carries-on", [INC], premise(CLASH)), kb: kb)
    assert_equal %w[before broken carries-on], runs.keys, "the order they are run in"
    assert_equal [["True", :reached], ["True", :reached]], [said(runs["before"], POS), said(runs["carries-on"], INC)], "one failure does not end the run"
    broken = runs["broken"]
    assert_equal [["Error", :not_shown]] * 2, [POS, CON].map { |t| said(broken, t) }
    assert_equal "NotImplementedError", broken.failure.error_class
    assert_operator broken.failure.message.length, :<=, 203, "the message is cut"
    assert_match(/\Ano reasoning over #explode x+\.\.\.\z/, broken.failure.message)
    assert_equal "test/test_harness.rb", broken.failure.where[/\A[^:]+/], "the place of the raise, inside the tree"
    assert_nil runs["before"].failure

    result = H::Result.new(ran_under: {}, manifest: nil, documents: [], owl: runs.values, rdfxml: [], real: [])
    text = H::Report.failures_section(result).join("\n")
    assert_includes text, "- the OWL case broken: NotImplementedError: no reasoning over #explode xxx"
    assert_includes text, "(raised at test/test_harness.rb:"
    named = H::Report.owl_section(runs.values).join("\n")
    assert_includes named, "- broken (positive entailment; W3C's status: approved; Error): the library failed in a way it does not name"
  end

  def test_the_guard_passes_on_an_error_of_the_run_and_a_request_to_stop
    assert_raises(H::RunError) { H.guard { raise H::OwlCases::SourceError, "an input is absent" } }
    assert_raises(Interrupt) { H.guard { raise Interrupt } }
    assert_raises(SystemExit) { H.guard { exit(3) } }
    failure = H.guard { raise SystemStackError, "too deep" }
    assert_equal ["SystemStackError", "too deep"], [failure.error_class, failure.message]
    assert_equal 7, H.guard { 7 }
  end

  # --- the manifest: its digest, its counts, its documents -------------------------------

  def test_the_manifest_is_read_only_at_the_digest_named
    Dir.mktmpdir do |dir|
      path = File.join(dir, "manifest.rdf")
      File.write(path, manifest(owl_case("pos", [CON], premise)))
      assert_equal ["pos"], H::OwlCases.read_manifest(path, sha256: sha(path)).cases.map(&:identifier)
      e = assert_raises(H::OwlCases::SourceError) { H::OwlCases.read_manifest(path, sha256: "0" * 64) }
      assert_equal "the input manifest.rdf has sha256 #{sha(path)}, not #{'0' * 64}", e.message
      e = assert_raises(H::OwlCases::SourceError) { H::OwlCases.read_manifest(File.join(dir, "none.rdf"), sha256: "0" * 64) }
      assert_includes e.message, "the input none.rdf is absent"
      assert_kind_of H::RunError, e
    end
  end

  def test_a_manifest_the_reader_refuses_is_an_error_of_the_run
    e = assert_raises(H::OwlCases::SourceError) { H::OwlCases.cases_of('<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><x') }
    assert_match(/\Athe manifest was refused: ground :fault at line 1, column \d+: not well-formed XML/, e.message)
  end

  def test_the_counts_taken_from_a_manifest_are_held_against_the_expected_ones
    cases = H::OwlCases.cases_of(owl_manifest)
    assert_equal OWL_COUNTS, H::OwlCases.check_counts(cases, OWL_COUNTS)
    other = OWL_COUNTS.merge(cases: 9, types: OWL_COUNTS[:types].merge("ConsistencyTest" => 4), status: { "Approved" => 5, "Proposed" => 1, "Rejected" => 1, nil => 2 })
    e = assert_raises(H::OwlCases::SourceError) { H::OwlCases.check_counts(cases, other) }
    assert_equal "the manifest gives other counts than the design's §8: cases: 8, not 9; types ConsistencyTest: 3, not 4; status Rejected: 0, not 1",
                 e.message
    e = assert_raises(H::OwlCases::SourceError) { H::OwlCases.check_counts(cases, OWL_COUNTS.merge(direct_only: 0, documents: { premise: 7 })) }
    assert_includes e.message, "direct_only: 1, not 0"
    assert_includes e.message, "documents conclusion: 4, not 0"
    assert_equal({ cases: 91, rdfxml_premise: 86, direct_only: 2 }, H::OwlCases::W3C_COUNTS.slice(:cases, :rdfxml_premise, :direct_only), "the design's §8")
    assert_equal [76, 30, 14, 6], H::OwlCases::W3C_COUNTS[:types].values_at(CON, POS, INC, NEG)
    assert_equal [75, 11, 29, 6], H::OwlCases::W3C_COUNTS[:rdfxml_premise_types].values_at(CON, INC, POS, NEG)
    assert_equal 124, H::OwlCases::W3C_COUNTS[:documents].values.sum
  end

  def test_every_embedded_document_is_read_by_itself_a_refusal_is_kept_and_what_is_read_is_round_tripped
    cases = H::OwlCases.cases_of(manifest(
      owl_case("ok", [POS], concluding('<e:D rdf:about="#a"/>')),
      owl_case("refused", [NEG], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlNonConclusionOntology: ontology('<e:C rdf:about="#a" e:p="v"/>') }),
      owl_case("input-only", %w[ProfileIdentificationTest], { rdfXmlInputOntology: ontology(SUB) })
    ))
    read = H::OwlCases.read_documents(H::OwlCases.documents(cases))
    assert_equal ["input-only, input ontology", "ok, premise", "ok, conclusion", "refused, premise", "refused, non-conclusion"], read.map(&:name)
    assert_equal %i[input premise conclusion premise nonconclusion], read.map { |d| d.document.kind }
    refused = read.last
    assert_equal [:outside, :property_attribute, nil, nil], [refused.refused.ground, refused.refused.not_carried, refused.triples, refused.round_trip]
    assert_match(/\Aline 1, column \d+\z/, refused.refused.position)
    assert_equal [3, true], [read[1].triples, read[1].round_trip.same]
    assert(read.first(4).all? { |d| d.refused.nil? && d.round_trip.same })
  end

  # --- the report ------------------------------------------------------------------------

  def owl_report(*cases, **opts) = H::Report.owl_section(run_cases(*cases, **opts).values).join("\n")

  def test_the_report_counts_four_groups_by_w3c_s_word_and_never_adds_the_first_two
    text = H::Report.owl_section(H::OwlCases.run(H::OwlCases.cases_of(owl_manifest))).join("\n")
    assert_includes text, "The manifest holds 8 cases (W3C's status of them: approved 5, none stated 2, proposed 1). 7 have a premise in " \
                          "RDF/XML and were run; 1 were not run"
    assert_includes text, "| Test type, W3C's answer | cases | W3C's answer reached | nothing found against W3C's answer | a MUST NOT broken | " \
                          "not shown, Unknown | not shown, Error |"
    assert_includes text, "| positive entailment, True | 3 | True 2 | — | — | Unknown 1 | Error 0 |"
    assert_includes text, "| negative entailment, False | 1 | — | Unknown 1 | True 0 | — | Error 0 |"
    assert_includes text, "| consistency, False | 3 | — | Unknown 2 | True 1 | — | Error 0 |"
    assert_includes text, "| inconsistency, True | 1 | True 1 | — | — | Unknown 0 | Error 0 |"
    assert_includes text, "- The first two groups are never added. \"Nothing found against W3C's answer\" is no evidence of reasoning: " \
                          "a rule set that derived nothing would fill it."
    assert_includes text, "- The counts of the types overlap: a case can have two types, so the rows add up to more than the 6 cases."
    assert_includes text, "The rows are tried in order, and the first that applies gives the word:\n\n| | Observed | W3C's word |\n|---|---|---|\n" \
                          "| 1 | an input was refused"
    rows = text.lines.grep(/\A\| \d \| /)
    assert_equal %w[Error Error True Error Unknown], rows.map { |l| l.split(" | ").last.delete(" |\n") }, "the table that maps what was observed to W3C's word, in order"
    assert_includes File.read(File.expand_path("../harness/README.md", __dir__)), "| | Observed | W3C's word |\n|---|---|---|\n#{rows.join}\n", "the README gives the same rows"
    assert_includes text, "False is never returned and \"consistent\" is never said"
    refute_match(/\d\s*%|pass rate|passed|\bagrees\b/i, text, "no rate, and no group named as agreement")
  end

  def test_the_report_counts_an_error_and_a_broken_must_not_of_every_type_that_can_have_one
    refused = '<e:C rdf:about="#a" e:p="v"/>'
    text = owl_report(owl_case("p-err", [POS], concluding(refused)), owl_case("n-err", [NEG], not_concluding(refused)),
                      owl_case("c-err", [CON], premise(refused)), owl_case("i-err", [INC], premise(refused)),
                      owl_case("n-bad", [NEG], not_concluding('<e:D rdf:about="#a"/>')))
    assert_includes text, "| positive entailment, True | 1 | True 0 | — | — | Unknown 0 | Error 1 |"
    assert_includes text, "| negative entailment, False | 2 | — | Unknown 0 | True 1 | — | Error 1 |"
    assert_includes text, "| consistency, False | 1 | — | Unknown 0 | True 0 | — | Error 1 |"
    assert_includes text, "| inconsistency, True | 1 | True 0 | — | — | Unknown 0 | Error 1 |"
    assert_includes text, "### A MUST NOT broken\n\n- n-bad (negative entailment; W3C's status: none stated; True): the non-conclusion is derived: "
    %w[p-err n-err c-err i-err].each { |name| assert_match(/^- #{name} \(.*; Error\): the [a-z-]+ was refused: /, text[/^### Not shown$.*?(?=^### )/m]) }
  end

  def test_the_report_names_every_case_outside_the_first_group_with_w3c_s_status_and_what_was_missing
    text = H::Report.owl_section(H::OwlCases.run(H::OwlCases.cases_of(owl_manifest))).join("\n")
    assert_includes text, "### A MUST NOT broken\n\n- con (consistency; W3C's status: proposed; True): 1 conflict, by cax-dw\n  - cax-dw, from T("
    assert_includes text, "### Not shown\n\n- far (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: " \
                          "triples without a blank node: 1, of which 1 absent; triples that hold one: none\n" \
                          "  - absent: T(<http://example.org/h#a>, rdf:type, <#{E}Z>)\n"
    assert_includes text, "### Nothing found against W3C's answer (Unknown)\n\n\"Nothing found against W3C's answer\" is no evidence of reasoning"
    assert_includes text, "- neg (negative entailment; W3C's status: none stated; Unknown): complete, the non-conclusion is not derived"
    assert_includes text, "- consistency, 2 cases, each Unknown: complete, no conflict\n  - W3C's status approved (1): pos\n  - W3C's status none stated (1): neg\n"
    assert_includes text, "- direct (W3C's status: approved)\n  - positive entailment, Unknown (not shown)"
    assert_includes text, "### Cases not run (1)\n\n- fs (W3C's status: approved): the premise exists in functional-style syntax only"
    refute_includes text, "- pos (positive entailment", "a case of the first group is not named"
    refute_includes text, "- inc (", "a case of the first group is not named"
  end

  def test_what_the_report_takes_from_a_manifest_or_a_document_is_cut_in_length
    long = "x" * 300
    text = owl_report(owl_case(long, [POS], concluding(%(<rdf:Description rdf:about="#a"><e:p>#{long}</e:p></rdf:Description>)), status: long),
                      owl_case("many", [POS], concluding((1..25).map { |i| %(<e:Z#{i} rdf:about="#a"/>) }.join)))
    assert_includes text, "- #{'x' * 80}... (positive entailment; W3C's status: #{'x' * 40}...; Unknown)"
    assert_includes text, "  - absent: #{"T(<http://example.org/h#a>, <#{E}p>, \"#{long}\")"[0, 240]}...\n"
    assert_includes text, "triples without a blank node: 25, of which 25 absent"
    assert_equal 10, text.scan("  - absent: T(<http://example.org/h#a>, rdf:type, <#{E}Z").size, "ten triples are named for a case"
    assert_includes text, "  - and 15 more, not listed"
    assert_operator text.lines.map(&:length).max, :<, 1500
  end

  # --- a whole run ---------------------------------------------------------------------

  def whole_run
    Dir.mktmpdir do |dir|
      paths, sources = HarnessWorld.write(dir)
      yield dir, paths, sources
    end
  end

  def test_a_whole_run_writes_one_report_that_says_what_it_ran_under_and_ends_with_its_last_line
    whole_run do |dir, paths, sources|
      out = File.join(dir, "reports", "report.md")
      status = nil
      _, err = capture_io { status = H.main(HarnessWorld.argv(paths, out: out) + %w[--commit abc123], sources: sources) }
      assert_equal [0, ""], [status, err]
      text = File.read(out)
      assert text.end_with?("\n#{H::Report::LAST_LINE}\n"), "a text without the last line is not a whole report"
      assert_includes File.read(File.expand_path("../harness/README.md", __dir__)).gsub(/\s+/, " "), "its last line says so: \"#{H::Report::LAST_LINE}\""
      assert_includes text, "- Commit and date, as the command line gave them: abc123, 2026-12-24."
      assert_equal ["What the run ran under", "What is provisional", "What the run found, in counts", "OWL 2 test cases of the RL profile",
                    "Failures the library does not name", "Refusals among the documents read whole", "Round trip of canonical text",
                    "W3C's RDF/XML syntax test cases, as a measurement of the reader (provisional: P2, P4)",
                    "Real files, read end to end (measurements; provisional: P1)"], text.scan(/^## (.*)$/).flatten, "every section, in its place"
      assert_includes text, "- Kernel #{Rbonto::VERSION}, Ruby #{RUBY_VERSION}, REXML #{REXML::VERSION}, Prism #{Prism::VERSION}."
      assert_includes text, "- Budget of every closure, the default of the library: max_facts 1000000, max_iterations 10000,"
      assert_includes text, "- Bounds of the reader: max_text_bytes 8388608, max_expanded_bytes 8388608, max_element_depth 64, max_canonical_bytes 8388608."
      assert_includes text, "stops after #{H::Assignment::MAX_STEPS} steps, the comparison of two graphs after #{H::GraphCompare::MAX_STEPS}."
      assert_includes text, "owl2_rl `#{Rbonto::KnowledgeBase::PINNED['owl2_rl'][:digest]}`"
      assert_includes text, "- Times were measured on one machine, in this one run."
      assert_includes text, "- `owl-manifest.rdf` (the author's fixture): `#{sources[:owl_manifest][:sha256]}`"
      assert_includes text, "- the files of the author's fixture: 11 files, each at the sha256 that the harness's list `suite.sha256` names for it. That list has " \
                            "sha256 `#{sha(sources[:rdfxml_cases][:digests])}`, and the suite's `manifest.ttl` has `#{sha(File.join(paths[:rdfxml], 'manifest.ttl'))}`. " \
                            "The archive itself (sha256 `no archive`, as the design records it) is not read by the harness."
      assert_includes text, "- `tiny.rdf` (the author's fixture): `#{sources[:real]['tiny.rdf'][:sha256]}`"
      assert_includes text, "- the list of sides `sides.tsv`: `#{sha(sources[:rdfxml_cases][:sides])}`; its walker `rdfxml_sides.rb`: `#{sha(WALKER)}`. " \
                            "This run ran the walker over the 7 documents of the suite and found the list to be what the walker gives."
      %w[P1 P2 P3 P4 P5].each { |p| assert_includes text, "- #{p}, " }
      refute_includes text, dir, "no path of the machine is in the report"
      refute_includes text, Dir.pwd
    end
  end

  def test_a_whole_run_counts_what_it_found_and_names_each_defect_in_its_section
    whole_run do |_, paths, sources|
      text = H::Report.render(H.run(paths, sources: sources))
      assert_includes text, "- a MUST NOT broken: 1, and 0 among the cases marked for the Direct Semantics only"
      assert_includes text, "- failures the library does not name: 0"
      assert_includes text, "- refusals among the 13 documents embedded in the OWL manifest, the manifest, tiny.rdf and plain.rdf: 0"
      assert_includes text, "- canonical texts that did not read back at the same digest: 0 of 19 checked"
      assert_includes text, "- disagreements between the reader and W3C's RDF/XML cases: 2; comparisons of graphs left undecided: 0"
      assert_includes text, "refused on another ground than :outside: 1, of which 0 are documents that must be read"
      assert_includes text, "- RDF/XML cases where the reader names another construct than the walker: 0"
      assert_includes text, "- real files whose counts of text values differ from the design's: 1"
      assert_includes text, "Refused: none of the 13 documents embedded in the OWL manifest (7 premises, 4 conclusions, 1 non-conclusions, " \
                            "1 input ontologies), nor the manifest, `tiny.rdf` or `plain.rdf`. The harness named no base for any of them"
      assert_includes text, "Checked: 19 sets: the manifest, 13 documents embedded in it, 2 real files, and the 3 documents of W3C's RDF/XML " \
                            "cases that the reader read.\n\nAll 19 read back at the same digest."
    end
  end

  # A run in which something went wrong everywhere: every count of the report that can be other than zero is, and
  # what is counted is named where the report says it is.
  def test_every_count_of_the_report_moves_and_what_it_counts_is_named
    failure = H::LibraryFailure.new(error_class: "IOError", message: "fell over", where: "lib/x.rb:1")
    refusal = H::Refused.new(ground: :outside, not_carried: :entity_replacement, bound: nil, position: "line 1, column 1", message: "no good")
    documents = nil
    text = whole_run do |_, paths, sources|
      good = H.run(paths, sources: sources)
      refused, failed, lost, fell, *rest = good.documents
      documents = [refused.with(refused: refusal, triples: nil, round_trip: nil), failed.with(failure: failure, triples: nil, round_trip: nil),
                   lost.with(round_trip: lost.round_trip.with(same: false, detail: "another digest")),
                   fell.with(round_trip: fell.round_trip.with(same: false, detail: "as it failed", failure: failure)), *rest]
      owl = good.owl.map do |r|
        case r.case.identifier
        when "direct" then r.with(outcomes: [r.outcomes.first.with(result: "True", group: :breaks_must_not)], stopped: "stopped at 7 facts")
        when "inc" then r.with(stopped: "stopped at 5 conflicts")
        when "pos" then r.with(conflicts: ["cax-dw, from T(b)", "prp-irp, from T(c)"])
        when "far" then r.with(conflicts: ["cax-dw, from T(d)"])
        else r
        end
      end
      rdfxml = good.rdfxml.map do |r|
        case r.case.name
        when "ok-1" then r.with(outcome: :undecided, detail: "stopped after 5 steps")
        when "ok-2" then r.with(outcome: :disagrees, refused: nil, failure: failure)
        when "bad-2" then r.with(case: r.case.with(kind: :must_read))
        when "bad-4" then r.with(entry: r.entry.with(construct: "doctype"))
        else r
        end
      end
      tiny, plain = good.real
      real = [tiny.with(complete: false, stopped_by: ["stopped at 10 facts"], conflicts: 3), plain.with(failure: failure, reasoned: false)]
      H::Report.render(good.with(documents: documents, owl: owl, rdfxml: rdfxml, real: real))
    end
    assert_includes text, "- a MUST NOT broken: 1, and 1 among the cases marked for the Direct Semantics only"
    assert_includes text, "- failures the library does not name: 4"
    assert_includes text, "Refusals under it in this run: 1."
    assert_includes text, "tiny.rdf and plain.rdf: 1\n"
    assert_includes text, "- canonical texts that did not read back at the same digest: 2 of 17 checked"
    assert_includes text, "cases: 3; comparisons of graphs left undecided: 1"
    assert_includes text, "refused on another ground than :outside: 1, of which 1 are documents that must be read"
    assert_includes text, "- RDF/XML cases where the reader names another construct than the walker: 1\n"
    assert_includes text, "- closures of OWL cases that stopped before their fixed point: 2 (direct, inc)"
    assert_match(/^- cases that ask for an entailment and whose premise closed with a conflict: 2\. .*\n  - far: cax-dw, from T\(d\)\n  - pos: cax-dw, from T\(b\); prp-irp, from T\(c\)\n\n/,
                 text, "and not con or inc, which ask for none")
    failures = text[/^## Failures the library does not name$.*?(?=^## )/m]
    assert_equal ["the embedded document #{documents[1].name}", "the RDF/XML case ok-2", "the real file plain.rdf", "the round trip of #{documents[3].name}"],
                 failures.scan(/^- (.*): IOError: fell over \(raised at lib\/x\.rb:1\)$/).flatten
    refusals = text[/^## Refusals among the documents read whole$.*?(?=^## )/m]
    assert_match(/^Refused: 1 among the 13 documents embedded in the OWL manifest \(.*\), the manifest, `tiny\.rdf` or `plain\.rdf`\. /, refusals)
    assert_includes refusals, "\n- #{documents[0].name}: ground :outside (entity_replacement) at line 1, column 1: no good\n"
    assert_match(/ no good\n\n1 of them were neither read nor refused: /, refusals)
    assert_includes refusals, "The 11 embedded documents that were read gave #{documents.filter_map(&:triples).sum} triples in all."
    trips = text[/^## Round trip of canonical text$.*?(?=^## )/m]
    assert_includes trips, "2 of the 17 did not read back at the same digest. Each is a defect:\n\n- #{documents[2].name}: another digest\n" \
                           "- #{documents[3].name}: IOError: fell over (raised at lib/x.rb:1)\n"
    assert_includes text, "refuses the rest by name. 7 cases are listed in the entries of the suite's manifest."
    assert_includes text, "### Comparisons left undecided\n\n- ok-1 (must be read; listed inside): stopped after 5 steps"
    assert_includes text, "facts and 3 conflicts in"
    assert_includes text, "the closure stopped (stopped at 10 facts)"
    assert_includes text, "- Reasoning: the library failed in a way it does not name after"
  end

  def test_a_real_file_is_reported_as_measured_beside_the_bound_and_the_counts_of_the_design
    whole_run do |_, paths, sources|
      text = H::Report.render(H.run(paths, sources: sources))
      tiny, plain = text[/^### tiny\.rdf\n.*?(?=^### )/m], text[/^### plain\.rdf\n.*?(?=^End of the report)/m]
      assert_includes tiny, "bytes; sha256 `#{sources[:real]['tiny.rdf'][:sha256]}`."
      assert_match(/^- Read in \d+\.\d+ s: 5 triples, of which 5 distinct\.$/, tiny)
      assert_match(/^- Canonical text of the set: \d+ bytes, beside the bound of 8388608 bytes \(8 MiB\) on what a reader gives\.$/, tiny)
      assert_includes tiny, "- Text values: 2, of which 2 distinct. The design's §8 has 2, of which 2 distinct, counted by a walker that is not the reader: the same."
      assert_includes tiny, "- `owl:imports`: the file states none."
      assert_includes tiny, "- Round trip: the canonical text read back at the same digest."
      assert_match(/^- Reasoning under the budget above: \d+ facts and 0 conflicts in \d+\.\d+ s; the closure completed\. Counted against the /, tiny)
      assert_match(/ Counted against the budget: facts \d+, conflicts 0, instances \d+,(?: premises \d+,)? rounds \d+, work \d+\.$/, tiny)
      assert_includes plain, "- Text values: 0, of which 0 distinct. The design's §8 has 1, of which 1 distinct, counted by a walker that is " \
                             "not the reader: a difference."
      assert_includes plain, "- `owl:imports`: the file states 1 (<http://example.org/elsewhere>), and no load satisfied one: the closure " \
                             "answers for the file alone."
      assert_includes text, "The harness named no base for a file"
    end
  end

  # A measurement made up for the test, no two of its figures alike, and the lines the report makes of it.
  def test_every_figure_of_a_real_file_stands_in_its_own_place_in_the_report
    trip = H::RoundTrip::Check.new(name: "x.rdf", digest: "d", same: true, detail: nil, failure: nil)
    m = H::RealFiles::Measurement.new(name: "x.rdf", sha256: "ab12", bytes: 1234, read: true, triples: 57, distinct_triples: 56, text_values: 13,
                                      distinct_text_values: 12, canonical_bytes: 9876, read_seconds: 0.125, imports: [], round_trip: trip, reasoned: true,
                                      facts: 321, conflicts: 2, complete: true, stopped_by: [], reason_seconds: 2.5, spent: { facts: 321, work: 4567 })
    failure = H::LibraryFailure.new(error_class: "IOError", message: "fell over", where: "lib/x.rb:1")
    refusal = H::Refused.new(ground: :fault, not_carried: nil, bound: nil, position: "line 1, column 1", message: "no good")
    said = ->(**changes) { H::Report.real_section([m.with(**changes)], {}).drop_while { |line| line != "### x.rdf" }.drop(1).reject(&:empty?) }
    file = "- 1234 bytes; sha256 `ab12`."
    assert_equal [file, "- Read in 0.125 s: 57 triples, of which 56 distinct.",
                  "- Canonical text of the set: 9876 bytes, beside the bound of 8388608 bytes (8 MiB) on what a reader gives.",
                  "- Text values: 13, of which 12 distinct. The design gives no count for this file.", "- `owl:imports`: the file states none.",
                  "- Round trip: the canonical text read back at the same digest.",
                  "- Reasoning under the budget above: 321 facts and 2 conflicts in 2.5 s; the closure completed. Counted against the budget: facts 321, work 4567."], said.call
    [[{ detail: "another digest" }, "another digest"], [{ detail: "as it failed", failure: failure }, "IOError: fell over (raised at lib/x.rb:1)"]].each do |went, why|
      assert_includes said.call(round_trip: trip.with(same: false, **went)), "- Round trip: the canonical text did not read back at the same digest (#{why}). A defect."
    end
    assert_equal "- Reasoning: the library failed in a way it does not name after 2.5 s, IOError: fell over (raised at lib/x.rb:1).", said.call(reasoned: false, failure: failure).last
    assert_equal [file, "- Not read: refused after 0.125 s, ground :fault at line 1, column 1: no good. A defect."],
                 said.call(read: false, triples: nil, refused: refusal)
  end

  def test_a_real_file_is_measured_at_its_digest_and_a_refusal_of_it_is_a_defect_the_report_names
    Dir.mktmpdir do |dir|
      path = File.join(dir, "tiny.rdf")
      File.write(path, ontology(SUB + '<rdf:Description rdf:about="#a"><rdfs:label xml:lang="en">a</rdfs:label><rdfs:comment>a</rdfs:comment></rdf:Description>'))
      m = H::RealFiles.measure(path, sha256: sha(path))
      assert_equal [true, 5, 2, 2, true, true, 0, []], [m.read, m.triples, m.text_values, m.distinct_text_values, m.reasoned, m.complete, m.conflicts, m.imports]
      assert_equal Rbonto::KnowledgeBase.new(sink: Rbonto::MemorySink.new).load("f", text: File.read(path), syntax: :rdfxml, evolve: "Evolve(deny: :all)").kb.text("f").bytesize,
                   m.canonical_bytes
      assert_operator m.facts, :>, 5
      assert_equal m.facts, m.spent[:facts]
      assert m.round_trip.same
      refute H::RealFiles.measure(path, sha256: sha(path), reason: false).reasoned
      assert_raises(H::RealFiles::SourceError) { H::RealFiles.measure(path, sha256: "0" * 64) }

      File.write(path, ontology('<e:C rdf:about="#a" e:p="v"/>'))
      refused = H::RealFiles.measure(path, sha256: sha(path))
      assert_equal [false, :outside, :property_attribute, nil], [refused.read, refused.refused.ground, refused.refused.not_carried, refused.facts]
      result = H::Result.new(ran_under: { real: {} }, manifest: nil, documents: [], owl: [], rdfxml: [], real: [refused])
      assert_includes H::Report.documents_section(result).join("\n"),
                      "Each refusal is a defect:\n\n- `tiny.rdf`: ground :outside (property_attribute) at line 1, column"
      assert_includes H::Report.real_section([refused], {}).join("\n"), "- Not read: refused after"
    end
  end

  def test_a_real_file_over_which_the_library_raises_is_measured_as_far_as_it_went
    Dir.mktmpdir do |dir|
      path = File.join(dir, "tiny.rdf")
      File.write(path, ontology("#{SUB}<e:explode rdf:about=\"#a\"/>"))
      m = H::RealFiles.measure(path, sha256: sha(path), kb: Failing.new(Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new)))
      assert_equal [true, 4, false, "NotImplementedError"], [m.read, m.triples, m.reasoned, m.failure.error_class]
      assert_includes H::Report.real_section([m], {}).join("\n"), "- Reasoning: the library failed in a way it does not name after"
    end
  end

  # A knowledge base, or a closure, that raises when it is asked for one thing. inside: what its closures raise on;
  # where: which of them do.
  class Mute < SimpleDelegator
    def initialize(of, what, inside: nil, where: ->(_) { true })
      super(of)
      define_singleton_method(what) { |*| ::Kernel.raise ::IOError, "no #{what}" } unless inside
      @what, @inside, @where = what, inside, where
    end

    def load(...) = __getobj__.load(...).then { |out| out.with(kb: Mute.new(out.kb, @what, inside: @inside, where: @where)) }
    def reason(...) = __getobj__.reason(...).then { |closure| @inside && @where.call(closure) ? Mute.new(closure, @inside) : closure }
  end

  def test_a_real_file_that_was_read_is_said_to_be_read_when_the_library_raises_after_the_load
    Dir.mktmpdir do |dir|
      path = File.join(dir, "tiny.rdf")
      File.write(path, ontology(SUB))
      standard = Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new)
      unmeasured = H::RealFiles.measure(path, sha256: sha(path), kb: Mute.new(standard, :text))
      assert_equal [true, nil, false, "no text"], [unmeasured.read, unmeasured.triples, unmeasured.reasoned, unmeasured.failure.message]
      assert_includes H::Report.real_section([unmeasured], {}).join("\n"), "- Read, and not measured: the library failed in a way it does not name, IOError: no text"
      refute H::Report.text_values_differ?(unmeasured, { walker: { text_values: 2, distinct_text_values: 2 } }), "what was not counted differs from nothing"
      %i[graph conflicts complete? incomplete spent].each do |asked|
        m = H::RealFiles.measure(path, sha256: sha(path), kb: Mute.new(standard, :nothing, inside: asked))
        assert_equal [true, 3, false, "no #{asked}"], [m.read, m.triples, m.reasoned, m.failure.message], "a figure of the closure that cannot be had"
      end
    end
  end

  def test_a_real_file_whose_closure_stops_or_holds_a_conflict_is_reported_so
    Dir.mktmpdir do |dir|
      path = File.join(dir, "tiny.rdf")
      File.write(path, ontology(CLASH))
      whole = H::RealFiles.measure(path, sha256: sha(path))
      stopped = H::RealFiles.measure(path, sha256: sha(path), budget: budget(max_facts: 10))
      assert_equal [[true, 1], [false, 0]], [whole, stopped].map { |m| [m.complete, m.conflicts] }
      assert_match(/ and 1 conflict in .*; the closure completed\. /, H::Report.reasoning(whole))
      assert_match(/ and 0 conflicts in .*; the closure stopped \(stopped at 10 facts\)\. /, H::Report.reasoning(stopped))
    end
  end

  # --- an error of the run ---------------------------------------------------------------

  def stopped_run(argv, sources)
    status = nil
    out, err = capture_io { status = H.main(argv, sources: sources) }
    assert_equal "", out, "nothing that could be taken for a report"
    [status, err]
  end

  def test_an_input_that_is_absent_or_has_another_digest_ends_the_run_named_with_a_non_zero_exit_and_no_report
    whole_run do |dir, paths, sources|
      out = File.join(dir, "report.md")
      argv = HarnessWorld.argv(paths, out: out)
      absent = { owl: paths[:owl], real: paths[:real].last, suite: File.join(paths[:rdfxml], "ok/test002.nt") }
      absent.each_value { |path| File.write("#{path}.kept", File.binread(path)) }

      File.write(paths[:owl], "#{File.read(paths[:owl])}\n")
      status, err = stopped_run(argv, sources)
      assert_equal 1, status
      assert_match(/\AThe harness run stopped, and wrote no whole report: the input owl-manifest\.rdf has sha256 \h{64}, not #{sources[:owl_manifest][:sha256]}\n\z/, err)
      File.write(paths[:owl], File.binread("#{paths[:owl]}.kept"))

      File.write(absent[:suite], "<http://example.org/a> <http://example.org/p> \"w\" .\n")
      status, err = stopped_run(argv, sources)
      assert_equal 1, status
      assert_includes err, "the input ok/test002.nt has sha256", "an expected graph the run would not have compared is held to its digest too"
      File.delete(absent[:suite])
      assert_includes stopped_run(argv, sources).last, "the input ok/test002.nt is absent"
      File.write(absent[:suite], File.binread("#{absent[:suite]}.kept"))

      File.delete(absent[:real])
      status, err = stopped_run(argv, sources)
      assert_equal [1, "The harness run stopped, and wrote no whole report: the input plain.rdf is absent: there is no file at the path given for it\n"], [status, err]
      refute File.exist?(out), "a run that stops writes no report"

      status, err = stopped_run(argv.each_slice(2).reject { |flag, _| flag == "--rdfxml" }.flatten, sources)
      assert_equal [1, "The harness run stopped, and wrote no whole report: the RDF/XML test cases are absent: no directory was given for them (--rdfxml)\n"], [status, err]
      status, err = stopped_run(argv.each_slice(2).reject { |_, value| value == paths[:real].first }.flatten, sources)
      assert_equal 1, status
      assert_includes err, "the input tiny.rdf is absent: no path was given for it (--real)"
      File.write(paths[:real].last, File.binread("#{paths[:real].last}.kept"))
      { ["--real", paths[:real].first] => "the input tiny.rdf was given 2 times",
        ["--real", paths[:owl]] => "no digest is named for owl-manifest.rdf" }.each do |more, said|
        assert_equal [1, "The harness run stopped, and wrote no whole report: #{said}\n"], stopped_run(argv + more, sources)
      end
      refute File.exist?(out)
    end
  end

  # What stands at --out is never lost, whatever it is and whoever wrote it, and no two runs write into one file.
  def test_a_report_is_a_new_file_and_is_written_over_nothing
    whole_run do |dir, paths, sources|
      older, link, astray = %w[older.md link.md astray.md].map { |name| File.join(dir, name) }
      File.write(older, "an older report")
      File.symlink(older, link)
      File.symlink(File.join(dir, "nowhere.md"), astray)
      [older, link, astray, dir].each do |out|
        assert_equal [1, "The harness run stopped, and wrote no whole report: something stands at #{out} already, and a report is a new file\n"],
                     stopped_run(["--out", out], sources), "said before an input is looked for"
      end
      begin
        loud, $VERBOSE = $VERBOSE, nil
        assert_match(/\AThe harness run stopped, /, stopped_run(["--out", older], sources).last, "said also where Ruby's warnings are off")
      ensure
        $VERBOSE = loud
      end
      assert_equal ["an older report", false], [File.read(older), File.exist?(File.join(dir, "nowhere.md"))]

      out = File.join(dir, "report.md")
      run = H.method(:run)
      meanwhile = ->(*args, **opts) { run.call(*args, **opts).tap { File.write(out, "the report of another run") } }
      status, err = H.stub(:run, meanwhile) { stopped_run(HarnessWorld.argv(paths, out: out), sources) }
      assert_equal 1, status
      assert_includes err, "The harness run stopped, and wrote no whole report: #{Errno::EEXIST.new.message}"
      assert_equal "the report of another run", File.read(out)
    end
  end

  def test_a_report_is_utf8_whatever_encodings_the_host_has
    Dir.mktmpdir do |dir|
      under_each_host_encoding do |host|
        out = File.join(dir, "#{host}.md")
        H.stub(:run, nil) { H::Report.stub(:render, "\u00A78 \u2014 \u00E9\n") { assert_equal 0, H.main(["--out", out]), host } }
        assert_equal "\u00A78 \u2014 \u00E9\n".b, File.binread(out), host
      end
    end
  end

  def test_a_report_whose_writing_was_cut_off_lacks_its_last_line_and_the_run_is_an_error
    whole_run do |dir, paths, sources|
      out = File.join(dir, "report.md")
      write = File.method(:write)
      full = ->(path, text, **opts) { write.call(path, text[0, 100], **opts).then { raise Errno::ENOSPC, "the disk" } }
      status, err = File.stub(:write, full) { stopped_run(HarnessWorld.argv(paths, out: out), sources) }
      assert_equal [1, "The harness run stopped, and wrote no whole report: #{Errno::ENOSPC.new('the disk').message}\n"], [status, err]
      assert_equal [100, false], [File.size(out), File.read(out).include?(H::Report::LAST_LINE)]
    end
  end

  def test_a_count_that_differs_from_the_design_s_ends_the_run_before_a_case_is_run
    whole_run do |_, paths, sources|
      sink = Rbonto::MemorySink.new
      kb = Rbonto::KnowledgeBase.standard(sink: sink)
      pinned = sink.records.size
      # None of the four parts of a run that load a case or a document may have begun.
      early = ->(*, **) { flunk "a case was run before the counts were held against the design's" }
      stopping = lambda do |other|
        H::OwlCases.stub(:run, early) do
          H::OwlCases.stub(:read_documents, early) do
            H::RdfxmlCases.stub(:run, early) { H::RealFiles.stub(:measure, early) { assert_raises(H::RunError) { H.run(paths, sources: other, kb: kb) } } }
          end
        end
      end
      other = sources.merge(owl_manifest: sources[:owl_manifest].merge(counts: OWL_COUNTS.merge(cases: 91)))
      assert_equal "the manifest gives other counts than the design's §8: cases: 8, not 91", stopping.call(other).message
      other = sources.merge(rdfxml_cases: sources[:rdfxml_cases].merge(counts: { listed: 162, must_read: 122, must_refuse: 40 }))
      assert_equal "the suite's manifest gives other counts than the design's §8: listed 7, not 162; must_read 3, not 122; must_refuse 4, not 40",
                   stopping.call(other).message
      assert_equal pinned, sink.records.size, "no case was loaded"
      assert_equal 1, stopped_run(HarnessWorld.argv(paths), other).first

      H.run(paths, sources: sources, kb: kb)
      assert_operator sink.records.size, :>, pinned, "with the counts the design gives, the cases run"
    end
  end

  def test_a_list_of_sides_that_is_not_what_the_walker_gives_ends_the_run
    whole_run do |_, paths, sources|
      list = sources[:rdfxml_cases][:sides]
      File.write(list, File.read(list).sub("ok/test002.rdf\toutside\tproperty_attribute", "ok/test002.rdf\tinside\t-"))
      status, err = stopped_run(HarnessWorld.argv(paths), sources)
      assert_equal 1, status
      assert_includes err, "the list of sides is not what its walker gives on the pinned documents: 1 line differ, the first is line 6 " \
                           "(the list: \"ok/test002.rdf inside -\"; the walker: \"ok/test002.rdf outside property_attribute\")"
    end
  end

  def test_the_sources_of_the_harness_run_are_the_design_s_and_hold_no_path_of_a_machine
    s = H::SOURCES
    assert_equal H::OwlCases::W3C_COUNTS, s[:owl_manifest][:counts]
    assert_equal({ listed: 162, must_read: 122, must_refuse: 40 }, s[:rdfxml_cases][:counts])
    assert_equal [[513, 314], [97, 95]], %w[prov-o.owl skos.rdf].map { |f| s[:real][f][:walker].values_at(:text_values, :distinct_text_values) }
    assert_equal %w[rdfxml_cases.sha256 sides_suite.tsv rdfxml_sides.rb], %i[digests sides walker].map { |k| File.basename(s[:rdfxml_cases][k]) }
    assert_equal 298, H::RdfxmlCases.digests(s[:rdfxml_cases][:digests]).size
    # The digests of the design's §8, as the README gives them to whoever fetches the files.
    readme = File.read(File.expand_path("../harness/README.md", __dir__))
    { "2009_11_owl-test_profile-RL.rdf" => s[:owl_manifest][:sha256], "prov-o.owl" => s[:real]["prov-o.owl"][:sha256],
      "skos.rdf" => s[:real]["skos.rdf"][:sha256] }.each { |name, sha256| assert_match(/^\| `#{Regexp.escape(name)}`.* \| `#{sha256}` \|$/, readme) }
    here = [Dir.home, File.expand_path("..", __dir__), Dir.tmpdir, "/Users/", "/private/"]
    (Dir[File.expand_path("../harness/*.{rb,md}", __dir__)] + Dir[File.expand_path("../harness/reports/*", __dir__)]).each do |file|
      text = File.read(file)
      here.each { |path| refute_includes text, path, "#{File.basename(file)} names a path of a machine" }
    end
  end
end
