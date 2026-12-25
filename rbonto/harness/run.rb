# frozen_string_literal: true

# The harness beside the tests (design S2-5): runs W3C's test cases and reads real files as a host of the library
# would, and writes what was observed. It is not part of the library. No file of W3C's and no real file it reads is
# in the repository: each is read from outside it, and only at the sha256 named here or in the committed list of
# digests.
#
#   ruby -Ilib harness/run.rb --owl <2009_11_owl-test_profile-RL.rdf> \
#        --rdfxml <dir of the extracted RDF/XML test cases> \
#        --real <prov-o.owl> --real <skos.rdf> \
#        --out harness/reports/<name>.md --date <date> --commit <commit>
#
# Every input is needed. One that is absent or has another digest is an error of the run: the run names it, ends
# with a non-zero exit and writes no report. A report is one new file: where something stands at --out already, that is
# an error of the run too. The harness does not call git and does not read the clock for a date: the commit and the date
# in the report are what the command line gives.

require "fileutils"
require "optparse"
require "prism"
require "rexml/rexml"
$LOAD_PATH.unshift(File.expand_path("../lib", __dir__)) unless $LOAD_PATH.include?(File.expand_path("../lib", __dir__))
require "rbonto"
require_relative "common"
require_relative "owl_cases"
require_relative "rdfxml_cases"
require_relative "real_files"
require_relative "sides_list"
require_relative "report"

module Rbonto
  module Harness
    # What the harness reads, by digest. The files themselves stay outside the repository. counts and walker
    # are what the design's §8 measured: the run holds its own counts against the first, and the report sets
    # the reader's counts of text values beside the second, which a walker that is not the reader counted.
    SOURCES = {
      owl_manifest: {
        name: "2009_11_owl-test_profile-RL.rdf",
        from: "W3C OWL 2 test cases, profile RL export of 2009-11",
        sha256: "6415369555af022fedd0fe9a7d6b56eb274f89284e4109d7303540ec75c76988",
        counts: OwlCases::W3C_COUNTS
      },
      rdfxml_cases: {
        from: "https://www.w3.org/2013/RDFXMLTests/TESTS.tar.gz",
        archive_sha256: "7dcee260a32a5ab2bf003e1cc1cbd0c4076cb6c5f62b8b6907691a0e42ddf19a",
        digests: File.expand_path("rdfxml_cases.sha256", __dir__),
        counts: RdfxmlCases::W3C_COUNTS,
        sides: Sides::LIST,
        walker: Sides::WALKER
      },
      real: {
        "prov-o.owl" => { from: "https://www.w3.org/ns/prov-o.owl",
                          sha256: "02a4d7409ee3e1f697a04e4980d8d208a847cc7fa5180ca0d187540abb66919f",
                          walker: { text_values: 513, distinct_text_values: 314 } },
        "skos.rdf" => { from: "https://www.w3.org/2009/08/skos-reference/skos.rdf",
                        sha256: "e79633b8d0564816cee8a99f5c9acf9a0e6fc7257c7209acd684ecad53a89dd6",
                        walker: { text_values: 97, distinct_text_values: 95 } }
      }
    }.freeze

    # A whole run: what it ran under and what each part gave. manifest: OwlCases::Manifest. documents: the
    # embedded documents, each read by itself. owl: the runs of the OWL cases. rdfxml: the runs of the RDF/XML
    # cases. real: the measurements of the real files.
    Result = Data.define(:ran_under, :manifest, :documents, :owl, :rdfxml, :real)

    module_function

    def main(argv, sources: SOURCES)
      opts = { real: [] }
      OptionParser.new do |o|
        o.on("--owl PATH") { |v| opts[:owl] = v }
        o.on("--rdfxml DIR") { |v| opts[:rdfxml] = v }
        o.on("--real PATH") { |v| opts[:real] << v }
        o.on("--out PATH") { |v| opts[:out] = v }
        o.on("--date DATE") { |v| opts[:date] = v }
        o.on("--commit COMMIT") { |v| opts[:commit] = v }
      end.parse(argv)

      out = opts[:out]
      raise RunError, "something stands at #{out} already, and a report is a new file" if out && (File.exist?(out) || File.symlink?(out))

      text = Report.render(run(opts, sources: sources))
      # The report is written once, when every part has run to its end, and over nothing: what has come to stand at its
      # place since the run began is left as it is. It is UTF-8, whatever encodings the host writes files in.
      if out
        FileUtils.mkdir_p(File.dirname(out))
        File.write(out, text, mode: "wbx")
      else
        puts text
      end
      0
    rescue RunError, OptionParser::ParseError, SystemCallError => e
      # Not with warn, which says nothing where Ruby's warnings are off.
      $stderr.puts "The harness run stopped, and wrote no whole report: #{e.message}"
      1
    end

    # paths: { owl:, rdfxml:, real: [...], commit:, date: }. Everything that can be an error of the run is met
    # before the first case is run: each input at its digest, the counts of the two manifests against the
    # design's, the list of sides against its walker, each expected graph read.
    def run(paths, sources: SOURCES, budget: Engine::DEFAULT_BUDGET, kb: KnowledgeBase.standard(sink: MemorySink.new))
      owl = sources.fetch(:owl_manifest)
      suite = sources.fetch(:rdfxml_cases)
      raise RunError, "the input #{owl[:name]} is absent: no path was given for it (--owl)" if paths[:owl].nil?
      raise RunError, "the RDF/XML test cases are absent: no directory was given for them (--rdfxml)" if paths[:rdfxml].nil?

      manifest = OwlCases.read_manifest(paths[:owl], sha256: owl[:sha256])
      OwlCases.check_counts(manifest.cases, owl[:counts])

      digests = RdfxmlCases.digests(suite[:digests])
      files = RdfxmlCases.verify(paths[:rdfxml], digests)
      sides = Sides.read(suite[:sides])
      checked = Sides.check(dir: paths[:rdfxml], documents: digests.keys.select { |p| p.end_with?(".rdf") }.sort_by(&:b),
                            list: suite[:sides], walker: suite[:walker])
      prepared = RdfxmlCases.prepare(paths[:rdfxml], digests, sides, counts: suite[:counts])

      real = sources.fetch(:real).map do |name, source|
        given = Array(paths[:real]).select { |p| File.basename(p) == name }
        raise RunError, "the input #{name} is absent: no path was given for it (--real)" if given.empty?
        raise RunError, "the input #{name} was given #{given.size} times" if given.size > 1

        Harness.read_at(given.first, sha256: source[:sha256], name: name)
        [given.first, source]
      end
      unknown = Array(paths[:real]).map { |p| File.basename(p) } - sources.fetch(:real).keys
      raise RunError, "no digest is named for #{unknown.join(', ')}" unless unknown.empty?

      ran_under = {
        commit: Harness.bounded(paths[:commit] || "not given", 80), date: Harness.bounded(paths[:date] || "not given", 40),
        kernel: Rbonto::VERSION, ruby: RUBY_VERSION, rexml: REXML::VERSION, prism: Prism::VERSION,
        budget: budget.to_h, default_budget: budget == Engine::DEFAULT_BUDGET, limits: RDFXML::DEFAULT_LIMITS.to_h,
        search_steps: Assignment::MAX_STEPS, compare_steps: GraphCompare::MAX_STEPS,
        pinned: KnowledgeBase::PINNED.keys.to_h { |name| [name, kb.set(name)&.digest] },
        owl: owl.slice(:name, :from, :sha256),
        suite: { from: suite[:from], archive_sha256: suite[:archive_sha256], files: files, manifest_sha256: digests["manifest.ttl"],
                 list: File.basename(suite[:digests]), list_sha256: Digest::SHA256.hexdigest(File.binread(suite[:digests])) },
        sides: checked.merge(list: File.basename(suite[:sides]), walker: File.basename(suite[:walker])),
        real: real.to_h { |path, source| [File.basename(path), source] }
      }
      Result.new(ran_under: ran_under, manifest: manifest,
                 documents: OwlCases.read_documents(OwlCases.documents(manifest.cases)),
                 owl: OwlCases.run(manifest.cases, kb: kb, budget: budget),
                 rdfxml: RdfxmlCases.run(prepared),
                 real: real.map { |path, source| RealFiles.measure(path, sha256: source[:sha256], kb: kb, budget: budget) })
    end
  end
end

exit(Rbonto::Harness.main(ARGV)) if $PROGRAM_NAME == __FILE__
