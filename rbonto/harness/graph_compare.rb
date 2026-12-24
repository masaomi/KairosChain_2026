# frozen_string_literal: true

require "digest"
require "rbonto"

module Rbonto
  module Harness
    # Are two graphs the same up to renaming of blank nodes (RDF 1.1 Concepts, graph isomorphism)? Graphs are
    # lists of triples whose terms are IRIs (String), Rbonto::Literal and Rbonto::Blank. Duplicates are ignored:
    # a graph is a set. The search is bounded by a count of steps; past it the answer is :undecided, never a
    # guess.
    module GraphCompare
      MAX_STEPS = 200_000

      module_function

      Result = Data.define(:verdict, :only_in_first, :only_in_second, :steps)

      # verdict: :same, :different or :undecided. The "only_in" lists hold ground triples one side lacks (a hint
      # for the report; with blank nodes involved they may be empty although the graphs differ).
      def compare(first, second, max_steps: MAX_STEPS)
        a = first.uniq
        b = second.uniq
        ga, ba = a.partition { |t| ground?(t) }
        gb, bb = b.partition { |t| ground?(t) }
        only_a = ga - gb
        only_b = gb - ga
        return Result.new(:different, only_a, only_b, 0) unless only_a.empty? && only_b.empty?
        return Result.new(:different, [], [], 0) unless ba.size == bb.size

        nodes_a = blanks(ba)
        nodes_b = blanks(bb)
        return Result.new(:different, [], [], 0) unless nodes_a.size == nodes_b.size
        return Result.new(:same, [], [], 0) if nodes_a.empty?

        colour_a = refine(ba, nodes_a)
        colour_b = refine(bb, nodes_b)
        return Result.new(:different, [], [], 0) unless colour_a.values.tally == colour_b.values.tally

        target = bb.to_h { |t| [t, true] }
        by_colour = nodes_b.group_by { |n| colour_b[n] }
        # Most constrained first: the smallest colour classes.
        order = nodes_a.sort_by { |n| [by_colour.fetch(colour_a[n]).size, n.id] }
        steps = 0
        found = catch(:undecided) do
          assign(order, 0, {}, {}, colour_a, by_colour, ba, target) do
            steps += 1
            throw :undecided, :undecided if steps > max_steps
          end
        end
        verdict = case found
                  when :undecided then :undecided
                  when true then :same
                  else :different
                  end
        Result.new(verdict, [], [], steps)
      end

      def ground?(triple) = triple.none?(Blank)
      def blanks(triples) = triples.flatten.grep(Blank).uniq

      # Colour refinement: a blank node's colour is what it is attached to, repeated until the partition is
      # stable. Colours depend only on structure, so equal graphs get equal colour counts.
      def refine(triples, nodes)
        colour = nodes.to_h { |n| [n, "0"] }
        nodes.size.times do
          nxt = nodes.to_h do |n|
            sig = triples.filter_map do |s, p, o|
              next unless s == n || o == n

              [s == n ? "*" : part(s, colour), Terms.key(p), o == n ? "*" : part(o, colour)].join("\u0001")
            end
            [n, Digest::SHA256.hexdigest("#{colour[n]}\u0002#{sig.sort.join("\u0003")}")]
          end
          stable = nxt.values.tally.size == colour.values.tally.size
          colour = nxt
          break if stable
        end
        colour
      end

      def part(term, colour) = term.is_a?(Blank) ? "b#{colour[term]}" : Terms.key(term)

      # Depth-first assignment of first-graph blank nodes to second-graph blank nodes of the same colour; each
      # complete triple is checked as soon as all its blank nodes are assigned.
      def assign(order, i, map, used, colour_a, by_colour, triples, target, &tick)
        return true if i == order.size

        node = order[i]
        by_colour.fetch(colour_a[node]).each do |candidate|
          next if used[candidate]

          tick.call
          map[node] = candidate
          used[candidate] = true
          ok = triples.all? do |t|
            next true unless t.include?(node)
            next true unless t.all? { |x| !x.is_a?(Blank) || map.key?(x) }

            target.key?(t.map { |x| x.is_a?(Blank) ? map[x] : x })
          end
          return true if ok && assign(order, i + 1, map, used, colour_a, by_colour, triples, target, &tick)

          map.delete(node)
          used.delete(candidate)
        end
        false
      end
    end
  end
end
