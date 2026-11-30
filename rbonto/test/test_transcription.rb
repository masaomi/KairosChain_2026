# frozen_string_literal: true

require_relative "test_helper"

# Slice 1 exit (b), author's test against a reference the author did not
# write: the pinned rule data equals the rows of W3C OWL 2 Profiles Tables 4–9,
# as tools/extract_rl_rule_tables.rb extracted them from the hash-pinned page
# (test/fixtures/w3c_rl_rule_tables.txt). Both sides are normalized the same
# way, then compared rule by rule: the If cell and the Then cell as multisets of
# atoms, and the condition text. The normalization is the author's (INV-5).
class TestTranscription < Minitest::Test
  FIXTURE = File.expand_path("fixtures/w3c_rl_rule_tables.txt", __dir__)

  # --- the W3C side -----------------------------------------------------------

  def w3c_rows
    File.readlines(FIXTURE, chomp: true).reject { |l| l.start_with?("#") || l.strip.empty? }.to_h do |line|
      id, cond_if, cond_then, condition = line.split(" | ", -1).map(&:strip)
      has_list = cond_if.include?("LIST[")
      [id, { if: w3c_cell(cond_if, has_list), then: w3c_cell(cond_then, has_list), condition: condition.to_s }]
    end
  end

  # Items of a cell: T(...) atoms, LIST[...], false and "...". A run of atoms
  # that differ only in their subscripts and is joined by "..." is one family,
  # written with relative indices (k, k1); a lone subscript is kept (1, n1, i,
  # j). In a row without LIST, a subscript is part of the name (?y 1 -> y1).
  def w3c_cell(cell, has_list)
    tokens = cell.scan(/T\([^)]*\)|LIST\[[^\]]*\]|false|\.\.\./)
    items = []
    i = 0
    while i < tokens.size
      tok = tokens[i]
      if tok == "..."
        i += 1
        next
      end
      run = [tok]
      j = i + 1
      while j < tokens.size && (tokens[j] == "..." || shape(tokens[j]) == shape(tok))
        run << tokens[j] unless tokens[j] == "..."
        j += 1
      end
      dots = tokens[i...j].include?("...")
      family = has_list && run.size > 1 && dots
      j = i + 1 unless family
      items << normalize_w3c(tok, has_list, family)
      i = family ? j : i + 1
    end
    items.sort
  end

  SUB = /(\??[a-z]+'?) (\d+|n\+1|n|i|j)(?= ?[,)\]])/

  def shape(token) = token.gsub(SUB) { "#{Regexp.last_match(1)}#" }

  def normalize_w3c(token, has_list, family)
    return token if %w[false].include?(token)

    if token.start_with?("LIST[")
      head, member = token[5..-2].split(",").map(&:strip)
      return "LIST[#{var_w3c(head)},#{member[/\A\??([a-z]+)/, 1]}_k]"
    end
    args = token[2..-2].split(",").map(&:strip)
    subs = args.map { |a| a[/ (\d+|n\+1|n|i|j)\z/, 1] }
    base = subs.compact.map { |s| s.match?(/\d/) ? s.to_i : s }
    numeric = base.grep(Integer)
    low = numeric.min
    named = args.zip(subs).map do |arg, sub|
      stem = var_w3c(arg.sub(/ (\d+|n\+1|n|i|j)\z/, ""))
      next stem if sub.nil?
      next "#{stem}#{sub}" unless has_list

      if family
        sub.match?(/\d/) ? (sub.to_i == low ? "#{stem}_k" : "#{stem}_k1") : (sub == "n" ? "#{stem}_k" : "#{stem}_k1")
      else
        { "1" => "#{stem}_1", "n+1" => "#{stem}_n1", "i" => "#{stem}_i", "j" => "#{stem}_j" }.fetch(sub)
      end
    end
    "T(#{named.join(',')})"
  end

  def var_w3c(text) = text.delete("?").sub(/'\z/, "_prime").delete(" ")

  # --- the rule-data side -------------------------------------------------------

  def dsl_rows
    RbontoTest.standard.set("owl2_rl").compiled[:rules].to_h do |r|
      cond_if = (r.pre + (r.list ? [r.list] : []) + r.body).reject { |a| a[0] == :holds }.map { |a| dsl_atom(a) }
      cond_then = r.inconsistent ? ["false"] : r.head.map { |a| dsl_atom(a) }
      [r.id, { if: cond_if.sort, then: cond_then.sort, condition: r.for_each.to_s }]
    end
  end

  def dsl_atom(atom)
    return "LIST[#{atom[1].name},#{atom[2]}_k]" if atom[0] == :list

    "T(#{atom.drop(1).map { |x| dsl_term(x) }.join(',')})"
  end

  def dsl_term(x)
    case x
    when Rbonto::Var then x.name.to_s
    when Rbonto::IVar then "#{x.stem}_#{x.index}"
    else Rbonto::Terms.show(x)
    end
  end

  # --- the comparison -------------------------------------------------------------

  def test_fixture_names_its_source_and_has_78_rows
    head = File.readlines(FIXTURE).first(5).join
    assert_includes head, "sha256 1599d792a39fe30000913822deffd78cb0905542c3ee3d956efc9e51a7273c05"
    assert_includes head, "W3C"
    assert_equal 78, w3c_rows.size
  end

  def test_rule_ids_match
    assert_equal w3c_rows.keys.sort, dsl_rows.keys.sort
  end

  def test_every_rule_matches_its_w3c_row
    w3c = w3c_rows
    dsl = dsl_rows
    mismatches = w3c.keys.reject { |id| w3c[id] == dsl[id] }
    detail = mismatches.map { |id| "#{id}\n  W3C: #{w3c[id].inspect}\n  DSL: #{dsl[id].inspect}" }.join("\n")
    assert_empty mismatches, detail
  end

  # The normalization must be able to see a difference: a rule with one atom
  # changed no longer matches its row.
  def test_a_changed_rule_is_caught
    w3c = w3c_rows
    dsl = dsl_rows
    altered = dsl["prp-inv1"].merge(then: ["T(x,p2,y)"])
    refute_equal w3c["prp-inv1"], altered
    altered_list = dsl["cls-int1"].merge(if: dsl["cls-int1"][:if].map { |a| a.sub("c_k", "c_1") })
    refute_equal w3c["cls-int1"], altered_list
  end
end
