# frozen_string_literal: true

# Every test in this directory is the author's test (design INV-5): written by
# the same context that wrote the library. Independent judgment comes from the
# W3C RL test suite (slice 2) and the multi-LLM implementation review.

require "minitest/autorun"
require "rbonto"

module RbontoTest
  EX = "http://example.org/t#"

  # One standard knowledge base, built once: loading the pinned sets checks
  # their digests.
  def self.standard = @standard ||= Rbonto::KnowledgeBase.standard(sink: Rbonto::MemorySink.new)

  module_function

  def ex(local) = "#{EX}#{local}"

  # A fact set text: its own Evolve, the EX prefix, then the given lines.
  def facts_text(lines, evolve: "Evolve(deny: :all)")
    ([evolve, %(Prefix(:EX, "#{EX}"))] + Array(lines)).join("\n")
  end

  # T(...) lines for an RDF list of the given member texts, headed by Blank(:"#{name}1").
  def list_lines(name, members)
    members.each_with_index.flat_map do |m, i|
      node = "Blank(:#{name}#{i + 1})"
      rest = i + 1 < members.size ? "Blank(:#{name}#{i + 2})" : "RDF.nil"
      ["T(#{node}, RDF.first, #{m})", "T(#{node}, RDF.rest, #{rest})"]
    end
  end

  # Load a fact set into a knowledge base and reason over it.
  def reason(lines, kb: RbontoTest.standard, rules: "owl2_rl", grant: :confirmed, name: "t")
    out = kb.load(name, text: facts_text(lines), source: "#{name}.rb", grant: grant)
    raise "load refused: #{out.record[:why]}" unless out.effective

    out.kb.reason(facts: [name], rules: rules)
  end

  # A term written in the DSL (with the EX prefix), as the library resolves it.
  def term(text)
    node = Rbonto::Reader.read("T(#{text}, #{text}, #{text})", source: "(term)").first
    resolver = Rbonto::Resolver.new(source: "t.rb", scope: "t")
    resolver.define_prefix(Rbonto::Reader.read(%(Prefix(:EX, "#{EX}")), source: "(term)").first)
    resolver.term(node.args.first, node.span)
  end

  # A triple written as DSL, e.g. "EX.a, OWL.sameAs, EX.b".
  def triple(text)
    text.split(/,\s*(?![^()]*\))/).map { |t| term(t.strip) }
  end
end
