# Self-test of rdfxml_sides.rb (not part of the deliverable program).
#
#   ruby selftest.rb                 synthetic documents with the side each must get
#   ruby selftest.rb <file.rdf>...   coverage and namespace cross-check on real files
#
# Coverage: in a document that comes out inside, every element below the root must have been walked
# exactly once, as a node element or as a property element. Namespace cross-check: the IRI this program
# gives each walked element must equal the one REXML gives it (Element#namespace + local name).
require "tmpdir"
require_relative "rdfxml_sides"

# The walk, with a count of what it visits and a record of each element's IRI.
class CountingWalk < Walk
  attr_reader :nodes, :properties, :mismatches

  def initialize
    super
    @nodes = 0
    @properties = 0
    @mismatches = []
  end

  private

  def node_element(element, ns)
    @nodes += 1
    check(element, scope(ns, element))
    super
  end

  def property_element(element, ns)
    @properties += 1
    check(element, scope(ns, element))
    super
  end

  def check(element, ns)
    mine = iri(ns, element)
    theirs = element.namespace.to_s + element.name
    @mismatches << [element.expanded_name, mine, theirs] unless mine == theirs
  end
end

def all_elements(element)
  element.children.grep(REXML::Element).sum { |child| 1 + all_elements(child) }
end

def coverage(path)
  doc = REXML::Document.new(File.binread(path).force_encoding(Encoding::UTF_8))
  walk = CountingWalk.new
  name = catch(:outside) { walk.document(doc) }
  total = all_elements(doc.root)
  walked = walk.nodes + walk.properties
  status = name ? "outside(#{name})" : (walked == total ? "inside, all walked" : "inside, NOT ALL WALKED")
  [status, total, walk.nodes, walk.properties, walk.mismatches]
end

unless ARGV.empty?
  bad = 0
  totals = Hash.new(0)
  ARGV.each do |path|
    next unless side_of(path).first != "unreadable"

    status, total, nodes, properties, mismatches = coverage(path)
    totals[status.sub(/\(.*/, "")] += 1
    totals[:elements] += total
    totals[:nodes] += nodes
    totals[:properties] += properties
    next if !status.include?("NOT") && mismatches.empty?

    bad += 1
    puts "#{path}: #{status} total=#{total} nodes=#{nodes} properties=#{properties} mismatches=#{mismatches.first(3)}"
  end
  puts "files=#{ARGV.size} #{totals} problems=#{bad}"
  exit(bad.zero? ? 0 : 1)
end

R = %(xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:ex="http://example.org/")
def rdf(body, root_attributes = "")
  %(<rdf:RDF #{R} #{root_attributes}>#{body}</rdf:RDF>)
end

def desc(body, attributes = "")
  rdf(%(<rdf:Description #{attributes}>#{body}</rdf:Description>))
end

CASES = [
  # --- bytes and XML declaration
  [%(<?xml version="1.0"?>) + rdf(""), "inside"],
  [%(<?xml version="1.0" encoding="utf-8"?>) + rdf(""), "inside"],
  [%(<?xml version='1.0' encoding='UTF-8' standalone='yes'?>) + rdf(""), "inside"],
  ["\uFEFF" + %(<?xml version="1.0" encoding="UTF-8"?>) + rdf(""), "inside"],
  ["\uFEFF" + rdf(""), "inside"],
  [%(<?xml version="1.1"?>) + rdf(""), "outside xml_declaration"],
  [%(<?xml version="1.0" encoding="ISO-8859-1"?>) + rdf(""), "outside xml_declaration"],
  [%(<?xml version="1.0" encoding="UTF-16"?>) + rdf(""), "outside xml_declaration"],
  [(%(<?xml version="1.0" encoding="ISO-8859-1"?>) + desc("<ex:p>caf\xE9</ex:p>".b)).b, "outside xml_declaration"],
  [desc("<ex:p>caf\xE9</ex:p>".b).b, "outside not_utf8"],
  [rdf("").encode("UTF-16"), "outside not_utf8"],
  ["\n" + %(<?xml version="1.0"?>) + rdf(""), "unreadable"],
  ["<!-- c -->" + %(<?xml version="1.1"?>) + rdf(""), "unreadable"],
  ["", "unreadable"],
  ["<!-- only a comment -->", "unreadable"],
  [rdf("<ex:a>"), "unreadable"],
  [rdf("") + rdf(""), "unreadable"],
  [rdf("<ex:a>a & b</ex:a>"), "unreadable"],
  [rdf(%(<und:a/>)), "unreadable"],
  [rdf(%(<ex:a ex:b="1" ex:b="2"/>)), "unreadable"],
  # --- document type declaration
  [%(<!DOCTYPE rdf:RDF>) + rdf(""), "inside"],
  [%(<!DOCTYPE rdf:RDF []>) + rdf(""), "inside"],
  [%(<!DOCTYPE rdf:RDF [<!-- c --><!ENTITY e "http://example.org/">]>) + desc("", %(rdf:about="&e;x")), "inside"],
  [%(<!DOCTYPE rdf:RDF SYSTEM "x.dtd">) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF PUBLIC "-//A//B" "x.dtd">) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF SYSTEM "x.dtd" [<!ENTITY e "a&#38;b">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ELEMENT a ANY>]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ATTLIST a b CDATA #IMPLIED>]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!NOTATION n SYSTEM "v">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY % p "x">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY e SYSTEM "f.txt">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY e PUBLIC "-//A//B" "f.txt">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY e SYSTEM "f.gif" NDATA gif>]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [%p;]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x"><!ENTITY b "&a;">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&#60;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&#x3c;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&#38;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&amp;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&gt;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY lt "&#38;#60;">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&#x110000;y">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x&#65;&#x42;>y">]>) + rdf(""), "inside"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY a "x"><!ELEMENT a ANY><!ENTITY b "&a;">]>) + rdf(""), "outside doctype"],
  [%(<!DOCTYPE r [<!ENTITY rdf "http://www.w3.org/1999/02/22-rdf-syntax-ns#">]>) +
   %(<rdf:RDF xmlns:rdf="&rdf;" xmlns:ex="http://example.org/"><rdf:Description ex:a="1"/></rdf:RDF>),
   "outside property_attribute"],
  [%(<!DOCTYPE r [<!ENTITY rdf "http://www.w3.org/1999/02/22-rdf-syntax-ns#">]>) +
   %(<r:RDF xmlns:r="&rdf;"><r:Description r:about="x"><r:li/></r:Description></r:RDF>), "outside li"],
  [%(<!DOCTYPE r [<!ENTITY l "Literal">]>) + desc(%(<ex:p rdf:parseType="&l;"/>)), "outside parse_type_literal"],
  [%(<!DOCTYPE r [<!ENTITY l "Collection">]>) + desc(%(<ex:p rdf:parseType="&l;"/>)), "inside"],
  [%(<!DOCTYPE r [<!ENTITY z "">]>) + desc(%(<ex:p rdf:datatype="x">&z;</ex:p>)), "outside empty_with_datatype"],
  [%(<!DOCTYPE r [<!ENTITY z "v">]>) + desc(%(<ex:p rdf:datatype="x">&z;</ex:p>)), "inside"],
  [%(<!DOCTYPE r [<!ENTITY z "">]>) + desc(%(<ex:p rdf:datatype="x"><![CDATA[&z;]]></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:parseType="&#76;iteral"/>)), "outside parse_type_literal"],
  [desc(%(<ex:p rdf:parseType="&#x52;esource"/>)), "outside parse_type_resource"],
  [desc(%(<ex:p rdf:parseType="Co&#108;lection"><rdf:Description/><rdf:Description/></ex:p>)), "inside"],
  [desc(%(<rdf:lix>1</rdf:lix><rdf:List/><rdf:l/>)), "inside"],
  ["\uFEFF" + %(<?xml version="1.1"?>) + rdf(""), "outside xml_declaration"],
  # --- root
  [%(<ex:Book #{R}/>), "outside other_root"],
  [%(<rdf:Description #{R} rdf:about="x"/>), "outside other_root"],
  [%(<RDF/>), "outside other_root"],
  [%(<rdf:rdf #{R}/>), "outside other_root"],
  [%(<RDF xmlns="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><Description about="x"/></RDF>), "outside unprefixed_attribute"],
  [%(<RDF xmlns="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><Bag/></RDF>), "inside"],
  [%(<x:RDF xmlns:x="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><x:Description x:nodeID="a"/></x:RDF>), "inside"],
  [rdf("", %(xml:base="http://example.org/" xml:lang="en")), "inside"],
  [rdf("", %(ex:a="1")), "outside property_attribute"],
  [rdf("", %(a="1")), "outside unprefixed_attribute"],
  [rdf("", %(rdf:about="x")), "inside"],
  # --- node elements (7.2.11)
  [desc(""), "inside"],
  [desc("", %(rdf:about="x")), "inside"],
  [desc("", %(rdf:ID="x")), "inside"],
  [desc("", %(rdf:nodeID="x")), "inside"],
  [rdf(%(<ex:Class rdf:about="x" xml:lang="en" xml:base="http://e/"/>)), "inside"],
  [desc("", %(ex:a="1")), "outside property_attribute"],
  [desc("", %(rdf:type="http://example.org/C")), "outside property_attribute"],
  [desc("", %(rdf:value="1")), "outside property_attribute"],
  [desc("", %(rdf:_1="1")), "outside property_attribute"],
  [desc("", %(about="x")), "outside unprefixed_attribute"],
  [desc("", %(ID="x")), "outside unprefixed_attribute"],
  [desc("", %(type="x")), "outside unprefixed_attribute"],
  [desc("", %(other="x")), "outside unprefixed_attribute"],
  [desc("", %(rdf:about="x" about="y" ex:a="1")), "outside unprefixed_attribute"],
  [desc("", %(xml:space="default" xml:foo="1" xmlnewthing="2" XMLthing="3")), "inside"],
  # wrong, not outside
  [desc("", %(rdf:aboutEach="x")), "inside"],
  [desc("", %(rdf:aboutEachPrefix="x")), "inside"],
  [desc("", %(rdf:bagID="x")), "inside"],
  [desc("", %(rdf:li="x")), "inside"],
  [desc("", %(rdf:resource="x")), "inside"],
  [desc("", %(rdf:datatype="x")), "inside"],
  [desc("", %(rdf:parseType="Literal")), "inside"],
  [desc("", %(rdf:Description="x" rdf:RDF="y")), "inside"],
  [desc("", %(rdf:ID="1 not a name")), "inside"],
  [desc("", %(rdf:ID="a" rdf:nodeID="b" rdf:about="c")), "inside"],
  [rdf(%(<rdf:Description rdf:ID="a"/><rdf:Description rdf:ID="a"/>)), "inside"],
  [rdf(%(<rdf:li/><rdf:RDF/><rdf:ID/><rdf:about/><rdf:bagID/><rdf:parseType/><rdf:resource/><rdf:nodeID/>)), "inside"],
  [rdf(%(stray text<rdf:Description/>)), "inside"],
  [desc("stray text"), "inside"],
  # --- property elements (7.2.14 to 7.2.21)
  [desc(%(<ex:p><rdf:Description/></ex:p>)), "inside"],
  [desc(%(<ex:p> <ex:C rdf:about="x"/> </ex:p>)), "inside"],
  [desc(%(<ex:p>text</ex:p>)), "inside"],
  [desc(%(<ex:p xml:lang="en">text</ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="http://www.w3.org/2001/XMLSchema#int">1</ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="x"> </ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="x"><![CDATA[ ]]></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="x">&#32;</ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="x"><!-- c -->a</ex:p>)), "inside"],
  [desc(%(<ex:p rdf:datatype="x"/>)), "outside empty_with_datatype"],
  [desc(%(<ex:p rdf:datatype="x"></ex:p>)), "outside empty_with_datatype"],
  [desc(%(<ex:p rdf:datatype="x"><!-- c --><?pi d?></ex:p>)), "outside empty_with_datatype"],
  [desc(%(<ex:p rdf:datatype="x"><![CDATA[]]></ex:p>)), "outside empty_with_datatype"],
  [desc(%(<ex:p rdf:datatype="x" rdf:resource="y"/>)), "outside empty_with_datatype"],
  [desc(%(<ex:p rdf:datatype="x"><rdf:Description/></ex:p>)), "inside"],
  [desc(%(<ex:p/>)), "inside"],
  [desc(%(<ex:p></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:resource="x"/>)), "inside"],
  [desc(%(<ex:p rdf:resource="x"><!-- c --><?pi d?></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:nodeID="x"/>)), "inside"],
  [desc(%(<ex:p rdf:parseType="Collection"/>)), "inside"],
  [desc(%(<ex:p rdf:parseType="Collection"><rdf:Description rdf:ID="a"/><ex:C rdf:about="b"/></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:parseType="Collection"><ex:C/><ex:C ex:a="1"/></ex:p>)), "outside property_attribute"],
  [desc(%(<ex:p rdf:parseType="Collection"><ex:C><ex:q rdf:ID="s"/></ex:C></ex:p>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:parseType="Collection"><rdf:li/></ex:p>)), "inside"],
  [desc(%(<ex:p rdf:parseType="Literal"><ex:x a="1"/></ex:p>)), "outside parse_type_literal"],
  [desc(%(<ex:p rdf:parseType="Literal"/>)), "outside parse_type_literal"],
  [desc(%(<ex:p rdf:parseType="Resource"><ex:q rdf:ID="s"/></ex:p>)), "outside parse_type_resource"],
  [desc(%(<ex:p rdf:parseType="literal"/>)), "outside parse_type_other"],
  [desc(%(<ex:p rdf:parseType="daml:collection"><rdf:Description/></ex:p>)), "outside parse_type_other"],
  [desc(%(<ex:p rdf:parseType=""/>)), "outside parse_type_other"],
  [desc(%(<ex:p parseType="Collection"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p resource="x"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p rdf:ID="s">text</ex:p>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:ID="s"/>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:ID="s"><rdf:Description/></ex:p>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:ID="s" rdf:parseType="Collection"/>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:parseType="Resource" rdf:ID="s"/>)), "outside parse_type_resource"],
  [desc(%(<ex:p ex:a="1"/>)), "outside property_attribute"],
  [desc(%(<ex:p rdf:resource="x" ex:a="1"/>)), "outside property_attribute"],
  [desc(%(<ex:p rdf:type="x"/>)), "outside property_attribute"],
  [desc(%(<ex:p ex:a="1" rdf:parseType="Literal"/>)), "outside property_attribute"],
  [desc(%(<rdf:li>1</rdf:li>)), "outside li"],
  [desc(%(<rdf:li rdf:ID="s" ex:a="1"/>)), "outside li"],
  [desc(%(<rdf:_1>1</rdf:_1><rdf:value>2</rdf:value><rdf:type rdf:resource="x"/>)), "inside"],
  [desc(%(<ex:p xml:space="preserve" xmlnewthing="1">text</ex:p>)), "inside"],
  # wrong, not outside
  [desc(%(<ex:p rdf:about="x"/>)), "inside"],
  [desc(%(<ex:p rdf:bagID="x"/>)), "inside"],
  [desc(%(<ex:p rdf:li="x"/>)), "inside"],
  [desc(%(<ex:p rdf:nodeID="a" rdf:resource="b"/>)), "inside"],
  [desc(%(<ex:p rdf:resource="x">text</ex:p>)), "inside"],
  [desc(%(<ex:p><rdf:Description/><rdf:Description/></ex:p>)), "inside"],
  [desc(%(<ex:p>text<rdf:Description/></ex:p>)), "inside"],
  [desc(%(<rdf:Description rdf:resource="x"/><rdf:RDF/><rdf:ID/><rdf:about/><rdf:bagID/><rdf:aboutEach/>)), "inside"],
  # --- alternation and document order
  [desc(%(<ex:p><rdf:Description rdf:ID="n"><ex:q><ex:C rdf:ID="m"/></ex:q></rdf:Description></ex:p>)), "inside"],
  [desc(%(<ex:p><rdf:Description rdf:ID="n"><ex:q rdf:ID="s">v</ex:q></rdf:Description></ex:p>)), "outside id_on_property_element"],
  [desc(%(<ex:p><ex:li/></ex:p>)), "inside"],
  [desc(%(<ex:p><rdf:li/></ex:p>)), "inside"],
  [desc(%(<ex:p><rdf:Description><rdf:li/></rdf:Description></ex:p>)), "outside li"],
  [desc(%(<ex:p rdf:parseType="Resource"/><rdf:li/>)), "outside parse_type_resource"],
  [desc(%(<rdf:li/><ex:p rdf:parseType="Resource"/>)), "outside li"],
  [desc(%(<rdf:li/>), %(ex:a="1")), "outside property_attribute"],
  [rdf(%(<rdf:Description><ex:p rdf:ID="s"/></rdf:Description><rdf:Description ex:a="1"/>)), "outside id_on_property_element"],
  # --- an element whose name XML reserves (opening of section 6): refused where it stands
  [desc(%(<xml:thing ex:a="1"><rdf:li/></xml:thing><xmlthing a="1"/>)), "outside reserved_element"],
  [desc(%(<xmlthing a="1"/>)), "outside reserved_element"],
  [desc(%(<XmLthing/>)), "outside reserved_element"],
  [desc(%(<xmlthing xmlns="http://example.org/"/>)), "outside reserved_element"], # default namespace: still no prefix
  [desc(%(<x:xmlthing xmlns:x="http://example.org/"/>)), "inside"], # a prefix, and it does not begin with xml
  [desc(%(<xmlx:thing xmlns:xmlx="http://example.org/"/>)), "outside reserved_element"],
  [desc(%(<XMLx:thing xmlns:XMLx="http://example.org/"/>)), "outside reserved_element"],
  [rdf(%(<xmlNode rdf:about="x"/>)), "outside reserved_element"],
  [rdf(%(<ex:xmlNode rdf:about="x"/>)), "inside"],
  [%(<RDF xmlns="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><XMLLiteral/></RDF>), "outside reserved_element"],
  [rdf(%(<rdf:XMLLiteral/>)), "inside"],
  [%(<xmlroot/>), "outside reserved_element"],
  [%(<xml:RDF/>), "outside reserved_element"],
  [%(<xmlrdf:RDF xmlns:xmlrdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>), "outside reserved_element"],
  [desc(%(<ex:p rdf:parseType="Collection"><ex:C/><xmlitem/></ex:p>)), "outside reserved_element"],
  [desc(%(<ex:p><xml:n/></ex:p>)), "outside reserved_element"],
  [desc(%(<ex:p rdf:datatype="x"><xml:n/></ex:p>)), "outside reserved_element"],
  [desc(%(<xmlp/><rdf:li/>)), "outside reserved_element"],
  [desc(%(<rdf:li/><xmlp/>)), "outside li"],
  [desc(%(<xmlp/>), %(ex:a="1")), "outside property_attribute"],
  [desc(%(<xmlr:li xmlns:xmlr="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>)), "outside reserved_element"],
  [desc(%(<ex:p rdf:parseType="Literal"><xml:x/></ex:p>)), "outside parse_type_literal"],
  # --- every attribute without a prefix that XML does not reserve, on either kind of element
  [desc("", %(resource="x")), "outside unprefixed_attribute"],
  [desc("", %(parseType="Resource")), "outside unprefixed_attribute"],
  [desc("", %(nodeID="x")), "outside unprefixed_attribute"],
  [desc(%(<ex:p ID="s"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p about="x"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p type="x"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p parseType="Literal"/>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p datatype="y">1</ex:p>)), "outside unprefixed_attribute"],
  [desc(%(<ex:p bagID="z"/>)), "outside unprefixed_attribute"],
  # --- XML 1.0 4.6: a document that declares the predefined entities itself
  [%(<!DOCTYPE rdf:RDF [<!ENTITY lt "&#38;#60;"><!ENTITY gt "&#62;"><!ENTITY amp "&#38;#38;">) +
   %(<!ENTITY apos "&#39;"><!ENTITY quot "&#34;">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY amp "&#38;#38;">]>) + rdf(""), "outside entity_value"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY gt "&#38;#62;">]>) + rdf(""), "outside entity_value"],
  # gt, apos and quot declared without the double escape have a replacement text of one character
  [%(<!DOCTYPE rdf:RDF [<!ENTITY gt "&#62;"><!ENTITY apos "&#39;"><!ENTITY quot "&#34;">]>) +
   desc(%(<ex:p>a &gt; b &apos; &quot;</ex:p>)), "inside"],
  [%(<!DOCTYPE rdf:RDF [<!ENTITY % p "x">]>) + desc(%(<ex:p>v</ex:p>)), "outside doctype"],
  [desc(%(<ex:p xmlns:ex="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>)), "inside"],
  [desc(%(<ex:li xmlns:ex="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>)), "outside li"],
  [desc(%(<li xmlns="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>)), "outside li"],
  [desc(%(<ex:p x:ID="s" xmlns:x="http://www.w3.org/1999/02/22-rdf-syntax-ns#"/>)), "outside id_on_property_element"],
  [desc(%(<ex:p rdf:ID="s" xmlns:rdf="http://not-rdf/"/>)), "outside property_attribute"],
  [%(<rdf:RDF #{R}><rdf:Description xmlns:rdf="http://not-rdf/" rdf:about="x"/></rdf:RDF>), "outside property_attribute"],
  [%(<rdf:RDF #{R}><rdf:Description xmlns:rdf="http://not-rdf/"/></rdf:RDF>), "inside"]
].freeze

failures = 0
Dir.mktmpdir("rdfxml_sides_selftest") do |dir|
  CASES.each_with_index do |(xml, expected), index|
    path = File.join(dir, format("case%03d.rdf", index))
    File.binwrite(path, xml)
    got = side_of(path).reject { |part| part == "-" }.join(" ")
    next if got == expected

    failures += 1
    puts "FAIL case #{index}: expected #{expected}, got #{got}\n     #{xml.b[0, 200].inspect}"
  end
end
puts "#{CASES.size} synthetic cases, #{failures} failures"
exit(failures.zero? ? 0 : 1)
