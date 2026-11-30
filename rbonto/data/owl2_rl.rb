# The OWL 2 RL/RDF rules: W3C OWL 2 Web Ontology Language Profiles (Second
# Edition), §4.3, Tables 4–9 (https://www.w3.org/TR/owl2-profiles/).
#
# This file is data. It is read by Prism as syntax and never executed: every
# line is a node. Bare identifiers are variables, named as in the W3C tables
# (?s' is written s_prime). In a rule with List(x, c_k) — W3C's
# LIST[?x, ?c 1 , ..., ?c n ] — a variable ending in _k stands for every
# member (one atom per member), _k1 for the next one, _1 and _n1 for the first
# and last+1 of a chain, and _i / _j for one member or one pair per instance,
# as the rule's for_each text says.
#
# The set is pinned: it holds its own change rule, which denies every change,
# and it loads only when its digest equals the digest in lib/rbonto/kb.rb.

Evolve(deny: :all)

# The built-in annotation properties of OWL 2 (Structural Specification §5.5),
# the domain of prp-ap.
Domain(:rl_builtin_annotation_properties,
       RDFS.label, RDFS.comment, RDFS.seeAlso, RDFS.isDefinedBy, OWL.deprecated,
       OWL.versionInfo, OWL.priorVersion, OWL.backwardCompatibleWith, OWL.incompatibleWith)

# --- Table 4. The Semantics of Equality ---------------------------------------

Rule("eq-ref", If(T(s, p, o)),
     Then(T(s, OWL.sameAs, s), T(p, OWL.sameAs, p), T(o, OWL.sameAs, o)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-sym", If(T(x, OWL.sameAs, y)), Then(T(y, OWL.sameAs, x)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-trans", If(T(x, OWL.sameAs, y), T(y, OWL.sameAs, z)), Then(T(x, OWL.sameAs, z)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-rep-s", If(T(s, OWL.sameAs, s_prime), T(s, p, o)), Then(T(s_prime, p, o)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-rep-p", If(T(p, OWL.sameAs, p_prime), T(s, p, o)), Then(T(s, p_prime, o)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-rep-o", If(T(o, OWL.sameAs, o_prime), T(s, p, o)), Then(T(s, p, o_prime)),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-diff1", If(T(x, OWL.sameAs, y), T(x, OWL.differentFrom, y)), Then(False()),
     table: "OWL 2 Profiles, Table 4")
Rule("eq-diff2", If(T(x, RDF.type, OWL.AllDifferent), T(x, OWL.members, y), List(y, z_k),
                    T(z_i, OWL.sameAs, z_j)),
     Then(False()), for_each: "for each 1 ≤ i < j ≤ n", table: "OWL 2 Profiles, Table 4")
Rule("eq-diff3", If(T(x, RDF.type, OWL.AllDifferent), T(x, OWL.distinctMembers, y), List(y, z_k),
                    T(z_i, OWL.sameAs, z_j)),
     Then(False()), for_each: "for each 1 ≤ i < j ≤ n", table: "OWL 2 Profiles, Table 4")

# --- Table 5. The Semantics of Axioms about Properties ------------------------

Rule("prp-ap", Then(T(ap, RDF.type, OWL.AnnotationProperty)),
     generate: [Each(ap, :rl_builtin_annotation_properties)],
     for_each: "for each built-in annotation property of OWL 2 RL", table: "OWL 2 Profiles, Table 5")
Rule("prp-dom", If(T(p, RDFS.domain, c), T(x, p, y)), Then(T(x, RDF.type, c)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-rng", If(T(p, RDFS.range, c), T(x, p, y)), Then(T(y, RDF.type, c)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-fp", If(T(p, RDF.type, OWL.FunctionalProperty), T(x, p, y1), T(x, p, y2)),
     Then(T(y1, OWL.sameAs, y2)), table: "OWL 2 Profiles, Table 5")
Rule("prp-ifp", If(T(p, RDF.type, OWL.InverseFunctionalProperty), T(x1, p, y), T(x2, p, y)),
     Then(T(x1, OWL.sameAs, x2)), table: "OWL 2 Profiles, Table 5")
Rule("prp-irp", If(T(p, RDF.type, OWL.IrreflexiveProperty), T(x, p, x)), Then(False()),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-symp", If(T(p, RDF.type, OWL.SymmetricProperty), T(x, p, y)), Then(T(y, p, x)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-asyp", If(T(p, RDF.type, OWL.AsymmetricProperty), T(x, p, y), T(y, p, x)), Then(False()),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-trp", If(T(p, RDF.type, OWL.TransitiveProperty), T(x, p, y), T(y, p, z)), Then(T(x, p, z)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-spo1", If(T(p1, RDFS.subPropertyOf, p2), T(x, p1, y)), Then(T(x, p2, y)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-spo2", If(T(p, OWL.propertyChainAxiom, x), List(x, p_k), T(u_k, p_k, u_k1)),
     Then(T(u_1, p, u_n1)), table: "OWL 2 Profiles, Table 5")
Rule("prp-eqp1", If(T(p1, OWL.equivalentProperty, p2), T(x, p1, y)), Then(T(x, p2, y)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-eqp2", If(T(p1, OWL.equivalentProperty, p2), T(x, p2, y)), Then(T(x, p1, y)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-pdw", If(T(p1, OWL.propertyDisjointWith, p2), T(x, p1, y), T(x, p2, y)), Then(False()),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-adp", If(T(x, RDF.type, OWL.AllDisjointProperties), T(x, OWL.members, y), List(y, p_k),
                   T(u, p_i, v), T(u, p_j, v)),
     Then(False()), for_each: "for each 1 ≤ i < j ≤ n", table: "OWL 2 Profiles, Table 5")
Rule("prp-inv1", If(T(p1, OWL.inverseOf, p2), T(x, p1, y)), Then(T(y, p2, x)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-inv2", If(T(p1, OWL.inverseOf, p2), T(x, p2, y)), Then(T(y, p1, x)),
     table: "OWL 2 Profiles, Table 5")
Rule("prp-key", If(T(c, OWL.hasKey, u), List(u, p_k), T(x, RDF.type, c), T(x, p_k, z_k),
                   T(y, RDF.type, c), T(y, p_k, z_k)),
     Then(T(x, OWL.sameAs, y)), table: "OWL 2 Profiles, Table 5")
Rule("prp-npa1", If(T(x, OWL.sourceIndividual, i1), T(x, OWL.assertionProperty, p),
                    T(x, OWL.targetIndividual, i2), T(i1, p, i2)),
     Then(False()), table: "OWL 2 Profiles, Table 5")
Rule("prp-npa2", If(T(x, OWL.sourceIndividual, i), T(x, OWL.assertionProperty, p),
                    T(x, OWL.targetValue, lt), T(i, p, lt)),
     Then(False()), table: "OWL 2 Profiles, Table 5")

# --- Table 6. The Semantics of Classes -----------------------------------------

Rule("cls-thing", Then(T(OWL.Thing, RDF.type, OWL.Class)), table: "OWL 2 Profiles, Table 6")
Rule("cls-nothing1", Then(T(OWL.Nothing, RDF.type, OWL.Class)), table: "OWL 2 Profiles, Table 6")
Rule("cls-nothing2", If(T(x, RDF.type, OWL.Nothing)), Then(False()), table: "OWL 2 Profiles, Table 6")
Rule("cls-int1", If(T(c, OWL.intersectionOf, x), List(x, c_k), T(y, RDF.type, c_k)),
     Then(T(y, RDF.type, c)), table: "OWL 2 Profiles, Table 6")
Rule("cls-int2", If(T(c, OWL.intersectionOf, x), List(x, c_k), T(y, RDF.type, c)),
     Then(T(y, RDF.type, c_k)), table: "OWL 2 Profiles, Table 6")
Rule("cls-uni", If(T(c, OWL.unionOf, x), List(x, c_k), T(y, RDF.type, c_i)),
     Then(T(y, RDF.type, c)), for_each: "for each 1 ≤ i ≤ n", table: "OWL 2 Profiles, Table 6")
Rule("cls-com", If(T(c1, OWL.complementOf, c2), T(x, RDF.type, c1), T(x, RDF.type, c2)), Then(False()),
     table: "OWL 2 Profiles, Table 6")
Rule("cls-svf1", If(T(x, OWL.someValuesFrom, y), T(x, OWL.onProperty, p), T(u, p, v), T(v, RDF.type, y)),
     Then(T(u, RDF.type, x)), table: "OWL 2 Profiles, Table 6")
Rule("cls-svf2", If(T(x, OWL.someValuesFrom, OWL.Thing), T(x, OWL.onProperty, p), T(u, p, v)),
     Then(T(u, RDF.type, x)), table: "OWL 2 Profiles, Table 6")
Rule("cls-avf", If(T(x, OWL.allValuesFrom, y), T(x, OWL.onProperty, p), T(u, RDF.type, x), T(u, p, v)),
     Then(T(v, RDF.type, y)), table: "OWL 2 Profiles, Table 6")
Rule("cls-hv1", If(T(x, OWL.hasValue, y), T(x, OWL.onProperty, p), T(u, RDF.type, x)),
     Then(T(u, p, y)), table: "OWL 2 Profiles, Table 6")
Rule("cls-hv2", If(T(x, OWL.hasValue, y), T(x, OWL.onProperty, p), T(u, p, y)),
     Then(T(u, RDF.type, x)), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxc1", If(T(x, OWL.maxCardinality, Literal("0", XSD.nonNegativeInteger)), T(x, OWL.onProperty, p),
                     T(u, RDF.type, x), T(u, p, y)),
     Then(False()), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxc2", If(T(x, OWL.maxCardinality, Literal("1", XSD.nonNegativeInteger)), T(x, OWL.onProperty, p),
                     T(u, RDF.type, x), T(u, p, y1), T(u, p, y2)),
     Then(T(y1, OWL.sameAs, y2)), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxqc1", If(T(x, OWL.maxQualifiedCardinality, Literal("0", XSD.nonNegativeInteger)),
                      T(x, OWL.onProperty, p), T(x, OWL.onClass, c), T(u, RDF.type, x), T(u, p, y),
                      T(y, RDF.type, c)),
     Then(False()), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxqc2", If(T(x, OWL.maxQualifiedCardinality, Literal("0", XSD.nonNegativeInteger)),
                      T(x, OWL.onProperty, p), T(x, OWL.onClass, OWL.Thing), T(u, RDF.type, x), T(u, p, y)),
     Then(False()), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxqc3", If(T(x, OWL.maxQualifiedCardinality, Literal("1", XSD.nonNegativeInteger)),
                      T(x, OWL.onProperty, p), T(x, OWL.onClass, c), T(u, RDF.type, x), T(u, p, y1),
                      T(y1, RDF.type, c), T(u, p, y2), T(y2, RDF.type, c)),
     Then(T(y1, OWL.sameAs, y2)), table: "OWL 2 Profiles, Table 6")
Rule("cls-maxqc4", If(T(x, OWL.maxQualifiedCardinality, Literal("1", XSD.nonNegativeInteger)),
                      T(x, OWL.onProperty, p), T(x, OWL.onClass, OWL.Thing), T(u, RDF.type, x), T(u, p, y1),
                      T(u, p, y2)),
     Then(T(y1, OWL.sameAs, y2)), table: "OWL 2 Profiles, Table 6")
Rule("cls-oo", If(T(c, OWL.oneOf, x), List(x, y_k)), Then(T(y_k, RDF.type, c)),
     table: "OWL 2 Profiles, Table 6")

# --- Table 7. The Semantics of Class Axioms ------------------------------------

Rule("cax-sco", If(T(c1, RDFS.subClassOf, c2), T(x, RDF.type, c1)), Then(T(x, RDF.type, c2)),
     table: "OWL 2 Profiles, Table 7")
Rule("cax-eqc1", If(T(c1, OWL.equivalentClass, c2), T(x, RDF.type, c1)), Then(T(x, RDF.type, c2)),
     table: "OWL 2 Profiles, Table 7")
Rule("cax-eqc2", If(T(c1, OWL.equivalentClass, c2), T(x, RDF.type, c2)), Then(T(x, RDF.type, c1)),
     table: "OWL 2 Profiles, Table 7")
Rule("cax-dw", If(T(c1, OWL.disjointWith, c2), T(x, RDF.type, c1), T(x, RDF.type, c2)), Then(False()),
     table: "OWL 2 Profiles, Table 7")
Rule("cax-adc", If(T(x, RDF.type, OWL.AllDisjointClasses), T(x, OWL.members, y), List(y, c_k),
                   T(z, RDF.type, c_i), T(z, RDF.type, c_j)),
     Then(False()), for_each: "for each 1 ≤ i < j ≤ n", table: "OWL 2 Profiles, Table 7")

# --- Table 8. The Semantics of Datatypes ---------------------------------------
# Axiom schemas: their premises are conditions on data values, written by W3C
# as prose (for_each) and formalized here as generators and built-in tests.

Rule("dt-type1", Then(T(dt, RDF.type, RDFS.Datatype)),
     generate: [Each(dt, :rl_datatypes)],
     for_each: "for each datatype dt supported in OWL 2 RL", table: "OWL 2 Profiles, Table 8")
Rule("dt-type2", Then(T(lt, RDF.type, dt)),
     generate: [Each(lt, :graph_literals), Each(dt, :rl_datatypes), Holds(:in_value_space, lt, dt)],
     for_each: "for each literal lt and each datatype dt supported in OWL 2 RL such that the data value of lt is contained in the value space of dt",
     table: "OWL 2 Profiles, Table 8")
Rule("dt-eq", Then(T(lt1, OWL.sameAs, lt2)),
     generate: [Each(lt1, :graph_literals), Each(lt2, :graph_literals), Holds(:same_value, lt1, lt2)],
     for_each: "for all literals lt 1 and lt 2 with the same data value", table: "OWL 2 Profiles, Table 8")
Rule("dt-diff", Then(T(lt1, OWL.differentFrom, lt2)),
     generate: [Each(lt1, :graph_literals), Each(lt2, :graph_literals), Holds(:different_value, lt1, lt2)],
     for_each: "for all literals lt 1 and lt 2 with different data values", table: "OWL 2 Profiles, Table 8")
Rule("dt-not-type", If(T(lt, RDF.type, dt), Holds(:literal, lt), Holds(:supported_datatype, dt),
                       Holds(:not_in_value_space, lt, dt)),
     Then(False()),
     for_each: "for each literal lt and each datatype dt supported in OWL 2 RL such that the data value of lt is not contained in the value space of dt",
     table: "OWL 2 Profiles, Table 8")

# --- Table 9. The Semantics of Schema Vocabulary --------------------------------

Rule("scm-cls", If(T(c, RDF.type, OWL.Class)),
     Then(T(c, RDFS.subClassOf, c), T(c, OWL.equivalentClass, c), T(c, RDFS.subClassOf, OWL.Thing),
          T(OWL.Nothing, RDFS.subClassOf, c)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-sco", If(T(c1, RDFS.subClassOf, c2), T(c2, RDFS.subClassOf, c3)), Then(T(c1, RDFS.subClassOf, c3)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-eqc1", If(T(c1, OWL.equivalentClass, c2)),
     Then(T(c1, RDFS.subClassOf, c2), T(c2, RDFS.subClassOf, c1)), table: "OWL 2 Profiles, Table 9")
Rule("scm-eqc2", If(T(c1, RDFS.subClassOf, c2), T(c2, RDFS.subClassOf, c1)),
     Then(T(c1, OWL.equivalentClass, c2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-op", If(T(p, RDF.type, OWL.ObjectProperty)),
     Then(T(p, RDFS.subPropertyOf, p), T(p, OWL.equivalentProperty, p)), table: "OWL 2 Profiles, Table 9")
Rule("scm-dp", If(T(p, RDF.type, OWL.DatatypeProperty)),
     Then(T(p, RDFS.subPropertyOf, p), T(p, OWL.equivalentProperty, p)), table: "OWL 2 Profiles, Table 9")
Rule("scm-spo", If(T(p1, RDFS.subPropertyOf, p2), T(p2, RDFS.subPropertyOf, p3)),
     Then(T(p1, RDFS.subPropertyOf, p3)), table: "OWL 2 Profiles, Table 9")
Rule("scm-eqp1", If(T(p1, OWL.equivalentProperty, p2)),
     Then(T(p1, RDFS.subPropertyOf, p2), T(p2, RDFS.subPropertyOf, p1)), table: "OWL 2 Profiles, Table 9")
Rule("scm-eqp2", If(T(p1, RDFS.subPropertyOf, p2), T(p2, RDFS.subPropertyOf, p1)),
     Then(T(p1, OWL.equivalentProperty, p2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-dom1", If(T(p, RDFS.domain, c1), T(c1, RDFS.subClassOf, c2)), Then(T(p, RDFS.domain, c2)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-dom2", If(T(p2, RDFS.domain, c), T(p1, RDFS.subPropertyOf, p2)), Then(T(p1, RDFS.domain, c)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-rng1", If(T(p, RDFS.range, c1), T(c1, RDFS.subClassOf, c2)), Then(T(p, RDFS.range, c2)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-rng2", If(T(p2, RDFS.range, c), T(p1, RDFS.subPropertyOf, p2)), Then(T(p1, RDFS.range, c)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-hv", If(T(c1, OWL.hasValue, i), T(c1, OWL.onProperty, p1), T(c2, OWL.hasValue, i),
                  T(c2, OWL.onProperty, p2), T(p1, RDFS.subPropertyOf, p2)),
     Then(T(c1, RDFS.subClassOf, c2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-svf1", If(T(c1, OWL.someValuesFrom, y1), T(c1, OWL.onProperty, p), T(c2, OWL.someValuesFrom, y2),
                    T(c2, OWL.onProperty, p), T(y1, RDFS.subClassOf, y2)),
     Then(T(c1, RDFS.subClassOf, c2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-svf2", If(T(c1, OWL.someValuesFrom, y), T(c1, OWL.onProperty, p1), T(c2, OWL.someValuesFrom, y),
                    T(c2, OWL.onProperty, p2), T(p1, RDFS.subPropertyOf, p2)),
     Then(T(c1, RDFS.subClassOf, c2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-avf1", If(T(c1, OWL.allValuesFrom, y1), T(c1, OWL.onProperty, p), T(c2, OWL.allValuesFrom, y2),
                    T(c2, OWL.onProperty, p), T(y1, RDFS.subClassOf, y2)),
     Then(T(c1, RDFS.subClassOf, c2)), table: "OWL 2 Profiles, Table 9")
Rule("scm-avf2", If(T(c1, OWL.allValuesFrom, y), T(c1, OWL.onProperty, p1), T(c2, OWL.allValuesFrom, y),
                    T(c2, OWL.onProperty, p2), T(p1, RDFS.subPropertyOf, p2)),
     Then(T(c2, RDFS.subClassOf, c1)), table: "OWL 2 Profiles, Table 9")
Rule("scm-int", If(T(c, OWL.intersectionOf, x), List(x, c_k)), Then(T(c, RDFS.subClassOf, c_k)),
     table: "OWL 2 Profiles, Table 9")
Rule("scm-uni", If(T(c, OWL.unionOf, x), List(x, c_k)), Then(T(c_k, RDFS.subClassOf, c)),
     table: "OWL 2 Profiles, Table 9")
