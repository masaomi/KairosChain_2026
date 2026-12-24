# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

# The list of sides (harness/sides) says which of W3C's RDF/XML cases fall inside the declared set, so that the
# reader under test does not choose its own judges. These tests keep the list and its walker from changing
# unseen. The synthetic cases are the walker author's own; that author had not read the reader
# (harness/sides/README.md). None of this is W3C's.
class TestRdfxmlSides < Minitest::Test
  SIDES = File.expand_path("../harness/sides", __dir__)
  ROWS = File.readlines(File.join(SIDES, "sides_suite.tsv"), chomp: true).map { |line| line.split("\t", -1) }.freeze

  def test_the_walker_s_own_synthetic_cases_pass
    out, status = Open3.capture2e(RbConfig.ruby, File.join(SIDES, "selftest.rb"))

    assert_predicate status, :success?, out
    assert_match(/\A\d+ synthetic cases, 0 failures\z/, out.lines.last.to_s.chomp)
  end

  def test_the_list_names_each_of_the_169_documents_once_in_order
    paths = ROWS.map(&:first)

    assert_equal 169, paths.size
    assert_equal paths.uniq, paths
    assert_equal paths.sort, paths
    assert(paths.all? { |path| path.match?(%r{\A[\w.-]+/[\w.-]+\.rdf\z}) })
  end

  def test_a_row_says_a_side_and_names_a_construct_only_for_a_document_outside_the_set
    ROWS.each do |path, side, construct, *rest|
      assert_empty rest, path
      assert_includes %w[inside outside unreadable], side, path
      assert_equal side == "outside", construct != "-", path
      assert_match(/\A[a-z_]+\z/, construct, path) if side == "outside"
    end
  end

  def test_the_counts_the_readme_gives_are_the_list_s
    by_side = ROWS.group_by { |_, side,| side }.transform_values(&:size)
    by_construct = ROWS.select { |_, side,| side == "outside" }.group_by { |_, _, c| c }.transform_values(&:size)

    assert_equal({ "inside" => 106, "outside" => 63 }, by_side)
    assert_equal({ "property_attribute" => 26, "li" => 13, "id_on_property_element" => 10, "parse_type_literal" => 9,
                   "parse_type_resource" => 4, "other_root" => 1 }, by_construct)
  end
end
