# frozen_string_literal: true

require_relative "test_helper"

# Author's tests of the library's word for a complete closure in which no conflict was found (design S2-5, and
# the fourth amendment of v0.7): `Closure#consistency` answers :conflict_free where it answered :consistent, and
# the word claims no consistency under OWL. They stand here and not in test_engine.rb, which is kept as the base
# has it but for the word.
class TestWord < Minitest::Test
  include RbontoTest

  def test_a_complete_closure_without_a_conflict_answers_conflict_free
    closure = reason(["T(EX.a, EX.p, EX.b)"])
    assert closure.complete?
    assert_empty closure.conflicts
    assert_equal :conflict_free, closure.consistency
    assert_equal true, closure.conflict_free?
  end

  def test_a_closure_in_which_a_conflict_was_found_answers_inconsistent
    closure = reason(["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)", "T(EX.a, RDF.type, EX.D)"])
    assert_equal ["cax-dw"], closure.conflicts.map(&:rule)
    assert_equal :inconsistent, closure.consistency
    assert_equal false, closure.conflict_free?
  end

  def test_a_closure_that_stopped_before_its_fixed_point_answers_unknown
    out = RbontoTest.standard.load("t", text: facts_text(["T(EX.a, EX.p, EX.b)"]), grant: :confirmed)
    budget = Rbonto::Engine::Budget.new(**Rbonto::Engine::DEFAULT_BUDGET.to_h.merge(max_facts: 20))
    closure = out.kb.reason(facts: ["t"], budget: budget)
    refute closure.complete?
    assert_empty closure.conflicts
    assert_equal :unknown, closure.consistency
    assert_equal false, closure.conflict_free?
  end

  def test_the_three_answers_are_the_only_ones_and_none_claims_consistency
    closure = reason(["T(EX.a, EX.p, EX.b)"])
    assert_nil closure.consistent?, "the old name is kept and never answers true"
    with_conflict = reason(["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)", "T(EX.a, RDF.type, EX.D)"])
    assert_equal false, with_conflict.consistent?
    refute_equal :consistent, closure.consistency
  end

  # OWL 2 Conformance gives SubClassOf(owl:Thing owl:Nothing) as its inconsistent ontology. While no individual
  # is named, no rule of the 78 concludes false from it: the closure is complete and holds no conflict, and
  # that is all the word says of it.
  def test_conflict_free_is_said_of_a_set_that_is_inconsistent_under_owl
    alone = reason(["T(OWL.Thing, RDFS.subClassOf, OWL.Nothing)"])
    assert alone.complete?
    assert_equal :conflict_free, alone.consistency
    with_one = reason(["T(OWL.Thing, RDFS.subClassOf, OWL.Nothing)", "T(EX.a, RDF.type, OWL.Thing)"])
    assert_equal :inconsistent, with_one.consistency
    assert_equal ["cls-nothing2"], with_one.conflicts.map(&:rule).uniq
  end
end
