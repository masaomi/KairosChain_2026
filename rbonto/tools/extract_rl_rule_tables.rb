# frozen_string_literal: true

# Extracts the rows of Tables 4–9 (the OWL 2 RL/RDF rules) from a saved copy of
# https://www.w3.org/TR/owl2-profiles/ and prints them, one rule per line:
#
#   rule-id | if-cell | then-cell | condition-cell
#
# Cell text is the HTML text with tags removed, entities decoded and white
# space collapsed (a subscript becomes " 1 ", as on the page). Nothing is
# interpreted: the rows are W3C's, so test/fixtures/w3c_rl_rule_tables.txt can be
# regenerated from the page and compared byte for byte.
#
#   ruby tools/extract_rl_rule_tables.rb path/to/TR_owl2-profiles.html > test/fixtures/w3c_rl_rule_tables.txt

require "cgi"
require "digest"

path = ARGV.fetch(0) { abort "usage: ruby tools/extract_rl_rule_tables.rb TR_owl2-profiles.html" }
html = File.read(path, encoding: "UTF-8")

# The named character references the page uses in and around Tables 4–9
# (CGI.unescapeHTML decodes only &amp; &lt; &gt; &quot; &apos; and numeric ones).
NAMED = { "&nbsp;" => " ", "&le;" => "≤", "&cup;" => "∪", "&mdash;" => "—", "&isin;" => "∈", "&ndash;" => "–" }.freeze

text = lambda do |cell|
  plain = cell.gsub(/<[^>]+>/, " ").gsub(/&(?:nbsp|le|cup|mdash|isin|ndash);/) { |e| NAMED.fetch(e) }
  CGI.unescapeHTML(plain).gsub(/\s+/, " ").strip
end

puts "# Rows of Tables 4-9 of W3C OWL 2 Web Ontology Language Profiles (Second Edition),"
puts "# http://www.w3.org/TR/2012/REC-owl2-profiles-20121211/ (fetched 2026-11-30 from"
puts "# https://www.w3.org/TR/owl2-profiles/, sha256 #{Digest::SHA256.file(path).hexdigest})."
puts "# Copyright (c) 2012 W3C (MIT, ERCIM, Keio), All Rights Reserved. W3C liability, trademark and"
puts "# document use rules apply. Extracted by tools/extract_rl_rule_tables.rb; columns: id | if | then | condition."

tables = html.scan(%r{<table[^>]*>(.*?)</table>}m).map(&:first)
tables.each do |table|
  caption = table[%r{<caption>(.*?)</caption>}m, 1] or next
  number = text.call(caption)[/\ATable (\d+)\./, 1].to_i
  next unless (4..9).cover?(number)

  puts "## #{text.call(caption)}"
  table.scan(%r{<tr[^>]*>(.*?)</tr>}m).each do |(row)|
    cells = row.scan(%r{<t[dh][^>]*>(.*?)</t[dh]>}m).map { |(c)| text.call(c) }
    next if cells.empty? || cells[1] == "If" # the header row

    cells << "" while cells.size < 4
    puts cells.first(4).join(" | ")
  end
end
