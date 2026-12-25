# Author's check that selftest.rb has teeth (not part of the deliverable program).
#   ruby mutate.rb
# Each mutation changes one place of rdfxml_sides.rb in a copy made in a temporary directory, then
# runs the synthetic cases of selftest.rb against the copy. A mutation is "caught" when at least one
# case fails; "SURVIVED" means no case tells the mutated program from the real one.
require "tmpdir"
require "open3"
require "rbconfig"

HERE = __dir__
SOURCE = File.read(File.join(HERE, "rdfxml_sides.rb"))
SELFTEST = File.read(File.join(HERE, "selftest.rb"))

MUTATIONS = [
  ["no li", 'outside("li") if iri(ns, element) == RDF + "li"', "nil"],
  ["li on any rdf name", 'iri(ns, element) == RDF + "li"', 'iri(ns, element).start_with?(RDF + "l")'],
  ["no id_on_property_element", 'outside("id_on_property_element")', "nil"],
  ["no parse_type_literal", 'outside("parse_type_literal") if value == "Literal"', "nil"],
  ["no parse_type_resource", 'outside("parse_type_resource") if value == "Resource"', "nil"],
  ["no parse_type_other", 'outside("parse_type_other") unless value == "Collection"', "nil"],
  ["Collection refused", 'unless value == "Collection"', 'unless value == "collection"'],
  ["datatype always refused", 'outside("empty_with_datatype") if empty', 'outside("empty_with_datatype")'],
  ["datatype never refused", 'outside("empty_with_datatype") if empty', "nil"],
  ["empty ignores text", "empty = children.empty? && !text?(element)", "empty = children.empty?"],
  ["empty ignores elements", "empty = children.empty? && !text?(element)", "empty = !text?(element)"],
  ["no property attribute on property element", 'outside("property_attribute") if property_attribute?(uri) # 7.2.25', "nil"],
  ["no property attribute on node element",
   "attribute_events(element, ns) { |uri, _| outside(\"property_attribute\") if property_attribute?(uri) }\n    child_elements(element).each { |child| property_element(child, ns) }",
   "attribute_events(element, ns) { |uri, _| nil }\n    child_elements(element).each { |child| property_element(child, ns) }"],
  ["no property attribute on root",
   "attribute_events(root, ns) { |uri, _| outside(\"property_attribute\") if property_attribute?(uri) }",
   "attribute_events(root, ns) { |uri, _| nil }"],
  ["root attributes not read", "attribute_events(root, ns) { |uri, _| outside(\"property_attribute\") if property_attribute?(uri) }", "nil"],
  ["no unprefixed_attribute", 'outside("unprefixed_attribute") if attribute.prefix.empty?', "next if attribute.prefix.empty?"],
  ["reserved names case-sensitive", 'RESERVED = /\Axml/i', 'RESERVED = /\Axml/'],
  ["reserved names only xmlns", 'RESERVED = /\Axml/i', 'RESERVED = /\Axmlns/i'],
  ["reserved names only with xml: prefix or xmlns", 'RESERVED = /\Axml/i', 'RESERVED = /\Axml(:|ns)/i'],
  ["reserved attribute is an event", "next if attribute.expanded_name.match?(RESERVED)", "nil"],
  ["reserved root accepted", "    refuse_reserved(root)\n", ""],
  ["reserved node element accepted", "def node_element(element, ns)\n    refuse_reserved(element)", "def node_element(element, ns)"],
  ["reserved property element accepted", "def property_element(element, ns)\n    refuse_reserved(element)", "def property_element(element, ns)"],
  ["reserved element passed over with what it holds", 'outside("reserved_element") if element.expanded_name.match?(RESERVED)',
   "nil"],
  ["reserved element only without a namespace", 'outside("reserved_element") if element.expanded_name.match?(RESERVED)',
   'outside("reserved_element") if element.expanded_name.match?(RESERVED) && (element.prefix != "" || element.namespace.to_s == "")'],
  ["reserved element only by its local name", 'outside("reserved_element") if element.expanded_name.match?(RESERVED)',
   'outside("reserved_element") if element.name.match?(RESERVED)'],
  ["reserved root judged after other_root",
   "    refuse_reserved(root)\n    ns = scope({}, root)\n    outside(\"other_root\") unless iri(ns, root) == RDF + \"RDF\"\n",
   "    ns = scope({}, root)\n    outside(\"other_root\") unless iri(ns, root) == RDF + \"RDF\"\n    refuse_reserved(root)\n"],
  ["reserved property element judged after li",
   "    refuse_reserved(element)\n    ns = scope(ns, element)\n    outside(\"li\") if iri(ns, element) == RDF + \"li\" # 7.2.14: rdf:li, renamed by the list expansion of 7.4\n",
   "    ns = scope(ns, element)\n    outside(\"li\") if iri(ns, element) == RDF + \"li\" # 7.2.14: rdf:li, renamed by the list expansion of 7.4\n    refuse_reserved(element)\n"],
  ["no other_root", 'outside("other_root") unless iri(ns, root) == RDF + "RDF"', "nil"],
  ["root by prefix", 'iri(ns, root) == RDF + "RDF"', 'root.expanded_name == "rdf:RDF"'],
  ["external subset accepted", 'outside("doctype") if doctype.external_id', "nil"],
  ["comment in subset refused", "next if declaration.is_a?(REXML::Comment)", "nil"],
  ["external entity accepted", "declaration.is_a?(REXML::Entity) && declaration.value &&", "declaration.is_a?(REXML::Entity) &&"],
  ["parameter entity accepted", "&&\n                        !declaration.to_s.start_with?(\"<!ENTITY %\")", ""],
  ["other declarations accepted", 'outside("doctype") unless internal_entity', "next unless internal_entity"],
  ["entity value with & accepted", "text.match?(/[<&]/)", "text.match?(/[<]/)"],
  ["entity value with < accepted", "text.match?(/[<&]/)", "text.match?(/[&]/)"],
  ["no entity_value", 'outside("entity_value") if text.match?(/[<&]/)', "nil"],
  ["entity value not as replacement text", "text = replacement_text(declaration.value)", "text = declaration.value"],
  ["entity value fully expanded", "text = replacement_text(declaration.value)", "text = expand(declaration.value)"],
  ["entities not kept", "@entities[declaration.name] ||= text", "nil"],
  ["no version check", '(version && version != "1.0") ||', ""],
  ["no encoding check", ' || (encoding && !encoding.casecmp?("UTF-8"))', ""],
  ["encoding compared with case", '!encoding.casecmp?("UTF-8")', 'encoding != "UTF-8"'],
  ["declaration not after a byte order mark", '/\A(?:\xEF\xBB\xBF)?<\?xml\s[^?]*\?>/n', '/\A<\?xml\s[^?]*\?>/n'],
  ["no not_utf8", '"not_utf8" unless bytes.dup.force_encoding(Encoding::UTF_8).valid_encoding?', "nil"],
  ["late declaration accepted", "doc.root.nil? || late", "doc.root.nil?"],
  ["no root accepted as unreadable", "return [\"unreadable\", \"-\"] if doc.root.nil? || late", "return [\"unreadable\", \"-\"] if late"],
  ["parse errors not caught", "rescue REXML::ParseException\n  [\"unreadable\", \"-\"]", "rescue REXML::UndefinedNamespaceException\n  [\"unreadable\", \"-\"]"],
  ["namespace value not expanded", '[a.prefix == "xmlns" ? a.name : "", expand(a.to_s)]', '[a.prefix == "xmlns" ? a.name : "", a.to_s]'],
  ["default namespace not scoped", '[a.prefix == "xmlns" ? a.name : "", expand(a.to_s)]', "[a.name, expand(a.to_s)]"],
  ["scope not inherited", "ns.merge(declarations.to_h", "{}.merge(declarations.to_h"],
  ["node element does not scope", "    ns = scope(ns, element)\n    attribute_events(element, ns) { |uri, _|", "    attribute_events(element, ns) { |uri, _|"],
  ["property element does not scope", "    ns = scope(ns, element)\n    outside(\"li\")", "    outside(\"li\")"],
  ["attribute value not expanded", "yield ns.fetch(attribute.prefix, \"\") + attribute.name, expand(attribute.to_s)",
   "yield ns.fetch(attribute.prefix, \"\") + attribute.name, attribute.to_s"],
  # Equivalent for the sides: no namespace name, rdf:parseType value or empty text depends on &lt; &gt;
  # &amp; &apos; &quot;. Expected to survive.
  ["predefined entities not expanded (equivalent, expected to survive)", "PREDEFINED[name] || @entities[name] || reference", "@entities[name] || reference"],
  ["declared entities not expanded", "PREDEFINED[name] || @entities[name] || reference", "PREDEFINED[name] || reference"],
  ["character references not expanded in text", "name ? PREDEFINED[name] || @entities[name] || reference : character(reference)",
   "name ? PREDEFINED[name] || @entities[name] || reference : reference"],
  ["hex read as decimal", 'reference[2] == "x" ? reference[3..].hex : reference[2..].to_i', "reference[2..].to_i"],
  ["bad character number raises", "rescue RangeError\n    reference", "rescue ZeroDivisionError\n    reference"],
  ["cdata expanded like text", "text.is_a?(REXML::CData) ? text.to_s : expand(text.to_s)", "expand(text.to_s)"],
  ["text not expanded", "text.is_a?(REXML::CData) ? text.to_s : expand(text.to_s)", "text.to_s"],
  ["white space is no text", "!(text.is_a?(REXML::CData) ? text.to_s : expand(text.to_s)).empty?",
   "!(text.is_a?(REXML::CData) ? text.to_s : expand(text.to_s)).strip.empty?"],
  ["children of a node element walked as node elements", "child_elements(element).each { |child| property_element(child, ns) }",
   "child_elements(element).each { |child| node_element(child, ns) }"],
  ["children of a property element walked as property elements", "children.each { |child| node_element(child, ns) }",
   "children.each { |child| property_element(child, ns) }"],
  ["children of a property element not walked", "children.each { |child| node_element(child, ns) }", "nil"],
  ["children of the root walked as property elements", "child_elements(root).each { |child| node_element(child, ns) }",
   "child_elements(root).each { |child| property_element(child, ns) }"],
  ["attributes after children", "    attribute_events(element, ns) { |uri, _| outside(\"property_attribute\") if property_attribute?(uri) }\n    child_elements(element).each { |child| property_element(child, ns) }",
   "    child_elements(element).each { |child| property_element(child, ns) }\n    attribute_events(element, ns) { |uri, _| outside(\"property_attribute\") if property_attribute?(uri) }"],
  ["first refusal not kept", "throw :outside, name", "@last = name"]
] + %w[RDF ID about parseType resource nodeID datatype Description li aboutEach aboutEachPrefix bagID].map do |name|
  ["#{name} taken for a property attribute", /(%w\[[^\]]*?)\b#{name}\b ?/, '\1']
end

survivors = []
MUTATIONS.each do |label, from, to|
  count = from.is_a?(Regexp) ? SOURCE.scan(from).size : SOURCE.scan(from).size
  unless count == 1
    survivors << "#{label}: NOT APPLIED (#{count} places)"
    next
  end
  Dir.mktmpdir("rdfxml_sides_mutant") do |dir|
    File.write(File.join(dir, "rdfxml_sides.rb"), SOURCE.sub(from, to))
    File.write(File.join(dir, "selftest.rb"), SELFTEST)
    out, status = Open3.capture2e(RbConfig.ruby, File.join(dir, "selftest.rb"))
    caught = !status.success?
    survivors << "#{label}: SURVIVED" unless caught
    puts format("%-9s %s%s", caught ? "caught" : "SURVIVED", label, caught ? "  (#{out.scan(/^FAIL/).size} cases#{out.include?('Error') ? ', error' : ''})" : "")
  end
end
puts "#{MUTATIONS.size} mutations, #{survivors.size} not caught"
puts survivors
