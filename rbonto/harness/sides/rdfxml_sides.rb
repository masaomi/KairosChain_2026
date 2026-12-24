#!/usr/bin/env ruby
# frozen_string_literal: true

# rdfxml_sides.rb -- on which side of a declared subset of RDF/XML does a document fall?
#
#   ruby rdfxml_sides.rb <file.rdf>...
#
# One line per file, tab-separated: the path as given; "inside", "outside" or "unreadable"; and, for
# "outside", the name of the first construct outside the set in document order, otherwise "-".
#
#   inside      the document uses only constructs of the declared set (it may still be wrong RDF/XML)
#   outside     it uses at least one construct that the declared set refuses by name
#   unreadable  it cannot be walked: the XML parser (REXML) rejects it, or it has no root element, or its
#               XML declaration is not at the very start
#
# The declared set, by the productions of RDF 1.1 XML Syntax (W3C Recommendation, 25 February 2014; the
# numbers 7.2.x below are its productions, 6.x its sections):
#   in   doc and RDF (7.2.8, 7.2.9) with rdf:RDF as the root; nodeElement (7.2.11), typed or
#        rdf:Description, with rdf:about, rdf:ID, rdf:nodeID or none of them; propertyElt (7.2.14) as
#        resourcePropertyElt (7.2.15), literalPropertyElt (7.2.16, with or without rdf:datatype),
#        parseTypeCollectionPropertyElt (7.2.19) and emptyPropertyElt (7.2.21) with rdf:resource,
#        rdf:nodeID or neither; xml:base, xml:lang, relative IRI references. Every other attribute
#        whose name XML reserves is passed over, as 6.1.2 has it.
#   out  property_attribute (7.2.25), unprefixed_attribute (any other attribute without a prefix),
#        id_on_property_element (7.2.22 there), parse_type_literal, parse_type_resource,
#        parse_type_other (7.2.17, 7.2.18, 7.2.20), li (rdf:li as a property element),
#        empty_with_datatype, other_root, reserved_element (an element whose name XML reserves).
# Below the grammar, XML 1.0 and Namespaces in XML are read as they stand, except for:
#   out  doctype (an external subset, or anything declared but internal general entities),
#        entity_value (an entity whose replacement text holds "<" or "&"), xml_declaration (a version
#        other than 1.0 or an encoding other than UTF-8), not_utf8.
#
# The walk follows the grammar: the children of a node element are property elements, the children of
# a property element are node elements, and an attribute is judged by the kind of element that carries
# it. A document that breaks the grammar with constructs of the set alone (two identifiers, or a name
# that 7.2.5 to 7.2.7 forbid where it stands, such as rdf:bagID) is wrong, not outside: "inside".
# The program reads the files it is given and nothing else.

require "rexml/document"

RDF = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"

# 7.2.7 propertyAttributeURIs: anyURI - ( coreSyntaxTerms | rdf:Description | rdf:li | oldTerms ).
# An attribute with one of these twelve names is never a property attribute.
NOT_PROPERTY_ATTRIBUTE =
  %w[RDF ID about parseType resource nodeID datatype Description li aboutEach aboutEachPrefix bagID]
  .map { |name| RDF + name }.freeze

# The names XML reserves, in the words of the opening of section 6 (elements) and of 6.1.2 (attributes):
# "[prefix] beginning with xml", or "[prefix] property having no value" and "[local name] beginning with
# xml", in any case. The test names [prefix] and [local name] only, so "no prefix" is read as no prefix
# in the name as written, whether or not a default namespace applies: the written name begins with xml.
# A reserved attribute is passed over (xml:lang, xml:base, xmlns, xmlns:p, xml:space ...); a reserved
# element is outside the set.
RESERVED = /\Axml/i

PREDEFINED = { "lt" => "<", "gt" => ">", "amp" => "&", "apos" => "'", "quot" => '"' }.freeze
CHARACTER_REFERENCE = /&#(?:x\h+|\d+);/
REFERENCE = /#{CHARACTER_REFERENCE}|&([^#;&\s]+);/ # group 1: the name of an entity

# The side of one file: ["inside" | "outside" | "unreadable", name of the first outside construct | "-"].
def side_of(path)
  bytes = File.binread(path)
  name = refused_bytes(bytes) and return ["outside", name]
  text = bytes.force_encoding(Encoding::UTF_8)
  doc = REXML::Document.new(text)
  # XML 1.0 [1] and [22]: there is a root element, and an XML declaration stands at the very start or
  # nowhere. REXML lets both faults through.
  late = doc.children.any?(REXML::XMLDecl) && !text.match?(/\A\uFEFF?<\?xml\s/)
  return ["unreadable", "-"] if doc.root.nil? || late

  name = catch(:outside) { Walk.new.document(doc) }
  name ? ["outside", name] : ["inside", "-"]
rescue REXML::ParseException
  ["unreadable", "-"]
end

# The two refusals that are judged on the bytes, before any parsing. XML 1.0 [23] XMLDecl: the version
# is 1.0 and the encoding, when one is named, is UTF-8. Then every byte is UTF-8.
def refused_bytes(bytes)
  if (declaration = bytes[/\A(?:\xEF\xBB\xBF)?<\?xml\s[^?]*\?>/n])
    version = declaration[/\sversion\s*=\s*["']([^"']*)["']/n, 1]
    encoding = declaration[/\sencoding\s*=\s*["']([^"']*)["']/n, 1]
    return "xml_declaration" if (version && version != "1.0") || (encoding && !encoding.casecmp?("UTF-8"))
  end
  "not_utf8" unless bytes.dup.force_encoding(Encoding::UTF_8).valid_encoding?
end

# One document, walked in document order. The walk stops at the first construct outside the set.
class Walk
  def initialize
    @entities = {} # name => replacement text, for the internal entities the document declares
  end

  # 7.2.8 doc and 7.2.9 RDF: the document element is rdf:RDF; it takes no attribute and holds a
  # nodeElementList (7.2.10). Returns nil when nothing was refused.
  def document(doc)
    document_type(doc.doctype) if doc.doctype
    root = doc.root
    refuse_reserved(root)
    ns = scope({}, root)
    outside("other_root") unless iri(ns, root) == RDF + "RDF"
    attribute_events(root, ns) { |uri, _| outside("property_attribute") if property_attribute?(uri) }
    child_elements(root).each { |child| node_element(child, ns) }
    nil
  end

  private

  def outside(name)
    throw :outside, name
  end

  # Section 6: an element whose name XML reserves is mapped to no event by the Recommendation; the set
  # refuses it where it stands, before the grammar looks at it (so before other_root and li).
  def refuse_reserved(element)
    outside("reserved_element") if element.expanded_name.match?(RESERVED)
  end

  # XML 1.0 [28] doctypedecl. In the set: an internal subset that holds nothing but declarations of
  # internal general entities ([71] GEDecl with an EntityValue) whose replacement text is free of "<"
  # and "&". A comment declares nothing and passes. A document that declares lt or amp itself is
  # outside by this rule: XML 1.0 4.6 has them declared with a replacement text that holds "&".
  def document_type(doctype)
    outside("doctype") if doctype.external_id # [75] ExternalID: the declaration names an external subset
    doctype.children.each do |declaration|
      next if declaration.is_a?(REXML::Comment)

      internal_entity = declaration.is_a?(REXML::Entity) && declaration.value &&
                        !declaration.to_s.start_with?("<!ENTITY %")
      # Otherwise: an external or parameter entity, ELEMENT, ATTLIST, NOTATION, or a reference %name;
      outside("doctype") unless internal_entity
      text = replacement_text(declaration.value)
      outside("entity_value") if text.match?(/[<&]/)
      @entities[declaration.name] ||= text # XML 1.0 4.2: the first declaration of a name binds
    end
  end

  # 7.2.11 nodeElement: attributes (idAttr | nodeIdAttr | aboutAttr)?, propertyAttr*; then a
  # propertyEltList (7.2.13). rdf:ID, rdf:nodeID and rdf:about are in the set here. Any other name of
  # 7.2.7 on a node element (rdf:resource, rdf:bagID, rdf:li ...) and a name 7.2.5 forbids for the
  # element itself (rdf:li among them) make the document wrong, not outside.
  def node_element(element, ns)
    refuse_reserved(element)
    ns = scope(ns, element)
    attribute_events(element, ns) { |uri, _| outside("property_attribute") if property_attribute?(uri) }
    child_elements(element).each { |child| property_element(child, ns) }
  end

  # 7.2.14 propertyElt, one of seven forms (7.2.15 to 7.2.21) that its rdf:parseType and its content
  # tell apart. In the set: 7.2.15, 7.2.16, 7.2.19 and 7.2.21, without rdf:ID and property attributes.
  def property_element(element, ns)
    refuse_reserved(element)
    ns = scope(ns, element)
    outside("li") if iri(ns, element) == RDF + "li" # 7.2.14: rdf:li, renamed by the list expansion of 7.4
    children = child_elements(element)
    empty = children.empty? && !text?(element) # 7.2.21: no element and no character between the tags
    attribute_events(element, ns) do |uri, value|
      case uri
      when RDF + "ID" # 7.2.22 on a property element: the statement is reified (7.3)
        outside("id_on_property_element")
      when RDF + "parseType" # 7.2.28 to 7.2.31 pick the form; "Collection" (7.2.19) is in the set
        outside("parse_type_literal") if value == "Literal" # 7.2.17
        outside("parse_type_resource") if value == "Resource" # 7.2.18
        outside("parse_type_other") unless value == "Collection" # 7.2.20
      when RDF + "datatype" # 7.2.27: in the set on text (7.2.16), outside on an empty element (7.2.21)
        outside("empty_with_datatype") if empty
      else # rdf:resource and rdf:nodeID (7.2.21) are in the set; the other names of 7.2.7 are wrong
        outside("property_attribute") if property_attribute?(uri) # 7.2.25
      end
    end
    # 7.2.15 holds one nodeElement and 7.2.19 a nodeElementList (7.2.10); 7.2.16 and 7.2.21 hold none.
    children.each { |child| node_element(child, ns) }
  end

  # 7.2.25 propertyAttr: an attribute whose IRI is one of propertyAttributeURIs (7.2.7), on whatever
  # element it stands.
  def property_attribute?(uri)
    !NOT_PROPERTY_ATTRIBUTE.include?(uri)
  end

  # 6.1.2 and 6.1.4: the attribute events of an element, each as its IRI and its value. Reserved names
  # are passed over. The set refuses every other attribute without a prefix: the five that 6.1.4 has a
  # reader accept (ID, about, resource, parseType, type) and those it forbids alike. The order is that
  # of the start tag, as REXML keeps it: two attributes with one local name and two prefixes come
  # together, at the place of the first.
  def attribute_events(element, ns)
    element.attributes.each_attribute do |attribute|
      next if attribute.expanded_name.match?(RESERVED)

      outside("unprefixed_attribute") if attribute.prefix.empty?
      yield ns.fetch(attribute.prefix, "") + attribute.name, expand(attribute.to_s)
    end
  end

  # 6.2: the element children, in document order. Comments and processing instructions give no event.
  def child_elements(element)
    element.children.grep(REXML::Element)
  end

  # 6.1.5: a text event is one or more characters. A reference counts by what it stands for; a CDATA
  # section holds its characters as they are written.
  def text?(element)
    element.children.grep(REXML::Text).any? do |text|
      !(text.is_a?(REXML::CData) ? text.to_s : expand(text.to_s)).empty?
    end
  end

  # Namespaces in XML: the declarations on this element, added to those in scope (prefix => name, with
  # "" for the default namespace). A declared name may hold references, as xmlns:owl="&owl;" does.
  def scope(ns, element)
    declarations = element.attributes.each_attribute.select { |a| a.expanded_name.match?(/\Axmlns(:|\z)/) }
    ns.merge(declarations.to_h { |a| [a.prefix == "xmlns" ? a.name : "", expand(a.to_s)] })
  end

  # 6.1.2: the IRI of an element is its namespace name followed by its local name.
  def iri(ns, element)
    ns.fetch(element.prefix, "") + element.name
  end

  # XML 1.0 4.1: the character that a character reference stands for. A number that names no character
  # is left as it is written.
  def character(reference)
    code = reference[2] == "x" ? reference[3..].hex : reference[2..].to_i
    code.chr(Encoding::UTF_8)
  rescue RangeError
    reference
  end

  # XML 1.0 4.5: the replacement text of an internal entity is its value with the character references
  # replaced; a reference to another entity stays as it is written.
  def replacement_text(value)
    value.gsub(CHARACTER_REFERENCE) { |reference| character(reference) }
  end

  # XML 1.0 4.4: text or an attribute value as the grammar gets it, with each reference replaced by what
  # it stands for. The replacement text of a declared entity is plain text here (see document_type), so
  # one pass is enough, and "&amp;#60;" stays the five characters "&#60;".
  def expand(raw)
    raw.gsub(REFERENCE) do |reference|
      name = Regexp.last_match(1)
      name ? PREDEFINED[name] || @entities[name] || reference : character(reference)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby rdfxml_sides.rb <file.rdf>..." if ARGV.empty?
  ARGV.each { |path| puts [path, *side_of(path)].join("\t") }
end
