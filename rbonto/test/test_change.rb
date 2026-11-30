# frozen_string_literal: true

require_relative "test_helper"

# Slice 1 exit (e), author's test: a knowledge base changes by loads and
# proposals only; each is decided, recorded, and takes effect only after the
# sink accepts its record; standing never rises above the host's grant.
class TestChange < Minitest::Test
  include RbontoTest
  KB = Rbonto::KnowledgeBase

  # A sink that keeps records and can refuse them.
  class Sink
    attr_reader :records
    attr_accessor :refuse

    def initialize = @records = []

    def accept(record)
      return false if refuse

      @records << record
      true
    end
  end

  def setup
    @sink = Sink.new
    @kb = KB.standard(sink: @sink)
  end

  def load(text, name: "v", grant: :confirmed, **opts) = @kb.load(name, text: text, grant: grant, **opts)

  def vocabulary(evolve) = facts_text(["T(EX.a, EX.p, EX.b)"], evolve: evolve)

  def test_pinned_sets_load_at_their_digest_and_say_so
    assert @kb.pinned?("owl2_rl")
    assert @kb.pinned?("rl_datatypes")
    assert_equal 2, @sink.records.count { |r| r[:act] == :load && r[:outcome] == :accepted }
  end

  def test_a_pinned_set_at_another_digest_is_refused
    text = File.read(Rbonto.data_path("owl2_rl.rb")).sub('Rule("eq-sym"', 'Rule("eq-sym-x"')
    out = KB.new(sink: @sink).load("owl2_rl", text: text, role: :rules, grant: :confirmed)
    refute out.effective
    assert_equal :refused, out.record[:outcome]
    assert_match(/pinned set owl2_rl has digest/, out.record[:why])
    assert_includes @sink.records, out.record
  end

  def test_a_set_already_present_is_refused
    first = load(vocabulary("Evolve(deny: :all)"))
    assert first.effective
    again = first.kb.load("v", text: vocabulary("Evolve(allow: :all)"), grant: :confirmed)
    refute again.effective
    assert_match(/already loaded/, again.record[:why])
  end

  def test_a_text_that_differs_from_the_named_digest_is_refused
    good = load(vocabulary("Evolve(deny: :all)"))
    digest = good.kb.set("v").digest
    edited = load(vocabulary("Evolve(allow: :all)"), expected: digest)
    refute edited.effective
    assert_match(/differs from the expected/, edited.record[:why])
    same = load(vocabulary("Evolve(deny: :all)"), expected: digest)
    assert same.effective
  end

  def test_a_set_holds_exactly_one_evolve
    none = load(%(Prefix(:EX, "#{EX}")\nT(EX.a, EX.p, EX.b)))
    refute none.effective
    two = load(vocabulary("Evolve(deny: :all)\nEvolve(allow: :all)"))
    refute two.effective
    assert_match(/exactly one Evolve/, two.record[:why])
  end

  def node(text) = Rbonto::Reader.read(text).first

  def test_an_operation_the_evolve_does_not_allow_is_refused
    kb = load(vocabulary("Evolve(allow: [:add])")).kb
    out = kb.propose("v", :retract, node: node("T(EX.a, EX.p, EX.b)"), role: :human, reason: "r")
    refute out.effective
    assert_match(/not allowed/, out.record[:why])
    assert_equal :refused, @sink.records.last[:outcome]
  end

  def test_deny_prevails_over_allow
    kb = load(vocabulary("Evolve(allow: :all, deny: [:retract])")).kb
    out = kb.propose("v", :retract, node: node("T(EX.a, EX.p, EX.b)"), role: :human)
    refute out.effective
    assert_match(/denied/, out.record[:why])
    added = kb.propose("v", :add, node: node("T(EX.a, EX.p, EX.c)"), role: :human)
    assert added.effective
  end

  def test_a_role_condition_needs_a_role_the_host_attests
    kb = load(vocabulary("Evolve(allow: [:add], by: :human)")).kb
    fact = node("T(EX.a, EX.p, EX.c)")
    refute kb.propose("v", :add, node: fact).effective, "no attested role"
    refute kb.propose("v", :add, node: fact, role: :llm).effective, "another role"
    out = kb.propose("v", :add, node: fact, role: :human, reason: "checked")
    assert out.effective
    assert_equal :human, out.record[:attested_role]
    assert_equal "checked", out.record[:reason]
    refute_equal out.record[:before], out.record[:after]
    assert out.record[:node].same_content?(fact)
  end

  def test_changing_the_evolve_is_an_operation_it_must_allow
    kb = load(vocabulary("Evolve(allow: [:add], deny: [:evolve])")).kb
    refute kb.propose("v", :evolve, node: node("Evolve(allow: :all)"), role: :human).effective
    open_kb = load(vocabulary("Evolve(allow: [:evolve], by: :human)")).kb
    out = open_kb.propose("v", :evolve, node: node("Evolve(deny: :all)"), role: :human)
    assert out.effective
    assert_equal "Evolve(deny: :all)", out.kb.set("v").evolve.to_s
    refute out.kb.propose("v", :add, node: node("T(EX.a, EX.p, EX.d)"), role: :human).effective
  end

  def test_the_evolve_changes_by_no_other_operation
    kb = load(vocabulary("Evolve(allow: :all, deny: [:evolve])")).kb
    open_rule = node("Evolve(allow: :all)")
    %i[add replace retract].each do |op|
      out = kb.propose("v", op, node: open_rule, old: kb.set("v").evolve, role: :human)
      refute out.effective, "#{op} of an Evolve node"
      assert_match(/only by the evolve operation|no such node/, out.record[:why])
    end
    gone = kb.propose("v", :retract, node: kb.set("v").evolve, role: :human)
    refute gone.effective
    assert_equal 1, kb.set("v").nodes.count { |n| n.head == :Evolve }
  end

  def test_a_status_written_above_the_grant_falls_to_it
    kb = load(facts_text(["T(EX.a, EX.p, EX.b, status: :confirmed)", "T(EX.a, EX.p, EX.c, status: :contested)"]),
              grant: :provisional).kb
    closure = kb.reason(facts: ["v"])
    assert_equal :provisional, closure.status(triple("EX.a, EX.p, EX.b"))
    assert_equal :contested, closure.status(triple("EX.a, EX.p, EX.c"))
  end

  def test_a_proposal_cannot_raise_a_status_above_the_grant
    kb = load(facts_text(["T(EX.a, EX.p, EX.b, status: :contested)"], evolve: "Evolve(allow: [:set_status])"),
              grant: :provisional).kb
    out = kb.propose("v", :set_status, node: node("T(EX.a, EX.p, EX.b)"), status: :confirmed, role: :human)
    assert out.effective
    assert_equal :provisional, out.kb.reason(facts: ["v"]).status(triple("EX.a, EX.p, EX.b"))
  end

  def test_without_a_grant_the_weakest_status_applies
    kb = load(vocabulary("Evolve(deny: :all)"), grant: nil).kb
    assert_equal :contested, kb.reason(facts: ["v"]).status(triple("EX.a, EX.p, EX.b"))
  end

  def test_a_rule_sets_grant_caps_its_conclusions
    rule = RbontoTest.standard.set("owl2_rl").nodes.find { |n| n.head == :Rule && n.args.first == "prp-inv1" }
    kb = @kb.load("mine", text: "Evolve(deny: :all)\n#{rule}", role: :rules, grant: :provisional).kb
    kb = kb.load("v", text: facts_text(["T(EX.p, OWL.inverseOf, EX.q)", "T(EX.a, EX.p, EX.b)"]), grant: :confirmed).kb
    weak = kb.reason(facts: ["v"], rules: "mine")
    assert_equal :provisional, weak.status(triple("EX.b, EX.q, EX.a"))
    strong = kb.reason(facts: ["v"])
    assert_equal :confirmed, strong.status(triple("EX.b, EX.q, EX.a"))
  end

  def test_nothing_takes_effect_when_the_sink_refuses
    @sink.refuse = true
    out = load(vocabulary("Evolve(deny: :all)"))
    refute out.effective
    assert_same @kb, out.kb
    assert_nil out.kb.set("v")
  end

  def test_canonical_text_restores_a_changed_set_at_its_digest
    kb = load(vocabulary("Evolve(allow: [:add], by: :human)")).kb
    changed = kb.propose("v", :add, node: node("T(EX.c, EX.p, EX.d)"), role: :human)
    assert changed.effective
    text = changed.kb.text("v")
    restored = KB.standard(sink: Sink.new).load("v", text: text, source: "v.rb", grant: :confirmed,
                                                        expected: changed.record[:after])
    assert restored.effective, restored.record[:why]
    assert_equal changed.kb.set("v").digest, restored.kb.set("v").digest
  end

  # A host's sink that keeps each set's line of history (design INV-4): it
  # refuses an allowed act whose before-digest is not the set's last
  # after-digest. Refused acts are kept for the log; they change nothing. A
  # pinned set's line is held by the library's code, so its loads pass.
  class LineSink
    attr_reader :records, :refusals

    def initialize
      @records = []
      @refusals = []
      @last = {}
    end

    # The check and the append are one step: nothing runs between them.
    def accept(record)
      if record[:outcome] == :accepted && !record[:pinned]
        set = record[:set]
        unless record[:before] == @last[set]
          @refusals << [record, "before-digest #{record[:before].inspect} is not the last after-digest #{@last[set].inspect}"]
          return false
        end
        @last[set] = record[:after]
      end
      @records << record
      true
    end
  end

  def test_a_sink_that_keeps_the_line_refuses_a_load_that_does_not_continue_it
    line = LineSink.new
    first = KB.standard(sink: line).load("v", text: vocabulary("Evolve(allow: [:add], by: :human)"), grant: :confirmed)
    assert first.effective
    assert_nil first.record[:before], "a first genesis continues nothing"
    changed = first.kb.propose("v", :add, node: node("T(EX.c, EX.p, EX.d)"), role: :human)
    assert changed.effective
    text = changed.kb.text("v")
    later = KB.standard(sink: line) # a new process: same sink, a fresh knowledge base
    unnamed = later.load("v", text: text, grant: :confirmed)
    refute unnamed.effective, "a load of a set with history that names no digest"
    refused, reason = line.refusals.last
    assert_equal unnamed.record, refused, "the sink keeps what it refused"
    assert_match(/not the last after-digest/, reason)
    older = later.load("v", text: first.kb.text("v"), grant: :confirmed, expected: first.record[:after])
    refute older.effective, "a load that continues an older state"
    restored = later.load("v", text: text, grant: :confirmed, expected: changed.record[:after])
    assert restored.effective
    assert_equal changed.record[:after], restored.record[:before]
  end

  def test_a_second_evolve_cannot_be_added
    kb = load(vocabulary("Evolve(allow: [:add], by: :human)")).kb
    out = kb.propose("v", :add, node: node("Evolve(allow: :all)"), role: :human)
    refute out.effective
    assert_equal 1, kb.set("v").nodes.count { |n| n.head == :Evolve }
  end

  def test_records_are_nodes_naming_what_was_done
    out = load(vocabulary("Evolve(deny: :all)"), grant: :provisional)
    rec = out.record
    assert_equal :Record, rec.head
    assert_equal :load, rec[:act]
    assert_equal :provisional, rec[:grant]
    assert_equal out.kb.set("v").digest, rec[:after]
    assert_equal Rbonto::VERSION, rec[:kernel]
    assert(rec[:nodes].any? { |n| n.head == :T })
    assert_equal rec.digest, Rbonto::Reader.read(rec.to_s).first.digest
  end

  def test_a_refused_load_is_recorded
    out = load("T(system)")
    refute out.effective
    assert_equal out.record, @sink.records.last
    assert_equal :refused, out.record[:outcome]
  end
  def test_a_pinned_set_that_cannot_load_raises_an_ordinary_error
    @sink.refuse = true
    err = assert_raises(Rbonto::PinnedLoadError) { KB.standard(sink: @sink) }
    assert_kind_of StandardError, err
    assert_match(/the sink refused the record/, err.message)
  end

  def test_a_rule_set_must_declare_the_domains_it_reads
    rule = RbontoTest.standard.set("owl2_rl").nodes.find { |n| n.head == :Rule && n.args.first == "prp-ap" }
    out = @kb.load("bare", text: "Evolve(deny: :all)\n#{rule}", role: :rules, grant: :confirmed)
    refute out.effective
    assert_match(/reads domains it does not declare: rl_builtin_annotation_properties/, out.record[:why])
  end
  def test_a_refused_load_keeps_what_was_offered
    text = vocabulary("Evolve(deny: :all)\nEvolve(allow: :all)")
    out = load(text)
    refute out.effective
    assert_equal text, out.record[:text]
    assert_nil out.record[:pinned]
  end

  def test_a_malformed_proposal_is_recorded_not_raised
    kb = load(vocabulary("Evolve(allow: :all)")).kb
    [[:add, { node: "T(EX.a, EX.p, EX.z)" }], [:replace, { node: node("T(EX.a, EX.p, EX.z)") }],
     [:set_status, { node: node("T(EX.a, EX.p, EX.b)"), status: "confirmed" }], [:frobnicate, { node: node("T(EX.a, EX.p, EX.z)") }],
     [:add, { node: node("T(EX.a, EX.p, EX.z)"), role: "human" }]].each do |op, args|
      out = kb.propose("v", op, **args)
      refute out.effective, "#{op} #{args.keys}"
      assert_equal :refused, out.record[:outcome]
      assert_equal out.record, @sink.records.last
    end
  end

  def test_a_prefix_node_changes_only_with_the_text
    kb = load(vocabulary("Evolve(allow: :all)")).kb
    prefix = kb.set("v").nodes.find { |n| n.head == :Prefix }
    out = kb.propose("v", :replace, old: prefix, node: node(%(Prefix(:EX, "http://elsewhere.example/#"))), role: :human)
    refute out.effective
    assert_match(/Prefix node changes only/, out.record[:why])
    refute kb.propose("v", :retract, node: prefix, role: :human).effective
  end

  def test_an_outcome_says_why_the_sink_did_not_accept
    @sink.refuse = true
    out = load(vocabulary("Evolve(deny: :all)"))
    assert_equal "the sink refused the record", out.sink
    raising = Class.new { def accept(_) = raise(IOError, "disk full") }.new
    out = KB.new(sink: raising).load("v", text: vocabulary("Evolve(deny: :all)"), grant: :confirmed)
    assert_match(/raised IOError: disk full/, out.sink)
  end

  def test_canonical_text_of_a_symbol_does_not_depend_on_the_locale
    sym = [0xE6, 0x8C, 0x87].pack("C*").force_encoding("UTF-8").to_sym
    text = Rbonto::Node.new(head: :T, args: [sym]).to_s
    assert_equal %q[T(:"\u6307")], text
    assert_equal :all, Rbonto::Reader.read("T(:all)").first.args.first
  end
end
