# frozen_string_literal: true

require "digest"
require_relative "matcher"
require_relative "reader"
require_relative "rules"

module Rbonto
  # A query answer: the variable binding and the facts it matched, each with
  # its status and origin (:declared or :derived; nil and :meta in a meta
  # graph, which describes rather than asserts).
  Answer = Data.define(:binding, :facts)

  # More answers than a query's limit: the query is refused, never cut short.
  class QueryLimitError < StandardError; end

  # Read-only queries over a graph, written in the rule-body language:
  #   "T(y, RDF.type, c)", "Prefix(:EX, \"http://...#\")\nT(EX.a, p, o)"
  module Queryable
    include Matcher

    def query(text, source: "(query)", limit: 100_000)
      resolver = Resolver.new(source: source)
      atoms = []
      Reader.read(text, source: source).each do |n|
        case n.head
        when :Prefix then resolver.define_prefix(n)
        when :T
          raise FormError.new("T(subject, predicate, object) expected", n.span) unless n.args.size == 3 && n.kwargs.empty?

          atoms << [:t, *n.args.map { |a| resolver.term(a, n.span, vars: true) }]
        when :Holds
          name = n.args.first
          raise FormError.new("unknown built-in #{name.inspect}", n.span) unless Rules::BUILTINS.include?(name)

          atoms << [:holds, name, n.args.drop(1).map { |a| resolver.term(a, n.span, vars: true) }]
        else raise FormError.new("#{n.head}(...) is not a query atom", n.span)
        end
      end
      out = []
      solve(atoms, {}, []) do |b, prem|
        raise QueryLimitError, "more than #{limit} answers; narrow the query or raise its limit" if out.size >= limit

        facts = prem.map { |t| [t, fact_status(t), fact_origin(t)] }
        out << Answer.new(binding: b.transform_keys(&:name).freeze, facts: facts.freeze)
      end
      out
    end
  end

  # The result of reasoning: the closure of the declared facts under one rule
  # set, with derivations, conflicts and what kept it from completing.
  class Closure
    include Queryable

    attr_reader :graph, :conflicts, :incomplete, :diagnostics, :rule_set, :fact_sets, :kernel, :scale, :fired, :budget,
                :spent

    def initialize(result, kb:, rule_set:, fact_sets:, datatypes:, budget:)
      @graph = result.graph
      @dt = datatypes
      @kb = kb
      @scale = kb.scale
      @conflicts = result.conflicts
      @incomplete = result.incomplete
      @diagnostics = result.diagnostics
      @fired = result.fired
      @spent = result.spent
      @rules = kb.set(rule_set).compiled[:rules].to_h { |r| [r.id, r] }
      @rule_set = rule_set
      @fact_sets = fact_sets.freeze
      @budget = budget
      @kernel = Rbonto::VERSION
    end

    def complete? = @incomplete.empty?

    # True only when the closure is complete and holds no conflict. The word
    # claims no more than that: such a closure is not thereby consistent under
    # OWL (design S2-5). A stopped closure is never conflict-free (INV-2).
    def conflict_free? = complete? && @conflicts.empty?

    # Never true: the library does not say that a set is consistent under OWL.
    # false when a conflict was found, nil otherwise. Kept beside conflict_free?
    # so that a caller of the old name is never told more than the library knows.
    def consistent? = @conflicts.empty? ? nil : false

    # :inconsistent when a conflict was found; :conflict_free for a complete
    # closure without one; :unknown when the closure is not complete: it stopped
    # before its fixed point, or it left something out (`incomplete` says what).
    def consistency
      return :inconsistent unless @conflicts.empty?

      complete? ? :conflict_free : :unknown
    end

    def holds?(triple) = @graph.include?(triple)

    # Whether a datatype is in the datatype map this closure reasoned with.
    def supported_datatype?(iri) = @dt.supported?(iri)
    def status(triple) = (r = @graph.rank(triple)) && @scale[r]
    def conflict_status(conflict) = @scale[conflict.rank]
    def fact_status(triple) = status(triple)
    def fact_origin(triple) = @graph.origin(triple)&.kind

    # The witness derivation of a fact, down to declarations, with the rules'
    # tables and their sets' change rules. A fact met a second time is shown
    # once and referred to afterwards.
    def why(triple, seen = {})
      return nil unless @graph.include?(triple)

      seen[triple] = true
      out = { fact: Terms.show_triple(triple), status: status(triple) }
      decl = @graph.declaration(triple)
      out[:declared] = { set: decl.set, at: decl.node.span&.to_s, node: decl.node.to_s } if decl
      origin = @graph.origin(triple)
      out[:derived] = derivation(origin.rule, origin.premises, origin.via, seen) if origin.kind == :derived
      out
    end

    def why_conflict(conflict)
      { conflict: conflict.rule, status: conflict_status(conflict),
        derived: derivation(conflict.rule, conflict.premises, conflict.via, {}) }
    end

    # The closure described as facts: rules, sets, change rules, derived and
    # declared facts, conflicts. Built on request; querying it never changes
    # the closure it describes.
    def meta = @meta ||= MetaView.new(self, @kb, @rules)

    private

    def derivation(rule_id, premises, via, seen)
      rule = @rules.fetch(rule_id)
      set = @kb.set(rule.set)
      { rule: rule.id, table: rule.table, rule_at: rule.node.span&.to_s, rule_set: rule.set,
        rule_set_digest: set.digest, pinned: @kb.pinned?(rule.set), change_rule: set.evolve.to_s, via: via,
        premises: premises.map do |p|
          seen.key?(p) ? { fact: Terms.show_triple(p), status: status(p), shown: :above } : why(p, seen)
        end }
    end
  end

  # The meta graph of a closure: a separate graph, queried with the same atoms.
  class MetaView
    include Queryable

    RB = NS::RB

    attr_reader :graph

    def initialize(closure, kb, rules)
      @dt = Datatypes.new([])
      @graph = Graph.new
      @origin = Graph::Origin.declared(node: nil, set: "meta")
      describe(closure, kb, rules)
      @graph.seal!
    end

    def fact_status(_triple) = nil
    def fact_origin(_triple) = :meta

    def self.fact_iri(triple) = "#{RB}fact/#{Digest::SHA256.hexdigest(Terms.triple_key(triple))[0, 32]}"
    def self.rule_iri(set, id) = "#{RB}rule/#{escape(set)}/#{escape(id)}"
    def self.set_iri(name) = "#{RB}set/#{escape(name)}"

    # Percent-encoding of everything but unreserved characters.
    def self.escape(text) = text.to_s.b.gsub(/[^A-Za-z0-9\-._~]/) { |c| format("%%%02X", c.ord) }

    private

    def put(s, p, o) = @graph.add([s, p, o].freeze, rank: 0, origin: @origin)
    def lit(text) = Literal.new(lexical: text.to_s)

    def describe(closure, kb, rules)
      kb.sets.each_value do |set|
        s = MetaView.set_iri(set.name)
        put(s, V::TYPE, "#{RB}Set")
        put(s, "#{RB}digest", lit(set.digest))
        put(s, "#{RB}changeRule", lit(set.evolve.to_s))
        put(s, "#{RB}denies", "#{RB}op/all") if set.evolve[:deny] == :all
        Array(set.evolve[:deny]).each { |op| put(s, "#{RB}denies", "#{RB}op/#{op}") } unless set.evolve[:deny] == :all
        put(s, "#{RB}allows", "#{RB}op/all") if set.evolve[:allow] == :all
        Array(set.evolve[:allow]).each { |op| put(s, "#{RB}allows", "#{RB}op/#{op}") } unless set.evolve[:allow] == :all
      end
      rules.each_value do |r|
        ri = MetaView.rule_iri(r.set, r.id)
        put(ri, V::TYPE, "#{RB}Rule")
        put(ri, "#{RB}inSet", MetaView.set_iri(r.set))
        put(ri, "#{RB}table", lit(r.table)) if r.table
        put(ri, "#{RB}text", lit(r.node.to_s))
        put(ri, "#{RB}at", lit(r.node.span)) if r.node.span
      end
      closure.graph.each do |t|
        f = MetaView.fact_iri(t)
        put(f, V::TYPE, "#{RB}Fact")
        put(f, "#{RB}subject", t[0])
        put(f, "#{RB}predicate", t[1])
        put(f, "#{RB}object", t[2])
        put(f, "#{RB}status", lit(closure.status(t)))
        decl = closure.graph.declaration(t)
        if decl
          put(f, "#{RB}declaredIn", MetaView.set_iri(decl.set))
          put(f, "#{RB}declaredAt", lit(decl.node.span)) if decl.node.span
        end
        origin = closure.graph.origin(t)
        next unless origin.kind == :derived

        put(f, "#{RB}derivedBy", MetaView.rule_iri(rules.fetch(origin.rule).set, origin.rule))
        put(f, "#{RB}via", lit(origin.via)) if origin.via
        origin.premises.each { |p| put(f, "#{RB}premise", MetaView.fact_iri(p)) }
      end
      closure.conflicts.each_with_index do |c, i|
        ci = "#{RB}conflict/#{i + 1}"
        put(ci, V::TYPE, "#{RB}Conflict")
        put(ci, "#{RB}derivedBy", MetaView.rule_iri(rules.fetch(c.rule).set, c.rule))
        put(ci, "#{RB}status", lit(closure.conflict_status(c)))
        c.premises.each { |p| put(ci, "#{RB}premise", MetaView.fact_iri(p)) }
      end
    end
  end
end
