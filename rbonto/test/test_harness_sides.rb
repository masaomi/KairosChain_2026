# frozen_string_literal: true

require_relative "test_helper"
require "delegate"
require "tmpdir"
require_relative "fixtures/harness_world"
require_relative "../harness/rdfxml_cases"
require_relative "../harness/report"

# Author's tests of the measurement of the RDF/XML reader (design §5 step 2): a case's side of the declared set
# comes from a list of sides and never from the reader's refusal. Every suite, document, expected graph and list
# of sides below was written by the author for the test; none is W3C's. Of what a harness run reads, one test
# reads the committed list of sides, and none a file from outside the repository. The walker of harness/sides is
# run on the author's documents only.
class TestHarnessSides < Minitest::Test
  include HarnessWorld

  H = Rbonto::Harness
  READ = '<e:C rdf:about="http://example.org/a"/>'
  READ_NT = "<http://example.org/a> <#{RDFNS}type> <#{E}C> .\n".freeze
  BLANK = '<e:C rdf:about="rel"><e:p><e:D/></e:p></e:C>'
  ATTR = '<e:C rdf:about="http://example.org/a" e:p="v"/>'
  FAULT = '<e:C rdf:about="http://example.org/a" rdf:nodeID="b"/>'
  LI = '<rdf:Bag><rdf:li rdf:aboutEach="x"/></rdf:Bag>'
  RESOURCE = '<e:C rdf:about="http://example.org/a"><e:p rdf:parseType="Resource"/></e:C>'
  BROKEN = %(<rdf:RDF xmlns:rdf="#{RDFNS}" xmlns:e="#{E}"><e:C).freeze

  # One row for each outcome of the table: the side is the test's own, written to meet each branch, and is not
  # what the walker would say of the document. The expected graph of in/blank is that of ok-1 in SUITE.
  def self.eval_row(name, body, side, expected = READ_NT) = [name, "TestXMLEval", name.tr("-", "/"), body, expected, side]
  def self.error_row(name, body, side) = [name, "TestXMLNegativeSyntax", name.tr("-", "/"), body, nil, side]

  OUTCOMES = [
    eval_row("in-same", READ, "inside\t-"),
    eval_row("in-differs", READ, "inside\t-", "<http://example.org/a> <#{RDFNS}type> <#{E}Other> .\n"),
    eval_row("in-refused", ATTR, "inside\t-"),
    eval_row("in-blank", BLANK, "inside\t-", "<#{HOME}in/rel> <#{RDFNS}type> <#{E}C> .\n_:b <#{RDFNS}type> <#{E}D> .\n<#{HOME}in/rel> <#{E}p> _:b .\n"),
    error_row("in-fault", FAULT, "inside\t-"),
    error_row("in-other", LI, "inside\t-"),
    error_row("in-read", READ, "inside\t-"),
    eval_row("out-refused", ATTR, "outside\tproperty_attribute"),
    eval_row("out-construct", RESOURCE, "outside\tid_on_property_element"),
    eval_row("out-fault", FAULT, "outside\tproperty_attribute"),
    eval_row("out-read", READ, "outside\tli"),
    error_row("out-errrefused", LI, "outside\tli"),
    error_row("out-errfault", FAULT, "outside\tli"),
    error_row("out-errread", READ, "outside\tli"),
    error_row("un-fault", BROKEN, "unreadable\t-"),
    eval_row("un-evalfault", BROKEN, "unreadable\t-"),
    error_row("un-other", ATTR, "unreadable\t-"),
    eval_row("un-read", READ, "unreadable\t-")
  ].freeze
  OUTCOME_COUNTS = { listed: 18, must_read: 10, must_refuse: 8 }.freeze

  def prepared(dir, rows = SUITE, counts: nil)
    suite = HarnessWorld.write_suite(dir, rows)
    digests = H::RdfxmlCases.digests(suite[:digests])
    counts ||= { listed: rows.size, must_read: rows.count { |r| r[1] == "TestXMLEval" }, must_refuse: rows.count { |r| r[1] != "TestXMLEval" } }
    H::RdfxmlCases.prepare(suite[:dir], digests, H::Sides.read(suite[:sides]), counts: counts)
  end

  def outcomes(**opts)
    Dir.mktmpdir { |dir| H::RdfxmlCases.run(prepared(dir, OUTCOMES), **opts).to_h { |r| [r.case.name, r] } }
  end

  # --- every outcome of the table ---------------------------------------------------

  def test_listed_inside_a_document_that_must_be_read_agrees_only_when_its_graph_is_w3c_s
    runs = outcomes
    assert_equal [:agrees, "1 triple", nil], [runs["in-same"].outcome, runs["in-same"].detail, runs["in-same"].refused]
    assert_equal :agrees, runs["in-blank"].outcome, "up to the names of blank nodes"
    differs = runs["in-differs"]
    assert_equal :disagrees, differs.outcome
    assert_equal "read 1 triple, W3C gives 1; only read: T(<http://example.org/a>, rdf:type, <#{E}C>); " \
                 "only expected: T(<http://example.org/a>, rdf:type, <#{E}Other>)", differs.detail
    refused = runs["in-refused"]
    assert_equal [:disagrees, "refused, and the list has it inside the declared set and W3C says it must be read"], [refused.outcome, refused.detail]
    assert_equal [:outside, :property_attribute], [refused.refused.ground, refused.refused.not_carried],
                 "the reader's own refusal does not move the case out of the set"
    assert_match(/\Aline 1, column \d+\z/, refused.refused.position)
    refute refused.other_ground?
    assert_equal :undecided, outcomes(max_steps: 0)["in-blank"].outcome, "a comparison that ran out of steps is neither"
  end

  def test_listed_inside_a_document_that_must_be_refused_agrees_only_when_refused_for_a_fault
    runs = outcomes
    assert_equal [:agrees, :fault], [runs["in-fault"].outcome, runs["in-fault"].refused.ground]
    other = runs["in-other"]
    assert_equal [:disagrees, :outside, :li], [other.outcome, other.refused.ground, other.refused.not_carried]
    assert_equal "refused on another ground than a fault of the document, and the list has it inside the declared set", other.detail
    assert_equal [:disagrees, "read (1 triple), and W3C says it must be refused"], [runs["in-read"].outcome, runs["in-read"].detail]
  end

  def test_listed_outside_a_refusal_is_counted_apart_in_both_kinds_and_a_reading_disagrees
    runs = outcomes
    %w[out-refused out-construct out-fault out-errrefused out-errfault].each { |name| assert_equal :listed_outside, runs[name].outcome, name }
    assert_equal [:disagrees, "read (1 triple), and the list has it outside the declared set, by li"], [runs["out-read"].outcome, runs["out-read"].detail]
    assert_equal :disagrees, runs["out-errread"].outcome
  end

  def test_among_the_cases_listed_outside_another_ground_and_another_construct_are_told_apart
    runs = outcomes
    assert_equal %w[out-errfault out-fault], runs.values.select(&:other_ground?).map { |r| r.case.name }.sort
    assert_equal [:fault, :must_read], [runs["out-fault"].refused.ground, runs["out-fault"].case.kind], "a must-read document called faulty: a wrong ground"
    assert_equal %w[out-construct], runs.values.select(&:other_construct?).map { |r| r.case.name }
    assert_equal ["id_on_property_element", :parse_type_resource], [runs["out-construct"].entry.construct, runs["out-construct"].refused.not_carried]
    refute runs["out-refused"].other_construct?, "property_attribute is one construct in both vocabularies"
    refute runs["out-fault"].other_construct?, "a refusal that names no construct is another ground, not another construct"
  end

  # A refusal that names no ground is for a reason of the load's own, a change rule that is wanting for one, or for an error
  # that the load caught. It says nothing of the document, on whatever side that is listed.
  def test_a_refusal_that_names_no_ground_disagrees_on_every_side
    refused = H::Refused.new(ground: nil, not_carried: nil, bound: nil, position: nil, message: "")
    %i[must_read must_refuse].product(%i[inside outside unreadable]).each do |kind, side|
      assert_equal [:disagrees, "refused, and the refusal names no ground"],
                   H::RdfxmlCases.when_refused(kind, side, refused), "#{kind} #{side}"
    end
  end

  # The walker shares the XML parser with the reader: a name that parser does not read makes a document
  # unreadable to the walker, and the reader refuses it by that name. For a document that must be read that is no
  # agreement: the parser may be what is wrong.
  def test_listed_unreadable_a_refusal_for_a_name_the_xml_parser_does_not_read_agrees_where_w3c_wants_one
    refused = ->(key) { H::Refused.new(ground: :outside, not_carried: key, bound: nil, position: nil, message: "") }
    assert_equal [:name], H::Sides::READER_ONLY
    assert_equal :agrees, H::RdfxmlCases.when_refused(:must_refuse, :unreadable, refused[:name]).first
    assert_equal :disagrees, H::RdfxmlCases.when_refused(:must_refuse, :unreadable, refused[:li]).first
    assert_equal :disagrees, H::RdfxmlCases.when_refused(:must_read, :unreadable, refused[:name]).first
  end

  def test_listed_unreadable_a_refusal_for_a_fault_agrees_where_w3c_wants_one_and_anything_else_disagrees
    runs = outcomes
    assert_equal [:agrees, :fault], [runs["un-fault"].outcome, runs["un-fault"].refused.ground]
    assert_equal [:disagrees, "refused, and W3C says it must be read; the list has it unreadable"], [runs["un-evalfault"].outcome, runs["un-evalfault"].detail]
    assert_equal [:disagrees, :outside], [runs["un-other"].outcome, runs["un-other"].refused.ground]
    assert_equal [:disagrees, "read (1 triple), and the list has it unreadable"], [runs["un-read"].outcome, runs["un-read"].detail]
  end

  def test_every_document_that_is_read_is_round_tripped_and_none_that_is_refused
    runs = outcomes
    read = runs.values.select(&:round_trip)
    assert_equal %w[in-blank in-differs in-read in-same out-errread out-read un-read], read.map { |r| r.case.name }.sort
    assert(read.all? { |r| r.round_trip.same && r.refused.nil? })
  end

  def test_the_report_counts_each_kind_by_side_and_by_outcome_and_names_each_disagreement_with_its_ground_and_position
    text = H::Report.rdfxml_section(outcomes.values).join("\n")
    assert_includes text, "| a document that must be read | 10 | 4 | 4 | 2 |\n| a document that must be refused | 8 | 3 | 3 | 2 |"
    assert_includes text, "| Kind | cases | agrees | refused as listed outside | disagrees | comparison undecided |\n|---|---|---|---|---|---|\n" \
                          "| a document that must be read | 10 | 2 | 3 | 5 | 0 |\n| a document that must be refused | 8 | 2 | 2 | 4 | — |"
    assert_includes text, "taken from the list of sides, which a walker that is not the reader made, and never from the reader's refusal"
    assert_includes text, "The base the harness named for a document is the address the suite's README gives it: `#{HOME}` followed by its path."
    disagreements = text[/^### Disagreements\n\n(.*?)\n\n### /m, 1].lines.map(&:chomp)
    assert_equal 9, disagreements.size
    refused = disagreements.find { |l| l.start_with?("- in-refused") }
    assert_includes refused, "- in-refused (must be read; listed inside): refused, and the list has it inside the declared set and W3C says " \
                             "it must be read. The refusal: ground :outside (property_attribute) at line 1, column "
    assert_match(/ at line 1, column \d+: not carried by this reader: a property attribute \(7\.2\.25\)\z/, refused, "its ground and its position")
    assert_includes disagreements, "- out-read (must be read; listed outside, by the walker's `li`): read (1 triple), and the list has it outside the declared set, by li"
    assert_includes disagreements, "- un-read (must be read; listed unreadable): read (1 triple), and the list has it unreadable"
    assert_includes text, "### Comparisons left undecided\n\nNone."
    assert_includes H::Report.rdfxml_section(outcomes(max_steps: 0).values).join("\n"),
                    "### Comparisons left undecided\n\n- in-blank (must be read; listed inside): the comparison of the two graphs stopped after 1 step"
  end

  # What a run knows of a refusal is its ground, and not who refused: the load refuses for a size on the ground its reader
  # has for one, and names no ground for a reason of its own nor for an error its reader fell over.
  def test_the_report_gives_the_refusal_behind_a_disagreement_and_lays_it_to_no_one
    said = ->(runs) { H::Report.rdfxml_section([runs["in-refused"]]).join("\n")[/^### Disagreements\n\n- in-refused \(must be read; listed inside\): (.*)$/, 1] }
    assert_match(/\Arefused, and the list has it inside .* must be read\. The refusal: ground :outside \(property_attribute\) at line 1, /, said[outcomes])
    fell = Rbonto::RDFXML.stub(:read, ->(*, **) { raise ArgumentError, "the reader fell over" }) { said[outcomes] }
    assert_equal "refused, and the refusal names no ground. The refusal: no ground of a reader: the reader fell over", fell
    no_rule = Module.new { def load(*args, evolve:, **rest) = super(*args, evolve: nil, **rest) }
    kb = Rbonto::KnowledgeBase.new(sink: Rbonto::MemorySink.new).extend(no_rule)
    assert_match(/\Arefused, and the refusal names no ground\. The refusal: no ground of a reader: .*change rule/, said[outcomes(kb: kb)])
  end

  def test_of_the_triples_that_one_graph_lacks_two_are_shown_and_the_rest_counted
    graph = ->(n, p) { (1..n).map { |i| ["http://example.org/#{i}", "http://example.org/#{p}", "http://example.org/o"] } }
    entry = H::Sides::Entry.new(side: :inside, construct: nil)
    said = ->(got, want) { H::RdfxmlCases.when_read(:must_read, entry, got, want, 10).last }
    line = ->(label, i, p) { "#{label}: T(<http://example.org/#{i}>, <http://example.org/#{p}>, <http://example.org/o>)" }
    assert_equal "read 5 triples, W3C gives 2; #{line['only read', 1, 'x']}; #{line['only read', 2, 'x']}; only read: 3 more without a blank node; " \
                 "#{line['only expected', 1, 'y']}; #{line['only expected', 2, 'y']}", said[graph[5, "x"], graph[2, "y"]]
    b = ->(*ids) { ids.map { |i| [Rbonto::Blank.new(id: i), "http://example.org/p", "http://example.org/o"] } }
    assert_equal "read 1 triple, W3C gives 2", said[b["x"], b["y", "z"]], "with blank nodes there may be none to show"
  end

  def test_the_report_names_apart_another_ground_and_another_construct_and_every_refusal_by_its_ground
    text = H::Report.rdfxml_section(outcomes.values).join("\n")
    grounds = text[/^### Refused as listed outside, on another ground than :outside\n\n(.*?)\n\n### /m, 1]
    assert_includes grounds, "since W3C says the document has no fault: 1 of the 2 below."
    assert_match(/^- out-fault \(must be read; listed outside, by the walker's `property_attribute`\): ground :fault at line 1, column \d+: /, grounds)
    assert_match(/, column \d+: a node element takes one of rdf:about, rdf:ID and rdf:nodeID$/, grounds)
    assert_match(/^- out-errfault \(must be refused; listed outside, by the walker's `li`\): ground :fault at line 1, column \d+: /, grounds)
    constructs = text[/^### Refused as listed outside, where the reader names another construct than the walker\n\n(.*?)\n\n### /m, 1]
    assert_includes constructs, "A difference is reported here and is not a disagreement"
    assert_match(/^- out-construct \(must be read\): the walker names `id_on_property_element`; the reader names `parse_type_resource` at line 1, column \d+$/, constructs)
    assert_equal 1, constructs.lines.grep(/\A- /).size
    by_ground = text[/^### Every refusal, by its ground\n\n(.*)\z/m, 1]
    assert_includes by_ground, "- ground :fault: 5\n  - in-fault (must be refused), out-errfault (must be refused), out-fault, un-evalfault, un-fault (must be refused)\n"
    assert_includes by_ground, "- ground :outside (`property_attribute`: a property attribute (7.2.25)): 3\n  - in-refused, out-refused, un-other (must be refused)\n"
    assert_includes by_ground, "- ground :outside (`li`: rdf:li (7.4)): 2\n  - in-other (must be refused), out-errrefused (must be refused)\n"
    assert_includes by_ground, "- ground :outside (`parse_type_resource`: rdf:parseType=\"Resource\" (7.2.18)): 1\n  - out-construct"
  end

  # --- a failure the library does not name ---------------------------------------------

  # A knowledge base whose load raises on one document.
  class Raising < SimpleDelegator
    def load(name, text:, **rest)
      ::Kernel.raise ::IOError, "the reader fell over" if text.include?("Other")

      __getobj__.load(name, text: text, **rest)
    end
  end

  def test_a_case_in_which_the_library_raises_is_a_disagreement_named_as_a_failure_and_the_run_goes_on
    rows = [self.class.eval_row("in-same", READ, "inside\t-"), self.class.eval_row("in-raises", '<e:Other rdf:about="http://example.org/a"/>', "inside\t-"),
            self.class.error_row("in-fault", FAULT, "inside\t-")]
    runs = Dir.mktmpdir do |dir|
      H::RdfxmlCases.run(prepared(dir, rows), kb: Raising.new(Rbonto::KnowledgeBase.new(sink: Rbonto::MemorySink.new)))
    end
    assert_equal %i[agrees disagrees agrees], runs.map(&:outcome)
    assert_equal ["IOError", "the reader fell over", nil, nil], [runs[1].failure.error_class, runs[1].failure.message, runs[1].refused, runs[1].round_trip]
    text = H::Report.rdfxml_section(runs).join("\n")
    assert_match(/^- in-raises \(must be read; listed inside\): the library failed in a way it does not name: IOError: the reader fell over /, text)
    assert_match(%r{: the reader fell over \(raised at test/test_harness_sides\.rb:\d+\)$}, text)
  end

  # --- what is an error of the run ---------------------------------------------------

  def test_the_cases_are_those_the_manifest_lists_and_each_is_made_ready_with_its_side
    Dir.mktmpdir do |dir|
      ready = prepared(dir)
      assert_equal %w[ok-1 ok-2 ok-3 bad-1 bad-2 bad-3 bad-4], ready.map { |p| p.case.name }, "an entry the manifest comments out is not a case"
      assert_equal %i[must_read must_read must_read must_refuse must_refuse must_refuse must_refuse], ready.map { |p| p.case.kind }
      assert_equal [[:inside, nil], [:outside, "property_attribute"], [:inside, nil], [:inside, nil], [:outside, "property_attribute"], [:inside, nil], [:outside, "li"]],
                   ready.map { |p| [p.entry.side, p.entry.construct] }
      assert_equal [3, 1, 1, nil], ready.first(4).map { |p| p.expected&.size }, "the expected graph is read before a case is run"
      runs = H::RdfxmlCases.run(ready)
      assert_equal %i[agrees listed_outside disagrees agrees listed_outside disagrees listed_outside], runs.map(&:outcome)
      assert_equal %w[bad-2], runs.select(&:other_ground?).map { |r| r.case.name }, "rdf:bagID is the document's fault, met before its property attribute"
    end
  end

  def test_the_counts_taken_from_the_suite_s_manifest_are_held_against_the_expected_ones
    Dir.mktmpdir do |dir|
      e = assert_raises(H::RdfxmlCases::SourceError) { prepared(dir, counts: H::RdfxmlCases::W3C_COUNTS) }
      assert_equal "the suite's manifest gives other counts than the design's §8: listed 7, not 162; must_read 3, not 122; must_refuse 4, not 40", e.message
      assert_kind_of H::RunError, e
      assert_equal({ listed: 162, must_read: 122, must_refuse: 40 }, H::RdfxmlCases::W3C_COUNTS)
      assert_equal SUITE_COUNTS, H::RdfxmlCases.check_counts(prepared(dir).map(&:case), SUITE_COUNTS)
    end
  end

  def test_a_file_of_the_suite_is_read_only_at_its_listed_digest_and_none_may_be_absent
    Dir.mktmpdir do |dir|
      suite = HarnessWorld.write_suite(dir)
      digests = H::RdfxmlCases.digests(suite[:digests])
      sides = H::Sides.read(suite[:sides])
      assert_equal 11, H::RdfxmlCases.verify(suite[:dir], digests)
      File.write(File.join(suite[:dir], "ok/test001.rdf"), "<changed/>")
      e = assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.prepare(suite[:dir], digests, sides, counts: SUITE_COUNTS) }
      assert_match(/\Athe input ok\/test001\.rdf has sha256 \h{64}, not \h{64}\z/, e.message)
      assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.verify(suite[:dir], digests) }
      e = assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.read_file(suite[:dir], "unlisted.rdf", digests) }
      assert_equal "unlisted.rdf is not in the list of digests", e.message
      File.delete(File.join(suite[:dir], "bad/error004.rdf"))
      e = assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.read_file(suite[:dir], "bad/error004.rdf", digests) }
      assert_includes e.message, "the input bad/error004.rdf is absent"
      assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.digests(File.join(dir, "no-list.sha256")) }
      good = "#{'a' * 64}  ok/one.rdf\n"
      { "a line cut inside its digest" => "#{'a' * 40}\n", "a line with no path" => "#{'a' * 64}\n", "a file named twice" => good,
        "a line that is no text" => "#{'a' * 64}  ok/\xFF.rdf\n" }.each do |what, line|
        File.write(suite[:digests], good + line)
        under_each_host_encoding { |host| assert_raises(H::RdfxmlCases::SourceError, "#{what}, #{host}") { H::RdfxmlCases.digests(suite[:digests]) } }
      end
    end
  end

  def test_a_case_the_list_of_sides_does_not_name_and_an_expected_graph_that_cannot_be_read_are_errors_of_the_run
    Dir.mktmpdir do |dir|
      suite = HarnessWorld.write_suite(dir)
      digests = H::RdfxmlCases.digests(suite[:digests])
      sides = H::Sides.read(suite[:sides])
      e = assert_raises(H::RdfxmlCases::SourceError) { H::RdfxmlCases.prepare(suite[:dir], digests, sides.except("bad/error002.rdf"), counts: SUITE_COUNTS) }
      assert_equal "the list of sides has no line for bad/error002.rdf, the document of bad-2", e.message
    end
    Dir.mktmpdir do |dir|
      rows = [self.class.eval_row("in-same", READ, "inside\t-", "<http://example.org/a> <http://example.org/p> .\n")]
      e = assert_raises(H::RdfxmlCases::SourceError) { prepared(dir, rows) }
      assert_equal "the expected graph in/same.nt cannot be read as N-Triples: line 1: cannot read a term at \".\"", e.message
    end
  end

  # --- the list of sides and its walker ------------------------------------------------

  def test_the_list_of_sides_is_read_line_by_line_and_a_line_that_is_not_one_is_an_error_of_the_run
    Dir.mktmpdir do |dir|
      list = File.join(dir, "sides.tsv")
      File.write(list, "a/one.rdf\tinside\t-\nb/two.rdf\toutside\tli\nc/three.rdf\tunreadable\t-\n")
      assert_equal({ "a/one.rdf" => H::Sides::Entry.new(side: :inside, construct: nil), "b/two.rdf" => H::Sides::Entry.new(side: :outside, construct: "li"),
                     "c/three.rdf" => H::Sides::Entry.new(side: :unreadable, construct: nil) }, H::Sides.read(list))
      ["a/one.rdf\tbeside\t-\n", "a/one.rdf\tinside\tli\n", "a/one.rdf\toutside\t-\n", "a/one.rdf\tinside\n", "a/one.rdf\tinside\t-\tmore\n", "\tinside\t-\n",
       "a/\xFF.rdf\tinside\t-\n"].each do |line|
        File.write(list, "b/two.rdf\toutside\tli\n#{line}")
        under_each_host_encoding do |host|
          e = assert_raises(H::RunError, "#{line.inspect}, #{host}") { H::Sides.read(list) }
          assert_equal "the list of sides, line 2: not a path, a side and a construct", e.message
        end
      end
      File.write(list, "a/one.rdf\tinside\t-\na/one.rdf\toutside\tli\n")
      assert_equal "the list of sides names a document twice", assert_raises(H::RunError) { H::Sides.read(list) }.message
      assert_raises(H::RunError) { H::Sides.read(File.join(dir, "none.tsv")) }
    end
  end

  def test_the_list_must_be_what_the_walker_gives_on_the_documents_line_for_line
    Dir.mktmpdir do |dir|
      suite = HarnessWorld.write_suite(dir)
      documents = SUITE.map { |row| "#{row[2]}.rdf" }.sort_by(&:b)
      checked = H::Sides.check(dir: suite[:dir], documents: documents, list: suite[:sides], walker: WALKER)
      assert_equal({ list_sha256: sha(suite[:sides]), walker_sha256: sha(WALKER), documents: 7 }, checked)
      assert_equal checked, H::Sides.check(dir: "#{suite[:dir]}/", documents: documents, list: suite[:sides], walker: WALKER)

      e = assert_raises(H::RunError) { H::Sides.check(dir: suite[:dir], documents: documents.first(6), list: suite[:sides], walker: WALKER) }
      assert_equal "the list of sides is not what its walker gives on the pinned documents: 1 line differ, the first is line 7 " \
                   "(the list: \"ok/test003.rdf inside -\"; the walker: no line)", e.message
      File.write(suite[:sides], File.read(suite[:sides]).sub("bad/error004.rdf\toutside\tli", "bad/error004.rdf\toutside\tproperty_attribute"))
      e = assert_raises(H::RunError) { H::Sides.check(dir: suite[:dir], documents: documents, list: suite[:sides], walker: WALKER) }
      assert_includes e.message, "the first is line 4 (the list: \"bad/error004.rdf outside property_attribute\"; the walker: \"bad/error004.rdf outside li\")"
      e = assert_raises(H::RunError) { H::Sides.check(dir: suite[:dir], documents: documents, list: suite[:sides], walker: File.join(dir, "no-walker.rb")) }
      assert_equal "no-walker.rb is absent", e.message
    end
  end

  def test_the_table_of_names_sets_every_construct_the_reader_refuses_beside_one_name_of_the_walker
    assert_equal Rbonto::RDFXML::NOT_CARRIED.keys.sort, (H::Sides::NAMES.values.flatten + H::Sides::READER_ONLY).sort,
                 "each key of the reader once: beside a name of the walker, or among those the walker cannot see"
    assert H::Sides.same_construct?("xml_declaration", :encoding)
    assert H::Sides.same_construct?("xml_declaration", :xml_version)
    refute H::Sides.same_construct?("li", :property_attribute)
    refute H::Sides.same_construct?("a name the walker does not have", :li)
    listed = H::Sides.read.values
    assert_equal 169, listed.size, "the committed list"
    assert_empty listed.filter_map(&:construct).uniq - H::Sides::NAMES.keys, "every construct the committed list names is in the table"
  end
end
