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
    # bound positions. Depth-first along one path: the atoms left, the binding
    # and the premises of the path are one object each, changed on the way down
    # and restored on the way back. So neither the call depth nor what the
    # search holds grows faster than the atoms, and an instance of a list rule
    # with a premise for every member of a long list is matched like any other.
    # What is yielded is the caller's to keep.
    def solve(atoms, binding, premises)
      if atoms.empty?
        yield binding, premises
        return
      end
      atoms = atoms.dup
      binding = binding.dup
      premises = premises.dup
      # What the way down did and the way back undoes, latest last: an atom
      # taken (the atom, then the place it stood at), or a variable bound.
      trail = []
      # A frame is a pattern with candidates left: the pattern, its index list,
      # how many entries the list had when the pattern was reached (index lists
      # only grow: the first n are a stable snapshot even while a round adds
      # facts), the next entry to try, and how long the trail and the premises
      # were when the pattern was reached.
      open = []
      while true
        # Down until a pattern has candidates to choose among, the atoms are
        # used up, or one of them fails.
        while true
          if atoms.empty?
            yield binding.dup, premises.dup
            break
          end
          charge(atoms.size + premises.size)
          i = pick(atoms, binding)
          atom = atoms.delete_at(i)
          trail << atom << i
          if atom[0] == :holds
            break unless builtin(atom, binding)

            next
          end
          s, p, o = atom.drop(1).map { |x| resolve(x, binding) }
          if s && p && o
            fact = [s, p, o].freeze
            break unless @graph.include?(fact)

            premises << fact
            next
          end
          list = @graph.candidates(s, p, o)
          open << [atom, list, list.size, 0, trail.size, premises.size]
          break
        end
        # Back to the innermost pattern with a candidate left, and on with it.
        # The index list may hold more than the matches (subject and object
        # bound without the predicate): bind decides, and every entry tried is
        # a step.
        chosen = false
        until chosen || open.empty?
          frame = open.last
          atom, list, n, i, mark, height = frame
          unwind(atoms, binding, trail, mark)
          premises.pop while premises.size > height
          while i < n
            fact = list[i]
            i += 1
            charge
            next unless bind(atom, fact, binding, trail)

            frame[3] = i
            premises << fact
            chosen = true
            break
          end
          open.pop unless chosen
        end
        return unless chosen
      end
    end

    # Undoes the trail down to a mark: an atom goes back where it stood, a
    # variable is free again.
    def unwind(atoms, binding, trail, mark)
      while trail.size > mark
        last = trail.pop
        if last.is_a?(Integer) then atoms.insert(last, trail.pop)
        else binding.delete(last)
        end
      end
    end

    # unify on the binding of the path: binds the free variables of a pattern
    # to a fact and notes them on the trail, and frees them again when the fact
    # does not fit.
    def bind(atom, fact, binding, trail)
      mark = trail.size
      k = 0
      while k < 3
        x = atom[k + 1]
        v = fact[k]
        if var?(x) && !binding.key?(x)
          binding[x] = v
          trail << x
        elsif resolve(x, binding) != v
          binding.delete(trail.pop) while trail.size > mark
          return false
        end
        k += 1
      end
      true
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
