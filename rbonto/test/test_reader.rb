# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

# Slice 1 exit (c), author's test: DSL text is read as syntax only. Executable
# Ruby is refused with its span, and nothing in it runs. Nodes are immutable
# values whose canonical text reads back to the same node.
class TestReader < Minitest::Test
  R = Rbonto::Reader

  def test_accepted_shapes
    nodes = R.read(<<~DSL, source: "a.rb")
      T(EX.a, OWL.sameAs, EX["has-part"])
      Rule("r", If(T(x, p, y)), Then(T(y, p, x)), table: "t", n: [1, 2.5, true, false, nil, :s])
    DSL
    t, rule = nodes
    assert_equal :T, t.head
    assert_equal Rbonto::PName.new(prefix: :EX, local: "has-part"), t.args[2]
    assert_equal Rbonto::Span.new(source: "a.rb", line: 2, column: 1), rule.span
    assert_equal Rbonto::Var.new(name: :x), rule.args[1].args[0].args[0]
    assert_equal [1, 2.5, true, false, nil, :s], rule[:n]
  end

  HOSTILE = {
    "system call" => %(T(system("touch CANARY"))),
    "backticks" => %(T(`touch CANARY`)),
    "file write" => %(T(File.write("CANARY", "x"))),
    "interpolation" => %(T("\#{File.write('CANARY', 'x')}")),
    "definition" => %(def T(*) = File.write("CANARY", "x")),
    "assignment" => %(x = File.write("CANARY", "x")),
    "block" => %(T(EX.a) { File.write("CANARY", "x") }),
    "splat" => %(T(*[File.write("CANARY", "x")])),
    "double splat" => %(T(**{ a: 1 })),
    "block argument" => %(T(&:x)),
    "eval" => %(eval("File.write('CANARY', 'x')")),
    "operator" => %(T(1 + 2)),
    "constant path" => %(T(File::Constants)),
    "source file" => %(T(__FILE__)),
    "interpolated symbol" => %(T(:"\#{1}")),
    "prefixed name with arguments" => %(T(OWL.sameAs(1))),
    "BEGIN block" => %(BEGIN { File.write("CANARY", "x") }),
    "bare constant" => %(T(File)),
    "top-level bare name" => %(x)
  }.freeze

  HOSTILE.each do |name, text|
    define_method("test_refuses_#{name.tr(' -', '__')}_with_its_span") do
      Dir.mktmpdir do |dir|
        canary = File.join(dir, "canary")
        err = assert_raises(Rbonto::ReadError) { R.read(text.gsub("CANARY", canary), source: "hostile.rb") }
        assert_equal "hostile.rb", err.span.source
        assert_operator err.span.line, :>=, 1
        refute File.exist?(canary), "something ran while reading #{name}"
      end
    end
  end

  def test_a_head_is_data_and_never_selects_code
    node = R.read(%(System("touch x"))).first
    assert_equal :System, node.head
    out = RbontoTest.standard.load("s", text: RbontoTest.facts_text([node.to_s]), grant: :confirmed)
    refute out.effective
    assert_match(/System\(\.\.\.\) is not admitted/, out.record[:why])
  end

  def test_nodes_are_immutable_all_the_way_down
    node = R.read(%(T("abc", [1, "x"], k: ["y"]))).first
    assert node.frozen?
    assert node.args.frozen?
    assert node.args[0].frozen?
    assert node.args[1][1].frozen?
    assert node.kwargs[:k][0].frozen?
    assert_raises(FrozenError) { node.args[0] << "d" }
    assert_raises(ArgumentError) { Rbonto::Node.new(head: :T, args: [Object.new]) }
    assert_raises(ArgumentError) { Rbonto::Node.new(head: :T, args: [Float::NAN]) }
    assert_raises(ArgumentError) { Rbonto::Node.new(head: :"T(", args: []) }
  end

  def test_canonical_text_reads_back_to_the_same_node
    text = %(Rule("r é", If(T(x, OWL.sameAs, EX["a b"])), Then(T(x, p, "line\\nbreak")), n: -1.5, s: :sym, l: [nil]))
    node = R.read(text).first
    again = R.read(node.to_s).first
    assert node.same_content?(again)
    assert_equal node.digest, again.digest
    moved = R.read("\n\n   #{text}", source: "other.rb").first
    refute_equal node.span, moved.span
    assert_equal node.digest, moved.digest, "spans are not part of the digest"
  end

  def test_string_and_symbol_never_share_a_canonical_text
    refute_equal R.read(%(T("a"))).first.digest, R.read("T(:a)").first.digest
  end

  def test_limits
    deep = "T(#{'[' * 70}1#{']' * 70})"
    assert_raises(Rbonto::ReadError) { R.read(deep) }
    big = "T(\"#{'x' * (Rbonto::Reader::MAX_BYTES + 1)}\")"
    assert_raises(Rbonto::ReadError) { R.read(big) }
  end

  def test_syntax_errors_carry_a_span
    err = assert_raises(Rbonto::ReadError) { R.read("T(1,", source: "bad.rb") }
    assert_equal "bad.rb", err.span.source
  end
  def test_text_the_node_values_refuse_is_a_recorded_refusal
    ["T(é, EX.p, EX.o)", "T(EX.a, EX.p, \"\xff\")", "T(EX.a, EX.p, 1e400)", "T(Ü.x, EX.p, EX.o)"].each do |line|
      out = RbontoTest.standard.load("h", text: RbontoTest.facts_text([line]), grant: :confirmed)
      refute out.effective, line
      assert_equal :refused, out.record[:outcome]
      assert_match(/\A\(string\):\d+:\d+: /, out.record[:why], "the refusal names its span")
    end
  end
  def test_a_node_holds_only_what_the_reader_could_read
    assert_raises(ArgumentError) { Rbonto::Var.new(name: :end) }
    assert_raises(ArgumentError) { Rbonto::Node.new(head: :T, args: [{ a: 1 }]) }
    out = RbontoTest.standard.load("h", text: RbontoTest.facts_text([%(T(EX.a, EX.p, Literal("5", "http://x.example/#int")))]),
                                        grant: :confirmed)
    refute out.effective
    assert_match(/datatype is an IRI/, out.record[:why])
  end
end
