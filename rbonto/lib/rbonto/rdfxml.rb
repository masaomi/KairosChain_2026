# frozen_string_literal: true

require "digest"
require "rexml/parsers/baseparser"
require_relative "node"
require_relative "terms"
require_relative "reader"
require_relative "datatypes"
require_relative "iri"

module Rbonto
  # RDF/XML text -> T nodes (design S2-1), or a refusal naming its ground and its position. A function of the
  # text, the base and the limits: nothing is fetched, nothing outside the text is followed, no setting of the
  # process is changed, and a document is read whole or not at all.
  #
  # The reader carries a declared part of RDF 1.1 XML Syntax (W3C Recommendation, 25 February 2014) and of XML
  # beneath it: the constructs the documents of slice 2 use. CARRIES names them; NOT_CARRIED names the constructs
  # it refuses by name. A refusal says which of four grounds it has (Refusal#ground), so a host can tell
  # "outside what this reader carries" from a fault of the document, a bound that was met and a missing base.
  #
  # Below the grammar the text is tokenized as XML by REXML's pull parser, which yields names, attribute values
  # and character data as written. Namespaces, references, xml:base and xml:lang are resolved here, and so is
  # what REXML lets pass: a second root element, a stray ampersand, a character XML does not allow. Entity
  # references are replaced and counted here, so REXML's own limits on expansion, which are settings of the
  # process, neither decide what is read nor are changed. REXML reads fewer names than XML 1.0 allows: a
  # document it stops at, in markup that holds such a name, is refused by name as outside what this reader
  # carries.
  module RDFXML
    RDF = NS::RDF
    XML = "http://www.w3.org/XML/1998/namespace"

    CARRIES = [
      "rdf:RDF as the root element (7.2.9)",
      "node elements, typed or rdf:Description (7.2.11)",
      "rdf:about, rdf:ID and rdf:nodeID on a node element (7.2.22 to 7.2.24)",
      "a property element holding one node element (7.2.15)",
      "a property element holding text, with or without rdf:datatype (7.2.16)",
      "rdf:parseType=\"Collection\" (7.2.19)",
      "an empty property element with rdf:resource, with rdf:nodeID, or with neither (7.2.21)",
      "xml:base and xml:lang (5.3, 6.1.2), any other attribute whose name XML reserves being passed over",
      "relative IRI references (5.3)",
      "of XML 1.0: an XML declaration that names version 1.0 and UTF-8 or no encoding, character references, " \
      "references to the five predefined entities, CDATA sections, and comments and processing instructions, which " \
      "are passed over (the XML parser takes a processing instruction inside a document type declaration for a fault)",
      "of Namespaces in XML 1.0: namespace declarations on any element, a default namespace among them",
      "a document type declaration whose internal subset declares internal general entities, the replacement " \
      "text of each holding no \"<\" and no \"&\""
    ].freeze

    # The constructs outside the declared set, each with the fixed words a refusal names it by.
    NOT_CARRIED = {
      property_attribute: "a property attribute (7.2.25)",
      unqualified_attribute: "an attribute without a prefix (6.1.4)",
      reification: "rdf:ID on a property element (7.3)",
      parse_type_resource: "rdf:parseType=\"Resource\" (7.2.18)",
      parse_type_literal: "rdf:parseType=\"Literal\" (7.2.17)",
      parse_type_other: "rdf:parseType with a value other than Collection, Resource or Literal (7.2.20)",
      li: "rdf:li (7.4)",
      empty_datatype: "rdf:datatype on an empty property element (7.2.21)",
      reserved_element: "an element whose name XML reserves (6)",
      other_root: "a root element other than rdf:RDF (7.2.1)",
      doctype: "a document type declaration that names an external subset or holds anything but declarations of " \
               "internal general entities",
      entity_replacement: "an entity whose replacement text holds \"<\" or \"&\"",
      name: "a name that XML 1.0 allows and that the XML parser beneath this reader does not read",
      xml_version: "an XML declaration naming a version other than 1.0",
      encoding: "an XML declaration naming an encoding other than UTF-8",
      not_utf8: "bytes that are not UTF-8"
    }.freeze

    GROUNDS = %i[outside fault bound base].freeze

    # A document that was not read. `ground` is one of GROUNDS:
    #   :outside  the first construct outside the declared set that the reader met; `not_carried` is its key in
    #             NOT_CARRIED
    #   :fault    the document is at fault: it is not well-formed XML, or not RDF/XML as the Recommendation
    #             defines it. A failure of the XML parser, of any kind, arrives as this, but for the one that
    #             NOT_CARRIED names: the markup it stopped at holds a name XML allows and it does not read. Some
    #             failures of it are not the document's; these are the ones known. It takes two attributes with one
    #             local name, one of which may have no prefix, for one when a prefix of theirs is declared after
    #             them in the tag, or was bound otherwise by an element that has ended. It refuses an xmlns:xml
    #             whose value is written with a reference. And inside a document type declaration it stops at a
    #             processing instruction, at a #FIXED value in single quotes, and at a name outside ASCII in a
    #             notation, after NDATA, as an attribute or a value of an ATTLIST declaration, or in a reference
    #             inside an entity's value
    #   :bound    a bound was met; `bound` names it, a member of Limits
    #   :base     a relative reference or an rdf:ID with no absolute base in scope
    # The message is in the reader's own fixed words. What it quotes, of the document or of what the XML parser
    # said, stands in quotes and is cut to QUOTE_LENGTH characters. A refusal has no cause: what the XML parser
    # raised, which holds the text of the document, does not travel with it.
    class Refusal < ReadError
      attr_reader :ground, :not_carried, :bound

      def initialize(message, span, ground:, not_carried: nil, bound: nil)
        @ground = ground
        @not_carried = not_carried
        @bound = bound
        super(message, span)
      end
    end

    # The host's bounds on one reading. Each acts while the text is read:
    #   max_text_bytes       the bytes of the text as it arrived
    #   max_expanded_bytes   the bytes of the text with its entity references replaced, counted as each is replaced
    #   max_element_depth    how deep its elements nest
    #   max_canonical_bytes  the bytes of the canonical text of the nodes the reader gives, one node to a line,
    #                        counted as each node is made. Never above Reader::MAX_BYTES, which is what the reader
    #                        of canonical text accepts: what was read can be read back. The relative references
    #                        resolved, each with its base, are held to it too, in a count of their own, whether
    #                        or not a node comes of them
    Limits = Data.define(:max_text_bytes, :max_expanded_bytes, :max_element_depth, :max_canonical_bytes) do
      def initialize(max_text_bytes: Reader::MAX_BYTES, max_expanded_bytes: Reader::MAX_BYTES,
                     max_element_depth: Reader::MAX_DEPTH, max_canonical_bytes: Reader::MAX_BYTES)
        [max_text_bytes, max_expanded_bytes, max_element_depth, max_canonical_bytes].each do |n|
          raise ArgumentError, "a bound is a positive Integer, got #{n.inspect}" unless n.is_a?(Integer) && n.positive?
        end
        if max_canonical_bytes > Reader::MAX_BYTES
          raise ArgumentError, "max_canonical_bytes cannot be above #{Reader::MAX_BYTES}, the bytes the reader of " \
                               "canonical text accepts"
        end

        super
      end
    end
    DEFAULT_LIMITS = Limits.new

    QUOTE_LENGTH = 80
    CORE_SYNTAX_TERMS = %w[RDF ID about parseType resource nodeID datatype].freeze
    OLD_TERMS = %w[aboutEach aboutEachPrefix bagID].freeze
    PREDEFINED = { "lt" => "<", "gt" => ">", "amp" => "&", "quot" => '"', "apos" => "'" }.freeze
    NCNAME = Datatypes::PATTERNS.fetch(:ncname)
    # A name as XML 1.0 has it (fifth edition, productions 4 to 5), and the names REXML's tokenizer reads
    # (parsers/baseparser.rb): the name of an element or an attribute by Unicode's letters and digits with "_",
    # "-" and ".", every other name in ASCII. Either is fewer than XML allows.
    NAME = Datatypes::PATTERNS.fetch(:name)
    NAME_CHARACTERS = /\G[#{Datatypes::NAME_CHAR}]+/
    PARSER_QNAME = /\A#{REXML::Parsers::BaseParser::QNAME_STR}\z/
    PARSER_NAME = /\A#{REXML::Parsers::BaseParser::NAME}\z/
    # Markup that begins with a name the tokenizer may be the first to meet, up to that name, by where in the
    # document the tokenizer is. Before the document type declaration and the root element: a start tag, a
    # processing instruction and that declaration. In its internal subset: the declarations whose name the
    # tokenizer reads by its pattern. After it, and inside the root element: a start tag and a processing
    # instruction. After the root element: a processing instruction. Never an end tag, whose name is that of
    # a start tag before it, nor an element declaration, where the tokenizer takes any text as the name.
    BEFORE_NAME = {
      prolog: /\G<(?:\?|!DOCTYPE[ \t\n]+)?/,
      subset: /\G<!(?:ATTLIST|ENTITY(?:[ \t\n]+%)?)[ \t\n]+/,
      content: /\G<\??/,
      epilog: /\G<\?/
    }.freeze
    NO_DECLARATIONS = {}.freeze
    LANGUAGE = /\A[A-Za-z]{1,8}(?:-[A-Za-z0-9]{1,8})*\z/
    NOT_XML_CHAR = /[^\u0009\u000A\u000D\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/
    WHITE_SPACE = /\A[\u0020\u0009\u000D\u000A]*\z/
    CHARACTER_REFERENCE = /&#(?:([0-9]+)|x([0-9A-Fa-f]+));/
    ONE_CHARACTER_REFERENCE = /\A#{CHARACTER_REFERENCE}\z/
    REFERENCE = /&(?:#([0-9]+)|#x([0-9A-Fa-f]+)|([^;&\s<#]+));|&/
    # A name XML reserves: its prefix begins with "xml", or it has no prefix and begins with it, in any case
    # (the Recommendation, section 6 and 6.1.2). Either way the name as written begins with it.
    RESERVED_NAME = /\Axml/i

    def self.read(text, source: "(rdfxml)", base: nil, limits: DEFAULT_LIMITS)
      Run.new(text, source, base, limits).read
    end

    # One reading of one document.
    class Run
      # An open element. ns: the namespace declarations it wrote itself, prefix => namespace name.
      Frame = Struct.new(:kind, :iri, :subject, :base, :lang, :ns, :span, :text, :child, :items, :attrs, :held)

      def initialize(text, source, base, limits)
        @source = source
        @limits = limits
        @base = base && IRI.without_fragment(base.to_s)
        @text = text.to_s
        @nodes = []
        @entities = {}
        @ids = {}
        @blank = 0
        @delta = 0
        @expanded = 0
        @grown = 0
        @canonical = 0
        @held = 0
        @resolved = 0
        @declared = {}
      end

      # REXML's Source drops what it has parsed once that passes 100,000 bytes, and its position starts again
      # from zero. This one keeps the text, so a position is an offset into it from the first byte to the last.
      # It keeps the text as it is, too: the bytes are UTF-8, and an XML declaration that names another encoding
      # is refused by the reader, never followed by the tokenizer.
      class WholeSource < REXML::Source
        def initialize(text)
          super(text, "UTF-8")
          @whole = true
        end

        def drop_parsed_content; end

        def encoding=(name)
          @whole ? false : super
        end
      end

      def read
        prepare
        parser = tokenizer
        stack = []
        seen_root = false
        doctype = nil # nil before a document type declaration, true inside it, false after it
        offset = 0
        loop do
          event = pull(parser, offset, place(doctype, seen_root, stack))
          span = case event[0]
                 when :start_element then element_span(event[1], offset, parser.position)
                 when :text then span_at(offset)
                 else token_span(offset)
                 end
          read_so_far(offset, span)
          offset = parser.position
          case event[0]
          when :end_document then break
          when :xmldecl then xml_declaration(event, span)
          when :start_doctype
            refuse(:doctype, span) if event[2] || event[3] || event[4]
            doctype = true
          when :entitydecl then entity_declaration(event, span)
          when :elementdecl, :attlistdecl, :notationdecl, :externalentity then refuse(:doctype, span)
          when :end_doctype then doctype = false
          when :comment, :processing_instruction then nil
          when :start_element
            if stack.empty?
              fault("content after the root element", span) if seen_root
              seen_root = true
            end
            if stack.size >= @limits.max_element_depth
              bound(:max_element_depth, "elements nest deeper than #{@limits.max_element_depth}", span)
            end
            stack << start_element(event[1], event[2], stack.last, span)
          when :end_element then end_element(stack.pop, stack.last)
          when :text then character_data(expand(event[1], span, attribute: false), stack.last, span)
          when :cdata then character_data(event[1], stack.last, span)
          else fault("the XML parser gave what this reader does not read", span)
          end
        end
        fault("no root element", span_at(0)) unless seen_root
        fault("the document ends inside an element", span_at(offset)) unless stack.empty?
        read_so_far(@text.bytesize, span_at(offset))
        @nodes.freeze
      end

      private

      # --- the text as a whole ------------------------------------------------

      def prepare
        start = Span.new(source: @source, line: 1, column: 1)
        arrived = @text.bytesize
        bound(:max_text_bytes, "the text holds more than #{@limits.max_text_bytes} bytes", start) if arrived > @limits.max_text_bytes
        # The bytes are read as UTF-8, whatever encoding the String says it has.
        text = @text.dup.force_encoding(Encoding::UTF_8)
        refuse(:not_utf8, not_utf8_at(text)) unless text.valid_encoding?

        # XML 1.0 §2.11: a line end is read as one line feed. Positions are positions in the text so read: a line
        # and a column that counts bytes, as the DSL reader's does. A byte order mark is passed over and still
        # counts in the columns of the first line. A line ends at a line feed, whatever the process has in $/.
        @mark = text.start_with?("\uFEFF") ? "\uFEFF".bytesize : 0
        @text = text.gsub(/\r\n?/, "\n").delete_prefix("\uFEFF")
        @delta = arrived - @text.bytesize
        @line_starts = [0]
        offset = 0
        @text.each_line("\n") do |line|
          offset += line.bytesize
          @line_starts << offset if line.end_with?("\n")
        end
        bad = @text.index(NOT_XML_CHAR)
        fault("a character XML does not allow", span_at(@text[0, bad].bytesize)) if bad
      end

      # Where the first byte that is not UTF-8 stands. What is before it is UTF-8, and its lines are counted as
      # those of a whole text are. None of them is kept: a text can have as many as it has bytes.
      def not_utf8_at(text)
        read = 0
        text.each_line("\n") { |line| line.valid_encoding? ? read += line.bytesize : break }
        text.byteslice(read..).each_char { |char| char.valid_encoding? ? read += char.bytesize : break }
        before = text.byteslice(0, read)
        line_end = [before.byterindex("\n"), before.byterindex("\r")].compact.max || -1
        Span.new(source: @source, line: before.gsub(/\r\n?/, "\n").count("\n") + 1, column: read - line_end)
      end

      def span_at(byte_offset)
        line = @line_starts.bsearch_index { |s| s > byte_offset } || @line_starts.size
        Span.new(source: @source, line: line, column: byte_offset - @line_starts[line - 1] + 1 + (line == 1 ? @mark : 0))
      end

      # Where a declaration, a tag or what the tokenizer stopped at begins: the tokenizer passes over the white
      # space before it.
      def token_span(offset) = span_at(@text.byteindex(/[^ \t\n]/, offset) || @text.bytesize)

      # Where an element's start tag begins: the first "<" of what the tokenizer consumed for it. A node's span
      # is where it was read, so a position that does not show the tag is a failure here, never a guess.
      def element_span(qname, from, to)
        at = @text.byteslice(from...to).to_s.b.index("<")
        start = at && from + at
        unless start && @text.byteslice(start + 1, qname.bytesize) == qname
          fault("the XML parser gave no position for the element #{quote(qname)}", span_at(from))
        end
        span_at(start)
      end

      def tokenizer
        REXML::Parsers::BaseParser.new(WholeSource.new(@text))
      rescue StandardError => e
        parser_failure(e, 0, :prolog)
      end

      def pull(parser, offset, place)
        parser.pull
      rescue StandardError => e
        parser_failure(e, offset, place)
      end

      # Where in the document the tokenizer is, as BEFORE_NAME names it.
      def place(doctype, seen_root, stack)
        if doctype then :subset
        elsif !seen_root then doctype.nil? ? :prolog : :content
        else stack.empty? ? :epilog : :content
        end
      end

      # A failure of the XML parser is a refusal. Where the markup it stopped at holds a name that XML allows
      # and the parser does not read, the document is outside what this reader carries and is refused by name,
      # where that name stands. A failure of any other kind is a fault of the document. What the parser says
      # may hold text of the document, so it is shown as a quotation. The sentence is taken as Exception keeps
      # it: REXML's own to_s adds the text that follows and, to name a line, splits the whole text.
      def parser_failure(error, offset, place)
        at = unread_name(offset, place)
        refuse(:name, span_at(at)) if at
        said = Exception.instance_method(:to_s).bind_call(error)
        fault("not well-formed XML, as the XML parser reads it: #{quote(said)}", token_span(offset))
      end

      # Where the first name the tokenizer does not read stands in the markup it stopped at, as a byte offset;
      # nil when that markup holds none, or is none that may begin at this place. The markup is followed as the
      # tokenizer follows it: the name of the start tag, of the processing instruction or of the declaration,
      # then, in a start tag, the name of each attribute, past its value.
      def unread_name(offset, place)
        at = @text.byteindex(/[^ \t\n]/, offset) or return
        @text.byteindex(BEFORE_NAME.fetch(place), at) or return
        opened = Regexp.last_match[0]
        at += opened.bytesize
        attribute = false
        loop do
          @text.byteindex(NAME_CHARACTERS, at) or return
          name = Regexp.last_match[0]
          return at if unread?(name, opened == "<")
          # Only a start tag holds more names, and only past a name that was read.
          return unless opened == "<" && name.match?(PARSER_QNAME)

          at += name.bytesize
          if attribute
            @text.byteindex(/\G[ \t\n]*=[ \t\n]*(["'])/, at) or return
            from = at + Regexp.last_match[0].bytesize
            at = @text.byteindex(Regexp.last_match[1], from) or return
            # A "<" in a value is a fault that comes before any name after it, and the tokenizer lets it pass.
            return if @text.byteslice(from...at).include?("<")

            at += 1
          end
          attribute = true
          at = @text.byteindex(/[^ \t\n]/, at) or return
        end
      end

      # A name the tokenizer does not read: XML allows it where it stands, and the tokenizer's pattern for that
      # place does not take it whole. In a start tag XML allows the name of the element or of an attribute as
      # Namespaces in XML 1.0 has it (productions 7 to 11): one colon at most, with a name on each side of it.
      def unread?(name, tag)
        if tag
          parts = name.split(":", -1)
          parts.size <= 2 && parts.all? { |part| part.match?(NCNAME) } && !name.match?(PARSER_QNAME)
        else
          name.match?(NAME) && !name.match?(PARSER_NAME)
        end
      end

      # A refusal is raised without a cause, also where an error of the XML parser is being handled.
      def refuse(key, span)
        raise Refusal.new("not carried by this reader: #{NOT_CARRIED.fetch(key)}", span, ground: :outside, not_carried: key),
              cause: nil
      end

      def fault(message, span) = raise(Refusal.new(message, span, ground: :fault), cause: nil)
      def bound(name, message, span) = raise(Refusal.new(message, span, ground: :bound, bound: name), cause: nil)
      def no_base(message, span) = raise(Refusal.new(message, span, ground: :base), cause: nil)

      # What a message shows of the document: its first QUOTE_LENGTH characters, in quotes, escaped as
      # String#dump escapes, which does not depend on the locale of the process.
      def quote(text)
        text = text.to_s
        text.length > QUOTE_LENGTH ? "#{text[0, QUOTE_LENGTH].dump}..." : text.dump
      end

      # The bound on the text with its entity references replaced. @delta is what replacing has added to the
      # text so far, or taken when it is negative; it starts at the bytes that reading line ends as line feeds
      # took, so that sizes are of the text as it arrived. With the bytes read so far it gives the size of the
      # part read, replaced, and that only grows as reading goes on. So a text is refused exactly when its size
      # with every entity reference replaced passes the bound, and as soon as the part read does.
      def read_so_far(bytes, span)
        @expanded = bytes + @delta
        @grown = 0
        too_long(span) if @expanded > @limits.max_expanded_bytes
      end

      # Within what the tokenizer gave at once, the part read is at least what stood before it and the
      # replacements made in it.
      def replaced(reference, value, span)
        @delta += value.bytesize - reference.bytesize
        @grown += value.bytesize
        too_long(span) if @expanded + @grown > @limits.max_expanded_bytes
      end

      def too_long(span)
        bound(:max_expanded_bytes,
              "the text with its entity references replaced holds more than #{@limits.max_expanded_bytes} bytes", span)
      end

      # The bound on what the reader gives: the bytes of the canonical text of the nodes made, one node to a
      # line, as the library writes a set. The name of an open property element and a member of a list wait for an
      # end tag to become part of a node, and count from the moment they wait (hold). The text of an open property
      # element counts from its end tag on; until then the bounds on the text as it arrived and as it is expanded
      # hold it. A text is refused exactly when what it gives passes the bound.
      def tally(bytes, span)
        @canonical += bytes
        return unless @canonical + @held > @limits.max_canonical_bytes

        bound(:max_canonical_bytes,
              "the canonical text of the nodes read holds more than #{@limits.max_canonical_bytes} bytes", span)
      end

      # The frame of a property element holds what waits for its end tag, where release counts it no more: there
      # it is counted in the nodes that hold it.
      def hold(frame, bytes, span)
        frame.held += bytes
        @held += bytes
        tally(0, span)
      end

      def release(frame) = @held -= frame.held

      # --- the XML declaration, entities and references ----------------------

      # [:xmldecl, version, encoding, standalone]. The text is read as XML 1.0 in UTF-8.
      def xml_declaration(event, span)
        refuse(:xml_version, span) unless event[1] == "1.0"
        refuse(:encoding, span) unless event[2].nil? || event[2].casecmp?("UTF-8")
      end

      # [:entitydecl, name, value] declares an internal general entity. So does that with two members more,
      # which the tokenizer gives for a value in single quotes that holds a reference to an entity: they are
      # what its pattern kept of the value. Every other shape (SYSTEM, PUBLIC, NDATA, a parameter entity) points
      # outside the document or changes how the declarations are read.
      # XML 1.0 §4.5: the replacement text is the value with its character references already replaced. One
      # that holds "<" or "&" would bring markup or another reference, and is outside the declared set: so
      # replacing a reference never yields an element or a further reference.
      # §4.6: a document may declare the five predefined entities, each as what it is. For gt, apos and quot
      # the replacement text is the character itself or a character reference to it, for lt and amp a
      # character reference to theirs. A declaration that gives one of the five another replacement text is a
      # fault of the document.
      def entity_declaration(event, span)
        name, value = event[1], event[2]
        internal = name.is_a?(String) && value.is_a?(String) && (event.size == 3 || (event.size == 5 && value.include?("&")))
        refuse(:doctype, span) unless internal

        replacement = value.gsub(CHARACTER_REFERENCE) { character(Regexp.last_match(1), Regexp.last_match(2), span) }
        if (char = PREDEFINED[name])
          reference = replacement.match(ONE_CHARACTER_REFERENCE)
          same = reference ? character(reference[1], reference[2], span) == char : (replacement == char && !char.match?(/[<&]/))
          fault("the predefined entity #{name} is declared with another replacement text", span) unless same
        end
        refuse(:entity_replacement, span) if replacement.match?(/[<&]/)
        @entities[name] = replacement unless @entities.key?(name) # §4.2: the first declaration binds
      end

      # The references of `raw` replaced (XML 1.0 §4.4). In an attribute value a literal tab or line end, the
      # replacement text of an entity included, counts as a space (§3.3.3).
      def expand(raw, span, attribute:)
        # Two things XML 1.0 forbids (§3.1, §2.4) and the XML parser lets through.
        fault("a \"<\" in an attribute value", span) if attribute && raw.include?("<")
        fault("the mark \"]]>\" in text", span) if !attribute && raw.include?("]]>")
        raw = raw.tr("\t\n", "  ") if attribute
        return raw unless raw.include?("&")

        raw.gsub(REFERENCE) do |reference|
          dec, hex, name = Regexp.last_match(1), Regexp.last_match(2), Regexp.last_match(3)
          if dec || hex then character(dec, hex, span)
          elsif name.nil? then fault("an ampersand that starts no reference", span)
          else
            value = PREDEFINED[name] || @entities[name] or fault("a reference to the undeclared entity #{quote(name)}", span)
            replaced(reference, value, span)
            attribute ? value.tr("\t\n\r", "   ") : value
          end
        end
      end

      def character(dec, hex, span)
        code = dec ? dec.to_i : hex.to_i(16)
        char = code <= 0x10FFFF && !(0xD800..0xDFFF).cover?(code) ? [code].pack("U") : nil
        fault("a character reference to a character XML does not allow", span) if char.nil? || char.match?(NOT_XML_CHAR)
        char
      end

      # --- elements -----------------------------------------------------------

      def start_element(qname, raw_attrs, parent, span)
        refuse(:reserved_element, span) if qname.match?(RESERVED_NAME)
        attrs = raw_attrs.transform_values { |v| expand(v, span, attribute: true) }
        ns = declarations(attrs, span)
        ns.each { |prefix, uri| (@declared[prefix] ||= []) << uri }
        iri = element_iri(qname, span)
        base = parent ? parent.base : @base
        lang = parent&.lang
        named = {}
        attrs.each do |name, value|
          next if name == "xmlns" || name.start_with?("xmlns:")

          # Attributes whose names XML reserves have no mapping (6.1.2); xml:base and xml:lang act before they go.
          if name.match?(RESERVED_NAME)
            base = IRI.without_fragment(resolve(base, value, span, "xml:base")) if name == "xml:base"
            lang = language(value, span) if name == "xml:lang"
            next
          end
          prefix, local = name.include?(":") ? name.split(":", 2) : [nil, name]
          if prefix.nil?
            named[[nil, local]] = value
          else
            uri = namespace(prefix) or fault("the prefix #{quote(prefix)} is not declared", span)
            fault("the attribute #{quote("#{uri}#{local}")} is written twice", span) if named.key?([uri, local])
            named[[uri, local]] = value
          end
        end
        frame = Frame.new(nil, iri, nil, base, lang, ns, span, +"", nil, nil, named, 0)
        if parent.nil? then root(frame)
        elsif parent.kind == :node then property_element(frame, parent)
        else node_element(frame, parent)
        end
        frame
      end

      # The namespace declarations an element writes: prefix => namespace name, "" for the default namespace.
      def declarations(attrs, span)
        ns = nil
        attrs.each do |name, value|
          prefix = if name == "xmlns" then ""
                   elsif name.start_with?("xmlns:") then name.delete_prefix("xmlns:")
                   else next
                   end
          fault("the prefix #{prefix} is reserved", span) if prefix == "xmlns" || (prefix == "xml" && value != XML)
          fault("the prefix #{quote(prefix)} cannot be undeclared", span) if value.empty? && !prefix.empty?
          if value.start_with?(RDF) && value != RDF
            fault("a namespace name that extends the RDF namespace: #{quote(value)}", span)
          end
          (ns ||= {})[prefix] = value
        end
        ns || NO_DECLARATIONS
      end

      # The namespace name a prefix stands for where the reader is: its nearest declaration among the open
      # elements. An element keeps the declarations it wrote and no more, and @declared has, for a prefix, the
      # namespace names the open elements gave it, the innermost last. So what is held of declarations grows
      # with what the text declares and not with the nesting, and a lookup is one step however deep it is made.
      def namespace(prefix) = @declared[prefix]&.last

      # The declarations of an element hold until its end tag.
      def undeclare(frame)
        frame.ns.each_key do |prefix|
          names = @declared[prefix]
          names.pop
          @declared.delete(prefix) if names.empty?
        end
      end

      def element_iri(qname, span)
        prefix, local = qname.include?(":") ? qname.split(":", 2) : ["", qname]
        uri = namespace(prefix)
        fault("the prefix #{quote(prefix)} is not declared", span) if uri.nil? && !prefix.empty?
        fault("the element #{quote(qname)} has no namespace", span) if uri.nil? || uri.empty?
        "#{uri}#{local}"
      end

      def rdf_name(iri) = iri.start_with?(RDF) ? iri.delete_prefix(RDF) : nil

      # 7.2.9: rdf:RDF takes no attributes. One without a prefix is outside the declared set wherever it stands.
      def root(frame)
        refuse(:other_root, frame.span) unless frame.iri == "#{RDF}RDF"
        fault("rdf:RDF takes no attributes", frame.span) if frame.attrs.each_key.any?(&:first)
        refuse(:unqualified_attribute, frame.span) unless frame.attrs.empty?
        frame.kind = :rdf
      end

      # 7.2.11. The subject comes from rdf:about, rdf:ID or rdf:nodeID, or is a blank node of its own.
      def node_element(frame, parent)
        if parent.kind == :property
          fault("a property element holds one node element", frame.span) if parent.child
          fault("text beside a node element", frame.span) unless parent.text.match?(WHITE_SPACE)
          if object_attribute(parent)
            fault("a property element that holds a node element takes no #{object_attribute(parent)}", parent.span)
          end
        end
        name = rdf_name(frame.iri)
        if name && (CORE_SYNTAX_TERMS.include?(name) || name == "li" || OLD_TERMS.include?(name))
          fault("rdf:#{name} cannot name a node element", frame.span)
        end
        frame.kind = :node
        only_attributes(frame, %w[about ID nodeID], "a node element")
        frame.subject = subject_of(frame)
        emit(frame.subject, iri_node("#{RDF}type"), iri_node(frame.iri), frame.span) unless frame.iri == "#{RDF}Description"
        case parent.kind
        when :property then parent.child = frame.subject
        when :collection then member(parent, frame)
        end
      end

      def subject_of(frame)
        given = %w[about ID nodeID].select { |n| frame.attrs.key?([RDF, n]) }
        fault("a node element takes one of rdf:about, rdf:ID and rdf:nodeID", frame.span) if given.size > 1
        value = frame.attrs[[RDF, given.first]]
        case given.first
        when "about" then iri_node(resolve(frame.base, value, frame.span, "rdf:about"))
        when "ID" then iri_node(id_iri(frame, value))
        when "nodeID" then blank_node(nc_name(value, frame.span, "rdf:nodeID"))
        else fresh_blank
        end
      end

      # 7.2.14. Which kind of property element this is shows only at its end tag; its attributes are checked now.
      def property_element(frame, parent)
        name = rdf_name(frame.iri)
        refuse(:li, frame.span) if name == "li"
        if name && (CORE_SYNTAX_TERMS.include?(name) || name == "Description" || OLD_TERMS.include?(name))
          fault("rdf:#{name} cannot name a property element", frame.span)
        end
        frame.subject = parent.subject
        if frame.attrs.key?([RDF, "parseType"])
          only_attributes(frame, %w[parseType ID], "a property element with rdf:parseType", &method(:beyond_on_property))
          frame.kind = :collection
          frame.items = []
        else
          only_attributes(frame, %w[resource nodeID datatype ID], "a property element", &method(:beyond_on_property))
          if object_attributes(frame).size > 1
            fault("a property element takes one of rdf:resource, rdf:nodeID and rdf:datatype", frame.span)
          end
          frame.kind = :property
        end
        hold(frame, frame.iri.bytesize, frame.span)
      end

      # What the Recommendation allows on a property element and this reader does not carry there, by its key in
      # NOT_CARRIED: rdf:ID, and rdf:parseType with another value than "Collection". nil for what is carried.
      def beyond_on_property(name, value)
        return :reification if name == "ID"
        return if name != "parseType" || value == "Collection"

        { "Resource" => :parse_type_resource, "Literal" => :parse_type_literal }.fetch(value, :parse_type_other)
      end

      # The attributes left on an element once the xmlns ones and those XML reserves are gone: the RDF
      # attributes its production allows, and nothing else. A name the Recommendation forbids here (7.2.7) is a
      # fault of the document; an attribute it allows and this reader does not carry, and any attribute without
      # a prefix, is refused by name, the first of them in the order written. The block says of an attribute the
      # production allows what this reader does not carry of it.
      def only_attributes(frame, allowed, where)
        not_carried = nil
        frame.attrs.each do |(uri, local), value|
          if uri.nil? then not_carried ||= :unqualified_attribute
          elsif uri == RDF && allowed.include?(local) then not_carried ||= block_given? ? yield(local, value) : nil
          elsif uri == RDF && (CORE_SYNTAX_TERMS.include?(local) || %w[Description li].include?(local) || OLD_TERMS.include?(local))
            fault("rdf:#{local} is not allowed on #{where}", frame.span)
          elsif frame.attrs.key?([RDF, "parseType"])
            fault("a property attribute beside rdf:parseType", frame.span)
          else
            not_carried ||= :property_attribute
          end
        end
        refuse(not_carried, frame.span) if not_carried
      end

      def object_attributes(frame) = %w[resource nodeID datatype].select { |n| frame.attrs.key?([RDF, n]) }
      def object_attribute(frame) = object_attributes(frame).first&.then { |n| "rdf:#{n}" }

      def character_data(text, frame, span)
        if frame.nil? || frame.kind != :property
          fault("text where an element is expected", span) unless text.match?(WHITE_SPACE)
          return
        end
        fault("text beside a node element", span) if frame.child && !text.match?(WHITE_SPACE)
        frame.text << text
      end

      def end_element(frame, parent)
        case frame.kind
        when :property then end_property(frame, parent)
        when :collection then end_collection(frame, parent)
        end
        undeclare(frame)
      end

      # 7.2.15, 7.2.16, 7.2.21.
      def end_property(frame, parent)
        release(frame)
        a = frame.attrs
        object =
          if frame.child then frame.child
          elsif !frame.text.empty?
            if a.key?([RDF, "resource"]) || a.key?([RDF, "nodeID"])
              fault("a property element with #{object_attribute(frame)} holds no text", frame.span)
            end
            literal(frame.text, a[[RDF, "datatype"]], frame)
          elsif a.key?([RDF, "resource"]) then iri_node(resolve(frame.base, a[[RDF, "resource"]], frame.span, "rdf:resource"))
          elsif a.key?([RDF, "nodeID"]) then blank_node(nc_name(a[[RDF, "nodeID"]], frame.span, "rdf:nodeID"))
          elsif a.key?([RDF, "datatype"]) then refuse(:empty_datatype, frame.span)
          else literal("", nil, frame)
          end
        emit(parent.subject, iri_node(frame.iri), object, frame.span)
      end

      # A member of a list waits for the list's end, where its rdf:first triple is made.
      def member(list, frame)
        list.items << frame.subject
        hold(list, Canonical.text(frame.subject).bytesize, frame.span)
      end

      # 7.2.19: one list cell for each member, in document order.
      def end_collection(frame, parent)
        release(frame)
        cells = frame.items.map { fresh_blank }
        emit(parent.subject, iri_node(frame.iri), cells.first || iri_node(V::NIL), frame.span)
        cells.each_with_index do |cell, i|
          emit(cell, iri_node(V::FIRST), frame.items[i], frame.span)
          emit(cell, iri_node(V::REST), cells[i + 1] || iri_node(V::NIL), frame.span)
        end
      end

      # --- terms --------------------------------------------------------------

      def emit(subject, predicate, object, span)
        node = Node.new(head: :T, args: [subject, predicate, object], span: span)
        tally(Canonical.text(node).bytesize + 1, span)
        @nodes << node
      end

      def iri_node(iri) = Node.new(head: :IRI, args: [iri])
      def blank_node(id) = Node.new(head: :Blank, args: [id])

      # A colon cannot occur in an rdf:nodeID, so a generated name never meets a written one (5.2). It holds no
      # "#", which is what the kernel puts between the name of a set and a blank node's label.
      def fresh_blank = blank_node("g:#{@blank += 1}")

      def literal(text, datatype, frame)
        if datatype
          dt = resolve(frame.base, datatype, frame.span, "rdf:datatype")
          dt == V::XSD_STRING ? text : Node.new(head: :Literal, args: [text, iri_node(dt)])
        elsif frame.lang then Node.new(head: :Literal, args: [text], kwargs: { lang: frame.lang })
        else text
        end
      end

      def language(value, span)
        return nil if value.empty?

        fault("xml:lang=#{quote(value)} is not a language tag", span) unless value.match?(LANGUAGE)
        value
      end

      def nc_name(value, span, what)
        fault("#{what}=#{quote(value)} is not an XML name without a colon", span) unless value.match?(NCNAME)
        value
      end

      # 5.4: an rdf:ID with its base is written once in a document. What is kept of each is a digest, so a long
      # base does not make every rdf:ID long.
      def id_iri(frame, value)
        nc_name(value, frame.span, "rdf:ID")
        iri = resolve(frame.base, "##{value}", frame.span, "rdf:ID", value)
        key = Digest::SHA256.digest(iri)
        fault("rdf:ID=#{quote(value)} is written twice under one base", frame.span) if @ids.key?(key)
        @ids[key] = true
        iri
      end

      # A reference against the base in scope. An absolute reference stands as written, dot segments and all: 5.3 is
      # of relative ones, and RDF compares IRIs as strings. It costs nothing here.
      # A relative one, and an rdf:ID, needs a base, and with none in scope the document is refused: the reader
      # invents no base. Resolving reads the base whole, whatever the reference is, and makes an IRI no longer
      # than the two and a slash: a base lets a short reference stand for a long IRI, as an entity does. So the
      # bytes of every relative reference resolved and of its base count in a total of their own, before the
      # IRI is made, and that total is held to the bound on what the reader gives, whether or not a node comes
      # of the IRI.
      def resolve(base, reference, span, what, written = reference)
        return reference if IRI.absolute?(reference)

        if base.nil?
          no_base("#{what}=#{quote(written)} needs a base and none is in scope: the document names none and the " \
                  "load names none", span)
        end
        @resolved += base.bytesize + reference.bytesize
        if @resolved > @limits.max_canonical_bytes
          bound(:max_canonical_bytes, "the relative references resolved, each with its base, hold more than " \
                                      "#{@limits.max_canonical_bytes} bytes", span)
        end
        IRI.resolve(base, reference)
      rescue ArgumentError
        no_base("#{what}=#{quote(written)} needs a base, and the one the load names is not an absolute IRI", span)
      end
    end
  end
end
