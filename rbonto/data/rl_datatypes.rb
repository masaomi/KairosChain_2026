# The datatypes OWL 2 RL supports (W3C OWL 2 Profiles §4.2), with the value
# space each belongs to and its facets (W3C OWL 2 Structural Specification §4:
# decimal and the integer types share one value space; float, double and
# decimal are pairwise disjoint; hexBinary and base64Binary are disjoint;
# anyURI is disjoint from the strings; a dateTime value keeps its offset).
#
# Data, read by Prism and never executed. Pinned: it holds its own change rule,
# which denies every change, and it loads only when its digest equals the
# digest in lib/rbonto/kb.rb. The value spaces themselves are kernel code
# (lib/rbonto/datatypes.rb); rdf:XMLLiteral values are not computed (no XML
# canonicalization), so its literals are unknown to every value-space test.

Evolve(deny: :all)

Datatype(RDF.PlainLiteral, space: :plain_literal)
Datatype(RDF.XMLLiteral, space: :xml_literal)
Datatype(RDFS.Literal, space: :any)

Datatype(XSD.decimal, space: :real)
Datatype(XSD.integer, space: :real, integer: true)
Datatype(XSD.nonNegativeInteger, space: :real, integer: true, min: 0)
Datatype(XSD.nonPositiveInteger, space: :real, integer: true, max: 0)
Datatype(XSD.positiveInteger, space: :real, integer: true, min: 1)
Datatype(XSD.negativeInteger, space: :real, integer: true, max: -1)
Datatype(XSD.long, space: :real, integer: true, min: -9223372036854775808, max: 9223372036854775807)
Datatype(XSD.int, space: :real, integer: true, min: -2147483648, max: 2147483647)
Datatype(XSD.short, space: :real, integer: true, min: -32768, max: 32767)
Datatype(XSD.byte, space: :real, integer: true, min: -128, max: 127)
Datatype(XSD.unsignedLong, space: :real, integer: true, min: 0, max: 18446744073709551615)
Datatype(XSD.unsignedInt, space: :real, integer: true, min: 0, max: 4294967295)
Datatype(XSD.unsignedShort, space: :real, integer: true, min: 0, max: 65535)
Datatype(XSD.unsignedByte, space: :real, integer: true, min: 0, max: 255)

Datatype(XSD.float, space: :float)
Datatype(XSD.double, space: :double)

Datatype(XSD.string, space: :string)
Datatype(XSD.normalizedString, space: :string, pattern: :normalized)
Datatype(XSD.token, space: :string, pattern: :token)
Datatype(XSD.language, space: :string, pattern: :language)
Datatype(XSD.Name, space: :string, pattern: :name)
Datatype(XSD.NCName, space: :string, pattern: :ncname)
Datatype(XSD.NMTOKEN, space: :string, pattern: :nmtoken)

Datatype(XSD.boolean, space: :boolean)
Datatype(XSD.hexBinary, space: :hex_binary)
Datatype(XSD.base64Binary, space: :base64_binary)
Datatype(XSD.anyURI, space: :any_uri)
Datatype(XSD.dateTime, space: :date_time)
Datatype(XSD.dateTimeStamp, space: :date_time, timezone: :required)
