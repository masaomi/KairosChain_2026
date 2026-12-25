# The list of sides, and the walker that makes it

The RDF/XML reader of this library carries a declared part of RDF/XML and refuses every other construct by name.
It is measured against W3C's RDF/XML syntax test cases. Which of those cases fall inside the declared part is not
the reader's to say: `sides_suite.tsv` says it, and the harness takes a case's side from that file and never from
the reader's refusal. What is a disagreement between the reader and the list, and what is a difference that is only
named, is in `harness/README.md`.

| File | What it is |
|---|---|
| `rdfxml_sides.rb` | the walker: for a document, `inside`, `outside` (with the first construct outside the set) or `unreadable` |
| `sides_suite.tsv` | its output for the 169 documents of the suite, paths relative to the suite's directory, sorted |
| `selftest.rb`, `mutate.rb` | the walker author's own tests: synthetic documents, and 81 changes to the walker on which those tests are tried |

## Who wrote it, and what that context had seen

The walker and the list were written on 2026-12-24 by a context that had not read the reader. It was given the text
of the declared set, W3C's RDF 1.1 XML Syntax and the suite, and the rule to open nothing of the library or of its
harness. Its own account of what it had seen:

- The background of its instructions carried the totals a draft of the reader had given on the suite (of the 122
  documents that must be read, 72 agreed and 50 were refused as outside the set). It says that no rule of the
  walker changed after it had computed its own counts.
- It read the file that records where the suite was downloaded from.
- Its tests are its own and are not independent of it: 202 synthetic documents, and 81 changes to the walker of
  which 80 make a test fail or raise (the remaining one changes nothing for any document of the suite). They do not
  hold the walker whole: changes outside those 81 can move a side unseen by them. `test/test_rdfxml_sides.rb` holds
  the list and the walker at their sha256.

## What the list says

Over the 162 cases the suite's manifest lists outside comments: of the 122 documents that must be read, 72 are
inside and 50 outside; of the 40 that must be refused, 34 are inside and 6 outside; none is unreadable. Over all 169
documents: of the 128 that must be read, 72 are inside and 56 outside; of the 41 that must be refused, 34 are inside
and 7 outside. First constructs outside the set, over the 169: a property attribute 26,
`rdf:li` as a property element 13, `rdf:ID` on a property element 10, `rdf:parseType="Literal"` 9,
`rdf:parseType="Resource"` 4, a root other than `rdf:RDF` 1.

A document's side follows from the constructs it uses, whether or not it is faulty. So a document that is wrong
with constructs of the set alone is `inside`, and a document that has a fault and a construct outside the set is
`outside` (six of the 40).

## Readings the walker's author settled

- A name the Recommendation forbids where it stands (productions 7.2.5 to 7.2.7) is a fault, not a construct
  outside the set. `rdf:li` is outside only as a property element.
- An attribute whose name XML reserves is passed over, as the Recommendation's section 6.1.2 has it. Every other
  attribute without a prefix is outside, the five that section 6.1.4 accepts for older documents among them.
- An element whose name XML reserves is outside. "No prefix" there means no prefix in the name as written,
  whatever the namespace, since the Recommendation tests the prefix and the local name only.
- An encoding is compared without regard to case.

## Limits

- The walker has no bound on nesting. It is run on the suite's pinned documents and on nothing else.
- Whether a document is well-formed is the XML parser's judgment (REXML), with two checks of the walker's own.
  Faults of RDF/XML are not looked for.
- The walker shares the XML parser with the reader, and no other code.

## Changing it

The list and the walker were committed before the reader. A later change to either is a commit of its own that
says why. The harness run checks that the list is what the walker gives on the pinned documents, and the report
names the digests of both.

To make the list again, from the suite's directory:

    ruby <path to>/rdfxml_sides.rb $(find . -name '*.rdf' | sed 's|^\./||' | LC_ALL=C sort) > sides_suite.tsv
