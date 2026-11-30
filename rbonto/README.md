# rbonto (provisional name)

An OWL 2 RL library for Ruby whose rules, datatype table and change rules are data of one
structure: nodes read from Ruby syntax by Prism and never executed. Slice 1 of the design in
`log/owl_ontology_design_20261129/02_library_design_v*.md` (the repository it was first written in).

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

- `lib/` — the kernel, the only code: reader, store, engine, change interface.
- `data/owl2_rl.rb` — the 78 OWL 2 RL/RDF rules (W3C OWL 2 Profiles §4.3), pinned by digest.
- `data/rl_datatypes.rb` — the 32 datatypes OWL 2 RL supports, pinned by digest.
- `test/` — author's tests, one file at a time (`for f in test/test_*.rb; do ruby -Ilib -Itest "$f"; done`); `test/fixtures/` holds the rows of
  W3C Tables 4–9 extracted by `tools/extract_rl_rule_tables.rb`, with W3C's notice.

Ruby 3.4 with its default gem Prism 1.5 and bundled minitest; no other dependency, no network.
Name, licence and publication are undecided.
