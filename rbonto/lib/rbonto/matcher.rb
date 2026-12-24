# frozen_string_literal: true

require_relative "graph"
require_relative "rules"

module Rbonto
  # Pattern matching shared by the engine and the query: a depth-first join of
  # triple patterns and built-in tests over @graph, with @dt for value spaces.
  module Matcher
    private

    # Yields (binding, premises) for every way the atoms hold. Picks next the
    # built-in whose arguments are bound, else the triple pattern with the most
    # bound positions.
    def solve(atoms, binding, premises, &block)
      if atoms.empty?
        yield binding, premises
        return
      end
      charge(atoms.size + premises.size)
      i = pick(atoms, binding)
      atom = atoms[i]
      rest = atoms[0...i] + atoms[(i + 1)..]
      if atom[0] == :holds
        solve(rest, binding, premises, &block) if builtin(atom, binding)
        return
      end
      s, p, o = atom.drop(1).map { |x| resolve(x, binding) }
      if s && p && o
        fact = [s, p, o].freeze
        solve(rest, binding, premises + [fact], &block) if @graph.include?(fact)
        return
      end
      # The index list may hold more than the matches (subject and object bound
      # without the predicate): unify decides, and every entry tried is a step.
      each_snapshot(@graph.candidates(s, p, o)) do |fact|
        charge
        b = unify(atom, fact, binding) or next
        solve(rest, b, premises + [fact], &block)
      end
    end

    # Steps of work. The engine counts them against its budget; a query has its
    # own limit on answers and counts none.
    def charge(_steps = 1) = nil

    # Index lists only grow; walking the first n entries is a stable snapshot
    # even while a round adds facts.
    def each_snapshot(list)
      n = list.size
      i = 0
      while i < n
        yield list[i]
        i += 1
      end
    end

    def pick(atoms, binding)
      ready = atoms.index { |a| a[0] == :holds && a[2].all? { |x| !var?(x) || binding.key?(x) } }
      return ready if ready

      best = nil
      score = -1
      atoms.each_with_index do |a, i|
        next unless a[0] == :t

        n = a.drop(1).count { |x| !var?(x) || binding.key?(x) }
        n += 1 if !var?(a[2]) || binding.key?(a[2])
        if n > score
          best = i
          score = n
        end
      end
      best || 0
    end

    def var?(x) = x.is_a?(Var)
    def resolve(x, binding) = var?(x) ? binding[x] : x

    def unify(atom, fact, binding)
      b = binding
      atom.drop(1).each_with_index do |x, k|
        v = fact[k]
        if var?(x)
          if b.key?(x)
            return nil unless b[x] == v
          else
            b = b.merge(x => v)
          end
        elsif x != v
          return nil
        end
      end
      b
    end

    # A built-in holds only when it is decided true; an undecidable test
    # (unknown data value) never holds.
    def builtin(atom, binding)
      _, name, args = atom
      vals = args.map { |x| resolve(x, binding) }
      case name
      when :literal then vals[0].is_a?(Literal)
      when :supported_datatype then vals[0].is_a?(String) && @dt.supported?(vals[0])
      when :in_value_space then vals[0].is_a?(Literal) && @dt.in_value_space?(vals[0], vals[1]) == true
      when :not_in_value_space then vals[0].is_a?(Literal) && @dt.in_value_space?(vals[0], vals[1]) == false
      when :same_value then lit_pair?(vals) && @dt.same_value?(vals[0], vals[1]) == true
      when :different_value then lit_pair?(vals) && @dt.same_value?(vals[0], vals[1]) == false
      else raise ArgumentError, "unknown built-in #{name}"
      end
    end

    def lit_pair?(vals) = vals[0].is_a?(Literal) && vals[1].is_a?(Literal)
  end
end
