#!/usr/bin/env ruby
# frozen_string_literal: true

# Kairomone night run 2026-12-09, candidate "plain-words-for-the-page"
# (log/kairomone_night_20261209/specs/plain-words-for-the-page.md).
#
# plugin/SKILL.md is the system prompt of the session the owner console starts
# (console/child.rb: --append-system-prompt-file) and reaches terminal sessions
# as a projected skill. The candidate adds six rules to it so that what the
# companion says on the owner page matches what the page shows. Each test pins
# its rule's whole text word for word (RULE_1 to RULE_6 below, a copy of the
# rule as SKILL.md words it), together with the page or console fact the rule
# rests on. Changed on 2026-12-24: rule 4 (egg wording) is shorter and stands beside
# the creation rule, where the live rehearsals showed it was missed; rule 6 is the end
# of the interval bullet, whose recipe now stands in bounded-growth.md. So dropping a rule, changing, deleting or adding any word or
# sentence of it, or changing a fact a rule quotes fails the test of that rule.
# Line breaks are not compared: a rule's lines are joined by one space first,
# so rewrapping a rule passes. Rules 1-5 are whole bullets of "Speaking to the
# owner"; rule 6 is the last three lines of the older interval-learning bullet
# and is pinned from its first word to the end of that bullet. The refute
# checks keep what a rule must never say, even after a deliberate change has
# updated both a rule and its copy here.
#   test 1  rule 1  a reply uses the page's simple Markdown sparingly, and stored text keeps its marks
#   test 2  rule 2  a shell command's description says what it does and touches
#   test 3  rule 3  the page's four button words
#   test 4  rule 5  who stopped a call is said only as the denial message says
#   test 5  rule 6  /loop does not work in the console session (slash commands are disabled)
#   test 6          nothing under "Speaking to the owner" names a level
#   test 7  rule 4  egg wording follows the stage
#
# Text only: no host, no console, no claude. Every path comes from
# Kairomone::PACKAGE_ROOT, so a copy of this file beside a copied package
# reads that copy.
$LOAD_PATH.unshift File.expand_path('lib', __dir__)
$LOAD_PATH.unshift File.expand_path('templates/skillsets/kairomone/lib', __dir__)
require 'kairomone'
require 'kairomone/console'
require 'minitest/autorun'

class KairomonePlainWordsTest < Minitest::Test
  SKILL = File.join(Kairomone::PACKAGE_ROOT, 'plugin/SKILL.md')
  PAGE = File.join(Kairomone::PACKAGE_ROOT, 'assets/console.html')
  GROWTH = File.join(Kairomone::PACKAGE_ROOT, 'docs/bounded-growth.md')
  CHILD = File.join(Kairomone::PACKAGE_ROOT, 'lib/kairomone/console/child.rb')
  SESSION = Kairomone::Console::Session
  GATE = Kairomone::Console::Gate
  SERVER = 'kairos-chain'
  # The calls test_kairomone_audit_console_gate_env.rb has the gate refuse, each by its own rule.
  REFUSED = [['Write', { 'file_path' => '/tmp/x', 'content' => 'x' }],
             ["mcp__#{SERVER}__kairomone_backup", { 'command' => 'restore', 'file' => 'a.kairomone.json', 'target_id' => 'copy' }],
             ['Bash', { 'command' => 'sleep 600', 'run_in_background' => true }]].freeze

  # The six rules as SKILL.md words them. Their line breaks are SKILL.md's
  # too, but only the words are compared.
  RULE_1 = <<~'RULE'
    - The owner's page draws simple Markdown from your reply: short lists, **strong**, `code`, headings, small
      tables. Most replies need none of it, so use it sparingly and never to decorate; a link or an image is
      shown as its words and its address. Write a label as 「名前: ぴょんた」. A command the owner is to type
      stays whole, on a line of its own, as code. Stored or quoted text you show (an entry, an excerpt, a page
      of a preview, a draft to approve) keeps its own characters: when it holds Markdown marks, show it in a fenced code block,
      because the page would otherwise draw the marks instead of showing them. A draft the owner is asked to
      approve is shown exactly as it will be stored (a structured draft such as a profile: each value exactly,
      under labels in the owner's language as above, and a fixed word such as the kind by the page's own name
      for it, 動物 for animal).
  RULE
  RULE_2 = <<~'RULE'
    - A shell command's description is the line the owner reads above the command when the page asks them
      about it: write it in the owner's language, in one short line saying what the command does and
      what it touches. Say what it does, never what it does not do: the page cannot check your sentence,
      and what runs is the command shown under it.
  RULE
  RULE_3 = <<~'RULE'
    - Call the page's buttons by the page's words: 許可する, 拒否する, 中断 and 停止.
  RULE
  RULE_4 = <<~'RULE'
    - A new Kairomone, made here or by fusion, is an egg (the page says まだ卵です). Say 「しずくの卵がうまれました」, not
      「しずくが生まれました」. While its stage is egg it has not hatched: never say it has, never say "born" without naming the egg in
      the same phrase, and never let it speak as if it were out of its shell; a later sentence does not put that right. One
      that came any other way, such as an import, may be past egg already, so read its stage first.
  RULE
  RULE_5 = <<~'RULE'
    - When a tool call was not allowed to run, say who stopped it only as the message you got says.
      "The owner denied this in the Kairomone console." is the owner pressing 拒否する. Any other message
      naming the Kairomone console comes from the console itself, not from the owner's answer. For any
      other message, say that the call was not allowed and give the reason the message gives, naming
      Claude Code only when the message does and never calling it a check of this page. This rule does
      not cover 中断 or 停止.
  RULE
  RULE_6 = <<~'RULE'
    The session the owner console starts has no slash commands, so `/loop` does not work there: never
    offer it there; on the page, offer what the page has for learning, such as a number of cycles.
  RULE
  RULE_6_START = 'The session the owner console starts'

  def skill = File.read(SKILL, encoding: 'UTF-8')
  def page = File.read(PAGE, encoding: 'UTF-8')

  # SKILL.md from "## Speaking to the owner" to its end.
  def speaking
    text = skill
    start = text.index('## Speaking to the owner') or flunk 'SKILL.md has no "## Speaking to the owner" section'
    text[start..]
  end

  # Lines joined by one space, so only the words count.
  def join_lines(text) = text.strip.gsub(/\s*\n\s*/, ' ')

  # Every bullet of a text: a line starting "- " with the two-space-indented
  # lines after it, its lines joined by one space.
  def bullets(text)
    groups = []
    open = nil
    text.each_line(chomp: true) do |line|
      if line.start_with?('- ')
        groups << (open = [line])
      elsif open && line.start_with?('  ')
        open << line
      else
        open = nil
      end
    end
    groups.map { |lines| join_lines(lines.join("\n")) }
  end

  # The one bullet of the text that holds the phrase.
  def bullet(text, phrase)
    found = bullets(text).select { |b| b.include?(phrase) }
    assert_equal 1, found.length, "exactly one bullet holds #{phrase.inspect}"
    found.first
  end

  # The text is the rule word for word. A failure shows both one sentence per
  # line, so it names the sentence that changed. Neither side holds a line
  # break after join_lines, so splitting both at ". " compares exactly the words.
  def assert_rule(expected, actual, what)
    per_sentence = ->(text) { text.gsub('. ', ".\n") }
    assert_equal per_sentence.call(join_lines(expected)), per_sentence.call(actual), "#{what}, word for word"
  end

  # The page holds a line that is exactly this text, its indentation aside.
  def assert_page_line(text)
    assert page.each_line.any? { |line| line.strip == text }, "console.html holds the line #{text.inspect}"
  end

  # A shipped file holds the fragment. The message names the file, not its whole text.
  def assert_holds(text, fragment, where)
    assert text.include?(fragment), "#{where} holds #{fragment.inspect}"
  end

  def hook(name, input) = { 'session_id' => 'sess-plain-words', 'hook_event_name' => 'PreToolUse', 'tool_name' => name, 'tool_input' => input }

  # Rule 1. Since 0.10.0 the page draws a reply's simple Markdown (replyBody;
  # what each mark becomes is held by assets/test_console_logic.mjs), so the
  # rule of the night of 2026-12-09, which said that it draws none, was
  # rewritten. The marks rule 1 names are marks the page draws, and a fenced
  # block is where a stored text's marks stay visible. The page names a kind
  # by its own word (the create card's labels), not by the word a profile
  # stores.
  def test_1_a_reply_uses_the_pages_markdown_sparingly_and_stored_text_keeps_its_marks
    # Since 2026-12-24 a reply is also shown while it is written; its words, finished or not, are drawn by one function.
    assert_page_line 'item.body = item.bubble.appendChild(replyBody(value));'
    assert_page_line 'sayIn(item, ev.text);'
    ["else if ((fence = mdFence(line))) i = mdCode(", "el('h' + Math.min(", 'i = mdList(', 'i = mdTable(', "el('strong')", "el('code'"].each do |fragment|
      assert_holds page, fragment, 'console.html'
    end
    assert_page_line "pre.appendChild(el('code', '', body.join('\\n')));"
    refute_match(/draws no\s+Markdown|exactly as typed/, skill, 'the page draws a reply\'s Markdown')
    animal = Kairomone::Console::View.kinds.find { |k| k['kind'] == 'animal' } or flunk 'the page offers no animal kind'
    assert_equal '動物', animal['label'], "the page's own name for the kind animal, which rule 1 quotes"
    assert_rule RULE_1, bullet(speaking, 'draws simple Markdown'), 'rule 1'
  end

  # Rule 2. The page's own sentence names only the tool; the model's
  # description is the line above the command.
  def test_2_a_shell_description_says_what_the_command_does_and_touches
    assert_page_line "if (name === 'Bash') return '相棒が、次のコマンドを実行しようとしています。';"
    assert_page_line "if (str(ev.description)) root.appendChild(el('p', 'request-desc', ev.description));"
    assert_rule RULE_2, bullet(speaking, "shell command's description"), 'rule 2'
  end

  # Rule 3. The four buttons by the page's words, and no mode word (decision
  # sheet Q7 holds the mode words).
  def test_3_the_buttons_are_called_by_the_pages_words
    rule = bullet(speaking, '許可する')
    assert_rule RULE_3, rule, 'rule 3'
    %w[確認あり 確認なし].each { |word| refute_includes rule, word }
    ["el('button', 'allow', '許可する')", "el('button', 'deny', '拒否する')", '>中断</button>', '>停止</button>'].each do |fragment|
      assert_holds page, fragment, 'console.html'
    end
  end

  # Live rehearsal of 2026-12-24: the companion spoke of 「持ち主」 to the owner.
  def test_8_the_reader_is_addressed_and_not_spoken_of
    assert_includes join_lines(speaking), 'The reader is the owner: say あなた or leave it out, never 持ち主.'
  end

  # Rule 5. The owner is named only for the owner's denial, and every message
  # the console itself writes names the Kairomone console.
  def test_4_who_stopped_a_call_is_said_only_as_the_message_says
    rule = bullet(speaking, 'not allowed to run')
    assert_rule RULE_5, rule, 'rule 5'
    assert_includes rule, SESSION::DENY_MESSAGES.fetch('owner'), "rule 5 quotes the owner's denial as session.rb words it"
    refute_includes rule, 'is Claude Code not allowing it'
    refute_includes join_lines(skill), 'a denial is their answer', 'the asking mode\'s sentence names the owner no more than this rule does'
    assert_includes join_lines(skill), 'say who denied it only as the message you got says ("Speaking to the owner" below)'
    SESSION::DENY_MESSAGES.each { |by, message| assert_includes message, 'Kairomone console', by }
    REFUSED.each do |name, input|
      assert_match(/\AKairomone console: /, GATE.decide(hook(name, input), server: SERVER), name)
    end
  end

  # Rule 6. The console's session runs with slash commands disabled. Rule 6
  # closes the older interval-learning bullet. It names what the page has for learning only as an example, so that it
  # stays true when the page learns to do more.
  def test_5_interval_learning_needs_a_terminal_session
    assert_holds File.read(CHILD, encoding: 'UTF-8'), "'--disable-slash-commands'", 'console/child.rb'
    found = bullets(skill).select { |b| b.start_with?('- To learn at an interval') }
    assert_equal 1, found.length, 'exactly one bullet starts "- To learn at an interval"'
    rule = found.first
    _older, start, rest = rule.partition(RULE_6_START)
    assert_rule RULE_6, start + rest, 'rule 6, from its first word to the end of the bullet'
    # The recipe itself moved out of the system prompt: the bullet names where it stands, and it stands there.
    assert_includes rule, 'with the recipe in step 0 of bounded-growth.md'
    assert_match(/^0\. .*`\/loop 30m Kairomone growth tick:/, File.read(GROWTH, encoding: 'UTF-8'))
    refute_includes rule, 'end time'
  end

  def test_6_no_level_is_named_where_the_owner_is_spoken_to
    refute_match(/\blevels?\b|レベル|\bLv\b/i, speaking)
  end

  # Rule 4. A Kairomone with nothing counted is an egg, and creation and fusion
  # count nothing (Host#create and #init write no L1 or L2; a fusion child's
  # inherited entries are counted: false). An import keeps the counted flag its
  # entries carried (exchange.rb; test_kairomone_08_exchange.rb pins that the
  # copy has the level its carried content gives), so it can arrive past egg.
  # "Born" keeps the egg design's sense, the making, and goes with the egg in
  # one phrase; "hatched" is past egg.
  def test_7_egg_wording_follows_the_stage
    assert_rule RULE_4, bullet(skill, 'まだ卵です'), 'rule 4'
    creating = skill[/^## Creating, profile, profession\n(.*?)^## /m, 1] or flunk 'SKILL.md has no section on creation'
    first, second = %w[kairomone_create(draft:) まだ卵です].map { |words| bullets(creating).index { |b| b.include?(words) } }
    assert_equal [0, true], [first, second.between?(1, 2)], 'it stands with the creation rule, not with the general ones'
    assert_holds page, "egg_stage: 'まだ卵です'", 'console.html'
    stage = ->(l1) { Kairomone::Progression.calculate(l1_fingerprints: l1, l2_fingerprints: [])[:stage]['id'] }
    assert_equal 'egg', stage.call([]), 'nothing counted is an egg'
    refute_equal 'egg', stage.call(%w[one two three].map { |s| Kairomone::Progression.fingerprint(s) }),
                 'three counted entries carried in are past egg'
  end
end
