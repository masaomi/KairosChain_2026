# frozen_string_literal: true

require_relative "test_helper"

# Author's tests of provenance: `why` walks a conclusion back to declarations,
# naming each rule's table, set, digest, change rule and whether the set is a
# pinned one; the meta graph answers the same walk with the same query atoms.
class TestProvenance < Minitest::Test
  include RbontoTest
  RB = Rbonto::NS::RB

  def chain
    reason(["T(EX.Finger, RDFS.subClassOf, EX.Digit)", "T(EX.Digit, RDFS.subClassOf, EX.Part)",
            "T(EX.f1, RDF.type, EX.Finger, status: :provisional)"])
  end

  def test_why_walks_down_to_declarations_with_their_spans
    why = chain.why(triple("EX.f1, RDF.type, EX.Part"))
    assert_equal :provisional, why[:status]
    d = why[:derived]
    assert_equal "cax-sco", d[:rule]
    assert_equal "OWL 2 Profiles, Table 7", d[:table]
    assert_equal "owl2_rl", d[:rule_set]
    assert d[:pinned]
    assert_equal RbontoTest.standard.set("owl2_rl").digest, d[:rule_set_digest]
    leaves = []
    walk = lambda do |node|
      leaves << node if node[:declared] && !node[:derived]
      Array(node.dig(:derived, :premises)).each { |p| walk.call(p) }
    end
    walk.call(why)
    assert_equal 3, leaves.size
    assert(leaves.all? { |l| l[:declared][:at].start_with?("t.rb:") })
  end

  def test_a_lookalike_rule_set_is_not_pinned
    rule = RbontoTest.standard.set("owl2_rl").nodes.find { |n| n.head == :Rule && n.args.first == "cax-sco" }
    kb = RbontoTest.standard.load("lookalike", text: "Evolve(deny: :all)\n#{rule}", role: :rules, grant: :confirmed).kb
    closure = reason(["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.a, RDF.type, EX.C)"], kb: kb, rules: "lookalike")
    d = closure.why(triple("EX.a, RDF.type, EX.D"))[:derived]
    assert_equal "OWL 2 Profiles, Table 7", d[:table], "the label is copied"
    assert_equal false, d[:pinned], "but the set is not the pinned one"
  end

  def test_query_answers_carry_status
    answers = chain.query(%(Prefix(:EX, "#{EX}")\nT(x, RDF.type, EX.Part)))
    assert_equal [ex("f1")], answers.map { |a| a.binding[:x] }
    assert_equal [[triple("EX.f1, RDF.type, EX.Part"), :provisional, :derived]], answers.first.facts
  end

  # The handoff's worked example: from a conclusion to the rule that produced
  # it, to that rule's W3C table and its set's change rule, with one query.
  def test_the_meta_graph_answers_the_walk_with_the_same_atoms
    closure = chain
    size = closure.graph.size
    meta = closure.meta
    answers = meta.query(<<~Q)
      Prefix(:EX, "#{EX}")
      T(f, RB.subject, EX.f1)
      T(f, RB.object, EX.Part)
      T(f, RB.derivedBy, r)
      T(r, RB.table, table)
      T(r, RB.inSet, s)
      T(s, RB.changeRule, rule)
      T(f, RB.status, status)
    Q
    assert_equal 1, answers.size
    b = answers.first.binding
    assert_equal "#{RB}rule/owl2_rl/cax-sco", b[:r]
    assert_equal "OWL 2 Profiles, Table 7", b[:table].lexical
    assert_equal "Evolve(deny: :all)", b[:rule].lexical
    assert_equal "provisional", b[:status].lexical
    assert_equal size, closure.graph.size, "describing a closure does not change it"
  end

  def test_the_meta_graph_holds_every_rule_and_conflict
    closure = reason(["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)", "T(EX.a, RDF.type, EX.D)"])
    meta = closure.meta
    assert_equal 78, meta.query("T(r, RDF.type, RB.Rule)").size
    conflicts = meta.query("T(c, RDF.type, RB.Conflict)\nT(c, RB.derivedBy, r)")
    assert_includes conflicts.map { |a| a.binding[:r] }, "#{RB}rule/owl2_rl/cax-dw"
  end

  def test_why_for_a_conflict
    closure = reason(["T(EX.a, RDF.type, OWL.Nothing)"])
    c = closure.conflicts.find { |x| x.rule == "cls-nothing2" }
    w = closure.why_conflict(c)
    assert_equal "cls-nothing2", w[:conflict]
    assert_equal "OWL 2 Profiles, Table 6", w[:derived][:table]
    assert_equal 1, w[:derived][:premises].size
  end
  def test_a_query_with_more_answers_than_its_limit_is_refused
    closure = reason(["T(EX.a, EX.p, EX.b)", "T(EX.c, EX.p, EX.d)"])
    assert_raises(Rbonto::QueryLimitError) { closure.query(%(Prefix(:EX, "#{EX}")\nT(x, EX.p, y)), limit: 1) }
    assert_equal 2, closure.query(%(Prefix(:EX, "#{EX}")\nT(x, EX.p, y)), limit: 2).size
  end
end
