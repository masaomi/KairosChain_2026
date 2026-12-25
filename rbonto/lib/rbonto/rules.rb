# frozen_string_literal: true

require_relative "node"
require_relative "terms"

module Rbonto
  class FormError < StandardError
    attr_reader :span

    def initialize(message, span = nil)
      @span = span
      super(span ? "#{span}: #{message}" : message)
    end
  end

  # An indexed variable of a list rule (W3C's ?c 1 , ..., ?c n): stem and index,
  # the index being :k (every member, conjunctively), :k1 (the next one),
  # 1 or :n1 (first, last+1 of a chain), :i or :j (one member, or one pair i < j,
  # per instance: W3C's "for each 1 ≤ i ≤ n" / "for each 1 ≤ i < j ≤ n").
  IVar = Data.define(:stem, :index) do
    def to_s = "#{stem}_#{index}"

    # The variable an instance of the rule has in its place at one position of
    # the list (Rules::INSTANCE_VAR is the form of its name).
    def at(position) = Var.new(name: :"#{stem}__#{position}")
  end

  # Turns DSL values into terms against a prefix table.
  class Resolver
    attr_reader :prefixes, :source

    # Blank nodes are scoped by `scope`: the set they are loaded into, so two
    # sets never share a blank node by writing the same id.
    def initialize(prefixes: BUILTIN_PREFIXES, source: "(string)", scope: source)
      @prefixes = prefixes.dup
      @source = source
      @scope = scope
    end

    def define_prefix(node)
      name, iri = node.args
      unless node.args.size == 2 && name.is_a?(Symbol) && iri.is_a?(String) && node.kwargs.empty?
        raise FormError.new("Prefix(:Name, \"iri\") expected", node.span)
      end
      if BUILTIN_PREFIXES.key?(name) && BUILTIN_PREFIXES[name] != iri
        raise FormError.new("prefix #{name} is built in and cannot be rebound", node.span)
      end

      @prefixes[name] = iri.dup.freeze
    end

    # A DSL value as a term (IRI String, Literal, Blank) or Var.
    def term(value, span, vars: false)
      case value
      when PName
        base = @prefixes[value.prefix] or raise FormError.new("unknown prefix #{value.prefix}", span)
        "#{base}#{value.local}".freeze
      when Symbol
        base = @prefixes[:""] or raise FormError.new("symbol #{value.inspect} needs Prefix(:\"\", ...)", span)
        "#{base}#{value}".freeze
      when String then Literal.new(lexical: value, datatype: V::XSD_STRING)
      when Integer then Literal.new(lexical: value.to_s, datatype: V::XSD_INTEGER)
      when Float then Literal.new(lexical: value.to_s, datatype: V::XSD_DOUBLE)
      when true, false then Literal.new(lexical: value.to_s, datatype: V::XSD_BOOLEAN)
      when Var
        raise FormError.new("variable #{value.name} outside a rule", span) unless vars

        value
      when Node then term_form(value, vars)
      else raise FormError.new("#{value.inspect} is not a term", span)
      end
    end

    private

    def term_form(node, vars)
      case node.head
      when :IRI
        iri = node.args.first
        raise FormError.new("IRI(\"...\") expected", node.span) unless node.args.size == 1 && iri.is_a?(String)

        iri.dup.freeze
      when :Literal
        lex, dt = node.args
        lang = node[:lang]
        ok = lex.is_a?(String) && node.kwargs.keys - [:lang] == [] &&
             (lang ? node.args.size == 1 && (lang.is_a?(String) || lang.is_a?(Symbol)) : node.args.size == 2)
        raise FormError.new("Literal(\"lexical\", Datatype) or Literal(\"text\", lang: \"tag\") expected", node.span) unless ok

        return Literal.new(lexical: lex, lang: lang.to_s) if lang

        datatype = term(dt, node.span)
        raise FormError.new("a literal's datatype is an IRI", node.span) unless Terms.iri?(datatype)

        Literal.new(lexical: lex, datatype: datatype)
      when :Blank
        id = node.args.first
        raise FormError.new("Blank(:id) expected", node.span) unless node.args.size == 1 && (id.is_a?(Symbol) || id.is_a?(String))

        Blank.new(id: "#{@scope}##{id}")
      else
        raise FormError.new("#{node.head}(...) is not a term", node.span) unless vars

        raise FormError.new("#{node.head}(...) is not a term", node.span)
      end
    end
  end

  # A rule as data, compiled for the engine. `node` is the rule as written.
  #   kind :plain      If(atoms) Then(templates | False())
  #   kind :list       If(pre atoms, List(h, m_k), atoms) Then(...)
  #   kind :generated  Then(templates) with generate: [Each(...), Holds(...)]
  #   kind :axiom      Then(templates) with no premises
  Rule = Data.define(:id, :node, :set, :kind, :table, :for_each, :pre, :list, :body, :head, :inconsistent, :generate) do
    def to_s = "#{id} (#{table})"
  end

  module Rules
    module_function

    RULE_KEYWORDS = %i[table for_each generate note].freeze
    ATOM_HEADS = %i[T List Holds].freeze
    BUILTINS = %i[in_value_space not_in_value_space same_value different_value literal supported_datatype].freeze
    DOMAINS = %i[graph_literals rl_datatypes rl_builtin_annotation_properties].freeze
    INDEXED = /\A([a-z][a-z0-9]*)_(k1|k|i|j|1|n1)\z/
    INSTANCE_VAR = /\A([a-z][a-z0-9]*)__[1-9][0-9]*\z/
    # What looks like an index of W3C's rule texts, u_2 and u_n among them. Beside a List(...), a name that ends so is
    # an INDEXED one, or has the form of INSTANCE_VAR, for which there is a check of its own, or is refused.
    ENDS_LIKE_INDEXED = /_(k1|k|i|j|n1|n|[0-9]+)\z/

    def compile(node, resolver, set:)
      raise FormError.new("Rule(\"id\", If(...), Then(...)) expected", node.span) unless node.head == :Rule

      id = node.args.first
      raise FormError.new("a rule needs an id string first", node.span) unless id.is_a?(String) && !id.empty?

      unknown = node.kwargs.keys - RULE_KEYWORDS
      raise FormError.new("unknown keyword(s) #{unknown.join(', ')} in rule #{id}", node.span) unless unknown.empty?

      parts = node.args.drop(1)
      if_node = parts.find { |p| p.is_a?(Node) && p.head == :If }
      then_node = parts.find { |p| p.is_a?(Node) && p.head == :Then }
      [if_node, then_node].compact.each do |part|
        raise FormError.new("#{part.head}(...) takes no keywords", part.span) unless part.kwargs.empty?
      end
      extra = parts - [if_node, then_node].compact
      raise FormError.new("rule #{id}: only If(...) and Then(...) may follow the id", node.span) unless extra.empty?
      raise FormError.new("rule #{id} has no Then(...)", node.span) unless then_node

      atoms = if_node ? if_node.args : []
      has_list = atoms.any? { |a| a.is_a?(Node) && a.head == :List }
      conv = ->(v, span) { var_or_term(v, span, resolver, has_list) }
      body = atoms.map { |a| atom(a, conv, id) }

      inconsistent = then_node.args.size == 1 && then_node.args.first.is_a?(Node) && then_node.args.first.head == :False
      head = inconsistent ? [] : then_node.args.map { |a| template(a, conv, id) }
      raise FormError.new("rule #{id} concludes nothing", then_node.span) if !inconsistent && head.empty?

      generate = Array(node[:generate]).map { |g| generator(g, conv, id) }
      kind, pre, list, rest = classify(id, body, generate, node.span)
      rule = Rule.new(id: id, node: node, set: set, kind: kind, table: node[:table], for_each: node[:for_each],
                      pre: Rbonto.freeze_all(pre), list: Rbonto.freeze_all(list), body: Rbonto.freeze_all(rest),
                      head: Rbonto.freeze_all(head), inconsistent: inconsistent, generate: Rbonto.freeze_all(generate))
      check_safety(rule)
      check_for_each(rule)
      rule
    end

    def var_or_term(value, span, resolver, has_list)
      if value.is_a?(Var)
        m = INDEXED.match(value.name.to_s)
        if has_list && !m && value.name.to_s.match?(ENDS_LIKE_INDEXED) && !value.name.to_s.match?(INSTANCE_VAR)
          raise FormError.new("#{value.name} ends like an indexed variable; one is a stem of small letters and digits, a letter " \
                              "first, with _1, _i, _j, _k, _k1 or _n1; for any other variable, a name that ends otherwise will do", span)
        end
        return value unless has_list && m

        index = { "k" => :k, "k1" => :k1, "i" => :i, "j" => :j, "1" => 1, "n1" => :n1 }.fetch(m[2])
        IVar.new(stem: m[1].to_sym, index: index)
      else
        resolver.term(value, span, vars: true)
      end
    end

    def atom(node, conv, id)
      raise FormError.new("rule #{id}: #{node.inspect} is not an atom") unless node.is_a?(Node)

      case node.head
      when :T
        raise FormError.new("T(subject, predicate, object) expected", node.span) unless node.args.size == 3 && node.kwargs.empty?

        [:t, *node.args.map { |a| conv.call(a, node.span) }]
      when :List
        h, m = node.args
        unless node.args.size == 2 && node.kwargs.empty? && h.is_a?(Var) && m.is_a?(Var)
          raise FormError.new("List(head, member_k) expected", node.span)
        end

        hv = conv.call(h, node.span)
        mv = conv.call(m, node.span)
        raise FormError.new("List members must be an indexed variable like c_k", node.span) unless mv.is_a?(IVar) && mv.index == :k
        raise FormError.new("List head must be a plain variable", node.span) unless hv.is_a?(Var)

        [:list, hv, mv.stem]
      when :Holds then holds(node, conv)
      else raise FormError.new("rule #{id}: #{node.head}(...) is not an atom (#{ATOM_HEADS.join(', ')})", node.span)
      end
    end

    def holds(node, conv)
      name = node.args.first
      unless name.is_a?(Symbol) && BUILTINS.include?(name) && node.kwargs.empty?
        raise FormError.new("Holds(:builtin, args...) expected", node.span)
      end

      [:holds, name, node.args.drop(1).map { |a| conv.call(a, node.span) }]
    end

    def template(node, conv, id)
      unless node.is_a?(Node) && node.head == :T && node.args.size == 3 && node.kwargs.empty?
        raise FormError.new("rule #{id}: Then(...) holds T(subject, predicate, object) templates or False()",
                            node.respond_to?(:span) ? node.span : nil)
      end

      [:t, *node.args.map { |a| conv.call(a, node.span) }]
    end

    def generator(node, conv, id)
      raise FormError.new("rule #{id}: generate: holds Each(...) and Holds(...)") unless node.is_a?(Node)

      case node.head
      when :Each
        var, domain = node.args
        unless node.args.size == 2 && node.kwargs.empty? && var.is_a?(Var) && DOMAINS.include?(domain)
          raise FormError.new("Each(var, :domain) expected; domains: #{DOMAINS.join(', ')}", node.span)
        end

        [:each, var, domain]
      when :Holds then holds(node, conv)
      else raise FormError.new("rule #{id}: #{node.head}(...) in generate:", node.span)
      end
    end

    def classify(id, body, generate, span)
      lists = body.each_index.select { |i| body[i][0] == :list }
      raise FormError.new("rule #{id}: at most one List(...)", span) if lists.size > 1
      unless generate.empty?
        raise FormError.new("rule #{id}: generate: is for rules without If(...)", span) unless body.empty?

        return [:generated, [], nil, []]
      end
      return [:axiom, [], nil, []] if body.empty?
      return [:plain, [], nil, body] if lists.empty?

      i = lists.first
      pre = body[0...i]
      if pre.any? { |a| a.flatten.any?(IVar) }
        raise FormError.new("rule #{id}: atoms before List(...) may not use indexed variables", span)
      end
      # W3C writes LIST[?x, ...] beside an atom that says which list ?x is. A
      # list no atom names would be every list of the graph at once.
      unless vars_in(pre.select { |a| a[0] == :t }).include?(body[i][1])
        raise FormError.new("rule #{id}: the head of List(...) is bound by no atom before it", span)
      end

      [:list, pre, body[i], body[(i + 1)..]]
    end

    def vars_in(atoms) = atoms.flat_map { |a| a.drop(1).flatten }.select { |x| x.is_a?(Var) || x.is_a?(IVar) }

    # Every variable a rule concludes with, or a built-in reads, must be bound
    # by a triple pattern, a list, or a generator. For a list rule this must
    # hold in every instance, whatever the length n of the list: an index on
    # the member stem stays within the members, and an indexed variable of
    # another stem is bound at every index it is used at. The atoms before
    # List(...) are matched on their own, to find the list: a built-in among
    # them reads only what a triple pattern among them binds. And no variable
    # an instance keeps has the name the instance gives an indexed one.
    def check_safety(rule)
      early = vars_in(rule.pre.select { |a| a[0] == :t })
      unfound = vars_in(rule.pre.select { |a| a[0] == :holds }).uniq - early
      unless unfound.empty?
        raise FormError.new("rule #{rule.id}: #{unfound.map(&:to_s).join(', ')} is read by a built-in before List(...) " \
                            "and bound by no atom before it", rule.node.span)
      end

      bound = early + vars_in(rule.body.select { |a| a[0] == :t })
      bound += rule.generate.select { |g| g[0] == :each }.map { |g| g[1] }
      member = rule.list && rule.list[2]
      past = vars_in(rule.body + rule.head).grep(IVar).select { |v| v.stem == member && %i[k1 n1].include?(v.index) }
      unless past.empty?
        raise FormError.new("rule #{rule.id}: #{past.uniq.map(&:to_s).join(', ')} reads past the last member of the list",
                            rule.node.span)
      end

      # A variable bound before the list is a term in every instance; any other
      # stays a variable there, beside those the instance makes (IVar#at).
      stems = vars_in(rule.body + rule.head).grep(IVar).map(&:stem) - [member]
      taken = (vars_in(rule.body + rule.head).grep(Var).uniq - early).select do |v|
        stem = v.name[INSTANCE_VAR, 1] and stems.include?(stem.to_sym)
      end
      unless taken.empty?
        raise FormError.new("rule #{rule.id}: #{taken.map(&:to_s).join(', ')} is a name the instances of the rule give " \
                            "its indexed variables", rule.node.span)
      end

      ok = lambda do |v|
        next bound.include?(v) unless v.is_a?(IVar)
        next true if v.stem == member

        covers?(bound.grep(IVar).select { |b| b.stem == v.stem }.map(&:index), v.index)
      end
      needed = vars_in(rule.head) + vars_in((rule.body + rule.generate).select { |a| a[0] == :holds })
      missing = needed.uniq.reject { |v| ok.call(v) }
      return if missing.empty?

      raise FormError.new("rule #{rule.id}: #{missing.map(&:to_s).join(', ')} not bound by any premise", rule.node.span)
    end

    # Whether variables of one stem bound at the indexes `have` bind the index
    # `want` in every instance. Over a list of n >= 1 members :k stands for
    # 1..n, :k1 for 2..n+1, :n1 for n+1, and :i < :j for two members chosen per
    # instance.
    def covers?(have, want)
      case want
      when :k then have.include?(:k) || (have.include?(1) && have.include?(:k1))
      when :k1 then have.include?(:k1) || (have.include?(:k) && have.include?(:n1))
      when 1 then have.include?(1) || have.include?(:k)
      when :n1 then have.include?(:n1) || have.include?(:k1)
      when :i then have.include?(:i) || covers?(have, :k)
      when :j then have.include?(:j) || covers?(have, :k) || have.include?(:k1)
      else false
      end
    end

    PAIR_TEXT = "for each 1 ≤ i < j ≤ n"
    SINGLE_TEXT = "for each 1 ≤ i ≤ n"

    # The W3C "for each" text and the indexed variables must say the same thing.
    def check_for_each(rule)
      return unless rule.kind == :list

      idx = vars_in(rule.body + rule.head).select { |v| v.is_a?(IVar) }.map(&:index)
      want = if idx.include?(:j) then PAIR_TEXT
             elsif idx.include?(:i) then SINGLE_TEXT
             end
      return if want.nil? ? rule.for_each.nil? : rule.for_each == want

      raise FormError.new("rule #{rule.id}: indexed variables say #{want.inspect}, for_each says #{rule.for_each.inspect}",
                          rule.node.span)
    end
  end
end
