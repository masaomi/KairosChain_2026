# frozen_string_literal: true

require_relative "terms"

module Rbonto
  # Value spaces: the kernel part of the datatype rules (Table 8). Which
  # datatypes exist, and which value space and facets each has, is data
  # (data/rl_datatypes.rb). This module only maps a literal to its data value
  # and decides membership of a value in a declared datatype.
  #
  # A data value is an Array key whose equality is data-value identity:
  #   [:real, Rational]            xsd:decimal and every integer type (one value space)
  #   [:float, f] / [:double, f]   disjoint from each other and from :real (Structural Spec §4.2)
  #   [:string, String, lang]      lang nil for xsd:string and its subtypes
  #   [:boolean, true|false]
  #   [:hex_binary, bytes] / [:base64_binary, bytes]   disjoint (§4.5)
  #   [:any_uri, String]           disjoint from strings (§4.6)
  #   [:date_time, Rational, tz]   tz in minutes or nil; equal instants with different offsets are distinct values (§4.7)
  #   rdf:XMLLiteral               no value computed (no XML canonicalization): unknown
  # nil = ill-typed (no data value); :unsupported = a datatype outside the table.
  class Datatypes
    Def = Data.define(:iri, :space, :facets)

    SPACES = %i[any real float double string plain_literal boolean hex_binary base64_binary any_uri date_time xml_literal].freeze

    attr_reader :defs

    def initialize(defs)
      @defs = defs.to_h { |d| [d.iri, d] }.freeze
      @cache = {}
    end

    def supported?(iri) = @defs.key?(iri)
    def iris = @defs.keys

    # The data value of a literal, or nil (ill-typed), or :unsupported.
    def value(lit)
      @cache.fetch(lit) { @cache[lit] = compute_value(lit) }
    end

    def known_value?(lit)
      v = value(lit)
      !v.nil? && v != :unsupported
    end

    # true / false, or nil when it cannot be decided (unsupported datatype).
    def in_value_space?(lit, dt_iri)
      dt = @defs[dt_iri] or return nil
      v = value(lit)
      return nil if v == :unsupported
      return false if v.nil?

      member?(v, dt)
    end

    # true / false, or nil when either value is unknown.
    def same_value?(a, b)
      va = value(a)
      vb = value(b)
      return nil if va.nil? || vb.nil? || va == :unsupported || vb == :unsupported

      va == vb
    end

    private

    def member?(v, dt)
      f = dt.facets
      case dt.space
      when :any then true
      when :real
        return false unless v[0] == :real

        x = v[1]
        return false if f[:integer] && x.denominator != 1
        return false if f.key?(:min) && x < f[:min]
        return false if f.key?(:max) && x > f[:max]

        true
      when :string then v[0] == :string && v[2].nil? && pattern_ok?(v[1], f[:pattern])
      when :plain_literal then v[0] == :string
      when :date_time then v[0] == :date_time && (f[:timezone] != :required || !v[2].nil?)
      else v[0] == dt.space
      end
    end

    NAME_START = "A-Z_a-z:\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02FF\u0370-\u037D\u037F-\u1FFF\u200C-\u200D" \
                 "\u2070-\u218F\u2C00-\u2FEF\u3001-\uD7FF\uF900-\uFDCF\uFDF0-\uFFFD\u{10000}-\u{EFFFF}"
    NAME_CHAR = "#{NAME_START}\\-.0-9\u00B7\u0300-\u036F\u203F-\u2040".freeze
    PATTERNS = {
      normalized: /\A[^\t\n\r]*\z/,
      token: /\A(?:[^\s](?:[^\t\n\r ]| (?=[^\t\n\r ]))*)?\z/,
      language: /\A[a-zA-Z]{1,8}(?:-[a-zA-Z0-9]{1,8})*\z/,
      name: /\A[#{NAME_START}][#{NAME_CHAR}]*\z/o,
      ncname: /\A[#{NAME_START.delete(':')}][#{NAME_CHAR.delete(':')}]*\z/o,
      nmtoken: /\A[#{NAME_CHAR}]+\z/o
    }.freeze

    def pattern_ok?(s, pattern)
      return true if pattern.nil?

      rx = PATTERNS.fetch(pattern)
      ok = rx.match?(s)
      ok &&= PATTERNS[:token].match?(s) if %i[language name ncname nmtoken].include?(pattern)
      ok
    end

    def compute_value(lit)
      return [:string, lit.lexical, lit.lang] if lit.lang

      dt = @defs[lit.datatype]
      return :unsupported unless dt

      lex = lit.lexical
      case dt.space
      when :real then real_value(collapse(lex), dt)
      when :float, :double then float_value(collapse(lex), dt.space)
      when :string then string_value(lex, dt)
      when :plain_literal then plain_literal_value(lex)
      when :boolean then { "true" => true, "1" => true, "false" => false, "0" => false }.key?(collapse(lex)) ? [:boolean, %w[true 1].include?(collapse(lex))] : nil
      when :hex_binary then collapse(lex).match?(/\A(?:[0-9a-fA-F]{2})*\z/) ? [:hex_binary, [collapse(lex)].pack("H*").b] : nil
      when :base64_binary then base64_value(lex)
      when :any_uri then [:any_uri, collapse(lex)]
      when :date_time then date_time_value(collapse(lex), dt)
      when :xml_literal then :unsupported # values not computed: no XML canonicalization
      else :unsupported # rdfs:Literal has no lexical-to-value mapping of its own
      end
    end

    def collapse(s) = s.gsub(/[\t\n\r ]+/, " ").strip

    def real_value(s, dt)
      if dt.facets[:integer]
        return nil unless s.match?(/\A[+-]?\d+\z/)

        v = [:real, Rational(s.to_i)]
      else
        m = s.match(/\A([+-]?)(\d*)(?:\.(\d*))?\z/)
        return nil unless m && !(m[2].empty? && m[3].to_s.empty?)

        int = m[2].empty? ? 0 : m[2].to_i
        frac = m[3].to_s
        x = Rational(int) + (frac.empty? ? 0 : Rational(frac.to_i, 10**frac.length))
        v = [:real, m[1] == "-" ? -x : x]
      end
      member?(v, dt) ? v : nil
    end

    def float_value(s, space)
      x = case s
          when "INF", "+INF" then Float::INFINITY
          when "-INF" then -Float::INFINITY
          when "NaN" then Float::NAN
          else
            return nil unless s.match?(/\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z/)

            Float(s.sub(/\A([+-]?)\./, '\10.').sub(/\.(?=[eE]|\z)/, ".0"))
          end
      x = [x].pack("f").unpack1("f") if space == :float && x.finite?
      return [space, :nan] if x.nan?

      [space, x, x.zero? && (1.0 / x).negative?]
    end

    def string_value(lex, dt)
      s = case dt.facets[:pattern]
          when nil then lex
          when :normalized then lex.tr("\t\n\r", "   ")
          else collapse(lex)
          end
      pattern_ok?(s, dt.facets[:pattern]) ? [:string, s, nil] : nil
    end

    def plain_literal_value(lex)
      i = lex.rindex("@") or return nil
      text = lex[0...i]
      lang = lex[(i + 1)..]
      return [:string, text, nil] if lang.empty?
      return nil unless PATTERNS[:language].match?(lang)

      [:string, text, lang.downcase]
    end

    def base64_value(lex)
      s = lex.gsub(/[\t\n\r ]/, "")
      return nil unless s.match?(%r{\A(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?\z})

      [:base64_binary, s.unpack1("m0").b]
    rescue ArgumentError
      nil
    end

    DATE_TIME = /\A(-?\d{4,})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?(Z|[+-]\d\d:\d\d)?\z/

    def date_time_value(s, dt)
      m = DATE_TIME.match(s) or return nil
      year, month, day, hour, min, sec = m[1].to_i, m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i, m[6].to_i
      frac = m[7] ? Rational(m[7][1..].to_i, 10**(m[7].length - 1)) : 0
      return nil unless (1..12).cover?(month) && day >= 1 && day <= days_in_month(year, month)
      return nil unless (hour <= 23 && min <= 59 && sec <= 59) || (hour == 24 && min.zero? && sec.zero? && frac.zero?)

      tz = nil
      if m[8]
        tz = if m[8] == "Z"
               0
             else
               sign = m[8][0] == "-" ? -1 : 1
               th, tm = m[8][1..].split(":").map(&:to_i)
               return nil if th > 14 || tm > 59 || (th == 14 && tm.positive?)

               sign * (th * 60 + tm)
             end
      end
      return nil if dt.facets[:timezone] == :required && tz.nil?

      local = days_from_civil(year, month, day) * 86_400 + hour * 3600 + min * 60 + sec + frac
      [:date_time, tz ? local - tz * 60 : local, tz]
    end

    def leap?(y) = (y % 4).zero? && (!(y % 100).zero? || (y % 400).zero?)

    def days_in_month(y, m) = [31, leap?(y) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]

    # Days since 1970-01-01 in the proleptic Gregorian calendar.
    def days_from_civil(y, m, d)
      y -= 1 if m <= 2
      era = (y >= 0 ? y : y - 399) / 400
      yoe = y - era * 400
      doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
      doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
      era * 146_097 + doe - 719_468
    end
  end
end
