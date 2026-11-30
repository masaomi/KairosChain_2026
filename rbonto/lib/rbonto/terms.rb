# frozen_string_literal: true

module Rbonto
  # RDF terms. An IRI is a frozen String. Literals and blank nodes are values.
  module NS
    RDF = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    RDFS = "http://www.w3.org/2000/01/rdf-schema#"
    OWL = "http://www.w3.org/2002/07/owl#"
    XSD = "http://www.w3.org/2001/XMLSchema#"
    # The library's own vocabulary for describing rules, derivations and change
    # records. Provisional: it follows the library's name, which is undecided.
    RB = "urn:x-rbonto:"
  end

  BUILTIN_PREFIXES = { RDF: NS::RDF, RDFS: NS::RDFS, OWL: NS::OWL, XSD: NS::XSD, RB: NS::RB }.freeze

  module V
    TYPE = "#{NS::RDF}type".freeze
    FIRST = "#{NS::RDF}first".freeze
    REST = "#{NS::RDF}rest".freeze
    NIL = "#{NS::RDF}nil".freeze
    LANG_STRING = "#{NS::RDF}langString".freeze
    PLAIN_LITERAL = "#{NS::RDF}PlainLiteral".freeze
    SAME_AS = "#{NS::OWL}sameAs".freeze
    DIFFERENT_FROM = "#{NS::OWL}differentFrom".freeze
    XSD_STRING = "#{NS::XSD}string".freeze
    XSD_INTEGER = "#{NS::XSD}integer".freeze
    XSD_DOUBLE = "#{NS::XSD}double".freeze
    XSD_BOOLEAN = "#{NS::XSD}boolean".freeze
  end

  # A literal: lexical form, datatype IRI, and language tag (lower-cased; only
  # with rdf:langString).
  Literal = Data.define(:lexical, :datatype, :lang) do
    def initialize(lexical:, datatype: V::XSD_STRING, lang: nil)
      raise ArgumentError, "a literal must be valid UTF-8" unless Rbonto.utf8?(lexical.to_s)

      lang = lang&.to_s&.downcase
      datatype = V::LANG_STRING if lang
      super(lexical: lexical.to_s.dup.freeze, datatype: datatype.to_s.dup.freeze, lang: lang&.freeze)
    end

    def to_s = Terms.show(self)
  end

  # A blank node, scoped by the source it was read from.
  Blank = Data.define(:id) do
    def initialize(id:) = super(id: id.to_s.dup.freeze)
    def to_s = "_:#{id}"
  end

  module Terms
    module_function

    def iri?(t) = t.is_a?(String)
    def literal?(t) = t.is_a?(Literal)
    def blank?(t) = t.is_a?(Blank)
    def term?(t) = iri?(t) || literal?(t) || blank?(t)

    SHOW_PREFIXES = { "rdf" => NS::RDF, "rdfs" => NS::RDFS, "owl" => NS::OWL, "xsd" => NS::XSD, "rb" => NS::RB }.freeze

    # Compact display in the notation of the W3C rule tables (owl:sameAs,
    # "0"^^xsd:nonNegativeInteger); full IRIs in angle brackets otherwise.
    def show(t)
      case t
      when String
        pre, ns = SHOW_PREFIXES.find { |_, n| t.start_with?(n) && t.length > n.length }
        pre ? "#{pre}:#{t.delete_prefix(ns)}" : "<#{t}>"
      when Literal
        return "#{t.lexical.dump}@#{t.lang}" if t.lang
        return t.lexical.dump if t.datatype == V::XSD_STRING

        "#{t.lexical.dump}^^#{show(t.datatype)}"
      when Blank then t.to_s
      when Var then "?#{t.name}"
      else t.inspect
      end
    end

    def show_triple(t) = "T(#{t.map { |x| show(x) }.join(', ')})"

    # An injective, locale-independent key for a term or a triple, for digests
    # and ordering (show is for reading, not for keys).
    def key(t)
      case t
      when String then "I#{t}"
      when Literal then "L#{t.lexical.dump}^#{t.datatype}@#{t.lang}"
      when Blank then "B#{t.id}"
      when Var then "V#{t.name}"
      else raise ArgumentError, "no key for #{t.class}"
      end
    end

    def triple_key(t) = t.map { |x| key(x) }.join("\u0000")
  end
end
