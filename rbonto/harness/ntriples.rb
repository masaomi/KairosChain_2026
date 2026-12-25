# frozen_string_literal: true

require "digest"
require "rbonto"

module Rbonto
  module Harness
    # A reader of N-Triples (RDF 1.1) for the expected graphs of W3C's test cases. It belongs to the harness, not
    # to the library: its triples go to a comparison, never into a knowledge base. A line it cannot read is an
    # error naming the line.
    module NTriples
      class Error < StandardError; end

      module_function

      ESCAPES = { "t" => "\t", "b" => "\b", "n" => "\n", "r" => "\r", "f" => "\f", '"' => '"', "'" => "'",
                  "\\" => "\\" }.freeze
      IRIREF = /<((?:[^\u0000-\u0020<>"{}|^`\\]|\\u\h{4}|\\U\h{8})*)>/
      # BLANK_NODE_LABEL: letters, digits, "_" and ":", then also ".", "-" and combining marks, with no "." at the end.
      BLANK = /_:([\p{L}\p{Nd}_:](?:[\p{L}\p{Nd}\p{M}_:.\u00B7-]*[\p{L}\p{Nd}\p{M}_:\u00B7-])?)/
      STRING = /"((?:[^"\\\n\r]|\\[tbnrf"'\\]|\\u\h{4}|\\U\h{8})*)"/
      LANG = /@([A-Za-z]+(?:-[A-Za-z0-9]+)*)/

      # text -> [[subject, predicate, object], ...] with IRIs as Strings, Rbonto::Blank and Rbonto::Literal.
      def read(text, blank_scope: "nt")
        triples = []
        text.split(/\r\n|[\r\n]/).each.with_index(1) do |line, no|
          s = line.strip
          next if s.empty? || s.start_with?("#")

          triples << statement(s, no, blank_scope)
        end
        triples
      end

      def statement(line, no, scope)
        rest = line
        subject, rest = term(rest, no, scope, %i[iri blank])
        predicate, rest = term(rest, no, scope, %i[iri])
        object, rest = term(rest, no, scope, %i[iri blank literal])
        raise Error, "line #{no}: expected '.' at #{rest[0, 40].inspect}" unless rest.match?(/\A\s*\.\s*(#.*)?\z/)

        [subject, predicate, object].freeze
      end

      def term(text, no, scope, kinds)
        text = text.lstrip
        if kinds.include?(:iri) && (m = text.match(/\A#{IRIREF}/o))
          return [unescape(m[1], no).freeze, m.post_match]
        end
        if kinds.include?(:blank) && (m = text.match(/\A#{BLANK}/o))
          return [Blank.new(id: "#{scope}##{m[1]}"), m.post_match]
        end
        if kinds.include?(:literal) && (m = text.match(/\A#{STRING}/o))
          lexical = unescape(m[1], no)
          rest = m.post_match
          if (l = rest.match(/\A#{LANG}/o))
            return [text_value(no, lexical, V::LANG_STRING, l[1]), l.post_match]
          end
          if (d = rest.match(/\A\^\^#{IRIREF}/o))
            return [text_value(no, lexical, unescape(d[1], no)), d.post_match]
          end
          return [text_value(no, lexical, V::XSD_STRING), rest]
        end
        raise Error, "line #{no}: cannot read a term at #{text[0, 40].inspect}"
      end

      # A text value in the library's own class, held against the line it was read from. The graph the reader gave
      # is of that class too: one that lost a datatype or a language tag would lose it on both sides of the
      # comparison, and the graphs would look the same.
      def text_value(no, lexical, datatype, lang = nil)
        made = lang ? Literal.new(lexical: lexical, lang: lang) : Literal.new(lexical: lexical, datatype: datatype)
        return made if [made.lexical, made.datatype, made.lang] == [lexical, datatype, lang&.downcase]

        raise Error, "line #{no}: the library's text value does not hold what the line gives"
      end

      def unescape(s, no)
        s.gsub(/\\(?:([tbnrf"'\\])|u(\h{4})|U(\h{8}))/) do
          next ESCAPES.fetch(Regexp.last_match(1)) if Regexp.last_match(1)

          code = (Regexp.last_match(2) || Regexp.last_match(3)).hex
          raise Error, "line #{no}: an escape that names no character" if code > 0x10FFFF || (0xD800..0xDFFF).cover?(code)

          [code].pack("U")
        end
      end
    end
  end
end
