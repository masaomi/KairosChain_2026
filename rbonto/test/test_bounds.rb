# frozen_string_literal: true

require "objspace"
require_relative "test_helper"

# Author's tests of the bounds (slice 2, step 1): the four findings the slice-1 run queued, each with a case that
# fails on the commit before its correction, the counts of the budget, and what the first attack on those
# corrections found, each with a case that fails on the code before its own correction. The allocation figures
# are counts of objects, not seconds: on the commit before the corrections the same inputs allocate 28 million
# objects (the branching list cell, read by one rule alone) and 67 million (the 240 members).
class TestBounds < Minitest::Test
  include RbontoTest
  L = RbontoTest.method(:list_lines)

  def rules_load(*rules)
    text = (["Evolve(deny: :all)", %(Prefix(:EX, "#{EX}"))] + rules).join("\n")
    RbontoTest.standard.load("r", text: text, role: :rules, grant: :confirmed)
  end

  # Rules of the pinned set as the pinned set writes them, to run them without the other rules.
  def pinned_text(*ids)
    rules = RbontoTest.standard.set("owl2_rl").compiled[:rules]
    ids.map { |id| rules.find { |r| r.id == id }.node.to_s }
  end

  def budget(**over) = Rbonto::Engine::Budget.new(**Rbonto::Engine::DEFAULT_BUDGET.to_h.merge(over))

  def reason_with(lines, budget, rules: "owl2_rl", kb: RbontoTest.standard)
    out = kb.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed)
    raise "load refused: #{out.record[:why]}" unless out.effective

    out.kb.reason(facts: ["t"], rules: rules, budget: budget)
  end

  def allocated
    GC.start
    before = GC.stat(:total_allocated_objects)
    result = yield
    [result, GC.stat(:total_allocated_objects) - before]
  end

  # --- finding 1: a List(...) whose head no earlier atom binds ---------------

  def test_a_list_no_earlier_atom_names_is_refused_when_the_set_is_built
    out = rules_load('Rule("r", If(List(x, c_k), T(y, RDF.type, c_k)), Then(T(y, EX.inAll, EX.lists)))')
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "the head of List(...) is bound by no atom before it"
  end

  def test_a_list_named_only_by_a_later_atom_is_refused_too
    out = rules_load('Rule("r", If(List(x, c_k), T(c, OWL.intersectionOf, x), T(y, RDF.type, c_k)), Then(T(y, RDF.type, c)))')
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "bound by no atom before it"
  end

  def test_a_list_an_earlier_atom_names_is_read_from_that_head_only
    out = rules_load('Rule("r", If(T(c, EX.all, x), List(x, c_k), T(y, RDF.type, c_k)), Then(T(y, RDF.type, c)))')
    assert out.effective, out.record[:why]
    lines = ["T(EX.C, EX.all, Blank(:a1))", *L.call("a", %w[EX.A EX.B]), *L.call("b", %w[EX.A]), "T(EX.i, RDF.type, EX.A)"]
    fs = out.kb.load("t", text: facts_text(lines), grant: :confirmed)
    closure = fs.kb.reason(facts: ["t"], rules: "r")
    refute closure.holds?(triple("EX.i, RDF.type, EX.C")), "EX.i is not an EX.B; the one-member list b belongs to no rule"
    assert closure.complete?
  end

  # --- finding 2: indexed variables an instance cannot bind -----------------

  # In a rule with a list, a name that ends like an indexed variable is one, or the rule is refused: taken for a
  # plain variable it would be one thing for all members, and the rule would say less than its text.
  def test_a_name_that_only_ends_like_an_indexed_variable_is_refused_beside_a_list
    rule = ->(v) { %(Rule("r", If(T(c, EX.keys, l), List(l, p_k), T(x, p_k, #{v}), T(y, p_k, #{v})), Then(T(x, EX.same, y)))) }
    assert rules_load(rule["v_k"]).effective
    (%w[k k1 i j 1 n1 n 2 10].map { |index| "key_value_#{index}" } + %w[keyValue_k _k k_1_k v_2 v_10 v_n]).each do |name|
      out = rules_load(rule[name])
      assert_equal :refused, out.record[:outcome], name
      assert_includes out.record[:why], "#{name} ends like an indexed variable; one is a stem of small letters and digits, a letter first, " \
                                        "with _1, _i, _j, _k, _k1 or _n1; for any other variable, a name that ends otherwise will do"
    end
    assert rules_load(rule["v__2"]).effective, "no instance makes that name"
    assert rules_load('Rule("r", If(T(x, EX.p, key_value_k)), Then(T(key_value_k, EX.q, x)))').effective, "without a list no name is indexed"
  end

  def test_a_conclusion_no_premise_binds_in_every_instance_is_refused
    out = rules_load('Rule("r", If(T(c, EX.chain, x), List(x, p_k), T(u_k, p_k, v)), Then(T(u_1, EX.reaches, u_n1)))')
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "u_n1 not bound by any premise"
  end

  def test_an_index_past_the_last_member_is_refused
    %w[p_k1 p_n1].each do |past|
      out = rules_load(%(Rule("r", If(T(c, EX.chain, x), List(x, p_k), T(p_k, EX.next, #{past})), Then(T(c, EX.linked, c)))))
      assert_equal :refused, out.record[:outcome], past
      assert_includes out.record[:why], "#{past} reads past the last member of the list"
    end
  end

  def test_a_chain_bound_at_every_index_is_accepted_and_fires
    out = rules_load('Rule("r", If(T(p, EX.chain, x), List(x, p_k), T(u_k, p_k, u_k1)), Then(T(u_1, p, u_n1)))')
    assert out.effective, out.record[:why]
    lines = ["T(EX.q, EX.chain, Blank(:l1))", *L.call("l", %w[EX.a EX.b]), "T(EX.x, EX.a, EX.y)", "T(EX.y, EX.b, EX.z)"]
    closure = out.kb.load("t", text: facts_text(lines), grant: :confirmed).kb.reason(facts: ["t"], rules: "r")
    assert closure.holds?(triple("EX.x, EX.q, EX.z"))
    assert closure.complete?
  end

  # u_1 is bound by itself and u_2 to u_n+1 by u_k1, so u_i is bound for every member: the rule is sound.
  def test_a_variable_bound_at_the_first_index_and_at_every_next_one_is_bound_for_each_member
    out = rules_load('Rule("r", If(T(c, EX.all, x), List(x, m_k), T(u_1, EX.first, c), T(m_k, EX.next, u_k1)), ' \
                     'Then(T(c, EX.hit, u_i)), for_each: "for each 1 ≤ i ≤ n")')
    assert out.effective, out.record[:why]
    lines = ["T(EX.C, EX.all, Blank(:l1))", *L.call("l", %w[EX.A EX.B]), "T(EX.v1, EX.first, EX.C)", "T(EX.A, EX.next, EX.v2)",
             "T(EX.B, EX.next, EX.v3)"]
    closure = out.kb.load("t", text: facts_text(lines), grant: :confirmed).kb.reason(facts: ["t"], rules: "r")
    assert closure.complete?
    assert_equal [true, true, false], %w[v1 v2 v3].map { |v| closure.holds?(triple("EX.C, EX.hit, EX.#{v}")) }, "i goes to n, u_k1 to n + 1"
  end

  def test_a_variable_bound_at_the_first_index_or_at_the_next_ones_only_is_not_bound_for_each_member
    ["T(u_1, EX.first, c)", "T(m_k, EX.next, u_k1)"].each do |atom|
      out = rules_load(%(Rule("r", If(T(c, EX.all, x), List(x, m_k), #{atom}), Then(T(c, EX.hit, u_i)), for_each: "for each 1 ≤ i ≤ n")))
      assert_equal :refused, out.record[:outcome], atom
      assert_includes out.record[:why], "u_i not bound by any premise"
    end
  end

  def test_the_pinned_rules_pass_the_stricter_check
    assert_equal 78, RbontoTest.standard.set("owl2_rl").compiled[:rules].size
  end

  def test_a_built_in_that_reads_an_indexed_variable_no_premise_binds_is_refused
    out = rules_load('Rule("r", If(T(c, EX.chain, x), List(x, p_k), T(u_k, p_k, v), Holds(:literal, u_n1)), Then(T(c, EX.ok, c)))')
    assert_equal :refused, out.record[:outcome]
    assert_includes out.record[:why], "u_n1 not bound by any premise"
  end

  def test_a_list_shared_by_two_subjects_gives_each_its_own_instances
    lines = ["T(EX.d1, RDF.type, OWL.AllDisjointClasses)", "T(EX.d1, OWL.members, Blank(:l1))",
             "T(EX.d2, RDF.type, OWL.AllDisjointClasses)", "T(EX.d2, OWL.members, Blank(:l1))",
             *L.call("l", %w[EX.A EX.B EX.C]), "T(EX.z, RDF.type, EX.A)", "T(EX.z, RDF.type, EX.B)"]
    closure = reason(lines)
    conflicts = closure.conflicts.select { |c| c.rule == "cax-adc" }
    assert_equal 2, conflicts.size, "one conflict under each subject that names the list"
    assert_equal 2, conflicts.map(&:via).uniq.size
    assert_equal 6, closure.spent[:instances], "three pairs for each of the two subjects"
  end

  # dt-eq and dt-diff as the pinned set writes them, alone, over literals whose values are unknown: no value test
  # holds, nothing is concluded, and the closure does nothing but look at its literals and try their pairs. With
  # the charges of the schemas taken out it does no work at all.
  def test_the_value_tests_of_the_datatype_schemas_are_work_too
    out = rules_load(*pinned_text("dt-eq", "dt-diff"))
    assert out.effective, out.record[:why]
    n = 60
    lines = (1..n).map { |i| %(T(EX.a, EX.p, Literal("v#{i}", IRI("http://example.org/unknown")))) }
    whole = reason_with(lines, Rbonto::Engine::DEFAULT_BUDGET, rules: "r", kb: out.kb)
    assert whole.complete?
    assert_equal n, whole.graph.size
    assert_equal 2 * (n + n * n), whole.spent[:work], "each of the two schemas looks at the #{n} literals and tries #{n * n} pairs"
    stopped = reason_with(lines, budget(max_work: n * n), rules: "r", kb: out.kb)
    refute stopped.complete?
    assert_includes stopped.incomplete, "stopped after #{n * n} steps of work"
  end

  # A schema over a domain of the host's that holds nothing has no combination to try, and walks none.
  def test_a_schema_with_an_empty_domain_does_no_uncounted_work
    out = rules_load("Domain(:rl_builtin_annotation_properties)",
                     'Rule("r", Then(T(EX.a, EX.p, EX.b)), generate: [Each(x, :graph_literals), Each(y, :graph_literals), ' \
                     "Each(z, :rl_builtin_annotation_properties)])")
    assert out.effective, out.record[:why]
    few, many = [50, 500].map do |n|
      lines = (1..n).map { |i| %(T(EX.a, EX.p, "v#{i}")) }
      kb = out.kb.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed).kb
      closure, objects = allocated { kb.reason(facts: ["t"], rules: "r") }
      assert closure.complete?
      objects
    end
    assert_operator many, :<, few * 50, "ten times the literals, and not a hundred times the objects"
  end

  # --- finding 3: reading lists stays within the budget ----------------------

  # cls-uni as the pinned set writes it, alone, and the reasoning without the load: what is allocated is then the
  # walk's and one round's, a dozen objects for each fact, and the pairs of the cell (fan x fan) would show.
  def test_a_cell_with_many_firsts_and_rests_is_read_without_building_their_product
    fan = 2000
    out = rules_load(*pinned_text("cls-uni"))
    assert out.effective, out.record[:why]
    lines = ["T(EX.C, OWL.unionOf, Blank(:n))"] + (1..fan).map { |i| "T(Blank(:n), RDF.first, EX.m#{i})" } +
            (1..fan).map { |i| "T(Blank(:n), RDF.rest, Blank(:r#{i}))" }
    kb = out.kb.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed).kb
    closure, objects = allocated { kb.reason(facts: ["t"], rules: "r", budget: budget(max_list_length: 20, max_list_readings: 4)) }
    refute closure.complete?
    assert(closure.incomplete.any? { |m| m.include?("not read to its end") })
    assert_operator objects, :<, fan * fan / 10, "the walk allocates with the cells it visits, not with firsts x rests"
  end

  # The readings of a branching list come in the order the facts were written, rdf:rest within rdf:first: that is
  # what decides which of them a cap keeps. Each reading gives a pair of its first member with each of its members.
  def test_the_readings_of_a_branching_list_come_in_the_order_of_the_facts
    lines = ["T(EX.C, EX.of, Blank(:n1))", "T(Blank(:n1), RDF.first, EX.A)", "T(Blank(:n1), RDF.first, EX.B)",
             "T(Blank(:n1), RDF.rest, Blank(:n2))", "T(Blank(:n1), RDF.rest, RDF.nil)", "T(Blank(:n2), RDF.first, EX.D)",
             "T(Blank(:n2), RDF.rest, RDF.nil)"]
    out = rules_load('Rule("r", If(T(c, EX.of, x), List(x, m_k)), Then(T(m_1, EX.before, m_k)))')
    assert out.effective, out.record[:why]
    kept = (1..4).map do |cap|
      closure = reason_with(lines, budget(max_list_readings: cap), rules: "r", kb: out.kb)
      closure.graph.triples.select { |t| t[1] == ex("before") }.map { |t| [t[0], t[2]].map { |term| term.delete_prefix(EX) }.join }
    end
    assert_equal [%w[AA AD], %w[AA AD], %w[AA AD BB BD], %w[AA AD BB BD]], kept, "(A, D), (A), (B, D), (B)"
  end

  def test_branching_lists_give_every_reading
    lines = ["T(EX.C, OWL.unionOf, Blank(:n1))", "T(Blank(:n1), RDF.first, EX.A)", "T(Blank(:n1), RDF.first, EX.B)",
             "T(Blank(:n1), RDF.rest, Blank(:n2))", "T(Blank(:n1), RDF.rest, RDF.nil)", "T(Blank(:n2), RDF.first, EX.D)",
             "T(Blank(:n2), RDF.rest, RDF.nil)", "T(EX.a, RDF.type, EX.A)", "T(EX.b, RDF.type, EX.B)", "T(EX.d, RDF.type, EX.D)"]
    closure = reason(lines)
    assert closure.complete?
    %w[a b d].each { |x| assert closure.holds?(triple("EX.#{x}, RDF.type, EX.C")), x }
    members = closure.graph.triples.select { |t| t[1] == Rbonto::NS::RDFS + "subClassOf" && t[2] == ex("C") }.map(&:first)
    assert_equal [ex("A"), ex("B"), ex("D")].sort, (members & [ex("A"), ex("B"), ex("D")]).sort, "scm-uni over the four readings"
  end

  # Where a cell of a reading also leads back to itself there is no longest reading: the rule has an instance for each,
  # and no closure holds them all. A way that goes round and never comes to the end makes no list: nothing is missing
  # for it, neither alone nor beside a way that ends.
  def test_a_list_that_can_be_read_round_and_round_leaves_the_closure_incomplete
    without_rounds = ["a list that leads back into itself was read without its rounds"]
    [["the head leads back to itself", { "l" => %w[EX.l RDF.nil] }, without_rounds, %w[b]],
     ["the head is met again over another cell", { "l" => %w[EX.m RDF.nil], "m" => %w[EX.l] }, without_rounds, %w[b]],
     ["a later cell leads back to itself", { "l" => %w[EX.m], "m" => %w[RDF.nil EX.m] }, without_rounds, %w[c]],
     ["the last cell leads back to the head", { "l" => %w[EX.m], "m" => %w[RDF.nil EX.l] }, without_rounds, %w[c]],
     ["a cell of the second reading leads back to itself", { "l" => %w[RDF.nil EX.m], "m" => %w[RDF.nil EX.m] }, without_rounds, %w[b c]],
     ["no way to the end", { "l" => %w[EX.l] }, [], []],
     ["a way that ends, and beside it one that never does", { "l" => %w[EX.m RDF.nil], "m" => %w[EX.m] }, [], %w[b]],
     ["the end is met before the round", { "l" => %w[RDF.nil EX.l] }, without_rounds, %w[b]]].each do |what, cells, why, reached|
      lines = cells.flat_map { |cell, rests| ["T(EX.#{cell}, RDF.first, EX.p)"] + rests.map { |rest| "T(EX.#{cell}, RDF.rest, #{rest})" } }
      closure = reason(["T(EX.P, OWL.propertyChainAxiom, EX.l)", "T(EX.a, EX.p, EX.b)", "T(EX.b, EX.p, EX.c)"] + lines)
      assert_equal [why, why.empty?, why.empty? ? :conflict_free : :unknown], [closure.incomplete, closure.complete?, closure.consistency], what
      assert_equal reached.map { |x| ex(x) }, closure.graph.triples.select { |t| t[0] == ex("a") && t[1] == ex("P") }.map(&:last), what
    end
  end

  # What a reading, and a conflict, is known by: no two lists of texts are one for where they are cut.
  def test_a_digest_of_several_texts_tells_where_one_ends
    digest = ->(*texts) { Rbonto::Engine.allocate.send(:digest_of, texts) }
    assert_equal 6, [digest["ab", "c"], digest["a", "bc"], digest["abc"], digest["ab\u0000c"], digest["a:", "b"], digest["a", ":b"]].uniq.size
  end

  # What the closure leaves out where it reads a list without its rounds: here B stands on the round alone.
  def test_a_member_that_stands_on_a_round_only_is_missing_and_the_closure_is_not_complete
    closure = reason(["T(EX.C, OWL.oneOf, EX.l)", "T(EX.l, RDF.first, EX.a)", "T(EX.l, RDF.rest, RDF.nil)", "T(EX.l, RDF.rest, EX.m)",
                      "T(EX.m, RDF.first, EX.b)", "T(EX.m, RDF.rest, EX.l)"])
    assert_equal [true, false], %w[a b].map { |x| closure.holds?(triple("EX.#{x}, RDF.type, EX.C")) }
    assert_equal [false, ["a list that leads back into itself was read without its rounds"]], [closure.complete?, closure.incomplete]
  end

  # A walk that a cap ends says of a round what it has seen: a higher cap may bring more readings, and never the rounds.
  def test_a_list_with_a_round_says_so_also_where_its_walk_is_capped
    cells = ->(rests) { rests.flat_map { |cell, to| ["T(EX.#{cell}, RDF.first, EX.#{cell.upcase})"] + to.map { |rest| "T(EX.#{cell}, RDF.rest, #{rest})" } } }
    round = "a list that leads back into itself was read without its rounds"
    capped = "list readings capped at 1"
    [["a round, a reading, and a second reading the cap drops", cells["l" => %w[EX.l RDF.nil]] + ["T(EX.l, RDF.first, EX.B)"], { max_list_readings: 1 }, [round, capped]],
     ["the round lies on the reading the cap drops", cells["l" => %w[RDF.nil EX.m], "m" => %w[EX.m RDF.nil]], { max_list_readings: 1 }, [round, capped]],
     ["the round comes back where the list is as long as the budget lets it be", cells["l" => %w[RDF.nil EX.l]], { max_list_length: 1 }, [round]],
     ["it comes back at the step that is one too many", cells["l" => %w[RDF.nil EX.l]], { max_list_length: 1, max_list_readings: 1 },
      [round, "a list was not read to its end (length 1 or 1 steps)"]]].each do |what, lines, over, why|
      assert_equal why, reason_with(["T(EX.C, OWL.unionOf, EX.l)"] + lines, budget(**over)).incomplete.sort, what
    end
    kb = rules_load('Rule("r", If(T(c, EX.of, x), List(x, m_k)), Then(T(c, EX.has, m_1)))').kb
    [%w[RDF.nil EX.l], %w[EX.l RDF.nil]].each do |rests|
      closure = reason_with(["T(EX.C, EX.of, EX.l)"] + cells["l" => rests], budget(max_work: 4), rules: "r", kb: kb)
      assert_equal [round, "stopped after 4 steps of work"], closure.incomplete.sort, "the work is spent at the step that shows the round: #{rests.join(', ')}"
    end
  end

  # Each cell of a reading is a step when the reading is put together, and not only when the walk comes to the cell: a
  # head whose last cell can be read in many ways has as many readings of all its cells.
  def test_the_cells_of_each_reading_are_work
    n = 50
    lines = ["T(EX.C, EX.of, Blank(:l1))", *L.call("l", (1..n).map { |i| "EX.m#{i}" })]
    out = rules_load('Rule("r", If(T(c, EX.of, x), List(x, m_k)), Then(T(c, EX.has, m_1)))')
    work = [0, 1, 2].map { |more| reason_with(lines + (1..more).map { |i| "T(Blank(:l#{n}), RDF.first, EX.o#{i})" }, Rbonto::Engine::DEFAULT_BUDGET, rules: "r", kb: out.kb).spent[:work] }
    assert_equal [8 * n + 6] * 2, [work[1] - work[0], work[2] - work[1]], "one of the eight steps for each cell is for putting it into the reading"
    capped = reason_with(lines + ["T(Blank(:l#{n}), RDF.first, EX.o1)"], budget(max_list_readings: 1), rules: "r", kb: out.kb).spent[:work]
    assert_operator capped - work[0], :<, n, "a reading that the cap drops is not put together"
  end

  # --- finding 4: rule instances are built once and counted ------------------

  def all_different(n)
    ["T(EX.d, RDF.type, OWL.AllDifferent)", "T(EX.d, OWL.members, Blank(:l1))", *L.call("l", (1..n).map { |i| "EX.i#{i}" })]
  end

  def test_a_pair_rule_builds_one_instance_for_each_pair_once
    n = 240
    closure, objects = allocated { reason_with(all_different(n), Rbonto::Engine::DEFAULT_BUDGET) }
    assert closure.complete?
    assert_operator objects, :<, 20_000_000, "instances are built once, and a round visits only those its facts can fire"
    assert_equal n * (n - 1) / 2, closure.spent[:instances]
    # eq-diff2 has one atom left beside its list and concludes false: one premise held for each pair.
    assert_equal closure.spent[:instances], closure.spent[:premises], "and held once"
  end

  def test_a_pair_rule_still_finds_its_conflict
    closure = reason(all_different(12) + ["T(EX.i3, OWL.sameAs, EX.i9)"])
    conflict = closure.conflicts.find { |c| c.rule == "eq-diff2" }
    assert conflict
    assert_match(/\Aeq-diff2 \h{64} \(12 members, i=3, j=9\)\z/, conflict.via, "a reading goes by its whole digest: two that shared a part of it would be one")
  end

  def test_more_instances_than_the_budget_holds_leave_the_closure_incomplete
    closure = reason_with(all_different(40), budget(max_instances: 100))
    refute closure.complete?
    assert_includes closure.incomplete, "rule instances capped at 100"
    assert_operator closure.spent[:instances], :<=, 100
    assert_equal :unknown, closure.consistency
  end

  # --- the budget is counts --------------------------------------------------

  def test_a_count_of_the_budget_is_a_positive_integer
    [nil, 0, -1, 1.5, "20", Float::INFINITY].each do |odd|
      Rbonto::Engine::Budget.members.each do |name|
        e = assert_raises(ArgumentError, "#{name}: #{odd.inspect}") { budget(name => odd) }
        assert_equal "#{name} is a positive Integer, got #{odd.inspect}", e.message
      end
    end
  end

  # Two rounds give this closure its facts, and a third, which finds nothing more, shows that it is whole.
  def test_a_closure_stopped_by_rounds_says_so_and_counts_the_rounds_it_ran
    lines = (1..8).map { |i| "T(EX.a#{i}, EX.p, EX.a#{i + 1})" }
    out = rules_load('Rule("r", If(T(x, EX.p, y), T(y, EX.p, z)), Then(T(x, EX.p, z)))')
    whole = reason_with(lines, Rbonto::Engine::DEFAULT_BUDGET, rules: "r", kb: out.kb)
    assert_equal [true, 36, :conflict_free], [whole.complete?, whole.graph.size, whole.consistency], "a chain of eight steps, every fact of it"
    last = whole.spent[:rounds]
    assert_equal 3, last
    (1...last).each do |rounds|
      stopped = reason_with(lines, budget(max_iterations: rounds), rules: "r", kb: out.kb)
      assert_equal [false, :unknown, ["stopped after #{rounds} rounds"], rounds],
                   [stopped.complete?, stopped.consistency, stopped.incomplete, stopped.spent[:rounds]]
    end
    assert reason_with(lines, budget(max_iterations: last), rules: "r", kb: out.kb).complete?
  end

  # One premise and one conclusion each: every one handled is a step.
  def test_the_conclusions_of_a_firing_are_work
    work = [1, 20].map do |n|
      out = rules_load(%(Rule("r", Then(#{(1..n).map { |i| "T(EX.a, EX.p, EX.b#{i})" }.join(', ')}))))
      reason_with([], Rbonto::Engine::DEFAULT_BUDGET, rules: "r", kb: out.kb).spent[:work]
    end
    assert_equal 19, work[1] - work[0]
  end

  def test_the_four_counts_of_slice_1_still_make_a_budget
    b = Rbonto::Engine::Budget.new(max_facts: 20, max_iterations: 100, max_list_length: 100, max_list_readings: 4)
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_work, b.max_work
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_instances, b.max_instances
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_conflicts, b.max_conflicts
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_premises, b.max_premises
  end

  def test_work_is_counted_and_a_closure_that_reaches_the_count_says_so
    lines = (1..40).map { |i| "T(EX.a#{i}, EX.p, EX.a#{i + 1})" } + ["T(EX.p, RDF.type, OWL.TransitiveProperty)"]
    whole = reason(lines)
    assert whole.complete?
    assert_operator whole.spent[:work], :>, 1000
    stopped = reason_with(lines, budget(max_work: 1000))
    refute stopped.complete?
    assert_includes stopped.incomplete, "stopped after 1000 steps of work"
    assert_operator stopped.graph.size, :<, whole.graph.size
  end

  def test_the_same_budget_stops_the_same_closure_at_the_same_place
    lines = (1..40).map { |i| "T(EX.a#{i}, EX.p, EX.a#{i + 1})" } + ["T(EX.p, RDF.type, OWL.TransitiveProperty)"]
    a = reason_with(lines, budget(max_work: 5000))
    b = reason_with(lines, budget(max_work: 5000))
    assert_equal a.graph.triples, b.graph.triples
    assert_equal a.spent, b.spent
    assert_equal a.incomplete, b.incomplete
  end

  def test_conflicts_are_counted
    lines = ["T(EX.C, OWL.disjointWith, EX.D)"] + (1..30).flat_map { |i| ["T(EX.x#{i}, RDF.type, EX.C)", "T(EX.x#{i}, RDF.type, EX.D)"] }
    whole = reason(lines)
    assert_operator whole.spent[:conflicts], :>=, 30
    stopped = reason_with(lines, budget(max_conflicts: 10))
    refute stopped.complete?
    assert_includes stopped.incomplete, "stopped at 10 conflicts"
    assert_equal 10, stopped.conflicts.size
    assert_equal :inconsistent, stopped.consistency
  end

  def test_what_a_closure_spent_is_reported_by_count
    closure = reason(["T(EX.a, EX.p, EX.b)"])
    assert_equal %i[facts conflicts instances premises rounds work], closure.spent.keys
    assert_equal closure.graph.size, closure.spent[:facts]
    assert_equal 0, closure.spent[:premises], "no list, no conflict: nothing holds a premise"
  end

  # The count is checked once for each charge. Whatever the count, a stopped closure has passed it, and every
  # count between a count and the work reported under it is passed by that same charge: the work a closure
  # reports is over its count by one charge at most, and a charge can be of several steps.
  def test_a_closure_stopped_by_work_has_passed_its_count_by_one_charge_at_most
    lines = (1..6).map { |i| "T(EX.a#{i}, EX.p, EX.a#{i + 1})" } + ["T(EX.p, RDF.type, OWL.TransitiveProperty)"]
    stops = (200..260).to_h { |max| [max, reason_with(lines, budget(max_work: max)).spent[:work]] }
    stops.each do |max, work|
      assert_operator work, :>, max, "a closure that stopped has passed the count"
      (max...work).each { |count| assert_equal work, stops.fetch(count, work), "one charge passes #{max} and #{count}" }
    end
    assert_operator stops.map { |max, work| work - max }.max, :>, 1, "some charge is of more than one step"
  end

  # --- what the matcher and the rounds, written anew, must keep --------------

  def test_a_variable_that_stands_twice_in_a_premise_stands_for_one_term
    lines = ["T(EX.p, RDF.type, OWL.IrreflexiveProperty)", "T(EX.a, EX.p, EX.b)"]
    assert_empty reason(lines).conflicts
    { "a fact of the first round" => ["EX.p"], "a fact a later round adds" => ["EX.q", "T(EX.q, RDFS.subPropertyOf, EX.p)"] }.each do |what, (said, *axiom)|
      found = reason(lines + axiom + ["T(EX.c, #{said}, EX.c)", "T(EX.d, #{said}, EX.e)"]).conflicts
      assert_equal [["prp-irp", [triple("EX.c, EX.p, EX.c"), triple("EX.p, RDF.type, OWL.IrreflexiveProperty")].sort]],
                   found.map { |c| [c.rule, c.premises.sort] }, what
    end
  end

  # In a later round every premise is tried against what the round before added: here each of eight in turn is the
  # one that comes late, and no pinned rule has more written out.
  def test_each_premise_of_a_rule_can_be_the_one_that_a_later_round_adds
    n = 8
    assert_equal n, RbontoTest.standard.set("owl2_rl").compiled[:rules].map { |r| r.body.count { |a| a[0] == :t } }.max
    out = rules_load(%(Rule("r", If(#{(1..n).map { |i| "T(x#{i}, EX.p#{i}, x#{i + 1})" }.join(', ')}), Then(T(x1, EX.r, x#{n + 1})))),
                     *(1..n).map { |i| %(Rule("late#{i}", If(T(x, EX.q#{i}, y)), Then(T(x, EX.p#{i}, y)))) })
    assert out.effective, out.record[:why]
    (1..n).each do |late|
      lines = (1..n).map { |i| "T(EX.a#{i}, EX.#{i == late ? 'q' : 'p'}#{i}, EX.a#{i + 1})" }
      closure = reason_with(lines, Rbonto::Engine::DEFAULT_BUDGET, rules: "r", kb: out.kb)
      assert closure.complete?
      assert closure.holds?(triple("EX.a1, EX.r, EX.a#{n + 1}")), "premise #{late} comes late"
    end
  end

  # Each step is found from what the rounds before it found. A transitive property needs few rounds, however long its
  # chain: it joins what it has found to itself.
  def test_a_closure_that_needs_many_rounds_is_closed_whole
    n = 12
    lines = (0...n).flat_map do |i|
      ["T(EX.A#{i}, RDFS.subClassOf, EX.R#{i})", "T(EX.R#{i}, OWL.onProperty, EX.p)", "T(EX.R#{i}, OWL.allValuesFrom, EX.A#{i + 1})", "T(EX.x#{i}, EX.p, EX.x#{i + 1})"]
    end
    closure = reason(lines + ["T(EX.x0, RDF.type, EX.A0)"])
    assert closure.complete?
    (0..n).each { |i| assert closure.holds?(triple("EX.x#{i}, RDF.type, EX.A#{i}")), "x#{i} is an A#{i}" }
    assert_operator closure.spent[:rounds], :>, n
  end

  def test_a_chain_longer_than_two_steps_is_closed_whole
    n = 7
    closure = reason((1...n).map { |i| "T(EX.a#{i}, EX.p, EX.a#{i + 1})" } + ["T(EX.p, RDF.type, OWL.TransitiveProperty)"])
    assert closure.complete?
    pairs = (1..n).to_a.combination(2).to_a
    assert_equal pairs.size, closure.graph.triples.count { |t| t[1] == ex("p") && t[0] != t[2] }
    pairs.each { |a, b| assert closure.holds?([ex("a#{a}"), ex("p"), ex("a#{b}")]), "a#{a} p a#{b}" }
  end

  # Names each a step below the next, the last step written first: what is said with the first name climbs one step
  # in a round, and reaches the last some rounds later.
  def steps(relation, *names) = names.each_cons(2).map { |low, high| "T(#{low}, RDFS.#{relation}, #{high})" }.reverse

  # A closure over facts of two sets: what the host grants the weaker one, and what it grants the stronger.
  def reason_over(provisional, confirmed)
    kb = RbontoTest.standard.load("weak", text: facts_text(provisional), grant: :provisional).kb
    kb.load("strong", text: facts_text(confirmed), grant: :confirmed).kb.reason(facts: %w[weak strong])
  end

  # The facts of a list are premises of what its rule derives, also of what a later round finds: EX.x becomes an
  # EX.A only in the first round. And when they become stronger later, so does what was derived from them.
  def test_the_facts_of_a_list_bound_the_status_of_what_its_rule_derives_in_every_round
    cells = ["T(EX.l1, RDF.first, EX.A)", "T(EX.l1, RDF.rest, EX.l2)", "T(EX.l2, RDF.first, EX.B)", "T(EX.l2, RDF.rest, RDF.nil)"]
    others = ["T(EX.C, OWL.intersectionOf, EX.l1)", "T(EX.A0, RDFS.subClassOf, EX.A)", "T(EX.x, RDF.type, EX.A0)", "T(EX.x, RDF.type, EX.B)"]
    member = triple("EX.x, RDF.type, EX.C")
    weak = reason_over(cells, others)
    assert_equal :provisional, weak.status(member)
    assert_empty cells.map { |c| triple(c[2..-2]) } - weak.graph.origin(member).premises, "the cells are among its premises"
    again = steps("subPropertyOf", "EX.f", "EX.f1", "EX.f2", "EX.f3", "RDF.first") + steps("subPropertyOf", "EX.r", "EX.r1", "EX.r2", "EX.r3", "RDF.rest") +
            cells.map { |c| c.sub("RDF.first", "EX.f").sub("RDF.rest", "EX.r") }
    declared = others.map { |o| o.sub("EX.x, RDF.type, EX.A0", "EX.x, RDF.type, EX.A") } # so that in later rounds the cells alone are new
    assert_equal [:provisional, :confirmed], [declared, declared + again].map { |confirmed| reason_over(cells, confirmed).status(member) },
                 "each cell is derived again, some rounds later, from confirmed facts"
  end

  def test_a_conflict_becomes_as_strong_as_its_premises_become
    weak = ["T(EX.x, RDF.type, EX.C)"]
    others = ["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.x, RDF.type, EX.D)"]
    statuses = [others, others + steps("subClassOf", "EX.C0", "EX.C1", "EX.C2", "EX.C3", "EX.C") + ["T(EX.x, RDF.type, EX.C0)"]].map do |confirmed|
      closure = reason_over(weak, confirmed)
      closure.conflicts.select { |c| c.rule == "cax-dw" }.map { |c| closure.conflict_status(c) }
    end
    assert_equal [[:provisional], [:confirmed]], statuses, "one conflict, and stronger where its premise is"
  end

  # --- after the first attack: an instance with thousands of premises --------

  # A matcher of its own over a closure's graph, to see how deep it calls and how much it holds when it reaches a
  # solution.
  class Probe
    include Rbonto::Matcher

    def initialize(graph) = @graph = graph

    def depth_at_a_solution(atoms)
      depth = nil
      solve(atoms, {}, []) { depth ||= caller.size }
      depth
    end

    # The bytes of the objects alive at the first solution, less those alive before the search: a count of what
    # the search holds on its way, not of what it allocated and let go.
    def bytes_held_at_a_solution(atoms)
      GC.start
      before = ObjectSpace.memsize_of_all
      held = nil
      solve(atoms, {}, []) do
        next if held

        GC.start
        held = ObjectSpace.memsize_of_all - before
      end
      held
    end
  end

  # A rule of 2n premises that fires, and a matcher over the graph of its closure with the rule's premises. A
  # chain of n patterns, each chosen among candidates, and n patterns that are whole facts once the chain is
  # bound: the two ways the matcher goes from one premise to the next.
  def probe_of_a_match(n)
    body = (1..n).map { |i| "T(u#{i}, EX.p#{i}, u#{i + 1})" } + (1..n).map { |i| "T(u1, RDF.type, EX.c#{i})" }
    out = rules_load(%(Rule("r", If(#{body.join(', ')}), Then(T(u1, EX.reaches, u#{n + 1})))))
    assert out.effective, out.record[:why]
    lines = (1..n).map { |i| "T(EX.u#{i}, EX.p#{i}, EX.u#{i + 1})" } + (1..n).map { |i| "T(EX.u1, RDF.type, EX.c#{i})" }
    closure = out.kb.load("t", text: facts_text(lines), grant: :confirmed).kb.reason(facts: ["t"], rules: "r")
    assert closure.holds?(triple("EX.u1, EX.reaches, EX.u#{n + 1}")), "the rule of #{2 * n} premises fires"
    [Probe.new(closure.graph), out.kb.set("r").compiled[:rules].first.body]
  end

  def test_the_matcher_calls_no_deeper_for_more_premises
    few, many = [3, 300].map { |n| probe_of_a_match(n).then { |probe, premises| probe.depth_at_a_solution(premises) } }
    refute_nil few
    assert_equal few, many, "the call depth at a solution of 6 premises and of 600"
  end

  # A search that kept, for each premise it had passed, the binding, the premises and the atoms left as they
  # were there, held 11 KB for each of 1,200 premises, and twice that for each of twice as many.
  def test_the_matcher_holds_one_path_and_no_copy_of_it_for_each_premise
    probe, premises = probe_of_a_match(600)
    held = probe.bytes_held_at_a_solution(premises)
    assert_operator held, :<, 1_000 * premises.size, "less than a kilobyte for each of #{premises.size} premises"
  end

  # In a fiber, whose stack is a fraction of a thread's: before the matcher kept a stack of its own, a list of four
  # hundred members ended there in SystemStackError, as one of three thousand did on a thread's stack.
  def test_an_instance_with_a_thousand_premises_is_matched_and_the_closure_does_not_end_in_an_error
    n = 1000
    out = rules_load(*pinned_text("prp-spo2", "cls-int1"))
    assert out.effective, out.record[:why]
    lines = ["T(EX.p, OWL.propertyChainAxiom, Blank(:l1))", *L.call("l", (1..n).map { |i| "EX.p#{i}" }),
             "T(EX.C, OWL.intersectionOf, Blank(:m1))", *L.call("m", (1..n).map { |i| "EX.c#{i}" })] +
            (1..n).map { |i| "T(EX.u#{i}, EX.p#{i}, EX.u#{i + 1})" } + (1..n).map { |i| "T(EX.y, RDF.type, EX.c#{i})" }
    kb = out.kb.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed).kb
    closure = Fiber.new { kb.reason(facts: ["t"], rules: "r") }.resume
    assert closure.complete?
    assert closure.holds?(triple("EX.u1, EX.p, EX.u#{n + 1}")), "prp-spo2 along a thousand properties"
    assert closure.holds?(triple("EX.y, RDF.type, EX.C")), "cls-int1 over a thousand classes"
  end

  # --- after the first attack: what instances and conflicts hold -------------

  def all_disjoint(n)
    ["T(EX.d, RDF.type, OWL.AllDisjointClasses)", "T(EX.d, OWL.members, Blank(:l1))", *L.call("l", (1..n).map { |i| "EX.c#{i}" })] +
      (1..n).map { |i| "T(EX.z, RDF.type, EX.c#{i})" }
  end

  def has_key(classes, properties)
    (1..classes).map { |i| "T(EX.C#{i}, OWL.hasKey, Blank(:l1))" } + L.call("l", (1..properties).map { |i| "EX.p#{i}" })
  end

  # The engine as KnowledgeBase#reason builds it, kept in hand after it ran. Nothing a closure answers shows what
  # the engine held while it ran, so this one test reads the engine's own table of conflicts.
  def engine_after(lines)
    kb = RbontoTest.standard.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed).kb
    rules = kb.set("owl2_rl")
    datatypes = Rbonto::Datatypes.new(kb.set("rl_datatypes").compiled[:datatypes])
    facts = kb.set("t").compiled[:facts].map { |t, rank, node| [t, rank, Rbonto::Graph::Origin.declared(node: node, set: "t")] }
    engine = Rbonto::Engine.new(rules: rules.compiled[:rules], datatypes: datatypes, rule_rank: 0,
                                domains: rules.compiled[:domains].merge(rl_datatypes: datatypes.iris))
    [engine, engine.run(facts)]
  end

  def test_a_conflict_is_known_by_a_digest_of_its_premises_and_holds_none_of_their_text
    weigh = ->(x) { x.is_a?(Array) ? x.sum(&weigh) : x.to_s.bytesize }
    heaviest = [6, 24].map do |n|
      engine, result = engine_after(all_disjoint(n))
      keys = engine.instance_variable_get(:@conflicts).keys
      assert_equal [n * (n - 1) / 2, [2 * n + 4]], [keys.size, result.conflicts.map { |c| c.premises.size }.uniq]
      keys.map(&weigh).max
    end
    assert_operator heaviest[1] - heaviest[0], :<=, 4,
                    "a key over a list of 24 holds as many bytes as one over a list of 6, but for the digits in its instance's name"
  end

  def test_what_rule_instances_hold_is_counted_in_premises
    classes, n = 12, 20
    atoms = 2 * n + 3 # prp-key over n properties: a type and n values for each of two individuals, and the conclusion
    whole = reason(has_key(classes, n))
    assert whole.complete?
    assert_equal [classes, classes * atoms], whole.spent.values_at(:instances, :premises)
    capped = reason_with(has_key(classes, n), budget(max_premises: 5 * atoms + 1))
    refute capped.complete?
    assert_includes capped.incomplete, "rule instances capped at #{5 * atoms + 1} premises"
    assert_equal [5, 5 * atoms], capped.spent.values_at(:instances, :premises), "the instances that fit are built, and no other"
    assert_equal :unknown, capped.consistency
  end

  def test_what_conflicts_hold_is_counted_in_premises_and_a_closure_that_reaches_the_count_stops
    n = 8
    pairs = n * (n - 1) / 2
    each = 2 * n + 4 # the two types of EX.z, the two facts that name the list, and the list
    whole = reason(all_disjoint(n))
    assert_equal [pairs, [each]], [whole.conflicts.size, whole.conflicts.map { |c| c.premises.size }.uniq]
    assert_equal 2 * pairs + pairs * each, whole.spent[:premises], "two atoms for the instance of each pair, and the premises of each conflict"
    max = 2 * pairs + 3 * each + 1
    stopped = reason_with(all_disjoint(n), budget(max_premises: max))
    refute stopped.complete?
    assert_includes stopped.incomplete, "stopped at #{max} premises"
    assert_equal [4, 2 * pairs + 4 * each], [stopped.conflicts.size, stopped.spent[:premises]],
                 "three conflicts fit, and the one that passes the count is the last recorded"
    assert_equal :inconsistent, stopped.consistency
  end

  def test_a_conflict_found_when_rule_instances_have_used_the_count_up_is_not_lost
    n = 8
    pairs = n * (n - 1) / 2
    stopped = reason_with(all_disjoint(n), budget(max_premises: 2 * pairs))
    assert_includes stopped.incomplete, "stopped at #{2 * pairs} premises"
    assert_equal [pairs, 1], [stopped.spent[:instances], stopped.conflicts.size], "every instance fits, and the first conflict is kept"
    assert_equal :inconsistent, stopped.consistency
  end

  # --- after the first attack: a firing takes time with its premises, not with their product ---

  # How many times an array is compared with another by == while the block runs (a fact is an array). A count of
  # calls, not a clock.
  def comparisons
    count = 0
    trace = TracePoint.new(:c_call) { |tp| count += 1 if tp.method_id == :== && tp.self.is_a?(Array) }
    result = trace.enable { yield }
    [result, count]
  end

  def test_a_conclusion_is_looked_up_among_the_premises_of_its_firing_not_compared_with_each
    n = 60
    out = rules_load(*pinned_text("cls-int2"))
    assert out.effective, out.record[:why]
    lines = ["T(EX.C, OWL.intersectionOf, Blank(:l1))", *L.call("l", (1..n).map { |i| "EX.c#{i}" })] +
            (1..4).map { |i| "T(EX.y#{i}, RDF.type, EX.C)" }
    kb = out.kb.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed).kb
    closure, compared = comparisons { kb.reason(facts: ["t"], rules: "r") }
    assert closure.complete?
    assert_equal 4 * n, closure.graph.size - lines.size, "each of four individuals is in each of the #{n} classes"
    assert_operator compared, :<, n, "each of #{4 * n} conclusions compared with each of #{2 * n + 2} premises is #{4 * n * (2 * n + 2)}"
  end

  # --- after the first attack: what stands before List(...), and the names an instance makes ---

  def test_a_built_in_before_the_list_reads_only_what_an_atom_before_the_list_binds
    later = 'Rule("r", If(T(c, EX.all, x), Holds(:literal, v), List(x, c_k), T(c_k, EX.val, v)), Then(T(c, EX.sharedVal, v)))'
    never = 'Rule("r", If(T(c, EX.all, x), Holds(:literal, zz), List(x, c_k), T(c_k, EX.val, v)), Then(T(c, EX.sharedVal, v)))'
    { later => "v", never => "zz" }.each do |rule, name|
      out = rules_load(rule)
      assert_equal :refused, out.record[:outcome], rule
      assert_includes out.record[:why], "rule r: #{name} is read by a built-in before List(...) and bound by no atom before it"
    end
  end

  def test_a_built_in_whose_variable_is_bound_where_it_stands_is_accepted_and_the_rule_fires
    lines = ["T(EX.C, EX.all, Blank(:l1))", *L.call("l", %w[EX.A EX.B]), 'T(EX.A, EX.val, "v")', 'T(EX.B, EX.val, "v")',
             'T(EX.C, EX.wants, "v")']
    after = 'Rule("r", If(T(c, EX.all, x), List(x, c_k), T(c_k, EX.val, v), Holds(:literal, v)), Then(T(c, EX.sharedVal, v)))'
    before = 'Rule("r", If(T(c, EX.all, x), T(c, EX.wants, v), Holds(:literal, v), List(x, c_k), T(c_k, EX.val, v)), Then(T(c, EX.sharedVal, v)))'
    [after, before].each do |rule|
      out = rules_load(rule)
      assert out.effective, out.record[:why]
      closure = out.kb.load("t", text: facts_text(lines), grant: :confirmed).kb.reason(facts: ["t"], rules: "r")
      assert closure.holds?(triple('EX.C, EX.sharedVal, "v"')), rule
      assert closure.complete?
    end
  end

  CHAIN = ["T(EX.q, EX.chain, Blank(:l1))", *L.call("l", %w[EX.a EX.b]), "T(EX.x, EX.a, EX.y)", "T(EX.y, EX.b, EX.z)",
           "T(EX.other, EX.mark, EX.yes)"].freeze

  def test_a_variable_with_the_name_an_instance_gives_an_indexed_one_is_refused
    %w[u__1 u__2 u__10].each do |name|
      out = rules_load(%(Rule("r", If(T(p, EX.chain, x), List(x, p_k), T(u_k, p_k, u_k1), T(#{name}, EX.mark, EX.yes)), Then(T(u_1, p, u_n1)))))
      assert_equal :refused, out.record[:outcome]
      assert_includes out.record[:why], "rule r: #{name} is a name the instances of the rule give its indexed variables"
    end
  end

  # The same rule with the variable named otherwise; and with the name kept but bound before the list, where it
  # is a term in every instance and meets no variable of the instance.
  def test_a_variable_no_instance_could_take_for_its_own_is_accepted_and_the_rule_fires
    renamed = 'Rule("r", If(T(p, EX.chain, x), List(x, p_k), T(u_k, p_k, u_k1), T(w, EX.mark, EX.yes)), Then(T(u_1, p, u_n1)))'
    bound = 'Rule("r", If(T(p, EX.chain, x), T(u__2, EX.mark, EX.yes), List(x, p_k), T(u_k, p_k, u_k1), T(u__2, EX.mark, EX.yes)), ' \
            "Then(T(u_1, p, u_n1)))"
    [renamed, bound].each do |rule|
      out = rules_load(rule)
      assert out.effective, out.record[:why]
      closure = out.kb.load("t", text: facts_text(CHAIN), grant: :confirmed).kb.reason(facts: ["t"], rules: "r")
      assert closure.holds?(triple("EX.x, EX.q, EX.z")), rule
      assert closure.complete?
    end
  end
end
