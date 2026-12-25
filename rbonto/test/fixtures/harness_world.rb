# frozen_string_literal: true

require "digest"
require "fileutils"

# What the author's tests of the harness run on: manifests, documents, expected graphs and lists written by the
# author for the tests. None of it is W3C's, and none of it is one of the files the harness run reads.
module HarnessWorld
  RDFNS = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
  TEST = "http://www.w3.org/2007/OWL/testOntology#"
  HOME = "http://www.w3.org/2013/RDFXMLTests/"
  E = "http://example.org/h#"
  WALKER = File.expand_path("../../harness/sides/rdfxml_sides.rb", __dir__)

  SUB = '<rdfs:Class rdf:ID="C"><rdfs:subClassOf rdf:resource="#D"/></rdfs:Class><e:C rdf:ID="a"/>'
  CLASH = '<rdfs:Class rdf:ID="C"><owl:disjointWith rdf:resource="#D"/></rdfs:Class><e:C rdf:ID="a"/><e:D rdf:about="#a"/>'

  module_function

  def esc(text) = text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
  def sha(path) = Digest::SHA256.hexdigest(File.binread(path))

  # The encodings a host can have set for files: the one their bytes are in, and the one text is turned into.
  def under_each_host_encoding
    was = [Encoding.default_external, Encoding.default_internal]
    [[Encoding::UTF_8, nil], [Encoding::BINARY, nil], [Encoding::UTF_8, Encoding::ISO_8859_1], [Encoding::ISO_8859_1, Encoding::UTF_8]].each do |host|
      Encoding.default_external, Encoding.default_internal = host
      yield host.join(" to ")
    end
  ensure
    Encoding.default_external, Encoding.default_internal = was
  end

  # --- an OWL manifest ----------------------------------------------------------

  def ontology(body, base: "http://example.org/h")
    %(<rdf:RDF xmlns:rdf="#{RDFNS}" xmlns:rdfs="http://www.w3.org/2000/01/rdf-schema#" xmlns:owl="http://www.w3.org/2002/07/owl#" ) +
      %(xmlns:e="#{E}" xml:base="#{base}">#{body}</rdf:RDF>)
  end

  # parts: the documents of the case by the name of their property (rdfXmlPremiseOntology ...), and
  # importedOntology with the IRI of the node that carries an imported document.
  def owl_case(id, types, parts = {}, status: nil, semantics: [])
    typed = types.map { |t| %(<rdf:type rdf:resource="#{TEST}#{t}"/>) }.join
    said = (status ? %(<test:status rdf:resource="#{TEST}#{status}"/>) : "") +
           semantics.map { |s| %(<test:semantics rdf:resource="#{TEST}#{s}"/>) }.join
    docs = parts.map do |name, text|
      name == :importedOntology ? %(<test:importedOntology rdf:resource="#{text}"/>) : "<test:#{name}>#{esc(text)}</test:#{name}>"
    end.join
    %(<test:TestCase rdf:about="http://example.org/case/#{id}"><test:identifier>#{id}</test:identifier>#{typed}#{said}#{docs}</test:TestCase>)
  end

  def manifest(*cases, extra: "")
    %(<?xml version="1.0"?>\n<!DOCTYPE rdf:RDF [<!ENTITY test "#{TEST}">]>\n) +
      %(<rdf:RDF xmlns:rdf="#{RDFNS}" xmlns:test="&test;" xmlns:owl="http://www.w3.org/2002/07/owl#">#{cases.join}#{extra}</rdf:RDF>)
  end

  # Eight cases: one of each way a case can end, one for the Direct Semantics only, one that is not run.
  def owl_manifest
    imported = ontology('<rdfs:Class rdf:about="http://example.org/h#C"><rdfs:subClassOf rdf:resource="http://example.org/h#D"/></rdfs:Class>',
                        base: "http://example.org/imported")
    extra = %(<owl:Thing rdf:about="http://example.org/case/doc"><test:importedOntologyIRI rdf:resource="http://example.org/imported"/>) +
            %(<test:rdfXmlInputOntology>#{esc(imported)}</test:rdfXmlInputOntology></owl:Thing>)
    importing = ontology('<owl:Ontology rdf:about=""><owl:imports rdf:resource="http://example.org/imported"/></owl:Ontology><e:C rdf:ID="a"/>')
    manifest(
      owl_case("pos", %w[PositiveEntailmentTest ConsistencyTest], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlConclusionOntology: ontology('<e:D rdf:about="#a"/>') }, status: "Approved"),
      owl_case("far", %w[PositiveEntailmentTest], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlConclusionOntology: ontology('<e:Z rdf:about="#a"/>') }, status: "Approved"),
      owl_case("con", %w[ConsistencyTest], { rdfXmlPremiseOntology: ontology(CLASH) }, status: "Proposed"),
      owl_case("neg", %w[NegativeEntailmentTest ConsistencyTest], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlNonConclusionOntology: ontology('<e:Z rdf:about="#a"/>') }),
      owl_case("inc", %w[InconsistencyTest], { rdfXmlPremiseOntology: ontology(CLASH) }, status: "Approved"),
      owl_case("imp", %w[PositiveEntailmentTest], { rdfXmlPremiseOntology: importing, rdfXmlConclusionOntology: ontology('<e:D rdf:about="#a"/>'),
                                                    importedOntology: "http://example.org/case/doc" }),
      owl_case("direct", %w[PositiveEntailmentTest], { rdfXmlPremiseOntology: ontology(SUB), rdfXmlConclusionOntology: ontology('<e:Z rdf:about="#a"/>') },
               status: "Approved", semantics: %w[DIRECT]),
      owl_case("fs", %w[InconsistencyTest], { fsPremiseOntology: "Ontology()" }, status: "Approved"),
      extra: extra
    )
  end

  OWL_COUNTS = {
    cases: 8,
    types: { "PositiveEntailmentTest" => 4, "ConsistencyTest" => 3, "NegativeEntailmentTest" => 1, "InconsistencyTest" => 2 },
    rdfxml_premise: 7,
    rdfxml_premise_types: { "PositiveEntailmentTest" => 4, "ConsistencyTest" => 3, "NegativeEntailmentTest" => 1, "InconsistencyTest" => 1 },
    direct_only: 1,
    status: { "Approved" => 5, "Proposed" => 1, nil => 2 },
    documents: { premise: 7, conclusion: 4, nonconclusion: 1, input: 1 }
  }.freeze

  # --- a suite of RDF/XML cases ---------------------------------------------------

  def doc(body) = %(<rdf:RDF xmlns:rdf="#{RDFNS}" xmlns:e="#{E}">#{body}</rdf:RDF>)

  # Seven listed cases and one the manifest comments out. Each row: the name of the case, its type, its
  # document, the N-Triples expected of it (nil for a document that must be refused), and the line the walker
  # gives the document.
  SUITE = [
    ["ok-1", "TestXMLEval", "ok/test001", '<e:C rdf:about="rel"><e:p><e:D/></e:p></e:C>',
     "<#{HOME}ok/rel> <#{RDFNS}type> <#{E}C> .\n_:b <#{RDFNS}type> <#{E}D> .\n<#{HOME}ok/rel> <#{E}p> _:b .\n", "inside\t-"],
    ["ok-2", "TestXMLEval", "ok/test002", '<e:C rdf:about="http://example.org/a" e:p="v"/>',
     "<http://example.org/a> <#{E}p> \"v\" .\n", "outside\tproperty_attribute"],
    ["ok-3", "TestXMLEval", "ok/test003", '<e:C rdf:about="http://example.org/a"/>',
     "<http://example.org/a> <#{RDFNS}type> <#{E}Other> .\n", "inside\t-"],
    ["bad-1", "TestXMLNegativeSyntax", "bad/error001", '<e:C rdf:about="http://example.org/a" rdf:nodeID="b"/>', nil, "inside\t-"],
    ["bad-2", "TestXMLNegativeSyntax", "bad/error002", '<e:C rdf:about="http://example.org/a" rdf:bagID="b" e:p="v"/>', nil,
     "outside\tproperty_attribute"],
    ["bad-3", "TestXMLNegativeSyntax", "bad/error003", '<e:C rdf:about="http://example.org/a"/>', nil, "inside\t-"],
    ["bad-4", "TestXMLNegativeSyntax", "bad/error004", '<rdf:Bag><rdf:li rdf:aboutEach="x"/></rdf:Bag>', nil, "outside\tli"]
  ].freeze
  SUITE_COUNTS = { listed: 7, must_read: 3, must_refuse: 4 }.freeze

  # Writes a suite under dir/suite, with its list of digests and its list of sides beside it. rows: as SUITE,
  # the document given whole when it does not start with an element of its own (so a broken text can stand).
  # Returns { dir:, digests:, sides: } as paths.
  def write_suite(dir, rows = SUITE)
    suite = File.join(dir, "suite")
    files = {}
    rows.each do |_, _, path, body, expected, _|
      files["#{path}.rdf"] = body.start_with?("<rdf:RDF") ? body : doc(body)
      files["#{path}.nt"] = expected if expected
    end
    entry = lambda do |name, type, path, expected|
      "<##{name}> a rdft:#{type};\n  mf:name \"#{name}\";\n  mf:action <#{path}.rdf>#{expected ? ";\n  mf:result <#{path}.nt>" : ''} .\n\n"
    end
    first = rows.first
    files["manifest.ttl"] = "<> rdf:type mf:Manifest ;\n  mf:entries (\n#{rows.map { |r| "    <##{r[0]}>" }.join("\n")}\n    #<#off-1>\n  ) .\n\n" +
                            rows.map { |name, type, path, _, expected, _| entry.call(name, type, path, expected) }.join +
                            entry.call("off-1", first[1], first[2], first[4]).gsub(/^/, "#")
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(suite, path)))
      File.write(File.join(suite, path), text)
    end
    digests = File.join(dir, "suite.sha256")
    File.write(digests, "# digests\n#{files.keys.sort.map { |p| "#{sha(File.join(suite, p))}  #{p}" }.join("\n")}\n")
    sides = File.join(dir, "sides.tsv")
    File.write(sides, rows.sort_by { |r| "#{r[2]}.rdf".b }.map { |r| "#{r[2]}.rdf\t#{r[5]}\n" }.join)
    { dir: suite, digests: digests, sides: sides }
  end

  # --- a whole world: what one harness run reads ----------------------------------

  # Writes every input of a run under dir. Returns [paths, sources]: what Harness.run takes.
  def write(dir)
    owl = File.join(dir, "owl-manifest.rdf")
    File.write(owl, owl_manifest)
    suite = write_suite(dir)
    FileUtils.mkdir_p(File.join(dir, "real"))
    tiny = File.join(dir, "real", "tiny.rdf")
    File.write(tiny, ontology(SUB + '<rdf:Description rdf:about="#a"><rdfs:label xml:lang="en">a</rdfs:label><rdfs:comment>a</rdfs:comment></rdf:Description>'))
    plain = File.join(dir, "real", "plain.rdf")
    File.write(plain, ontology('<owl:Ontology rdf:about=""><owl:imports rdf:resource="http://example.org/elsewhere"/></owl:Ontology><e:C rdf:ID="b"/>'))
    sources = {
      owl_manifest: { name: "owl-manifest.rdf", from: "the author's fixture", sha256: sha(owl), counts: OWL_COUNTS },
      rdfxml_cases: { from: "the author's fixture", archive_sha256: "no archive", digests: suite[:digests], counts: SUITE_COUNTS,
                      sides: suite[:sides], walker: WALKER },
      real: { "tiny.rdf" => { from: "the author's fixture", sha256: sha(tiny), walker: { text_values: 2, distinct_text_values: 2 } },
              "plain.rdf" => { from: "the author's fixture", sha256: sha(plain), walker: { text_values: 1, distinct_text_values: 1 } } }
    }
    [{ owl: owl, rdfxml: suite[:dir], real: [tiny, plain], date: "2026-12-24" }, sources]
  end

  def argv(paths, out: nil)
    ["--owl", paths[:owl], "--rdfxml", paths[:rdfxml], *paths[:real].flat_map { |p| ["--real", p] }, "--date", paths[:date],
     *(out ? ["--out", out] : [])]
  end
end
