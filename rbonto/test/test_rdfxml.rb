# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

# Author's tests of the RDF/XML reader (design S2-1). They say what the author meant the reader to do; whether it
# reads RDF/XML as W3C defines it is judged by W3C's own RDF/XML syntax test cases, which the harness runs.
class TestRdfxml < Minitest::Test
  X = Rbonto::RDFXML
  RDF = Rbonto::NS::RDF
  HEAD = %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:e="http://example.org/v#")
  A = 'rdf:about="http://example.org/a"'

  def doc(body, attrs = "") = "#{HEAD}#{attrs}>\n#{body}\n</rdf:RDF>"

  def read(text, **opts) = X.read(text, source: "t.rdf", **opts)

  # The nodes as the library's terms, through the same resolver a load uses.
  def triples(text, **opts)
    r = Rbonto::Resolver.new(source: "t.rdf", scope: "s")
    read(text, **opts).map { |n| n.args.map { |a| r.term(a, n.span) } }
  end

  # A refused document gives no node: the reading raises, and nothing comes back from it.
  def refusal(text, **opts)
    nodes = :none
    e = assert_raises(X::Refusal) { nodes = read(text, **opts) }
    assert_equal :none, nodes
    assert_includes X::GROUNDS, e.ground
    e
  end

  # What a refusal says after its position.
  def words(e) = e.message.sub(/\At\.rdf:\d+:\d+: /, "")

  def ex(local) = "http://example.org/v##{local}"
  def blank(id) = Rbonto::Blank.new(id: "s##{id}")
  def lit(text, **kw) = Rbonto::Literal.new(lexical: text, **kw)

  # --- what the reader carries -----------------------------------------------

  def test_a_typed_node_element_gives_its_type
    assert_equal [["http://example.org/a", "#{RDF}type", ex("C")]], triples(doc('<e:C rdf:about="http://example.org/a"/>'))
  end

  def test_rdf_description_gives_no_type
    assert_empty triples(doc('<rdf:Description rdf:about="http://example.org/a"/>'))
  end

  def test_a_property_element_with_rdf_resource
    body = '<rdf:Description rdf:about="http://example.org/a"><e:p rdf:resource="http://example.org/b"/></rdf:Description>'
    assert_equal [["http://example.org/a", ex("p"), "http://example.org/b"]], triples(doc(body))
  end

  def test_text_is_a_plain_literal_and_keeps_its_white_space
    body = '<rdf:Description rdf:about="http://example.org/a"><e:p> two  words </e:p></rdf:Description>'
    assert_equal [["http://example.org/a", ex("p"), lit(" two  words ")]], triples(doc(body))
  end

  def test_rdf_datatype_and_xml_lang
    body = <<~XML
      <rdf:Description rdf:about="http://example.org/a" xml:lang="en">
        <e:n rdf:datatype="http://www.w3.org/2001/XMLSchema#integer">7</e:n>
        <e:label>hand</e:label>
        <e:label xml:lang="de-CH">Hand</e:label>
        <e:plain xml:lang="">no tag</e:plain>
      </rdf:Description>
    XML
    got = triples(doc(body)).map(&:last)
    assert_equal [lit("7", datatype: Rbonto::V::XSD_INTEGER), lit("hand", lang: "en"), lit("Hand", lang: "de-ch"), lit("no tag")], got
  end

  def test_an_empty_property_element_is_the_empty_text_with_the_language_in_scope
    body = '<rdf:Description rdf:about="http://example.org/a"><e:p xml:lang="en"></e:p><e:q/></rdf:Description>'
    assert_equal [lit("", lang: "en"), lit("")], triples(doc(body)).map(&:last)
  end

  def test_a_nested_node_element_is_the_object
    body = '<e:C rdf:about="http://example.org/a"><e:p><e:D rdf:about="http://example.org/b"/></e:p></e:C>'
    assert_equal [["http://example.org/a", "#{RDF}type", ex("C")], ["http://example.org/b", "#{RDF}type", ex("D")],
                  ["http://example.org/a", ex("p"), "http://example.org/b"]], triples(doc(body))
  end

  def test_a_node_without_a_name_is_a_blank_node_of_its_own
    body = '<e:C><e:p><e:D/></e:p></e:C><e:C/>'
    got = triples(doc(body))
    assert_equal [blank("g:1"), blank("g:2"), blank("g:1"), blank("g:3")], got.map(&:first)
    assert_equal blank("g:2"), got[2].last
  end

  def test_rdf_node_id_names_one_blank_node_and_never_meets_a_generated_one
    body = '<e:C rdf:nodeID="g1"><e:p rdf:nodeID="x"/></e:C><e:C rdf:nodeID="x"/><e:C/>'
    got = triples(doc(body))
    assert_equal [blank("g1"), blank("g1"), blank("x"), blank("g:1")], got.map(&:first)
    assert_equal blank("x"), got[1].last
  end

  # The kernel names a blank node by its set and its label with "#" between them, so a label never holds one.
  def test_a_label_the_reader_makes_up_holds_no_hash_and_is_no_xml_name_and_written_ones_are_xml_names_without_a_colon
    body = '<e:C><e:p><e:D/></e:p><e:all rdf:parseType="Collection"><e:D/><e:D rdf:nodeID="n1"/></e:all></e:C><e:C rdf:nodeID="g1"/>'
    labels = read(doc(body)).flat_map(&:args).select { |a| a.is_a?(Rbonto::Node) && a.head == :Blank }.map { |b| b.args.first }.uniq
    made_up, written = labels.partition { |l| l.start_with?("g:") }
    assert_equal %w[g1 n1], written.sort
    assert_equal 5, made_up.size
    made_up.each do |label|
      refute_includes label, "#"
      refute_match X::NCNAME, label, "no rdf:nodeID can be written that equals it"
    end
    ["g:1", "a#b", "a:b", "1a", "", "a b"].each do |bad|
      [%(<e:C rdf:nodeID="#{bad}"/>), %(<e:C #{A}><e:p rdf:nodeID="#{bad}"/></e:C>), %(<e:C rdf:ID="#{bad}"/>)].each do |text|
        e = refusal(doc(text, ' xml:base="http://example.org/doc"'))
        assert_equal :fault, e.ground, text
        assert_includes e.message, "is not an XML name without a colon"
      end
    end
  end

  def test_rdf_id_and_relative_references_resolve_against_xml_base
    body = '<e:C rdf:ID="finger"><e:p rdf:resource="#hand"/><e:q rdf:resource="other"/><e:r rdf:resource=""/></e:C>'
    got = triples(doc(body, ' xml:base="http://example.org/body/parts#ignored"'))
    assert_equal "http://example.org/body/parts#finger", got.first.first
    assert_equal ["http://example.org/body/parts#hand", "http://example.org/body/other", "http://example.org/body/parts"], got.drop(1).map(&:last)
  end

  def test_an_inner_xml_base_resolves_against_the_outer_one
    body = '<e:C rdf:about="a" xml:base="sub/"><e:p rdf:resource="b"/></e:C>'
    got = triples(doc(body, ' xml:base="http://example.org/top/doc"'))
    assert_equal ["http://example.org/top/sub/a", ex("p"), "http://example.org/top/sub/b"], got.last
  end

  def test_an_rdf_id_is_written_once_under_one_base_and_may_be_written_again_under_another
    twice = '<e:C rdf:ID="a"/><e:D xml:base="http://example.org/other"><e:p><e:C rdf:ID="a"/></e:p></e:D>'
    assert_equal 4, read(doc(twice, ' xml:base="http://example.org/doc"')).size
    e = refusal(doc('<e:C rdf:ID="a"/><e:D rdf:ID="a"/>', ' xml:base="http://example.org/doc"'))
    assert_equal [:fault, 'rdf:ID="a" is written twice under one base'], [e.ground, words(e)]
  end

  def test_the_base_the_load_names_serves_a_document_that_names_none
    body = '<e:C rdf:about="#a"/>'
    assert_equal "http://example.org/doc#a", triples(doc(body), base: "http://example.org/doc").first.first
    e = refusal(doc(body))
    assert_equal [:base, nil, nil], [e.ground, e.not_carried, e.bound]
    assert_equal 'rdf:about="#a" needs a base and none is in scope: the document names none and the load names none', words(e)
  end

  def test_a_relative_reference_or_an_rdf_id_with_no_base_in_scope_is_refused_for_the_missing_base
    ['<e:C rdf:about="rel"/>', '<e:C rdf:ID="a"/>', %(<e:C #{A}><e:p rdf:resource="rel"/></e:C>),
     %(<e:C #{A}><e:p rdf:datatype="dt">7</e:p></e:C>), '<e:C xml:base="rel"/>', '<e:C rdf:about=""/>'].each do |body|
      e = refusal(doc(body))
      assert_equal :base, e.ground, body
      assert_includes e.message, "needs a base and none is in scope"
    end
    e = refusal(doc('<e:C rdf:ID="a"/>'), base: "not/absolute")
    assert_equal [:base, 'rdf:ID="a" needs a base, and the one the load names is not an absolute IRI'], [e.ground, words(e)]
    assert_empty read(doc('<rdf:Description rdf:about="http://example.org/a"/>')), "an absolute reference needs none"
  end

  def test_parse_type_collection_gives_a_list_in_document_order
    body = <<~XML
      <e:C rdf:about="http://example.org/c">
        <e:all rdf:parseType="Collection"><e:D rdf:about="http://example.org/d"/><rdf:Description rdf:about="http://example.org/e"/></e:all>
        <e:none rdf:parseType="Collection"/>
      </e:C>
    XML
    got = triples(doc(body))
    c = "http://example.org/c"
    assert_includes got, [c, ex("all"), blank("g:1")]
    assert_includes got, [blank("g:1"), Rbonto::V::FIRST, "http://example.org/d"]
    assert_includes got, [blank("g:1"), Rbonto::V::REST, blank("g:2")]
    assert_includes got, [blank("g:2"), Rbonto::V::FIRST, "http://example.org/e"]
    assert_includes got, [blank("g:2"), Rbonto::V::REST, Rbonto::V::NIL]
    assert_includes got, [c, ex("none"), Rbonto::V::NIL]
  end

  def test_the_default_namespace_names_elements_and_not_attributes
    text = %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns="http://example.org/v#"><C rdf:about="http://example.org/a"><p>x</p></C></rdf:RDF>)
    assert_equal [["http://example.org/a", "#{RDF}type", ex("C")], ["http://example.org/a", ex("p"), lit("x")]], triples(text)
  end

  def test_a_namespace_declared_on_an_inner_element_holds_inside_it
    body = '<f:C xmlns:f="http://example.org/f#" rdf:about="http://example.org/a"><f:p rdf:resource="http://example.org/b"/></f:C>'
    assert_equal ["http://example.org/a", "http://example.org/f#p", "http://example.org/b"], triples(doc(body)).last
    e = refusal(doc(body + "<f:C/>"))
    assert_equal :fault, e.ground
    assert(words(e) == 'the prefix "f" is not declared' || words(e).start_with?("not well-formed XML, as the XML parser reads it: "), words(e))
  end

  def test_comments_cdata_processing_instructions_and_references_are_read_as_xml
    body = "<?pi before?><rdf:Description rdf:about=\"http://example.org/a?x=1&amp;y=2\"><!-- c --><e:p>a&lt;b &#65;&#x42;<![CDATA[<c> & d]]><!-- inside --><?pi inside?>e</e:p></rdf:Description>"
    assert_equal [["http://example.org/a?x=1&y=2", ex("p"), lit("a<b AB<c> & de")]], triples("<?pi first?>#{doc(body)}<?pi last?><!-- end -->")
  end

  def test_internal_entities_are_replaced_in_names_values_and_text
    text = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE rdf:RDF [
        <!-- a comment declares nothing -->
        <!ENTITY ex "http://example.org/">
        <!ENTITY v 'http://example.org/v#'>
        <!ENTITY e "caf&#233; &#x3E; tea">
        <!ENTITY none "">
        <!ENTITY ex "http://example.org/a-second-declaration-does-not-bind/">
      ]>
      <rdf:RDF xmlns:rdf="#{RDF}" xmlns:e="&v;">
        <e:C rdf:about="&ex;a"><e:p>at &ex; &e;&none; &amp; done</e:p></e:C>
      </rdf:RDF>
    XML
    assert_equal [["http://example.org/a", "#{RDF}type", ex("C")],
                  ["http://example.org/a", ex("p"), lit("at http://example.org/ café > tea & done")]], triples(text)
  end

  def test_attributes_whose_names_xml_reserves_have_no_mapping
    body = %(<e:C #{A} xml:space="preserve" xml:id="i" xmlfoo="1" XMLbar="2" xmlq:r="3" xmlns:xmlq="http://example.org/q#">) +
           '<e:p xml:space="default" Xml="4">x</e:p></e:C>'
    assert_equal [["http://example.org/a", "#{RDF}type", ex("C")], ["http://example.org/a", ex("p"), lit("x")]], triples(doc(body))
  end

  # --- where each node was read, and that reading is a function -------------

  def test_each_node_names_where_it_was_read
    nodes = read(doc("<e:C rdf:about=\"http://example.org/a\">\n  <e:p>x</e:p>\n</e:C>"))
    assert_equal ["t.rdf:2:1", "t.rdf:3:3"], nodes.map { |n| n.span.to_s }
  end

  def test_the_same_text_gives_the_same_nodes_and_they_read_back_from_their_canonical_text
    text = doc('<e:C rdf:ID="a" xml:lang="en"><e:p rdf:parseType="Collection"><e:D/></e:p><e:q rdf:datatype="http://example.org/dt">7 "q" \\ é</e:q><e:r>t</e:r></e:C>',
               ' xml:base="http://example.org/doc"')
    nodes = read(text)
    assert_equal nodes.map(&:to_s), read(text).map(&:to_s)
    back = Rbonto::Reader.read(nodes.map(&:to_s).join("\n"), source: "canonical")
    assert_equal nodes.map(&:to_s), back.map(&:to_s)
    assert(nodes.all? { |n| n.head == :T && n.frozen? })
  end

  # REXML's tokenizer starts its position again every 100,000 bytes unless its source is kept whole.
  def test_positions_stay_right_beyond_the_tokenizer_s_buffer
    body = (1..3000).map { |i| %(<e:C rdf:about="http://example.org/n#{i}"><e:p>v#{i}</e:p></e:C>) }.join("\n")
    text = doc(body)
    assert_operator text.bytesize, :>, 150_000
    nodes = read(text)
    assert_equal 6000, nodes.size
    off = nodes.each_slice(2).with_index.reject { |(type, prop), i| type.span.line == i + 2 && type.span.column == 1 && prop.span.line == i + 2 }
    assert_empty off.first(3).map { |(type, _), i| "element #{i + 1} read at #{type.span}" }
    assert_equal "t.rdf:3001:1", nodes[-2].span.to_s
    late = refusal(text.sub("</rdf:RDF>", "<e:C e:p=\"v\"/></rdf:RDF>"))
    assert_equal "t.rdf:3002:1: not carried by this reader: a property attribute (7.2.25)", late.message
  end

  def test_line_ends_are_read_as_line_feeds
    assert_equal lit("a\nb\nc"), triples(doc("<rdf:Description rdf:about=\"http://example.org/a\"><e:p>a\r\nb\rc</e:p></rdf:Description>")).first.last
  end

  def test_an_attribute_value_reads_a_line_end_as_a_space_and_keeps_a_referenced_one
    body = "<rdf:Description rdf:about=\"http://example.org/a\"><e:p rdf:resource=\"http://example.org/x\ty&#10;z\"/></rdf:Description>"
    assert_equal "http://example.org/x y\nz", triples(doc(body)).first.last
  end

  def test_the_bytes_are_read_as_utf8_whatever_the_string_says_and_the_string_is_left_as_it_was
    text = doc("<rdf:Description #{A}><e:p>caf\u00E9</e:p></rdf:Description>").b.freeze
    assert_equal [lit("café")], triples(text).map(&:last)
    assert_equal Encoding::BINARY, text.encoding
    assert_equal [lit("café")], triples("\uFEFF#{text.dup.force_encoding('UTF-8')}").map(&:last), "a byte order mark is passed over"
  end

  # --- outside the declared set: refused by name -----------------------------

  DOCTYPES = {
    "SYSTEM on the DOCTYPE" => '<!DOCTYPE rdf:RDF SYSTEM "http://example.org/x.dtd">',
    "PUBLIC on the DOCTYPE" => '<!DOCTYPE rdf:RDF PUBLIC "-//EXAMPLE//DTD X//EN" "http://example.org/x.dtd">',
    "an external subset beside an internal one" => '<!DOCTYPE rdf:RDF SYSTEM "x.dtd" [<!ENTITY ex "http://example.org/">]>',
    "a parameter entity" => '<!DOCTYPE rdf:RDF [<!ENTITY % p "<!ENTITY y \'z\'>"> %p;]>',
    "an external parameter entity" => '<!DOCTYPE rdf:RDF [<!ENTITY % p SYSTEM "http://example.org/p.ent">]>',
    "a reference to a parameter entity" => '<!DOCTYPE rdf:RDF [<!ENTITY ex "http://example.org/"> %p;]>',
    "an external entity, SYSTEM" => '<!DOCTYPE rdf:RDF [<!ENTITY x SYSTEM "file:///etc/passwd">]>',
    "an external entity, PUBLIC" => '<!DOCTYPE rdf:RDF [<!ENTITY x PUBLIC "-//EXAMPLE//X" "http://example.org/x.ent">]>',
    "an unparsed entity, NDATA" => '<!DOCTYPE rdf:RDF [<!ENTITY x SYSTEM "x.gif" NDATA gif>]>',
    "an element declaration" => '<!DOCTYPE rdf:RDF [<!ELEMENT e:C ANY>]>',
    "an attribute-list declaration" => '<!DOCTYPE rdf:RDF [<!ATTLIST e:C e:p CDATA "v">]>',
    "a notation declaration, SYSTEM" => '<!DOCTYPE rdf:RDF [<!NOTATION gif SYSTEM "image/gif">]>',
    "a notation declaration, PUBLIC" => '<!DOCTYPE rdf:RDF [<!NOTATION gif PUBLIC "-//EXAMPLE//GIF">]>'
  }.freeze

  ENTITIES = {
    "markup written in the value" => '<!ENTITY m "<e:C/>">',
    "markup by a character reference" => '<!ENTITY m "&#60;e:C/>">',
    "a reference to another entity" => '<!ENTITY ex "http://example.org/"><!ENTITY v "&ex;v#">',
    "a reference to itself" => '<!ENTITY a "&a;">',
    "an ampersand by a character reference" => '<!ENTITY amp2 "&#38;">',
    "a reference to a predefined entity" => '<!ENTITY q "http://example.org/?a=1&amp;b=2">',
    "a predefined entity declared as XML 1.0 has it" => '<!ENTITY lt "&#38;#60;">',
    "the five predefined entities declared" =>
      '<!ENTITY lt "&#38;#60;"><!ENTITY gt "&#62;"><!ENTITY amp "&#38;#38;"><!ENTITY apos "&#39;"><!ENTITY quot "&#34;">'
  }.freeze

  # Every key of NOT_CARRIED, with documents that use the construct and nothing else outside the set.
  def outside_cases
    {
      property_attribute: [doc(%(<e:C #{A} e:p="v"/>)), doc(%(<rdf:Description #{A} rdf:type="http://example.org/C"/>)),
                           doc(%(<e:C #{A}><e:p e:q="v"/></e:C>))],
      unqualified_attribute: [doc('<e:C about="http://example.org/a"/>'), doc(%(<e:C #{A} other="v"/>)),
                              doc(%(<e:C #{A}><e:p resource="http://example.org/b"/></e:C>)),
                              doc(%(<e:C #{A}><e:p parseType="Literal"><b/></e:p></e:C>)),
                              doc(%(<e:C #{A} ID="i" type="http://example.org/C"/>)), %(<rdf:RDF xmlns:rdf="#{RDF}" ID="x"/>)],
      reification: [doc(%(<e:C #{A}><e:p rdf:ID="s1">v</e:p></e:C>)),
                    doc(%(<e:C #{A}><e:p rdf:ID="s1" rdf:parseType="Collection"/></e:C>))],
      parse_type_resource: [doc(%(<e:C #{A}><e:p rdf:parseType="Resource"><e:q>v</e:q></e:p></e:C>))],
      parse_type_literal: [doc(%(<e:C #{A}><e:p rdf:parseType="Literal"><b>v</b></e:p></e:C>))],
      parse_type_other: [doc(%(<e:C #{A}><e:p rdf:parseType="daml:collection"/></e:C>)), doc(%(<e:C #{A}><e:p rdf:parseType="collection"/></e:C>))],
      li: [doc(%(<rdf:Bag #{A}><rdf:li>v</rdf:li></rdf:Bag>)), doc('<rdf:Bag><rdf:li rdf:aboutEach="x"/></rdf:Bag>')],
      empty_datatype: [doc(%(<e:C #{A}><e:p rdf:datatype="http://www.w3.org/2001/XMLSchema#string"/></e:C>))],
      reserved_element: [doc('<xmlthing xmlns="http://example.org/"/>'), doc(%(<XMLLiteral xmlns="#{RDF}"/>)), doc("<xmlthing/>"),
                         doc(%(<e:C #{A}><XmlP xmlns="http://example.org/">v</XmlP></e:C>)),
                         doc('<xmlq:C xmlns:xmlq="http://example.org/q#"/>'), %(<xml:thing xmlns:rdf="#{RDF}"/>),
                         '<xmlRoot xmlns="http://example.org/"/>', %(<XML:RDF xmlns:XML="#{RDF}"/>),
                         doc(%(<e:C #{A}><XML:li xmlns:XML="#{RDF}">v</XML:li></e:C>))],
      other_root: [%(<e:C xmlns:e="http://example.org/v#" xmlns:rdf="#{RDF}" #{A}/>), %(<rdf:Description xmlns:rdf="#{RDF}"/>)],
      doctype: DOCTYPES.values.map { |d| "#{d}\n#{doc('')}" },
      entity_replacement: ENTITIES.values.map { |d| "<!DOCTYPE rdf:RDF [#{d}]>\n#{doc('')}" },
      xml_version: ['1.1', '2.0', '1.00', ''].map { |v| %(<?xml version="#{v}"?>#{doc('')}) },
      encoding: %w[ISO-8859-1 UTF-16 UTF-16BE utf8 US-ASCII KLINGON].map { |n| %(<?xml version="1.0" encoding="#{n}"?>#{doc('')}) },
      not_utf8: [doc("<e:C><e:p>caf\xE9</e:p></e:C>"), doc("<e:C><e:p>caf\xE9</e:p></e:C>").b, "\uFEFF#{doc('')}".encode("UTF-16LE")]
    }
  end

  def test_every_construct_outside_the_declared_set_is_refused_by_its_name_and_gives_no_node
    cases = outside_cases
    assert_equal X::NOT_CARRIED.keys.sort, cases.keys.sort, "every key has a document that triggers it"
    cases.each do |key, texts|
      texts.each do |text|
        e = refusal(text)
        assert_equal [:outside, key, nil], [e.ground, e.not_carried, e.bound], text.inspect
        assert_match(/\At\.rdf:\d+:\d+: /, e.message)
        assert_equal "not carried by this reader: #{X::NOT_CARRIED.fetch(key)}", words(e)
      end
    end
  end

  def test_rdf_type_as_an_attribute_is_a_property_attribute
    assert_equal :property_attribute, refusal(doc('<rdf:Description rdf:about="http://example.org/a" rdf:type="http://example.org/C"/>')).not_carried
  end

  def test_the_first_construct_outside_the_set_is_the_one_named
    e = refusal(doc(%(<e:C #{A} e:p="v"><e:q rdf:parseType="Resource"/></e:C>)))
    assert_equal [:property_attribute, "t.rdf:2:1"], [e.not_carried, e.span.to_s]
    assert_equal :unqualified_attribute, refusal(doc(%(<e:C #{A} other="v" e:p="v"/>))).not_carried
    assert_equal :property_attribute, refusal(doc(%(<e:C #{A} e:p="v" other="v"/>))).not_carried
    later = refusal(doc(%(<e:C #{A}><e:q>v</e:q>\n<e:r rdf:parseType="Resource"/>\n<e:s e:p="v"/></e:C>)))
    assert_equal [:parse_type_resource, "t.rdf:3:1"], [later.not_carried, later.span.to_s]
  end

  # Item by item: every form of document type declaration but one that holds declarations of internal general
  # entities, and nothing else.
  def test_a_document_type_declaration_is_carried_only_with_internal_general_entities
    DOCTYPES.each do |what, doctype|
      e = refusal("#{doctype}\n#{doc('')}")
      assert_equal [:outside, :doctype], [e.ground, e.not_carried], what
    end
    ['<!DOCTYPE rdf:RDF>', '<!DOCTYPE rdf:RDF []>', '<!DOCTYPE rdf:RDF[<!ENTITY ex "http://example.org/">]>',
     "<!DOCTYPE rdf:RDF [\n  <!-- only a comment -->\n]>"].each do |doctype|
      assert_empty read("#{doctype}\n#{doc('')}"), doctype
    end
  end

  # P5: an entity whose replacement text holds "<" or "&" is outside the set, used or not. So nothing an entity
  # stands for holds markup or a further reference, and no document builds a long text from nested entities.
  def test_an_entity_whose_replacement_text_holds_markup_or_a_reference_is_refused_by_name
    ENTITIES.each do |what, declarations|
      e = refusal("<!DOCTYPE rdf:RDF [#{declarations}]>\n#{doc('')}")
      assert_equal [:outside, :entity_replacement], [e.ground, e.not_carried], what
    end
    nested = (1..9).map { |i| %(<!ENTITY l#{i} "#{"&l#{i - 1};" * 10}">) }.join
    e = refusal("<!DOCTYPE rdf:RDF [<!ENTITY l0 \"0123456789\">#{nested}]>\n#{doc('<e:C><e:p>&l9;</e:p></e:C>')}")
    assert_equal [:entity_replacement, "t.rdf:1:45"], [e.not_carried, e.span.to_s], "refused where the first such entity is declared"
  end

  def test_a_refusal_in_the_document_type_declaration_names_the_line_of_the_declaration
    lines = ->(declaration) { "<?xml version=\"1.0\"?>\n<!DOCTYPE rdf:RDF [\n  <!ENTITY ex \"http://example.org/\">\n  #{declaration}\n]>\n#{doc('')}" }
    assert_equal [:entity_replacement, "t.rdf:4:3"], refusal(lines['<!ENTITY v "&ex;v#">']).then { |e| [e.not_carried, e.span.to_s] }
    assert_equal [:doctype, "t.rdf:4:3"], refusal(lines["<!ELEMENT e:C ANY>"]).then { |e| [e.not_carried, e.span.to_s] }
    assert_equal [:fault, "t.rdf:4:3"], refusal(lines['<!ENTITY v "100%">']).then { |e| [e.ground, e.span.to_s] }
  end

  def test_an_entity_whose_replacement_text_is_plain_is_read_and_a_predefined_name_keeps_its_meaning
    text = "<!DOCTYPE rdf:RDF [<!ENTITY gt \"&#62;\"><!ENTITY apos \"changed\"><!ENTITY tab \"a&#9;b\">]>\n" +
           doc(%(<e:C #{A}><e:p>1 &gt; 0 &apos; &tab;</e:p><e:q rdf:resource="http://example.org/&tab;"/></e:C>))
    assert_equal [lit("1 > 0 ' a\tb"), "http://example.org/a b"], triples(text).drop(1).map(&:last)
  end

  def test_an_xml_declaration_names_version_1_0_and_utf8_or_no_encoding
    ['<?xml version="1.0"?>', "<?xml version='1.0' encoding='UTF-8'?>", '<?xml version="1.0" encoding="utf-8" standalone="yes"?>',
     '<?xml version="1.0" encoding="Utf-8"?>'].each do |declaration|
      assert_empty read("#{declaration}\n#{doc('')}"), declaration
    end
    e = refusal(%(<?xml version="1.1" encoding="ISO-8859-1"?>#{doc('')}))
    assert_equal [:outside, :xml_version, "t.rdf:1:1"], [e.ground, e.not_carried, e.span.to_s]
    e = refusal(%(<?xml version="1.0" encoding="ISO-8859-1"?>#{doc("<e:C><e:p>caf\u00E9</e:p></e:C>")}))
    assert_equal [:outside, :encoding], [e.ground, e.not_carried], "the text is never read as that encoding"
  end

  # The Recommendation, section 6: the name as written decides, whatever namespace a default declaration gives.
  def test_an_element_whose_name_xml_reserves_is_refused_by_name_wherever_it_stands
    root = refusal('<xmlRoot xmlns="http://example.org/"/>')
    assert_equal :reserved_element, root.not_carried, "judged before the root is asked to be rdf:RDF"
    li = refusal(doc(%(<e:C #{A}><XML:li xmlns:XML="#{RDF}">v</XML:li></e:C>)))
    assert_equal :reserved_element, li.not_carried, "judged before rdf:li"
    assert_equal :reserved_element, refusal(doc(%(<XMLLiteral xmlns="#{RDF}" e:p="&nope;"/>))).not_carried, "judged before its attributes"
    assert_equal 1, read(doc(%(<e:xmlC #{A}/>))).size, "a local name after a prefix is not a name XML reserves"
    assert_equal 1, read(doc(%(<xm:l xmlns:xm="http://example.org/x#" #{A}/>))).size
  end

  def test_rdf_li_is_outside_the_set_as_a_property_element_and_a_fault_anywhere_else
    as_property = refusal(doc('<rdf:Bag><rdf:li rdf:aboutEach="x"/></rdf:Bag>'))
    assert_equal [:outside, :li], [as_property.ground, as_property.not_carried]
    as_node = refusal(doc("<rdf:li/>"))
    assert_equal [:fault, nil, "rdf:li cannot name a node element"], [as_node.ground, as_node.not_carried, words(as_node)]
    as_attribute = refusal(doc(%(<e:C #{A} rdf:li="v"/>)))
    assert_equal [:fault, nil, "rdf:li is not allowed on a node element"], [as_attribute.ground, as_attribute.not_carried, words(as_attribute)]
  end

  def test_the_declared_set_the_refused_constructs_and_the_grounds_are_named_with_the_reader
    assert_equal 10, X::CARRIES.size
    assert_equal 15, X::NOT_CARRIED.size
    assert_equal %i[outside fault bound base], X::GROUNDS
    assert(X::CARRIES.frozen? && X::NOT_CARRIED.frozen? && X::GROUNDS.frozen?)
    assert(X::NOT_CARRIED.values.all? { |words| words.is_a?(String) && words.frozen? })
  end

  # --- documents at fault: refused, never read in part ------------------------

  FAULTS = {
    'rdf:ID="a" is written twice under one base' => '<e:C rdf:ID="a"/><e:C rdf:ID="a"/>',
    "a node element takes one of rdf:about, rdf:ID and rdf:nodeID" => '<e:C rdf:about="http://example.org/a" rdf:nodeID="b"/>',
    "a property element takes one of rdf:resource, rdf:nodeID and rdf:datatype" => '<e:C><e:p rdf:resource="http://example.org/a" rdf:nodeID="b"/></e:C>',
    'rdf:nodeID="a:b" is not an XML name without a colon' => '<e:C rdf:nodeID="a:b"/>',
    "rdf:aboutEach is not allowed on a node element" => '<e:C rdf:aboutEach="http://example.org/a"/>',
    "rdf:bagID is not allowed on a property element" => '<e:C><e:p rdf:bagID="b">v</e:p></e:C>',
    "rdf:bagID is not allowed on a node element" => '<e:C rdf:about="http://example.org/a" e:p="v" rdf:bagID="b"/>',
    "rdf:Description cannot name a property element" => '<e:C><rdf:Description>v</rdf:Description></e:C>',
    "rdf:li cannot name a node element" => "<rdf:li/>",
    "a property element holds one node element" => "<e:C><e:p><e:D/><e:D/></e:p></e:C>",
    "text beside a node element" => "<e:C><e:p>v<e:D/></e:p></e:C>",
    "text where an element is expected" => "<e:C>stray</e:C>",
    "a property element with rdf:resource holds no text" => '<e:C><e:p rdf:resource="http://example.org/a">v</e:p></e:C>',
    "a property element that holds a node element takes no rdf:resource" => '<e:C><e:p rdf:resource="http://example.org/a"><e:D/></e:p></e:C>',
    "rdf:resource is not allowed on a property element with rdf:parseType" => '<e:C><e:p rdf:parseType="Collection" rdf:resource="http://example.org/a"/></e:C>',
    "a property attribute beside rdf:parseType" => '<e:C><e:p rdf:parseType="Collection" e:q="v"/></e:C>',
    'xml:lang="not a tag" is not a language tag' => '<e:C xml:lang="not a tag"/>',
    'a reference to the undeclared entity "nope"' => "<e:C><e:p>&nope;</e:p></e:C>",
    "an ampersand that starts no reference" => "<e:C><e:p>a & b</e:p></e:C>",
    "a character reference to a character XML does not allow" => "<e:C><e:p>&#0;</e:p></e:C>",
    'the element "bare" has no namespace' => "<bare/>",
    'the prefix "f" cannot be undeclared' => '<e:C xmlns:f=""/>',
    "a namespace name that extends the RDF namespace: \"#{RDF}more\"" => %(<e:C xmlns:r2="#{RDF}more"/>)
  }.freeze

  def test_a_document_at_fault_is_refused_with_what_is_wrong_and_where
    FAULTS.each do |said, body|
      e = refusal(doc(body), base: "http://example.org/doc")
      assert_equal [:fault, nil, nil], [e.ground, e.not_carried, e.bound], body
      assert_equal said, words(e)
      assert_match(/\At\.rdf:\d+:\d+: /, e.message)
    end
  end

  CORE = %w[RDF ID about parseType resource nodeID datatype].freeze
  OLD = %w[aboutEach aboutEachPrefix bagID].freeze

  # Productions 7.2.5 to 7.2.7, and the RDF attributes each kind of element may take.
  def test_a_name_the_recommendation_forbids_where_it_stands_is_a_fault_of_the_document
    (CORE + %w[li] + OLD).each do |name|
      e = refusal(doc("<rdf:#{name}/>"))
      assert_equal [:fault, "rdf:#{name} cannot name a node element"], [e.ground, words(e)]
    end
    (CORE + %w[Description] + OLD).each do |name|
      e = refusal(doc("<e:C><rdf:#{name}>v</rdf:#{name}></e:C>"))
      assert_equal [:fault, "rdf:#{name} cannot name a property element"], [e.ground, words(e)]
    end
    (%w[RDF parseType resource datatype Description li] + OLD).each do |name|
      e = refusal(doc(%(<e:C rdf:#{name}="v"/>)))
      assert_equal [:fault, "rdf:#{name} is not allowed on a node element"], [e.ground, words(e)]
    end
    (%w[RDF about Description li] + OLD).each do |name|
      e = refusal(doc(%(<e:C><e:p rdf:#{name}="v"/></e:C>)))
      assert_equal [:fault, "rdf:#{name} is not allowed on a property element"], [e.ground, words(e)]
    end
  end

  def test_what_is_not_well_formed_xml_is_a_fault_whether_the_xml_parser_or_the_reader_sees_it
    by_the_parser = ["<rdf:RDF xmlns:rdf=\"#{RDF}\"><rdf:Description>", doc("<e:C><e:p>v</e:q></e:C>"), doc('<e:C z:p="v"/>'),
                     "#{doc('')}stray", "", "   ", "<!DOCTYPE rdf:RDF [<!ENTITY a \"x%p;y\">]>#{doc('')}", doc("<e:C><!-- a -- b --></e:C>")]
    by_the_parser.each do |text|
      e = refusal(text)
      assert_equal [:fault, nil, nil], [e.ground, e.not_carried, e.bound], text
      assert_match(/\Anot well-formed XML, as the XML parser reads it: ".*"(\.\.\.)?\z/, words(e))
    end
    assert_equal "t.rdf:1:1", refusal("").span.to_s
    by_the_reader = {
      "#{doc('')}<e:C xmlns:e=\"http://example.org/v#\"/>" => "content after the root element",
      doc("<e:C><e:p>\u0001</e:p></e:C>") => "a character XML does not allow",
      %(<rdf:RDF xmlns:rdf="#{RDF}" rdf:about="http://example.org/a"/>) => "rdf:RDF takes no attributes",
      %(<rdf:RDF xmlns:rdf="#{RDF}" ID="x" rdf:about="http://example.org/a"/>) => "rdf:RDF takes no attributes",
      # Two that the XML parser lets through.
      doc('<e:C rdf:about="http://example.org/a<b"/>') => 'a "<" in an attribute value',
      doc("<e:C><e:p>a ]]> b</e:p></e:C>") => 'the mark "]]>" in text'
    }
    by_the_reader.each do |text, said|
      e = refusal(text)
      assert_equal [:fault, said], [e.ground, words(e)]
    end
  end

  # The XML parser beneath the reader is not the reader's: whatever it raises arrives as a refusal for a fault.
  def test_a_failure_of_the_xml_parser_of_any_kind_arrives_as_a_fault
    broken = Object.new
    def broken.pull = raise(TypeError, "the parser broke on #{'x' * 500}")
    def broken.position = 0
    parser = REXML::Parsers::BaseParser
    parser.define_singleton_method(:new) { |*| broken }
    begin
      e = refusal(doc(""))
    ensure
      parser.singleton_class.send(:remove_method, :new)
    end
    assert_equal [:fault, "t.rdf:1:1"], [e.ground, e.span.to_s]
    assert_equal %(not well-formed XML, as the XML parser reads it: "the parser broke on #{'x' * 60}"...), words(e)
    assert_empty read(doc("")), "the parser is as it was"
  end

  def test_nothing_is_returned_from_a_document_refused_at_its_end
    text = doc('<e:C rdf:about="http://example.org/a"/>' * 50 + "<e:C><e:p>&nope;</e:p></e:C>")
    assert_equal :fault, refusal(text).ground
  end

  # --- what a refusal quotes of the document ----------------------------------

  def test_what_a_refusal_quotes_of_the_document_is_cut_to_eighty_characters_and_shown_in_quotes
    long = "ZQ" * 300
    cut = "\"#{'ZQ' * 40}\"..."
    said = {
      doc(%(<e:C rdf:nodeID="#{long}:x"/>)) => "rdf:nodeID=#{cut} is not an XML name without a colon",
      doc(%(<e:C rdf:ID="#{long}:x"/>), ' xml:base="http://example.org/d"') => "rdf:ID=#{cut} is not an XML name without a colon",
      doc(%(<e:C rdf:ID="#{long}"/><e:D rdf:ID="#{long}"/>), ' xml:base="http://example.org/d"') => "rdf:ID=#{cut} is written twice under one base",
      doc(%(<e:C rdf:ID="#{long}"/>)) => "rdf:ID=#{cut} needs a base and none is in scope: the document names none and the load names none",
      doc(%(<e:C rdf:about="#{long}"/>)) => "rdf:about=#{cut} needs a base and none is in scope: the document names none and the load names none",
      doc(%(<e:C #{A}><e:p rdf:resource="#{long}"/></e:C>)) => "rdf:resource=#{cut} needs a base and none is in scope: the document names none and the load names none",
      doc(%(<e:C #{A}><e:p rdf:datatype="#{long}">7</e:p></e:C>)) => "rdf:datatype=#{cut} needs a base and none is in scope: the document names none and the load names none",
      doc(%(<e:C xml:base="#{long}"/>)) => "xml:base=#{cut} needs a base and none is in scope: the document names none and the load names none",
      doc(%(<e:C xml:lang="#{long}"/>)) => "xml:lang=#{cut} is not a language tag",
      doc("<e:C><e:p>&#{long};</e:p></e:C>") => "a reference to the undeclared entity #{cut}",
      doc("<#{long}/>") => "the element #{cut} has no namespace",
      doc(%(<e:C xmlns:#{long}=""/>)) => "the prefix #{cut} cannot be undeclared",
      doc(%(<e:C xmlns:r2="#{RDF}#{long}"/>)) => "a namespace name that extends the RDF namespace: \"#{RDF}#{'ZQ' * 18}Z\"..."
    }
    said.each do |text, expected|
      e = refusal(text)
      assert_equal expected, words(e)
    end
    # Two faults the reader sees only where the XML parser lets them pass; either may say it, within the same cut.
    behind_the_parser = {
      doc(%(<#{long}:C xmlns:#{long}="http://example.org/f#"></#{long}:C><#{long}:C/>)) => "the prefix #{cut} is not declared",
      doc(%(<e:D xmlns:g="http://example.org/other#"></e:D><e:C e:#{long}="1" g:#{long}="2"/>), ' xmlns:g="http://example.org/v#"') =>
        "the attribute \"http://example.org/v##{'ZQ' * 29}Z\"... is written twice"
    }
    behind_the_parser.each do |text, own|
      e = refusal(text)
      assert_equal :fault, e.ground
      assert(words(e) == own || words(e).start_with?('not well-formed XML, as the XML parser reads it: "'), words(e))
      refute_match(/(?:ZQ){41}/, e.message)
    end
  end

  def test_what_the_xml_parser_says_is_quoted_and_cut_like_the_document
    long = "ZQ" * 300
    [doc("") + long, doc("<e:C><e:p>v</#{long}></e:C>"), doc("<#{long}:C/>"), doc(%(<e:C #{long}:p="v"/>)), doc("<e:C #{long}/>"),
     "<!DOCTYPE rdf:RDF [<!ENTITY a \"#{long}%p;\">]>#{doc('')}", "<?xml version=\"1.0\" standalone=\"#{long}\"?>#{doc('')}"].each do |text|
      e = refusal(text)
      assert_equal :fault, e.ground
      assert_match(/\Anot well-formed XML, as the XML parser reads it: "/, words(e))
      refute_match(/(?:ZQ){41}/, e.message, "no more than eighty characters of the document")
      assert_operator e.message.length, :<, 180
    end
    short = refusal(doc("<e:C><e:p>v</e:q></e:C>"))
    refute_match(/Line:|Position:|unconsumed/, short.message, "the parser's sentence, without the text that follows it")
  end

  def test_a_quotation_does_not_depend_on_the_locale_and_is_bounded_for_any_text
    e = refusal(doc(%(<e:C xml:lang="#{"\u00E9\u{1F600}\n" * 200}"/>)))
    assert_equal "xml:lang=\"#{'\\u00E9\\u{1F600} ' * 26}\\u00E9\\u{1F600}\"... is not a language tag", words(e)
    assert e.message.ascii_only?
    refute_includes refusal(doc('<e:C xml:lang="a&#10;b"/>')).message, "\n"
  end

  def test_no_file_is_opened_for_an_external_entity
    Dir.mktmpdir do |dir|
      secret = File.join(dir, "secret.txt")
      File.write(secret, "canary")
      text = "<!DOCTYPE rdf:RDF [<!ENTITY x SYSTEM \"file://#{secret}\">]>\n#{doc('<e:C><e:p>&x;</e:p></e:C>')}"
      e = refusal(text)
      assert_equal :doctype, e.not_carried
      refute_includes e.message, "canary"
    end
  end

  # --- the host's bounds ------------------------------------------------------

  def limits(**over) = X::Limits.new(**X::DEFAULT_LIMITS.to_h.merge(over))

  def bound_refusal(name, text, **over)
    e = refusal(text, limits: limits(**over))
    assert_equal [:bound, name, nil], [e.ground, e.bound, e.not_carried], e.message
    e
  end

  def test_the_four_bounds_their_defaults_and_the_ceiling_of_the_last
    max = Rbonto::Reader::MAX_BYTES
    assert_equal %i[max_text_bytes max_expanded_bytes max_element_depth max_canonical_bytes], X::Limits.members
    assert_equal [max, max, Rbonto::Reader::MAX_DEPTH, max], X::DEFAULT_LIMITS.to_h.values
    assert_equal X::DEFAULT_LIMITS, X::Limits.new
    e = assert_raises(ArgumentError) { limits(max_canonical_bytes: max + 1) }
    assert_includes e.message, "max_canonical_bytes cannot be above #{max}"
    assert_raises(ArgumentError) { X::DEFAULT_LIMITS.with(max_canonical_bytes: max + 1) }
    assert_equal max, limits(max_canonical_bytes: max).max_canonical_bytes
  end

  def test_the_bytes_of_the_text_as_it_arrived_are_bounded
    text = doc("<e:C #{A}/>")
    assert_equal 1, read(text, limits: limits(max_text_bytes: text.bytesize)).size
    e = bound_refusal(:max_text_bytes, text, max_text_bytes: text.bytesize - 1)
    assert_equal "t.rdf:1:1: the text holds more than #{text.bytesize - 1} bytes", e.message
    crlf = text.gsub("\n", "\r\n")
    assert_equal 1, read(crlf, limits: limits(max_text_bytes: crlf.bytesize)).size
    bound_refusal(:max_text_bytes, crlf, max_text_bytes: crlf.bytesize - 1)
    bound_refusal(:max_text_bytes, "\xFF" * 100, max_text_bytes: 99)
  end

  def test_the_bytes_after_entity_references_are_replaced_are_bounded_as_replacement_goes
    value = "http://example.org/#{'x' * 981}"
    text = %(<!DOCTYPE rdf:RDF [<!ENTITY big "#{value}">]>\n) + doc(%(<e:C rdf:about="&big;"><e:p>#{'&big;' * 99}</e:p></e:C>))
    after = text.bytesize + (100 * (value.bytesize - "&big;".bytesize))
    assert_operator text.bytesize, :<, 2_000
    assert_operator after, :>, 100_000
    assert_equal 2, read(text, limits: limits(max_expanded_bytes: after)).size
    e = bound_refusal(:max_expanded_bytes, text, max_expanded_bytes: after - 1)
    assert_equal "the text with its entity references replaced holds more than #{after - 1} bytes", words(e)
    faulty = text.sub("</e:p>", "&nope;</e:p>")
    assert_equal :fault, refusal(faulty).ground
    bound_refusal(:max_expanded_bytes, faulty, max_expanded_bytes: 50_000)
  end

  # The size is of the text after replacement, whichever way a replacement goes: "&amp;" gives one byte for five.
  def test_the_bound_on_the_replaced_text_is_exact_when_replacements_shorten_it_and_when_there_are_none
    text = "<!DOCTYPE rdf:RDF [<!ENTITY long \"#{'y' * 200}\">]>\r\n" + doc(%(<e:C #{A}><e:p>&long;#{'&amp;' * 60}</e:p></e:C>)).gsub("\n", "\r\n")
    after = text.bytesize + (200 - "&long;".bytesize) - (60 * 4)
    assert_operator after, :<, text.bytesize
    assert_equal 2, read(text, limits: limits(max_expanded_bytes: after)).size
    bound_refusal(:max_expanded_bytes, text, max_expanded_bytes: after - 1)
    plain = doc("<e:C #{A}/>")
    assert_equal 1, read(plain, limits: limits(max_expanded_bytes: plain.bytesize)).size
    bound_refusal(:max_expanded_bytes, plain, max_expanded_bytes: plain.bytesize - 1)
    bound_refusal(:max_expanded_bytes, "#{plain}\n", max_expanded_bytes: plain.bytesize)
  end

  def test_the_nesting_of_elements_is_bounded
    nest = ->(turns) { (1..turns).reduce("<e:D/>") { |inner, _| "<e:C><e:p>#{inner}</e:p></e:C>" } }
    assert_equal 7, read(doc(nest[3]), limits: limits(max_element_depth: 8)).size, "rdf:RDF, three turns of two, and e:D: eight deep"
    e = bound_refusal(:max_element_depth, doc(nest[3]), max_element_depth: 7)
    assert_equal "elements nest deeper than 7", words(e)
    assert_equal 63, read(doc(nest[31])).size, "sixty-four deep, the default"
    bound_refusal(:max_element_depth, doc(nest[32]))
  end

  # A namespace prefix lets a short text stand for a long one, as an entity does.
  def test_what_the_reader_gives_is_bounded_as_canonical_text_while_it_is_made
    body = (1..20).map { |i| %(<l:C rdf:about="http://example.org/a#{i}"/>) }.join
    text = %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:l="http://example.org/#{'n' * 2000}#">#{body}</rdf:RDF>)
    nodes = read(text)
    canonical = nodes.sum { |n| n.to_s.bytesize + 1 }
    assert_equal "#{nodes.map(&:to_s).join("\n")}\n".bytesize, canonical, "one node to a line, as a set's canonical text is written"
    assert_operator canonical, :>, 10 * text.bytesize
    assert_equal 20, read(text, limits: limits(max_canonical_bytes: canonical)).size
    e = bound_refusal(:max_canonical_bytes, text, max_canonical_bytes: canonical - 1)
    assert_equal "the canonical text of the nodes read holds more than #{canonical - 1} bytes", words(e)
    faulty = text.sub("</rdf:RDF>", "<l:C>&nope;</l:C></rdf:RDF>")
    assert_equal :fault, refusal(faulty).ground
    bound_refusal(:max_canonical_bytes, faulty, max_canonical_bytes: canonical / 2)
  end

  # No triple of a list is made before the list ends. Its members are bounded all the same while they wait.
  def test_the_members_of_a_list_count_against_the_bound_while_they_wait_for_its_end
    members = (1..30).map { |i| %(<rdf:Description rdf:about="m#{i}"/>) }.join
    list = lambda do |tail|
      doc(%(<e:C #{A}><e:all rdf:parseType="Collection">#{members}#{tail}</e:all></e:C>), %( xml:base="http://example.org/#{'b' * 1000}/"))
    end
    nodes = read(list[""])
    assert_equal 62, nodes.size
    canonical = nodes.sum { |n| n.to_s.bytesize + 1 }
    assert_equal 62, read(list[""], limits: limits(max_canonical_bytes: canonical)).size
    bound_refusal(:max_canonical_bytes, list[""], max_canonical_bytes: canonical - 1)
    assert_equal :fault, refusal(list["<e:D>&nope;</e:D>"]).ground
    bound_refusal(:max_canonical_bytes, list["<e:D>&nope;</e:D>"], max_canonical_bytes: 20_000)
  end

  # --- the XML parser's own limits, and the process ---------------------------

  # REXML stops at 10,000 entity references in a document and at 10,240 bytes for one expanded text, by settings
  # of the process. The reader replaces references itself: those limits neither decide what is read nor change.
  def test_more_entity_references_than_the_xml_parser_s_own_limit_are_read_and_no_setting_of_the_process_changes
    settings = -> { [REXML::Security.entity_expansion_limit, REXML::Security.entity_expansion_text_limit] }
    before = settings.call
    count = before[0] + 1
    assert_operator count, :>=, 10_001
    elements = (1..count).map { |i| %(<e:C rdf:about="&ex;n#{i}"/>) }.join("\n")
    text = "<!DOCTYPE rdf:RDF [<!ENTITY ex \"http://example.org/\">]>\n#{doc("#{elements}\n<e:D #{A}><e:p>#{'&ex; ' * count}</e:p></e:D>")}"
    nodes = read(text)
    assert_equal count + 2, nodes.size
    assert_equal %(IRI("http://example.org/n#{count}")), nodes[count - 1].args.first.to_s
    assert_equal "http://example.org/ " * count, nodes.last.args.last
    assert_operator nodes.last.args.last.bytesize, :>, before[1]
    assert_equal before, settings.call
  end
end
