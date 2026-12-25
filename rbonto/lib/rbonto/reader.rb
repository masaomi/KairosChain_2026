# frozen_string_literal: true

require "prism"
require_relative "node"

module Rbonto
  class ReadError < StandardError
    attr_reader :span

    def initialize(message, span)
      @span = span
      super(span ? "#{span}: #{message}" : message)
    end
  end

  # Text -> nodes, by syntax only. Nothing read is ever evaluated, required or
  # resolved: Prism builds a syntax tree, and the reader copies the accepted
  # shapes out of it into immutable nodes.
  #
  # Accepted:
  #   Head(arg, ..., key: value, ...)   a call with a constant-like name and parentheses -> Node
  #   name                              a bare identifier -> Var
  #   Prefix.local / Prefix["local"]    a call on a constant, no arguments -> PName
  #   "text" :sym 12 1.5 true false nil [a, b]
  # Everything else (assignments, definitions, blocks, interpolation, backticks,
  # splats, operators, bare constants, ...) is refused with its span.
  module Reader
    module_function

    # Limits on what one text may make the reader build.
    MAX_BYTES = 8 * 1024 * 1024
    MAX_DEPTH = 64

    def read(text, source: "(string)")
      text = text.to_s
      raise ReadError.new("text exceeds #{MAX_BYTES} bytes", Span.new(source: source, line: 1, column: 1)) if text.bytesize > MAX_BYTES

      # encoding: false reads the bytes as UTF-8, whatever a comment in the text names.
      result = Prism.parse(text, encoding: false)
      unless result.errors.empty?
        err = result.errors.first
        raise ReadError.new("syntax error: #{err.message}", span_of(err.location, source))
      end
      body = result.value.statements&.body || []
      body.map { |n| statement(n, source) }.freeze
    end

    def read_file(path, source: File.basename(path))
      read(File.read(path, encoding: "UTF-8"), source: source)
    end

    def statement(node, source)
      return form(node, source, 0) if form?(node)

      raise ReadError.new("only forms such as Head(...) may stand at top level, not #{describe(node)}",
                          span_of(node.location, source))
    end

    def form?(node)
      node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name.to_s.match?(HEAD_NAME) &&
        !node.opening_loc.nil? && node.block.nil?
    end

    def form(node, source, depth)
      raise ReadError.new("nesting deeper than #{MAX_DEPTH}", span_of(node.location, source)) if depth > MAX_DEPTH

      args = []
      kwargs = {}
      Array(node.arguments&.arguments).each_with_index do |arg, i|
        if arg.is_a?(Prism::KeywordHashNode)
          unless i == node.arguments.arguments.size - 1
            raise ReadError.new("keyword arguments must come last", span_of(arg.location, source))
          end

          arg.elements.each do |assoc|
            unless assoc.is_a?(Prism::AssocNode) && assoc.key.is_a?(Prism::SymbolNode)
              raise ReadError.new("only `name: value` keyword arguments are accepted, not #{describe(assoc)}",
                                  span_of(assoc.location, source))
            end

            key = assoc.key.unescaped.to_sym
            raise ReadError.new("duplicate keyword #{key}", span_of(assoc.location, source)) if kwargs.key?(key)

            kwargs[key] = value(assoc.value, source, depth + 1)
          end
        else
          args << value(arg, source, depth + 1)
        end
      end
      Node.new(head: node.name, args: args, kwargs: kwargs, span: span_of(node.location, source))
    end

    def value(node, source, depth)
      case node
      when Prism::CallNode then call_value(node, source, depth)
      when Prism::StringNode then utf8(node.unescaped, node, source).freeze
      when Prism::SymbolNode then utf8(node.unescaped, node, source).to_sym
      when Prism::IntegerNode then node.value
      when Prism::FloatNode
        raise ReadError.new("a float literal must be finite", span_of(node.location, source)) unless node.value.finite?

        node.value
      when Prism::TrueNode then true
      when Prism::FalseNode then false
      when Prism::NilNode then nil
      when Prism::ArrayNode
        raise ReadError.new("nesting deeper than #{MAX_DEPTH}", span_of(node.location, source)) if depth > MAX_DEPTH

        node.elements.map do |el|
          raise ReadError.new("splats are not accepted", span_of(el.location, source)) if el.is_a?(Prism::SplatNode)

          value(el, source, depth + 1)
        end
      else
        raise ReadError.new("#{describe(node)} is not accepted", span_of(node.location, source))
      end
    end

    # Text must be valid UTF-8; anything else is refused where it was read.
    def utf8(text, node, source)
      s = text.dup.force_encoding(Encoding::UTF_8)
      raise ReadError.new("text that is not valid UTF-8", span_of(node.location, source)) unless s.valid_encoding?

      s
    end

    def call_value(node, source, depth)
      return form(node, source, depth) if form?(node)
      return Var.new(name: node.name) if node.receiver.nil? && node.variable_call?

      if node.receiver.is_a?(Prism::ConstantReadNode) && node.block.nil?
        if node.arguments.nil? && node.opening_loc.nil? && node.name.to_s.match?(/\A[A-Za-z_][A-Za-z0-9_]*[?!]?\z/)
          return PName.new(prefix: node.receiver.name, local: node.name.to_s)
        end

        args = Array(node.arguments&.arguments)
        if node.name == :[] && args.size == 1 && args.first.is_a?(Prism::StringNode)
          return PName.new(prefix: node.receiver.name, local: args.first.unescaped)
        end
      end
      raise ReadError.new("#{describe(node)} is not accepted", span_of(node.location, source))
    rescue ArgumentError => e # a name the node values refuse (Var, PName)
      raise ReadError.new(e.message, span_of(node.location, source))
    end

    def describe(node)
      return "a call to #{node.name}" if node.is_a?(Prism::CallNode)

      kind = node.class.name.split("::").last.sub(/Node\z/, "")
      kind.gsub(/([a-z])([A-Z])/, '\1 \2').downcase
    end

    def span_of(location, source)
      Span.new(source: source, line: location.start_line, column: location.start_column + 1)
    end
  end
end
