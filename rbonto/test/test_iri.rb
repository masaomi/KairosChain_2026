# frozen_string_literal: true

require_relative "test_helper"

# Author's test of reference resolution (RFC 3986 section 5.2), which the RDF/XML reader needs for xml:base,
# relative references and rdf:ID. The examples are the RFC's own (section 5.4); the test is not.
class TestIri < Minitest::Test
  BASE = "http://a/b/c/d;p?q"

  # RFC 3986, 5.4.1 Normal Examples.
  NORMAL = {
    "g:h" => "g:h", "g" => "http://a/b/c/g", "./g" => "http://a/b/c/g", "g/" => "http://a/b/c/g/",
    "/g" => "http://a/g", "//g" => "http://g", "?y" => "http://a/b/c/d;p?y", "g?y" => "http://a/b/c/g?y",
    "#s" => "http://a/b/c/d;p?q#s", "g#s" => "http://a/b/c/g#s", "g?y#s" => "http://a/b/c/g?y#s",
    ";x" => "http://a/b/c/;x", "g;x" => "http://a/b/c/g;x", "g;x?y#s" => "http://a/b/c/g;x?y#s",
    "" => "http://a/b/c/d;p?q", "." => "http://a/b/c/", "./" => "http://a/b/c/", ".." => "http://a/b/",
    "../" => "http://a/b/", "../g" => "http://a/b/g", "../.." => "http://a/", "../../" => "http://a/",
    "../../g" => "http://a/g"
  }.freeze

  # RFC 3986, 5.4.2 Abnormal Examples (the last as a strict parser reads it).
  ABNORMAL = {
    "../../../g" => "http://a/g", "../../../../g" => "http://a/g", "/./g" => "http://a/g", "/../g" => "http://a/g",
    "g." => "http://a/b/c/g.", ".g" => "http://a/b/c/.g", "g.." => "http://a/b/c/g..", "..g" => "http://a/b/c/..g",
    "./../g" => "http://a/b/g", "./g/." => "http://a/b/c/g/", "g/./h" => "http://a/b/c/g/h",
    "g/../h" => "http://a/b/c/h", "g;x=1/./y" => "http://a/b/c/g;x=1/y", "g;x=1/../y" => "http://a/b/c/y",
    "g?y/./x" => "http://a/b/c/g?y/./x", "g?y/../x" => "http://a/b/c/g?y/../x", "g#s/./x" => "http://a/b/c/g#s/./x",
    "g#s/../x" => "http://a/b/c/g#s/../x", "http:g" => "http:g"
  }.freeze

  def test_the_normal_examples_of_rfc_3986
    assert_equal 23, NORMAL.size
    NORMAL.each { |ref, want| assert_equal want, Rbonto::IRI.resolve(BASE, ref), ref.inspect }
  end

  def test_the_abnormal_examples_of_rfc_3986
    assert_equal 19, ABNORMAL.size
    ABNORMAL.each { |ref, want| assert_equal want, Rbonto::IRI.resolve(BASE, ref), ref.inspect }
  end

  def test_a_reference_with_a_scheme_is_absolute_and_a_base_loses_its_fragment
    assert Rbonto::IRI.absolute?("urn:x:y")
    refute Rbonto::IRI.absolute?("//a/b")
    refute Rbonto::IRI.absolute?("#frag")
    assert_equal "http://a/b", Rbonto::IRI.without_fragment("http://a/b#c")
  end

  def test_a_base_without_a_path_gives_a_rooted_path
    assert_equal "http://a/g", Rbonto::IRI.resolve("http://a", "g")
    assert_equal "http://a/g", Rbonto::IRI.resolve("http://a", "./g")
  end
end
