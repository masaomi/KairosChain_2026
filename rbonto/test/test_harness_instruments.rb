# frozen_string_literal: true

require_relative "test_helper"
require "minitest/mock"
require_relative "../harness/common"
require_relative "../harness/ntriples"
require_relative "../harness/graph_compare"
require_relative "../harness/assignment"
require_relative "../harness/round_trip"

# Author's tests of the instruments the harness judges with (design §5 step 2, §9): the reader of N-Triples, the
# comparison of graphs, the search for an assignment of blank nodes, and the round trip of canonical text. An
# instrument that could not fail would show nothing, so the first two are shown to report a difference of one
# term, one language tag, one datatype and one missing triple, and the others the differences they are asked
# for. Every graph and text below was written by the author for
# the test; none is W3C's.
class TestHarnessInstruments < Minitest::Test
  H = Rbonto::Harness
  EX = "http://example.org/"
  XSD = Rbonto::NS::XSD

  def iri(local) = "#{EX}#{local}"
  def blank(id, scope = "x") = Rbonto::Blank.new(id: "#{scope}##{id}")
  def lit(lexical, lang: nil) = Rbonto::Literal.new(lexical: lexical, lang: lang)
  def typed(lexical, datatype) = Rbonto::Literal.new(lexical: lexical, datatype: "#{XSD}#{datatype}")

  # --- N-Triples ----------------------------------------------------------------

  NT = <<~TEXT
    <http://example.org/a> <http://example.org/p> <http://example.org/b> .
    _:x <http://example.org/q> "v"@en .
    _:x <http://example.org/n> "7"^^<http://www.w3.org/2001/XMLSchema#integer> .
  TEXT

  def test_n_triples_are_read_into_the_library_s_terms
    text = <<~NT
      # a comment
      <http://example.org/a> <http://example.org/p> <http://example.org/b> .
      _:x <http://example.org/p> "t\\"q\\" \\u00E9\\n"@EN-gb .
      <http://example.org/a> <http://example.org/n> "7"^^<http://www.w3.org/2001/XMLSchema#integer> . # trailing
    NT
    got = H::NTriples.read(text)
    assert_equal ["http://example.org/a", "http://example.org/p", "http://example.org/b"], got[0]
    assert_equal [Rbonto::Blank.new(id: "nt#x"), "http://example.org/p", Rbonto::Literal.new(lexical: "t\"q\" é\n", lang: "en-gb")], got[1]
    assert_equal Rbonto::Literal.new(lexical: "7", datatype: Rbonto::V::XSD_INTEGER), got[2].last
    e = assert_raises(H::NTriples::Error) { H::NTriples.read("<http://example.org/a> <http://example.org/p> .") }
    assert_includes e.message, "line 1"
    assert_raises(H::NTriples::Error) { H::NTriples.read('"lit" <http://example.org/p> <http://example.org/b> .') }
    e = assert_raises(H::NTriples::Error) { H::NTriples.read("<http://example.org/a> <http://example.org/p> <http://example.org/b> #{'x' * 500}") }
    assert_operator e.message.length, :<, 100, "what an error shows of a line is cut"
  end

  def test_the_reader_of_n_triples_gives_another_graph_for_one_term_one_language_tag_one_datatype_and_one_missing_triple
    read = H::NTriples.read(NT)
    assert_equal [[iri("a"), iri("p"), iri("b")], [blank("x", "nt"), iri("q"), lit("v", lang: "en")], [blank("x", "nt"), iri("n"), typed("7", "integer")]], read
    changed = {
      "one term" => [NT.sub("/b>", "/c>"), 0, iri("c")],
      "one language tag" => [NT.sub("@en", "@fr"), 1, lit("v", lang: "fr")],
      "one datatype" => [NT.sub("#integer", "#int"), 2, typed("7", "int")],
      "no language tag" => [NT.sub("@en", ""), 1, lit("v")],
      "one blank node for an IRI" => [NT.sub("_:x <http://example.org/q>", "<http://example.org/x> <http://example.org/q>"), 1, iri("x")]
    }
    changed.each do |what, (nt, line, term)|
      other = H::NTriples.read(nt)
      differing = (0...3).reject { |i| other[i] == read[i] }
      assert_equal [line], differing, what
      assert_includes other[line], term, what
      assert_equal :different, H::GraphCompare.compare(other, read).verdict, what
    end
    missing = H::NTriples.read(NT.lines.first(2).join)
    assert_equal read.first(2), missing
    assert_equal :different, H::GraphCompare.compare(missing, read).verdict, "one missing triple"
    assert_equal :same, H::GraphCompare.compare(H::NTriples.read(NT.sub("@en", "@EN").gsub("_:x", "_:other")), read).verdict,
                 "a language tag in another case and a blank node under another label are the same graph"
  end

  # The lines end, and a term ends, where the grammar of N-Triples has it.
  def test_a_line_ends_at_a_carriage_return_too_and_a_label_ends_before_a_comment
    line = "<http://example.org/a> <http://example.org/p> <http://example.org/b> ."
    triple = [iri("a"), iri("p"), iri("b")]
    ["# c\r#{line}\r", "#{line} # c\r#{line}\n", "\r\n#{line}\r\n"].zip([1, 2, 1]).each { |text, n| assert_equal [triple] * n, H::NTriples.read(text), text.inspect }
    assert_includes assert_raises(H::NTriples::Error) { H::NTriples.read("#{line}\r\n#{line}\rno\n") }.message, "line 3"
    assert_equal [[blank("a", "nt"), "urn:p", blank("a", "nt")]], H::NTriples.read("_:a <urn:p> _:a.#note.")
    assert_equal [[blank("a.b-c", "nt"), "urn:p", blank("1", "nt")]], H::NTriples.read("_:a.b-c <urn:p> _:1 .")
    ["_:a,b", "_:-x", "_:a."].each { |label| assert_raises(H::NTriples::Error, label) { H::NTriples.read("#{label} <urn:p> <urn:o> .") } }
  end

  # The first and the last character of each range the grammar gives, and those just outside it (RDF 1.1 N-Triples,
  # section 7: PN_CHARS_BASE for the first character of a label, PN_CHARS for a later one).
  def test_a_label_is_of_the_characters_the_grammar_gives
    reads = lambda do |label|
      H::NTriples.read("_:#{label} <urn:p> <urn:o> .") == [[blank(label, "nt"), "urn:p", "urn:o"]]
    rescue H::NTriples::Error
      false
    end
    char = ->(code) { [code].pack("U") }
    base = [[0x41, 0x5A], [0x61, 0x7A], [0xC0, 0xD6], [0xD8, 0xF6], [0xF8, 0x2FF], [0x370, 0x37D], [0x37F, 0x1FFF], [0x200C, 0x200D],
            [0x2070, 0x218F], [0x2C00, 0x2FEF], [0x3001, 0xD7FF], [0xF900, 0xFDCF], [0xFDF0, 0xFFFD], [0x10000, 0xEFFFF]]
    base.flatten.each { |code| assert reads[char[code]], format("U+%04X begins a label", code) }
    base.flat_map { |first, last| [first - 1, last + 1] }.grep_v(0xD800..0xDFFF).each { |code| refute reads[char[code]], format("U+%04X begins none", code) }
    later = [0x2D, 0xB7, 0x300, 0x36F, 0x203F, 0x2040]
    assert_equal [[false, true]], later.map { |code| [reads[char[code]], reads["a#{char[code]}"]] }.uniq, "only after the first"
    [0x2C, 0xAA, 0xB5, 0xB6, 0xB8, 0x203E, 0x2041].each { |code| refute reads["a#{char[code]}b"], format("U+%04X stands in none", code) }
    assert_equal [true] * 4, ["_", ":", "0", "9.a"].map(&reads)
  end

  def test_an_escape_that_names_no_character_is_an_error_that_names_the_line
    ['"\\uD800"', '"\\U00110000"', '<http://example.org/\\uDFFF>', '"1"^^<http://example.org/\\UFFFFFFFF>'].each do |term|
      e = assert_raises(H::NTriples::Error, term) { H::NTriples.read("# one\n<urn:s> <urn:p> #{term} .") }
      assert_equal "line 2: an escape that names no character", e.message
    end
    assert_equal lit("\u{1F600}"), H::NTriples.read('<urn:s> <urn:p> "\\U0001F600" .').first.last
  end

  # W3C's graph and the reader's are of one class of text values. Were that class to lose something, both graphs
  # would lose it, and they would look the same: so each value is held against its line.
  def test_a_class_of_text_values_that_loses_something_is_noticed_on_reading_w3c_s_graph
    whole = Rbonto::Literal.method(:new)
    { "a language tag" => ->(lexical:, datatype: Rbonto::V::XSD_STRING, lang: nil) { whole.call(lexical: lexical, datatype: lang ? Rbonto::V::LANG_STRING : datatype) },
      "a datatype" => ->(lexical:, datatype: nil, lang: nil) { whole.call(lexical: lexical, lang: lang) },
      "a character" => ->(lexical:, **rest) { whole.call(lexical: lexical.chop, **rest) },
      "a character of the very String it was given" => ->(lexical:, **rest) { lexical.chop!.then { whole.call(lexical: lexical, **rest) } } }.each do |lost, losing|
      Rbonto::Literal.stub(:new, losing) do
        e = assert_raises(H::NTriples::Error, lost) { H::NTriples.read(NT) }
        assert_match(/\Aline [23]: the library's text value does not hold what the line gives\z/, e.message)
      end
    end
  end

  # --- the comparison of graphs ---------------------------------------------------

  def test_graphs_are_compared_up_to_the_names_of_blank_nodes
    chain = [[blank(1), "p", blank(2)], [blank(2), "p", blank(3)], [blank(3), "q", "o"]]
    renamed = [[blank(:c, "y"), "q", "o"], [blank(:a, "y"), "p", blank(:b, "y")], [blank(:b, "y"), "p", blank(:c, "y")]]
    other_end = [[blank(:a, "y"), "p", blank(:b, "y")], [blank(:b, "y"), "p", blank(:c, "y")], [blank(:a, "y"), "q", "o"]]
    assert_equal :same, H::GraphCompare.compare(chain, renamed).verdict
    assert_equal :different, H::GraphCompare.compare(chain, other_end).verdict
    ring = ->(n, scope) { (0...n).map { |i| [blank(i, scope), "p", blank((i + 1) % n, scope)] } }
    two = ring[3, "a"] + (0...3).map { |i| [blank("z#{i}", "a"), "p", blank("z#{(i + 1) % 3}", "a")] }
    assert_equal :same, H::GraphCompare.compare(ring[6, "a"], ring[6, "b"]).verdict
    assert_equal :different, H::GraphCompare.compare(ring[6, "b"], two).verdict
    assert_equal :undecided, H::GraphCompare.compare(ring[6, "a"], ring[6, "b"], max_steps: 2).verdict, "past its bound it does not guess"
  end

  def test_ground_differences_are_named_and_duplicates_do_not_count
    r = H::GraphCompare.compare([%w[a p b], %w[a p b]], [%w[a p b]])
    assert_equal :same, r.verdict
    twice = [[blank(:x), "p", "o"], [blank(:x), "p", "o"]]
    [[twice, twice.first(1)], [twice.first(1), twice]].each { |one, other| assert_equal :same, H::GraphCompare.compare(one, other).verdict, "nor with a blank node" }
    r = H::GraphCompare.compare([%w[a p b]], [%w[a p c]])
    assert_equal [:different, [%w[a p b]], [%w[a p c]]], [r.verdict, r.only_in_first, r.only_in_second]
  end

  # Colours do not settle these, and the first choice of the search is wrong for some order of the labels: it has to
  # go back, and to free what it had taken.
  def test_the_search_goes_back_and_frees_the_names_it_had_taken
    edges = ->(scope, pairs) { pairs.map { |a, b| [blank(a, scope), "p", blank(b, scope)] } }
    pairs = [[0, 1], [2, 3], [4, 5]]
    [0, 1, 2, 3, 4, 5].permutation.first(200).each do |to|
      other = edges["b", pairs.map { |a, b| [to[a], to[b]] }]
      assert_equal :same, H::GraphCompare.compare(edges["a", pairs], other).verdict, to.inspect
    end
    assert_equal :same, H::GraphCompare.compare(edges["a", [[3, 2], [4, 0]]], edges["b", [[1, 2], [4, 3]]]).verdict
    # A ring of three and one of four: a node of the one taken for a node of the other shows only where the ring closes.
    rings = [[0, 1], [1, 2], [2, 0], [3, 4], [4, 5], [5, 6], [6, 3]]
    (0..6).each do |shift|
      assert_equal :same, H::GraphCompare.compare(edges["a", rings], edges["b", rings.rotate(shift)]).verdict, "beginning at the triple #{shift}"
    end
  end

  # A graph with blank nodes, and the same graph under other labels and in another order.
  def graph(scope, object: iri("o"), lang: "en", datatype: "integer", drop: nil)
    b1, b2 = blank(:one, scope), blank(:two, scope)
    triples = [[b1, iri("q"), lit("v", lang: lang)], [b1, iri("n"), typed("7", datatype)], [b1, iri("r"), b2], [b2, iri("p"), object],
               [iri("a"), iri("p"), iri("b")]]
    triples.delete_at(drop) if drop
    scope == "x" ? triples : triples.reverse
  end

  def test_the_comparison_tells_one_term_one_language_tag_one_datatype_and_one_missing_triple
    assert_equal :same, H::GraphCompare.compare(graph("x"), graph("y")).verdict
    { "one term" => { object: iri("o2") }, "one language tag" => { lang: "fr" }, "one datatype" => { datatype: "int" },
      "one missing triple that holds a blank node" => { drop: 3 }, "one missing triple that holds none" => { drop: 4 },
      "one blank node for a term" => { object: blank(:three, "y") } }.each do |what, change|
      [[graph("x"), graph("y", **change)], [graph("y", **change), graph("x")]].each do |first, second|
        assert_equal :different, H::GraphCompare.compare(first, second).verdict, what
      end
    end
    r = H::GraphCompare.compare(graph("x"), graph("y", drop: 4))
    assert_equal [[[iri("a"), iri("p"), iri("b")]], []], [r.only_in_first, r.only_in_second], "a triple without a blank node that one side lacks is named"
  end

  def test_a_renaming_of_blank_nodes_that_is_not_one_to_one_is_not_accepted
    # Each of these two maps into the other when two blank nodes may take one name; no one-to-one renaming exists.
    fan_in = [[blank(:a), "p", blank(:b)], [blank(:c), "p", blank(:b)]]
    fan_out = [[blank(:u, "y"), "p", blank(:v, "y")], [blank(:u, "y"), "p", blank(:w, "y")]]
    assert_equal :different, H::GraphCompare.compare(fan_in, fan_out).verdict
    assert_equal :different, H::GraphCompare.compare(fan_out, fan_in).verdict
    two = [[blank(:a), "p", "o"], [blank(:b), "p", "o"]]
    one = [[blank(:z, "y"), "p", "o"]]
    assert_equal :different, H::GraphCompare.compare(two, one).verdict, "two blank nodes do not become one"
    assert_equal :different, H::GraphCompare.compare(one, two).verdict
    loop_and_tail = [[blank(:a), "p", blank(:a)], [blank(:a), "p", blank(:b)]]
    two_step = [[blank(:u, "y"), "p", blank(:v, "y")], [blank(:v, "y"), "p", blank(:u, "y")]]
    assert_equal :different, H::GraphCompare.compare(two_step, loop_and_tail).verdict
    assert_equal :same, H::GraphCompare.compare(fan_in, [[blank(1, "y"), "p", blank(2, "y")], [blank(3, "y"), "p", blank(2, "y")]]).verdict
  end

  # --- the search for an assignment -------------------------------------------------

  def held(*triples)
    graph = Rbonto::Graph.new
    origin = Rbonto::Graph::Origin.declared(node: nil, set: "t")
    triples.each { |t| graph.add(t, rank: 0, origin: origin) }
    graph
  end

  HELD = lambda do |t|
    [[t.iri("a"), t.iri("p"), t.iri("b")], [t.iri("b"), t.iri("q"), t.lit("v", lang: "en")], [t.iri("b"), t.iri("n"), t.typed("7", "integer")]]
  end

  def asked(predicate: iri("q"), lang: "en", datatype: "integer")
    x, y = blank(:x, "asked"), blank(:y, "asked")
    [[x, iri("p"), y], [y, predicate, lit("v", lang: lang)], [y, iri("n"), typed("7", datatype)]]
  end

  def test_an_assignment_of_blank_nodes_to_terms_of_the_graph_is_found
    found = H::Assignment.search(held(*HELD[self]), asked)
    assert_equal [:found, { blank(:x, "asked") => iri("a"), blank(:y, "asked") => iri("b") }, []], [found.verdict, found.assignment, found.unplaced]
    assert_equal [:found, {}], H::Assignment.search(held(*HELD[self]), []).then { |r| [r.verdict, r.assignment] }, "nothing asked is held"
    ground = H::Assignment.search(held(*HELD[self]), [[iri("a"), iri("p"), iri("b")]])
    assert_equal [:found, 1], [ground.verdict, ground.steps], "a triple without a blank node is looked up"
  end

  def test_the_search_tells_one_term_one_language_tag_one_datatype_and_one_missing_triple
    { "one term" => asked(predicate: iri("q2")), "one language tag" => asked(lang: "fr"), "one datatype" => asked(datatype: "int") }.each do |what, triples|
      none = H::Assignment.search(held(*HELD[self]), triples)
      assert_equal [:none, nil, triples], [none.verdict, none.assignment, none.unplaced], what
    end
    HELD[self].each_index do |i|
      fewer = HELD[self].dup.tap { |facts| facts.delete_at(i) }
      assert_equal :none, H::Assignment.search(held(*fewer), asked).verdict, "one missing triple (#{i})"
    end
    lacking = H::Assignment.search(held(*HELD[self]), [[iri("a"), iri("p"), iri("c")]])
    assert_equal [:none, [[iri("a"), iri("p"), iri("c")]]], [lacking.verdict, lacking.unplaced]
  end

  def test_an_assignment_need_not_be_one_to_one_and_a_blank_node_stands_for_any_one_term
    x, y = blank(:x, "asked"), blank(:y, "asked")
    looped = held([iri("a"), iri("p"), iri("a")])
    assert_equal({ x => iri("a"), y => iri("a") }, H::Assignment.search(looped, [[x, iri("p"), y]]).assignment, "two blank nodes may stand for one term")
    assert_equal :found, H::Assignment.search(looped, [[x, iri("p"), x]]).verdict
    assert_equal :none, H::Assignment.search(held([iri("a"), iri("p"), iri("b")]), [[x, iri("p"), x]]).verdict, "one blank node does not stand for two terms"
    mixed = held([iri("a"), iri("q"), lit("v")], [blank(1, "premise"), iri("p"), iri("a")])
    assert_equal({ x => lit("v") }, H::Assignment.search(mixed, [[iri("a"), iri("q"), x]]).assignment, "a blank node may stand for a text value")
    assert_equal({ y => blank(1, "premise") }, H::Assignment.search(mixed, [[y, iri("p"), iri("a")]]).assignment, "and for a blank node of the graph")
  end

  def test_triples_that_share_no_blank_node_are_asked_apart_so_those_without_an_assignment_are_named
    x, y, z = blank(:x, "asked"), blank(:y, "asked"), blank(:z, "asked")
    graph = held([iri("a"), iri("type"), iri("C")], [iri("a"), iri("p"), iri("b")])
    here = [[x, iri("type"), iri("C")], [x, iri("p"), z]]
    not_here = [[y, iri("type"), iri("Z")]]
    none = H::Assignment.search(graph, here + not_here)
    assert_equal [:none, not_here], [none.verdict, none.unplaced]
    assert_equal [here, not_here], H::Assignment.parts(here + not_here)
    assert_equal [[here[0], not_here[0], [x, iri("q"), y]]], H::Assignment.parts([here[0], not_here[0], [x, iri("q"), y]]), "a triple may join two parts"
  end

  def test_a_search_cut_short_by_its_bound_says_so_and_never_that_there_is_no_assignment
    x, z = blank(:x, "asked"), blank(:z, "asked")
    graph = held(*(1..50).map { |i| [iri("s#{i}"), iri("p"), iri("o")] })
    triples = [[x, iri("p"), iri("o")], [x, iri("q"), iri("o")]]
    assert_equal [:none, 50], H::Assignment.search(graph, triples).then { |r| [r.verdict, r.steps] }, "fifty facts tried, each a step"
    assert_equal [:none, 50], H::Assignment.search(graph, triples, max_steps: 50).then { |r| [r.verdict, r.steps] }, "a search that ends at its bound has ended"
    cut = H::Assignment.search(graph, triples, max_steps: 49)
    assert_equal [:cut_short, 49, nil, []], [cut.verdict, cut.steps, cut.assignment, cut.unplaced]
    assert_equal :cut_short, H::Assignment.search(graph, triples, max_steps: 0).verdict
    decided = H::Assignment.search(graph, triples + [[z, iri("r"), iri("o")]], max_steps: 10)
    assert_equal [:none, [[z, iri("r"), iri("o")]]], [decided.verdict, decided.unplaced], "a part with no assignment decides, whatever was cut short beside it"
    found = H::Assignment.search(graph, [[x, iri("p"), iri("o")], [z, iri("p"), iri("o")]], max_steps: 2)
    assert_equal [:found, 2], [found.verdict, found.steps]
  end

  # --- the round trip of canonical text -----------------------------------------------

  def read_set(body)
    doc = %(<rdf:RDF xmlns:rdf="#{Rbonto::NS::RDF}" xmlns:e="#{EX}" xml:base="#{EX}doc">#{body}</rdf:RDF>)
    out = Rbonto::KnowledgeBase.new(sink: Rbonto::MemorySink.new).load("doc", text: doc, syntax: :rdfxml, evolve: "Evolve(deny: :all)")
    assert out.effective, out.record[:why]
    out.kb
  end

  def test_the_canonical_text_of_a_set_read_from_rdfxml_reads_back_at_the_set_s_digest
    kb = read_set('<e:C rdf:ID="a"><e:p xml:lang="en">"quoted" \\ back #{1 + 1} é&#10;next</e:p><e:q><e:D/></e:q></e:C>')
    check = H::RoundTrip.of_set(kb, "doc", name: "a document")
    assert_equal ["a document", kb.set("doc").digest, true, nil, nil], [check.name, check.digest, check.same, check.detail, check.failure]
    assert_equal "\"quoted\" \\ back \#{1 + 1} é\nnext", kb.triples("doc").map(&:last).grep(Rbonto::Literal).first.lexical
  end

  def test_the_round_trip_fails_when_the_text_gives_another_digest_or_cannot_be_read
    kb = read_set('<e:C rdf:ID="a"><e:p xml:lang="en">v</e:p></e:C>')
    text, digest = kb.text("doc"), kb.set("doc").digest
    assert H::RoundTrip.check(name: "n", text: text, digest: digest).same
    { "one term" => text.sub("#{EX}p", "#{EX}q"), "one language tag" => text.sub('lang: "en"', 'lang: "fr"'),
      "one missing triple" => text.lines.first(2).join, "another change rule" => text.sub("Evolve(deny: :all)", "Evolve(allow: :all)") }.each do |what, other|
      refute_equal text, other, what
      check = H::RoundTrip.check(name: "n", text: other, digest: digest)
      refute check.same, what
      assert_match(/\Adigest \h{64} differs from the expected #{digest}\z/, check.detail, what)
    end
    unread = H::RoundTrip.check(name: "n", text: "#{text}T(", digest: digest)
    assert_equal [false, true], [unread.same, unread.detail.include?("syntax error")]
    refute H::RoundTrip.check(name: "n", text: text, digest: "0" * 64).same
  end

  def test_a_round_trip_in_which_the_library_raises_is_a_failure_that_is_kept
    broken = Object.new
    def broken.text(_set) = raise(TypeError, "no text")
    check = H::RoundTrip.of_set(broken, "doc", name: "a document")
    assert_equal ["a document", false, "TypeError", "no text"], [check.name, check.same, check.failure.error_class, check.failure.message]
  end

  # --- what the report shows of a document ----------------------------------------------

  def test_a_text_taken_from_a_document_is_shown_on_one_line_and_cut
    assert_equal "a b c", H.bounded(" a\n\tb  c ")
    assert_equal "#{'x' * 160}...", H.bounded("x" * 500)
    assert_equal "xxx...", H.bounded("x" * 500, 3)
    assert_equal "a?b", H.bounded("a\xFFb".b)
    assert_equal ["1 triple", "0 triples", "2 triples"], [1, 0, 2].map { |n| H.count(n, "triple") }
  end

  def test_what_a_record_says_of_a_refusal_is_read_with_its_ground_and_its_position
    kb = Rbonto::KnowledgeBase.new(sink: Rbonto::MemorySink.new)
    doc = %(<rdf:RDF xmlns:rdf="#{Rbonto::NS::RDF}" xmlns:e="#{EX}">\n  <e:C rdf:about="#{EX}a"\n       e:p="v"/>\n</rdf:RDF>)
    refused = H.refused(kb.load("d", text: doc, source: "a name: with (marks)", syntax: :rdfxml, evolve: "Evolve(deny: :all)").record, "a name: with (marks)")
    assert_equal [:outside, :property_attribute, nil, "line 2, column 3", "not carried by this reader: a property attribute (7.2.25)"],
                 [refused.ground, refused.not_carried, refused.bound, refused.position, refused.message]
    assert_equal "ground :outside (property_attribute) at line 2, column 3: not carried by this reader: a property attribute (7.2.25)", refused.to_s
    deep = H.refused(kb.load("d", text: doc, source: "s", syntax: :rdfxml, evolve: "Evolve(deny: :all)",
                                  limits: Rbonto::RDFXML::Limits.new(max_element_depth: 1)).record, "s")
    assert_equal "ground :bound (max_element_depth) at line 2, column 3: elements nest deeper than 1", deep.to_s
    no_reader = H.refused(kb.load("d", text: doc, source: "s", syntax: :rdfxml).record, "s")
    assert_nil no_reader.ground
    assert_match(/\Ano ground of a reader: an RDF\/XML text cannot carry its change rule/, no_reader.to_s)
  end
end
