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
      BLANK = /_:([^\s<>"]*[^\s<>".])/
      STRING = /"((?:[^"\\\n\r]|\\[tbnrf"'\\]|\\u\h{4}|\\U\h{8})*)"/
      LANG = /@([A-Za-z]+(?:-[A-Za-z0-9]+)*)/

      # text -> [[subject, predicate, object], ...] with IRIs as Strings, Rbonto::Blank and Rbonto::Literal.
      def read(text, blank_scope: "nt")
        triples = []
        text.each_line.with_index(1) do |line, no|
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
          return [unescape(m[1]).freeze, m.post_match]
        end
        if kinds.include?(:blank) && (m = text.match(/\A#{BLANK}/o))
          return [Blank.new(id: "#{scope}##{m[1]}"), m.post_match]
        end
        if kinds.include?(:literal) && (m = text.match(/\A#{STRING}/o))
          lexical = unescape(m[1])
          rest = m.post_match
          if (l = rest.match(/\A#{LANG}/o))
            return [Literal.new(lexical: lexical, lang: l[1]), l.post_match]
          end
          if (d = rest.match(/\A\^\^#{IRIREF}/o))
            return [Literal.new(lexical: lexical, datatype: unescape(d[1])), d.post_match]
          end
          return [Literal.new(lexical: lexical), rest]
        end
        raise Error, "line #{no}: cannot read a term at #{text[0, 40].inspect}"
      end

      def unescape(s)
        s.gsub(/\\(?:([tbnrf"'\\])|u(\h{4})|U(\h{8}))/) do
          Regexp.last_match(1) ? ESCAPES.fetch(Regexp.last_match(1)) : [(Regexp.last_match(2) || Regexp.last_match(3)).hex].pack("U")
        end
      end
    end
  end
end
