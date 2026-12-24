# frozen_string_literal: true

require_relative "test_helper"

# Author's tests of the engine: purity (slice 1 exit (d)), the status
# algebra of INV-2, conflicts that do not stop reasoning, lists that appear
# during the fixed point, and closures that stop at their budget.
class TestEngine < Minitest::Test
  include RbontoTest
  L = RbontoTest.method(:list_lines)

  def snapshot(closure)
    facts = closure.graph.triples.map { |t| [t, closure.status(t), closure.graph.origin(t).rule] }
    [facts, closure.conflicts.map { |c| [c.rule, c.premises, c.rank] }, closure.why(closure.graph.triples.last)]
  end

  def test_the_same_nodes_give_the_same_result
    lines = ["T(EX.p, RDF.type, OWL.TransitiveProperty)", "T(EX.a, EX.p, EX.b)", "T(EX.b, EX.p, EX.c)",
             "T(EX.c, EX.p, EX.d)", "T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)",
             "T(EX.a, RDF.type, EX.D)", "T(EX.C, OWL.intersectionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E])]
    first = snapshot(reason(lines))
    second = snapshot(reason(lines))
    assert_equal first, second
  end

  def test_a_conclusion_is_as_strong_as_its_weakest_premise
    closure = reason(["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.a, RDF.type, EX.C, status: :provisional)"])
    assert_equal :provisional, closure.status(triple("EX.a, RDF.type, EX.D"))
  end

  def test_the_best_derivation_wins_and_strengthening_propagates
    lines = ["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.D, RDFS.subClassOf, EX.E)",
             "T(EX.a, RDF.type, EX.C, status: :contested)", "T(EX.a, RDF.type, EX.B)", "T(EX.B, RDFS.subClassOf, EX.D)"]
    closure = reason(lines)
    assert_equal :confirmed, closure.status(triple("EX.a, RDF.type, EX.D"))
    assert_equal :confirmed, closure.status(triple("EX.a, RDF.type, EX.E"))
  end

  def test_a_declared_fact_also_derived_keeps_both_origins
    closure = reason(["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.a, RDF.type, EX.C)",
                      "T(EX.a, RDF.type, EX.D, status: :contested)"])
    t = triple("EX.a, RDF.type, EX.D")
    assert_equal :confirmed, closure.status(t)
    why = closure.why(t)
    assert why[:declared]
    assert_equal "cax-sco", why[:derived][:rule]
  end

  def test_a_conflict_is_recorded_and_reasoning_continues
    closure = reason(["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)",
                      "T(EX.a, RDF.type, EX.D, status: :provisional)", "T(EX.D, RDFS.subClassOf, EX.E)"])
    conflict = closure.conflicts.find { |c| c.rule == "cax-dw" }
    assert conflict
    assert_equal :provisional, closure.conflict_status(conflict)
    assert closure.holds?(triple("EX.a, RDF.type, EX.E"))
    assert_equal false, closure.conflict_free?
  end

  def test_a_list_that_appears_during_the_fixed_point_is_read
    lines = ["T(EX.C, OWL.intersectionOf, EX.L)", "T(EX.L, OWL.sameAs, Blank(:l1))", *L.call("l", %w[EX.D EX.E]),
             "T(EX.a, RDF.type, EX.D)", "T(EX.a, RDF.type, EX.E)"]
    closure = reason(lines)
    assert closure.holds?(triple("EX.a, RDF.type, EX.C")), "cls-int1 over a list reached through sameAs"
  end

  def test_a_cyclic_list_ends_and_is_reported
    lines = ["T(EX.C, OWL.intersectionOf, Blank(:l1))", "T(Blank(:l1), RDF.first, EX.D)",
             "T(Blank(:l1), RDF.rest, Blank(:l1))", "T(EX.a, RDF.type, EX.D)"]
    closure = reason(lines)
    refute closure.holds?(triple("EX.a, RDF.type, EX.C"))
    assert closure.diagnostics.key?(:ill_formed_lists)
  end

  def test_branching_lists_stop_at_the_reading_cap_and_say_so
    nodes = (1..6).flat_map do |i|
      ["T(Blank(:n#{i}), RDF.first, EX.D)", "T(Blank(:n#{i}), RDF.rest, Blank(:n#{i + 1}))",
       "T(Blank(:n#{i}), RDF.rest, Blank(:m#{i + 1}))", "T(Blank(:m#{i + 1}), RDF.first, EX.D)",
       "T(Blank(:m#{i + 1}), RDF.rest, Blank(:n#{i + 2}))"]
    end
    closure = reason(["T(EX.C, OWL.unionOf, Blank(:n1))", *nodes, "T(Blank(:n7), RDF.first, EX.D)",
                      "T(Blank(:n7), RDF.rest, RDF.nil)", "T(Blank(:n8), RDF.first, EX.D)", "T(Blank(:n8), RDF.rest, RDF.nil)"])
    refute closure.complete?
    assert(closure.incomplete.any? { |m| m.include?("list readings capped") })
  end

  def test_a_closure_stopped_by_its_budget_is_never_conflict_free_or_complete
    out = RbontoTest.standard.load("t", text: facts_text(["T(EX.a, EX.p, EX.b)"]), grant: :confirmed)
    budget = Rbonto::Engine::Budget.new(max_facts: 20, max_iterations: 100, max_list_length: 100, max_list_readings: 4)
    closure = out.kb.reason(facts: ["t"], budget: budget)
    refute closure.complete?
    assert_equal :unknown, closure.consistency
    refute closure.conflict_free?
    assert(closure.incomplete.any? { |m| m.include?("stopped at 20 facts") })
  end

  def test_a_complete_closure_without_conflicts_is_conflict_free
    closure = reason(["T(EX.a, EX.p, EX.b)"])
    assert closure.complete?
    assert_equal true, closure.conflict_free?
  end
  def budget(**over)
    Rbonto::Engine::Budget.new(**Rbonto::Engine::DEFAULT_BUDGET.to_h.merge(over))
  end

  def reason_with(lines, budget)
    out = RbontoTest.standard.load("t", text: facts_text(lines), source: "t.rb", grant: :confirmed)
    out.kb.reason(facts: ["t"], budget: budget)
  end

  def test_blank_nodes_of_two_sets_never_merge
    kb = RbontoTest.standard
    a = facts_text(["T(EX.C, OWL.intersectionOf, Blank(:l1))", "T(Blank(:l1), RDF.first, EX.D)",
                    "T(Blank(:l1), RDF.rest, RDF.nil)", "T(EX.x, RDF.type, EX.C)"])
    b = facts_text(["T(Blank(:l1), RDF.first, EX.Z)", "T(Blank(:l1), RDF.rest, RDF.nil)"])
    kb = kb.load("a", text: a, grant: :confirmed).kb.load("b", text: b, grant: :confirmed).kb
    closure = kb.reason(facts: %w[a b])
    assert closure.holds?(triple("EX.x, RDF.type, EX.D"))
    refute closure.holds?(triple("EX.x, RDF.type, EX.Z")), "the other set's Blank(:l1) is another node"
  end

  def test_a_list_longer_than_the_budget_leaves_the_closure_incomplete
    closure = reason_with(["T(EX.C, OWL.unionOf, Blank(:l1))", *L.call("l", %w[EX.A EX.B EX.D EX.E EX.F])],
                          budget(max_list_length: 3))
    refute closure.complete?
    assert(closure.incomplete.any? { |m| m.include?("not read to its end") })
    assert_equal :unknown, closure.consistency
    refute closure.conflict_free?
  end

  def test_the_fact_budget_stops_a_rule_in_the_middle
    lines = (1..30).map { |i| %(T(EX.a, EX.p, Literal("#{i}", XSD.integer))) }
    closure = reason_with(lines, budget(max_facts: 100))
    refute closure.complete?
    assert_operator closure.graph.size, :<=, 101
  end

  def test_a_dangling_branching_list_ends_quickly
    nodes = (1..40).flat_map do |i|
      ["T(Blank(:n#{i}), RDF.first, EX.A)", "T(Blank(:n#{i}), RDF.first, EX.B)", "T(Blank(:n#{i}), RDF.rest, Blank(:n#{i + 1}))"]
    end
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    closure = reason_with(["T(EX.C, OWL.unionOf, Blank(:n1))", *nodes], budget(max_list_length: 50, max_list_readings: 4))
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0, :<, 30
    refute closure.complete?
  end

  def test_a_finished_closure_is_a_value
    closure = reason(["T(EX.a, EX.p, EX.b)"])
    assert_raises(FrozenError) { closure.graph.match(nil, nil, nil) << [1, 2, 3] }
  end
  def test_the_stronger_declaration_is_the_one_kept
    closure = reason(["T(EX.a, EX.p, EX.b, status: :contested)", "T(EX.a, EX.p, EX.b)"])
    why = closure.why(triple("EX.a, EX.p, EX.b"))
    assert_equal :confirmed, why[:status]
    assert_equal "T(EX.a, EX.p, EX.b)", why[:declared][:node]
  end
end
