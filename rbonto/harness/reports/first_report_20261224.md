# rbonto: W3C's test cases and real files, as run

One run of the harness beside the tests (`harness/README.md`). The report holds names of cases, counts, grounds, positions and single triples, and no document.

## What the run ran under

- Commit: 7260dfd7. Date, as the command line gave it: 2026-12-24.
- Kernel 0.2.0, Ruby 3.4.10, REXML 3.4.4, Prism 1.5.3.
- Budget of every closure, the default of the library: max_facts 1000000, max_iterations 10000, max_list_length 10000, max_list_readings 16, max_conflicts 100000, max_instances 100000, max_work 1000000000, max_premises 1000000.
- Bounds of the reader: max_text_bytes 8388608, max_expanded_bytes 8388608, max_element_depth 64, max_canonical_bytes 8388608. The harness names none in its loads, so these are the reader's defaults.
- The harness's own bounds: the search for an assignment of the blank nodes of a conclusion stops after 1000000 steps, the comparison of two graphs after 200000.
- Pinned sets, at the digests they were loaded at: owl2_rl `5fa407091dca1e3e2cacdbf564c0d2271430134b0f0ed2ff822f17fc15cdb358`, rl_datatypes `b648087f91f94f5c1b34fb96ebbdd3603f9fed9a5359093239be3e32ccfc82e2`.
- Times were measured on one machine, in this one run. They are not a benchmark. The time the XML parser, or the reader itself, spends on a text within the bounds is not measured as such: a time to read is given for the real files only.

Every input was read from outside the repository and accepted only at its sha256:

- `2009_11_owl-test_profile-RL.rdf` (W3C OWL 2 test cases, profile RL export of 2009-11): `6415369555af022fedd0fe9a7d6b56eb274f89284e4109d7303540ec75c76988`
- the files of https://www.w3.org/2013/RDFXMLTests/TESTS.tar.gz: 298 files, each at the sha256 that the harness's list `rdfxml_cases.sha256` names for it. That list has sha256 `14c47b4c2d9104c37102e3f31c329794b18ca19ebbd0f5609833770466684af7`, and the suite's `manifest.ttl` has `bf7d0ed9e0444d591cafe9c534f9abde1d4e756678a8e1dfc008f85b2e2e8f69`. The archive itself (sha256 `7dcee260a32a5ab2bf003e1cc1cbd0c4076cb6c5f62b8b6907691a0e42ddf19a`, as the design records it) is not read by the harness.
- `prov-o.owl` (https://www.w3.org/ns/prov-o.owl): `02a4d7409ee3e1f697a04e4980d8d208a847cc7fa5180ca0d187540abb66919f`
- `skos.rdf` (https://www.w3.org/2009/08/skos-reference/skos.rdf): `e79633b8d0564816cee8a99f5c9acf9a0e6fc7257c7209acd684ecad53a89dd6`
- the list of sides `sides_suite.tsv`: `8437c603ab71acc0d3197a5913c827702ff3b917ae2c9496494a331e9f575630`; its walker `rdfxml_sides.rb`: `deddaac8ac9226562ac020ebdf1974b8726cc4e9d41e16a3f752cf2d61b53172`. This run ran the walker over the 169 documents of the suite and found the list to be what the walker gives. Who wrote the two, and what that context had seen, is in `harness/sides/README.md`. The run reads no history, so it cannot say whether a side was changed after the reader was first committed: the two digests are what to hold against a later run.

## What is provisional

Five answers of the design were given by the run's stand-in, which answers in the operator's place during a run, and they await the operator (design §7, P1 to P5). What rests on them here:

- P1, the real files as a measurement: the section "Real files".
- P2, the declared set of the reader, and W3C's RDF/XML cases as a measurement of it: the section on those cases, and every refusal for a construct outside the declared set (ground :outside) in this report.
- P3, the library's word for a complete closure with no conflict, `:conflict_free`: wherever this report says "complete, no conflict".
- P4, the list of sides: on which side of the declared set each RDF/XML case falls, and so every count of that section.
- P5, the entity rule (an entity whose replacement text holds "<" or "&" is refused by name): it is part of the declared set. Refusals under it in this run: 0.

## What the run found, in counts

Defects. Each is named in its section below:

- a MUST NOT broken: 0, and 0 among the cases marked for the Direct Semantics only
- failures the library does not name: 0
- refusals among the 124 documents embedded in the OWL manifest, the manifest, prov-o.owl and skos.rdf: 0
- canonical texts that did not read back at the same digest: 0 of 199 checked
- disagreements between the reader and W3C's RDF/XML cases: 0; comparisons of graphs left undecided: 0

Differences that are named below and are not disagreements:

- RDF/XML cases listed outside the declared set that the reader refused on another ground than :outside: 2, of which 0 are documents that must be read (for those it is a wrong ground)
- RDF/XML cases where the reader names another construct than the walker: 4
- real files whose counts of text values differ from the design's: 0

## OWL 2 test cases of the RL profile

The manifest holds 91 cases (W3C's status of them: approved 70, none stated 17, proposed 4). 86 have a premise in RDF/XML and were run; 5 were not run and are named at the end of this section. The library applies the rules to RDF graphs, which in W3C's terms is the RDF-Based Semantics: 2 of the cases run are marked by W3C for the Direct Semantics only. They were run and are named and counted apart, so the table of groups counts 84 cases.

What was observed, and W3C's word for it (OWL 2 Conformance: True, False, Unknown, Error). The rows are tried in order, and the first that applies gives the word:

| | Observed | W3C's word |
|---|---|---|
| 1 | a reader refused an input: the premise, an imported document, or the document asked about | Error |
| 2 | a text value of an input has a datatype outside the supported map | Error |
| 3 | the conclusion asked about is derived; or, where consistency is asked, the closure holds a conflict | True |
| 4 | the closure stopped before its fixed point; or the search for an assignment of the blank nodes asked about was cut short | Error |
| 5 | the closure is complete, and no row above applies | Unknown |

A conclusion is derived when one assignment of its blank nodes to terms of the closure puts every one of its triples in the closure. False is never returned and "consistent" is never said: the harness does not establish the conditions of Theorem PR1 under which OWL 2 Conformance calls False safe. A case in which the library failed in a way it does not name gets Error for each of its types, whatever else was observed, and is named apart.

Per test type, the four groups, each by W3C's word:

| Test type, W3C's answer | cases | W3C's answer reached | nothing found against W3C's answer | a MUST NOT broken | not shown, Unknown | not shown, Error |
|---|---|---|---|---|---|---|
| positive entailment, True | 27 | True 11 | — | — | Unknown 16 | Error 0 |
| negative entailment, False | 6 | — | Unknown 6 | True 0 | — | Error 0 |
| consistency, False | 73 | — | Unknown 73 | True 0 | — | Error 0 |
| inconsistency, True | 11 | True 11 | — | — | Unknown 0 | Error 0 |

- The first two groups are never added. "Nothing found against W3C's answer" is no evidence of reasoning: a rule set that derived nothing would fill it.
- The counts of the types overlap: a case can have two types, so the rows add up to more than the 84 cases.
- For positive entailment and inconsistency, True is "W3C's answer reached", and Unknown and Error are "not shown". For negative entailment and consistency, True is "a MUST NOT broken", Unknown is "nothing found against W3C's answer" and Error is "not shown". A dash marks a cell no result of the type can fall in.

### A MUST NOT broken

None.

### Not shown

- DisjointClasses-001 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, all in the closure; triples that hold one: 4, of which 3 without an assignment
  - no assignment: T(_:asked#g:2, rdf:type, owl:Class)
  - no assignment: T(_:asked#g:2, owl:complementOf, <http://example.org/Girl>)
  - no assignment: T(<http://example.org/Stewie>, rdf:type, _:asked#g:2)
- DisjointClasses-003 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, all in the closure; triples that hold one: 7, of which 6 without an assignment
  - no assignment: T(_:asked#g:2, rdf:type, owl:Class)
  - no assignment: T(_:asked#g:2, owl:complementOf, <http://example.org/Girl>)
  - no assignment: T(<http://example.org/Stewie>, rdf:type, _:asked#g:2)
  - no assignment: T(_:asked#g:3, rdf:type, owl:Class)
  - no assignment: T(_:asked#g:3, owl:complementOf, <http://example.org/Dog>)
  - no assignment: T(<http://example.org/Stewie>, rdf:type, _:asked#g:3)
- New-Feature-DisjointDataProperties-002 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: none; triples that hold one: 9, of which 8 without an assignment
  - no assignment: T(_:asked#g:2, rdf:type, owl:AllDifferent)
  - no assignment: T(_:asked#g:2, owl:members, _:asked#g:3)
  - no assignment: T(_:asked#g:3, rdf:first, <http://example.org/Peter>)
  - no assignment: T(_:asked#g:3, rdf:rest, _:asked#g:4)
  - no assignment: T(_:asked#g:4, rdf:first, <http://example.org/Peter_Griffin>)
  - no assignment: T(_:asked#g:4, rdf:rest, _:asked#g:5)
  - no assignment: T(_:asked#g:5, rdf:first, <http://example.org/Petre>)
  - no assignment: T(_:asked#g:5, rdf:rest, rdf:nil)
- New-Feature-DisjointObjectProperties-001 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://example.org/Peter>, owl:differentFrom, <http://example.org/Lois>)
- New-Feature-DisjointObjectProperties-002 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: none; triples that hold one: 9, of which 8 without an assignment
  - no assignment: T(_:asked#g:2, rdf:type, owl:AllDifferent)
  - no assignment: T(_:asked#g:2, owl:members, _:asked#g:3)
  - no assignment: T(_:asked#g:3, rdf:first, <http://example.org/Peter>)
  - no assignment: T(_:asked#g:3, rdf:rest, _:asked#g:4)
  - no assignment: T(_:asked#g:4, rdf:first, <http://example.org/Lois>)
  - no assignment: T(_:asked#g:4, rdf:rest, _:asked#g:5)
  - no assignment: T(_:asked#g:5, rdf:first, <http://example.org/StewieJr>)
  - no assignment: T(_:asked#g:5, rdf:rest, rdf:nil)
- New-Feature-ObjectQCR-002 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, all in the closure; triples that hold one: 4, of which 3 without an assignment
  - no assignment: T(_:asked#g:2, rdf:type, owl:Class)
  - no assignment: T(_:asked#g:2, owl:complementOf, <http://example.org/Woman>)
  - no assignment: T(<http://example.org/Stewie>, rdf:type, _:asked#g:2)
- New-Feature-ReflexiveProperty-001 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://example.org/Peter>, <http://example.org/knows>, <http://example.org/Peter>)
- WebOnt-I5.26-010 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, all in the closure; triples that hold one: 4, of which 3 without an assignment
  - no assignment: T(_:asked#n, rdf:type, owl:Restriction)
  - no assignment: T(_:asked#n, owl:onProperty, <http://www.w3.org/2002/03owlt/I5.26/premises010#p>)
  - no assignment: T(_:asked#n, owl:minCardinality, "1"^^xsd:int)
- WebOnt-I5.5-005 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, all in the closure; triples that hold one: 5, of which 5 without an assignment
  - no assignment: T(_:asked#g:1, rdf:type, owl:Class)
  - no assignment: T(_:asked#g:2, rdf:type, rdf:List)
  - no assignment: T(_:asked#g:2, rdf:first, <http://www.w3.org/2002/03owlt/I5.5/premises005#a>)
  - no assignment: T(_:asked#g:2, rdf:rest, rdf:nil)
  - no assignment: T(_:asked#g:1, owl:unionOf, _:asked#g:2)
- WebOnt-I5.8-006 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I5.8/premises006#p>, rdfs:range, xsd:short)
- WebOnt-I5.8-008 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I5.8/premises008#p>, rdfs:range, xsd:unsignedShort)
- WebOnt-I5.8-009 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I5.8/premises009#p>, rdfs:range, xsd:short)
- WebOnt-differentFrom-001 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 1, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/differentFrom/premises001#b>, owl:differentFrom, <http://www.w3.org/2002/03owlt/differentFrom/premises001#a>)
- chain2trans1 (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: none
  - absent: T(<http://example.org/ontology#p>, rdf:type, owl:TransitiveProperty)
- owl2-rl-rules-fp-differentFrom (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 3, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://owl2.test/rules/Y1>, owl:differentFrom, <http://owl2.test/rules/Y2>)
- owl2-rl-rules-ifp-differentFrom (positive entailment; W3C's status: approved; Unknown): complete, the conclusion is not derived: triples without a blank node: 3, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://owl2.test/rules/X1>, owl:differentFrom, <http://owl2.test/rules/X2>)

### Nothing found against W3C's answer (Unknown)

"Nothing found against W3C's answer" is no evidence of reasoning: a rule set that derived nothing would fill it.

- New-Feature-Keys-004 (negative entailment; W3C's status: approved; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 1, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://example.org/Peter>, owl:sameAs, <http://example.org/StPeter>)
- New-Feature-ObjectPropertyChain-BJP-004 (negative entailment; W3C's status: approved; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://example.org/p>, rdf:type, owl:TransitiveProperty)
- WebOnt-I4.6-004 (negative entailment; W3C's status: approved; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 3, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I4.6/nonconclusions004#C1>, owl:sameAs, <http://www.w3.org/2002/03owlt/I4.6/nonconclusions004#C2>)
- WebOnt-I4.6-005 (negative entailment; W3C's status: proposed; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I4.6/nonconclusions005#C2>, rdfs:comment, "An example class.")
- WebOnt-I5.8-007 (negative entailment; W3C's status: approved; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/I5.8/premises007#p>, rdfs:range, xsd:unsignedByte)
- WebOnt-equivalentClass-008 (negative entailment; W3C's status: proposed; Unknown): complete, the non-conclusion is not derived: triples without a blank node: 3, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
  - absent: T(<http://www.w3.org/2002/03owlt/equivalentClass/premises008#c2>, <http://www.w3.org/2002/03owlt/equivalentClass/premises008#annotate>, "description of c1")
- consistency, 73 cases, each Unknown: complete, no conflict
  - W3C's status approved (54): DisjointClasses-001, DisjointClasses-003, FS2RDF-different-individuals-2-ar, FS2RDF-different-individuals-3-ar, FS2RDF-no-builtin-prefixes-ar, FS2RDF-same-individual-2-ar, New-Feature-AnnotationAnnotations-001, New-Feature-AxiomAnnotations-001, New-Feature-DisjointDataProperties-002, New-Feature-DisjointObjectProperties-001, New-Feature-DisjointObjectProperties-002, New-Feature-Keys-003, New-Feature-Keys-004, New-Feature-Keys-005, New-Feature-ObjectPropertyChain-001, New-Feature-ObjectPropertyChain-BJP-003, New-Feature-ObjectPropertyChain-BJP-004, New-Feature-ObjectQCR-002, New-Feature-ReflexiveProperty-001, WebOnt-AnnotationProperty-003, WebOnt-AnnotationProperty-004, WebOnt-I4.6-004, WebOnt-I5.26-001, WebOnt-I5.26-002, WebOnt-I5.26-005, WebOnt-I5.26-010, WebOnt-I5.5-005, WebOnt-I5.8-006, WebOnt-I5.8-007, WebOnt-I5.8-008, WebOnt-I5.8-009, WebOnt-I5.8-011, WebOnt-backwardCompatibleWith-002, WebOnt-differentFrom-001, WebOnt-disjointWith-003, WebOnt-disjointWith-004, WebOnt-disjointWith-005, WebOnt-disjointWith-006, WebOnt-disjointWith-007, WebOnt-disjointWith-008, WebOnt-disjointWith-009, WebOnt-equivalentClass-002, WebOnt-equivalentClass-003, WebOnt-equivalentProperty-002, WebOnt-equivalentProperty-003, WebOnt-imports-011, WebOnt-miscellaneous-303, WebOnt-sameAs-001, chain2trans1, owl2-rl-anonymous-individual, owl2-rl-rules-fp-differentFrom, owl2-rl-rules-ifp-differentFrom, owl2-rl-valid-oneof, owl2-rl-valid-rightside-allvaluesfrom
  - W3C's status none stated (16): FS2RDF-different-individuals-2-annotation-ar, FS2RDF-different-individuals-3-annotation-ar, FS2RDF-disjoint-classes-2-annotation-ar, FS2RDF-disjoint-classes-2-ar, FS2RDF-disjoint-classes-3-annotation-ar, FS2RDF-disjoint-classes-3-ar, FS2RDF-domain-range-simple-ar, FS2RDF-equivalent-classes-2-annotation-ar, FS2RDF-equivalent-classes-2-ar, FS2RDF-equivalent-classes-3-annotation-ar, FS2RDF-equivalent-classes-3-ar, FS2RDF-ontology-annotation-annotation-ar, FS2RDF-propertychain-2-annotated-ar, FS2RDF-propertychain-2-ar, FS2RDF-same-individual-2-annotation-ar, FS2RDF-same-individual-3-annotation-ar
  - W3C's status proposed (3): WebOnt-I4.6-003, WebOnt-I4.6-005, WebOnt-equivalentClass-008

### Cases marked by W3C for the Direct Semantics only (2; run, and not counted above)

- WebOnt-I4.6-005-Direct (W3C's status: approved)
  - positive entailment, Unknown (not shown): complete, the conclusion is not derived: triples without a blank node: 2, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
    - absent: T(<http://www.w3.org/2002/03owlt/I4.6/nonconclusions005#C2>, rdfs:comment, "An example class.")
  - consistency, Unknown (nothing found against W3C's answer): complete, no conflict
- WebOnt-equivalentClass-008-Direct (W3C's status: approved)
  - positive entailment, Unknown (not shown): complete, the conclusion is not derived: triples without a blank node: 3, of which 1 absent; triples that hold one: 1, all in the closure under one assignment of its 1 blank node
    - absent: T(<http://www.w3.org/2002/03owlt/equivalentClass/premises008#c2>, <http://www.w3.org/2002/03owlt/equivalentClass/premises008#annotate>, "description of c1")
  - consistency, Unknown (nothing found against W3C's answer): complete, no conflict

### Cases not run (5)

- New-Feature-ObjectPropertyChain-BJP-002 (W3C's status: proposed): the premise exists in functional-style syntax only
- Plus and Minus Zero are Distinct (W3C's status: approved): the premise exists in functional-style syntax only
- WebOnt-imports-013 (W3C's status: none stated): no premise: a profile-identification test only
- functionality-clash (W3C's status: approved): the premise exists in functional-style syntax only
- string-integer-clash (W3C's status: approved): the premise exists in functional-style syntax only

## Failures the library does not name

Where the library raised an error in place of a result or a refusal, the error was caught for that one case or document, and the run went on. Each is a defect of the library, unless the place of the raise is under `harness/`: then it is the harness's own.

None.

## Refusals among the documents read whole

The reader refused none of the 124 documents embedded in the OWL manifest (86 premises, 29 conclusions, 6 non-conclusions, 3 input ontologies), nor the manifest, `prov-o.owl` or `skos.rdf`. The harness named no base for any of them, and none was refused for want of one.

## Round trip of canonical text

For every set the run loaded from RDF/XML and that was read, the canonical text of the set was loaded again as DSL text under the set's digest. Checked: 199 sets: the manifest, 124 documents embedded in it, 2 real files, and the 72 documents of W3C's RDF/XML cases that the reader read.

All 199 read back at the same digest.

## W3C's RDF/XML syntax test cases, as a measurement of the reader (provisional: P2, P4)

The reader carries a declared part of RDF 1.1 XML Syntax and refuses the rest by name. 162 cases are listed in the entries of the suite's manifest. On which side of the declared part a document falls is taken from the list of sides, which a walker that is not the reader made, and never from the reader's refusal. The base the harness named for a document is the address the suite's README gives it: `http://www.w3.org/2013/RDFXMLTests/` followed by its path.

| Kind | cases | listed inside | listed outside | listed unreadable |
|---|---|---|---|---|
| a document that must be read | 122 | 72 | 50 | 0 |
| a document that must be refused | 40 | 34 | 6 | 0 |

| Kind | cases | agrees | refused as listed outside | disagrees | comparison undecided |
|---|---|---|---|---|---|
| a document that must be read | 122 | 72 | 50 | 0 | 0 |
| a document that must be refused | 40 | 34 | 6 | 0 | — |

- Listed inside, must be read: it agrees when the graph read equals W3C's N-Triples up to a one-to-one renaming of blank nodes. Anything else disagrees.
- Listed inside, must be refused: it agrees when the reader refused it for a fault of the document (ground :fault). A refusal on another ground, or a reading, disagrees.
- Listed outside, either kind: a refusal agrees with the list and is counted apart, as "refused as listed outside", because W3C's own ground did not decide the case. A reading disagrees.
- Listed unreadable: a refusal for a fault agrees, and so does a refusal for a name the XML parser does not read (the walker shares that parser).
- A disagreement is a defect. An undecided comparison is neither agreement nor disagreement.

### Disagreements

None.

### Comparisons left undecided

None.

### Refused as listed outside, on another ground than :outside

The list has these documents outside the declared set, and the reader refused them, but not as outside the set. For a document that must be read that is a wrong ground, since W3C says the document has no fault: 0 of the 2 below. A document that must be refused has a fault as well as a construct outside the set, and the reader met the fault first.

- rdfms-empty-property-elements-error001 (must be refused; listed outside, by the walker's `parse_type_literal`): ground :fault at line 29, column 3: rdf:resource is not allowed on a property element with rdf:parseType
- rdfms-empty-property-elements-error002 (must be refused; listed outside, by the walker's `parse_type_literal`): ground :fault at line 29, column 3: rdf:resource is not allowed on a property element with rdf:parseType

### Refused as listed outside, where the reader names another construct than the walker

The walker names the first construct outside the set in the order of the document; the reader names the one it met first. The two sets of names are set beside each other by one table of the harness (`Sides::NAMES`). A difference is reported here and is not a disagreement: the document is outside the set by either name.

- rdfms-empty-property-elements-test006 (must be read): the walker names `id_on_property_element`; the reader names `parse_type_resource` at line 29, column 4
- rdfms-empty-property-elements-test012 (must be read): the walker names `id_on_property_element`; the reader names `parse_type_resource` at line 28, column 4
- rdfms-not-id-and-resource-attr-test001 (must be read): the walker names `id_on_property_element`; the reader names `property_attribute` at line 27, column 5
- rdfms-not-id-and-resource-attr-test005 (must be read): the walker names `id_on_property_element`; the reader names `property_attribute` at line 27, column 5

### Every refusal, by its ground

- ground :fault: 36
  - rdf-containers-syntax-vs-schema-error001 (must be refused), rdf-containers-syntax-vs-schema-error002 (must be refused), rdfms-abouteach-error002 (must be refused), rdfms-difference-between-ID-and-about-error1 (must be refused), rdfms-empty-property-elements-error001 (must be refused), rdfms-empty-property-elements-error002 (must be refused), rdfms-rdf-id-error001 (must be refused), rdfms-rdf-id-error002 (must be refused), rdfms-rdf-id-error006 (must be refused), rdfms-rdf-id-error007 (must be refused), rdfms-rdf-names-use-error-001 (must be refused), rdfms-rdf-names-use-error-002 (must be refused), rdfms-rdf-names-use-error-003 (must be refused), rdfms-rdf-names-use-error-004 (must be refused), rdfms-rdf-names-use-error-005 (must be refused), rdfms-rdf-names-use-error-006 (must be refused), rdfms-rdf-names-use-error-007 (must be refused), rdfms-rdf-names-use-error-008 (must be refused), rdfms-rdf-names-use-error-009 (must be refused), rdfms-rdf-names-use-error-010 (must be refused), rdfms-rdf-names-use-error-011 (must be refused), rdfms-rdf-names-use-error-012 (must be refused), rdfms-rdf-names-use-error-013 (must be refused), rdfms-rdf-names-use-error-014 (must be refused), rdfms-rdf-names-use-error-015 (must be refused), rdfms-rdf-names-use-error-016 (must be refused), rdfms-rdf-names-use-error-017 (must be refused), rdfms-rdf-names-use-error-018 (must be refused), rdfms-rdf-names-use-error-019 (must be refused), rdfms-rdf-names-use-error-020 (must be refused), rdfms-syntax-incomplete-error001 (must be refused), rdfms-syntax-incomplete-error002 (must be refused), rdfms-syntax-incomplete-error003 (must be refused), rdfms-syntax-incomplete-error004 (must be refused), rdfms-syntax-incomplete-error005 (must be refused), rdfms-syntax-incomplete-error006 (must be refused)
- ground :outside (`property_attribute`: a property attribute (7.2.25)): 27
  - rdf-charmod-literals-test001, rdf-containers-syntax-vs-schema-test006, rdf-ns-prefix-confusion-test0006, rdf-ns-prefix-confusion-test0009, rdf-ns-prefix-confusion-test0010, rdfms-empty-property-elements-test013, rdfms-empty-property-elements-test014, rdfms-empty-property-elements-test015, rdfms-not-id-and-resource-attr-test001, rdfms-not-id-and-resource-attr-test002, rdfms-not-id-and-resource-attr-test005, rdfms-rdf-id-error004 (must be refused), rdfms-rdf-id-error005 (must be refused), rdfms-rdf-names-use-test-032, rdfms-rdf-names-use-test-033, rdfms-rdf-names-use-test-034, rdfms-rdf-names-use-test-035, rdfms-rdf-names-use-test-036, rdfms-rdf-names-use-test-037, rdfms-rdf-names-use-warn-003, rdfms-reification-required-test001, rdfms-syntax-incomplete-test003, rdfms-xmllang-test005, rdfms-xmllang-test006, xmlbase-test001, xmlbase-test006, xmlbase-test014
- ground :outside (`li`: rdf:li (7.4)): 13
  - rdf-containers-syntax-vs-schema-test001, rdf-containers-syntax-vs-schema-test002, rdf-containers-syntax-vs-schema-test003, rdf-containers-syntax-vs-schema-test004, rdf-containers-syntax-vs-schema-test007, rdf-containers-syntax-vs-schema-test008, rdf-ns-prefix-confusion-test0011, rdf-ns-prefix-confusion-test0012, rdf-ns-prefix-confusion-test0013, rdf-ns-prefix-confusion-test0014, rdfms-abouteach-error001 (must be refused), rdfms-identity-anon-resources-test004, rdfms-rdf-names-use-test-031
- ground :outside (`parse_type_resource`: rdf:parseType="Resource" (7.2.18)): 6
  - rdf-ns-prefix-confusion-test0005, rdfms-empty-property-elements-test004, rdfms-empty-property-elements-test006, rdfms-empty-property-elements-test010, rdfms-empty-property-elements-test012, rdfms-seq-representation-test001
- ground :outside (`reification`: rdf:ID on a property element (7.3)): 6
  - rdfms-empty-property-elements-test005, rdfms-empty-property-elements-test011, rdfms-not-id-and-resource-attr-test004, rdfms-rdf-id-error003 (must be refused), rdfms-syntax-incomplete-test004, xmlbase-test004
- ground :outside (`other_root`: a root element other than rdf:RDF (7.2.1)): 1
  - rdf-element-not-mandatory-test001
- ground :outside (`parse_type_literal`: rdf:parseType="Literal" (7.2.17)): 1
  - xml-canon-test001

## Real files, read end to end (measurements; provisional: P1)

What reasoning over a file gave is reported as measured. Nothing is promised about reasoning over real files. The harness named no base for a file: each names its own or needs none, or it is refused for want of one. The harness handed over no document for an `owl:imports`.

### prov-o.owl

- 112346 bytes; sha256 `02a4d7409ee3e1f697a04e4980d8d208a847cc7fa5180ca0d187540abb66919f`.
- Read in 0.024 s: 1169 triples, of which 1146 distinct.
- Canonical text of the set: 185562 bytes, beside the bound of 8388608 bytes (8 MiB) on what a reader gives.
- Text values: 513, of which 314 distinct. The design's §8 has 513, of which 314 distinct, counted by a walker that is not the reader: the same.
- `owl:imports`: the file states none.
- Round trip: the canonical text read back at the same digest.
- Reasoning under the budget above: 103216 facts and 0 conflicts in 23.6 s; the closure completed. Counted against the budget: facts 103216, conflicts 0, instances 46, premises 114, rounds 4, work 20913179.

### skos.rdf

- 28966 bytes; sha256 `e79633b8d0564816cee8a99f5c9acf9a0e6fc7257c7209acd684ecad53a89dd6`.
- Read in 0.011 s: 254 triples, of which 252 distinct.
- Canonical text of the set: 46066 bytes, beside the bound of 8388608 bytes (8 MiB) on what a reader gives.
- Text values: 97, of which 95 distinct. The design's §8 has 97, of which 95 distinct, counted by a walker that is not the reader: the same.
- `owl:imports`: the file states none.
- Round trip: the canonical text read back at the same digest.
- Reasoning under the budget above: 10253 facts and 0 conflicts in 2.2 s; the closure completed. Counted against the budget: facts 10253, conflicts 0, instances 3, premises 6, rounds 3, work 2032284.

End of the report: every part above ran to its end.
