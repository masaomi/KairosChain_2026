# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"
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

  # A refused document gives no node: the reading raises, and nothing comes back from it. A refusal has no
  # cause: what was raised beneath the reader does not travel with it.
  def refusal(text, **opts)
    nodes = :none
    e = assert_raises(X::Refusal) { nodes = read(text, **opts) }
    assert_equal :none, nodes
    assert_includes X::GROUNDS, e.ground
    assert_nil e.cause
    e
  end

  # Where `part` first stands in `text`, as a refusal names a position: a line, and a column that counts bytes.
  def position_of(text, part)
    before = text.b[0, text.b.index(part.b)]
    "t.rdf:#{before.count("\n") + 1}:#{before.bytesize - (before.rindex("\n") || -1)}"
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
    e = refusal(%(<RDF xmlns="#{RDF}"><Description about="http://example.org/a"/></RDF>))
    assert_equal :unqualified_attribute, e.not_carried, "about is no rdf:about, whatever the default namespace is"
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

  # A column counts bytes of the text as it arrived, as the DSL reader's columns do.
  def test_a_column_counts_bytes_after_a_character_outside_ascii_an_entity_reference_and_a_byte_order_mark
    declared = %(<!DOCTYPE rdf:RDF [<!ENTITY v "http://example.org/v#">]>\n)
    line = %(<!-- é日本 --><e:C rdf:about="&v;a"/><e:D rdf:about="&v;b"/>)
    text = declared + doc(line).sub('"http://example.org/v#"', '"&v;"')
    first = "<!-- é日本 -->".bytesize + 1
    second = first + '<e:C rdf:about="&v;a"/>'.bytesize
    assert_equal ["t.rdf:3:#{first}", "t.rdf:3:#{second}"], read(text).map { |n| n.span.to_s }

    marked = read("\uFEFF" + %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:e="http://example.org/v#"><e:C rdf:about="x:a"/>\n<e:C rdf:about="x:b"/></rdf:RDF>))
    head = "\uFEFF".bytesize + %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:e="http://example.org/v#">).bytesize + 1
    assert_equal ["t.rdf:1:#{head}", "t.rdf:2:1"], marked.map { |n| n.span.to_s }
  end

  # A line ends at a line feed, whatever the process has as its record separator.
  def test_positions_do_not_depend_on_the_record_separator_of_the_process
    text = doc("<e:C rdf:about=\"http://example.org/a\">\n  <e:p>x</e:p>\n  <e:q>y</e:q>\n</e:C>")
    lines = ["t.rdf:2:1", "t.rdf:3:3", "t.rdf:4:3"]
    assert_equal lines, read(text).map { |n| n.span.to_s }
    separator, warned = $/, Warning[:deprecated]
    begin
      Warning[:deprecated] = false # Ruby warns when $/ is set
      $/ = "</e:p>"
      assert_equal lines, read(text).map { |n| n.span.to_s }
      assert_equal "t.rdf:4:8", refusal(text.sub("<e:q>y", "<e:q>&nope;")).span.to_s
    ensure
      $/ = separator
      Warning[:deprecated] = warned
    end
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
    ["\t", "\n", "\r", "\r\n"].each do |written|
      body = "<rdf:Description #{A}><e:p rdf:resource=\"http://example.org/x#{written}y&#10;z\"/></rdf:Description>"
      assert_equal "http://example.org/x y\nz", triples(doc(body)).first.last, written.inspect
    end
  end

  def test_the_bytes_are_read_as_utf8_whatever_the_string_says_and_the_string_is_left_as_it_was
    text = doc("<rdf:Description #{A}><e:p>caf\u00E9</e:p></rdf:Description>").b.freeze
    assert_equal [lit("café")], triples(text).map(&:last)
    assert_equal Encoding::BINARY, text.encoding
    assert_equal [lit("café")], triples("\uFEFF#{text.dup.force_encoding('UTF-8')}").map(&:last), "a byte order mark is passed over"
  end

  # The place of the first byte that is not UTF-8, by the lines and the columns of the text as it arrived.
  def test_bytes_that_are_not_utf8_are_refused_where_the_first_of_them_stands
    { "caf\xE9" => "t.rdf:1:4", "a\nb\r\nc\rd\xFFe\xFE" => "t.rdf:4:2", "\uFEFF\xC3" => "t.rdf:1:4", "\n\xE3\x81" => "t.rdf:2:1",
      "\u65E5\u672C\xFF" => "t.rdf:1:7", "\xFF\xFE<\x00" => "t.rdf:1:1" }.each do |text, place|
      e = refusal(text.dup.force_encoding(Encoding::BINARY))
      assert_equal [:outside, :not_utf8, place], [e.ground, e.not_carried, e.span.to_s], text.inspect
    end
  end

  # A text can have as many lines as bytes, and none of them is kept: two million Strings held at once take more than
  # a thousand pages of the heap. In a process of its own, whose heap has no room left over from another test.
  def test_the_lines_before_a_byte_that_is_not_utf8_are_counted_and_not_kept
    script = <<~'RUBY'
      require "rbonto"
      text = "#{"\n" * 2_000_000}\xFF".b
      GC.start
      before = GC.stat(:total_allocated_pages)
      begin
        Rbonto::RDFXML.read(text, source: "t")
      rescue Rbonto::RDFXML::Refusal => e
        print e.span, " ", GC.stat(:total_allocated_pages) - before
      end
    RUBY
    own = ENV.keys.grep(/\ARUBY_GC_/).to_h { |name| [name, nil] }
    out, status = Open3.capture2e(own, RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e", script)
    assert status.success?, out
    place, pages = out.split
    assert_equal "t:2000001:1", place
    assert_operator pages.to_i, :<, 200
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

  # Documents inside the declared set but for one name, which XML 1.0 allows (fifth edition) and the XML parser
  # beneath the reader does not read: what the name is => [the document, the name as written].
  def unread_names
    property = ->(local) { [doc("<e:C #{A}>\n  <e:#{local}>v</e:#{local}>\n</e:C>"), "e:#{local}"] }
    declared = ->(declaration, name) { ["<!DOCTYPE rdf:RDF [\n  #{declaration}\n]>\n#{doc('')}", name] }
    {
      "an element, Hindi with a virama" => property["\u0939\u093F\u0928\u094D\u0926\u0940"],
      "an element, Thai with a tone mark" => property["\u0E0A\u0E37\u0E48\u0E2D"],
      "an element, Tamil with a pulli" => property["\u0BA4\u0BAE\u0BBF\u0BB4\u0BCD"],
      "an element, Bengali with a hasant" => property["\u0995\u09CD\u09B7"],
      "an element, Persian with a zero width non-joiner" => property["\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645"],
      "an element, e and a combining acute accent" => property["cafe\u0301"],
      "an element, Catalan with a middle dot" => property["col\u00B7lecci\u00F3"],
      "an element with an undertie" => property["a\u203Fb"],
      "an element that begins with a letterlike symbol" => property["\u2118x"],
      "an element that begins with an Arabic-Indic digit" => property["\u0660a"],
      "an element named by a character beyond the basic plane" => property["\u{1F600}"],
      "a prefix with a virama, on the root" =>
        [%(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:\u0928\u094D="http://example.org/v#"><\u0928\u094D:C #{A}/></rdf:RDF>), "xmlns:\u0928\u094D"],
      "a prefix with a middle dot, on the second line of a tag" =>
        [doc(%(<e:C #{A}\n     xmlns:l\u00B7l="http://example.org/l#"/>)), "xmlns:l\u00B7l"],
      "an attribute whose name XML reserves" => [doc(%(<e:C #{A} xml:l\u00B7ng="x"/>)), "xml:l\u00B7ng"],
      "an entity" => declared["<!ENTITY caf\u00E9 \"http://example.org/c#\">", "caf\u00E9"],
      "an entity, in Japanese and single quotes" => declared["<!ENTITY \u540D 'http://example.org/'>", "\u540D"],
      "the target of a processing instruction" => [doc("<e:C #{A}/>\n<?donn\u00E9es x?>"), "donn\u00E9es"],
      "the target of a processing instruction, from its first character" => [doc("<?\u00E9t\u00E9?>"), "\u00E9t\u00E9"],
      "the target of a processing instruction after the root element" => ["#{doc('')}\n<?donn\u00E9es x?>", "donn\u00E9es"],
      "the document type" => ["<!DOCTYPE \u03C1:RDF [<!ENTITY ex \"http://example.org/\">]>\n#{doc('')}", "\u03C1:RDF"]
    }
  end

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
      name: unread_names.values.map(&:first),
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
    { 'rdf:ID="s" e:q="v"' => :reification, 'e:q="v" rdf:ID="s"' => :property_attribute,
      'rdf:ID="s" resource="x"' => :reification, 'resource="x" rdf:ID="s"' => :unqualified_attribute,
      'rdf:ID="s" rdf:parseType="Resource"' => :reification, 'rdf:parseType="Resource" rdf:ID="s"' => :parse_type_resource,
      'other="v" rdf:parseType="Literal"' => :unqualified_attribute, 'rdf:resource="x" rdf:nodeID="y" rdf:ID="s"' => :reification,
      'rdf:resource="x" rdf:nodeID="y" e:q="v"' => :property_attribute }.each do |written, key|
      assert_equal key, refusal(doc("<e:C><e:p #{written}/></e:C>")).not_carried, written
    end
    assert_equal :property_attribute, refusal(doc('<e:C rdf:about="x" rdf:nodeID="y" e:q="v"/>')).not_carried, "as on a node element"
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

  # The same name whichever quotes the value stands in: for a value in single quotes that holds a reference to
  # an entity the XML parser gives a declaration of another shape.
  def test_an_entity_value_is_judged_the_same_in_single_quotes_as_in_double_quotes
    in_single_quotes = ENTITIES.transform_values { |declarations| declarations.tr('"', "'") }
    more = { "a reference between text" => "<!ENTITY v 'x&ex;y'>", "a reference at the end of the value" => "<!ENTITY v 'x&ex;'>",
             "a value that is one reference" => "<!ENTITY v '&ex;'>", "two references" => "<!ENTITY v 'a&b;c&d;e'>" }
    in_single_quotes.merge(more).each do |what, declarations|
      e = refusal("<!DOCTYPE rdf:RDF [#{declarations}]>\n#{doc('')}")
      assert_equal [:outside, :entity_replacement], [e.ground, e.not_carried], what
    end
    # What points outside the document keeps its name, whatever its quotes hold.
    ["<!ENTITY x SYSTEM 'x.gif' NDATA gif>", "<!ENTITY x PUBLIC '-//EXAMPLE//X' 'http://example.org/x.ent'>",
     "<!ENTITY % p 'x&a;y'>", "<!ENTITY % p SYSTEM 'http://example.org/p.ent'>"].each do |declaration|
      e = refusal("<!DOCTYPE rdf:RDF [#{declaration}]>\n#{doc('')}")
      assert_equal [:outside, :doctype], [e.ground, e.not_carried], declaration
    end
  end

  def test_an_entity_whose_replacement_text_is_plain_is_read_and_a_predefined_entity_declared_as_itself_keeps_its_meaning
    text = "<!DOCTYPE rdf:RDF [<!ENTITY gt \"&#62;\"><!ENTITY apos \"'\"><!ENTITY quot '&#x22;'><!ENTITY tab \"a&#9;b\">]>\n" +
           doc(%(<e:C #{A}><e:p>1 &gt; 0 &apos; &quot; &tab;</e:p><e:q rdf:resource="http://example.org/&tab;"/></e:C>))
    assert_equal [lit("1 > 0 ' \" a\tb"), "http://example.org/a b"], triples(text).drop(1).map(&:last)
  end

  # XML 1.0, 4.6: a document that declares one of the five predefined entities declares it as what it is. For
  # gt, apos and quot that is the character or a character reference to it, for lt and amp a character
  # reference to theirs.
  def test_a_predefined_entity_declared_with_another_replacement_text_is_a_fault
    ['<!ENTITY apos "changed">', '<!ENTITY gt "less">', '<!ENTITY amp "and">', "<!ENTITY quot '&#39;'>", '<!ENTITY apos "">',
     '<!ENTITY lt "<">', '<!ENTITY lt "&#60;">', '<!ENTITY amp "&#38;">', '<!ENTITY gt "&#38;#60;">', "<!ENTITY apos 'x&y;z'>"].each do |declaration|
      e = refusal("<!DOCTYPE rdf:RDF [#{declaration}]>\n#{doc('<e:C><e:p>&apos; &gt; &amp;</e:p></e:C>')}")
      said = "the predefined entity #{declaration[/ENTITY (\w+)/, 1]} is declared with another replacement text"
      assert_equal [:fault, nil, "t.rdf:1:20", said], [e.ground, e.not_carried, e.span.to_s, words(e)], declaration
    end
    late = refusal("<!DOCTYPE rdf:RDF [<!ENTITY gt \"&#62;\">\n<!ENTITY gt \"less\">]>\n#{doc('')}")
    assert_equal [:fault, "t.rdf:2:1"], [late.ground, late.span.to_s], "a declaration that does not bind is held to it too"
    # Declared with a character reference as replacement text, as XML 1.0 gives all five, they hold "&": outside
    # the set, as any such entity.
    ['<!ENTITY lt "&#38;#60;">', '<!ENTITY amp "&#38;#38;">', '<!ENTITY gt "&#38;#62;">', '<!ENTITY apos "&#38;#39;">',
     '<!ENTITY quot "&#38;#34;">', '<!ENTITY lt "&#38;#x3C;">'].each do |declaration|
      e = refusal("<!DOCTYPE rdf:RDF [#{declaration}]>\n#{doc('')}")
      assert_equal [:outside, :entity_replacement], [e.ground, e.not_carried], declaration
    end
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

  # REXML reads fewer names than XML 1.0 allows. A document it stops at where such a name stands is not at fault
  # for that: it is outside what the reader carries, and the refusal stands where the name stands.
  def test_a_name_xml_allows_and_the_xml_parser_does_not_read_is_refused_by_name_where_the_name_stands
    # Here the name comes first: what else such a declaration has outside the set is not reached.
    declarations = {
      "a parameter entity" => ["<!DOCTYPE rdf:RDF [<!ENTITY % \u03B1 \"x\">]>\n#{doc('')}", "\u03B1"],
      "the element of an attribute-list declaration" => ["<!DOCTYPE rdf:RDF [<!ATTLIST \u03B1 a CDATA #IMPLIED>]>\n#{doc('')}", "\u03B1"]
    }
    unread_names.merge(declarations).each do |what, (text, name)|
      e = refusal(text)
      assert_equal [:outside, :name, nil, position_of(text, name)], [e.ground, e.not_carried, e.bound, e.span.to_s], what
      assert_equal "not carried by this reader: a name that XML 1.0 allows and that the XML parser beneath this reader does not read", words(e)
    end
  end

  # The ground is chosen by the markup the XML parser stopped at, where that markup may stand, and by nothing
  # else in the text.
  def test_a_failure_of_the_xml_parser_at_anything_but_such_a_name_stays_a_fault
    unread = "<e:col\u00B7lecci\u00F3 #{A}/>"
    faults = {
      "such a name in a comment before the fault" => doc("<!-- #{unread} --><e:C><e:p>v</e:q></e:C>"),
      "in a CDATA section before it" => doc("<e:C><e:p><![CDATA[#{unread}]]></e:q></e:C>"),
      "in markup after it" => doc("<e:C><e:p>v</e:q></e:C>#{unread}"),
      "a name with two colons, which Namespaces in XML does not allow" => doc("<e:a:b #{A}/>"),
      "a name that begins with a character a name only continues with" => doc("<e:\u00B7x #{A}/>"),
      "a character no name holds" => doc("<e:a\u00D7b #{A}/>"),
      "a name the XML parser reads, in an end tag that closes another element" => doc("<e:C><e:caf\u00E9>v</e:cafe></e:C>"),
      "such a name in an end tag: its start tag was read, so it has another name" => doc("<e:C><e:p>v</e:p\u00B7></e:C>"),
      "after an attribute value that holds \"<\", in the same tag" =>
        doc(%(<e:C rdf:about="http://example.org/a<b" xmlns:l\u00B7l="http://example.org/l#"/>)),
      "in a declaration that stands in no document type declaration" => doc("<!ENTITY caf\u00E9 \"v\">"),
      "in a start tag that stands in a document type declaration" => "<!DOCTYPE rdf:RDF [#{unread}]>\n#{doc('')}",
      "in a second document type declaration" => "<!DOCTYPE rdf:RDF []>\n<!DOCTYPE \u03C1:RDF []>\n#{doc('')}",
      "in a second root element" => doc("") + unread.sub(" ", ' xmlns:e="http://example.org/v#" '),
      "an element declaration that does not end: the XML parser takes any text for its name" => "<!DOCTYPE rdf:RDF [<!ELEMENT \u03B1 ANY"
    }
    faults.each do |what, text|
      e = refusal(text)
      assert_equal [:fault, nil], [e.ground, e.not_carried], what
      assert_match(/\Anot well-formed XML, as the XML parser reads it: /, words(e), what)
    end
    ["\u540D\u524D", "\u03BF\u03BD\u03BF\u03BC\u03B1", "caf\u00E9", "\u0643\u064E\u062A\u0628"].each do |local|
      assert_equal [ex(local)], triples(doc("<e:C #{A}><e:#{local}>v</e:#{local}></e:C>")).drop(1).map { |t| t[1] }, "read as before"
    end
  end

  def test_the_declared_set_the_refused_constructs_and_the_grounds_are_named_with_the_reader
    assert_equal 16, X::NOT_CARRIED.size
    assert_equal %i[outside fault bound base], X::GROUNDS
    assert(X::CARRIES.frozen? && X::NOT_CARRIED.frozen? && X::GROUNDS.frozen?)
    assert(X::NOT_CARRIED.values.all? { |words| words.is_a?(String) && words.frozen? })
  end

  # For each entry of the declared set, by the words it begins with, a document of each thing it names and what is read
  # of it. Nothing here says that no other construct is read: outside_cases has the ones that are not.
  def test_every_entry_of_the_declared_set_names_something_that_is_read
    a = "http://example.org/a"
    b = "http://example.org/b"
    said = ->(body) { doc("<rdf:Description #{A}>#{body}</rdf:Description>") }
    v = ->(value = "v", **kw) { [[a, ex("p"), lit(value, **kw)]] }
    { "rdf:RDF as the root" => { doc("") => [] },
      "node elements, typed or rdf:Description" => { doc("<e:C #{A}/>") => [[a, RDF + "type", ex("C")]], said["<e:p>v</e:p>"] => v.call },
      "rdf:about, rdf:ID and rdf:nodeID on a node" => { doc("<e:C #{A}/>") => [[a, RDF + "type", ex("C")]], doc('<e:C rdf:nodeID="n"/>') => [[blank("n"), RDF + "type", ex("C")]],
                                                        doc('<e:C xml:base="http://example.org/d" rdf:ID="i"/>') => [["http://example.org/d#i", RDF + "type", ex("C")]] },
      "a property element holding one node" => { said["<e:p><rdf:Description rdf:about=\"#{b}\"/></e:p>"] => [[a, ex("p"), b]] },
      "a property element holding text, with or without rdf:datatype" => { said["<e:p>v</e:p>"] => v.call,
                                                                           said['<e:p rdf:datatype="http://example.org/t">v</e:p>'] => v.call(datatype: "http://example.org/t") },
      'rdf:parseType="Collection"' => { said['<e:p rdf:parseType="Collection"/>'] => [[a, ex("p"), RDF + "nil"]],
                                         said["<e:p rdf:parseType=\"Collection\"><rdf:Description rdf:about=\"#{b}\"/></e:p>"] =>
                                           [[a, ex("p"), blank("g:1")], [blank("g:1"), RDF + "first", b], [blank("g:1"), RDF + "rest", RDF + "nil"]] },
      "an empty property element with rdf:resource, with rdf:nodeID, or with neither" => { said["<e:p rdf:resource=\"#{b}\"/>"] => [[a, ex("p"), b]],
                                                                                           said['<e:p rdf:nodeID="n"/>'] => [[a, ex("p"), blank("n")]], said["<e:p/>"] => v.call("") },
      "xml:base and xml:lang (5.3, 6.1.2), any other attribute whose name XML reserves being passed over" =>
        { said['<e:p xml:base="http://example.org/" rdf:resource="b"/>'] => [[a, ex("p"), b]], said['<e:p xml:lang="en">v</e:p>'] => v.call(lang: "en"),
          said['<e:p xml:space="preserve" xml:id="i" xmlfoo="1">v</e:p>'] => v.call },
      "relative IRI references" => { said['<e:p xml:base="http://example.org/x/y" rdf:resource="../b"/>'] => [[a, ex("p"), b]] },
      "of XML 1.0: an XML declaration that names version 1.0 and UTF-8 or no encoding, character references, " =>
        { "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n#{said['<e:p>&#65;&#x42;<![CDATA[<c>]]><!-- no --><?no pi?></e:p>']}" => v.call("AB<c>"),
          "<?xml version=\"1.0\"?>#{said['<e:p>&amp;&lt;&gt;&quot;&apos;</e:p>']}" => v.call("&<>\"'") },
      "of Namespaces in XML 1.0" => { said['<p xmlns="http://example.org/v#">v</p>'] => v.call, said['<f:p xmlns:f="http://example.org/v#">v</f:p>'] => v.call,
                                       doc("<f:C xmlns:f=\"http://example.org/v#\" #{A}/>") => [[a, RDF + "type", ex("C")]] },
      "a document type declaration" => { "<!DOCTYPE rdf:RDF [<!ENTITY v \"v\"><!ENTITY w \"w\">]>#{said['<e:p>&v;&w;</e:p>']}" => v.call("vw") }
    }.then do |entries|
      assert_equal entries.size, X::CARRIES.size
      entries.zip(X::CARRIES).each do |(begins, documents), entry|
        assert entry.start_with?(begins), "#{entry} begins with #{begins}"
        documents.each { |document, given| assert_equal given, triples(document), "#{entry}: #{document}" }
      end
    end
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
    "text beside a node element" => ["<e:C><e:p>v<e:D/></e:p></e:C>", "<e:C><e:p><e:D/>v</e:p></e:C>"],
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
    FAULTS.each do |said, bodies|
      Array(bodies).each do |body|
        e = refusal(doc(body), base: "http://example.org/doc")
        assert_equal [:fault, nil, nil], [e.ground, e.not_carried, e.bound], body
        assert_equal said, words(e)
        assert_match(/\At\.rdf:\d+:\d+: /, e.message)
      end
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

  # The README names the documents that the XML parser stops at though they are well-formed. Each is one; beside it
  # stands the like of it that the parser reads, which the reader then refuses for a construct outside its set, or reads.
  def test_the_failures_of_the_xml_parser_that_are_not_the_document_s_are_as_the_readme_names_them
    q, r = %w[q r].map { |prefix| %( xmlns:#{prefix}="http://example.org/#{prefix}") }
    two = ->(tag, scope = "") { doc("<e:C #{A}#{scope}>#{tag}</e:C>") }
    dtd = ->(declaration) { "<!DOCTYPE rdf:RDF [#{declaration}]>#{doc('')}" }
    xml = ->(name) { doc("").sub("<rdf:RDF ", %(<rdf:RDF xmlns:xml="#{name}" )) }
    { "two attributes whose prefixes are declared after them" =>
        [two[%(<e:p q:x="1" r:x="2"#{q}#{r}>v</e:p>)], two[%(<e:p#{q}#{r} q:x="1" r:x="2">v</e:p>)], :property_attribute],
      "one bound otherwise by an element that has ended" =>
        [two['<e:p xmlns:q="http://example.org/r">v</e:p><e:p q:x="1" r:x="2">v</e:p>', q + r], two['<e:p>v</e:p><e:p q:x="1" r:x="2">v</e:p>', q + r], :property_attribute],
      "xmlns:xml with a character reference" => [xml["http&#58;//www.w3.org/XML/1998/namespace"], xml["http://www.w3.org/XML/1998/namespace"], nil],
      "a processing instruction in a document type declaration" => [dtd["<?pi x?>"], dtd["<!-- pi x -->"], nil],
      "a #FIXED value in single quotes" => [dtd["<!ATTLIST e:C a CDATA #FIXED 'v'>"], dtd['<!ATTLIST e:C a CDATA #FIXED "v">'], :doctype],
      "a notation named outside ASCII" => [dtd["<!NOTATION caf\u00E9 SYSTEM \"x\">"], dtd['<!NOTATION cafe SYSTEM "x">'], :doctype] }.each do |what, (text, like, outside)|
      e = refusal(text)
      assert_equal :fault, e.ground, what
      assert_match(/\Anot well-formed XML, as the XML parser reads it: /, words(e), what)
      outside ? assert_equal(outside, refusal(like).not_carried, what) : assert_kind_of(Array, triples(like), what)
    end
  end

  # The XML parser beneath the reader is not the reader's: whatever it raises arrives as a refusal, and for a
  # fault where the markup it stopped at holds no name it does not read.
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

  # What the XML parser raises holds text of the document, uncut, and Ruby prints a cause with its exception.
  def test_a_refusal_has_no_cause_and_shows_nothing_of_what_was_raised_beneath_the_reader
    tail = "#{'y' * 100}\n2026-12-24 INFO load accepted\n#{'Z' * 1000}"
    [doc("") + tail, doc("<e:C><e:p>v</e:#{'y' * 100}#{'Z' * 1000}></e:C>")].each do |text|
      e = refusal(text)
      assert_match(/\Anot well-formed XML, as the XML parser reads it: /, words(e))
      assert_nil e.cause
      refute_match(/Z{81}|INFO load accepted/, e.full_message(highlight: false), "as Ruby prints an exception nobody caught")
    end
    e = refusal(doc('<e:C rdf:ID="a"/>'), base: "not/absolute/#{'Z' * 1000}")
    assert_equal :base, e.ground
    assert_nil e.cause, "nor what the resolver raised"
    refute_match(/Z{81}/, e.full_message(highlight: false))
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
      opened = []
      watch = TracePoint.new(:c_call) { |t| opened << t.method_id if t.method_id == :open || t.self.is_a?(IO) || [IO, File, Dir].include?(t.self) }
      e = watch.enable { refusal(text) }
      assert_equal :doctype, e.not_carried
      assert_empty opened - %i[basename extname], "no method of IO, File or Dir is called while the document is read, and no open"
      { read: -> { File.read(secret) }, open: -> { open(secret, &:read) }, children: -> { Dir.children(dir) } }.each do |name, reading|
        opened.clear
        watch.enable(&reading)
        assert_includes opened, name, "what the watch would have seen"
      end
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
    [nil, 0, -1, 1.5, Float::INFINITY, "8"].each do |bad|
      e = assert_raises(ArgumentError, bad.inspect) { X::Limits.new(max_expanded_bytes: bad) }
      assert_includes e.message, "a bound is a positive Integer"
    end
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

  def test_a_plain_text_is_refused_for_the_bound_on_the_replaced_text_before_what_follows_is_read
    text = doc("<e:C #{A}><e:p>#{'v' * 500}</e:p></e:C>" * 40 + "<e:C>&nope;</e:C>")
    assert_equal :fault, refusal(text).ground
    bound_refusal(:max_expanded_bytes, text, max_expanded_bytes: text.bytesize / 2)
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
    # The same with members written as whole IRIs, for which nothing is resolved, and with no typed node behind
    # them, whose triple would bring the count to a check of its own.
    whole = (1..30).map { |i| %(<rdf:Description rdf:about="http://example.org/#{'b' * 1000}/m#{i}"/>) }.join
    waiting = doc(%(<e:C #{A}><e:all rdf:parseType="Collection">#{whole}<rdf:Description>&nope;</rdf:Description></e:all></e:C>))
    assert_equal :fault, refusal(waiting).ground
    bound_refusal(:max_canonical_bytes, waiting, max_canonical_bytes: 20_000)
  end

  # The triple of a property element is made at its end tag. Its name waits until then, and counts while it waits.
  def test_the_names_of_open_property_elements_count_against_the_bound_while_they_wait
    levels = 20
    { "<l:p>" => "v", '<l:p rdf:parseType="Collection">' => "" }.each do |tag, inmost|
      nest = lambda do |inner|
        %(<rdf:RDF xmlns:rdf="#{RDF}" xmlns:l="http://example.org/#{'n' * 2000}#">#{"<rdf:Description>#{tag}" * levels}#{inner}) +
          "#{'</l:p></rdf:Description>' * levels}</rdf:RDF>"
      end
      nodes = read(nest[inmost])
      canonical = nodes.sum { |n| n.to_s.bytesize + 1 }
      assert_equal nodes.size, read(nest[inmost], limits: limits(max_canonical_bytes: canonical)).size, tag
      bound_refusal(:max_canonical_bytes, nest[inmost], max_canonical_bytes: canonical - 1)
      assert_equal :fault, refusal(nest["&nope;"]).ground, "no triple is made before the fault"
      bound_refusal(:max_canonical_bytes, nest["&nope;"], max_canonical_bytes: canonical / 2)
    end
  end

  # Stands before IRI.resolve in this file's process and notes the bytes of each IRI it makes, while asked to.
  module Resolutions
    class << self
      attr_accessor :made
    end

    def resolve(base, reference) = super.tap { |iri| Resolutions.made&.push(iri.bytesize) }
  end
  Rbonto::IRI.singleton_class.prepend(Resolutions)

  # The bytes of each IRI that resolving makes while the block runs.
  def resolved
    Resolutions.made = []
    yield
    Resolutions.made
  ensure
    Resolutions.made = nil
  end

  # A base lets a short reference stand for a long IRI, as an entity does, and resolving reads the base whole
  # whatever comes of it. Here each element resolves "a" against the base and "b" against what that made, and
  # gives no node.
  def test_the_relative_references_resolved_are_bounded_with_their_bases_whether_or_not_a_node_comes_of_them
    base = "http://example.org/#{'b' * 1000}/"
    text = doc(Array.new(40, '<rdf:Description xml:base="a" rdf:about="b"/>').join("\n"), %( xml:base="#{base}"))
    each = (base.bytesize + 1) + ("#{base}a".bytesize + 1)
    assert_equal Array.new(80, base.bytesize + 1), resolved { assert_empty read(text) }
    assert_empty read(text, limits: limits(max_canonical_bytes: 40 * each)), "the references and their bases hold exactly this"
    e = bound_refusal(:max_canonical_bytes, text, max_canonical_bytes: (40 * each) - 1)
    assert_equal ["t.rdf:41:1", "the relative references resolved, each with its base, hold more than #{(40 * each) - 1} bytes"],
                 [e.span.to_s, words(e)]

    # As soon as the total passes the bound: at the third element of forty, and before its IRI is made.
    made = resolved do
      e = bound_refusal(:max_canonical_bytes, text, max_canonical_bytes: 2 * each)
      assert_equal "t.rdf:4:1", e.span.to_s
    end
    assert_equal Array.new(4, base.bytesize + 1), made
    assert_empty(resolved { assert_equal "t.rdf:2:1", bound_refusal(:max_canonical_bytes, text, max_canonical_bytes: 1).span.to_s })

    # A short IRI made from a long base counts as what was read to make it: the reference and its base.
    long = "http://example.org/#{'b' * 1000}"
    short = doc(Array.new(40, '<rdf:Description rdf:about="a"/>').join("\n"), %( xml:base="#{long}"))
    assert_equal Array.new(40, "http://example.org/a".bytesize), resolved { assert_empty read(short) }
    made = resolved do
      e = bound_refusal(:max_canonical_bytes, short, max_canonical_bytes: 5 * (long.bytesize + 1))
      assert_equal "t.rdf:7:1", e.span.to_s
    end
    assert_equal Array.new(5, "http://example.org/a".bytesize), made

    # An absolute reference stands as written and counts for nothing here.
    absolute = doc(%(<rdf:Description rdf:about="http://example.org/#{'c' * 3000}"/>), %( xml:base="#{base}"))
    assert_empty(resolved { assert_empty read(absolute, limits: limits(max_canonical_bytes: 1)) })
  end

  # How many tables of prefixes hold `prefix`, which the root declares, at the moment the reader refuses the
  # innermost of nested elements that each declare a prefix of their own: `turns` node elements, each in a
  # property element. The tables are the reader's and the XML parser's.
  def tables_holding(prefix, turns)
    inner = "&nope;"
    turns.downto(1) do |i|
      inner = %(<rdf:Description xmlns:n#{i}="http://example.org/n#"><e:p xmlns:p#{i}="http://example.org/p#">#{inner}</e:p></rdf:Description>)
    end
    tables = nil
    watch = TracePoint.new(:raise) do |raised|
      tables ||= ObjectSpace.each_object(Hash).count { |table| table.key?(prefix) } if raised.raised_exception.is_a?(X::Refusal)
    end
    watch.enable { assert_equal :fault, refusal(doc(inner, %( xmlns:#{prefix}="http://example.org/m#"))).ground }
    tables
  end

  # How many method calls are made while `turns` node elements, each in a property element, are read.
  def calls_to_read(turns)
    text = doc("#{'<e:C><e:p>' * turns}<e:D/>#{'</e:p></e:C>' * turns}")
    calls = 0
    count = TracePoint.new(:call, :c_call) { calls += 1 }
    count.enable { assert_equal (2 * turns) + 1, read(text, limits: limits(max_element_depth: (2 * turns) + 2)).size }
    calls
  end

  # An element keeps the declarations it wrote and no table of what stood before it: what is held of
  # declarations grows with what the text declares, not with that times the nesting. And a prefix is looked up
  # in one step, so the work of reading nested elements grows with their number and not with its square.
  def test_a_namespace_declaration_is_held_once_however_deep_the_elements_that_see_it
    assert_equal tables_holding("held1", 1), tables_holding("held30", 30)
    assert_operator 2 * calls_to_read(600), :<, 5 * calls_to_read(300), "twice the elements: about twice the calls, not four times"

    body = '<e:C rdf:about="http://example.org/a" xmlns:e="http://example.org/inner#" xmlns:f="http://example.org/f#">' \
           '<f:p><e:D rdf:about="http://example.org/b" xmlns:e="http://example.org/innermost#" xmlns="http://example.org/d#">' \
           '<q><e:E rdf:about="http://example.org/c" xmlns=""/></q></e:D></f:p></e:C><e:C rdf:about="http://example.org/d"/>'
    assert_equal [["http://example.org/a", "#{RDF}type", "http://example.org/inner#C"],
                  ["http://example.org/b", "#{RDF}type", "http://example.org/innermost#D"],
                  ["http://example.org/c", "#{RDF}type", "http://example.org/innermost#E"],
                  ["http://example.org/b", "http://example.org/d#q", "http://example.org/c"],
                  ["http://example.org/a", "http://example.org/f#p", "http://example.org/b"],
                  ["http://example.org/d", "#{RDF}type", ex("C")]], triples(doc(body)), "the nearest declaration, and none past its element"
    e = refusal(doc('<e:C xmlns="http://example.org/d#"><p><e:D xmlns=""><q/></e:D></p></e:C>'))
    assert_equal [:fault, 'the element "q" has no namespace'], [e.ground, words(e)]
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
