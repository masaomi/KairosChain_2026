# frozen_string_literal: true

require_relative "terms"

module Rbonto
  # The fact store: generalized triples (any term in any position, as the RL
  # rules need), each with a rank on the status scale (0 = strongest) and an
  # origin. One witness origin is kept per fact: the derivation that gave the
  # fact its current rank. A declaration is never overwritten by a derivation;
  # both are kept.
  class Graph
    # :declared  node, set
    # :derived   rule (id), premises (triples), via (instance key or nil)
    Origin = Data.define(:kind, :rule, :premises, :node, :set, :via) do
      def self.declared(node:, set:) = new(kind: :declared, rule: nil, premises: [].freeze, node: node, set: set, via: nil)

      def self.derived(rule:, premises:, via: nil)
        new(kind: :derived, rule: rule, premises: premises.freeze, node: nil, set: nil, via: via)
      end
    end

    Info = Struct.new(:rank, :origin, :declared, :declared_rank)

    def initialize
      @facts = {}
      @order = []
      @by_p = Hash.new { |h, k| h[k] = [] }
      @by_s = Hash.new { |h, k| h[k] = [] }
      @by_o = Hash.new { |h, k| h[k] = [] }
      @by_ps = Hash.new { |h, k| h[k] = [] }
      @by_po = Hash.new { |h, k| h[k] = [] }
      @literals = {}
    end

    def size = @facts.size
    def include?(triple) = @facts.key?(triple)
    def rank(triple) = @facts[triple]&.rank
    def origin(triple) = @facts[triple]&.origin
    def declaration(triple) = @facts[triple]&.declared
    def each(&) = @order.each(&)
    def triples = @order.dup
    def literals = @literals.keys

    # Add or strengthen a fact. Returns :new, :upgraded or :kept.
    def add(triple, rank:, origin:)
      triple = triple.frozen? ? triple : triple.dup.freeze
      info = @facts[triple]
      declared = origin.kind == :declared
      if info.nil?
        @facts[triple] = Info.new(rank, origin, declared ? origin : nil, declared ? rank : nil)
        index(triple)
        return :new
      end
      # The declaration kept is the strongest one.
      if declared && (info.declared_rank.nil? || rank < info.declared_rank)
        info.declared = origin
        info.declared_rank = rank
      end
      return :kept unless rank < info.rank

      info.rank = rank
      info.origin = origin
      :upgraded
    end

    # The index list that holds every match of a pattern (nil means unbound). It
    # holds only matches unless subject and object are bound without the
    # predicate, or all three are bound; the caller checks each entry.
    def candidates(s, p, o)
      if p
        if s then @by_ps.fetch([p, s], EMPTY)
        elsif o then @by_po.fetch([p, o], EMPTY)
        else @by_p.fetch(p, EMPTY)
        end
      elsif s then @by_s.fetch(s, EMPTY)
      elsif o then @by_o.fetch(o, EMPTY)
      else @order
      end
    end

    # Triples matching a pattern; nil means unbound.
    def match(s, p, o)
      list = candidates(s, p, o)
      return list if (s.nil? || p) && (o.nil? || (p && s.nil?)) && !(p && s && o)

      list.select { |t| (s.nil? || t[0] == s) && (p.nil? || t[1] == p) && (o.nil? || t[2] == o) }
    end

    EMPTY = [].freeze

    # After a closure is computed its graph is a value: indexes, lists and fact
    # records are frozen, so no caller can change them through match.
    def seal!
      [@by_p, @by_s, @by_o, @by_ps, @by_po].each do |h|
        h.each_value(&:freeze)
        h.freeze
      end
      @facts.each_value(&:freeze)
      [@order, @facts, @literals].each(&:freeze)
      freeze
    end

    private

    def index(t)
      s, p, o = t
      @order << t
      @by_p[p] << t
      @by_s[s] << t
      @by_o[o] << t
      @by_ps[[p, s]] << t
      @by_po[[p, o]] << t
      t.each { |x| @literals[x] = true if x.is_a?(Literal) }
    end
  end
end
