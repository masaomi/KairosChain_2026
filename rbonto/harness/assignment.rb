# frozen_string_literal: true

require "rbonto"

module Rbonto
  module Harness
    # Does a graph hold a set of triples whose blank nodes each stand for "something" (design S2-5)? A
    # conclusion is derived when one assignment of its blank nodes to terms of the closure puts every one of
    # its triples in the closure. The assignment need not be one-to-one: two blank nodes may stand for one
    # term, and a blank node may stand for an IRI, a text value or a blank node of the graph.
    #
    # The search belongs to the harness and reads the graph through Graph#match alone. Triples that share no
    # blank node are asked apart, so the answer can name the triples for which no assignment exists. The
    # search is bounded by a count of steps, one for each fact of the graph it tries; past the bound the
    # answer is :cut_short, never "there is none".
    module Assignment
      MAX_STEPS = 1_000_000

      # verdict: :found (assignment: blank node => term), :none (unplaced: the triples, asked together, for
      # which no assignment exists) or :cut_short (the bound was met before either was known).
      Result = Data.define(:verdict, :steps, :assignment, :unplaced)

      # The triples still to place, the assignment so far, the triple chosen, the facts it may be and the
      # next of them to try.
      Frame = Struct.new(:triple, :rest, :map, :facts, :next)

      module_function

      # graph: a Rbonto::Graph. triples: [[subject, predicate, object], ...]; every Rbonto::Blank in them is
      # asked about, every other term must be met as it is.
      def search(graph, triples, max_steps: MAX_STEPS)
        steps = 0
        assignment = {}
        unplaced = []
        cut_short = false
        parts(triples.uniq).each do |part|
          found, steps = place(graph, part, steps, max_steps)
          case found
          when :cut_short then cut_short = true
          when nil then unplaced.concat(part)
          else assignment.update(found)
          end
        end
        # One part without an assignment decides, whatever was cut short beside it.
        verdict = if !unplaced.empty? then :none
                  elsif cut_short then :cut_short
                  else :found
                  end
        Result.new(verdict: verdict, steps: steps, assignment: verdict == :found ? assignment : nil, unplaced: unplaced)
      end

      # The triples in parts that share no blank node: each part is asked about by itself.
      def parts(triples)
        out = []
        triples.each do |triple|
          blanks = triple.grep(Blank)
          joined, apart = out.partition { |part| part[:blanks].intersect?(blanks) }
          out = apart << { blanks: (joined.flat_map { |part| part[:blanks] } + blanks).uniq,
                           triples: joined.flat_map { |part| part[:triples] } + [triple] }
        end
        out.map { |part| part[:triples] }
      end

      # [an assignment, nil when there is none, or :cut_short; the steps taken so far]
      def place(graph, triples, steps, max_steps)
        frames = [frame(graph, triples, {})]
        until frames.empty?
          at = frames.last
          return [at.map, steps] if at.triple.nil?

          if at.next >= at.facts.size
            frames.pop
            next
          end
          return [:cut_short, steps] if steps >= max_steps

          fact = at.facts[at.next]
          at.next += 1
          steps += 1
          map = bind(at.triple, fact, at.map) or next
          frames << frame(graph, at.rest, map)
        end
        [nil, steps]
      end

      # Next is the triple with the fewest blank nodes still open: a triple with none is looked up at once.
      def frame(graph, left, map)
        return Frame.new(nil, left, map, [], 0) if left.empty?

        i = left.each_index.min_by { |k| left[k].count { |x| x.is_a?(Blank) && !map.key?(x) } }
        triple = left[i]
        pattern = triple.map { |x| x.is_a?(Blank) ? map[x] : x }
        Frame.new(triple, left[0...i] + left[(i + 1)..], map, graph.match(*pattern), 0)
      end

      # The assignment extended so that the triple is this fact, or nil when it cannot be.
      def bind(triple, fact, map)
        triple.each_with_index do |x, k|
          if !x.is_a?(Blank) then return nil unless x == fact[k]
          elsif map.key?(x) then return nil unless map[x] == fact[k]
          else map = map.merge(x => fact[k])
          end
        end
        map
      end
    end
  end
end
