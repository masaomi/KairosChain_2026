# The harness (beside the tests, not part of the library)

The harness runs W3C's test cases and reads real ontology files as a host of the library would, through the
library's public interface, and writes a report of what was observed. The cases and the expected results are
W3C's. The harness, its tables, its instruments and its report are the author's (design S2-5), so they are part
of what a review of the implementation reads.

One run does three things and writes one report:

```
the OWL 2 test cases of the RL profile  ->  per test type, four groups by W3C's word
W3C's RDF/XML syntax test cases         ->  a measurement of the RDF/XML reader, by a list of sides
PROV-O and SKOS                         ->  a measurement: read end to end, and what reasoning gave
```

## What it reads, and at which digests

No file of W3C's and no real file is in this repository. Each is read from outside it, and only at a sha256.
An input that is absent or has another digest is an error of the run: the run names it, ends with a non-zero
exit and writes no report. An input is never skipped and never counted as zero cases.

| Input | sha256, or where it is named |
|---|---|
| `2009_11_owl-test_profile-RL.rdf`, the OWL test manifest (one file) | `6415369555af022fedd0fe9a7d6b56eb274f89284e4109d7303540ec75c76988` |
| W3C's RDF/XML syntax test cases, the archive `TESTS.tar.gz` extracted | `rdfxml_cases.sha256`: one line for each of the 298 files read (169 documents, 128 expected graphs, the manifest) |
| `prov-o.owl` | `02a4d7409ee3e1f697a04e4980d8d208a847cc7fa5180ca0d187540abb66919f` |
| `skos.rdf` | `e79633b8d0564816cee8a99f5c9acf9a0e6fc7257c7209acd684ecad53a89dd6` |

The digests are in `SOURCES` of `run.rb`, with the counts the design's §8 measured in the two manifests. Before
it runs a case the harness holds the counts it takes from each manifest against those (91 OWL cases, 86 with a
premise in RDF/XML, 124 embedded documents; 162 listed RDF/XML cases, 122 and 40). A difference is an error of
the run.

## How to run it

```
ruby -Ilib harness/run.rb --owl <2009_11_owl-test_profile-RL.rdf> --rdfxml <dir of the extracted cases> \
     --real <prov-o.owl> --real <skos.rdf> \
     --out harness/reports/<name>.md --date <date> --commit <commit>
```

Every input is needed. The harness does not call git and does not read the clock for a date: the report says
the commit and the date the command line gave, or "not given". The report is written once, after every part
ran to its end, and its last line says so: "End of the report: every part above ran to its end." It is a new file: where
something stands at `--out` already, the run stops before its first case and leaves it as it is. Where the writing itself
is cut off, by a full disk for one, a part of the report stands there, without that line.

The harness names no bounds in its loads, so the reader's defaults are in force, and it names no base for the
manifest, for a document embedded in it or for a real file. For a document of the RDF/XML cases it names the
address the suite's README gives.

## How to read the four groups

Each OWL case is loaded and reasoned over, and what was observed is given one of W3C's words. The rows are
tried in order and the first that applies gives the word (`RESULT_TABLE` in `owl_cases.rb`; the report prints it):

| | Observed | W3C's word |
|---|---|---|
| 1 | an input was refused: the premise, an imported document, or the document asked about; or the case gives no RDF/XML of an imported document or of the document asked about | Error |
| 2 | a text value of an input has a datatype outside the supported map | Error |
| 3 | the conclusion asked about is derived; or, where consistency is asked, the closure holds a conflict | True |
| 4 | the closure stopped before its fixed point; or the search for an assignment of the blank nodes asked about was cut short, and nothing asked about is known to be missing | Error |
| 5 | the closure is complete, and no row above applies | Unknown |

An inconsistent premise entails any document. The library derives nothing from a conflict (INV-2 of the closed design
declares it), so where an entailment is asked a conflict gives no word: True for it would count a conflict falsely
found as an entailment reached. The report lists every case that asks for an entailment over such a premise, with the
conflicts and whatever its word. It also names every closure that stopped, whatever word its case got.

The harness never answers False and never calls an ontology consistent. So per test type the report counts
four groups, each by W3C's word:

| Test type, W3C's answer | W3C's answer reached | nothing found against it | a MUST NOT broken | not shown |
|---|---|---|---|---|
| positive entailment, True | True | — | — | Unknown, Error |
| negative entailment, False | — | Unknown | True | Error |
| consistency, False | — | Unknown | True | Error |
| inconsistency, True | True | — | — | Unknown, Error |

- "W3C's answer reached" is the only group that shows reasoning.
- "Nothing found against it" is no evidence of reasoning: a rule set that derived nothing would fill it. The
  report never adds it to the first group, and it gives no pass rate.
- "A MUST NOT broken" is a defect, or a departure that has to be declared.
- "Not shown" may be a defect, or the incompleteness of the rule set itself.
- The counts of the types overlap, since a case can have two types.

Every case outside the first group is named, with W3C's status of it (approved, proposed, or none stated) and
with what was missing or wrongly derived. For a conclusion that was not derived the report names the triples
without a blank node that are absent, or says that those are present and that no assignment of its blank nodes
exists. Triples that share a blank node are asked about together, as one group: when a group has no assignment,
all its triples count as missing, also those that would have one alone. Of these triples, and of the conflicts of a
closure, the report shows ten and says how many more there are. A case W3C marks for the Direct Semantics only is run
and is named and counted apart: the library applies the rules to RDF graphs. A case in which the library raises an
error, where it has a result or a refusal to give, is caught for that one case, gets Error, and is named apart as a
defect of the library.

## What the list of sides is

The RDF/XML reader carries a declared part of RDF/XML and refuses every other construct by name. A reader that
decided by its own refusals which of W3C's cases judge it could refuse a document inside its declared part and
still seem to agree. So the side of each case is taken from a list: `sides/sides_suite.tsv` says, for each of
the 169 documents of the suite, `inside`, `outside` or `unreadable`, and for `outside` the first construct
outside the declared part. A walker made the list (`sides/rdfxml_sides.rb`). It shares the XML parser with the
reader and no other code, and it was written by a context that had not read the reader; `sides/README.md` says
what that context had seen. Each run checks that the list is what the walker gives on the pinned documents, and
the report names the sha256 of both.

| The list says | W3C says | It agrees when | Otherwise |
|---|---|---|---|
| inside | must be read | the graph equals W3C's N-Triples up to a one-to-one renaming of blank nodes | it disagrees |
| inside | must be refused | the reader refused it for a fault (ground `:fault`) | it disagrees |
| outside | either | it was refused: counted apart, as "refused as listed outside" | a reading disagrees |
| unreadable | must be refused | the reader refused it for a fault, or for a name the XML parser does not read | it disagrees |
| unreadable | must be read | never: the parser the walker and the reader share may be what is wrong | it disagrees |

A refusal that has no ground of a reader is a disagreement on every side. A disagreement is a defect, and the
report names each with its ground and position. Among the cases refused as listed outside the report also names two
differences that are not disagreements: a refusal on another ground than `:outside` (for a document that must be
read, a wrong ground), and a refusal that names another construct than the walker did. `Sides::NAMES` in
`sides_list.rb` is the one table that sets the two vocabularies beside each other.

## The files

- `run.rb`: the inputs and their digests, the checks made before a case runs, the run.
- `owl_cases.rb`: the OWL cases, the table of words and the four groups.
- `assignment.rb`: the search for an assignment of the blank nodes of a conclusion to terms of the closure. It
  is bounded by a count of steps. A search cut short is Error, unless something asked about is known to be missing:
  that decides by itself.
- `rdfxml_cases.rb`, `sides_list.rb`: the measurement of the reader, and the list of sides.
- `ntriples.rb`, `graph_compare.rb`: W3C's expected graphs, and whether two graphs are the same up to a
  one-to-one renaming of blank nodes. Their triples never enter a knowledge base. They are made of the library's own
  terms. Each text value is held against the line it was read from, so that a class of text values that loses something
  when a value is made does not lose it unseen on both sides. That two blank nodes stay two, and what the class of text
  values calls equal, is held by the tests of the instruments.
- `round_trip.rb`: for every set read from RDF/XML, its canonical text is loaded again as DSL text under the
  set's digest and must give the same digest.
- `real_files.rb`: a real file read end to end, and what reasoning over it gave, as measured.
- `report.rb`: the report. It holds names of cases, counts, grounds, positions and single triples, and no
  document: whatever comes from a document or a manifest is cut in length.
- `common.rb`: an error of the run, a failure of the library, a refusal as a record keeps it.
- `reports/`: reports of runs, kept as written.

The harness's own tests are `test/test_harness.rb`, `test/test_harness_sides.rb` and
`test/test_harness_instruments.rb`. They are the author's and need none of the outside files: every document in
them was written for the test, and none is W3C's.

## What none of it shows

- What the reader gives for the documents embedded in the OWL manifest is held against nothing. A reader that lost a
  triple of a conclusion would make that conclusion easier to derive. The report gives the number of their triples,
  so that a change of it between two runs can be seen.
- The time the XML parser, or the reader itself, spends on a text within the bounds is not measured. The times
  in a report are of one run on one machine.
- The cases exercise a small part of RDF/XML and of OWL 2 RL. Agreement on them is not a conformance claim.
- A triple asked about is looked up as it is written, not by its value: a text value that the closure does not
  hold counts as absent, even where it is the same value as one the closure holds (`01` for `1`).
- An `owl:imports` is satisfied only by a document the harness hands over. It hands over the one the manifest
  carries for a case, and none for a real file; the report says what a real file imports.
- The harness's own code runs inside the guard that catches a failure of the library, so an error of the
  harness in one case would be named there too. The place of the raise is in the report: one under `harness/`
  is the harness's own.
- What rests on the five provisional answers of the design's §7 (the two measurements, the declared set, the
  list of sides, the entity rule, the library's word `:conflict_free`) is marked as provisional in a report.
