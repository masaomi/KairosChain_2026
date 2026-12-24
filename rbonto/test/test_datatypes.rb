# frozen_string_literal: true

require_relative "test_helper"

# Author's tests of the value spaces behind Table 8, against the OWL 2
# Structural Specification §4 statements recorded in data/rl_datatypes.rb.
class TestDatatypes < Minitest::Test
  include RbontoTest
  X = Rbonto::NS::XSD
  R = Rbonto::NS::RDF

  def dt = @dt ||= Rbonto::Datatypes.new(RbontoTest.standard.set("rl_datatypes").compiled[:datatypes])
  def lit(lex, type, ns = X) = Rbonto::Literal.new(lexical: lex, datatype: "#{ns}#{type}")

  def test_the_table_has_the_32_rl_datatypes
    assert_equal 32, dt.iris.size
  end

  def test_decimal_and_the_integers_share_one_value_space
    assert dt.same_value?(lit("1", "integer"), lit("1.0", "decimal"))
    assert dt.same_value?(lit("01", "int"), lit("+1", "byte"))
    assert dt.in_value_space?(lit("1.0", "decimal"), "#{X}integer")
    refute dt.in_value_space?(lit("1.5", "decimal"), "#{X}integer")
  end

  def test_float_double_and_decimal_are_pairwise_disjoint
    assert_equal false, dt.same_value?(lit("1.0", "float"), lit("1.0", "double"))
    assert_equal false, dt.same_value?(lit("1", "decimal"), lit("1.0E0", "double"))
    refute dt.in_value_space?(lit("1.0", "double"), "#{X}decimal")
    assert dt.same_value?(lit("NaN", "double"), lit("NaN", "double"))
    assert_equal false, dt.same_value?(lit("0.0", "double"), lit("-0.0", "double"))
  end

  def test_integer_ranges
    assert dt.in_value_space?(lit("255", "integer"), "#{X}unsignedByte")
    refute dt.in_value_space?(lit("256", "integer"), "#{X}unsignedByte")
    assert_nil dt.value(lit("300", "byte")), "300 is not a byte: ill-typed"
    assert dt.in_value_space?(lit("5", "int"), "#{X}positiveInteger")
    refute dt.in_value_space?(lit("5", "int"), "#{X}negativeInteger")
  end

  def test_strings_languages_and_their_subtypes
    plain = Rbonto::Literal.new(lexical: "chat")
    fr = Rbonto::Literal.new(lexical: "chat", lang: "FR")
    assert_equal false, dt.same_value?(plain, fr)
    assert dt.same_value?(fr, Rbonto::Literal.new(lexical: "chat", lang: "fr"))
    assert dt.same_value?(fr, lit("chat@fr", "PlainLiteral", R))
    assert dt.in_value_space?(fr, "#{R}PlainLiteral")
    refute dt.in_value_space?(fr, "#{X}string")
    assert dt.same_value?(plain, lit("chat", "token"))
    refute dt.in_value_space?(Rbonto::Literal.new(lexical: "a  b"), "#{X}token")
    refute dt.in_value_space?(Rbonto::Literal.new(lexical: "ab "), "#{X}token"), "a trailing space"
    assert dt.in_value_space?(Rbonto::Literal.new(lexical: "a b"), "#{X}token")
    assert dt.in_value_space?(Rbonto::Literal.new(lexical: "en-GB"), "#{X}language")
    refute dt.in_value_space?(Rbonto::Literal.new(lexical: "a:b"), "#{X}NCName")
    assert dt.in_value_space?(Rbonto::Literal.new(lexical: "a:b"), "#{X}Name")
  end

  def test_iris_and_binaries_are_their_own_value_spaces
    assert_equal false, dt.same_value?(lit("http://x", "anyURI"), Rbonto::Literal.new(lexical: "http://x"))
    assert_equal false, dt.same_value?(lit("6869", "hexBinary"), lit("aGk=", "base64Binary"))
    assert dt.same_value?(lit("6869", "hexBinary"), lit("6869", "hexBinary"))
    assert_nil dt.value(lit("6", "hexBinary"))
    assert_nil dt.value(lit("a===", "base64Binary"))
  end

  def test_a_date_time_keeps_its_offset
    est = lit("1956-06-25T04:00:00-05:00", "dateTime")
    cet = lit("1956-06-25T10:00:00+01:00", "dateTime")
    assert_equal false, dt.same_value?(est, cet), "same instant, different offsets: distinct values (§4.7)"
    assert dt.same_value?(lit("2026-01-01T00:00:00Z", "dateTime"), lit("2026-01-01T00:00:00.000+00:00", "dateTime"))
    assert dt.same_value?(lit("2026-01-01T24:00:00Z", "dateTime"), lit("2026-01-02T00:00:00Z", "dateTime"))
    assert_nil dt.value(lit("2026-02-30T00:00:00Z", "dateTime"))
    refute dt.in_value_space?(lit("2026-01-01T00:00:00", "dateTime"), "#{X}dateTimeStamp")
  end

  def test_unknown_values_are_never_decided
    xml = lit("<a/>", "XMLLiteral", R)
    date = lit("2026-01-01", "date")
    assert_nil dt.in_value_space?(xml, "#{R}XMLLiteral")
    assert_nil dt.same_value?(date, date)
    assert_nil dt.in_value_space?(date, "#{X}string")
  end

  def test_table_8_in_a_closure
    closure = reason([%(T(EX.a, EX.p, Literal("5", XSD.int))), %(T(EX.a, EX.q, Literal("2026-01-01", XSD.date)))])
    five = %(Literal("5", XSD.int))
    %w[XSD.int XSD.integer XSD.decimal XSD.unsignedByte RDFS.Literal].each do |d|
      assert closure.holds?(triple("#{five}, RDF.type, #{d}")), d
    end
    refute closure.holds?(triple("#{five}, RDF.type, XSD.negativeInteger"))
    assert closure.diagnostics[:unknown_literal_values].any? { |l| l.datatype == "#{X}date" }
    assert_equal true, closure.conflict_free?, "an unknown value is never a conflict"
  end

  def test_an_ill_typed_value_under_a_range_is_a_conflict
    closure = reason(["T(EX.p, RDFS.range, XSD.integer)", %(T(EX.a, EX.p, Literal("abc", XSD.string)))])
    assert(closure.conflicts.any? { |c| c.rule == "dt-not-type" })
  end

  def test_literals_written_in_the_rules_take_part_in_dt_eq
    closure = reason([%(T(EX.R, OWL.maxCardinality, Literal("00", XSD.nonNegativeInteger))),
                      "T(EX.R, OWL.onProperty, EX.p)", "T(EX.a, RDF.type, EX.R)", "T(EX.a, EX.p, EX.b)"])
    assert(closure.conflicts.any? { |c| c.rule == "cls-maxc1" }, "\"00\" is the value 0 of cls-maxc1")
  end
end
