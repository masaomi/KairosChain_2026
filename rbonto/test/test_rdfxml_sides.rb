# frozen_string_literal: true

require "digest"
require "minitest/autorun"
require "open3"
require "rbconfig"

# The list of sides (harness/sides) says which of W3C's RDF/XML cases fall inside the declared set, so that the
# reader under test does not choose its own judges. The list and its walker are held here at their sha256, so
# neither changes unseen; whoever changes one on purpose changes the digest with it, in the same commit. The
# synthetic cases are the walker author's own; that author had not read the reader (harness/sides/README.md).
# None of this is W3C's.
class TestRdfxmlSides < Minitest::Test
  SIDES = File.expand_path("../harness/sides", __dir__)
  PINNED = {
    "sides_suite.tsv" => "8437c603ab71acc0d3197a5913c827702ff3b917ae2c9496494a331e9f575630",
    "rdfxml_sides.rb" => "deddaac8ac9226562ac020ebdf1974b8726cc4e9d41e16a3f752cf2d61b53172"
  }.freeze
  ROWS = File.readlines(File.join(SIDES, "sides_suite.tsv"), chomp: true).map { |line| line.split("\t", -1) }.freeze

  def test_the_list_and_its_walker_are_the_ones_pinned_here
    PINNED.each { |name, sha256| assert_equal sha256, Digest::SHA256.file(File.join(SIDES, name)).hexdigest, name }
  end

  def test_the_walker_s_own_synthetic_cases_pass
    out, status = Open3.capture2e(RbConfig.ruby, File.join(SIDES, "selftest.rb"))

    assert_predicate status, :success?, out
    assert_match(/\A\d+ synthetic cases, 0 failures\z/, out.lines.last.to_s.chomp)
  end

  def test_the_list_names_each_of_the_169_documents_once_in_order
    paths = ROWS.map(&:first)

    digests = File.readlines(File.join(SIDES, "..", "rdfxml_cases.sha256"), chomp: true).filter_map { |line| line[/\A\h{64}\s+(.+\.rdf)\z/, 1] }

    assert_equal 169, paths.size
    assert_equal digests.sort, paths, "the documents of the suite, by the list of their digests"
  end

  def test_a_row_says_a_side_and_names_a_construct_only_for_a_document_outside_the_set
    ROWS.each do |path, side, construct, *rest|
      assert_empty rest, path
      assert_includes %w[inside outside unreadable], side, path
      assert_equal side == "outside", construct != "-", path
      assert_match(/\A[a-z_]+\z/, construct, path) if side == "outside"
    end
  end

  # What the README says of a construct, by the walker's name for it.
  WORDS = { "property_attribute" => "a property attribute", "li" => "`rdf:li` as a property element",
            "id_on_property_element" => "`rdf:ID` on a property element", "parse_type_literal" => '`rdf:parseType="Literal"`',
            "parse_type_resource" => '`rdf:parseType="Resource"`', "other_root" => "a root other than `rdf:RDF`" }.freeze

  # The suite names a document that must be refused error..., and no other so.
  def test_the_counts_the_readme_gives_are_the_list_s
    readme = File.read(File.join(SIDES, "README.md")).gsub(/\s+/, " ")
    by_construct = ROWS.select { |_, side,| side == "outside" }.group_by { |_, _, c| c }.transform_values(&:size)
    refuse, read = ROWS.partition { |path,| File.basename(path).start_with?("error") }.map { |rows| [rows.size, rows.map { |row| row[1] }.tally] }

    assert_includes readme, "Of the #{read[0]} documents that must be read, #{read[1]['inside']} are inside and #{read[1]['outside']} outside; " \
                            "of the #{refuse[0]} that must be refused, #{refuse[1]['inside']} are inside and #{refuse[1]['outside']} outside; none is unreadable."
    assert_includes readme, "is `outside` (the #{refuse[1]['outside']} of the #{refuse[0]} above)."
    refute_includes ROWS.map { |row| row[1] }, "unreadable"
    assert_equal WORDS.keys.sort, by_construct.keys.sort
    WORDS.each { |name, words| assert_includes readme, "#{words} #{by_construct[name]}", name }
  end
end
