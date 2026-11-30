# frozen_string_literal: true

require "digest"

module Rbonto
  HEAD_NAME = /\A[A-Z][A-Za-z0-9_]*\z/
  VAR_NAME = /\A[a-z_][A-Za-z0-9_]*\z/
  # Names a bare identifier cannot take: Ruby reads them as keywords.
  KEYWORDS = %w[__ENCODING__ __LINE__ __FILE__ alias and begin break case class def defined? do else elsif end ensure
                false for if in module next nil not or redo rescue retry return self super then true undef unless
                until when while yield].freeze

  # Where a node was read from. `source` is a name the caller supplies; the
  # library never turns it into an absolute path.
  Span = Data.define(:source, :line, :column) do
    def to_s = "#{source}:#{line}:#{column}"
  end

  # A bare identifier in DSL text. Meaningful as a variable inside rules only.
  Var = Data.define(:name) do
    def initialize(name:)
      raise ArgumentError, "bad variable name #{name.inspect}" unless name.to_s.match?(VAR_NAME) && !KEYWORDS.include?(name.to_s)

      super(name: name.to_sym)
    end

    def to_s = name.to_s
  end

  # `Prefix.local` or `Prefix["local"]` in DSL text, before prefix resolution.
  PName = Data.define(:prefix, :local) do
    def initialize(prefix:, local:)
      raise ArgumentError, "bad prefix #{prefix.inspect}" unless prefix.to_s.match?(HEAD_NAME)

      super(prefix: prefix.to_sym, local: local.to_s.dup.freeze)
    end

    def to_s = Canonical.text(self)
  end

  # The one structure: a head, positional arguments, keyword arguments and the
  # span the node was read from. A node is an immutable value all the way down.
  # The head is data: it names a form and never selects a Ruby method.
  Node = Data.define(:head, :args, :kwargs, :span) do
    def initialize(head:, args: [], kwargs: {}, span: nil)
      raise ArgumentError, "bad node head #{head.inspect}" unless head.is_a?(Symbol) && head.to_s.match?(HEAD_NAME)
      raise ArgumentError, "keyword names must be Symbols" unless kwargs.keys.all?(Symbol)

      kwargs = kwargs.to_h.transform_values { |v| Rbonto.deep_freeze(v) }.freeze
      super(head: head, args: Rbonto.deep_freeze(args.to_a), kwargs: kwargs, span: span)
    end

    def [](key) = kwargs[key]

    # The node's content as DSL text (spans excluded); the reader reads it back
    # to an equal node.
    def to_s = Canonical.text(self)

    # SHA-256 of the canonical text: content only, stable across processes and
    # formatting.
    def digest = Canonical.digest(self)

    # Content equality, spans ignored.
    def same_content?(other) = other.is_a?(Node) && Canonical.text(self) == Canonical.text(other)
  end

  # Make a value immutable all the way down, refusing what a node may not hold.
  def self.deep_freeze(value)
    case value
    when Array then value.map { |v| deep_freeze(v) }.freeze
    when String
      raise ArgumentError, "a node may not hold text that is not valid UTF-8" unless utf8?(value)

      value.frozen? ? value : value.dup.freeze
    when Float
      raise ArgumentError, "a node may not hold a non-finite float" unless value.finite?

      value
    when Node, Var, PName, Symbol, Integer, true, false, nil then value
    else raise ArgumentError, "a node may not hold #{value.class}"
    end
  end

  def self.utf8?(text) = text.encoding == Encoding::UTF_8 ? text.valid_encoding? : text.ascii_only?

  # Freeze arrays and hashes all the way down (values of any class).
  def self.freeze_all(value)
    case value
    when Array then value.map { |v| freeze_all(v) }.freeze
    when Hash then value.to_h { |k, v| [k, freeze_all(v)] }.freeze
    else value.freeze
    end
  end

  # One canonical text per node content. Injective: strings are dumped with
  # escapes, a symbol never prints like a string, heads and variable names are
  # restricted to identifiers. Spans are excluded. Keyword order is as written.
  module Canonical
    module_function

    def text(value)
      case value
      when Node
        parts = value.args.map { |a| text(a) } + value.kwargs.map { |k, v| "#{key_text(k)}: #{text(v)}" }
        "#{value.head}(#{parts.join(', ')})"
      when Array then "[#{value.map { |v| text(v) }.join(', ')}]"
      when String then value.dump
      # Symbol#inspect depends on the process locale for non-ASCII names; a
      # dumped name does not.
      when Symbol then value.to_s.match?(/\A[A-Za-z_][A-Za-z0-9_]*[?!=]?\z/) ? ":#{value}" : ":#{value.to_s.dump}"
      when Integer, Float, true, false, nil then value.inspect
      when Var then value.name.to_s
      when PName
        value.local.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/) ? "#{value.prefix}.#{value.local}" : "#{value.prefix}[#{value.local.dump}]"
      else raise ArgumentError, "no canonical text for #{value.class}"
      end
    end

    def key_text(key) = key.to_s.match?(/\A[a-z_][A-Za-z0-9_]*\z/) ? key.to_s : key.to_s.dump

    def digest(value) = Digest::SHA256.hexdigest(text(value).encode("UTF-8"))

    # Digest of a node set: the canonical texts in order, one per line.
    def set_digest(nodes) = Digest::SHA256.hexdigest(nodes.map { |n| text(n) }.join("\n").encode("UTF-8"))
  end
end
