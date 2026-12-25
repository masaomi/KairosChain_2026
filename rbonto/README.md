# rbonto (provisional name)

An OWL 2 RL library for Ruby whose rules, datatype table and change rules are data of one
structure: nodes read from Ruby syntax by Prism and never executed. Design:
`log/owl_ontology_design_20261129/02_library_design_v*.md` (slice 1) and `05_slice2_library_design_v*.md`
(slice 2, library side), in the repository it was first written in.

```ruby
require "rbonto"
kb = Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new)  # pinned W3C rules and datatypes;
                                                   # a host names its own sink for its records
out = kb.load("body", grant: :confirmed, text: <<~DSL)
  Evolve(allow: [:add], by: :human)
  Prefix(:EX, "http://example.org/body#")
  T(EX.partOf, OWL.inverseOf, EX.hasPart)
  T(EX.finger, EX.partOf, EX.hand)
DSL
closure = out.kb.reason(facts: ["body"])
closure.query(%(Prefix(:EX, "http://example.org/body#")\nT(EX.hand, EX.hasPart, x)))
closure.why([ "http://example.org/body#hand", "http://example.org/body#hasPart",
              "http://example.org/body#finger" ])   # → prp-inv1, OWL 2 Profiles Table 5, Evolve(deny: :all)
```

A file written by others is read as RDF/XML. It cannot carry its own change rule, so the host names one in
the load; a load that names none is refused, and there is no default:

```ruby
out = kb.load("prov", path: "prov-o.owl", syntax: :rdfxml, evolve: "Evolve(deny: :all)", grant: :provisional)
out.record[:why]           # when refused: what was wrong and where
out.record[:ground]        # when its reader refused it, the ground: :outside, :fault, :bound or :base
out.record[:not_carried]   # for :outside, the construct the reader does not carry
out.record[:bound]         # for :bound, the bound that was met
```

- A load that names no syntax reads its text as the library's own DSL, as before. An RDF/XML text loaded that
  way is refused with a syntax error of the DSL reader; name `syntax: :rdfxml`.
- The RDF/XML reader carries a declared part of RDF 1.1 XML Syntax and of XML beneath it
  (`Rbonto::RDFXML::CARRIES`) and refuses the rest by name (`NOT_CARRIED`). It returns a whole document or a
  refusal, never a part; it fetches nothing, follows no import and changes no setting of the process. A refusal
  of the reader says its ground: a construct outside the declared set (`:outside`), a fault of the document
  (`:fault`), a bound that was met (`:bound`), or a relative reference with no absolute base in scope (`:base`). A
  load refused before or after its reader has a ground only when it is refused for its size (`:bound`): for want of a
  change rule, or for another digest than expected, it has none. A relative reference resolves against `xml:base` or
  the `base:` the load names.
- Some refusals for a fault are the XML parser's fault and not the document's. These are the ones known. The parser
  beneath the reader takes two attributes with one local name, one of which may have no prefix, for one when a prefix of
  theirs is declared after them in the tag or was bound otherwise by an element that has ended. It refuses an `xmlns:xml`
  whose value is written with a reference. Inside a document type declaration it stops at a processing instruction, at a
  `#FIXED` value in single quotes, and in some places at a name outside ASCII.
- The record of a refused load gives back what was offered: `:text`, or `:text_base64` when the bytes are not UTF-8.
  Of a file past the bound on its size, which is not read to its end, it gives back neither.
- The reader works within four bounds (`Rbonto::RDFXML::Limits`, named in the load with `limits:`): the bytes of
  the text as it arrived, the bytes after its entity references are replaced, the nesting of its elements, and
  the canonical text of what the reader gives, to which the relative references it resolves are held as well, in a
  count of their own. They act while the text is read. When a load names none, the
  defaults are in force (8 MiB, 8 MiB, 64 levels, 8 MiB). The last cannot be set above what the reader of
  canonical text accepts, so a set a load accepts can be read back.
- The bounds are sizes. The time spent on a text within them is not bounded, and how the XML parser (REXML) and
  the reader's own code behave on hostile input has not been examined: do not hand the reader files of parties
  you do not trust until it has.
- A set read from RDF/XML is kept as any other: its canonical text (`kb.text(name)`) is DSL, and loading that
  text under the set's digest restores it.
- A closure is computed within a budget of counts the host sets (`Rbonto::Engine::Budget`): facts, conflicts,
  rule instances, the premises that instances and conflicts hold, list length and readings, rounds, and steps of
  work. A closure that reached a count says which (`closure.incomplete`) and is never complete; `closure.spent`
  gives what it used. The counts bound what the engine holds and does for the shapes that were tried; a derived
  fact's witness is counted as work only, and `closure.why` calls itself once for each step of a derivation.
- A closure is not complete either, whatever its budget, when a reading of a list goes through a cell that it could also
  come back to: then there is no longest reading. The closure reads such a list without its rounds, so a member that
  stands on a round only is missing. `closure.incomplete` says so, unless a bound ended the reading of the list before it
  came to the round: then it names the bound.
- `closure.consistency` answers `:inconsistent` (a rule concluded false), `:conflict_free` (complete, no
  conflict) or `:unknown` (not complete, no conflict). `:conflict_free` does not claim consistency under OWL.
  `closure.consistent?` is kept and never answers true: false when a conflict was found, nil otherwise.

Layout:

- `lib/` — the kernel, the only code: reader, RDF/XML reader, store, engine, change interface.
- `data/owl2_rl.rb` — the 78 OWL 2 RL/RDF rules (W3C OWL 2 Profiles §4.3), pinned by digest.
- `data/rl_datatypes.rb` — the 32 datatypes OWL 2 RL supports, pinned by digest.
- `test/` — author's tests, one file at a time (`for f in test/test_*.rb; do ruby -Ilib -Itest "$f"; done`); `test/fixtures/` holds the rows of
  W3C Tables 4–9 extracted by `tools/extract_rl_rule_tables.rb`, with W3C's notice.
- `harness/` — W3C's test cases and real files, run as a host would run them, with the reports of those runs
  (`harness/README.md`). The cases are W3C's and stay outside this repository.

Ruby 3.4 with its default gem Prism 1.5 and its bundled gems minitest and REXML 3.4; no other dependency, no network.
Name and publication are undecided; the licence is to be MIT.
