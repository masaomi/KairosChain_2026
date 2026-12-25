# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"
require "uri"

# Author's tests of the amended load (design S2-1, S2-4): a load names the syntax its text is read as, and for a
# syntax that cannot carry an Evolve node the host names the node, on the record. For DSL text INV-4 stands.
class TestLoadSyntax < Minitest::Test
  include RbontoTest

  RDFXML = <<~XML
    <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:rdfs="http://www.w3.org/2000/01/rdf-schema#"
             xmlns:e="http://example.org/t#" xml:base="http://example.org/t">
      <rdfs:Class rdf:ID="C"><rdfs:subClassOf rdf:resource="#D"/><rdfs:label xml:lang="en">a class</rdfs:label></rdfs:Class>
      <e:C rdf:about="#a"/>
    </rdf:RDF>
  XML

  def kb = RbontoTest.standard

  def load_xml(text = RDFXML, name: "x", evolve: "Evolve(deny: :all)", **opts)
    kb.load(name, text: text, source: "x.rdf", syntax: :rdfxml, evolve: evolve, grant: :confirmed, **opts)
  end

  def test_an_rdfxml_text_becomes_a_fact_set_of_t_nodes_with_the_change_rule_the_host_named
    out = load_xml
    assert out.effective, out.record[:why]
    set = out.kb.set("x")
    assert_equal :facts, set.role
    assert_equal %i[Evolve T T T T], set.nodes.map(&:head)
    assert_equal "Evolve(deny: :all)", set.evolve.to_s
    closure = out.kb.reason(facts: ["x"])
    assert closure.holds?(triple("EX.a, RDF.type, EX.D")), "cax-sco over the facts read from RDF/XML"
  end

  def test_the_record_keeps_the_syntax_the_digest_of_the_text_the_named_change_rule_and_where_each_node_was_read
    record = load_xml.record
    assert_equal :accepted, record[:outcome]
    assert_equal :rdfxml, record[:syntax]
    assert_equal Digest::SHA256.hexdigest(RDFXML), record[:text_digest]
    assert_equal :host, record[:evolve_by]
    assert_equal "Evolve(deny: :all)", record[:evolve].to_s
    assert_equal ["(evolve named in the load):1:1", "x.rdf:3:3", "x.rdf:3:26", "x.rdf:3:62", "x.rdf:4:3"], record[:spans]
    assert_equal record[:after], record[:nodes].then { |nodes| Rbonto::Canonical.set_digest(nodes) }
  end

  def test_a_dsl_load_is_recorded_as_such_and_names_no_change_rule
    record = kb.load("d", text: facts_text(["T(EX.a, EX.p, EX.b)"]), grant: :confirmed).record
    assert_equal :accepted, record[:outcome]
    assert_equal :dsl, record[:syntax]
    assert_nil record[:evolve_by]
  end

  def test_the_bounds_the_host_names_are_the_reader_s_and_the_defaults_hold_when_it_names_none
    tight = Rbonto::RDFXML::Limits.new(max_element_depth: 2)
    out = load_xml(limits: tight)
    refute out.effective
    assert_equal [:bound, :max_element_depth], [out.record[:ground], out.record[:bound]]
    assert_equal [:Limits, tight.to_h], [out.record[:limits].head, out.record[:limits].kwargs]

    assert load_xml(limits: Rbonto::RDFXML::Limits.new(max_element_depth: 3)).effective
    assert_nil load_xml.record[:limits], "none named: the reader's defaults are in force"
    assert_includes load_xml(limits: { max_element_depth: 2 }).record[:why], "limits: names an RDFXML::Limits"
    dsl = kb.load("d", text: facts_text(["T(EX.a, EX.p, EX.b)"]), grant: :confirmed, limits: tight)
    assert_includes dsl.record[:why], "limits: names the bounds of a reader of an outside syntax"
  end

  def test_an_outside_text_that_names_no_change_rule_is_refused_and_recorded
    out = load_xml(evolve: nil)
    refute out.effective
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "cannot carry its change rule"
    assert_nil out.kb.set("x")
  end

  def test_what_the_host_names_must_be_one_evolve_node
    ["T(RDF.type, RDF.type, RDF.Property)", "Evolve(deny: :all)\nEvolve(allow: :all)", "", "Evolve(deny: :everything)",
     "system('true')"].each do |bad|
      out = load_xml(evolve: bad)
      assert_equal :refused, out.record[:outcome], bad
    end
    node = Rbonto::Reader.read("Evolve(allow: [:add], by: :human)").first
    assert load_xml(evolve: node).effective
  end

  # DSL text or a node, as the interface says: a value that only prints like a change rule is none.
  def test_a_change_rule_is_text_or_a_node_and_nothing_that_prints_like_one
    like = Class.new { def to_s = "Evolve(allow: :all)" }.new
    [:"Evolve(allow: :all)", like, ["Evolve(allow: :all)"]].each do |value|
      out = load_xml(evolve: value)
      refute out.effective, value.inspect
      assert_match(/\Aevolve: names the change rule as DSL text or as a node, got /, out.record[:why])
      assert_equal :host, out.record[:evolve_by]
    end
  end

  # The host's Strings are copied when the load begins: a host that uses one String for several loads changes no set.
  def test_the_names_of_the_set_and_of_the_source_are_the_ones_the_load_was_given
    [[RDFXML, { syntax: :rdfxml, evolve: "Evolve(deny: :all)" }], [facts_text(["T(EX.a, EX.p, EX.b)"]), {}]].each do |text, named|
      name = +"x"
      label = +"mine"
      set = kb.load(name, text: text, source: label, grant: :confirmed, **named).kb.set("x")
      [name, label].each { |given| given.replace("other") }
      assert_equal ["x", "mine", "mine"], [set.name, set.source, set.nodes.last.span.source]
    end
  end

  def test_the_name_a_proposal_was_given_is_copied_too
    name = +"d"
    out = kb.load("d", text: facts_text(["T(EX.a, EX.p, EX.b)"], evolve: "Evolve(allow: :all)"), grant: :confirmed).kb
            .propose(name, :add, node: Rbonto::Reader.read(%(T("urn:a", "urn:p", "urn:b"))).first)
    assert out.effective, out.record[:why]
    name.replace("other")
    assert_equal "d", out.kb.set("d").name
  end

  def test_a_dsl_text_carries_its_own_change_rule_and_a_load_that_names_another_is_refused
    out = kb.load("d", text: facts_text(["T(EX.a, EX.p, EX.b)"]), evolve: "Evolve(allow: :all)", grant: :confirmed)
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "a DSL text carries its own Evolve"
    none = kb.load("d", text: %(Prefix(:EX, "#{EX}")\nT(EX.a, EX.p, EX.b)), evolve: "Evolve(deny: :all)", grant: :confirmed)
    assert_equal :refused, none.record[:outcome], "INV-4 stands for DSL text: no Evolve in the text, no set"
    based = kb.load("d", text: facts_text(["T(EX.a, EX.p, EX.b)"]), base: "http://example.org/", grant: :confirmed)
    assert_equal :refused, based.record[:outcome]
  end

  def test_an_unknown_syntax_and_a_role_other_than_facts_are_refused
    assert_includes kb.load("x", text: RDFXML, syntax: :turtle, evolve: "Evolve(deny: :all)").record[:why], "unknown syntax"
    assert_includes load_xml(role: :rules).record[:why], "it cannot be loaded as rules"
  end

  def test_the_named_change_rule_decides_proposals_on_the_set
    open = load_xml(evolve: "Evolve(allow: [:add], by: :human)")
    node = Rbonto::Reader.read('T(IRI("http://example.org/t#b"), RDF.type, IRI("http://example.org/t#C"))').first
    assert open.kb.propose("x", :add, node: node, role: :human).effective
    refute open.kb.propose("x", :add, node: node, role: :agent).effective
    refute open.kb.propose("x", :retract, node: node, role: :human).effective
    refute load_xml.kb.propose("x", :add, node: node, role: :human).effective
  end

  def test_a_set_read_from_rdfxml_is_restored_from_its_canonical_text_under_its_digest
    out = load_xml
    digest = out.kb.set("x").digest
    text = out.kb.text("x")
    assert text.start_with?("Evolve(deny: :all)\nT(IRI(")
    restored = kb.load("x", text: text, grant: :confirmed, expected: digest)
    assert restored.effective, restored.record[:why]
    assert_equal digest, restored.kb.set("x").digest
    again = load_xml(expected: digest)
    assert again.effective, "the same text and the same change rule give the same set"
    other = load_xml(evolve: "Evolve(allow: [:add])", expected: digest)
    assert_includes other.record[:why], "differs from the expected", "the change rule is part of the set"
  end

  def test_a_refusal_for_a_construct_the_reader_does_not_carry_says_which
    text = RDFXML.sub('<e:C rdf:about="#a"/>', '<e:C rdf:about="#a" e:p="v"/>')
    record = load_xml(text).record
    assert_equal :refused, record[:outcome]
    assert_equal [:outside, :property_attribute, nil], [record[:ground], record[:not_carried], record[:bound]]
    assert_includes record[:why], "x.rdf:4:3: not carried by this reader: a property attribute"
    broken = load_xml(RDFXML.sub("</rdf:RDF>", "")).record
    assert_equal :refused, broken[:outcome]
    assert_equal [:fault, nil, nil], [broken[:ground], broken[:not_carried], broken[:bound]]
  end

  def test_the_base_a_load_names_serves_a_document_that_names_none
    text = RDFXML.sub(' xml:base="http://example.org/t"', "")
    refused = load_xml(text).record
    assert_equal [:refused, :base, nil, nil], [refused[:outcome], refused[:ground], refused[:not_carried], refused[:bound]]
    assert_includes refused[:why], 'x.rdf:3:3: rdf:ID="C" needs a base and none is in scope'
    out = load_xml(text, base: "http://example.org/t")
    assert out.effective, out.record[:why]
    assert_equal "http://example.org/t", out.record[:base]
    assert_includes out.kb.triples("x"), triple("EX.a, RDF.type, EX.C")
  end

  # The four grounds of the reader (design S2-1) are kept by the record. A load refused for another reason, by
  # the load itself or by the reader of the DSL, has none of them.
  def test_a_refused_rdfxml_load_records_the_ground_and_the_bound_that_was_met
    deep = (1..40).reduce("<e:C/>") { |inner, _| "<e:C><e:p>#{inner}</e:p></e:C>" }
    nested = load_xml(RDFXML.sub('<e:C rdf:about="#a"/>', deep)).record
    assert_equal [:refused, :bound, :max_element_depth, nil], [nested[:outcome], nested[:ground], nested[:bound], nested[:not_carried]]
    assert_includes nested[:why], "elements nest deeper than #{Rbonto::Reader::MAX_DEPTH}"
    large = load_xml(" " * (Rbonto::Reader::MAX_BYTES + 1)).record
    assert_equal [:refused, :bound, :max_text_bytes], [large[:outcome], large[:ground], large[:bound]]
    entity = load_xml(%(<!DOCTYPE rdf:RDF [<!ENTITY big "#{'x' * 1000}">]>\n) + RDFXML.sub("a class", "&big;" * 9000)).record
    assert_equal [:refused, :bound, :max_expanded_bytes], [entity[:outcome], entity[:ground], entity[:bound]]
    assert_nil load_xml(evolve: nil).record[:ground], "refused by the load, before any reader"
    assert_nil kb.load("d", text: "T(", grant: :confirmed).record[:ground], "the reader of the DSL names no ground"
    accepted = load_xml.record
    assert_equal [:accepted, nil, nil, nil], [accepted[:outcome], accepted[:ground], accepted[:bound], accepted[:not_carried]]
  end

  def test_a_file_too_large_to_be_read_is_refused_for_the_bound_and_its_text_is_not_kept
    Dir.mktmpdir do |dir|
      path = File.join(dir, "large.rdf")
      File.write(path, " " * (Rbonto::Reader::MAX_BYTES + 1))
      record = kb.load("x", path: path, syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed).record
      assert_equal [:refused, :bound, :max_text_bytes], [record[:outcome], record[:ground], record[:bound]]
      assert_equal "large.rdf exceeds #{Rbonto::Reader::MAX_BYTES} bytes", record[:why]
      assert_nil record[:text_digest]
      assert_nil record[:text], "what was read of the file is not kept"
      assert_nil kb.load("d", path: path, grant: :confirmed).record[:ground], "the grounds are the RDF/XML reader's"
    end
  end

  def test_by_path_the_bound_on_the_text_is_the_one_the_host_named
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x.rdf")
      File.write(path, RDFXML)
      tight = Rbonto::RDFXML::Limits.new(max_text_bytes: RDFXML.bytesize - 1)
      record = kb.load("x", path: path, syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed, limits: tight).record
      assert_equal [:refused, :bound, :max_text_bytes], [record[:outcome], record[:ground], record[:bound]]
      assert_equal "x.rdf exceeds #{RDFXML.bytesize - 1} bytes", record[:why]
      exact = Rbonto::RDFXML::Limits.new(max_text_bytes: RDFXML.bytesize)
      out = kb.load("x", path: path, syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed, limits: exact)
      assert out.effective, out.record[:why]
      assert_equal Digest::SHA256.hexdigest(RDFXML), out.record[:text_digest]
    end
  end

  # A file without a byte is a text like another: no set is in it, and the refusal is on the record.
  def test_an_empty_file_is_refused_on_the_record_as_the_empty_text_is
    Dir.mktmpdir do |dir|
      path = File.join(dir, "empty")
      File.write(path, "")
      dsl = kb.load("d", path: path, grant: :confirmed).record
      assert_equal kb.load("d", text: "", source: "empty", grant: :confirmed).record, dsl
      assert_equal [:refused, "a set holds exactly one Evolve(...), d holds 0"], [dsl[:outcome], dsl[:why]]
      named = { syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed }
      xml = kb.load("x", path: path, **named).record
      assert_equal kb.load("x", text: "", source: "empty", **named).record, xml
      assert_equal %i[refused fault], [xml[:outcome], xml[:ground]]
    end
  end

  # A bound says how much may be read. One larger than any text there will be, or than any length the system takes, is
  # no error.
  def test_a_bound_far_above_the_file_is_no_error
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x.rdf")
      File.write(path, RDFXML)
      [2**40, 2**62, 10**30].each do |huge|
        out = kb.load("x", path: path, syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed,
                           limits: Rbonto::RDFXML::Limits.new(max_text_bytes: huge))
        assert out.effective, out.record[:why]
      end
    end
  end

  # From the record of a refused load alone a reader recovers what was offered (INV-4): the text when its bytes are
  # UTF-8, whatever its String says of itself, and the bytes themselves, in base64, when they are not.
  def test_the_record_of_a_refused_load_gives_back_the_bytes_that_were_offered
    xml = RDFXML.sub("a class", "caf\u00E9").sub("<e:C ", '<e:C e:p="v" ')
    dsl = facts_text([%(T(EX.a, EX.p, "caf\u00E9", nope: 1))])
    [[xml, { syntax: :rdfxml, evolve: "Evolve(deny: :all)" }], [dsl, {}]].each do |good, named|
      latin = good.encode("ISO-8859-1")
      Dir.mktmpdir do |dir|
        { good => :text, good.b => :text, latin => :text_base64, latin.b => :text_base64 }.each_with_index do |(bytes, key), i|
          path = File.join(dir, i.to_s)
          File.binwrite(path, bytes)
          [{ text: bytes }, { path: path }].each do |offered|
            record = kb.load("x", **offered, **named, grant: :confirmed).record
            assert_equal :refused, record[:outcome]
            assert_equal [key], %i[text text_base64] & record.kwargs.keys, "#{bytes.encoding} #{offered.keys}"
            back = key == :text ? record[:text] : record[:text_base64].unpack1("m0")
            assert_equal bytes.b, back.b
            assert_equal Digest::SHA256.hexdigest(back), record[:text_digest]
          end
        end
      end
    end
  end

  # A text is UTF-8 by its bytes. A comment that names another encoding says nothing to the library.
  def test_a_comment_that_names_another_encoding_changes_nothing
    comment = "# encoding: iso-8859-1\n"
    refused = kb.load("d", text: comment + facts_text(["T(EX.a, EX.p, EX.b, \u00E9tat: 1)"]), grant: :confirmed).record
    assert_equal [:refused, "(string):4:1: unknown keyword(s) \u00E9tat"], [refused[:outcome], refused[:why]]
    named = load_xml(evolve: "#{comment}Evolve(r\u00F4le: :all)").record
    assert_equal [:refused, "(evolve named in the load):2:1: unknown Evolve keyword(s) r\u00F4le"], [named[:outcome], named[:why]]
    set = kb.load("d", text: comment + facts_text([%(T(EX["caf\u00E9"], EX.p, EX.b))]), grant: :confirmed).kb
    assert_equal ex("caf\u00E9"), set.triples("d").first.first
    again = kb.load("d", text: set.text("d"), grant: :confirmed, expected: set.set("d").digest)
    assert again.effective, again.record[:why]
  end

  # A pipe has no size to ask for: the load reads one byte past the bound and no further.
  def test_a_path_that_is_no_regular_file_is_read_no_further_than_the_bound
    skip "no named pipes here" unless File.respond_to?(:mkfifo)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "pipe.rdf")
      File.mkfifo(path)
      written = 0
      writer = Thread.new do
        File.open(path, "wb") { |pipe| 4096.times { written += pipe.write("x" * 4096) } }
      rescue Errno::EPIPE
        nil
      end
      tight = Rbonto::RDFXML::Limits.new(max_text_bytes: 1000)
      record = kb.load("x", path: path, syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed, limits: tight).record
      writer.join(10) or flunk("the writer was left waiting")
      assert_equal [:refused, :bound, :max_text_bytes, nil], [record[:outcome], record[:ground], record[:bound], record[:text]]
      assert_operator written, :<, 4096 * 4096, "the pipe was not read to its end"
    end
  end

  # A set is a value whatever syntax it arrived in, and what the host names in a load is recorded as it was read.
  def test_the_nodes_of_a_set_read_from_rdfxml_are_frozen
    set = load_xml.kb.set("x")
    assert_predicate set.nodes, :frozen?
    assert(set.nodes.all?(&:frozen?))
  end

  def test_a_base_that_is_no_string_of_utf8_is_refused_and_recorded
    [URI("http://example.org/t"), "http://example.org/\xE9".b, :"http://example.org/t"].each do |base|
      record = load_xml(RDFXML.sub(' xml:base="http://example.org/t"', ""), base: base).record
      assert_equal :refused, record[:outcome], base.inspect
      assert_includes record[:why], "base: names an IRI as a String of UTF-8"
    end
  end

  def test_a_change_rule_handed_over_as_a_node_is_taken_by_its_canonical_text
    node = Rbonto::Reader.read("Evolve(allow: [:add], by: :human)", source: "elsewhere.rb").first
    out = load_xml(evolve: node)
    assert out.effective, out.record[:why]
    assert_equal "(evolve named in the load):1:1", out.kb.set("x").evolve.span.to_s
    unwritable = Rbonto::Node.new(head: :Evolve, kwargs: { by: ["\xE9".dup.force_encoding("ISO-8859-1").to_sym] })
    assert_equal :refused, load_xml(evolve: unwritable).record[:outcome]
  end

  # S2-1: a set's persistence form is its canonical text, whatever syntax it arrived in. A DSL text may be shorter
  # than its canonical text, which writes a character outside ASCII as an escape.
  def test_a_dsl_set_whose_canonical_text_could_not_be_read_back_is_refused_too
    text = facts_text([%(T(EX.a, EX.p, "#{'é' * 1_500_000}"))])
    assert_operator text.bytesize, :<, Rbonto::Reader::MAX_BYTES
    record = kb.load("d", text: text, grant: :confirmed).record
    assert_equal :refused, record[:outcome]
    assert_includes record[:why], "could not be read back"
    assert_nil record[:ground], "the grounds are the RDF/XML reader's"
  end

  # What a load accepts can be read back (S2-1): the reader of canonical text accepts Reader::MAX_BYTES, and the
  # canonical text of a set holds the change rule the host named beside what the RDF/XML reader gave.
  def test_a_set_whose_canonical_text_could_not_be_read_back_is_refused
    max = Rbonto::Reader::MAX_BYTES
    line = ->(ns) { %(T(IRI("http://example.org/a"), IRI("http://www.w3.org/1999/02/22-rdf-syntax-ns#type"), IRI("#{ns}C"))) }
    ns = "http://example.org/#{'n' * (8191 - line['http://example.org/#'].bytesize)}#"
    assert_equal 8191, line[ns].bytesize, "with its line end each node holds 8192 bytes, and 1024 of them hold #{max}"
    set = lambda do |count|
      %(<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:l="#{ns}">) +
        ('<l:C rdf:about="http://example.org/a"/>' * count) + "</rdf:RDF>"
    end
    assert_equal max, Rbonto::RDFXML.read(set[1024]).sum { |n| n.to_s.bytesize + 1 }, "the reader gives exactly what it may"

    by_the_reader = load_xml(set[1025]).record
    assert_equal [:refused, :bound, :max_canonical_bytes], [by_the_reader[:outcome], by_the_reader[:ground], by_the_reader[:bound]]
    assert_includes by_the_reader[:why], "x.rdf:1:"
    by_the_load = load_xml(set[1024]).record
    assert_equal [:refused, :bound, :max_canonical_bytes], [by_the_load[:outcome], by_the_load[:ground], by_the_load[:bound]]
    assert_equal "the canonical text of the set, with its change rule, holds more than #{max} bytes and could not be read back",
                 by_the_load[:why]

    out = load_xml(set[1023])
    assert out.effective, out.record[:why]
    text = out.kb.text("x")
    assert_operator text.bytesize, :<=, max
    assert_equal "Evolve(deny: :all)\n".bytesize + (1023 * 8192), text.bytesize
    restored = kb.load("x", text: text, grant: :confirmed, expected: out.kb.set("x").digest)
    assert restored.effective, restored.record[:why]
  end

  def test_blank_nodes_of_two_sets_read_from_rdfxml_never_merge
    doc = ->(cls) { RDFXML.sub('<e:C rdf:about="#a"/>', %(<e:#{cls} rdf:nodeID="n"/>)) }
    both = load_xml(doc.call("C"), name: "one").kb.load("two", text: doc.call("D2"), syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :confirmed).kb
    closure = both.reason(facts: %w[one two])
    typed = closure.graph.triples.select { |t| t[0].is_a?(Rbonto::Blank) && t[1] == Rbonto::V::TYPE && t[2] == ex("D2") }
    assert_equal ["two#n"], typed.map { |t| t[0].id }
  end

  def test_the_triples_of_a_fact_set_are_available_and_only_of_a_fact_set
    out = load_xml
    assert_equal 4, out.kb.triples("x").size
    assert_raises(ArgumentError) { out.kb.triples("owl2_rl") }
  end
end
