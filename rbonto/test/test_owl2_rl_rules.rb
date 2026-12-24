# frozen_string_literal: true

require_relative "test_helper"

# Slice 1 exit (a), author's test: each of the 78 rules fires from DSL input.
# With the whole pinned set, the rule's firing is counted and its conclusion
# (or conflict) is present. With a set holding that rule alone, `why` traces
# the conclusion to the rule, its W3C table and its set's change rule.
class TestOwl2RlRules < Minitest::Test
  include RbontoTest

  L = RbontoTest.method(:list_lines)
  NNI = "XSD.nonNegativeInteger"

  # rule id => [declared facts, expected conclusion ("s, p, o") or :conflict]
  CASES = {
    "eq-ref" => [["T(EX.a, EX.p, EX.b)"], "EX.a, OWL.sameAs, EX.a"],
    "eq-sym" => [["T(EX.a, OWL.sameAs, EX.b)"], "EX.b, OWL.sameAs, EX.a"],
    "eq-trans" => [["T(EX.a, OWL.sameAs, EX.b)", "T(EX.b, OWL.sameAs, EX.c)"], "EX.a, OWL.sameAs, EX.c"],
    "eq-rep-s" => [["T(EX.a, OWL.sameAs, EX.b)", "T(EX.a, EX.p, EX.c)"], "EX.b, EX.p, EX.c"],
    "eq-rep-p" => [["T(EX.p, OWL.sameAs, EX.q)", "T(EX.a, EX.p, EX.c)"], "EX.a, EX.q, EX.c"],
    "eq-rep-o" => [["T(EX.c, OWL.sameAs, EX.d)", "T(EX.a, EX.p, EX.c)"], "EX.a, EX.p, EX.d"],
    "eq-diff1" => [["T(EX.a, OWL.sameAs, EX.b)", "T(EX.a, OWL.differentFrom, EX.b)"], :conflict],
    "eq-diff2" => [["T(EX.x, RDF.type, OWL.AllDifferent)", "T(EX.x, OWL.members, Blank(:l1))",
                    *L.call("l", %w[EX.a EX.b EX.c]), "T(EX.a, OWL.sameAs, EX.c)"], :conflict],
    "eq-diff3" => [["T(EX.x, RDF.type, OWL.AllDifferent)", "T(EX.x, OWL.distinctMembers, Blank(:l1))",
                    *L.call("l", %w[EX.a EX.b]), "T(EX.a, OWL.sameAs, EX.b)"], :conflict],
    "prp-ap" => [["T(EX.a, EX.p, EX.b)"], "RDFS.label, RDF.type, OWL.AnnotationProperty"],
    "prp-dom" => [["T(EX.p, RDFS.domain, EX.C)", "T(EX.a, EX.p, EX.b)"], "EX.a, RDF.type, EX.C"],
    "prp-rng" => [["T(EX.p, RDFS.range, EX.C)", "T(EX.a, EX.p, EX.b)"], "EX.b, RDF.type, EX.C"],
    "prp-fp" => [["T(EX.p, RDF.type, OWL.FunctionalProperty)", "T(EX.a, EX.p, EX.b)", "T(EX.a, EX.p, EX.c)"],
                 "EX.b, OWL.sameAs, EX.c"],
    "prp-ifp" => [["T(EX.p, RDF.type, OWL.InverseFunctionalProperty)", "T(EX.a, EX.p, EX.c)", "T(EX.b, EX.p, EX.c)"],
                  "EX.a, OWL.sameAs, EX.b"],
    "prp-irp" => [["T(EX.p, RDF.type, OWL.IrreflexiveProperty)", "T(EX.a, EX.p, EX.a)"], :conflict],
    "prp-symp" => [["T(EX.p, RDF.type, OWL.SymmetricProperty)", "T(EX.a, EX.p, EX.b)"], "EX.b, EX.p, EX.a"],
    "prp-asyp" => [["T(EX.p, RDF.type, OWL.AsymmetricProperty)", "T(EX.a, EX.p, EX.b)", "T(EX.b, EX.p, EX.a)"],
                   :conflict],
    "prp-trp" => [["T(EX.p, RDF.type, OWL.TransitiveProperty)", "T(EX.a, EX.p, EX.b)", "T(EX.b, EX.p, EX.c)"],
                  "EX.a, EX.p, EX.c"],
    "prp-spo1" => [["T(EX.p, RDFS.subPropertyOf, EX.q)", "T(EX.a, EX.p, EX.b)"], "EX.a, EX.q, EX.b"],
    "prp-spo2" => [["T(EX.p, OWL.propertyChainAxiom, Blank(:l1))", *L.call("l", %w[EX.q EX.r EX.s]),
                    "T(EX.a, EX.q, EX.b)", "T(EX.b, EX.r, EX.c)", "T(EX.c, EX.s, EX.d)"], "EX.a, EX.p, EX.d"],
    "prp-eqp1" => [["T(EX.p, OWL.equivalentProperty, EX.q)", "T(EX.a, EX.p, EX.b)"], "EX.a, EX.q, EX.b"],
    "prp-eqp2" => [["T(EX.p, OWL.equivalentProperty, EX.q)", "T(EX.a, EX.q, EX.b)"], "EX.a, EX.p, EX.b"],
    "prp-pdw" => [["T(EX.p, OWL.propertyDisjointWith, EX.q)", "T(EX.a, EX.p, EX.b)", "T(EX.a, EX.q, EX.b)"],
                  :conflict],
    "prp-adp" => [["T(EX.x, RDF.type, OWL.AllDisjointProperties)", "T(EX.x, OWL.members, Blank(:l1))",
                   *L.call("l", %w[EX.p EX.q]), "T(EX.a, EX.p, EX.b)", "T(EX.a, EX.q, EX.b)"], :conflict],
    "prp-inv1" => [["T(EX.p, OWL.inverseOf, EX.q)", "T(EX.a, EX.p, EX.b)"], "EX.b, EX.q, EX.a"],
    "prp-inv2" => [["T(EX.p, OWL.inverseOf, EX.q)", "T(EX.a, EX.q, EX.b)"], "EX.b, EX.p, EX.a"],
    "prp-key" => [["T(EX.C, OWL.hasKey, Blank(:l1))", *L.call("l", %w[EX.k EX.m]), "T(EX.a, RDF.type, EX.C)",
                   "T(EX.b, RDF.type, EX.C)", "T(EX.a, EX.k, EX.v)", "T(EX.b, EX.k, EX.v)", "T(EX.a, EX.m, EX.w)",
                   "T(EX.b, EX.m, EX.w)"], "EX.a, OWL.sameAs, EX.b"],
    "prp-npa1" => [["T(EX.n, OWL.sourceIndividual, EX.a)", "T(EX.n, OWL.assertionProperty, EX.p)",
                    "T(EX.n, OWL.targetIndividual, EX.b)", "T(EX.a, EX.p, EX.b)"], :conflict],
    "prp-npa2" => [["T(EX.n, OWL.sourceIndividual, EX.a)", "T(EX.n, OWL.assertionProperty, EX.p)",
                    %(T(EX.n, OWL.targetValue, "v")), %(T(EX.a, EX.p, "v"))], :conflict],
    "cls-thing" => [["T(EX.a, EX.p, EX.b)"], "OWL.Thing, RDF.type, OWL.Class"],
    "cls-nothing1" => [["T(EX.a, EX.p, EX.b)"], "OWL.Nothing, RDF.type, OWL.Class"],
    "cls-nothing2" => [["T(EX.a, RDF.type, OWL.Nothing)"], :conflict],
    "cls-int1" => [["T(EX.C, OWL.intersectionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E]),
                    "T(EX.a, RDF.type, EX.D)", "T(EX.a, RDF.type, EX.E)"], "EX.a, RDF.type, EX.C"],
    "cls-int2" => [["T(EX.C, OWL.intersectionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E]),
                    "T(EX.a, RDF.type, EX.C)"], "EX.a, RDF.type, EX.E"],
    "cls-uni" => [["T(EX.C, OWL.unionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E]), "T(EX.a, RDF.type, EX.E)"],
                  "EX.a, RDF.type, EX.C"],
    "cls-com" => [["T(EX.C, OWL.complementOf, EX.D)", "T(EX.a, RDF.type, EX.C)", "T(EX.a, RDF.type, EX.D)"],
                  :conflict],
    "cls-svf1" => [["T(EX.R, OWL.someValuesFrom, EX.D)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, EX.p, EX.b)",
                    "T(EX.b, RDF.type, EX.D)"], "EX.a, RDF.type, EX.R"],
    "cls-svf2" => [["T(EX.R, OWL.someValuesFrom, OWL.Thing)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, EX.p, EX.b)"],
                   "EX.a, RDF.type, EX.R"],
    "cls-avf" => [["T(EX.R, OWL.allValuesFrom, EX.D)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, RDF.type, EX.R)",
                   "T(EX.a, EX.p, EX.b)"], "EX.b, RDF.type, EX.D"],
    "cls-hv1" => [["T(EX.R, OWL.hasValue, EX.v)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, RDF.type, EX.R)"],
                  "EX.a, EX.p, EX.v"],
    "cls-hv2" => [["T(EX.R, OWL.hasValue, EX.v)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, EX.p, EX.v)"],
                  "EX.a, RDF.type, EX.R"],
    "cls-maxc1" => [[%(T(EX.R, OWL.maxCardinality, Literal("0", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                     "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)"], :conflict],
    "cls-maxc2" => [[%(T(EX.R, OWL.maxCardinality, Literal("1", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                     "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)", "T(EX.a, EX.p, EX.c)"], "EX.b, OWL.sameAs, EX.c"],
    "cls-maxqc1" => [[%(T(EX.R, OWL.maxQualifiedCardinality, Literal("0", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                      "T(EX.R, OWL.onClass, EX.D)", "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)",
                      "T(EX.b, RDF.type, EX.D)"], :conflict],
    "cls-maxqc2" => [[%(T(EX.R, OWL.maxQualifiedCardinality, Literal("0", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                      "T(EX.R, OWL.onClass, OWL.Thing)", "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)"], :conflict],
    "cls-maxqc3" => [[%(T(EX.R, OWL.maxQualifiedCardinality, Literal("1", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                      "T(EX.R, OWL.onClass, EX.D)", "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)",
                      "T(EX.b, RDF.type, EX.D)", "T(EX.a, EX.p, EX.c)", "T(EX.c, RDF.type, EX.D)"],
                     "EX.b, OWL.sameAs, EX.c"],
    "cls-maxqc4" => [[%(T(EX.R, OWL.maxQualifiedCardinality, Literal("1", #{NNI}))), "T(EX.R, OWL.onProperty, EX.p)",
                      "T(EX.R, OWL.onClass, OWL.Thing)", "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)",
                      "T(EX.a, EX.p, EX.c)"], "EX.b, OWL.sameAs, EX.c"],
    "cls-oo" => [["T(EX.C, OWL.oneOf, Blank(:l1))", *L.call("l", %w[EX.a EX.b])], "EX.b, RDF.type, EX.C"],
    "cax-sco" => [["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.a, RDF.type, EX.C)"], "EX.a, RDF.type, EX.D"],
    "cax-eqc1" => [["T(EX.C, OWL.equivalentClass, EX.D)", "T(EX.a, RDF.type, EX.C)"], "EX.a, RDF.type, EX.D"],
    "cax-eqc2" => [["T(EX.C, OWL.equivalentClass, EX.D)", "T(EX.a, RDF.type, EX.D)"], "EX.a, RDF.type, EX.C"],
    "cax-dw" => [["T(EX.C, OWL.disjointWith, EX.D)", "T(EX.a, RDF.type, EX.C)", "T(EX.a, RDF.type, EX.D)"], :conflict],
    "cax-adc" => [["T(EX.x, RDF.type, OWL.AllDisjointClasses)", "T(EX.x, OWL.members, Blank(:l1))",
                   *L.call("l", %w[EX.C EX.D EX.E]), "T(EX.a, RDF.type, EX.D)", "T(EX.a, RDF.type, EX.E)"], :conflict],
    "dt-type1" => [["T(EX.a, EX.p, EX.b)"], "XSD.integer, RDF.type, RDFS.Datatype"],
    "dt-type2" => [[%(T(EX.a, EX.p, Literal("5", XSD.int)))], %(Literal("5", XSD.int), RDF.type, XSD.integer)],
    "dt-eq" => [[%(T(EX.a, EX.p, Literal("1", XSD.integer))), %(T(EX.a, EX.q, Literal("1.0", XSD.decimal)))],
                %(Literal("1", XSD.integer), OWL.sameAs, Literal("1.0", XSD.decimal))],
    "dt-diff" => [[%(T(EX.a, EX.p, Literal("1", XSD.integer))), %(T(EX.a, EX.q, Literal("2", XSD.integer)))],
                  %(Literal("1", XSD.integer), OWL.differentFrom, Literal("2", XSD.integer))],
    "dt-not-type" => [[%(T(Literal("1.5", XSD.decimal), RDF.type, XSD.integer))], :conflict],
    "scm-cls" => [["T(EX.C, RDF.type, OWL.Class)"], "OWL.Nothing, RDFS.subClassOf, EX.C"],
    "scm-sco" => [["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.D, RDFS.subClassOf, EX.E)"], "EX.C, RDFS.subClassOf, EX.E"],
    "scm-eqc1" => [["T(EX.C, OWL.equivalentClass, EX.D)"], "EX.D, RDFS.subClassOf, EX.C"],
    "scm-eqc2" => [["T(EX.C, RDFS.subClassOf, EX.D)", "T(EX.D, RDFS.subClassOf, EX.C)"],
                   "EX.C, OWL.equivalentClass, EX.D"],
    "scm-op" => [["T(EX.p, RDF.type, OWL.ObjectProperty)"], "EX.p, OWL.equivalentProperty, EX.p"],
    "scm-dp" => [["T(EX.p, RDF.type, OWL.DatatypeProperty)"], "EX.p, RDFS.subPropertyOf, EX.p"],
    "scm-spo" => [["T(EX.p, RDFS.subPropertyOf, EX.q)", "T(EX.q, RDFS.subPropertyOf, EX.r)"],
                  "EX.p, RDFS.subPropertyOf, EX.r"],
    "scm-eqp1" => [["T(EX.p, OWL.equivalentProperty, EX.q)"], "EX.q, RDFS.subPropertyOf, EX.p"],
    "scm-eqp2" => [["T(EX.p, RDFS.subPropertyOf, EX.q)", "T(EX.q, RDFS.subPropertyOf, EX.p)"],
                   "EX.p, OWL.equivalentProperty, EX.q"],
    "scm-dom1" => [["T(EX.p, RDFS.domain, EX.C)", "T(EX.C, RDFS.subClassOf, EX.D)"], "EX.p, RDFS.domain, EX.D"],
    "scm-dom2" => [["T(EX.q, RDFS.domain, EX.C)", "T(EX.p, RDFS.subPropertyOf, EX.q)"], "EX.p, RDFS.domain, EX.C"],
    "scm-rng1" => [["T(EX.p, RDFS.range, EX.C)", "T(EX.C, RDFS.subClassOf, EX.D)"], "EX.p, RDFS.range, EX.D"],
    "scm-rng2" => [["T(EX.q, RDFS.range, EX.C)", "T(EX.p, RDFS.subPropertyOf, EX.q)"], "EX.p, RDFS.range, EX.C"],
    "scm-hv" => [["T(EX.R, OWL.hasValue, EX.v)", "T(EX.R, OWL.onProperty, EX.p)", "T(EX.S, OWL.hasValue, EX.v)",
                  "T(EX.S, OWL.onProperty, EX.q)", "T(EX.p, RDFS.subPropertyOf, EX.q)"], "EX.R, RDFS.subClassOf, EX.S"],
    "scm-svf1" => [["T(EX.R, OWL.someValuesFrom, EX.C)", "T(EX.R, OWL.onProperty, EX.p)",
                    "T(EX.S, OWL.someValuesFrom, EX.D)", "T(EX.S, OWL.onProperty, EX.p)", "T(EX.C, RDFS.subClassOf, EX.D)"],
                   "EX.R, RDFS.subClassOf, EX.S"],
    "scm-svf2" => [["T(EX.R, OWL.someValuesFrom, EX.C)", "T(EX.R, OWL.onProperty, EX.p)",
                    "T(EX.S, OWL.someValuesFrom, EX.C)", "T(EX.S, OWL.onProperty, EX.q)", "T(EX.p, RDFS.subPropertyOf, EX.q)"],
                   "EX.R, RDFS.subClassOf, EX.S"],
    "scm-avf1" => [["T(EX.R, OWL.allValuesFrom, EX.C)", "T(EX.R, OWL.onProperty, EX.p)",
                    "T(EX.S, OWL.allValuesFrom, EX.D)", "T(EX.S, OWL.onProperty, EX.p)", "T(EX.C, RDFS.subClassOf, EX.D)"],
                   "EX.R, RDFS.subClassOf, EX.S"],
    "scm-avf2" => [["T(EX.R, OWL.allValuesFrom, EX.C)", "T(EX.R, OWL.onProperty, EX.p)",
                    "T(EX.S, OWL.allValuesFrom, EX.C)", "T(EX.S, OWL.onProperty, EX.q)", "T(EX.p, RDFS.subPropertyOf, EX.q)"],
                   "EX.S, RDFS.subClassOf, EX.R"],
    "scm-int" => [["T(EX.C, OWL.intersectionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E])], "EX.C, RDFS.subClassOf, EX.E"],
    "scm-uni" => [["T(EX.C, OWL.unionOf, Blank(:l1))", *L.call("l", %w[EX.D EX.E])], "EX.E, RDFS.subClassOf, EX.C"]
  }.freeze

  def pinned_rules = RbontoTest.standard.set("owl2_rl").compiled[:rules]

  def test_every_rule_has_a_case
    assert_equal 78, pinned_rules.size
    assert_equal pinned_rules.map(&:id).sort, CASES.keys.sort
    assert_equal 17, pinned_rules.count(&:inconsistent)
  end

  # A rule set holding one pinned rule (and the domain prp-ap reads).
  def single_rule_kb(rule)
    kb = RbontoTest.standard
    domain = kb.set("owl2_rl").nodes.find { |n| n.head == :Domain }
    text = ["Evolve(deny: :all)", domain.to_s, rule.node.to_s].join("\n")
    out = kb.load("only_#{rule.id}", text: text, source: "only.rb", role: :rules, grant: :confirmed)
    assert out.effective, out.record[:why]
    out.kb
  end

  CASES.each do |id, (lines, expected)|
    define_method("test_#{id.tr('-', '_')}_fires") do
      closure = reason(lines)
      assert_operator closure.fired.fetch(id, 0), :>, 0, "#{id} did not fire with the whole pinned set"
      if expected == :conflict
        assert closure.conflicts.any? { |c| c.rule == id }, "#{id} recorded no conflict"
        assert_equal false, closure.conflict_free?
      else
        assert closure.holds?(triple(expected)), "#{id}: #{expected} not derived"
      end

      rule = pinned_rules.find { |r| r.id == id }
      single = reason(lines, kb: single_rule_kb(rule), rules: "only_#{id}")
      trace = if expected == :conflict
                conflict = single.conflicts.find { |c| c.rule == id } or flunk("#{id} alone recorded no conflict")
                single.why_conflict(conflict)[:derived]
              else
                single.why(triple(expected))&.dig(:derived) or flunk("#{id} alone did not derive #{expected}")
              end
      assert_equal id, trace[:rule]
      assert_equal rule.table, trace[:table]
      assert_match(/\AOWL 2 Profiles, Table [4-9]\z/, trace[:table])
      assert_equal "Evolve(deny: :all)", trace[:change_rule]
    end
  end

  def test_whole_set_traces_to_the_pinned_set
    closure = reason(["T(EX.p, OWL.inverseOf, EX.q)", "T(EX.a, EX.p, EX.b)"])
    why = closure.why(triple("EX.b, EX.q, EX.a"))
    assert_equal "prp-inv1", why[:derived][:rule]
    assert_equal "owl2_rl", why[:derived][:rule_set]
    assert_equal "Evolve(deny: :all)", why[:derived][:change_rule]
    assert_equal(%w[t t], why[:derived][:premises].map { |p| p[:declared][:set] })
  end
end
