# frozen_string_literal: true

require "digest"
require_relative "graph"
require_relative "rules"
require_relative "datatypes"
require_relative "matcher"

module Rbonto
  # Computes a closure: applies one rule set to declared facts until no fact is
  # added or strengthened. Semi-naive: after the first round, a rule fires only
  # on matches that use a fact added or strengthened in the previous round.
  #
  # Ranks: 0 is the strongest status. A derivation's rank is the weakest rank
  # among its premises (0 when it has none) and the rule set's own grant; a
  # fact keeps the best rank any of its derivations or its declaration gives
  # it, and a strengthened fact is propagated like a new one.
  #
  # List rules (W3C LIST[...]) are instantiated per list during the fixed point:
  # each binding of the atoms before List(...) and each way of reading the list
  # gives instance rules with the members filled in; the facts that made a
  # reading are premises of everything its instances derive.
  #
  # Bounds: the closure stops when the budget is reached and says so; a stopped
  # closure is never complete (INV-2).
  class Engine
    include Matcher

    Budget = Data.define(:max_facts, :max_iterations, :max_list_length, :max_list_readings)
    DEFAULT_BUDGET = Budget.new(max_facts: 1_000_000, max_iterations: 10_000, max_list_length: 10_000,
                                max_list_readings: 16)

    Conflict = Data.define(:rule, :premises, :rank, :via)
    Instance = Data.define(:key, :rule, :body, :head, :support)

    Result = Data.define(:graph, :conflicts, :instances, :incomplete, :diagnostics, :iterations, :fired)

    # rule_rank: the rank the host granted the rule set. A rule is a premise of
    # what it derives, so no conclusion is stronger than its rule set (INV-2).
    def initialize(rules:, datatypes:, domains:, rule_rank:, budget: DEFAULT_BUDGET)
      @rules = rules
      @rule_rank = rule_rank
      @dt = datatypes
      @domains = domains
      @budget = budget
      # Literals written in the rules are terms of the closure too: the datatype
      # schemas range over them as over the literals of the graph.
      @rule_literals = rules.flat_map { |r| (r.pre + r.body + r.head).flat_map { |a| a.drop(1).flatten } }
                            .grep(Literal).uniq.freeze
      # A list rule is re-instantiated only in a round whose delta holds a fact
      # that can change its instances: a list cell, or a match of its pre atoms.
      @list_predicates = rules.select { |r| r.kind == :list }.to_h do |r|
        preds = r.pre.map { |a| a[2] }
        [r.id, preds.any? { |p| p.is_a?(Var) } ? :any : (preds + [V::FIRST, V::REST]).uniq]
      end
    end

    # facts: [[triple, rank, origin], ...] in declaration order.
    def run(facts)
      @graph = Graph.new
      @conflicts = {}
      @instances = {}
      @readings = Hash.new { |h, k| h[k] = {} }
      @incomplete = []
      @diagnostics = Hash.new { |h, k| h[k] = [] }
      @fresh = []
      @generator_seen = Hash.new { |h, k| h[k] = {} }
      @fired = Hash.new(0)
      iteration = 0
      stopped = catch(:rbonto_budget) do
        facts.each { |t, rank, origin| add(t, rank, origin) }
        first = true
        loop do
          delta = @fresh.uniq
          @fresh = []
          break if delta.empty? && !first

          iteration += 1
          if iteration > @budget.max_iterations
            @incomplete << "stopped after #{@budget.max_iterations} rounds"
            break
          end

          round(delta, first)
          first = false
        end
        false
      end
      @incomplete << "stopped at #{@budget.max_facts} facts" if stopped
      @graph.seal!
      Result.new(graph: @graph, conflicts: @conflicts.values.each_with_index.sort_by { |c, i| [c.rank, c.rule, i] }.map(&:first),
                 instances: @instances.values, incomplete: @incomplete.uniq.freeze,
                 diagnostics: @diagnostics.transform_values(&:uniq).to_h.freeze, iterations: iteration,
                 fired: @fired.to_h.freeze)
    end

    private

    def round(delta, first)
      delta_set = delta.to_h { |t| [t, true] }
      by_p = delta.group_by { |t| t[1] }
      @rules.each do |rule|
        case rule.kind
        when :axiom then fire(rule, rule.head, {}, [], nil) if first
        when :generated then generate(rule, first)
        when :plain then semi_naive(rule, rule.body, rule.head, [], nil, delta, by_p, first)
        when :list then list_rule(rule, delta, delta_set, by_p, first)
        end
      end
    end

    # --- plain and instance rules ------------------------------------------

    def semi_naive(rule, body, head, support, via, delta, by_p, full)
      if full
        solve(body, {}, []) { |b, prem| fire(rule, head, b, prem + support, via) }
        return
      end
      body.each_with_index do |atom, i|
        next unless atom[0] == :t

        rest = body[0...i] + body[(i + 1)..]
        each_snapshot(candidates(atom, delta, by_p)) do |fact|
          b = unify(atom, fact, {}) or next
          solve(rest, b, [fact]) { |bb, prem| fire(rule, head, bb, prem + support, via) }
        end
      end
    end

    def candidates(atom, delta, by_p)
      p = atom[2]
      p.is_a?(Var) || p.is_a?(IVar) ? delta : by_p.fetch(p, Graph::EMPTY)
    end

    # One firing: the rule matched. Counted per rule, new conclusion or not.
    def fire(rule, head, binding, premises, via)
      @fired[rule.id] += 1
      premises = premises.uniq.freeze
      rank = [premises.map { |t| @graph.rank(t) }.max || 0, @rule_rank].max
      if rule.inconsistent
        record_conflict(rule, premises, rank, via)
        return
      end
      head.each do |tpl|
        triple = tpl.drop(1).map { |x| x.is_a?(Var) ? binding.fetch(x) : x }
        next if premises.include?(triple) # concluding a premise adds nothing

        add(triple, rank, Graph::Origin.derived(rule: rule.id, premises: premises, via: via))
      end
    end

    # The budget is checked at every new fact, so no rule overshoots it.
    def add(triple, rank, origin)
      status = @graph.add(triple, rank: rank, origin: origin)
      @fresh << triple unless status == :kept
      throw :rbonto_budget, true if status == :new && @graph.size > @budget.max_facts
      status
    end

    def record_conflict(rule, premises, rank, via)
      key = [rule.id, via, premises.map { |t| Terms.triple_key(t) }.sort]
      old = @conflicts[key]
      return if old && old.rank <= rank

      @conflicts[key] = Conflict.new(rule: rule.id, premises: premises, rank: rank, via: via)
    end

    # --- axiom schemas over domains (prp-ap, Table 8) -----------------------

    def generate(rule, first)
      eaches = rule.generate.select { |g| g[0] == :each }
      filters = rule.generate.select { |g| g[0] == :holds }
      dynamic = eaches.any? { |e| e[2] == :graph_literals }
      return unless first || dynamic

      seen = @generator_seen[rule.id]
      lits = (@graph.literals + @rule_literals).uniq
      new_lits = lits.reject { |l| seen.key?(l) }
      note_unknown_literals(new_lits)
      new_lits.each { |l| seen[l] = true }
      return if !first && new_lits.empty?

      domain = lambda do |e, only_new|
        case e[2]
        when :graph_literals then only_new ? new_lits : lits
        else @domains.fetch(e[2])
        end
      end
      # Every combination that binds at least one new literal (all of them in
      # the first round).
      lit_positions = eaches.each_index.select { |i| eaches[i][2] == :graph_literals }
      variants = if first || lit_positions.empty? then [nil]
                 else lit_positions
                 end
      variants.each do |pivot|
        enumerate(eaches, 0, {}, pivot, domain) do |b|
          next unless filters.all? { |f| builtin(f, b) }

          fire(rule, rule.head, b, [], nil)
        end
      end
    end

    def enumerate(eaches, i, binding, pivot, domain, &block)
      if i == eaches.size
        yield binding
        return
      end
      e = eaches[i]
      domain.call(e, pivot == i).each do |v|
        enumerate(eaches, i + 1, binding.merge(e[1] => v), pivot, domain, &block)
      end
    end

    def note_unknown_literals(lits)
      lits.each do |l|
        next if @dt.known_value?(l)

        @diagnostics[:unknown_literal_values] << l
      end
    end

    # --- list rules -----------------------------------------------------------

    def list_rule(rule, delta, delta_set, by_p, first)
      readings = @readings[rule.id]
      created = {}
      if first || list_relevant?(rule, by_p)
        solve(rule.pre, {}, []) do |b, pre_premises|
          list_readings(b[rule.list[1]]).each do |members, list_triples|
            support = nil
            instances_for(rule, b, members, list_triples).each do |key, body, head|
              next if @instances.key?(key)

              support ||= (pre_premises + list_triples).uniq.freeze
              inst = Instance.new(key: key, rule: rule, body: body, head: head, support: support)
              @instances[key] = inst
              (readings[support.object_id] ||= [support, []])[1] << inst
              created[key] = inst
            end
          end
        end
      end
      created.each_value { |inst| semi_naive(rule, inst.body, inst.head, inst.support, inst.key, [], {}, true) }
      return if first

      # The facts of a reading are shared by all its instances: whether one of
      # them changed is decided once per reading.
      readings.each_value do |support, insts|
        full = support.any? { |t| delta_set.key?(t) }
        insts.each do |inst|
          next if created.key?(inst.key)

          semi_naive(rule, inst.body, inst.head, inst.support, inst.key, delta, by_p, full)
        end
      end
    end

    def list_relevant?(rule, by_p)
      preds = @list_predicates.fetch(rule.id)
      preds == :any || preds.any? { |p| by_p.key?(p) }
    end

    # Every way of reading an RDF list from its head: [members, triples].
    # Iterative; a linear list is walked without copying. A cycle or a list that
    # never reaches rdf:nil gives no reading; a walk beyond the budget's length
    # or step bound stops and leaves the closure incomplete.
    def list_readings(head)
      out = []
      steps = 0
      max_steps = @budget.max_list_length * @budget.max_list_readings
      stack = [[head, [], [], {}]]
      until stack.empty?
        node, members, triples, visited = stack.pop
        loop do
          if node == V::NIL
            if out.size >= @budget.max_list_readings
              @incomplete << "list readings capped at #{@budget.max_list_readings}"
              return out
            end
            out << [members, triples]
            break
          end
          steps += 1
          if members.size >= @budget.max_list_length || steps > max_steps
            @incomplete << "a list was not read to its end (length #{@budget.max_list_length} or #{max_steps} steps)"
            return out
          end
          firsts = @graph.match(node, V::FIRST, nil)
          rests = @graph.match(node, V::REST, nil)
          if visited.key?(node) || firsts.empty? || rests.empty?
            @diagnostics[:ill_formed_lists] << head
            break
          end
          visited[node] = true
          pairs = firsts.product(rests)
          pairs.drop(1).reverse_each do |f, r|
            stack << [r[2], members + [f[2]], triples + [f, r], visited.dup]
          end
          f, r = pairs.first
          members << f[2]
          triples << f << r
          node = r[2]
        end
      end
      out
    end

    # The instance rules of a list rule for one list reading:
    # [key, body atoms, head templates] with members and fresh variables filled in.
    def instances_for(rule, binding, members, list_triples)
      n = members.size
      return [] if n.zero?

      ivars = (rule.body + rule.head).flat_map { |a| a.drop(1).flatten }.grep(IVar)
      member = rule.list[2]
      reading = (binding.sort_by { |k, _| k.name }.map { |k, v| "#{k.name}=#{Terms.key(v)}" } +
                 members.map { |m| Terms.key(m) } + list_triples.map { |t| Terms.triple_key(t) }).join("\u0000")
      choices = if ivars.any? { |v| v.index == :j }
                  (1..n).to_a.combination(2).map { |i, j| { i: i, j: j } }
                elsif ivars.any? { |v| v.index == :i }
                  (1..n).map { |i| { i: i } }
                else
                  [{}]
                end
      choices.filter_map do |pick|
        sub = lambda do |x, k|
          case x
          when IVar
            idx = case x.index
                  when :k then k
                  when :k1 then k + 1
                  when :i then pick.fetch(:i)
                  when :j then pick.fetch(:j)
                  when :n1 then n + 1
                  else x.index
                  end
            x.stem == member ? members[idx - 1] : Var.new(name: :"#{x.stem}__#{idx}")
          when Var then binding.fetch(x, x)
          else x
          end
        end
        expand = lambda do |atoms|
          atoms.flat_map do |a|
            family = a.drop(1).flatten.any? { |x| x.is_a?(IVar) && %i[k k1].include?(x.index) }
            ks = family ? (1..n).to_a : [nil]
            ks.map { |k| [a[0], *a.drop(1).map { |x| a[0] == :holds && x.is_a?(Array) ? x.map { |y| sub.call(y, k) } : sub.call(x, k) }] }
          end
        end
        body = expand.call(rule.body)
        head = expand.call(rule.head)
        bound = body.flat_map { |a| a.drop(1) }.grep(Var)
        if head.flat_map { |a| a.drop(1) }.grep(Var).any? { |v| !bound.include?(v) }
          @diagnostics[:unsafe_instances] << rule.id
          next
        end
        key = "#{rule.id} #{Digest::SHA256.hexdigest("#{reading}\u0000#{pick.to_a.flatten.join(',')}")[0, 16]} " \
              "(#{n} members#{pick.map { |k, v| ", #{k}=#{v}" }.join})"
        [key, body, head]
      end
    end
  end
end
