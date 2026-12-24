# frozen_string_literal: true

require_relative "test_helper"

# Author's tests of the bounds (slice 2, step 1): the four findings the slice-1 run queued, each with a case that
# fails on the commit before its correction, and the counts of the budget. The allocation figures are counts of
# objects, not seconds: on the commit before the corrections the same inputs allocate 62 million objects
# (the branching list cell) and 64 million (the 240 members).
class TestBounds < Minitest::Test
  include RbontoTest
  L = RbontoTest.method(:list_lines)

  def rules_load(*rules)
    text = (["Evolve(deny: :all)", %(Prefix(:EX, "#{EX}"))] + rules).join("\n")
    RbontoTest.standard.load("r", text: text, role: :rules, grant: :confirmed)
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

  def test_the_value_tests_of_the_datatype_schemas_are_work_too
    lines = (1..60).map { |i| %(T(EX.a, EX.p, Literal("v#{i}", IRI("http://example.org/unknown")))) }
    whole = reason(lines)
    assert whole.complete?
    stopped = reason_with(lines, budget(max_work: whole.spent[:work] / 2))
    refute stopped.complete?
    assert(stopped.incomplete.any? { |m| m.include?("steps of work") })
  end

  # --- finding 3: reading lists stays within the budget ----------------------

  def test_a_cell_with_many_firsts_and_rests_is_read_without_building_their_product
    fan = 2000
    lines = ["T(EX.C, OWL.unionOf, Blank(:n))"] + (1..fan).map { |i| "T(Blank(:n), RDF.first, EX.m#{i})" } +
            (1..fan).map { |i| "T(Blank(:n), RDF.rest, Blank(:r#{i}))" }
    closure, objects = allocated { reason_with(lines, budget(max_list_length: 20, max_list_readings: 4)) }
    refute closure.complete?
    assert(closure.incomplete.any? { |m| m.include?("not read to its end") })
    assert_operator objects, :<, 20_000_000, "the walk allocates with the cells it visits, not with firsts x rests"
  end

  def test_branching_lists_give_the_same_readings_in_the_same_order
    lines = ["T(EX.C, OWL.unionOf, Blank(:n1))", "T(Blank(:n1), RDF.first, EX.A)", "T(Blank(:n1), RDF.first, EX.B)",
             "T(Blank(:n1), RDF.rest, Blank(:n2))", "T(Blank(:n1), RDF.rest, RDF.nil)", "T(Blank(:n2), RDF.first, EX.D)",
             "T(Blank(:n2), RDF.rest, RDF.nil)", "T(EX.a, RDF.type, EX.A)", "T(EX.b, RDF.type, EX.B)", "T(EX.d, RDF.type, EX.D)"]
    closure = reason(lines)
    assert closure.complete?
    %w[a b d].each { |x| assert closure.holds?(triple("EX.#{x}, RDF.type, EX.C")), x }
    members = closure.graph.triples.select { |t| t[1] == Rbonto::NS::RDFS + "subClassOf" && t[2] == ex("C") }.map(&:first)
    assert_equal [ex("A"), ex("B"), ex("D")].sort, (members & [ex("A"), ex("B"), ex("D")]).sort, "scm-uni over the four readings"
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
  end

  def test_a_pair_rule_still_finds_its_conflict
    closure = reason(all_different(12) + ["T(EX.i3, OWL.sameAs, EX.i9)"])
    conflict = closure.conflicts.find { |c| c.rule == "eq-diff2" }
    assert conflict
    assert_match(/\Aeq-diff2 \h{16} \(12 members, i=3, j=9\)\z/, conflict.via)
  end

  def test_more_instances_than_the_budget_holds_leave_the_closure_incomplete
    closure = reason_with(all_different(40), budget(max_instances: 100))
    refute closure.complete?
    assert_includes closure.incomplete, "rule instances capped at 100"
    assert_operator closure.spent[:instances], :<=, 100
    assert_equal :unknown, closure.consistency
  end

  # --- the budget is counts --------------------------------------------------

  def test_the_four_counts_of_slice_1_still_make_a_budget
    b = Rbonto::Engine::Budget.new(max_facts: 20, max_iterations: 100, max_list_length: 100, max_list_readings: 4)
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_work, b.max_work
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_instances, b.max_instances
    assert_equal Rbonto::Engine::DEFAULT_BUDGET.max_conflicts, b.max_conflicts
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
    assert_equal %i[facts conflicts instances rounds work], closure.spent.keys
    assert_equal closure.graph.size, closure.spent[:facts]
  end
end
