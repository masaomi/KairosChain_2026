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
  # reading are premises of everything its instances derive. The instances of a
  # reading are built once.
  #
  # Bounds: what a closure holds and what the engine does to compute it are
  # counted against the budget. A closure that reached a count says which, and
  # is never complete (INV-2). The budget is counts, never a clock, so the same
  # facts, rules and budget give the same closure, stopped or not.
  class Engine
    include Matcher

    # Held: facts, conflicts, rule instances, the premises that instances and
    # conflicts hold, and for each list the cells of a reading and the readings
    # of a head. An instance of a list rule holds an atom for every member of
    # its list, and a conflict holds every premise it rests on, so the two are
    # counted in premises as well as by item: each atom of an instance built
    # and each premise of a conflict recorded is one. Done: rounds, and steps
    # of work. One step of work is one fact tried against a premise, one
    # premise or conclusion handled for a rule or one of its instances, one
    # list cell read or put into a reading, or one combination tried by an axiom
    # schema; the time between two steps does not grow with the input.
    Budget = Data.define(:max_facts, :max_iterations, :max_list_length, :max_list_readings, :max_conflicts,
                         :max_instances, :max_work, :max_premises) do
      def initialize(max_facts:, max_iterations:, max_list_length:, max_list_readings:, max_conflicts: 100_000,
                     max_instances: 100_000, max_work: 1_000_000_000, max_premises: 1_000_000)
        super
        to_h.each { |name, n| raise ArgumentError, "#{name} is a positive Integer, got #{n.inspect}" unless n.is_a?(Integer) && n.positive? }
      end
    end
    DEFAULT_BUDGET = Budget.new(max_facts: 1_000_000, max_iterations: 10_000, max_list_length: 10_000,
                                max_list_readings: 16)

    Conflict = Data.define(:rule, :premises, :rank, :via)
    Instance = Data.define(:key, :rule, :body, :head, :support)

    # spent: what the closure used of its budget, by count.
    Result = Data.define(:graph, :conflicts, :instances, :incomplete, :diagnostics, :iterations, :fired, :spent)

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
      @choice = rules.select { |r| r.kind == :list }.to_h do |r|
        idx = (r.body + r.head).flat_map { |a| a.drop(1).flatten }.grep(IVar).map(&:index)
        [r.id, if idx.include?(:j) then :pair
               elsif idx.include?(:i) then :single
               else :one
               end]
      end
      # The atoms of one instance of a list rule: how many of the rule's atoms
      # are written once per member, and how many once.
      @atoms = rules.select { |r| r.kind == :list }.to_h do |r|
        per_member = (r.body + r.head).count { |a| per_member?(a) }
        [r.id, [per_member, r.body.size + r.head.size - per_member]]
      end
    end

    # facts: [[triple, rank, origin], ...] in declaration order.
    def run(facts)
      @graph = Graph.new
      @conflicts = {}
      @instances = {}
      @readings = Hash.new { |h, k| h[k] = {} }
      @incomplete = {}
      @diagnostics = Hash.new { |h, k| h[k] = {} }
      @fresh = []
      @generator_seen = Hash.new { |h, k| h[k] = {} }
      @fired = Hash.new(0)
      @work = 0
      @held = 0
      iteration = 0
      stopped = catch(:rbonto_budget) do
        facts.each { |t, rank, origin| add(t, rank, origin) }
        first = true
        loop do
          delta = @fresh.uniq
          @fresh = []
          break if delta.empty? && !first

          if iteration == @budget.max_iterations
            @incomplete["stopped after #{@budget.max_iterations} rounds"] = true
            break
          end

          iteration += 1
          round(delta, first)
          first = false
        end
        nil
      end
      @incomplete[stopped] = true if stopped
      @graph.seal!
      Result.new(graph: @graph, conflicts: @conflicts.values.each_with_index.sort_by { |c, i| [c.rank, c.rule, i] }.map(&:first),
                 instances: @instances.values, incomplete: @incomplete.keys.freeze,
                 diagnostics: @diagnostics.transform_values(&:keys).to_h.freeze, iterations: iteration,
                 fired: @fired.to_h.freeze,
                 spent: { facts: @graph.size, conflicts: @conflicts.size, instances: @instances.size,
                          premises: @held, rounds: iteration, work: @work }.freeze)
    end

    private

    # One or more steps of work. The count is checked once for each charge, not
    # at each step of it: the closure stops at the charge that passes the
    # count, so the work it reports is over the count by at most that one
    # charge.
    def charge(steps = 1)
      @work += steps
      throw :rbonto_budget, "stopped after #{@budget.max_work} steps of work" if @work > @budget.max_work
    end

    # The facts added or strengthened in the previous round, indexed the ways a
    # premise can ask for them.
    Delta = Data.define(:all, :set, :by_p, :by_ps, :by_po)
    NO_DELTA = Delta.new(all: [].freeze, set: {}.freeze, by_p: {}.freeze, by_ps: {}.freeze, by_po: {}.freeze)

    def round(facts, first)
      delta = Delta.new(all: facts, set: facts.to_h { |t| [t, true] }, by_p: facts.group_by { |t| t[1] },
                        by_ps: facts.group_by { |t| [t[1], t[0]] }, by_po: facts.group_by { |t| [t[1], t[2]] })
      @rules.each do |rule|
        case rule.kind
        when :axiom then fire(rule, rule.head, {}, [], nil) if first
        when :generated then generate(rule, first)
        when :plain then semi_naive(rule, rule.body, rule.head, [], nil, delta, first)
        when :list then list_rule(rule, delta, first)
        end
      end
    end

    # --- plain and instance rules ------------------------------------------

    def semi_naive(rule, body, head, support, via, delta, full)
      charge(body.size)
      if full
        solve(body, {}, []) { |b, prem| fire(rule, head, b, prem + support, via) }
        return
      end
      body.each_with_index do |atom, i|
        next unless atom[0] == :t

        list = delta_candidates(atom, delta)
        next if list.empty?

        rest = nil
        each_snapshot(list) do |fact|
          charge
          b = unify(atom, fact, {}) or next
          rest ||= body[0...i] + body[(i + 1)..]
          solve(rest, b, [fact]) { |bb, prem| fire(rule, head, bb, prem + support, via) }
        end
      end
    end

    # The facts of the delta a premise can match, through the narrowest index
    # its constants allow; unify decides among them.
    def delta_candidates(atom, delta)
      _, s, p, o = atom
      return delta.all if var?(p)

      if var?(s)
        var?(o) ? delta.by_p.fetch(p, Graph::EMPTY) : delta.by_po.fetch([p, o], Graph::EMPTY)
      elsif var?(o) then delta.by_ps.fetch([p, s], Graph::EMPTY)
      else
        fact = [s, p, o]
        delta.set.key?(fact) ? [fact.freeze] : Graph::EMPTY
      end
    end

    # One firing: the rule matched. Counted per rule, new conclusion or not.
    def fire(rule, head, binding, premises, via)
      @fired[rule.id] += 1
      charge(1 + premises.size + head.size)
      # The premises once each, in the order they were found, and as a table:
      # an instance of a list rule has a premise for every member of its list,
      # so a conclusion is looked up among them, not searched for.
      among = {}
      premises.each { |t| among[t] = true }
      premises = among.keys.freeze
      rank = [premises.map { |t| @graph.rank(t) }.max || 0, @rule_rank].max
      if rule.inconsistent
        record_conflict(rule, premises, rank, via)
        return
      end
      head.each do |tpl|
        triple = tpl.drop(1).map { |x| x.is_a?(Var) ? binding.fetch(x) : x }
        next if among.key?(triple) # concluding a premise adds nothing

        add(triple, rank, Graph::Origin.derived(rule: rule.id, premises: premises, via: via))
      end
    end

    # The count of facts is checked at every new fact: a closure it stops holds
    # one more than the count, the fact that passed it.
    def add(triple, rank, origin)
      status = @graph.add(triple, rank: rank, origin: origin)
      @fresh << triple unless status == :kept
      throw :rbonto_budget, "stopped at #{@budget.max_facts} facts" if status == :new && @graph.size > @budget.max_facts
      status
    end

    # A conflict is known by its rule, its instance and its premises, in
    # whatever order they were found. The premises enter its key as a digest of
    # their keys, each with its length before it, so that a conflict holds no
    # text that grows with its premises. The conflict whose premises pass the
    # count of premises is recorded before the closure stops: rule instances
    # may have used the count up, and a conflict found is not lost to it.
    def record_conflict(rule, premises, rank, via)
      key = [rule.id, via, digest_of(premises.map { |t| Terms.triple_key(t) }.sort)]
      old = @conflicts[key]
      return if old && old.rank <= rank
      if old.nil? && @conflicts.size >= @budget.max_conflicts
        throw :rbonto_budget, "stopped at #{@budget.max_conflicts} conflicts"
      end

      @conflicts[key] = Conflict.new(rule: rule.id, premises: premises, rank: rank, via: via)
      return if old

      @held += premises.size
      throw :rbonto_budget, "stopped at #{@budget.max_premises} premises" if @held > @budget.max_premises
    end

    # The SHA-256 of several texts, each with its length before it, so that no
    # two lists of texts are one.
    def digest_of(keys) = keys.each_with_object(Digest::SHA256.new) { |k, d| d << "#{k.bytesize}:" << k }.hexdigest

    # --- axiom schemas over domains (prp-ap, Table 8) -----------------------

    def generate(rule, first)
      eaches = rule.generate.select { |g| g[0] == :each }
      filters = rule.generate.select { |g| g[0] == :holds }
      dynamic = eaches.any? { |e| e[2] == :graph_literals }
      return unless first || dynamic

      seen = @generator_seen[rule.id]
      lits = (@graph.literals + @rule_literals).uniq
      charge(lits.size)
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
        # Over an empty domain there is no combination, and the others are not walked to find that out.
        next if eaches.each_index.any? { |i| domain.call(eaches[i], pivot == i).empty? }

        enumerate(eaches, 0, {}, pivot, domain) do |b|
          charge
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

        @diagnostics[:unknown_literal_values][l] = true
      end
    end

    # --- list rules -----------------------------------------------------------

    def list_rule(rule, delta, first)
      readings = @readings[rule.id]
      created = []
      if first || list_relevant?(rule, delta.by_p)
        solve(rule.pre, {}, []) do |b, pre_premises|
          list_readings(b.fetch(rule.list[1])).each do |members, list_triples|
            id = reading_id(b, members, list_triples)
            next if readings.key?(id)

            if @instances.size + instance_count(rule, members.size) > @budget.max_instances
              @incomplete["rule instances capped at #{@budget.max_instances}"] = true
              next
            end
            if @held + instance_atoms(rule, members.size) > @budget.max_premises
              @incomplete["rule instances capped at #{@budget.max_premises} premises"] = true
              next
            end
            support = (pre_premises + list_triples).uniq.freeze
            insts = []
            each_instance(rule, b, members, id) do |key, body, head|
              inst = Instance.new(key: key, rule: rule, body: body, head: head, support: support)
              @instances[key] = inst
              @held += body.size + head.size
              insts << inst
            end
            # The predicates its instances ask about: a round that brings none of
            # them, and changes no fact of the reading, can fire none of them.
            preds = insts.flat_map { |inst| inst.body.filter_map { |a| a[2] if a[0] == :t } }
            preds = preds.any? { |p| var?(p) } ? :any : preds.uniq.freeze
            readings[id] = [support, insts.freeze, preds, true]
            created.concat(insts)
          end
        end
      end
      created.each { |inst| semi_naive(rule, inst.body, inst.head, inst.support, inst.key, NO_DELTA, true) }

      readings.each_value do |reading|
        support, insts, preds, fresh = reading
        if fresh # evaluated in full above
          reading[3] = false
          next
        end
        # The facts of a reading are shared by all its instances: whether one of
        # them changed is decided once per reading.
        charge(support.size + (preds == :any ? 1 : preds.size))
        full = support.any? { |t| delta.set.key?(t) }
        next unless full || preds == :any || preds.any? { |p| delta.by_p.key?(p) }

        insts.each { |inst| semi_naive(rule, inst.body, inst.head, inst.support, inst.key, delta, full) }
      end
    end

    def list_relevant?(rule, by_p)
      preds = @list_predicates.fetch(rule.id)
      preds == :any || preds.any? { |p| by_p.key?(p) }
    end

    # Every way of reading an RDF list from its head: [members, triples], in the
    # order of the graph's index. A depth-first walk that keeps one path: no
    # path is copied and no product of branches is built, so the walk holds at
    # most one list's length of cells however the graph branches. A way that
    # never reaches rdf:nil gives no reading. Where a cell of a reading also
    # leads back to itself there is no longest reading: the list is read without
    # its rounds, so a member that stands on a round only is missing. The closure
    # then does not count as complete, whether or not the rounds would have given
    # it more. Nor does it when a walk goes beyond the budget's length or step
    # bound and stops.
    def list_readings(head)
      out = []
      steps = 0
      max_steps = @budget.max_list_length * @budget.max_list_readings
      path = []    # [rdf:first triple, rdf:rest triple] of each cell above the current one
      on_path = {} # the frames of the cells above the current one, by cell
      # A frame is one cell: its node, its rdf:first and rdf:rest triples, how
      # many of each there were when the cell was reached, the next pair to take,
      # whether a reading went through it, whether a way led back to it. Where a
      # cell of a reading lies on a round, some frame has both: the round, walked
      # from that cell on the reading's own path, comes back to a cell of the path.
      frames = [[head, nil, nil, 0, 0, 0, false, false]]
      until frames.empty?
        frame = frames.last
        node = frame[0]
        if frame[1].nil?
          # What is seen of a round is noted before a bound can end the walk.
          above = on_path[node] # the frame of this cell, when a way led back to it
          see_round(above, 7) if above
          if node == V::NIL
            frames.each { |cell| see_round(cell, 6) }
            charge(path.size)
            if out.size >= @budget.max_list_readings
              @incomplete["list readings capped at #{@budget.max_list_readings}"] = true
              return out
            end
            out << [path.map { |f, _| f[2] }, path.flat_map { |f, r| [f, r] }]
            leave(frames, path)
            next
          end
          steps += 1
          charge
          if steps > max_steps || (above.nil? && path.size >= @budget.max_list_length)
            @incomplete["a list was not read to its end (length #{@budget.max_list_length} or #{max_steps} steps)"] = true
            return out
          end
          firsts = @graph.match(node, V::FIRST, nil)
          rests = @graph.match(node, V::REST, nil)
          if above || firsts.empty? || rests.empty?
            @diagnostics[:ill_formed_lists][head] = true
            leave(frames, path)
            next
          end
          frame[1] = firsts
          frame[2] = rests
          frame[3] = firsts.size
          frame[4] = rests.size
          on_path[node] = frame
        end
        i = frame[5]
        if i >= frame[3] * frame[4]
          on_path.delete(node)
          leave(frames, path)
          next
        end
        frame[5] = i + 1
        f = frame[1][i / frame[4]]
        r = frame[2][i % frame[4]]
        path << [f, r]
        frames << [r[2], nil, nil, 0, 0, 0, false, false]
      end
      out
    end

    # Notes on a frame of the list walk that a reading went through its cell (6) or that a way led back to it (7).
    def see_round(frame, which)
      frame[which] = true
      @incomplete["a list that leads back into itself was read without its rounds"] = true if frame[6] && frame[7]
    end

    # Step back from a cell to the one it was reached from.
    def leave(frames, path)
      frames.pop
      path.pop unless frames.empty?
    end

    # What identifies one reading of a list under one binding of the atoms
    # before it: a whole digest, for two readings that went by one name would
    # be one reading, and nothing would say that the other was dropped. Hashed
    # once per reading; the key of an instance adds its choice of members to it.
    def reading_id(binding, members, list_triples)
      charge(members.size + list_triples.size)
      digest_of(binding.sort_by { |k, _| k.name }.map { |k, v| "#{k.name}=#{Terms.key(v)}" } +
                members.map { |m| Terms.key(m) } + list_triples.map { |t| Terms.triple_key(t) })
    end

    # How many instance rules one reading of n members gives: one for each pair
    # i < j, one for each member, or one, as the rule's indexed variables say.
    def instance_count(rule, n)
      case @choice.fetch(rule.id)
      when :pair then n * (n - 1) / 2
      when :single then n
      else n.zero? ? 0 : 1
      end
    end

    # Whether an atom of a list rule is written once for every member of the
    # list (W3C's ?c 1 , ..., ?c n ), not once for the instance.
    def per_member?(atom) = atom.drop(1).flatten.any? { |x| x.is_a?(IVar) && %i[k k1].include?(x.index) }

    # How many atoms the instance rules of one reading of n members hold,
    # bodies and heads together.
    def instance_atoms(rule, n)
      per_member, once = @atoms.fetch(rule.id)
      instance_count(rule, n) * (per_member * n + once)
    end

    def each_choice(rule, n)
      case @choice.fetch(rule.id)
      when :pair then (1..n).to_a.combination(2) { |i, j| yield({ i: i, j: j }) }
      when :single then (1..n).each { |i| yield({ i: i }) }
      else yield({})
      end
    end

    # The instance rules of a list rule for one reading of its list, each given
    # as (key, body atoms, head templates) with members and fresh variables
    # filled in.
    def each_instance(rule, binding, members, reading)
      n = members.size
      return if n.zero?

      member = rule.list[2]
      each_choice(rule, n) do |pick|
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
            x.stem == member ? members[idx - 1] : x.at(idx)
          when Var then binding.fetch(x, x)
          else x
          end
        end
        expand = lambda do |atoms|
          atoms.flat_map do |a|
            ks = per_member?(a) ? (1..n).to_a : [nil]
            ks.map { |k| [a[0], *a.drop(1).map { |x| a[0] == :holds && x.is_a?(Array) ? x.map { |y| sub.call(y, k) } : sub.call(x, k) }] }
          end
        end
        body = expand.call(rule.body)
        head = expand.call(rule.head)
        charge(1 + body.size + head.size)
        terms = (body + head).flat_map { |a| a.drop(1).flatten }
        bound = body.select { |a| a[0] == :t }.flat_map { |a| a.drop(1) }.grep(Var).to_h { |v| [v, true] }
        if terms.include?(nil) || head.flat_map { |a| a.drop(1) }.grep(Var).any? { |v| !bound.key?(v) }
          # Rules that could come here are refused when their set is built
          # (Rules.check_safety); a closure that still meets one is not complete.
          @incomplete["an instance of #{rule.id} could not be built"] = true
          next
        end
        yield "#{rule.id} #{reading} (#{n} members#{pick.map { |k, v| ", #{k}=#{v}" }.join})", body, head
      end
    end
  end
end
