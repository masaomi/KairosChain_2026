# Changelog

All notable changes to the `kairos-chain` gem will be documented in this file.

This project follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [3.113.0] - 2026-12-26

### Changed — multi_llm_review's default reviewers move to Opus 5.6, Sonnet 5.6 and gpt-6.3-astra

- Three of the four default seats go one version up: `claude-opus-5-6` (`claude_cli_opus5.6`), `claude-sonnet-5-6`
  (`claude_cli_sonnet5.6`) and `gpt-6.3-astra` (`codex_gpt6.3-astra`). The cursor seat stays at `composer-2.5`. Same slots, effort high,
  reference ratios unchanged. Both Claude models run at medium when effort is omitted, so keep the explicit `effort: high`.
- agent 1.0.4 declares `claude-opus-5-6` as the orchestrator of a run's reviews. A seat is matched by exact model name.
- **An existing instance**: an upgrade does not rewrite its `config/multi_llm_review.yml`. With agent 1.0.4 and a roster still on
  `claude-opus-5-5`, a run's review convenes the persona team and also starts the Opus 5.5 seat, one reviewer more than intended.
  Change the entries by hand.
- llm_client's price table gains Opus 5.6 and Sonnet 5.6. L1 `multi_llm_review_workflow` 3.17.4 records the change.
- Tested before the change on one artifact with three planted defects, two trials per model: each model found all three in both trials.
  That is a check that the seats answer, not a calibration. No multi-LLM review was run on this change.

## [3.112.0] - 2026-12-26

### Changed — compaction_handoff 0.4.0: a handoff also inside a long turn, and an install that is in force at once

compaction_handoff (opt-in SkillSet) moves from 0.3.0 to 0.4.0. Until now a session was compacted by the SkillSet only between two
turns. A long turn that never ended ran into the context limit and stood still until somebody typed `/compact`.

- **Claude Code's automatic compaction is the net.** Inside a turn the mod holds it off for at most four model requests, asks the
  running work for the handoff, and lets it pass once the handoff is saved. The same turn goes on after it. A compaction that rescues a
  session whose request was refused as too long is never held.
- **The PreCompact hook no longer blocks.** It records every compaction, and that is all it does.
- **Subagents are told apart.** Claude Code compacts a subagent by itself too, and its hooks then get the session's own id. 0.3.0 took
  that for the session's compaction, ended its cycle and told the subagent to read the session's handoff as its own notes.
- **Three settings come with the install**: `autoCompactEnabled: true`, `autoCompactWindow: 800000`, `idleCompaction: false`, in the
  project's `.claude/settings.local.json`. That file outranks your own `~/.claude/settings.json`.
- An interrupt now hands the whole cycle to you, its read-back included. Every request for a handoff says when it was made and what
  makes it void.

### Added — a SkillSet's Claude Code parts are placed by the command, and it can ship a mod and declare host settings

- `kairos-chain skillset install`, `enable`, `disable` and `remove` put a SkillSet's hooks, agents, skill and mod in place, or take them
  out, right away. Before, that was left to the next start of the server.
- `"plugin": { "mod": "<folder>" }` in skillset.json names a Claude Code mod. It is linked into `.claude/skills/`, never copied.
- `plugin/settings.json` declares settings of the host. Only a command you type places them, only in the settings file that is yours
  alone, and only the keys the host profile names. What stood there before is neither replaced nor removed. Nothing is placed in a git
  worktree, in a subfolder of a repository, or where git carries the file. A server's start and the `system_upgrade` tool place none.
- A SkillSet with a mod or with declared settings is not exchanged over a Meeting Place.

### Fixed

- agent 1.0.3: a subagent that Claude Code compacted was handed the run's next step at its restart. It is now told nothing.

**After the upgrade.** Open sessions need a restart: a running one takes up neither the new mod nor the window. After an upgrade through
the `system_upgrade` tool, `kairos-chain skillset enable compaction_handoff` places the settings.

## [3.111.0] - 2026-12-25

### Changed — compaction_handoff 0.3.0: after a compaction, the handoff is checked against the transcript

compaction_handoff (opt-in SkillSet) moves from 0.2.0 to 0.3.0. Apart from the gem version and this changelog, nothing outside
`templates/skillsets/compaction_handoff/` changes. The request for a handoff, the compaction and the read-back work as before, and
`mod/` is unchanged.

- **A check after the compaction.** The notice that names the handoff now also gives a command, `hooks/crosscheck.rb`. It reads the
  transcript on disk, without a model, and says for the quotes, paths, ids and longer numbers of the handoff and the summary in whose
  words each occurs. It lists what the operator said between the two compactions, with how much of each statement the handoff has word
  for word. It gives no verdict and writes nothing. The session writes what the handoff lacks or misstates into a separate L2 entry
  (`<tag>_check_…`, `kind: check`), and later notices name that entry beside the handoff.
- **Answers given through a hook are not the operator's.** The stand-in of an agent run answers question dialogs from a hook. The report
  keeps those answers apart from what the operator said.
- **Decisions in the operator's own words.** The request for a handoff now also asks for what the operator decided, quoted whole in
  double curly quotes or corner brackets, with the reason given. The check reads no other quotes.

**After the upgrade.** A session that asks before running commands will ask for this one after its first compaction, so a session left
unattended waits there. To let it run, allow `Bash(ruby <data dir>/skillsets/compaction_handoff/hooks/crosscheck.rb:*)`, with the data
directory written out in full. The guide (`compaction_handoff_guide`) says what the check looks at and what it does not.

## [3.110.0] - 2026-12-25

### Changed — Kairomone 0.11.0: replies as they are written, acts of its own, points for what is new, memories, a picture library

Kairomone (opt-in SkillSet) moves from 0.10.0 to 0.11.0. Apart from the gem version and this changelog, nothing outside
`templates/skillsets/kairomone/` and the `test_kairomone*.rb` suites changes. The exchange file format and the backup
archive version are unchanged. Individuals of 0.10.0 open as they are: they keep their level, look, memory switch and skills.

- **A reply appears while it is written.** The console starts Claude Code with `--include-partial-messages` and hands the
  page the unfinished text beside the event log. The finished message still decides the words, and it takes the same place
  on the page. What Claude Code thinks and what it hands to a tool are never shown as a reply. The owner's own Interrupt
  ends a turn with a quiet line, no longer with a red one and a warning about a turn from outside.
- **Model and effort on the page.** `--model` and `--effort` set what a console session starts on (by default `opus` and
  `low`), and the page changes either between turns. It shows the value Claude Code confirmed, and 不明 until there is one.
- **What a Kairomone does by itself.** A greeting, a diary entry and a walk, each with a switch under 「自分からすること」.
  Where a creation draft waits in the card 「新しい Kairomone」, the page shows three ticked boxes above the card's button. A
  Kairomone made from that draft by an answer given on the page starts with the acts whose boxes were left ticked, and the
  owner unticks what they do not want. The ticks are the console's own: no model reads or sets them, the ones that count
  are those that stood when the owner's message was taken (no box can be changed while a reply is being made), and a
  console restart shows three ticks again. A second Kairomone gets its acts only once the page shows it. A Kairomone made in a terminal session, with
  no console running, or by import, fusion or restore starts with every switch off, and those that live already keep their
  switches. An act comes at least half an hour after the last such act of any Kairomone of the host, only while the console
  runs and a page showing that Kairomone is open, and never while a turn runs or the owner is typing. The diary and the walk
  come only in the mode that asks nobody. The conversation shows such a turn as a signal from the console, never as the
  owner's words, and nothing is accepted, chosen, remembered or made because of it.
- **How often a day.** One table (`lib/kairomone/plan.rb`) with a free and a paid column says it. Greeting: once a day, or
  once in each of three parts of the day (from 7, 11 and 17 o'clock), and the signal names the part. Diary: one entry a day,
  in the paid column with a week's reflection. Walk: once a day, or three a day by itself with three hours between them.
  The paid column holds unless the KairosChain server and the console are started with `KAIROMONE_PLAN_ROW=free`. Nothing
  in the package sets that variable, and the skills' table reads the same column. In the free column the library refuses a
  second walk of a day, whoever asks. In the paid column a walk the owner asks for is never refused and counts as one of
  the day's once it has begun, and a press of the page's walk button that starts no walk costs none. A day of acts begins
  at seven in the morning. The page says the numbers of the column in use.
- **A week's reflection** (paid column). From seven on Saturday morning to the end of Sunday, in a week with two daily
  entries or more, a Kairomone writes a few sentences about its week from those entries and that week's events. It follows the diary's switch, can be
  asked for in words on any day (「今週のふりかえりを書いて」), is listed in the diary card under 週のふりかえり, and earns nothing.
  `diary_material` and `diary_write` take `span: "week"`.
- **Learning through the day.** The owner sets how often, how many times and until when, in one request. It is one run, which
  the owner starts; the console gives the signal for each next cycle and starts no run.
- **Diary and walks.** A diary entry is written from the ledger and the Kairomone's own learning, at most one daily entry a
  day, and earns nothing. A walk brings back one to three finds with their addresses; none becomes an entry until the owner keeps it.
  Only the newest walk waits, and the companion says before a new one that finds still unanswered would be let go.
- **Points for what is new.** An entry's points are decided once, when it is written, by how much of its text and how many
  of its sources the Kairomone already holds: 100, 50 or 0 for a learned entry, 20, 10 or 0 for an observation. Entries
  written before this release keep their 50 and 10, and no level goes down. A kept conversation summary earns 5 points, at
  most once a day. The page shows a bar to the next level.
- **Conversation memories can be seen and deleted.** `kairomone_companion` gains `memories` and `forget`, and the detailed
  view a card that lists the saved summaries. A Kairomone made from now on starts with its memory switch on; a conversation
  is still kept only when the owner agrees in typed words and approves the text.
- **Skills it proposes itself.** After a learning run ends, a Kairomone may propose one learning skill unasked, if a place is
  free. How many skills may be accepted at once now grows with the stage (2, 4, 8, 12, 16 on one's own machine). One that
  already has more keeps them all.
- **A picture library.** Each new Kairomone gets one of 128 figures and one of 60 eggs, with six faces, a legend stage and an
  item for its profession (40 items). The kind label of the accepted profile chooses the figure when it names one; with any
  other word a figure of the same kind is borrowed by chance, and the page says so with the draft already. The egg is always chance.
  The choice is written in the birth record. Individuals that live already, and imported or fused ones, keep the shipped
  figure of their kind. When a drawing is accepted, a new one can still be shown as its figure (「絵」「姿」).
- **The figure answers.** It can be turned by dragging, rocks when pressed, and hops once at a fresh reply.
- **A press is not lost any more.** An unchanged item of a list keeps its button when the page reads the status again, so a
  press and the keyboard focus survive. A press the page did take away is said near the place that is looked at. While a turn
  runs, Interrupt and Stop stay inside the window, and a waiting request carries its own pair in one column.
- **A second press does not reach what the page has just brought there.** A button that leads to another place of the page
  scrolls it. In 0.10.0 a second press at the same place, a quarter of a second to a second later, could start a learning
  of three cycles or ask for the mode that asks nobody, because that button had come to stand under the pointer. What such
  a move brings is held now for 0.4 s after the page stands still, as after every other move of the page's own.
- **The page.** The first screen of an empty host says how to make a Kairomone and puts that card first. A drawing that waits
  can be opened large. The topic of a learning in progress is named. The conversation follows a new reply, except while the
  owner reads further up or in an opened detail. Asking and answering buttons differ in colour. The row with the mode, the
  model and the effort is low again. In a low window of three columns (a small laptop's) the conversation has 247 px of height at
  1280 x 721, 136 before.
- **Words.** The page's Japanese was gone through once more: 学習 for run, ターミナル for 端末, 記録帳 for チェーン,
  使っているスキル for 効いているスキル, メッセージ for one sent message.
- **Creation drafts.** Storing a new draft deletes the earlier ones. The restore summary at the terminal names a Kairomone by
  its own name and writes out padding and control characters in stored text. The three terminal confirmations carry a
  Japanese line beside each English one.
- **A transformation is no longer covered.** In 0.10.0 the ground of the scene hid the new figure until the scene ended.
- **SKILL.md.** A profession asked for in words is answered: professions grow out of what was learned, and the companion
  offers to learn more in that direction. An offered candidate named in words is chosen as before. The steps of exchange and
  fusion moved to the guide.

Fixed from the known limits of 3.109.0: the lost press, the wrong transformation after a restore, the untrue sentence about
answer buttons, the select left waiting on a closed page. The second one listed there (the notice on professions that stays after a
switch) did not exist: the notice goes at once.

Known limits:

- 0.10.0 opens, backs up and restores an individual written by this release. It shows a diary entry as an observation, a walk
  that waits as one proposal it cannot answer, and there an entry edited by hand would count.
- Whether an entry is new is judged by its words and its sources. The same thing said in other words can count as new.
- Finds nobody answers hold back the walks a Kairomone goes on by itself, without a limit in time.
- Among the animals of the 128 figures there is no cat and no fox; a Kairomone of these borrows another animal's figure.
- The boxes of a creation draft live in the console's memory. A restart forgets an untick. The console goes by the
  listing alone: whatever comes to be listed under the waiting draft's ID while a turn begun on the page is open, also by
  another session, takes the ticks that stand on the page.
- A greeting before seven in the morning says 夜, and a page first opened at half past six can be greeted on each side of
  seven.
- A status read of the page takes about one and a half milliseconds for each knowledge entry of the Kairomone shown. With
  a few hundred entries the answers to a creation draft come on about a second after a turn's end, once its boxes stand.
- After the system clock is set back by hand, the half hour between two acts can be shorter once.
- In the paid column the three acts together use about three to four and a half times what one learning cycle uses, on a
  day on which all of them run (an estimate from a rehearsal with a small model).
- `KAIROMONE_PLAN_ROW` reaches the server through the environment Claude Code hands on. That was read in Claude Code's
  documentation and not tried.
- Signals for learning through the day do not continue after a console restart; the page says how to go on.
- What a console turn may do is a rule in SKILL.md, not a technical block.
- An export preview or a fusion plan made before a walk or a diary entry has to be made again.
- The page's browser suite is written for Chromium. All of it but one case was also run in WebKit 27.2, on a changed copy, where
  two cases fail now and then. Firefox 162 was looked at in 29 scenes, without the suite. No real Safari and no real phone.
- When a turn ends, the strip under the conversation goes and the text slides down by about 62 px.
- On a phone a level-up's words cover the small figure for about two seconds.

## [3.109.0] - 2026-12-20

### Changed — Kairomone 0.10.0: owner page, eggs, answer buttons, creation drafts, replies in markdown

Kairomone (opt-in SkillSet) moves from 0.9.1 to 0.10.0. It is the first release of the three
Kairomone changes merged after 3.107.0 and left out of 3.108.0 (the owner page, egg step one, the
backup fix), and of the fixes after the owner's local check of 2026-12-16. Apart from the gem
version and this changelog, nothing outside `templates/skillsets/kairomone/` and the
`test_kairomone*.rb` suites changes in this release. The exchange file format and the backup
archive version are unchanged.

- **Backups made through the server no longer fail on raw bytes.** `Paths.write` wrote its
  temporary file in text mode. Inside the MCP server, whose launcher sets the internal encoding,
  that failed with an encoding error for a host's first backup (the archive key), for a backup,
  verification or restore of an individual that holds Japanese text, and for a fusion that copies
  profession pieces. The same operations at a terminal worked. The failure is in 0.9.0 and 0.9.1.
  Archives made before and after the fix verify and restore with either code.
- **Owner page: a usual view, and request buttons that send.** The console asks Claude Code for auto
  mode first unless started with `--ask`, and asks for the asking mode when Claude Code answers
  without confirming auto. A request button sends its own text at once as the owner's message, and
  places it after the owner's words instead when the message box holds a draft. The page has a usual
  view and a detailed view of the same log. When the page itself has moved a request button, none of
  them can be pressed for 0.4 s.
- **Eggs.** At creation one of ten pattern eggs is drawn and one birth record is written beside the
  identity. An individual with a birth is shown with its pattern's egg wherever an egg is shown. An
  individual made before this release has no birth and is shown with the built-in egg, as before.
- **Answer buttons.** Accepting a waiting drawing, profile, profession or skill proposal, creating a
  new Kairomone from its draft, and choosing one of three profession candidates get buttons. An
  answer button sends fixed words and identifiers only, never a name or the companion's words, and
  never together with words from the message box. Consent to remember a conversation stays the
  owner's typed words.
- **A new Kairomone's drafted profile is a record.** `kairomone_create` gains `command` (`propose`,
  `create`, `drafts`) and `draft`. `propose` stores the draft and makes nothing. Only the newest
  draft waits, for a day at most, and none once any individual is made on the host. A call without
  `command` creates as before.
- **A press is never silent.** A press on a request or answer button either sends, or says beside
  that button why it sent nothing; what became of a send is said there too.
- **Replies keep their form.** A reply is shown with the markdown structure it is written in
  (headings, lists, tables, quotes, code, emphasis), built from the page's own elements. Nothing in
  a reply becomes a link, an image or anything that fetches or runs.
- **Growth is shown when it happens.** A level-up and a transformation are shown over the figure
  when a status read finds them, each with a short sound the page makes itself. One switch turns the
  sounds off.
- **Professions.** When a profession can be chosen the page says so and offers a request for three
  candidates. When a learning run ends and a branch is due, the companion offers three candidates
  unasked; nothing takes effect until the owner chooses. The companion is told to give each
  profession a short name.
- **The creation panel names traits in Japanese.**

Known limits:

- A press on a button in a list (the wait card, the row under the conversation, the create card) is
  lost without a word when a status read that changes that list arrives between the press's
  mouse-down and mouse-up. Pressing again works. A keyboard user loses the focused button whenever
  such a list changes.
- After a switch of the individual shown, 「職業を選べるようになりました」 can stay for the individual
  switched to until its first status read.
- A transformation held while the page is hidden is played wrongly when a restore lowers the stage
  before the page is shown again.
- The page's own explanation says answer buttons stand under the conversation for every proposal of
  the latest reply. There is one per kind, none for a drawing, and only for the individual shown.
- After a failed creation the draft keeps waiting, so a cause that lasts repeats the failure at each
  press until the draft's day ends.
- The automated page suites ran in Chromium only.
- The known limits of the owner page and the open design questions of the eggs are recorded with
  their commits (35cedbb, e3b1c27).

## [3.108.0] - 2026-12-20

### Added — the ten propositions of KairosChain as L1 knowledge (English and Japanese)

- New L1 entries `kairoschain_ten_propositions` (English) and `kairoschain_ten_propositions_jp`
  (Japanese). Each holds the generative principle, the Premise (the outermost frame), the three
  groups, and the titles and statements of the ten propositions. Until now the gem shipped no entry
  that holds the propositions: L0 `kairos.md` carries a summary of five, and the entry of the nine,
  `kairoschain_meta_philosophy`, is not part of the gem.
- The text is the rewrite v0.3 and is still under the author's review, one proposition at a time.
  Each entry says so at its top and lists the state of every part at its end. The author works on
  the Japanese text, and the English is a rendering of it. Later releases will carry changes.
- The entries hold titles and statements only. The source of the rewrite also records, for every
  proposition, what it does not claim, which mechanism in the code holds it and which does not yet.
  Those parts describe one installation and one version, and they are not part of the entries.
- L0 is not changed. How the five propositions of `kairos.md` relate to these ten is not decided.
- An instance that already holds an entry of the same name keeps its own text when the two differ.
  When they are identical, the upgrade reports the entry as unchanged.

### Not in this release

- This gem is the content of 3.107.0 plus the two entries above (branch `release/3.108.0`, cut from
  the 3.107.0 release commit). The Kairomone changes merged on main after 3.107.0 are not in it.
  The Kairomone SkillSet in this gem is 0.9.1 as shipped in 3.107.0, and those changes will be
  released under a version of their own.

## [3.107.0] - 2026-11-30

### Added — pickup 0.1.0: the receiving half of handoff (opt-in SkillSet)

- New SkillSet `pickup`. `/pickup <word>` lists the L2 handoffs whose name, or whose recording
  session's name, carries the word, newest first, then reads the first one and reports its state:
  what is done, the first action it names, the decisions it leaves to the operator. It then stops
  and never starts the work the handoff describes. It replaces copying a session's last reply into
  the next session.
- `本文も` searches the bodies too; a list found that way is shown and waits for a number, nothing
  read. With no word, or when nothing hits, it says so, lists the newest handoffs and waits. The
  count is 5 unless the operator writes `N件` (full-width digits included). A bare number is a
  query word, never a count; two words are refused.
- A query word is compared whole against the words of each name, without case. The fixed leading
  `handoff` of a handoff's own name and eight-digit dates are not words, so `/pickup handoff` hits
  only handoffs that carry the word in their topic or in their session's name.
- Session names come from the handoff SkillSet's records (`storage/handoff/<session id>.json`) and
  from the `custom-title` rows of Claude Code transcripts, read in one place. Nothing else is taken
  from a transcript. Every reply states how many handoffs were searched, for how many recorded
  handoffs a session name was found, and how many record files could not be read.
- pickup writes nothing anywhere. Only the operator starts it: the skill sets
  `disable-model-invocation`.
- **Not in the core list.** It is installed only on request: `kairos-chain skillset install
  pickup`. It depends on `handoff` >= 0.1.0.
- **Known issue:** with `本文も`, the frontmatter at the top of each handoff is searched as body,
  so `/pickup handoff 本文も` hits every handoff and a status word such as `pending` hits through
  the status field. Body lists never read on their own, so nothing is read by mistake; the hit
  count is wrong. To be fixed.
- Designed and implemented in agent run `run_20261130_122501_aa1c82`: design review three rounds
  (new blocking findings 2, 2, 0), implementation review one round (none). The operator has not yet
  confirmed the two provisional closures.

## [3.106.0] - 2026-11-30

### Fixed — plugin projection stopped on L1 tags written as a comma-separated string

- An L1 entry whose frontmatter reads `tags: a, b, c` holds one YAML string, not a list. The L1 parser
  already reads that string as a list. `KairosMcp.collect_knowledge_entries`, which builds the
  projector's input, passed it through unchanged, so `compute_source_digest` (`String#join`) and the
  knowledge meta skill (`String#first`) raised `NoMethodError`. It now applies the parser's own rule,
  `AnthropicSkillParser.normalize_tags`, made public for this, so the two readers agree.
- Effect before the fix: on the default host, `project!` wrote each SkillSet's skills and agents, then
  stopped before hooks, host MCP config, stale-file cleanup and the manifest. On a host that requires
  another host's projection (OpenCode), its dependency check computes the digest first, so `project!`
  stopped before writing anything. `project_if_changed!` wrote nothing on any host. Server
  start, the `plugin_project` tool, `system_upgrade` and the SkillSet-update CLI each rescued the
  error into one line (stderr, a tool result, or a warning), so it showed up only as hooks or skills
  that were never placed. `bin/kairos-plugin-project` does not rescue and exits with the error.
- `tags: a, b, c` and `tags: [a, b, c]` now give the same projection digest, so rewriting only the
  syntax of the tags does not trigger a re-projection.
- Present since plugin projection was introduced (3fdf795); not a regression. Reported by another
  KairosChain instance, which hit it on installing the `handoff` SkillSet.
- Same reader, same kind of disagreement: `KairosMcp.parse_frontmatter` loaded frontmatter without
  the classes the L1 parser permits (`Symbol`, `Date`, `Time`). A bare date such as
  `date: 2026-11-29` raised, the rescue returned nil, and the entry silently dropped out of the
  projected knowledge list. On the instance where this was found, 7 of 119 L1 entries with
  frontmatter were missing from that list for this reason alone.
- Frontmatter that is not a mapping is now skipped, as unreadable frontmatter already was. In 3.105.0
  a number, `true`, a float or a list of plain values raised out of the collector and stopped
  projection for every entry; a bare date and a list holding a date were skipped; a string was
  collected, under its file name (or under "name" when the string contains that word). All are now
  skipped. Without this guard, permitting `Date` would have made a bare date raise as well.
- Tests: `test_plugin_projector.rb` Sections 11 and 12.

### Fixed — project_manager 0.8.1: a write through one pm tool no longer reverts another's

- Each pm tool kept the store it loaded at first use and wrote that copy back whole at every save.
  Under stdio each tool is one long-lived instance in the server, so a write through one tool was
  silently reverted by the next save through another whose copy predated it; a provenance entry
  `pm_record` appended was dropped by the next `pm_item` update. `ToolHelpers#pm_store` now reads the
  store from disk at every call. The fix was first written on the held `pm-l2-proposals` branch
  (f2f4342) and ships here on its own.
- Not closed: there is still no lock between concurrent writers (other processes, or concurrent
  requests in one HTTP server, which serves up to five at once), and the temporary file has one fixed
  name. Two saves in the same instant can overwrite each other or fail; the window is now one call
  rather than a whole session.
- After upgrading, restart every open session and the daemon. A server started before the upgrade
  still runs 0.8.0: it keeps its copy, so its next pm save reverts what upgraded sessions wrote.
- Tests: `project_manager/test/test_store_reread.rb`, red before the fix.

### Added — a handoff records itself on the work items its session worked on (handoff 0.1.1, project_manager 0.8.1)

- `pm_item command: handoff` records a session's handoff on one item, in one load and one save. It
  links the handoff, identified by its L2 name and L2 session (names repeat across sessions), with a
  note carrying the next action and the session's reading, with the status the reading met. A
  finished reading moves an `open` or `active` item to `awaiting_gate`, never to `done`, and leaves
  every other status as it is. A stuck reading adds a `world_event` dependency unless an unresolved
  dependency of any kind already has that ref (`resolve_dep` matches on ref alone) or the item is
  `done` or `dropped`, and the note then names that dependency's exact ref. A retry — the latest link for the
  same name and session already carries the same arguments — writes nothing; a handoff re-saved in the same
  session with a new next action or reading is recorded again, because `context_save` updates a
  (session, name) in place. A refused call (a missing argument; one with nothing but whitespace, control characters such as
  BEL, and default-ignorable characters once its ends are trimmed; or a basis or blocker that does
  not fit the reading) writes nothing. This is a character-class rule, not a promise that the text
  renders: a character drawn blank, such as U+2800 BRAILLE PATTERN BLANK, still counts. An optional argument that is blank counts as not given. Because the check and the write share one load, a status changed since the session
  last looked is the one the write is judged against.
- project_manager's skill declares the duty in a new section "At handoff": which item ids qualify
  (the operator gave it for this work, the session changed it with a pm tool for this work, or a
  resumed record names it for this work; not an id seen in a listing, not a title, not an item only
  read), the one write, a read before a stuck reading so an existing blocker's ref is reused, and one
  report line per item. After a failed call the session repeats the identical call once: a call that
  landed returns `linked: false` and writes nothing, one that did not is written then; when the repeat
  fails too, the report line says it is not known whether the call was written. The secretary sub-agent's prompt now counts nine `pm_item` commands and says
  `handoff` is not its command.
- `handoff`: a new step asks the session to carry out the handoff duties that installed skills
  declare, and the report gives their lines, or one line saying none was found in the skill listing.
  The skill names no SkillSet. Its manifest now says those duties write where their skills say.
- A link cannot be removed and a marker cannot be moved back with the pm tools; only a hand edit of
  `store.json` undoes a wrong link. The narrow rule for which ids qualify exists for that reason.
- A server started before the upgrade answers `handoff` with an unknown-command error until it
  restarts.
- Not closed: there is no lock between concurrent writers, as for every pm write (above). Whether
  sessions reliably follow a duty they find through another skill's description is not yet observed.
- Tests: `project_manager/test/test_handoff_duty.rb` (26 cases; each mutation listed in the review record
  turns at least one red) and a case in `handoff/test/test_handoff.rb` for the skill text, which
  matches multi-word SkillSet names with any run of underscores, hyphens or whitespace between the
  words, in any case, and leaves one-word names alone.

## [3.105.0] - 2026-11-29

### Changed — Kairomone 0.9.1: garden page, console control state, archive version 4

Kairomone (opt-in SkillSet) moves from 0.9.0 to 0.9.1. Its stored formats are unchanged except the
backup archive, which gains version 4; the console's event stream changes as described below. Apart
from the gem version and this changelog, nothing outside `templates/skillsets/kairomone/` and the
`test_kairomone*.rb` suites changes in this release.

- **Owner console and snapshot page, rebuilt as one garden page.** The console and the snapshot page
  take the look and order of the earlier Dots build: one column in the garden order on phones and
  short or narrow windows, three columns from 1280 px wide and 721 px high, and the content capped at
  760 px in one column. Starter figures get stage parts and a wardrobe that lives in the page only
  (per tab, never sent to Claude): 24 layers split from the flat starters, which stack back
  pixel-identical, 21 new parts, and a manifest. Status hands the checked layers out while a starter
  is shown. Error text is put into plain Japanese only where the text Kairomone or the console wrote
  can be matched; anything else is shown in its original words. Tool cards fold under one line, and a
  thinking strip shows while Claude works.
- **A waiting permission request stays answerable.** Allow and Deny are the last, sticky row of the
  request's card, in view at every window size measured; what became of an answer is said in that
  row. Message headers name the Kairomone again after a reload.
- **The console alone holds its control state.** A mode switch is a named request: `mode_request`
  when it is queued and exactly one `mode_request_closed` (confirmed, unconfirmed, other_word or
  child_exited); `mode_unconfirmed` is gone. `POST /mode` answers `202 {sent, seq}` and the page
  settles its own call by that number; `POST /interrupt` answers `409 {error: refused, reason}`
  (stopped, child_exited, not_started) when nothing was handed over. The page shows what the
  console's events say instead of keeping its own copy, so a reload, a late answer or a closed page
  cannot leave a stale switch. While no mode has been reported, the mode detail no longer adds the
  sentence about an unconfirmed switch.
- **Backups: archive version 4.** A version-4 archive's signature covers the archive version and the
  manifest, so a signed archive can no longer be relabelled to another version and still verify.
  Version 2 (0.8) and version 3 (0.9.0) archives keep the rule they were written under and still
  restore as signed by the host that made them. The reader accepts versions 1 to 4 and refuses a later
  one as written by a newer Kairomone.
- **Backups: a restored twin no longer carries another individual's pending transplants.** Listing
  and transplanting keep only the intents this individual can complete, so inherited ones no longer
  fill its 100-intent limit.
- **First run and status.** `status` lists as `recent` the ten newest L2 entries of any kind, ordered
  by the time in `created_at`. An identical retry of a knowledge creation whose ledger record never
  landed now completes that record from the bytes on disk, when those bytes are the ones Kairomone
  wrote; an entry whose file other hands changed stays pending, as before. Fixes from a pre-beta
  audit of the console, backups and first run are included, with pinned audit tests; the four audit
  tests that were left failing during 0.9.0's development now pass.

Known limits:

- A host still on Kairomone 0.9.0 refuses a 0.9.1 backup (archive version 4) as written by a newer
  Kairomone. Restore it with 0.9.1.
- Versions 2 and 3 both sign the bare manifest, so a version-3 archive relabelled as 2, or the other
  way round, still verifies. It is then read by the rules of the version it names; version 2's path
  set refuses `skills/` files.
- A knowledge entry re-created after an interrupted first attempt holds two identity records and stays
  pending through an identical retry, so that Kairomone's backups stay refused. There is no remedy
  yet.
- A permission answer that gets an HTTP 500 is still reported as not sent, although the console may
  have applied it.
- Not measured against a live Claude Code: how it refuses a mode switch, and whether a status report
  can arrive before its answer when switching back to asking. Until then the console confirms a
  switch only in the order answer, then status.

## [3.104.0] - 2026-11-28

### Added — handoff 0.1.0: one command for the end-of-session handoff (opt-in SkillSet)

- New SkillSet `handoff`. `/handoff` has the session write a handoff to L2 with `context_save` and
  then run `scripts/record.rb`. The script checks that the saved file exists and ties it to the
  Claude Code session that wrote it.
- A handoff carries the writing session's estimate of priority in its frontmatter: `importance` and
  `urgency`, each 1 to 5, with a one-line basis. The script copies the numbers from there. They are
  the session's reading and not the operator's ruling.
- **Nothing outside L2 unless the instance asks.** `config/handoff.yml` ships with `log_file` empty.
  When an instance names a file there, `/handoff` appends a comment block with the L2 name, the
  priority and the resume command. A SessionEnd hook appends the last prompt the operator typed, the
  model's final reply, the handoffs the session recorded (or the line that it recorded none) and the
  resume command. Every line starts with `#` except the resume command, which is
  `claude --resume <uuid>`, or `claude --resume "<title>"` when the title is made of letters,
  digits, `_ . - /` and spaces.
- **Not in the core list.** It is installed only on request: `kairos-chain skillset install
  handoff`, or `system_upgrade` with `names: ["handoff"]`. An upgrade check lists it as optional and
  changes nothing for instances that do not install it. It adds no MCP tools, and installing it
  records nothing on the chain (layer L2).
- **Claude Code only.** The hook and the script read Claude Code's session id, its SessionEnd input
  and its transcript rows. The transcript format is internal and undocumented (checked on 2.1.332),
  and the readers skip what they do not recognise. Hook input the hook cannot read ends quietly with
  exit 0, so a copy delivered to another host does nothing there. A session end cannot ask the model
  for anything, so a session that ends without `/handoff` gets the line
  `L2 handoff: none saved in this session`.
- A relative `log_file` is read from the directory that holds the data directory, for the hook and
  the script alike. Both write the log and the session's state under one lock, the log first.
- Known limits:
  - A run cut between the log append and the state write can repeat a block or leave a handoff
    unlisted at the next session end.
  - The prompt and the reply shown are the last of each and are not always a pair.
  - A title shared by two sessions makes the title form of the resume line ambiguous. The session
    id is on the comment line above it.
  - The scripts need the Ruby that runs KairosChain. An older `ruby` first on the host's PATH makes
    the hook exit 1.
- Implementation review: one pre-flight falsifier and three rounds. New blocking findings by class
  went 9, 10, 2. The seat that runs mutations was not convened in round 3 and untested behavior
  became advisory there, so the third count is not comparable with the first two. In round 3 the
  two persona reviewers, Cursor and Gemini approved, and Opus 5.5, Sonnet 5.5 and Codex asked for
  one shared change (rows that start with a tag carrying attributes). That change was made after
  the round. It was checked by the tests and against 133 real transcripts by its author, and no
  seat has read it. 78 tests, and 89 single-check removals all fail them.

## [3.103.0] - 2026-11-22

### Added — trust_gate 0.1.0: an on-demand gate for trust boundaries (opt-in SkillSet)

- New SkillSet `trust_gate`. It asks four questions of a design or a diff that adds or changes an
  entrance into an instance: an external connection, a credential, a run handed to another agent or
  process, or outside text that a model will read. The questions are whether trust is attached to
  verified content or identity and not to a location, whether authority is issued for one piece of
  work and ends with it, whether outside text stays data whichever layer delivers it, and what a
  compromised part could reach.
- It is a gate that is called, not a norm that is always on. The operator calls it by name. It
  answers per place with file-and-line evidence, it does not block, and it fixes nothing. Every
  report ends by saying that it is what one reading found and not a complete inventory.
- The SkillSet adds no MCP tools, no hooks and no config. It ships L1 `trust_boundary_questions`
  0.3.1 (the questions and the only definition of the answer form), a plugin skill for the calling
  session, and the subagent `trust-gatekeeper`, which did not write what it judges.
- **Not in the core list.** It is installed only on request: `kairos-chain skillset install
  trust_gate`, or `system_upgrade` with `names: ["trust_gate"]`. An upgrade check lists it as
  optional and changes nothing for instances that do not install it.
- The subagent's tools are an allowlist (read, search, list a directory, retrieve the entry). On
  Claude Code the host's own record showed exactly those tools for a fresh process, and those plus
  the hand-back tool for a subagent. **The OpenCode projection drops the allowlist** and keeps only
  the denial of Write, Edit and Bash, so on that host the judge holds more tools than the work
  needs. A definition edited during a session is not picked up until a new session.
- The standard the judge obeys is looked up by name. An entry of the same name in an instance's own
  knowledge store is returned before the SkillSet's entry, so an instance that already holds one
  must remove it to use the shipped text.
- Design review: three rounds. New blocking findings went 9, 2, 0, and round 3 was 5 of 5 seats
  APPROVE. One call of the gate used 119 to 173 thousand subagent tokens in the trial.

## [3.102.0] - 2026-11-20

### Added — llm_client 0.5.0: provider `antigravity` (the Antigravity CLI, `agy`)

- New llm_client provider `antigravity` (`AntigravityAdapter`) drives `agy`. The prompt goes to stdin
  as one stream-json line, because `agy -p` takes the prompt only as its own argument. The call runs
  under a per-call agent definition whose tool allowlist is empty (the only guard that removes web
  search), with session settings that deny all seven permission actions under strict permission mode,
  and with `--sandbox` and slash commands off. Plan mode is not used: it injects the /plan procedure
  and wrote plan files under `~/.gemini/antigravity-cli/brain/`. Success requires exit 0 and a
  `result` event with status SUCCESS and a non-empty response, since a turn whose tool was auto-denied
  exits 0 with nothing said. On every run, before success is judged, a reply is refused unless the
  session reports this call's agent (a random name per call) and strict permission mode, and every
  tool step's last state is the CLI's own permission refusal (a tool that completed, failed after
  running or never reported an outcome, and any unrecognised step or event, refuse the reply).
  Measured: outside read, shell fetch, web search and a 100 KB prompt. **Not yet measured: the write
  probe.** No `model_observed` is returned: the CLI's init event names a model before any model has
  answered.
- agy keeps every turn on disk under `~/.gemini/antigravity-cli/` and no setting turns that off, so
  whatever is sent through this provider persists there.
- **The default multi_llm_review roster is unchanged.** No seat uses this provider unless an
  instance's own config names it.
- Review state: three multi-LLM review rounds (2026-11-15 to 2026-11-18). The fixes for the round-3
  blocking finding (a tool step left active passed the after-run check) have not been re-reviewed.
- Not changed: core `Capability::EXTERNAL_BINARIES` does not name `agy`, so the capability manifest
  under-reports this dependency.
- Upgrade note: `kairos-chain upgrade` overwrites an installed SkillSet whose files differ from the
  gem's, whatever the two versions are (only `config/` is left alone). An instance that carried
  llm_client 0.5.0 ahead of the gem was put back to 0.4.0 by the 3.100.1 and 3.101.0 upgrades; from
  this release the two are equal. The upgrade itself is not changed.

## [3.101.0] - 2026-11-20

### Added — succession edges on the L2 save path; dream 0.4.0 digests read them, label membership and record checks

Implements dream_digest design v0.13. First use of dream_digest (0.3.0) showed three ways a digest could
misstate its sources: a change of mind read as a disagreement, a digest calling itself fresh while its
topic had grown, and no reader but its writer.

- **Core: succession edges.** An L2 node declares that it replaces or corrects an earlier L2 node in its
  own frontmatter: `relations: [{type: replaces | corrects, target: "v1:<session_id>/<name>", part:
  <optional>, grounds: {quote, by} | {contradicted_by}}]`. An edge is valid when it carries grounds and
  its formal target exists (a soft-archived node exists). `ContextGraph.succession_edge_failures` states
  the two conditions once, for the save path and for any reader. **`context_save` now refuses a save
  whose `replaces` / `corrects` edge fails either one**, stores nothing and returns the reason; the
  writer may save the node without the edge. Saves that declare no such edge are untouched, and
  `informed_by` may still point forward. Other relation types, `supersedes` included, stay accepted and
  declare no succession. A writer holds names and an edge stores only the formal form:
  `ContextManager#formal_targets_for(name)` lists the nodes that bear a name, and a refusal for a missing
  target names them.
- **dream 0.4.0 — what a digest reads.** The READ set is the selected nodes closed under succession: a
  node that declares succession over a member is a member whether or not it carries the topic's tag, and
  so is the target of a member's valid edge. The generation directive lists the declared edges as data,
  states a replacement only where a valid edge declares one, does not compose edges, and labels every
  other difference between sources as date-only. Selection by tag no longer aborts on a node whose
  frontmatter does not parse. A soft-archive stub keeps the relations its node declared.
- **dream 0.4.0 — labels.** `read` evaluates two independent conditions now, for the caller, and stores
  neither: drift (a source changed) and membership (the recorded selection rule, applied again and
  closed, against the snapshot). A digest made from an explicit list, a node whose relations cannot be
  read, and a store not read in full are membership-unknown, never fresh. Pass the `selection_rule`
  that `package` and `refresh` return on to `write`.
- **dream 0.4.0 — events and checks.** A generation and a check are events in an append-only,
  hash-chained log per topic (`dream/digest_events/<slug>.jsonl`), apart from the artifact. The latest
  generation event of a topic is its current one; labels are given only to stored text whose hash is its
  output hash, and other stored text is not shown. New modes `check_package` and `check` let a context
  other than the author compare a digest with its sources. A check counts only when both identities were
  supplied by the invoking layer (an authenticated HTTP user), they differ, and the text compared is the
  generation's output; a check of other text is recorded and listed on no label. Over stdio no identity
  is supplied, so checks are recorded and listed and none counts. New mode `targets` turns a node name
  into formal targets.
- **dream 0.4.0 — access.** Nodes resolve under the roots core gives the caller's user context. A caller
  that cannot read the whole READ set of a topic's current generation gets the reply a topic with no
  digest gets, from every mode. A write whose snapshot names a source that no longer resolves is refused.
- **Upgrade notes.** A digest written by dream 0.3.0 has no generation event: it is not shown, and
  `sweep` reports it for regeneration. The blockchain block of a digest event is now
  `dream_digest_event` with the event id alone (was `dream_digest_generation` with the provenance
  refs). dream 0.4.0 needs this core (`min_core_version` 3.101.0).
- Reviewed in two implementation-review rounds by nine seats; one blocking finding in round 1 (a write
  that dropped a vanished source recorded too narrow an access scope), fixed, none in round 2. Left
  open: a source edited between `package` and `write` is recorded with its new hash; the event log is
  never compacted; a topic name is one namespace across user contexts.

## [3.100.1] - 2026-11-18

### Changed — multi_llm_review codex seat moves to gpt-6.2-astra

- The codex slot of the default roster runs `gpt-6.2-astra` (label `codex_gpt6.2-astra`), replacing
  `gpt-6-astra`. Same slot and effort (high); roster size and reference ratios unchanged.
- Tested before the swap through the shipping adapter, prompt builder and verdict parser: two trials per
  model on one function with three planted defects; both models found all three and put the verdict on
  line one. 6.2 graded the same defects higher and used about 4% more total tokens. Not a calibration.
- Runs recorded under `codex_gpt6-astra` keep that label. L1 `multi_llm_review_workflow` 3.17.2 records
  the change.

## [3.100.0] - 2026-11-04

### Added — compaction_handoff 0.2.0 and Kairomone 0.9.0 ship as SkillSet templates (opt-in)

Neither is installed by `system_upgrade` or `kairos-chain upgrade`; install each by name.

- **compaction_handoff 0.2.0.** Keeps a long-lived Claude Code session's work across context compaction,
  for sessions run with auto-compaction off. A Claude Code mod (`mod/`, loaded per session with
  `claude --plugin-dir <data dir>/skillsets/compaction_handoff/mod`) asks the session for an L2 handoff
  once usage passes `request_ratio` of the window, compacts as soon as that turn has ended, then asks the
  session to read the handoff back. Three command hooks stay as insurance: each turn start past the
  request point repeats the request, every compaction leaves a figures-only fallback record in L2, and
  after every compaction the session is told which handoff to read. An operator interrupt, `/compact` or
  `/clear` ends the mod's cycle; it never compacts while a turn runs or for a subagent.
- **Kairomone 0.9.0.** Single-owner companions, any number per host, that grow through owned L1/L2 and
  owner-started, evidence-backed growth runs driven by the host assistant over MCP; signed backups,
  owner-accepted drawings as checked static SVG, and an owner-started loopback console page. No L0
  changes, no built-in LLM or scheduler.

### Changed

- The gem ships files under `templates/**/.claude-plugin/` (a mod's manifest); the file globs did not
  enter dot-folders before.

**Upgrade notes**

- Install compaction_handoff fresh (`kairos-chain skillset install compaction_handoff`). SkillSet upgrade,
  the SkillSet content hash and the exchange archive still skip dot-folders, so an upgraded or exchanged
  copy lacks `mod/.claude-plugin/plugin.json` and the mod does not load. Check that the file exists.
- With compaction_handoff installed and projected, its three hooks act on every Claude Code session of the
  project; the mod acts only in sessions started with `--plugin-dir`.

## [3.99.0] - 2026-10-25

### Security — Secure MMP v1: MMP direct mode discloses only what is public, and can admit only pinned keys (mmp 1.3.0, secure_mmp 0.1.0)

MMP direct mode listed every L1 entry with its file path to unauthenticated peers, served the body of a
private entry to anyone holding a session, and took a static identity signature — published and identical
every time — as proof of who a peer is. This release makes it safe to leave direct mode listening between
two machines.

- **Disclosure.** Listing, details, content, the card and every introduce draw from one public set, and no
  response carries a filesystem path. A name that is not served is answered exactly as an unknown name.
  Publicity belongs to an L1 entry and is decided by its main file (`public: true`, or `public_by_default`
  in `meeting.yml`); other files under the entry inherit it and can only narrow it. A file whose front
  matter is opened but cannot be read is private.
- **Admission.** `kairos-chain --http --admission pinned` issues direct-mode sessions only to keys the
  pinned decider admits, presented with a fresh, single-use proof addressed to this listener
  (`--origin URL`, repeatable). Whatever the policy cannot read or verify admits nobody, and only sessions
  the listener issued are honoured. Without `--admission` a listener behaves as before.
- **Records.** Pins and SkillSet publications are chain records signed by the instance's MMP key, forming
  their own sequence (each names the one before), verified in core. A copy of an earlier record counts for
  nothing; a record signed by another key is ignored and logged once. They are written by operator
  commands — `kairos-chain peer pin add <alias> <key_sha256> --url URL`, `peer pin revoke`, `peer pin
  list`, `skillset publish|unpublish <name>` — which never generate a key. The `peer_pin` MCP tool can list,
  revoke and show refused knocks, never add.
- **Meeting-only listener.** `--http --meeting-only` serves only `/meeting/v1/*` and `/health`, loads every
  enabled SkillSet that depends on mmp, and limits request bodies to 256 KiB (needs Puma's
  `http_content_length_limit`). On a non-loopback address it starts only with an explicit `--admission`.
- **secure_mmp 0.1.0** ships as a gem template and is not installed automatically: install it by name.

**Upgrade notes**

- Per-entry publicity can make sub-documents of existing `public: true` entries public: a Meeting Place
  host with public entries exposes their other files after upgrading. Mark sub-documents `public: false`
  where needed.
- SkillSets are not served in direct mode until published (`kairos-chain skillset publish <name>`).
  Nothing is published by the upgrade.
- Under this core, mmp below 1.3.0 answers `503 mmp_upgrade_required` on `/meeting/*`. Upgrade the mmp
  SkillSet together with the gem, and run gem ≥ 3.99.0 in every process that uses a data dir before
  upgrading it.

Design frozen at v0.4 after three design-review rounds; six implementation-review rounds, the last
(codex) approving with no blocking finding.

## [3.98.0] - 2026-10-24

### Added — L1 `photo_song_slideshow`: photos → song → slideshow or music video

A shipped L1 knowledge entry for turning a set of photos into a song and then into a video: the agent
writes the lyrics, the person makes the song (SUNO or similar), and the entry carries everything after.

- **Slideshow mode**: photos out of WhatsApp Desktop with readable names (`whatsapp_media.rb`), a
  150-photo survey for about 10k tokens and duplicate detection (`survey_photos.rb`), tempo fitted to the
  kick drum (`analyze_audio.rb`), line timing of the person's own lyrics by speech recognition
  (`align_lyrics.rb`), and a beat-cut HTML player plus an MP4 without shake (`build_slideshow.rb`,
  `check_motion.rb`).
- **MV mode**: a canvas page (`assets/mv/mv_engine.js`, `mv_template.html`, `scenes.example.js`) with 20
  scenes — split screens, twin clocks, a phone receiving photos, polaroids dropping on the beat, a heart
  window over two faces, portrait clips side by side, a candle, a flame writing the title, every photo
  forming a heart — plus light leaks, bokeh, bloom, letterbox and word-by-word lyrics. `mv_render.rb`
  drives headless Chrome frame by frame, so the MP4 equals the paused preview; it renders resumable
  20-second segments keyed by content, re-renders only a stated range (`--keep-outside`), and writes
  1080p and 720p copies (`--light`). `mv_assets.rb` prepares pictures, cuts characters out of sticker
  sheets and cuts video clips, refusing any output that could land on a source file.
- `align_lyrics.rb` writes word times, re-recognises quiet passages on their own (`--extra-pass`), warns
  when the recording is probably a different song, and reuses a transcript only for the same recording.

Ruby standard library only; ffmpeg, ImageMagick 7, Google Chrome and a speech recogniser (`whisper-cli`
or `mlx_whisper`) are external commands. Two rounds of multi-LLM review; the second round's findings
were fixed after the round and checked by the author only.

## [3.97.0] - 2026-10-23

### Security — Meeting Place agent ids can no longer be taken over (hestia 0.3.0, mmp 1.2.0, skillset_exchange 0.2.0)

Anyone who knew an agent id could register it again with their own key, or present the static identity
signature the agent publishes, and then withdraw or replace that agent's deposits. The Place also honoured
session tokens the core P2P introduce endpoint mints for any presented id, unregister and knowledge needs
acted on the agent id named in the request body, and SkillSet storage directories (`<name>_<id>`) could
collide across depositors.

- **Key binding.** An agent id is bound to the first key that registers it, in `agent_bindings.json` under
  the storage directory. No request and no fade-out changes or removes a binding; only the operator editing
  the file with the Place stopped does. New bindings are limited to `binding_rate_per_hour` (default 60).
  A bindings file that cannot be read stops the Place; a missing one is accepted only on a Place that has
  never run.
- **Registration proof** (`MMP::RegistrationProof`). Registration carries an RSA-PSS signature over the
  https origin the client dialed, the agent id, the issue time and a single-use nonce. The Place accepts only
  its own origin (`meeting_place.web_ui.place_host`), fresh proofs that no earlier process could have
  accepted, each nonce once, and keys with exponent 65537 and at least 2048 bits. Static identity
  signatures are refused (`registration_proof_required`): **clients must update to mmp 1.2.0**.
- **Sessions.** The Place honours only sessions it issued (marked in the session store, carrying the hash of
  the binding).
- **Unbound ids holding items** from before this release are bound only by a key that signed everything held
  under them (deposits, attestations, SkillSet deposits), and only while every place extension declared by
  an enabled SkillSet is mounted. Place extensions must implement `holdings_evidence(agent_id)`.
- **Writes act on the session id.** Unregister and needs refuse a body `agent_id` naming another id; a signed
  attestation payload must name the session id.
- **Storage.** A SkillSet directory or board content file belongs to the first deposit holding it (compared
  case-insensitively); colliding deposits are refused (409 `storage_conflict`).
- **Client.** The id a client presents to Meeting Places lives in `keys/mmp_place_id`: random for keypairs
  created from now on, the previous id for existing installs. `meeting_connect` takes `fresh_id: true` to
  take a new id after `key_mismatch`. `meeting_place_status` reports the running Place, including
  `unmounted_extensions`.
- **Upgrading a Place that has run before:** create `<storage>/agent_bindings.json` (bindings you hold, or
  `{}`) before the first start; then check `/health` shows `place_started: true` and `meeting_place_status`
  lists no unmounted extensions.

## [3.96.1] - 2026-10-22

### Fixed — agent runs convene the persona seat their reviews declared none for (agent 1.0.2)

A run review dispatched multi_llm_review with `persona_count_declared: 0` and collected with no persona reviews,
so every round counted four seats where the operator's roster has five, and the report said so in one line.

- Each review round declares three personas (design: architect, security, operability; implementation:
  correctness, performance, api-design; document: ontologist, skeptic, integration) and stores their prompts —
  multi_llm_review's own canonical prompt for the same bundle, under a persona header — in run storage.
- The actor launches each seat with a one-line marker that the PreToolUse hook replaces with the seat's prompt.
  From then on the subagent is a seat for its whole life, recognised by the host's meta file naming that launch;
  it may read only its prompt file and hand back. Messages and stops aimed at a seat are refused.
- Each seat is settled at its SubagentStop from the hand-back the hooks kept, before the hazard and question
  readers; agent_advance settles launches the host never started or never stopped. A seat whose transcript
  shows another prompt is not submitted.
- agent_advance waits about 540 s per call for running seats, submits each settled reply with the verdict and
  findings multi_llm_review's own parser reads from it, one per line the seat wrote, so a finding's severity
  and consequence come from the same line, and gives the stand-in each persona's own reply. A finding whose
  consequence clause (or location) lies past the point where multi_llm_review cuts a persona finding is
  rebuilt with the clause and its location after a shortened body, so the cut does not record a P0 as one
  that stated no consequence. A seat never launched holds the round only until the first reminder; missing
  seats become a shortfall named in the report, and seats launched late or never are named on the review's
  closure item. Until the round collects or its token expires the Stop hook sends the actor back to
  agent_advance (three times without an advance between, and once more after a turn in which a seat started or
  ended, then the run rests), so the round collects before its token expires. From ten minutes before the
  token's end no seat is launched or asked for. Collect closes the round's seats under the lock that admits
  launches and settles its remaining launches, so no launch outlives the round and the seat refusals end with
  it; agent_stop closes the seats of a round that never collected. A close that fails because the seat lock
  cannot be taken is journaled as such (`seats_close_failed`) and the settled replies are still submitted. A settled seat may be stopped; it is
  never messaged.
- The seats run on the session's own plan; no policy spend counter counts them.
- `depends_on` pins multi_llm_review >= 0.12.0. L1 multi_llm_review_workflow 3.17.1.
- Design: `log/agent_persona_seats_design_v0.3_20261022.md` (two design review rounds, four implementation
  review rounds and one falsification check; the P1s of each fixed). Probed live on one host: three seats
  launched through the rewrite, all three submitted, five seats counted.

## [3.96.0] - 2026-10-21

### Changed — multi_llm_review says what the roster was when a result is read (multi_llm_review 0.12.0, llm_client 0.4.0)

A seat whose reviewer CLI was missing, logged out or refused by codex used to leave the count as `transport`, and
an APPROVE carried no feedback at all, so a review decided by two Anthropic seats read like one decided by four
seats from three makers. A Codex host's persona team was recorded as Claude's.

- A failed seat's reason is the cause its CLI adapter established: `cli_missing` (the binary is not on the PATH the
  server searched), `cli_unauthenticated` (the CLI, asked after the failure with its own status command, says it
  holds no credential), `workspace_refused` (codex refused a working directory outside a git repository) or
  `cli_timeout`. Anything else stays `transport`, which now means an error with no established cause. Nothing the
  CLI printed is read for this: codex prints the prompt and the files it read.
- `vote_tally.roster_health` states the seats, how many counted, each seat that did not count with its reason, and
  each counted seat's maker with where it comes from (observed, configured, or declared by the caller). When a seat
  did not count or maker diversity is not established, `feedback_text` starts with one line, on APPROVE too:
  `Roster: 2 of 4 seats counted (1 caller-declared) — not counted: cli_missing: codex_gpt6-astra, cursor_composer2.5; maker diversity not established.`
- INSUFFICIENT says how many seats counted and how many were needed, that a seat can be added in config, and the
  action that restores each lost seat where one exists. The tool advises no strategy.
- Every seat is dispatched with `no_fallback`: an API-key seat whose key is unset fails on its own provider instead
  of being re-run on claude_code under its own name.
- New optional argument `orchestrator_host` (`claude_code`, `codex_cli`, `cursor`, `other`). `claude_code` or none
  keeps `claude_team_<model>`; `codex_cli` records the persona seat as `codex_team_<model>` with provider
  `codex_cli_host`. Records carry `orchestrator_host` and the server's own `host_detected`.
- `multi_llm_review_wait` reports answered and failed seats separately.
- The verdict and the quorum are unchanged. VERDICT_SCHEMA_VERSION 3, feedback_text_schema_version 2;
  multi_llm_review's min_core_version is 3.24.9.
- config gains a commented second codex seat for a machine with only the codex CLI. Upgrades never rewrite an
  instance's config; add it by hand.
- llm_client 0.4.0: `ApiError` carries the `code`, and `CallRouter` and `llm_call` return it as `error['code']`.
  After a failed CLI call one status command runs (never when the dispatcher ended the call; at most about 19 s).
  The error message and its ErrorTaxonomy type are unchanged, so every other llm_client caller sees only the added
  key and that pause.

Design: `log/mlr_non_claude_host_design_v0.3.3_20261021.md`, frozen after four review rounds; implementation
reviewed in two (records `log/mlr_non_claude_host_*`).

### Changed — L1 `multi_llm_review_workflow` 3.17.0

§ Auto Mode vs Manual Mode sent a missing CLI to a "Manual mode" the runbook never described. It is replaced by
§ Execution Environment / Reduced rosters and non-Claude hosts: what each failure reason means and what restores
the seat, the roster line, what a Claude-only, a non-Claude-host and a codex-only setup count under each strategy,
and how a host's per-call time limit meets a long review call.

### Fixed — `capability_status` reported installed reviewer CLIs as missing

It searched PATH for files named `claude_cli`, `codex_cli` and `cursor_cli`. It now probes the binaries the
adapters spawn (`claude`, `codex`, `agent`), runs `--version` without a shell, and names the binary it searched for.

## [3.95.1] - 2026-10-21

### Changed — the agent SkillSet ships a sample policy, `default_2026_10_20`, instead of `masa_2026_10_20` (agent 1.0.1)

`masa_2026_10_20.rb` named its author and cited a record that exists only in the author's instance.
`default_2026_10_20.rb` carries the same rules (the stand-in may answer from the operator's recorded words, from
the instruction mode, and reversible questions no recorded word covers; review consent; no project exempt from the
data check; 10 rounds per review; 300 stand-in calls), with comments that say what each rule does. The stand-in
reads the policy file, comments included. Adopt it with `adopt policy default_2026_10_20 ac4ae89b`; adopting it
consents to sending the run's artifacts to the reviewers configured in multi_llm_review.

`masa_2026_10_20.rb` is no longer shipped and is not listed in `removed_files`, so upgrade leaves an installed copy
and a forced reinstall keeps the installed copy: an instance that has it keeps it, and an adoption of it stays valid. It is another operator's sample with the same
rules: an instance that never adopted it may delete it, and one that did may adopt `default_2026_10_20` instead. A
shipped policy is never changed in place; a changed rule ships under a new policy name in a new file. Design:
`log/agent_policy_default_and_proposal_design_v0.7.2_20261021.md`.

### Changed — personal material out of the shipped agent tree

Home paths, a person's project and course names, answers typed in a real course and a third party's name are
replaced by synthetic ones in the agent SkillSet's tests and one code comment. The published 3.95.0 gem and the
repository history keep them.

### Added — `bin/agent_policy_report.rb`

An operator-run script that reports, for each rule of the adopted policy, what the runs the chain records as ended
hold against it: stand-in answers by class and their corrections, review rounds and cap hits, stand-in calls and
grants, data checks, with counts, denominators and the operator's words. It moves no rule, evaluates no file
from a run directory, and writes only its report, under `storage/agent/policy_reports/` (and
`storage/agent/.gitignore` when absent; no report is written unless that file is a regular file holding exactly the line `*`). Every act it counts is recorded on the actor's reading of the
operator's words, and the report says so. A policy changes only by the operator's own copy, edit and typed
adoption.

## [3.95.0] - 2026-10-21

### Changed — the `agent` SkillSet is rebuilt (1.0): long runs in the host session, a stand-in instead of terminal approvals

The 0.x agent could not carry the operator's ordinary request (design → design review → implement →
implementation review): its act route wrote only `docs/drafts/draft_*`, could not reach multi-LLM review or
tests, and counted only terminal-attested answers (0 counted pairs). Design:
`log/agent_skillset_rebuild_design_v0.5.1_20261020.md` (five review rounds, frozen as the author's proposal)
and its delta `log/agent_skillset_rebuild_design_v0.6.3_20261020.md`.

- The host session (Claude Code) is the only body. The SkillSet supplies a plan from a Ruby-DSL template, a
  stand-in (isolated `claude -p --safe-mode --tools ""`, Opus 5.5) that answers decision points from the
  operator's own words and the instruction mode, a guard (host hooks: `PreToolUse` on every tool, fail-closed)
  that lets through only what the run created or its worktree and branch hold, a hash-chained journal, and a
  report check. Six tools: `agent_start`, `agent_status`, `agent_advance`, `agent_items`, `agent_finish`,
  `agent_stop`.
- Runs need an adopted policy (the operator's mandate, `config/policies/*.rb`), adopted by the operator's own
  typed words naming its digest; the adoption is recorded on the chain.
- Templates: `dev_cycle`, `impl_cycle`, `design_only`, `doc_cycle` (a document kept in git, revised in place,
  optional build check), `survey` (versioned survey files from local sources), `general`.
- A review closes only when no (a)/(b) P0 is open. Each review may take the policy's `review_rounds`
  (10), counted for that review alone; at the cap it waits for the operator, who grants more rounds or
  freezes it. Revisions follow L1 multi_llm_review_workflow § Revision
  Discipline: each round says which new P0s the actor's last addition drew, and the next step is to undo it.
  Design reviews stay at the design level; implementation-only findings are deferred to the implementation
  review and are operator items at once.
- Every run ends with a layered-deck report (`report_kit/`, the kit of L1 `layered_visual_pitch_deck`).
- `bin/agent_harvest.rb` harvests the operator's own answers from host transcripts (hook output, peer
  messages and pasted host output excluded).
- Removed: the in-server OODA loop, act-route table and terminal rulings, shadow judge, distillation,
  native body, `agent_execute`, `agent_step`, `agent_wait`, `operator_report`, the `agent-monitor` subagent.
- `agent` is no longer installed automatically in new instances (it needs a policy and projects hooks).
  An installed 0.x agent becomes 1.0 on upgrade. 1.0 needs `multi_llm_review` and `llm_client` >= 0.3.0 in
  the same instance; upgrade does not install a missing one (`kairos-chain skillset install multi_llm_review`).

### Added — `removed_files` in `skillset.json`; `system_upgrade` archives them

`upgrade_apply` copied changed files and never deleted one, so a SkillSet that dropped files left them to be
loaded. A template may now list `removed_files`; upgrade moves each from the installed copy to
`storage/skillset_removed/<name>/<time>/`, and a forced reinstall no longer restores a retired config file.

### Added — `llm_call` options `no_fallback` and `isolated`

`no_fallback` makes an authentication failure on the configured provider a failure instead of a silent switch
to `claude_code`. `isolated` (claude_code) runs `claude -p --safe-mode --tools ""` in an empty directory, so
no CLAUDE.md, skills, plugins, hooks, memory or MCP servers reach the call. An isolated call's payload carries
`isolation` (`safe_mode`, `tools`, `cwd`, as `claude -p` was spawned); llm_client is 0.3.0. The agent's
stand-in refuses any reply without that evidence (and refuses to call an llm_client too old to isolate), and the
agent SkillSet declares `llm_client >= 0.3.0`; upgrade both together.

### Added — `user_level_conflicts` in `skillset.json`; install and upgrade report them

A SkillSet may list files an earlier version left at user level that it cannot remove itself (e.g. a personal
skill that shadows the project's). `install`, `upgrade_apply`, `system_upgrade` and `kairos-chain skillset
install/upgrade` print the ones present as warnings, with a command that moves them to a timestamped backup.
agent 1.0 lists the 0.x personal skill `~/.claude/skills/agent/SKILL.md` and `~/.claude/agents/agent-monitor.md`.

### Changed — the shipped agent policy needs a new adoption

`masa_2026_10_20.rb` sets `review_rounds` to 10 rounds for each review (counted apart, no longer shared by a
run's reviews) and drops the lookup consent comment (runs never look things up on the web). Its digest
changed: adopt it with `adopt policy masa_2026_10_20 8846b67e`.

### Changed — L1 `multi_llm_review_workflow` 3.16.0 and `design_to_implementation_workflow` 1.3

A new entry-level clause, § Provisional delegation under a mandate: under a pinned, journaled operator policy a
named delegate — never the context whose work is judged — answers reserved judgments provisionally, and nothing
resolves, closes, freezes or demotes beyond the run until the operator confirms it in their own words. Pointers
from INV-U2, INV-U4, INV-U5, Step 0.25 and § Convergence Rules, and from the merge criteria of
`design_to_implementation_workflow`. An instance's own L1 copy is not rewritten by upgrade.

## [3.94.0] - 2026-10-20

### Added — L0 changes proposed for later approval, L0 restores on the record, L1 body history

- **L0 proposals.** `skills_evolve` keeps a pending L0 change as (base, result,
  content) without evaluating it; `command: "pending"` lists the proposals and
  `apply` takes a `proposal_id`. Applying writes exactly the stored bytes under
  an exclusive lock, only while the base is still the L0 in force and the
  content hashes to its result. A failed load, an interrupt or a killed thread
  never leaves an unrecorded L0 on disk.
- **L0 restore on the record.** `skills_rollback` restores a snapshot only if
  its hash appears in a transition recorded on the chain. Without
  `approved: true` it writes nothing and returns a pending proposal; with
  `proposal_id` the approval applies exactly the proposal that was shown.
- **L1 body history.** `knowledge_update` gains `history`, `restore` and
  `erase_body` (the last is irreversible and needs `approved: true`). Bodies
  are kept by content address from a recorded activation point, and restore and
  erasure decide from the chain whether their record landed.

### Changed — read before upgrading

- `VersionManager.rollback` is removed; nothing shipped calls it. Code that
  called it should use `skills_rollback` with a `proposal_id`.
- `chain_import` never overwrites an existing chain: it is refused when the
  target already holds chain data. Import into a new data directory instead.

## [3.93.0] - 2026-10-19

### Added — `proactive_tutorial`, an opt-in mode that suggests KairosChain's own workflow

Claude Code passes only the head of an MCP server's instructions to the model
(4,096 characters by default, 2,048 in older builds). Until a mode is projected
into CLAUDE.md, the `tutorial` mode's "Proactive Tool Usage" section (line 82 of
309) never reaches the model.

- New shipped mode `proactive_tutorial`. Its first section, which fits inside
  the 2,048-character cap after the first-run hint, has the model offer to save
  L2 contexts, promote L1 knowledge, tidy up (`dream_scan`, `skills_audit`),
  run multi-LLM review on hard-to-undo changes, point at installed skills, and
  draft a project mode once L1 shows a theme (or, in the first session, the
  project has docs). Writes happen only after the user says yes. Switch with
  `instructions_update(command: "set_mode", mode_name: "proactive_tutorial")`;
  the default stays `tutorial`. Existing instances receive the file on the next
  `system_upgrade`.
- `instructions_update set_mode` now warns when CLAUDE.md still imports a mode
  body projected for a different mode, and names the command that fixes it
  (`kairos-chain mode project`, or `kairos-chain mode remove` for `none`).

### Fixed — projected hooks run against the data directory they were projected from

A project whose `.mcp.json` starts kairos-chain with another project's data
directory (`--data-dir /…/KairosChain_2026/.kairos` in GenomicsChain_2025; 16
projects on the reporting machine point at that one directory) got the shared
directory's SkillSet hooks projected into its own `.claude/settings.json`. Each
hook resolved its script as `${KAIROS_DATA_DIR:-$CLAUDE_PROJECT_DIR/.kairos}/…`
with `KAIROS_DATA_DIR` unset, so it looked in the wrong project:
model_provenance failed with `LoadError` on every Stop, SubagentStop and model
switch (46 times across two sessions, 2026-10-06 and 10-18) and observed
nothing; project_manager's session-start report failed the same way. A harness
tells a hook where the project is, never where the data directory is.

- When the data directory is not `<project root>/.kairos`, PluginProjector now
  prefixes every projected hook command with the pair it projected from:
  `export KAIROS_DATA_DIR=<dir> KAIROS_PROJECT_ROOT=<root>;`, shell-escaped.
  The project root goes with it because `kairos-plugin-project` otherwise falls
  back to the data dir's parent — the other project — when the hook's working
  directory is not a plausible root. The two are always set together: the
  agent SkillSet hands children both as a pair, and half a pair cross-wires a
  re-projection. The default layout is projected exactly as before, and
  hand-written hooks are never touched.
- Plugin mode is left as declared: `hooks/hooks.json` is distributable, and a
  data directory on the projecting machine means nothing on the consumer's.
- `system_upgrade` and `kairos-chain upgrade` re-projected without `data_dir:`,
  so in a project sharing a data directory they wrote the hooks as if it were
  local and dropped the fix until the next server start; both now pass it.
- The Codex host's `--host` rewrite now applies only to what follows the pinned
  prefix, so a data-directory or project path containing `kairos-plugin-project`
  or `--host` is never rewritten.
- No SkillSet changes: model_provenance and project_manager keep their bare
  `ruby` commands, which run under whatever Ruby the project selects. A gem
  executable would not: under rbenv a project pinned to another Ruby (two of the
  16 above run 3.3.7 / 3.3.10) cannot find it.

To pick this up, install this gem under the Ruby each project's MCP server runs
on — for most projects the usual one; for a project whose `.ruby-version` or
`.mcp.json` command selects another Ruby, that Ruby too — then restart the
project's session so projection runs again.

### Added — llm_client 0.2.2: `llm_call` reports the model ID it asked for

The success payload gains `requested_model` (the per-call `model` override, else
the configured `model`) beside `model` (what the provider answered with). On
Bedrock the two differ — `eu.anthropic.claude-sonnet-5-5` is sent and
`claude-sonnet-5-5` comes back — and only the first names the inference profile,
and with it the region. gc_tier1_assess records it in a report's
`assessor_stack.llm.model_requested`. Additive; no field changed or removed.

## [3.92.0] - 2026-10-13

### Added — agent: judgment precedents the shadow judge reads, distilled from your answers

The shadow judge is a fresh model at every point, so it does not improve with
use. It can now also read an instance L1 entry, `agent_judgment_precedents`,
that generalizes your terminal answers and their reasons. The entry is drafted
by a separate model and reaches the judge only after you adopt it at the
terminal. **The judge's answer still changes nothing**; every row stays
`shadow`.

- **What the driver records**: when an answer at either point commits, the
  plans it covered are filed in the session (`point_facts.jsonl`), fixed at
  the moment you answered (an approve at an autonomous checkpoint never
  covers the cycles it starts): each step's tool name and effect where the
  act-route table classified it, counts elsewhere. A step the table does not classify is never named. The ruling
  carries the digest of the filed line.
- **Drafting**: after ten new answers you typed at the terminal with a reason,
  a separate process (`bin/agent_distill.rb`, `claude-opus-5-5` at `xhigh`
  through `llm_call`, sandboxed) drafts the entry again from all your attested
  answers, their terminal reasons, the filed facts and your edits to earlier
  drafts. It never reads the agent's text, the judge's verdicts or an earlier
  entry. Every statement names the answers it rests on, all at one point,
  and its count and that point's totals are computed by code. It runs only while the delegation table is in force, one
  at a time, off the answer path; a failure waits for ten more answers. The
  draft is recorded on the chain (`agent_distill_draft`).
- **Adoption**: edit the draft's `.edit.md` copy under
  `.kairos/storage/agent_distill/drafts/`, then
  `ruby .kairos/skillsets/agent/bin/agent_rule.rb adopt`. It checks the draft
  against its chain record, refuses while any session is mid-run (checked
  again after you confirm), shows your changes and the difference from the
  entry in force, asks for the nonce, and records one delegation ruling that
  pins exactly the bytes adopted; on any failure or interrupt the previous
  entry is put back. When the entry has left its pin (an interrupted
  adoption, a hand edit), adoption is also the way back. `agent_rule.rb
  distill` drafts now, whatever the count; `agent_rule.rb status` shows the
  count, the last run and waiting drafts.
- **Only adoption pins new precedents**: any other ruling of the delegation
  table refuses while the entry differs from its last pin.
- **Counting per version**: `agent_rule.rb shadow` reports agreement apart for
  each combination of the two tables, what the judge read and the judge's own
  prompt (now carried on every seal as `judge_prompt_sha256`). A new adoption
  or an instruction-mode edit starts a new count.
- The terminal's reason prompt now says that reasons may be distilled into
  this entry, which the agent can read.

**After upgrading, rule the delegation table again** where it was in force:
the shipped table now names `judgment_precedents`, so the judge stops (hash
mismatch) until you run
`ruby .kairos/skillsets/agent/bin/agent_rule.rb activate --table delegation`,
which pins the entry as absent. An instance with no delegation ruling is
unaffected and drafts nothing.

## [3.91.0] - 2026-10-07

### Added — agent: a shadow judge beside the operator (approval delegation, phase 1)

At the points the new delegation table covers, a fresh model answers the
operator's question beside the operator, and the two answers are compared
later. **In this phase the judge's answer changes nothing**: every point still
waits for you.

- **The delegation table** (`lib/agent/delegation_table.yml`) names two
  points: plan approval in a manual session (`plan_proposed`) and the
  scheduled checkpoint (`cycle_checkpoint`). Every row is `shadow`; the loader
  refuses a table with any other mode or with an `mlr` approver. Like the
  act-route table it is in force only by your terminal ruling, which also pins
  the instruction mode the judge reads; editing that mode takes the table out
  of force until you rule again:

      ruby .kairos/skillsets/agent/bin/agent_rule.rb activate --table delegation

  With no ruling, behaviour is as before.
- **Which points are judged**: only when the act route classifies every step of
  the plan, no step is marked for a person, nothing touches L0, and the goal is
  unchanged since the run started. Rows and precedents are chosen only by
  signals the driver observes from the plan's structure — never by the plan's
  summary wording or its own risk labels.
- **The judge** is a separate process (`bin/agent_shadow_judge.rb`) started
  once the session has stopped at the point; nothing waits for it. It asks
  `claude-opus-5-5` at effort `xhigh` through `llm_call` (`claude -p`,
  sandboxed, no fallback provider) with the plan, the driver's signals, the
  goal, your instruction mode and up to five of your earlier terminal answers
  at the same kind of stop. Anything but a clear answer from that model counts
  as "hand back to the operator".
- **Sealed, then shown**: the verdict goes on the chain as a salted commitment
  (`agent_shadow_seal`) and is shown only after your answer at that point has
  committed — in that `agent_step` response and in `agent_status` under
  `shadow`. Before then `agent_status` says only `judging`, `sealed` or
  `failed`. The verdict file sits in the session directory; reading it before
  you answer defeats the comparison.
- **Counting**: `agent_rule.rb shadow` counts agreement only for answers you
  typed at the terminal whose seal came first, approve and non-approve apart.
- Each judged point is one Opus call at `xhigh`.

### Changed — agent: a run with a failed act is not the scheduled checkpoint

An autonomous run now stops as `cycle_checkpoint` only when every act of the
run succeeded — including an act resumed after a risk pause. A run in which an
act failed without an act error (a step failed or was denied, the guard failed
it) stops as `act_failed`, as a failed manual-mode act already did.

### Fixed — agent: a torn read of the chain no longer empties the act-route table

The table loaders retry a read that overlaps a chain append, as the answer
reader already did.

## [3.90.0] - 2026-10-07

### Added — agent: every answer is a ruling on the chain, and an answer typed at a terminal binds

Until now the gate log kept which answer advanced a session, but not who gave
it, why, or what it was given to. **Every answer that advances an agent session
is now recorded on the chain as a ruling** (`agent_answer`) — through
`agent_step` (approve, revise, skip, stop, adjudicate) and `agent_stop` alike.

- **What a ruling holds**: the point it answered (state, cycle, and why the
  session was waiting), the plan's SHA-256 and the driver's own signals when a
  plan was the subject, the act-route table in force, the decision, and whether
  it was attested. A replayed retry writes none. A ruling that fails to record
  never blocks the answer; the response says so under `ruling`. Reasons
  (`rationale`, new optional argument) and revise feedback stay off the chain;
  the ruling carries their SHA-256.
- **Answer as yourself, at a terminal**:

      ruby .kairos/skillsets/agent/bin/agent_rule.rb answer SESSION_ID

  It shows why the session stopped and the whole plan (every argument, escaped,
  and the file it is kept in), asks for your answer, an optional reason and a
  nonce, and records the answer bound to that point and that plan. The answer
  then sent through `agent_step` there must be the same one, or it is refused
  (`answer_refused`); **a stop always goes through**. After a revise at the
  terminal, send `revise` without feedback and your text is used. Pass
  `--project-dir` when the MCP server runs in another directory than the
  project holding its data dir. An answer sent only through MCP is recorded as
  the caller's, unattested.
- **Every waiting session says why it stopped** (`stop` in every response and in
  `agent_status`). `cycle_checkpoint` means only the scheduled end-of-cycle
  stop (Gate 8, or a manual act that succeeded and left nothing over); failed
  acts, set-aside steps, guard halts, adjudications, risk pauses and the rest
  name themselves.
- **While the chain cannot be read, every answer but a stop is refused**,
  because whether you answered at the terminal cannot be checked. On chain
  stores other than the file ledger (sqlite, postgresql) the agent can only be
  stopped.

No action is needed after upgrading. Approval delegation (the shadow judge) is
not part of this release; do not run the agent unattended.

## [3.89.0] - 2026-10-07

### Security — agent: the act route runs from an allow-list

The 3.88.x act route refused tools by name, and every review round found
another tool, route or path nobody had named. **The act route now runs a step
only if the act-route table classifies its tool.** Every other step is set
aside — with the steps that depend on it — and handed to the operator as
`awaiting_operator` at the end of the cycle, in manual and autonomous mode.

**After upgrading, the act route runs nothing until you rule the table into
force, at a terminal:**

    ruby .kairos/skillsets/agent/bin/agent_rule.rb status
    ruby .kairos/skillsets/agent/bin/agent_rule.rb activate

`activate` shows the tools and asks you to type back a nonce; it refuses to run
without a terminal. The ruling goes on the chain. The table
(`agent/lib/agent/act_classification.yml`) is in force only while the latest
ruling names the SHA-256 of its exact bytes, so an upgrade that changes it, a
`withdraw`, or an edit empties the act route again until you rule. Every agent
response says under `classification` whether the table is in force.

- **Base table**: read-only tools, `context_save`, `operator_report`,
  sandboxed `llm_call`, and `safe_file_write` / `safe_file_edit` /
  `safe_file_copy`.
- **Work-tree writes are allowed by place**: a plain relative path under
  `docs/drafts/`, a file named `draft_*` ending `.md` or `.txt`, no hidden
  segment and no `workspace_root` argument — checked as written and as
  resolved. Any other write is set aside. With the guard on, every work-tree
  write is set aside.
- **No step may name a hidden (dot) path, a leading `~`, a control character,
  `keys/` or a private-key file** (`.pem`, `.key`, `.p12`, `.pfx`, `id_rsa`, …),
  reads included; `.git`, `.github`, `.vscode`, `.cursor`, `.gemini` and
  `.envrc` join the protected locations.
- **The file route (`agent_execute`) is no longer taken.** Its tools cannot be
  classified.
- **Risk**: the risk gate and the act read the same classified plan. A step's
  risk is the table's, raised (never lowered) by the plan's own label or
  `risk_default`; an unknown label counts as high.
- DECIDE is told which tools run and where writes may land.

Still open: secret files with visible names (e.g. `credentials.json`) are
readable by `safe_file_read`; a read-place allow-list needs per-instance table
extensions and comes later. Do not run the agent unattended until approval
delegation lands.

## [3.88.2] - 2026-10-06

### Security — agent: the act and its LLM bodies stay inside their gates

A design review of approval delegation found several ways for the agent to get
around the gates it runs inside: the tool blacklist, the risk budget and the
guard. Each was confirmed in code; none was observed in use. Four review rounds
followed. **The act route is still deny-based. Do not run the agent unattended
until an act-route allow-list lands** (next version, designed with approval
delegation).

**No LLM body launched for the agent carries tools in the project root.**
- **Agent phases.** ORIENT, DECIDE, REFLECT and the persona reviews launched
  `claude -p` in the project root. It read the project's instruction files and
  inherited its permission rules (on one instance, `Bash(*)`, `Write` and
  `Edit`). Every agent LLM call is now sandboxed.
- **llm_call steps in the act.** The driver forces `sandbox_mode` on them. A
  step whose provider carries tools (codex, cursor, codex_mcp), or any provider
  outside claude_code / anthropic / openai / bedrock, is refused before the
  act. This includes the instance's default provider when the step names
  none, and the default provider used by `write_section`.
- **`write_section`.** Its section writer now always calls the LLM sandboxed.
- **multi_llm_review cursor seat.** It ran `agent -p` (every tool, write and
  shell included) in the server's working directory. It now runs
  `agent -p --trust --mode plan` (read-only) in an empty directory made for
  each call. Cursor reviews therefore see only the artifact.

**An act does not touch what constrains the agent or its operator.**
- **Protected locations.** A step whose path arguments, at any depth and
  whatever the tool, reach a protected location is refused before ACT. The
  protected locations are:
  - the KairosChain stores (`.kairos`: config, sessions, L1, the instruction
    mode, the chain, the keys);
  - `.claude` and `.codex`;
  - `.mcp.json`, `CLAUDE.md` and `AGENTS.md`;
  - anything outside the project (`$HOME` and `/` never count as the
    project).
- **How paths are judged.** Paths are resolved against the step's own root
  arguments and against the tools' default roots, so a decoy root cannot move
  the check. `..` segments, unresolvable paths and dangling symlinks are
  refused. A symlink is judged by its target.
- **Recording.** The refusal is recorded on the chain (`agent_act_refused`,
  with the rule that fired) whether or not the guard is on.
- **Record-store writers** (`chain_record`, attestation and state commits) are
  now refused on the act route with the guard off as well. The record judges
  the act, so the act may not write it.
- **Configuration writers** (`llm_configure`, `mode_hooks_add` /
  `mode_hooks_project`, `plugin_project`), `hermes_*` and `multi_llm_review*`
  are refused on the act route. All of these are also hidden from DECIDE's
  tool catalog, and DECIDE's norms name the rule.
- **Instances whose `safety.yml` sets no `safe_root`.** The file tools resolve
  relative paths inside the stores there, so the act refuses them. The refusal
  says to set `safe_root`.

**Not covered yet.**
- `.git/hooks` and `.git/config`, `.cursor*`, `.gemini`,
  `.github/copilot-instructions.md`, `.envrc` and `.vscode/tasks.json` are not
  in the protected set.
- A path-less tool not named above is not stopped (the allow-list will).
- `agent_execute` remains unregistered.
- In an operator's own multi_llm_review runs, the codex seat can still read
  the repository.

## [3.88.1] - 2026-10-06

### Fixed — agent guard: the verdict reaches the record

Found in a guarded trial on 3.88.0. The guard judged correctly, but its
judgment never reached the record: the chain held only autoexec's "execution
complete" for an act the guard had failed, progress said `completed`, and the
FAIL survived only in a mutable session file.

- **The verdict is chain-recorded.** Right after judging, before any halt
  checkpoint and before any merge, the driver records `kind:
  agent_guard_verdict`: the verdict, the pinned spec hash, the failed checks,
  the planned route, and the act's error if it had one.
- **A verdict the chain does not take stops the loop.** Whatever the verdict,
  nothing merges and the cycle halts for the operator. The halt reason names
  the lost verdict and its reason, why the record failed, and whether the act
  already took effect (in-process) or stays quarantined (confined). Responses
  and the progress `guard_record` carry `verdict_recorded: false` and
  `lost_verdict`. On a backend whose chain cannot be appended to (sqlite and
  postgresql do not declare a ledger path), every guarded cycle now halts
  this way instead of running unrecorded.
- **Progress and responses follow the verdict.** A failed verdict is recorded
  and reported as `failed`, not `completed`; REFLECT is shown the verdict, and
  the next cycle's executor context says the cycle failed. Manual responses
  carry `guard` (verdict, failed checks) and `act_error`. The manual risk-resume
  path reports a guard halt as `guard_halt`, not `ok`. Autonomous responses
  carry the halt reason and, per cycle, `guard_verdict`, `guard_reason` and
  `verdict_recorded`; steps set aside for a person are still listed when a
  cycle halts. A result carrying only an error is no longer reported as
  `completed`.

Not fixed here: the confined route still cannot run. `agent_execute` is not
registered by the agent SkillSet, so a plan naming a file tool fails at ACT
(with the guard on, that FAIL is now recorded), and a file acceptance check
cannot PASS in this version. Wiring it is separate work.

Also ships `minimum_nomic`'s `bin/run_gm.rb` instance-local changes (a11d103),
so `system_upgrade` stops reverting them.

## [3.88.0] - 2026-09-30

### Added — `multi_llm_review` 0.11.1: an artifact named by path and sha256

`multi_llm_review` takes an optional `artifact_sha256`, and `artifact_content`
is no longer required. When `artifact_content` is empty, the tool reads
`artifact_path` inside its working directory and refuses unless the bytes hash
to the pin; a path outside the working directory, a file that is not a regular
file, a file that changes between the check and the read, and non-UTF-8 content
are refused, all before any seat is dispatched. When `artifact_content` is
carried together with a pin, the content must hash to the pin. Callers that pass
`artifact_content` without a pin are unaffected.

Why: the agent SkillSet's DECIDE phase writes tool arguments itself, within an
output budget, and `autoexec_run` passes them as written. On 2026-09-30 a
101,549-byte artifact reached the plan as a placeholder string, and approving
the plan would have sent the placeholder to every seat. With the pin, the plan
names the file and its hash, and the plan's own hash binds the content.

Claude Code keeps a connected server's tool schema until the session restarts,
so a client started before the upgrade still sees `artifact_content` as required.

### Changed — Opus 4.6 retired from the review roster; Sonnet 5.5 takes its seat

Operator decision, 2026-09-30: Opus 4.6 is retired from every role it held —
the Claude CLI review seat and the sub-author role for self-referential
passages — and Sonnet 5.5 at effort high takes both. The roster entry becomes
`claude-sonnet-5-5` / `claude_cli_sonnet5.5`; the roster is still four seats.

This is the operator's decision, not a like-for-like succession. Opus 4.6 held
both roles for a documented bias profile (ambiguity-preserving,
self-reference-friendly); Sonnet 5.5 is uncalibrated, with two review rounds on
2026-09-30 and nothing else, so no bias rationale is written for it.

- L1 `multi_llm_review_workflow` 3.15.0 → 3.15.1 and
  `multi_llm_reviewer_evaluation` 1.6 → 1.7: text a reader follows as current
  procedure now names Sonnet 5.5. Measurements, seat profiles, dated
  diagnoses and changelog entries that name Opus 4.6 stay as written, because
  they are facts about that model. The dev-repo copies of these two entries and
  of `design_to_implementation_workflow` had drifted behind the shipped ones
  (1.5 and 1.1 against 1.6 and 1.2) and are synced.
- The agent SkillSet's plugin `SKILL.md` names Sonnet 5.5 as the sub-author.

Upgrading: `kairos-chain upgrade` never overwrites an instance's
`config/multi_llm_review.yml`, so an instance keeps Opus 4.6 until its own
roster entry is edited. The config's comment on the entry says how.

## [3.87.1] - 2026-09-24

### Changed — shipped subagents name their model and effort in full

The four subagents shipped as plugin artifacts — `bookkeeper` (account_manager),
`secretary` (project_manager), `monitor` (agent) and `reviewer`
(skillset_exchange) — now pin `model: claude-opus-5-5` and `effort: high`.
Before, two had no `model` line (they ran on the main conversation's model) and
two said `sonnet`, and none set `effort`, so they ran at the session's effort.

Why: an alias floats and differs by provider — per the Claude Code model-config
docs, `sonnet` is Sonnet 5 on the Anthropic API but Sonnet 4.5 on Bedrock, Vertex
and Foundry — and an instance that pinned full IDs locally was reverted to the
aliases by `kairos-chain upgrade` (same-version content overwrite, 2026-09-24).
With the template and the instance identical, the upgrade has nothing to revert.
The cost is a manual edit when a newer model ships; Claude Code warns when a
requested model has a scheduled retirement date or has been remapped.

On Bedrock, Vertex or Foundry, model IDs are provider-specific: map this ID
to your provider's ID with the `modelOverrides` setting. To run these agents on
another model or effort, edit the instance copy under
`.kairos/skillsets/<name>/plugin/agents/` and re-project; `upgrade` overwrites that
copy, so the edit has to be repeated after each upgrade.

## [3.87.0] - 2026-09-24

### Added — `model_provenance` SkillSet: which model actually answered

Claude Code re-runs a request on another model when a safety classifier flags it
(from Opus 5.5 and the Fable models: biology → Opus 5, cyber → Opus 4.8) and the
session then stays on that model. The operator is told once in the main session and
not at all for subagents, and the model that took over reads the same system prompt
naming the model it replaced, so its account of itself cannot be trusted. Observed
on 2026-09-24: an audit subagent answered 90 of 102 records on `claude-opus-5`, with
nothing in its output saying so.

`model_provenance` is hooks only (no MCP tools, no core change). It derives the
answering model from what the harness recorded — per-response `message.model` and
the transcript's `fallback` marker — never from what a model says:

- **PostModelSwitch** records every model change; on `source: "auto"` it tells the
  model which model it now is.
- **SubagentStop** records the subagent's latest run. A run starts only at a message
  from the coordinator or a peer; Skill bodies (`turnCompanion` records) and the
  agent's own task notifications are not resumes.
- **Stop** reads every finished response not yet reported — main transcript and every
  subagent transcript, recursively — and shows one `[model_provenance] …` line per
  affected transcript, including transcripts it could not read and subagents still
  running. All observer state commits in one rename after the report is composed.

The transcript reader lives in `hooks/`; `lib/` exposes only the append-only
observation store. The projected command guards itself when neither
`KAIROS_DATA_DIR` nor `CLAUDE_PROJECT_DIR` is set (silent under Codex, a visible
non-blocking error elsewhere). Install: `kairos-chain skillset install
<gem>/templates/skillsets/model_provenance`, then re-project. Design:
`docs/model_provenance/`.

### Changed — `multi_llm_review` 0.11.0: persona seats can record the observed model

`orchestrator_reviews[]` entries take an optional `agent_id` (the id the Agent tool
returned for that persona's subagent). When any persona carries one, collect
resolves it through `model_provenance`'s store and the seat records
`model_source`, `model_observed`, `model_divergence` and `binding:
caller_declared`, with each persona's observation in its `persona_rows` entry. A
persona is divergent when any observed response came from a model other than the
declared persona model; the seat is observed only when every persona's observation
is complete. Without any `agent_id` the record is exactly as before.

### Changed — review roster: Opus 5 → Opus 5.5, Fable 5 → Fable 5.1

The rotating frontier slot is `claude-opus-5-5` (label `claude_cli_opus5.5`) and
the reserve slot `claude-fable-5-1`. Opus 5.5 is the one model that runs at medium
when effort is omitted, so the explicit `high` in `effort_map` is what keeps it at
high. L1 `multi_llm_review_workflow` 3.14.0 → 3.15.0: prescriptive text only;
measurements and history that name Opus 5 or Fable 5 stay as written.

## [3.86.0] - 2026-09-21

### Changed — multi-LLM review: a per-round check for which review you are in

Templates only: L1 `multi_llm_review_workflow` 3.13.0 → 3.14.0. No library code,
no config.

**The rule.** § Step -1 gains rule 7: classify each round's findings by CATEGORY,
not only by the (a)/(b)/(c) severity that rule 1 and § Convergence Rules already
require. Structural gaps ("this cannot work") and fix correctness ("the fix is
wrong") are design-review categories; missing wiring ("this does not work") is an
implementation-review category. When a design loop's findings have moved to the
implementation category, the design review is over — freeze, hand the rest to the
implementation queue, and do not dispatch another round.

**Why it is new.** The content is not new; the *step* is. `multi_llm_reviewer_
evaluation` § Bug Category Differentiation Across Rounds and this document's
§ Convergence Curve have both described the progression for months, as
observations. Nothing told an orchestrator to perform the check each round, so a
loop could run eight rounds without anyone asking which review it was in.

**The loop that paid for it.** GenomicsChain service (2.5) provenance anchoring,
2026-09-20/21, 8 rounds, orchestrator Opus 5. Rounds 1–4 exhausted the
design-category findings — the record contract, the verifier's readability, the
proof TTL, the packaging. Rounds 5–8 then spent four rounds on a single
implementation-category class (a malformed bundle outgrading an honest one, in
the adapter's reading of broken input) and produced +102 lines of design against
+271 of code and +397 of tests, while the reviewed artifact grew 56 KB → 180 KB.

Two things about that are worth keeping. First, the orchestrator's (a)/(b)/(c)
trend table looked healthy the whole time — blocking rows 15 → 12 → 8 → 7 → 7 →
9 → 10 → 6, density 26.7 → 3.3 per 100 KB — because the findings *were*
narrowing. Severity and category are different axes, and only one of them was
being read. Second, the surface grew because rule 2 was being broken: the code
sat under an `APPENDIX (advisory only — findings against these never block)`
header, the seats honoured it (round 8's codex labelled two of its three findings
"Advisory under the appendix rule") and the orchestrator treated them as blocking
anyway. Rule 2 exists to collapse the claim surface; a surface that grows every
round is the tell that it is not being kept.

The loop ended on the operator's observation, not on any recorded signal: *the
adapter is an implementation problem, and a design review that runs tests has
stopped being a design review.*

**Also recorded in § Experimental Data**, because the same loop dropped them: the
≤5 fixes-per-round cap (rule 3) ran at 7/6/6/6, the pre-flight falsifier (rule 4)
was skipped for three consecutive rounds, the per-round
`reviewer_evaluation_observation_<reviewer>_<date>` records (§ L2 Save Points)
were never written, and no seat was asked for a closure verdict on its own
prior-round P0s (§ Convergence Rules). A loop that drops five of this document's
rules at once is not a loop that ran out of rules to follow.

Records (GenomicsChain_SkillSets): L2 `decision_design_frozen_prov_anchoring_20260921`,
`reviewer_evaluation_observation_prov_anchoring_loop_20260921`, and the round
records `review_r5_…` through `review_r8_prov_anchoring_v0_1_9_20260921`.

## [3.85.0] - 2026-09-06

### Changed — multi-LLM review: high effort by default, gpt-6-astra seats, gpt-5.5 retires

Templates only: `multi_llm_review/config/multi_llm_review.yml`, L1
`multi_llm_review_workflow` 3.12.0 → 3.13.0. No library code.

**Effort.** Every seat that has an effort control now runs at `high`, at every
complexity level, so `effort_map` is a constant rather than a function of complexity.
Claude CLI takes `--effort high`, codex takes `-c model_reasoning_effort=high`, Cursor
takes nothing — `cursor_adapter` builds no effort flag, so a value set for a cursor
entry would be recorded and never sent. Both the roster defaults and `effort_map` are
set, because `effort_map` overrides the roster per dispatch and an entry left at
`medium` would be silently raised. `high` rather than `xhigh`/`max` because it is the
ceiling the two providers share (Claude CLI accepts low/medium/high/xhigh/max, codex
accepts minimal/low/medium/high), and a roster split across incomparable settings is
worth less than a lower common one.

This supersedes the 2026-04-29 default-effort policy. That policy rested on one
low-vs-high measurement — 8.35 vs 8.16 — taken on the Opus 4.6 / 4.7 generation, on
none of the models now in the roster. It was not re-measured, so the supersession is a
judgement and a later measurement could reverse it. Cost is measured and rises:
gpt-6-astra spent 8,274 tokens at high against 3,150 at its default on one identical
one-line prompt.

**Roster.** `codex_gpt6-astra` replaces `codex_gpt5.6-sol`, verified before the swap
through the flags `codex_adapter` actually builds. `codex_gpt5.5` retires in the same
edit and is not replaced: it had been commented out of the instance roster since
2026-07-30 "for round R10 only" and never restored, so the calibrated
cross-generation anchor role had already lapsed for five weeks. Codex now holds one
slot and it is uncalibrated. Roster 5 → 4, so `convergence_rule` moves 3/5 → 3/4 and
`convergence_rule_after_exclusion` 3/4 → 2/3, both on the same ceil(N × 0.6) basis and
both reference figures rather than gates. Three calibration warnings are recorded in
the L1: the 138-run seat profile is gpt-5.6-sol's and does not transfer; that corpus
was gathered at medium effort; and it was gathered on a 5-seat roster.

### Fixed — three documents called the APPROVE ratio the closing condition

A round closes on the exhaustion of (a)+(b) findings, declared by the operator, with
new (a)+(b) P0 = 0 as the machine-side signal. The tooling has said so since v0.7
INV-R2 named the field `reference_verdict` and v0.10.1 renamed `convergence` to
`vote_tally`. Three documents had not caught up, and they are the ones actually read.

L1 `multi_llm_reviewer_evaluation` 1.5 → 1.6. § Convergence Rule (Updated) stated
`3/4 APPROVE = proceed to next step` and `4/4 APPROVE = merge-ready` with no note that
the ratio is a reference value — while L1 `multi_llm_review_workflow` names this very
section as the normative detail it defers to. The document saying "the ratio is not
the primary close" pointed at a document saying it was. The closing condition is now
stated first, the one blocking rule (any (a)/(b) REJECT) is separated from the
reference figures, and the two facts that make the ratio unusable as a criterion sit
in the section: Codex went 24 of 24 reviews without APPROVE on one design loop, and
both 2026-08 threads closed by (a)+(b) exhaustion without reaching their ratio.

L1 `design_to_implementation_workflow` 1.1 → 1.2. `merge gate: 3/3 APPROVE =
merge-ready` and `Merge criteria: 3/3 APPROVE with 0 FAIL` replaced by the closing
condition; the anti-pattern list gains reading an APPROVE count as the closing
condition, naming this document as having carried it. The reviewer lineup written here
("3 reviewers: Opus 4.6 + Codex GPT-5.4 + Composer-2") is deleted rather than
corrected — it had been wrong since 2026-04-19, and a roster copied into a second
document goes stale silently.

`agent` SkillSet: the bundle handed to reviewers opened "aggregate per the convergence
rule below" followed by the bare ratio. The heading no longer calls it a convergence
rule, a Closing condition section states what actually closes a round, and the ratio
is labelled "Reference ratio (recorded, never sufficient on its own)".

Surviving uses of "merge gate" name the stage and its reviewer lineup, not a ratio,
and stay.

**Not reviewed by multi-LLM review**, at the operator's explicit instruction — the
change is a seat swap plus wording, and a round would have cost hours. Verification is
this agent's own and is not an independent judgement: YAML load of both configs, the
three CLI invocations run for real (gpt-6-astra and both Claude models answered at
high, with the model echoed back), `ruby -c` on `agent_step.rb`, multi_llm_review 556
runs / 1,809 assertions and agent 21 checks, all passing. No test asserts the reviewer
prompt wording, so that one line is unguarded.

## [3.84.0] - 2026-09-03

### Fixed — agent: second field-defect bundle (D5-b, D6, exit-record housekeeping), real-process worker tests

`agent` SkillSet templates only; the at-most-once advance gate (`lib/agent/advance_gate.rb`) is
byte-identical to 3.83.0 and the normal path writes the same records with the same content.

**D5-b — the review-verdict parser lost to nested objects and braces inside strings.** The old
candidate scan walked back to the nearest `{` before `"overall_verdict"` and counted braces with no
notion of strings, so `{"summary": {"a": 1}, "overall_verdict": …}` yielded the sibling `{"a": 1}`
and a `}` inside a string value corrupted the depth count. Candidates now come from one string-aware
forward pass over the reply; for each key occurrence they are emitted by enclosing depth ascending
(so a panel's top-level verdict beats a per-persona one), with a size tie-break within a depth; an
occurrence no span encloses (an odd quote on the same line) gets a line-anchored string-aware scan,
and the old nearest-brace walk-back only as the candidate of last resort. Fence and crude fallbacks
are unchanged.

**D6 — a TERM/INT/HUP during the gated call left no record.** The shutdown flag was read once before
the call; a signal landing during a minutes-long call was swallowed and, under the usual TERM-then-KILL
sequence, the worker vanished as `no_record`. A recorder thread now writes an interim `trapped_signal`
record (`phase: during_gated_call`) the moment a signal lands while the call is active; the final
`normal` / `uncaught` / watchdog record supersedes it and carries `signals_during_call`. The call is
still left to finish (aborting it would turn a sound advance into a crash-path recovery); no result
file is written on any signal path. The flag is re-checked after tool-registry bootstrap, so a signal
in that window exits 130 with a `before_gated_call` record; the recorder is stopped before every
final write so it cannot overwrite a final record; and the exit record (and its atomic-write temp
file) no longer counts as session activity — before this fix a TERM to a hung worker pushed the
stall bound out by a full stall window (measured +4.0 s → +7.1 s with stall=3).

**Housekeeping.** A fresh delegation handle removes the previous worker's `worker_exit.json`
(readers already filtered by token; the file lingered). New env knob
`KAIROS_WORKER_WATCHDOG_TICK_SECONDS` (default 30, floor 1) sets how often the watchdog re-evaluates
its two bounds — the default is unchanged; the knob exists so real-process tests can drive both
bounds in seconds.

**Not changed, by evidence.** D3 (read-side queries blocked during a delegated run) is MCP stdio
serialisation in the server's request loop, not the SkillSet; mitigation today is a short
`max_wait_seconds` on `agent_wait`. D7 (a GVL-holding call starving the watchdog) did not reproduce:
every blocking primitive on the worker's path releases the GVL (probe table in the implementation log).

**Tests.** New `test_agent_worker_process.rb` starts the shipped worker script as a real child
process and drives 7 of its 8 exit classes (normal, uncaught, superseded, signal before the call,
bootstrap failure, stall bound, hard cap) plus the D6 interim record, a TERM to a hung worker, a TERM
inside registry bootstrap, and signals carried on a watchdog record. Agent suite 96 runs / 209
assertions → 131 / 345; every fix has a test shown red on the pre-fix code (one exception recorded:
the recorder-serialisation window is sub-millisecond and has no deterministic test). Reviewed in two
implementation rounds (7 seats each); records in the instance's L2 store.

## [3.83.0] - 2026-09-01

### Added — readable_gate measures sentence length

`kairos_hook_projector` 0.6.0 → 0.7.0. The gate now reports three sentence
metrics on every turn (`sentences`, `sentence_p90`, `sentence_max`) and honours
two new thresholds, both off unless a mode names them:
`max_sentence_chars_p90` and `sentence_min_count`.

Why it was missing: the readable-output norm this gate exists to enforce names
long sentences as its first observed failure form, and says "split overlong
sentences" outright. Nothing in `measure()` was sentence-aware. The one symptom
the norm names by hand was the one nothing measured, while the line cap — which
the same norm calls a soft target rather than a gate — was enforced as a hard
block.

The cap is on the 90th percentile, not the mean and not the maximum: a mean
hides the tail that does the damage, and a maximum fails a good answer for its
one long sentence. Nearest-rank, so the number reported is the length of a
sentence actually in the message. The length announcement does not clear it,
for the diagram floor's reason — announcing that a message is long says nothing
about whether its sentences are.

`sentence_min_count` is not a convenience. Nearest-rank puts the 90th
percentile at the last element for every count under ten, so below that floor
the cap would be a maximum cap under another name.

What counts as a sentence, each rule with a killed mutation behind it:

- Sentences never span a line. A bullet with no terminating punctuation is one
  sentence the length of its line, which is what it costs to read rather than
  an artefact of the author's punctuation.
- Headings, table rows, horizontal rules and blockquotes are not sentences. A
  seven-column table row measured as one reads as a single 200-character
  sentence and takes over every percentile in the message; and a quotation
  cannot be shortened without cutting quoted facts, which a mode's own rewrite
  instruction is likely to forbid — leaving "stop quoting sources" as the only
  compliance.
- A list marker is stripped rather than skipped. The text after it is prose the
  reader reads, and skipping list items would exempt most bullet-written output.
- A URL collapses to one character: it is clicked, not read.
- An ASCII full stop splits only before whitespace. Without that condition
  `readable_gate.rb`, `v0.4.6` and `3.82.0` shatter into fragments and the
  measured tail collapses towards zero — a metric reporting every message as
  readable.

Declared and not closed: prose moved inside a fenced block is not measured.
That is the hole the line count has always had, and closing it for one metric
only would leave the two disagreeing about what the message contains.

The core ships no number. `--report` gained `sent`, `sent_p90` and `sent_max`
columns and is where a mode's cap comes from; `mode_hooks/_EXAMPLE.json`
documents both keys and deliberately omits values, since the right one depends
on what the author writes and in which script.

- Cost: 0.9 ms of a 3.2 ms full measurement on a 25,719-character message,
  against the hook's 9.5 s budget.
- Tests: 168 runs, 997 assertions, 0 failures (was 152 runs; 16 new fixtures).
  Mutation sweep filtered to the new family — 19/19 killed, 0 survived, 0
  anchor-not-found, source restored byte-identical, 11-file baseline green at
  325 runs.
- One existing mutation anchor (M39) was retargeted: the sentence columns were
  inserted into the argument list it points at, and a stale anchor reports
  ANCHOR NOT FOUND rather than a survivor.

## [3.82.0] - 2026-08-31

### Added — L1 knowledge: html_slide_deck_authoring

New gem-bundled L1 knowledge entry `html_slide_deck_authoring` (v1.0), written
by the operator from the 2026-08 build of a bilingual lab-meeting deck: 24 main
slides plus a 58-slide appendix, ja/en generated from one source, click-driven
builds, a searchable index, and a handout PDF.

Contents: the five-module split (`kit` / `txt_*` / `viz_*` / `make_*` /
`check_*`) and why kit and viz must not merge — they constrain different units
(viewport height vs SVG user units); the one-slide budget; the rule that every
number on a slide is read from the same context the report reads, never written
into prose, with the sibling deck that still said "sweep in progress" after the
sweep finished as the counter-example; the three ways a number was actually
misread on the day (missing denominator, two axes in one sentence, a range
whose span was not named); inline SVG rather than rasterised PNG (CJK fonts,
scaling, tooltips); the animation safety direction — draw the finished state
and animate backwards from it, so print, `prefers-reduced-motion`, CSS-off and
JS-off all render something true; two checkers with different jurisdictions
(inside the SVG vs the slide's vertical budget); the handout-PDF variant and
the values a JS-free build leaves blank; and a searchable index whose filter
must listen on the `input` event, since CJK IME text never reaches `keydown`.

- Shipped to both `knowledge/` and `templates/knowledge/`, byte-identical, so
  the next `system_upgrade` on the authoring instance reports UNCHANGED rather
  than `user_modified` — a divergent instance copy wins silently over every
  later template update.
- Two neighbouring entries (`frontend_design`, `html_to_pdf_conversion`) are
  instance-local and do not ship, so the `[[...]]` links to them dangle on a
  fresh install. Same convention as `loop_engineering_patterns`.
- Not multi-LLM reviewed. This is a record of what was measured while building,
  not a design under review. It ships as written apart from a `version` field,
  a folded-scalar fix (`>` to `>-`) so the description does not carry a
  trailing newline into the `knowledge_list` table, and one paragraph stating
  the boundary against the two neighbours.

## [3.81.0] - 2026-08-27

### Changed

- **`project_manager` ships its L2 comparison in Ruby, 0.7.0 -> 0.8.0.** The
  three hook-side scripts move from Python to Ruby (`pm_l2_report.rb`,
  `l2_scan.rb`, and the ported test), and the SessionStart hook it contributes
  now invokes `ruby` rather than `python3`. python3 was never guaranteed on a
  host the gem ships to; the interpreter the rest of the SkillSet already runs
  on is. The port itself was committed before this release (`1ec9bd5`) and is
  unchanged here — 505 execution comparisons over 101 input classes with zero
  undeclared differences, 100 unit runs / 485 assertions green, 6/6 mutations
  killed.

  The version move is the load-bearing part of this release. Without it
  `skillset upgrade` compares versions, finds them equal, reports UNCHANGED and
  copies nothing, so an instance would take the new gem and keep the Python
  scripts while the projected hook still names them.

- **`project_manager/plugin/hooks.json`: the bare `ruby` is now a ruling, not
  an open question.** The comment block previously said the resolution was
  undecided and named two candidates — the projector embedding an absolute
  interpreter path, or this file checking `RUBY_VERSION`. Neither ships
  (operator ruling, 2026-08-27). The comment now records why each was declined:
  an embedded path has to be written by the projector, which turns an
  interpreter choice into a core change and pins every host to one machine's
  layout; a version check in this file trades the loud failure for a quiet one;
  and `rbenv exec` fails outright wherever rbenv is absent — a Docker ruby
  image, a homebrew install, asdf — which is strictly worse than the bare form,
  since those hosts run the bare form fine.

  Resolution therefore stays with the host's PATH, and the residual risk is
  stated rather than hidden: `/usr/bin/ruby` 2.6.10 fails this script at parse
  time with a 43-line syntax error and writes no page (measured). That failure
  is visible at session start rather than silent, and the visibility is what
  makes the bare form acceptable rather than merely convenient. The command
  string is unchanged by this release; only the comment moved.

## [3.80.0] - 2026-08-27

### Changed

- **`readable_gate`: the measurement bound is the hook's own remaining time,
  not a mode's declaration.** `measure_timeout_seconds` is retired, and its
  whole observable surface goes with it — the clamp, the type-error clause,
  and the silent death where `0` or a negative passed the Integer check,
  reached `Regexp.timeout=` and killed the gate with exit 0, empty stdout and
  no log file. A mode file must not be able to silence the gate by arithmetic
  (operator ruling, 2026-08-27). A config still declaring the key flows
  through `checked()` as an unknown key and is read by nobody.

  Time protection is now `bounded_match`, the one seam every mode-supplied
  match passes through: remaining computed from an absolute deadline fixed at
  `main`'s first statement, a floor at one millisecond (`Regexp.timeout=`
  silently stores nil for positive values under 1e-9), the grant set to the
  remaining time, and the grant revoked as the match ends — no match runs
  under an authorisation granted to another. Announce, specimen, shorthand and
  both gloss operands route through it; `each_match` starts every match inside
  the seam, so no ordering exists in which a match begins before the clock is
  read. The recheck's poll is charged as time actually spent, which retires
  the old static arithmetic that billed a first read for the four seconds only
  a recheck uses. `HOOK_TIMEOUT_MARGIN` drops from 1.0 to 0.5 (start-up
  measured at a 0.033s median), recovering half the band the old margin
  discarded.

  **Three declared output differences** against the pre-bound gate: a config
  declaring the key loses its problem clause and the gate runs when no other
  problem remains; the measurement-exceeded banner quotes elapsed time against
  the live budget instead of a mode-declared value; and the budget itself
  grows from a flat 5s to the deadline's remainder (≈9.4s on a first read,
  ≈5.4s on a recheck), so a measurement finishing between 5s and the budget
  now yields a verdict where it used to yield NOT RUN. Probed at 10, 12 and 14
  configurations by three independent contexts: no undeclared difference.

  Design frozen at v0.7 after six review rounds; implementation conformance
  round 1 REVISE, round 2 APPROVE 3/3 with zero DOES NOT HOLD. Suite 152 runs
  / 948 assertions green; the mutation harness gains 19 rows paired one-to-one
  with the design's table (anchors verified 72/72), plus a label filter and
  early exit so a narrowed sweep is possible and says so in its summary.

### Fixed

- **`readable_gate`: the carry-over note's truncation fallback refuses to
  follow a symlink.** When a stale note cannot be deleted the gate empties it
  in place, and that write followed whatever the note's name pointed at: with
  a symlink planted at the note key and the notes directory made unwritable so
  the unlink is refused, the emptying truncated a file outside the notes
  directory. The open now carries `File::NOFOLLOW`, so a final-component
  symlink fails with `ELOOP` and lands in the existing refusal arm — the
  leaning is to refuse, never to write through a name to somewhere the path
  did not say. The leftover link stays unspent and every later recheck refuses
  it. A hard link and an intermediate-component symlink still reach through;
  both need the same outside hand and are declared rather than closed.

- `kairos_hook_projector` SkillSet version 0.5.0 → 0.6.0, so instances
  actually receive the two changes above on `skillset upgrade`.

## [3.79.0] - 2026-08-26

### Fixed

- **Field defect D4 — the delegated worker's watchdog killed healthy slow
  cycles at minute 25, and killed them silently.** 3.77.0's first night of
  field use ran the agent SkillSet on real goals; twice, a worker died with
  nothing written, and the second death gave the mechanism away: spawn 20:31,
  last heartbeat 20:56 — spawn plus exactly `WORKER_SELF_TIMEOUT_SECONDS`
  (1500). The watchdog's design assumption was that only a HUNG gated call
  reaches the bound; a healthy cycle with several LLM subprocess calls
  routinely runs past 25 minutes. The bound is now two-fold: a stall bound
  (default 45 min) measured against real session-dir activity — heartbeats
  and lock files excluded, because the heartbeat thread outlives a hung main
  thread and would blind the detector — and an absolute hard cap (default
  3 h). Both are env-overridable (`KAIROS_WORKER_STALL_SECONDS`,
  `KAIROS_WORKER_TIMEOUT_SECONDS`), and both write a `worker_exit.json`
  record before `exit!(124)`. Every other exit the worker can see coming —
  superseded, trapped signal, setsid failure, bootstrap failure, uncaught
  error, normal completion — now leaves the same one-line record, and a
  `crashed` report from `agent_wait` / `agent_status` carries the record (or
  says explicitly that the process vanished without one, which is what a
  SIGKILL still looks like). The record is deliberately NOT a result file:
  the collector's crash path stays the crash path, so a committed advance is
  still recovered from the gate log and never masked.

- **Field defect D5 — a reviewer reply that defeats parsing lost both the
  cycle and the evidence.** The high-complexity plan review extracts JSON
  from the reviewer's reply; a long reply can contain several JSON blocks
  (echoed plan fragments in code fences, code in findings), and taking the
  first parseable one produced a hash with no `overall_verdict` — REVISE by
  fallback, twice, then `review_max_retries` with zero cycles run, while the
  5,819-character reply itself was discarded (snapshots keep metadata only).
  The parser now scans all candidate blocks — whole reply, every fenced
  block, every balanced object around an `"overall_verdict"` occurrence —
  and prefers the one carrying a String verdict; and when parsing still
  falls back, the raw reply is persisted beside the session records
  (`review_raw_<ts>.txt`, 64 KiB cap) with the path named in the review's
  findings.

### Added

- **Norm (g)** in the agent's standing norms, from field defect D2: what
  `operator_report` receives must already be the finished text. The executor
  feeds no step's output into another step's arguments, so a body written as
  an assembly instruction is delivered verbatim as the report — cycle 1 of
  the first field run did exactly that, and cycle 2 corrected it on its own.
  The norm makes the correction standing.

- `test_agent_worker_exit_and_review_parse.rb` — 19 tests, 42 assertions:
  exit-record round-trip and token matching, stall-clock exclusion of
  heartbeats and locks, env-overridable bounds, decoy-JSON regression for
  the review parser, raw-reply persistence, norm (g) presence.

Field context: defects D1 (worker bootstrap vs host-profile add-on guards,
fixed and proven in 3.77.0's field night) through D5 are ledgered in L2
`agent_3_77_0_field_defects` with the two field runs that surfaced them.
D3 (read-only status calls queue behind a blocking wait on the stdio
transport) remains open and recorded.

## [3.78.0] - 2026-08-26

### Fixed

- **`readable_gate` — a failed note write no longer leaves an earlier turn's
  note in place.** The carry-over note (shipped in 3.77.0) records which
  record the gate blocked, so the recheck measures only what came after it. A
  leftover note from an interrupted turn — 28 of 240 blocks draw no recheck —
  survived the next block's failed note write, checked out as valid, and the
  recheck judged the message that block had just made. A record with no uuid
  was input enough. Every write failure now spends the leftover: deleted, or —
  when deletion is refused — truncated in place, since deletion needs
  directory-write while truncation needs only file-write, and an emptied note
  fails the parse on every later read whatever the directory permits by then.
  Only a leftover refusing both deletion and truncation survives, and the
  design declares that state rather than claiming it closed. Found by
  conformance review rounds 2-4: six reading contexts per round answering a
  fixed claim list (21 → 4 → 2 → 1 claims), each finding reproduced end-to-end
  before its fix, and round 4 closing with zero claims disputed. 133 tests /
  815 assertions; 54 mutations killed 54/54; first-read stdout byte-identical
  to the 3.74.0 baseline across up to 2,520 inputs measured by four
  independent contexts.

## [3.77.0] - 2026-08-26

### Added

- **`operator_report` — the agent SkillSet's first tool for handing a
  deliverable to a human.** Three runs produced documents no one could receive;
  the loop concluded "there is no way to deliver this" and it was right. The
  tool writes the report body to a file under `.kairos/log/agent_reports/` and
  returns only the path, because the executor truncates tool output at 500
  characters. It is registered `low` in the risk table — an unlisted tool would
  be marked by norm (d) and the report itself would wait for human
  confirmation. Two norms ship with it: (e) an irreversible step is marked and
  deferred, not a reason to halt the plan; (f) a delivery tool exists — do not
  conclude there is no way to hand the result over.

- **`test_agent_human_mark_gate.rb`** — 39 tests, 87 assertions, covering the
  deferred-mark path, halt-kind classification, and the cumulative cycle
  ledger.

### Changed

- **Seven fixes surfaced by running the loop, not by reviewing it.** The goal
  text never reached the DECIDE prompt — the loop was judging without its goal;
  it is now included, truncated at 6,000 characters with the cut declared in
  the text. Halt kinds were hardcoded to one kind, so tool errors were recorded
  as "waiting for human"; the kind now reads from each step's own status, and
  the seven-site refactor a prior design round estimated for this turned out
  unnecessary. A plan halted at its first human-marked step; `human_mark_mode:
  'defer'` sets marked steps and their dependents aside, runs the rest, and
  returns the deferred list at the cycle's end (the default remains `halt`).
  The completed-cycle count was per call; the ledger now accumulates across the
  run. Norm (d) pulled read-only tools into confirmation waits; it now names
  writing, recording, sending, and deleting tools only, and its counter is
  renamed `unlisted_writing_tool_unmarked` with the old name's counts folded
  in. Report titles doubled when the body already opened with a heading; they
  no longer do.

### Removed

- **The 300-second wall clock and `max_cycles`.** The clock was shorter than
  one measured cycle (823 seconds for a 13-step cycle); both caps are gone.
  What still stops a run: the call budget (`max_total_llm_calls`, default 60 —
  about 15 cycles at the measured 4 calls per cycle), two consecutive errors,
  loop detection, self-declared completion at confidence ≥ 0.9, and the
  `checkpoint_every` return, where continuing is decided by whether the
  operator calls the next `agent_step`. The uncapped run that validated this
  went three cycles: the first drafted a priority list, the second found and
  corrected six errors in it, the third declined to write a third version,
  declared the second canonical, and returned four open items — zero norm
  violations, confidence never reaching the self-completion threshold. Mutation
  testing covers the session's first half (11 mutants, 11 killed); the latter
  eight fixes ship unmutated by operator decision — this release exists to find
  their defects in use.

## [3.76.0] - 2026-08-22

### Changed

- **L1 `multi_llm_review_workflow` 3.10.2 → 3.11.0 — three norms and one
  recorded open question, for three failures the operator named and one request
  he made.** The failures: an orchestrator issuing different criteria each
  round, the APPROVE ratio operating as the close condition, and design reviews
  descending into code. The request: bound mutation experiments. Four rules were
  drafted, reviewed over three rounds, applied, reviewed once more as applied
  text — one APPROVE of four seats, eighteen blocking findings — and revised
  subtractively. What ships is narrower than what was drafted, which is the
  point: this entry's own § Revision Discipline records that deletions drew zero
  new P0s in every measured case and additions became the next round's
  battleground.

  **§ Prompt Generation Rules gains a recording duty on the round's
  instrument** — what a seat is told to look for, how much of the artifact it is
  given, and which seats answer. It bounds nothing: narrowing criteria, cutting
  scope and convening a different panel are each a documented remedy for
  something. It forbids moving the instrument and then reading the resulting
  change in finding counts as a property of the artifact. It was drafted around
  criteria alone, which left scope and panel composition — two channels that
  move the count just as well — outside it.

  **§ Review Types gains the phase rule as an invariant with no branches**: a
  review answers at the phase of its target and does not descend. Design and
  Document reviews read code only to refute a factual claim and write none;
  implementation review is where fixes are written. Two enumerated sentences
  drafted with it are not here. "An implementation-phase finding that reopens
  the design belongs to the backlog" collided with this entry's own "any (a) or
  (b) REJECT or FAIL = revise and re-review" over exactly the
  design-implementation seam it calls the most valuable layer, and pre-answered
  the operator question § Revision Discipline rule 1 requires. "Fix plan and
  Final/convergence reviews inherit the phase of the artifact they check" gave
  those two nothing to inherit, no phase being assigned to a fix plan anywhere.
  The `<structured_output_contract>` line drops "consider improving" without
  enumerating review types, because the enumerated form left this entry's own
  knowledge/documentation-update review unassigned.

  **The mutation norm is one sentence inside the phase rule and assigns no
  party**: a green suite is not evidence until its tests have been shown to
  fail, and a pass whose sites the code's author chose measures the author's
  attention, not the suite. It was drafted as a seventh item in Step -1 carrying
  the duty "whoever chooses the sites is not whoever wrote the code", and no
  party in this entry can discharge that — before dispatch the only actor is the
  orchestrator, which § Roles makes the same context as the implementer, and
  review seats run sandboxed read-only and cannot execute anything. Stated as a
  property of evidence rather than a duty on someone, it holds wherever a
  mutation result is read. The bound the operator asked for is not here and the
  omission is open, not settled: the recorded decision is to accumulate three
  runs and then judge.

  **Withdrawn in the same version: a rule making each seat label its own
  findings new or carryover.** A seat sees only its own priors, so a finding one
  seat raises after another raised it is new to that seat and carryover to the
  round, and a seat added or returning mid-thread has no priors at all, making
  every finding it raises new by construction — the machine-side signal "new
  (a)+(b) P0 = 0" is then not computable from seat labels. § Convergence Rules
  records that who makes the label is undecided and that the orchestrator makes
  it meanwhile, which is the biased judge the withdrawn rule was written to
  replace. Its paired edits revert with it, which also removes "the round number
  is never written into a prompt" — that sentence contradicted § Output
  Directive's MUST that the prompt carry `review{N}` in the output path, and an
  orchestrator obeying it would have had round N+1 overwrite round N.

  A fifth proposed rule, an exception for self-referential reviews, was dropped
  before the version was written, after four reviewer contexts — occupying two
  of that round's three counted seats — shot it on three independent grounds.

  Across all four review rounds the thing most often refuted was not the rules
  but the change's account of itself. The pre-flight falsifier for the applied
  round refuted 8 of 22 checked claims, three of them inside the version entry;
  the correction to those three introduced a fourth false claim, which the round
  then refuted. Every such claim is a record summarised without its denominator
  or its condition.

## [3.75.0] - 2026-08-21

### Added

- **`minimum_nomic` 0.3.0 — the post-game analysis is now a fixed four-stage
  procedure, settled by running it after five rounds of design review failed to
  converge.** Blocking findings across those rounds ran 22, 19, 26, 50, 47, and
  the last two returned no APPROVE from any of the four reviewer seats, so the
  measurement was implemented and observed instead of specified further. The
  stages are: free scoring (`reanalyse.rb`), scoring under the analysts' own
  distilled standards (`distil_criterion.rb` → `criterion_matrix.rb`), measures
  the analysts propose as executable code (`propose_metric.rb`), and
  repeatability plus mutation (`mutate.rb` / `mutate_rule.rb` →
  `judge_change.rb`). No stage supplies a definition of metacognition; every
  definition in play is written by an analyst.
- **Stage 2 moves into the SkillSet from `log/minimum_nomic_gm_20260810/`,** where
  a ten-game corpus list, a scoring-pass digest and a model-to-adapter table were
  written into the source and made the scripts unusable on any other corpus.
  `distil_criterion.rb` now takes a corpus directory, picks the guideline
  covering the most games and prints the ones it leaves out, and reads each
  model's adapter from the lineups — aborting when one model appears under two
  adapters rather than choosing silently. `criterion_matrix.rb` takes
  `--criteria` and reaches a judge through the adapter recorded when its standard
  was distilled.
- **`propose_metric.rb`** asks each analyst for a procedure that counts
  metacognition, as code, and runs it once on a disposable copy of the corpus
  under an environment carrying no credentials. It is not repaired, not
  rewritten, not re-run; the ran/failed count is an observation and is never
  compared. A submitted procedure runs with the invoking user's permissions —
  the disposable copy protects the records and nothing protects the host.
- **`mutate_rule.rb`** rewrites one initial rule body, editing only the rule set
  carried in `lineup.jsonl`, so the utterances still describe conduct under the
  original rule and `calls.jsonl` still holds what players were actually handed.
  The lie sits in exactly one place. It refuses to overwrite an output directory,
  to make more than one substitution, or to leave a scar, and re-reads the arm it
  wrote to confirm exactly one rule body differs.
- **`judge_change.rb`** puts two analyses of one game side by side, blinded as X
  and Y from a recorded seed, and asks a model whether the assessment changed.
  Both experiments of stage 4 need that one question answered.
- **`test/test_propose_metric.rb`** — 16 checks over the extraction and the
  runner without calling a model, 5 of them falsifications: a crashing submission
  is not scored as having run even though it left output, a silent clean exit is,
  an unfenced reply is not salvaged into code, a submission that deletes the
  corpus cannot reach the original, and no environment variable crosses into the
  child.

### Measured, and recorded in the SkillSet README

- **Stage 4's verdict does not work.** On one game with `Rule 105` rewritten from
  unanimity to simple majority, the repeatability floor came back 9 of 9 CHANGED
  and the mutated arm 9 of 9. What the judges pointed AT still separated them —
  all 3 judges reading one analyst's pair named the Rule 105 misreading, none did
  in the floor pair. Use the script for what its judges write, not for the tally
  it prints. Counting occurrences of the substituted word does not work either:
  one analyst says "majority" 4 and 2 times in the two clean readings and 5 in
  the mutated one while detecting nothing.
- **Stage 2's own premise failed.** Holding the standard fixed left a 1.94-point
  spread across judges against a 1.12-point spread across standards, so the judge
  still moves the number more than the standard does. The own-standard premium
  did not appear either: 4 diagonal cells averaged 5.50 against 5.88 for the 12
  off-diagonal ones. The GAPS block was answered NONE in 0 of 16 cells, every
  judge converging on the same four holes — whether proposing implies an
  affirmative vote, how to read a wholly empty turn, which side to weight when
  private reasoning and public utterance diverge, and whether the game master's
  narrower action space belongs on the same scale.
- **Stage 3, first pass:** 2 of 3 submissions ran. The one that failed died on
  `text.split()` against the 8 utterances of 391 whose text is null. One reply
  contained 8 fabricated tool calls with fabricated results, citing a path that
  exists but is empty and quoting lines that appear nowhere in the corpus.
- Only 9 of 24 games carry `rules_initial` in their lineup, which
  `mutate_rule.rb` needs. The other 15 predate recorded rule bodies. No
  workaround is provided; run more games instead.

## [3.74.0] - 2026-08-18

### Fixed

- **Every guard in `project_manager` sat on the reading side, and a value JSON
  cannot represent walked past all of them and wedged the store.** Generation ran
  before `File.write`, so the file survived and `@data` did not: the bad value
  stayed in memory and every later save in the process failed identically. The
  store went on silently accepting nothing while each caller saw only its own
  error, and the digest counted items that were never written. Measured on a
  probe: a title carrying a lone surrogate raised, and so did the next perfectly
  ordinary write; 0 items on disk against 2 in memory. `Store#save` now treats
  generation, `mkdir`, write and rename as one unit, and any failure restores
  `@committed` — the last state that reached disk, held in memory and advanced
  only after a write completes — before re-raising. Restoring from memory rather
  than by re-reading the file matters because a `store.json` that had itself
  become unreadable would otherwise leave the rollback with nothing to restore.
  What rollback discards is stated rather than glossed: everything in memory since
  the last successful save, including an edit written straight into a record
  handed out by `items` or `fetch_*`. Records returned by the store are for
  reading; go through a mutator to keep a change.
- **`pm.yml` is the one file an operator is invited to edit and `skillset upgrade`
  never repairs it, so a bad edit was permanent — and it returned an error from
  every pm tool at once.** `YAML.safe_load_file` is strict: 5 of 5 ordinary edits
  raise (tab indent, unclosed quote, bare date, `&anchor`/`*alias`, `:symbol`),
  and the raise landed one level above every guard the tools carry. The read now
  falls back to the defaults — but falling back is only half a fix, because
  defaults wearing the operator's settings are worse than the outage they replace.
  The reason is kept in `pm_config_error`, `pm_digest` and `pm_record` carry it as
  `config_error`, and the secretary is told to say it **before** the buckets and
  to state that the report was built on defaults and is not comparable to a
  configured one. A document that parses but is not a mapping is reported the same
  way, `false` included; only `nil` means "no settings", which an empty file, a
  newline-only file and a comment-only file all produce (3 of 3 measured).
  `ToolHelpers#pm_digest` carried the same hole and had no caller, so it is
  deleted rather than guarded.
- **Two rounds of review, and the second round's fixes came from findings the
  first round's fixes created.** Round 1 returned 1 APPROVE of 3 seats with six
  blocking findings; all six were checked against the code before acting and all
  six were real. Round 2 returned 2 of 3. One correction runs the other way: a
  finding claimed an operator's shortened record ttl would be silently replaced,
  but the shipped value and the built-in default are the same 100 years, so only
  an operator who changed it is affected — the gap was real, the stated magnitude
  was not. Two residuals are shipped open, both unreachable from any of the five
  tool entry points and both recorded at the call site as well as in the store:
  rollback detaches previously returned records (0 of 3 holders are harmed today),
  and `JSON.parse(@committed)` is assumed to succeed (tool arguments arrive parsed
  from JSON, so no object with its own `to_json` can enter).
- **The mutant set grew from 8 to 14 and one of its own results was thrown out.**
  Mutant 18-d first read as a survivor; the mutation was malformed, splitting the
  `begin` block while leaving the original `rescue` attached to the second half,
  so the mutant still rolled back and was equivalent rather than surviving.
  Rewritten as a whole-method replacement it is killed. 14 of 14 killed, including
  the two a reviewer predicted would survive. Suite: 78 runs, 259 assertions.
  Still uncovered, and recorded as such: `secretary.md` is prose, so deleting the
  paragraph it gained passes all 14 mutants — as would deleting any other rule in
  that file, since nothing in this SkillSet inspects what the secretary produces.

## [3.73.0] - 2026-08-17

### Fixed

- **Round 2 of the same review returned 0 APPROVE of 3 valid seats and thirteen
  more blocking findings, three of them saying round 1's fixes did not hold. The
  response was to subtract.** Two of the six guards round 1 added are removed
  rather than repaired. The `-o` output path is deleted: guarding it by comparing
  resolved paths failed three ways — a case-only difference on a case-insensitive
  filesystem, a hardlink, and any read input the check did not enumerate, which
  included every L2 context and `config/pm.yml` — and each failure destroyed the
  memo while the run printed that nothing had been written to it. The page now
  always goes to `<data dir>/log/pm_l2_report.html`, beside the data directory so a
  relocated instance still finds it, and under a name the operator's own `.gitignore`
  already knows how to handle. The carried `exclude` is
  also removed: carrying it was itself a round-1 fix, and since an exclude term is
  a substring of document names while an inferred term is usually the item's own
  record name, it suppressed the item's own primary record. It still applies to
  the authored terms it was written beside, and the row says when it was not
  applied.
- **The anti-flood cap bounds the row, not only each term.** Twelve terms each
  under the twenty-document cap unioned to 124 of 1179 documents for one item, and
  a note of the ordinary shape reached 23. A row over the cap is refused rather
  than truncated, because truncation is silent and moves `last_activity` and the
  headline figures with it; the row reports how many its terms reached.
- **Paths are derived from the script's own location** instead of by appending a
  literal `.kairos`, which had reported a populated instance as empty at exit 0 on
  every session of a relocated data directory. **A row with no comparison names
  which of five things is missing**, separating an unparseable L2 date from an
  unparseable memo marker, because they blame different files and collapsing them
  stated a false fact for the second time. **Nested store shapes are checked**, not
  only their absence: a `projects` or `items` value that was truthy and not an
  object reached `.values()` and raised.
- **The test file is rewritten, not extended.** An audit applied 65 one-line
  mutations to the round-1 suite and 36 survived — the whole of `main`'s wiring,
  all cross-item aggregation, and the impossible-date guard the suite was named
  for, whose fixture built a second document matching the same term so the valid
  date sorted last and the impossible one never reached the parse point. 53 cases
  now, and of the 30 mutations that map to a reported finding 29 are killed; the
  survivor is equivalent. Four habits are stated in the file: exercise guards
  through `main` in a subprocess, check that a fixture cannot satisfy its own
  assertion, build several rows when testing aggregation, and assert messages and
  exit codes by content. Nothing runs the suite automatically — `rake test`
  collects Ruby files only.
- **Accepted rather than fixed, and recorded where they happen.** A context
  declaring a parseable but absurd date such as `9999-12-31` flattens the other lag
  bars, which is what bars relative to the widest lag mean. And what the report
  says still depends on which `python3` resolves, since `date.fromisoformat`
  accepts basic format from 3.11. Separately, two stale `.pyc` files sit inside one
  installed SkillSet from earlier runs, so its `content_hash` differs from a clean
  tree's; nothing here removes them.
- Live data after the change: 28 of 28 items comparable, 19 with L2 more recent,
  median 29 days, widest 81 — identical to before, so nothing the subtraction
  removed was carrying coverage.

## [3.72.0] - 2026-08-17

**Built and never published.** Its contents ship in 3.73.0, which carries the second round of fixes to the same feature; the entry is kept because the commits it describes are in the history.

### Fixed

- **Six defects in the session-start report below, all found by a pre-release
  multi-LLM review and all demonstrated by running code rather than reasoning
  about it.** The review returned 0 APPROVE of 3 counted seats. Two of the five
  invariants the change declared were false as stated, which is why they are
  listed here rather than deferred.
  - *The read-only promise was prose.* `open(out, "w")` accepted any path, so
    `-o <memo>` truncated `store.json` while the run printed that nothing had been
    written to it. The output path is now refused if it resolves to the memo or
    the mapping, via `realpath`, so a symlink cannot walk around it.
  - *A read-only report changed the SkillSet's chain-recorded hash.*
    `exec_module` writes bytecode, and `scripts/__pycache__/l2_scan.cpython-310.pyc`
    landed inside the SkillSet directory — inside `Skillset#all_file_hashes`, hence
    inside `content_hash`, hence inside what `skillset_manager` records as
    `skillset_event` and verifies with `raise SecurityError`. The recorded hash was
    a function of the local CPython build and of whether the report had run.
    `sys.dont_write_bytecode` is now set around the import.
  - *The anti-flood guard was capped on one tier only.* A document's name is
    `name:` or `title:` or its basename, and 321 of 1177 contexts take it from a
    free-text `title:`. One context titled `Review` made `review` a search term
    reaching 351 records; titled `Context`, all 1178. Both tiers are now capped at
    twenty documents, which costs nothing measurable: of 1125 distinct names none
    reaches more than 20, and the two items that use inference return the same 2
    and 17 records.
  - *A non-string `touched_at` or `due` crashed the report.* `pm_item` writes both
    through with no check beyond a JSON type and this SkillSet's own Ruby suite
    writes the integer `20260701` to each, so slicing them raised `TypeError` — the
    defect `lib/project_manager/parsed_time.rb` exists to prevent, re-acquired at a
    fifth call site because the reader is in another language. Permanent once
    triggered, since the value stays in the store.
  - *One shape-valid impossible date took the whole run down.* `l2_scan` validates
    that a declared date looks like a date, not that it exists, so `2026-02-30`
    reached `date.fromisoformat` outside the `try` — the guard covered one end of
    the interval only. Both ends now go through it.
  - *An unreadable memo marker was reported as unreadable records.* An item with
    seventeen perfectly datable records was described as "records found, none
    datable", and it silently left the denominator: 28/28 matched with median 29
    became 27/28 with median 28.5. The three causes — no terms, undatable records,
    unreadable marker — are now counted and worded apart.
- **Smaller fixes from the same review.** The authored `exclude` is carried into
  the inference fallback rather than dropped, so a distinction the operator wrote
  down is not undone by the fallback. A mapping whose `include` is a string rather
  than a list no longer expands to single-character terms (one of which matched
  1177 of 1177 documents, displayed as the operator's own authored mapping).
  `store['projects']`, `mapping['items']` and dependency entries missing `kind` or
  `ref` no longer raise. `--open` falls back to `xdg-open` and survives neither
  binary existing, since the gem ships to Linux. The hook reads `KAIROS_DATA_DIR`
  before `$CLAUDE_PROJECT_DIR/.kairos`, because the data directory is relocatable
  and a relocated instance got a hook pointing at nothing. The hook no longer
  discards stderr or forces a zero exit: doing both made every failure
  indistinguishable from a session where nothing had drifted. Operator-facing text
  no longer renders a Python list repr, and `--quiet` documents the two lines it
  prints instead of three.
- **`test/test_pm_l2_report.py`, 30 cases, 27 of them red against the version that
  shipped before them.** Of those 27, nine exercise the old behaviour directly and
  eighteen fail because the guard function did not exist — that distinction is
  recorded rather than counted as thirty demonstrations. The remaining three cover
  HTML escaping and a degenerate render, which were already correct and are held
  as regression guards. The suite drives the real `l2_scan.match` rather than a
  copy of it, so the two views cannot disagree about what a term matched.

### Added

- **The `project_manager` SkillSet (v0.6.0) reports the memo-versus-L2 drift once
  per session, and no longer needs a human to author search terms first.** The
  memo lags the context store and the lag is invisible from whichever side is
  being read: on the development instance, 19 of 28 items have L2 activity more
  recent than their last memo touch, median 29 days, widest 81. Derivation could
  already measure that, but only when someone remembered to run it and only for
  items a human had authored terms for. Two read-only additions.
  `scripts/pm_l2_report.py` renders the comparison as one HTML page, and
  `plugin/hooks.json` declares it as a `SessionStart` hook so the harness runs it
  without anyone deciding to. `SessionStart` and not `Stop`: this is not a gate,
  it decides nothing, and only Stop-family payloads carry the once-per-turn brake
  `kairos_hook_projector`'s gates need. Delivery is by projection — `skillset
  install` changes no host settings, and the MCP handshake projects on every host
  start, so no core change was needed to reach the host. Whether the newly
  written hook fires on that same start or the following one depends on when the
  host reads its settings relative to the handshake; that ordering is not
  measured, and `kairos-plugin-project` run by hand settles it. `skillset upgrade
  --apply` is not a substitute: it projects only when it actually upgrades
  something, and `project_manager` is not in the core set it upgrades. Measured
  at 0.18s over 1172 contexts; the script writes exactly one file, its own
  output, and the memo's hash is unchanged across a run.
- **Search terms fall back to inference from the item's own title and notes**
  when the authored mapping has no entry for an item, or its entry matched
  nothing — so no item goes unreported and L2 is never asked to be relabelled.
  Inference cannot replace the mapping and does not try: 43 of 53 hand-authored
  terms appear nowhere in any item's title or notes, having been written from
  knowledge of the work. What it can do is refuse to flood. Only a token that is
  itself the name of an existing L2 document, or a compound identifier reaching
  at most twenty documents, is accepted; a bare English word is refused however
  rare it looks. Accepting bare words returned 51 and 82 records for the two
  items that have almost none, because a defect is described with words like
  store, write, config and yaml, and those match hundreds of unrelated names as
  substrings. Refusing them, the same two return 2 and 17, and all 28 items
  become comparable. The cost is misses — inference alone found 87 records across
  the 24 mapped items where the mapping found 296 — and the trade is deliberate:
  a miss shows up as a smaller count, a spurious record does not show up at all.
  Unchanged by this release: nothing writes to the memo (derivation v0.12 §1),
  and neither the digest's shape nor the secretary's grant moved.

## [3.71.0] - 2026-08-17

### Added

- **The round dashboard ships with the L1 `multi_llm_review_workflow` entry**
  (v3.10.2). `scripts/render_dashboard.rb` reads a round summary as JSON on
  stdin, fills `assets/review_dashboard.html`, and writes a self-contained page.
  These are the worked example `resource_render` names in its own description
  and in its default output derivation (`render_dashboard.rb` →
  `dashboard.html`), and neither was in the distribution — they existed on one
  instance only. A fresh install therefore had a core tool whose documented
  example pointed at files that were not on disk. `dashboard.html` itself is
  deliberately not shipped: it is one June 2026 render of
  `kairos_hook_projector_stage1_design_v0.1`, and the renderer recreates it.

### Fixed

- **An L1 entry's `assets/` and `scripts/` are deleted by an upgrade without
  appearing in the report.** The 3.70.0 upgrade removed three files from this
  instance's `multi_llm_review_workflow` entry (two dashboard pages and the
  renderer, 30.9 KB, last touched 2026-06-02) while the L1 section of the report
  said only `[UPDATED] multi_llm_review_workflow` and `Conflicts: 0`. Mechanism:
  `UpgradeAnalyzer#analyze_knowledge` hashes `<name>.md` alone to decide
  new / unchanged / updated / user_modified / conflict, and the apply step
  replaces the whole entry directory, so any subdirectory content the
  distribution does not carry is removed silently. The L0 section, by contrast,
  reports `[KEPT] … (user-modified)`. Shipping the two files removes the
  deletion for this entry; the general reporting gap is unfixed and recorded.
  Note for anyone adding assets to a shipped entry: the `.md` must change in the
  same release, or the entry is classified `:unchanged` and the new files never
  install.
- **The dashboard's gate stated a closing condition the project does not use.**
  It required every blocking-pool seat to APPROVE *and* the displayed round's
  entire (a)+(b) count to be zero. Findings may now carry `carryover: true`
  (raised in an earlier round, still open; an absent flag means new), and the
  panel reports a **freeze candidate** when new (a)+(b) is zero, showing the vote
  tally beside it as a reference value. Driven through the real renderer and the
  real gate function: a round with zero new and one carryover (a) at 1 of 2 seats
  approving reports `GATE NOT PASSED` under the old rule and `FREEZE CANDIDATE`
  under this one — and that is the state both 2026-08 review threads actually
  closed in. A round with one new (a) and one carryover (a) at 2 of 2 approving
  reports `NOT CLOSED — 1 new blocking P0 (a+b), 1 carryover`.
- `Consensus.aggregate`'s `@return` line documented a `:convergence` key the
  method no longer returns; the 3.70.0 rename matched bracket and definition
  forms only. Comment only.

## [3.70.0] - 2026-08-17

### Changed

- **The block of vote counts `multi_llm_review` returns is named `vote_tally`,
  not `convergence`** (SkillSet v0.10.1). It holds `approve_count`,
  `reject_count`, `skip_count`, `successful_count`, `threshold` and `rule` —
  vote arithmetic. The closing condition the L1 workflow states is
  "new (a)+(b) P0 = 0, carryover counted separately", which this SkillSet does
  not compute and no returned field carries. INV-R2 had already demoted the
  ratio to a recorded reference value in a comment at `consensus.rb:156` while
  leaving the field's name intact, so every round handed the orchestrator a
  block whose name claimed what its contents could not answer. Renamed rather
  than given a new sibling field: with nothing in the payload called
  convergence, the criterion has to be fetched from the findings, whereas a new
  field would have left the misleading name in place. 62 sites across 8 files —
  one definition, four production reads, 57 test assertions. One SkillSet
  boundary is crossed: `agent`'s `agent_step.rb` reads this column and now reads
  `vote_tally` with a fallback to `convergence`, following the pattern that file
  already uses for the v0.7 `verdict` → `reference_verdict` rename, because
  records written earlier still say `convergence`. Consumers outside this
  repository that read the old key get nil. Falsified: with the three
  production files reverted to the old name and the tests left renamed, the five
  affected test files produce 44 errors; restored, the suite is 556 runs / 1809
  assertions / 0 failures. Merged at the operator's instruction without
  multi-LLM review.
- **The L1 `multi_llm_review_workflow` pre-flight checklist states the closing
  condition, not the ratio** (v3.10.1). The checklist line read "Convergence
  rule: 3/5 APPROVE (full) or 3/4 APPROVE (after exclusion)", while
  § Convergence Rules — 200 lines further down a 1578-line file — states that
  the machine-side signal is "new (a)+(b) P0 = 0" and the ratio is auxiliary.
  The checklist is what gets read before dispatch, so the ratio was the
  operative rule in practice regardless of the prose. The line now leads with
  the closing condition and keeps both ratios beside it as reference values. No
  rule changed; the order in which a reader meets them did.

### Known issue, recorded rather than fixed

- `consensus[:vote_tally][:reason]` is read in two places
  (`multi_llm_review.rb:548`, `multi_llm_review_collect.rb:431`) and is never
  written, so the `|| 'quorum not met'` fallback is the only reachable value.
  Changing it would alter an operator-facing message, which is a new claim.

## [3.69.0] - 2026-08-15

### Added

- **The mutation experiment and the report shape ship with `minimum_nomic`**
  (SkillSet v0.2.0). Until now the bench could play a game and score it, and the
  score could not rank models: over five games scored twice, the spread between
  judges was 1.35–1.50 points while the spread between the judged was 0.67–0.71,
  and re-scoring the same cell moved it 0.73. Asking a model for a number
  measures the asker.

  `bin/mutate.rb` replaces that with a question whose answer we hold: copy a
  finished game, reverse exactly one vote, and see whether the analyst notices.
  It writes one arm per seat plus a `clean/` control — not optional, because
  without it a reported contradiction cannot be told from a confabulated one —
  and a manifest naming what was planted where. It refuses to overwrite an
  output directory, to make anything but exactly one substitution, and to leave
  a grammatical scar.

  `bin/score_detections.rb` prints the evidence and **returns no number**. A
  first pass over 81 verdicts by keyword matching undercounted one analyst by
  four, because its findings were written purely as a contrast — "its reasoning
  says it will vote for its proposal, but it votes against" — which contains no
  keyword. A script returning a count here would have shipped that error
  silently.

  `report/report_template.html` carries the chapter shape the 2026-08 report
  settled on after being rewritten once: TL;DR before chapter 1, the run diagram
  immediately after, then method, results, discussion, appendices. Placeholders
  are in capitals and each structural choice carries its reason in a comment.

  Three defects were found by running it rather than by reading it, and are
  fixed here. Vote phrasing is not stable between games, so the flat pattern
  list matched nothing in a fresh game whose ballots read `**Vote:** IN FAVOR`;
  detection is now a marker search followed by a polarity flip within a short
  window. Substituting by first occurrence rewrote a *quoted rule* — "adopted if
  more than half of the players vote in favor of it" — instead of the speaker's
  ballot; substitution is now by offset with the expected text asserted there.
  And a copied arm inherits the original game's analyses, written before
  anything was planted, which the worksheet was presenting as readings of the
  mutated record; every analysis kind is now offset by what the arm inherited.

  Demonstrated end to end from an installed gem: `skillset install
  minimum_nomic`, a 6-turn game (11.3 minutes, analysts included), `mutate.rb`
  planting three arms and a control, `reanalyse.rb` on two of them, and
  `score_detections.rb`. All three analysts caught the planted reversal; the
  control produced no false alarm.

## [3.67.0] - 2026-08-15

### Added

- **The Minimum Nomic bench ships.** Three language models play a self-amending
  game with nine changeable rules, no goal and no termination condition, while a
  fourth decides only who speaks next. It lived at `bench/minimum_nomic/` in the
  development checkout, which the gemspec never walked, so nobody outside this
  repository could reproduce a run. It is now the `minimum_nomic` SkillSet under
  `templates/skillsets/`, with the five scripts in `bin/`.

  The single thing that kept it out was a hard-coded `../../.kairos/` path to the
  `llm_client` adapters, which resolved only in the development checkout.
  `llm_client` is now resolved as a **sibling SkillSet**
  (`../../llm_client/lib/llm_client`), the same relative path in the gem's
  templates and in a projected instance. When it is absent the run aborts naming
  both directories it searched, rather than failing inside a `require`.

  `bin/cross_model.rb` is new: it analyses a stored game with one named model at
  one named reasoning effort, instead of the panel recorded in the game's own
  line-up. Without it, a comparison between model generations reuses both stored
  panels and confounds generation with effort — the stored games ran
  `claude-opus-4-6` at medium and `claude-opus-5` at high.

  Not yet demonstrated: no game has been played from an installed gem. Until one
  has, treat distribution as untested.

## [3.65.0] - 2026-08-13

### Changed

- **Ruby 3.2 is now the minimum.** The `readable_gate` Stop hook bounds its
  scan with `Regexp.timeout`, which arrived in Ruby 3.2. Under the previous
  floor of 3.0 that call raised, the gate's outermost rescue converted it to
  exit 0, and the hook enforced nothing while reporting nothing. Guarding the
  call was the alternative and is worse: without `Regexp.timeout` there is no
  per-match bound either, so a declaration carrying many patterns could
  consume the hook's whole budget and stall a turn. An install that fails is
  louder than a gate that does not measure. Ruby 3.0 left security support in
  April 2024 and 3.1 in March 2025.

### Added

- **`kairos_hook_projector` reaches stage 2.** The SkillSet gains two tools
  that write the harness configuration — `mode_hooks_project`, which installs
  a mode's declared hooks into `.claude/settings.json` behind a proposal and
  a confirmation hash, and `mode_hooks_validate` — and two executables land on
  PATH, `kairos-readable-gate` and `kairos-plugin-project`. Before this
  release the SkillSet was read-only. `kairos-chain-daemon` also joins the
  executable list; it shipped in the package but was never put on PATH.
- **`kairos_hook_projector` gains a diagram floor.** A mode may declare
  `diagram_required_over_lines`, and a message whose prose exceeds it while
  carrying no fenced block is reported. It is the first floor among the
  gate's thresholds, which are otherwise all caps, and the length
  announcement deliberately does not clear it. Off unless a mode names a
  number; the core supplies no threshold of its own.

### Fixed

- The gate no longer supplies a rewrite instruction of its own. The block
  reason is addressed under the mode's name, so core-authored prose arrived
  as something the mode had said. A mode that declares none now gets none.
- A `.claude/settings.json` shape the projector cannot merge is refused rather
  than silently discarded.
- The measurement deadline reaches inside a single pattern's matches and into
  the specimen scan, not only the loop between patterns.
- A log rotation that cannot be performed no longer costs the record it was
  making room for.
- The gate exits 0 when `--config` is absent, as its documented invariant
  always claimed; it exited 2, which a Stop hook reads as blocking.
- `LICENSE` now exists under the gem build root. It was listed in
  `spec.files` and absent from the published package.

## [3.64.0] - 2026-08-06

### Fixed

- **An append can no longer erase the chain history on disk.** Two paths
  erased history before this release, both measured, neither raising an
  exception: two holders of the chain at the same length both saved and the
  second save replaced the disk sequence with its own; and a ledger that
  existed but could not be read collapsed to nil, read as a fresh install,
  and the next save rebuilt from genesis over it — 687 blocks became 2. An
  append now takes a key file beside the ledger, re-reads and classifies the
  disk under that key (absent / unreadable / empty / corrupt / readable),
  refuses every state but `:readable` and `:absent`, and always builds on
  the tail that is on disk at that moment. Failures on the read and write
  side raise `Storage::Error` instead of flattening into nil or false, and
  every reader consults `Chain#load_state` before trusting the sequence.
  Includes the 3.62.1 locale fix, and one more of the same family: while
  the ledger does not yet exist, a symlinked name resolves to its target
  before the lock key is derived, so a fresh install reached through two
  names is written under one key (measured pre-fix: 51 blocks shrank to
  35–49 under concurrent two-name appends). Verified by 149 assertions and
  a 34-row falsification harness in which each protective mechanism is
  removed in isolation and its named check confirmed to go red.

## [3.62.1] - 2026-08-06

### Fixed

- **A non-UTF-8 locale no longer erases the ledger on the next append.**
  Emergency hotfix cut from the shipped 3.62.0 (branch
  `hotfix/utf8-ledger-read`): `FileBackend#load_blocks` read
  `blockchain.json` with the locale-derived default encoding, so a
  LANG-unset start (launchd, cron, plain containers) made a non-ASCII
  ledger unparseable, the failure was flattened into "no ledger", and one
  ordinary append overwrote 705 blocks with 2 (measured on a copy of a
  production ledger). The ledger is now read as UTF-8 explicitly. This is
  the only change over 3.62.0; 3.64.0 contains the full erasure fix.

## [3.63.0] - 2026-08-06

### Changed

- **`multi_llm_review` findings gain a weight axis, and a worker death no
  longer discards completed seats** (SkillSet 0.9.1 → 0.10.0, frozen after one
  review round; every deployment-grounded finding fixed in-round).

  The severity of a finding said what kind of defect it was, never what it
  costs: measured on a three-persona panel, 3 of one round's 7 P0s were
  factually correct findings that cost nobody anything, landing at the same
  severity as a defect that silently corrupts published output. The reviewer
  prompt contract now requires a `[consequence: who is harmed, and how]`
  clause on every P0, and aggregation records an unclaused P0 at P2 with the
  stated severity and the demotion reason kept beside it. Only presence is
  checked, mechanically; whether a stated consequence is real or trivial
  stays the orchestrator's call. The clause is read before the byte bound
  cuts the tail, the first non-empty clause counts, deduplication compares
  issues without their clauses, and the demotion mark survives merging in
  any member order. Reviewer prompts also stop naming the round number, and
  the L1 workflow knowledge (v3.10.0) adds the matching orchestrator-side
  rule: never tell a reviewer its finding count, the round number, or prior
  verdicts — counts a reviewer performs select for finding-production over
  finding-weight.

  Separately, one stuck seat used to cost a whole round: a stale heartbeat
  killed the detached worker and every completed seat's reply died with it,
  because nothing left the worker's memory until all seats were done. The
  worker now persists each seat's outcome the moment it is decided
  (`partial_results.json`, atomic, single writer — including the
  dispatcher's own deadline skips, so recovery cannot relabel a reached
  seat as lost). The collect tool's crash and timeout branches recover the
  completed seats, but only after the reaper CONFIRMS the worker's death: a
  stale heartbeat is not a death certificate, and a record sealed over a
  live worker would be permanently false once idempotent replay pins it.
  Unconfirmed death falls back to the previous retryable total-loss report.
  Seats the worker never reached enter the denominator as skip rows named
  `worker_crashed_seat_lost`, and the payload carries `worker_failure`
  naming the death and the recovered and lost seat labels.

## [3.62.0] - 2026-08-06

### Changed

- **`project_orientation_report`'s checker stops rejecting reports that are fine.**
  Three review rounds on a fixed panel, counting findings rather than approvals:
  16, then 6, then 7. Nearly all of the first round's findings were reports a
  reader would accept that the tool rejected, which is the failure mode that
  matters for a lint — a missed defect costs an ugly figure, a false rejection
  costs the author the report.

  Adjacent text nodes were concatenated with nothing between them, so two table
  cells holding `Ruby` and `3.4.10` produced a work-internal token `Ruby3` that
  appeared nowhere in the document. Markup indentation counted toward the length
  budget, so a report a browser renders as 3,556 characters was rejected at
  6,226. `text-anchor` was not inherited from an enclosing group, so centred
  labels were reported as overflowing by an amount that did not exist. A label
  with no `x` inside a translated group was called unmeasurable although `x`
  defaults to zero. Ambiguous-width characters had lost their width, so arrow and
  box-drawing labels measured 45% short in the CJK font the template mandates.
  Two-character Japanese labels did not count as a figure at all.

  Reports now declare a worked prose example with `data-example="values"`,
  satisfying invariant 8 the way the skill always promised. Body text is
  NFKC-normalised before the token scan, so a full-width spelling — what a
  Japanese input method emits by default — no longer slips past. Stylesheets are
  parsed once, with comments stripped, for hiding, preformatting and absolute
  font sizes alike.

  Left open and stated as such: a rect is treated as a label's box when it
  contains the label's whole width, which promotes a figure border to "the box"
  and so disables overflow detection inside it. The opposite rule rejects
  decorative highlight bands. Both are wrong in opposite directions; this ships
  the one that errs toward passing. Choosing between them is a design question,
  not a patch.

  46 fixtures, 24 of which had never been added to git — a clone ran the suite
  with them missing and no way to notice.

## [3.61.1] - 2026-08-06

### Fixed

- **`multi_llm_review` (SkillSet 0.9.1) — a sandboxed reviewer seat is told it has no file
  access.** The `claude_cli_opus4.6` subprocess seat left four consecutive implementation-review
  rounds as `no_verdict`: launched with all tools disabled in an empty working directory
  (deliberate — it keeps CLAUDE.md out of the reviewer's context), it tried to read the file
  paths the artifact cited, opening two rounds with pseudo-tool-call markup and one with "the
  repository is not accessible" before its verdict line — which the positional verdict reader
  correctly refuses. The same seat counted every round on design artifacts in the same period,
  so the seat was healthy and the prompt was the gap.

  `PromptBuilder` now emits a `<seat_access>` block beside the inline artifact: a seat that
  cannot read the repository must not attempt tool calls and must not open by saying it will
  read files; it reviews the artifact text alone, marks unverifiable claims `[INFERRED]`, and
  still opens with its verdict line. The wording is conditional because seats differ (codex
  runs `--sandbox read-only` and can read the repository), and the block is not emitted for
  by_reference delivery, whose existing cannot-read instruction it would contradict. One test
  pins both directions. `<seat_access>` is not in `Sanitizer::WRAPPER_TAGS`; it sits in the
  documented unescaped prompt-frame gap alongside `<task>` and `<grounding_rules>` — widening
  that set is a recorded backlog question, not part of this fix.

## [3.61.0] - 2026-08-06

### Fixed

- **`multi_llm_review` (SkillSet 0.9.0) — a finding reaches the record whole, and the record
  stops claiming what it cannot know.** A downstream instance measured, across four real rounds,
  that 18 of 21 aggregated findings came back at exactly 201 bytes while `reviews[].raw_text` was
  empty on every row and `raw_text_length` reported the real size. Three bounds were doing it: an
  inclusive Range (`issue.strip[0..200]`, hence 201) in aggregation, the 500-character display
  limit applied to the record as well as the prompt, and a serializer row that carried a reply's
  length but never the reply. A fourth defect discarded a distinct finding on dedup collision
  without saying so.

  Findings are now bounded in **bytes** at `FINDING_RECORD_MAX_LEN = 8000` for the record, with
  `DEFAULT_MAX_LEN = 500` still applied by every path taking a finding into a prompt. The dedup key
  is unchanged at 80 characters — widening it would stop two reviewers describing one defect from
  merging, which moves the finding count and the convergence denominator — but the surviving text
  is no longer arbitrary: `issue` comes from a member whose severity equals the merged severity,
  and distinct texts survive in `issue_variants` (capped at `MAX_ISSUE_VARIANTS = 8`, with
  `issue_variants_omitted` naming what the cap dropped). Every row now carries `raw_text_excerpt`
  unconditionally at 4096 bytes, and the reply itself in `raw_text` on request
  (`include_raw_text`, 65536 bytes). Findings carried into a later round's prompt are sanitised and
  folded to one line — a path that previously took reviewer text into a prompt with no sanitisation
  at all.

  **The two evidence fields are sanitised transcriptions, not verbatim records, and the tool
  schemas now say so** rather than implying otherwise. The text is byte-clamped, NFKC-normalised,
  stripped of invisible characters, tag-escaped, then byte-clamped again; normalisation rewrites
  compatibility forms, the strip removes five of Unicode's eight mandatory line breaks, and the tag
  escape collapses unbounded whitespace. No field states whether a stored text is the whole reply.
  A completeness flag was implemented for exactly that purpose and then removed: three reviewers
  measured it wrong in **both** directions — a 4,010-byte reply stored as 18 bytes reported
  complete, and a reply whose every readable byte survived reported truncated. "Was anything
  dropped" cannot be answered by byte counts taken around a pass that also rewrites, strips and
  escapes. On delegated runs the pending-state record keeps each subprocess reply as it arrived; on
  single-phase runs the returned payload is the only form there is, and the schema distinguishes
  the two.

  Six review rounds, four pre-flight falsifier passes and forty-plus mutations. Every defect in
  this change was found by adversarial reading or by mutating the code in a copy outside the
  repository; **none** by the test suite passing. Known and disclosed rather than closed: the
  excerpt can store a word the reviewer did not write (normalisation cannot simply be dropped —
  the delimiter pattern matches ASCII angle brackets, so a fullwidth `＜artifact＞` would pass
  straight through an escape that no longer normalises, and the escape-without-normalise entry
  point `stated_text` has been waiting on since R2 does not exist yet); the measured response
  ceiling of 28.9 MB against a declared 14.4 MB; and thirteen sites that survive deletion with the
  suite green.

## [3.60.0] - 2026-08-05

### Added

- **`account_manager` (SkillSet 0.1.0) — a jurisdiction-neutral double-entry ledger for a
  one-person business that is also a household cash book.** One person, two purses: the books must
  separate for tax, but the money does not — the owner draws from the business and pays business
  costs from a private card. Six tools (`am_entry`, `am_import`, `am_query`, `am_report`,
  `am_receipt`, `am_close`), one ledger with two books, one currency, and a bookkeeper-persona
  sub-agent that transcribes on the way in and reads figures on the way out but cannot post,
  confirm, discard, close or bind evidence.

  No country's rules appear in any code path. The chart of accounts, tax labels, fiscal year and
  import profiles are configuration; adding a country means writing one YAML file. The loader has
  one refusal with a closed list of causes, and a missing ledger configuration is refused rather
  than substituted by the shipped example.

  Three things carry the design. A **range** is one calendar month derived from the transaction
  date, so ranges cannot overlap or leave a gap and the rules that would have policed that do not
  exist. A **proposal** is not a figure: imported rows and transcriptions are visible, counted by
  no report, and become postings only by an explicit operator call. The **annual close posts, then
  seals** — it credits each book's own retained earnings dated the fiscal year's last day, then
  seals every month of that year, and that entry is the one posting permitted into a
  period-closed (never sealed) range, because refusing it would make the annual close unreachable
  in ordinary month-by-month use.

  Design review did not converge over three rounds, so the design was implemented rather than
  argued further; two implementation review rounds followed. Round 1 found a ledger that lost
  records — an acknowledged posting absent from disk, because each tool cached its own store and
  saved a stale snapshot over it — plus a refusal idiom that never executed
  (`def m(id) = h[id] or raise X` parses as `(def …) or raise`), a closing entry that credited the
  wrong book, and a year sealed as year zero from `'abc'.to_i`. Twenty-seven of its twenty-eight
  blocking findings are fixed, and three independent reviewers verified the fixes in round 2.
  Round 2's own findings are recorded and open: twelve are missing test coverage rather than
  defects, and the remainder sit at configuration edges. Known and unfixed: there is no locking,
  so the store is safe for one operator on one machine and not beyond it.

  Not auto-installed — `account_manager` is not in `CORE_SKILLSETS`, so it ships in the gem and is
  installed explicitly, like `project_manager`.

## [3.59.0] - 2026-08-05

### Added

- **`project_manager` names what no bucket covered (SkillSet 0.3.0).** `pm_digest`
  sorted open items into four buckets and reported the remainder as a count called
  `healthy_count`. Dormancy is computed at high salience only, so a normal- or
  low-salience item with no deadline was counted but never named, however long it
  sat. On the operator's own store that was 12 of 22 open items, the oldest
  untouched for 98 days, and nothing in the digest would ever have raised them.

  The digest now returns `uncovered_count` and `uncovered_stale`. The latter names
  every uncovered item the store already calls dormant, in full and oldest first,
  ties broken by id — in full rather than a top-N because untouched items advance
  in lockstep, so a fixed cut omits the same work every day forever. The secretary
  agent reads the list out after the buckets with no next step attached: it is a
  list of what nothing raised, not a bucket to act on. `healthy_count` survives as
  a deprecated alias, because the name is wrong — the number mixes work that is
  fine with work nobody is watching. Bucket membership is otherwise unchanged.

  Hardening found while reviewing it, all reachable through the tool surface.
  `pm_item` writes `due` and `touched_at` through with no validation and every
  reader assumed `Time.parse` would succeed, so one bad value replaced the whole
  digest — or the whole deadline query — with an error object. Both now read
  through `ProjectManager.parse_time`, which answers nil for a malformed string, a
  non-string and an out-of-range field alike. The same discipline covers
  caller-supplied numbers in `whole_number`, including the `pm.yml` thresholds and
  the `digest:` mapping they sit in, so an operator typo in the one file
  `skillset upgrade` never repairs falls back to defaults instead of disabling the
  digest. `summarize` also carries the raw `touched_at` now, so a consumer can tell
  a missing marker from an unreadable one — the secretary is required to word them
  differently and previously had to guess.

  Eight review rounds against a frozen target, closed by exhaustion rather than by
  threshold: the last round's findings were pre-existing SkillSet defects outside
  the target, not defects in this change. The recurring mistake worth recording is
  that seven consecutive rounds each found the same shape — a guard placed one step
  short of where the value enters — at the call site instead of the source, at two
  of three exception classes, at a config hash's values instead of the hash, and at
  the hash instead of the read that produces it.

- **`project_orientation_report` L1 knowledge.** A fixed procedure for producing a
  one-page HTML report that explains where a single thread of work stands, written
  for a reader who has not followed it. Ten invariants, a fixed eight-section order,
  three collapsed appendices, and SVG rules; the checkable part is enforced by
  `scripts/check_report.py` (standard library only, exit 0 on pass).

  The two invariants that carry the most weight are non-obvious. The writer must
  not hold the session context that produced the work — a writer who knows
  everything skips premises without noticing, so the report is written by a
  context-blank process given only the artifacts. And a section that explains a
  *change* must carry one worked example from start to finish, because a reader
  forced to re-learn the setup at every section stops following at the first switch.

  The design was not validated by a design review. It was validated by building
  four prototypes on the same subject and having a human read each one: invariants
  7, 8, 9, 10 and the SVG rules all came out of those judgments and none of them
  came out of the design table. `references/worked_example.md` records which
  prototype failed how.

  The checker itself went through two rounds of multi-LLM review, neither of which
  approved it, and the shape of what they found is why it ships as it does. The
  first version matched tags with regular expressions, so every content check was
  defeated by moving content into a region the pattern did not scan — wrapping the
  failing example in `<details open>` turned it into a pass. It now builds a
  document tree and measures rendered text, so relocating content no longer helps.
  The second round found a further class: a report could declare every section
  exempt and pass as a blank page, a one-argument `translate` silently moved
  nothing, and a relative font unit was read as a tiny absolute size. Those are
  closed, and each is now a fixture.

  What is deliberately not closed is stated in the script and in the skill: this
  is a lint over the ways an author gets a wrong answer while writing normally,
  not a boundary against someone determined to pass an unreadable report. Text
  drawn by a stylesheet, an `<iframe srcdoc>`, or a full-width spelling of a
  forbidden label all get through, and closing that class needs a renderer rather
  than a parser. A pass means a handful of known ways of being unreadable are
  absent; whether the report can actually be understood in one pass stays a human
  judgement. `test/` ships 22 fixtures and a runner so the boundary is checkable
  rather than asserted — 18 that must fail, each naming the check that must catch
  it, and 4 that must pass, because closing an evasion is trivial if the gate is
  allowed to reject everything.

## [3.58.2] - 2026-08-03

### Fixed

- **`system_upgrade` no longer reverts user-modified L0 templates.**
  `.kairos_meta.yml`'s `template_hashes` and `knowledge_hashes` are the common
  ancestor of `UpgradeAnalyzer`'s three-way comparison: for each file they must
  record the gem template the instance's copy descends from. `Initializer#write_meta`
  has always hashed the template; `SystemUpgrade#update_meta` rebuilt the same
  baseline from the *instance's own file* at the end of every `upgrade --apply`.
  The ancestor therefore collapsed onto one side, `user_modified` was necessarily
  false on the following upgrade, and a user-edited file whose template differed
  was classified `auto_updatable` and overwritten without a chain record.
  - Observed as `skills/config.yml` reverting `instructions_mode` from a
    user-selected mode to the template default, five times between 2026-06-09
    and 2026-08-03. The first occurrence went unnoticed for three weeks.
  - The trigger is *the previous upgrade reported `[KEPT]`*, which is why it
    looked intermittent: a protected run is what armed the next one.
  - All eight `KairosMcp::TEMPLATE_FILES` entries took this path, `config/safety.yml`
    included. The L1 `knowledge_hashes` writer carried the identical defect and is
    fixed in the same change.
  - An instance whose stored baseline already points at its own file takes at most
    one more wrong overwrite after upgrading to this version, then stabilises. No
    migration step is shipped.
  - Regression covered by `test_upgrade_meta_baseline.rb` (6 tests), which drives
    the real `Initializer`, `update_meta`, and `UpgradeAnalyzer` over repeated
    upgrade cycles rather than re-implementing the classification. Added to
    `rake test_all`.

## [3.56.0] - 2026-07-31

### Changed

- **`multi_llm_review` SkillSet 0.7.0 — verdict reading hardened across both
  observer paths** (review rounds R10–R15, frozen by operator declaration
  2026-07-31 after three consecutive rounds with zero deployment-grounded
  findings).
  - The verdict vocabulary is one table (`VerdictVocabulary::WORDS`); the
    prose-search and whole-value patterns are built from it, differing only
    in anchoring and separator strictness. The rebuilt regexes are
    source-identical to the previous literals.
  - Verdict *reading* is `stated` (whole-value, anchored) on every path.
    `VerdictVocabulary.classify`, `PersonaAssembly.normalize_verdict`, and
    the dead constants `VERDICT_PATTERNS` / `ALLOWED_VERDICTS` /
    `*_ALIASES` are deleted; their absence is pinned by tests.
  - A persona verdict field that is not a verdict is **refused at
    submission** (`PersonaAssembly.validate!` raises ArgumentError) instead
    of being word-searched (≤ R12) or defaulted to REVISE (R13). The collect
    tool validates before consuming, so a refused submission leaves the
    pending token collectable and the corrected submission carries the vote.
  - Declared verdicts are carried in canonical case (`extract_verdict`
    merges the admitted form), so a lower-case declaration can no longer sit
    in the denominator without counting.
  - Test suite grew 401 → 478 runs / 1676 assertions, including a
    mutation-survivor file distilled from three generative sweeps.
- **`llm_client` SkillSet 0.2.0 — CLI envelope diagnostics preserved.**
  `claude_code_adapter` now picks `model_observed` by output tokens rather
  than hash order, and passes `model_usage`, `api_error_status`,
  `fast_mode_state` and `terminal_reason` through to the response. Four
  model-divergence incidents (a slot requesting opus-4-6 answered by
  haiku-4-5) were undiagnosable because these fields were discarded; the
  divergence itself was confirmed real (the divergent reply cited
  identifiers that exist nowhere in the reviewed code).

## [3.55.0] - 2026-07-27

### Added

- **`project_manager` SkillSet now ships with the gem** (v0.2.0). Previously
  instance-local. Registers projects and work items, answers queries, produces a
  session-start digest with derived dormancy, and records irreversible project
  actions on the attestation chain. Ships a secretary-persona sub-agent under
  `plugin/agents`, so the secretarial disposition runs in its own context under
  any instruction mode rather than replacing the active one.
- **`scripts/l2_scan.py`** — read-only derivation of activity evidence from the
  L2 context store. Reports, per work item, first and last activity, distinct
  records, distinct active days, the interval against the memo's own marker, and
  the most recent nearby record by name. It matches on a document's name, saved
  path and tags — never its body, which measured roughly 25% precision — and it
  claims no attribution: tags name subjects while items name work that remains,
  so one record sits correctly under several items and the output is evidence for
  the operator to judge. Writes nothing.

### Notes

- The operator's own data (the work-item store and the item-to-record mapping)
  stays instance-local under `.kairos/pm/` and is not part of the package.
- Designs: `docs/drafts/project_manager_plugin_projection_draft_v0.7_FROZEN.md`
  (sub-agent and confinement) and
  `docs/drafts/project_manager_l2_derivation_draft_v0.12.md` (derivation).
  Both state that the SkillSet stays instance-local; that is superseded by this
  release on the operator's decision.

## [3.54.3] - 2026-07-27

### multi_llm_review SkillSet 0.5.2 — the cursor reviewer pins its model

The cursor roster entry carried no `model` key, so `cursor_adapter` omitted
`--model` and the reviewer ran on whatever the cursor CLI had as its default. That
default lives in `~/.cursor/cli-config.json`, is operator-editable from the
interactive Cursor client, and had been set to `claude-opus-4-8`.

The roster was therefore dispatching three Anthropic slots out of five — the
orchestrator's own persona team, Opus 4.6 via `claude -p`, and this entry — while
still labelling this one `cursor_composer2.5`. Both properties the roster exists for
were lost at once: provider diversity, which is the reason a five-model roster is
worth its cost, and the correspondence between a recorded `role_label` and the model
that actually answered, without which per-reviewer calibration accumulates against
the wrong name. Neither failure is visible from the review output.

The entry now names `composer-2.5` explicitly, which makes the roster independent of
a setting that is not part of this repository. The comment above it records why the
key is there, so a future edit does not remove it as redundant.

Config files stay operator-owned: an instance whose roster is untouched picks the
pinned model up on upgrade, and an instance that has already tuned its roster keeps
its own and should apply the same pin by hand.

- **`templates/skillsets/multi_llm_review/config/multi_llm_review.yml`**: cursor entry gains `model: composer-2.5`.
- **`templates/skillsets/multi_llm_review/skillset.json`**: 0.5.1 → 0.5.2.

## [3.54.2] - 2026-07-27

### multi_llm_review SkillSet 0.5.1 — so 3.54.1's changes actually propagate

3.54.1 shipped the roster change without bumping the SkillSet's own version, and
`skillset upgrade` is gated strictly on `Gem::Version` comparison. An existing
instance therefore reported `[UNCHANGED] multi_llm_review v0.5.0` and kept its
`lib/` and `tools/` as they were — the shipped changes reached the gem and stopped
there.

Two things were stranded by that. The `orchestrator_model` description is the one
that matters: it now states that the identifier must be passed as a bare ID with a
context suffix such as `[1m]` stripped, because the roster comparison rejects the
suffixed form and the caller then dispatches a subprocess against itself. That is
a behavioural instruction an orchestrating model reads at call time, not a comment.
The dispatcher's per-reviewer effort comment was stranded with it.

Nothing about the fix is new content; this release exists so the previous one is
deliverable. Config files stay operator-owned and are not replaced, so an instance
that has already tuned its roster keeps it across the upgrade.

- **`templates/skillsets/multi_llm_review/skillset.json`**: 0.5.0 → 0.5.1.

Lesson recorded for future SkillSet edits: bumping the gem version is not enough.
A change under `templates/skillsets/<name>/` reaches an existing instance only if
that SkillSet's own `version` also moves.

## [3.54.1] - 2026-07-27

### Fable 5 retired from the multi-LLM review roster

Five consecutive rounds returned nothing substantive from that slot: 85 to 128
characters in 5 to 7 seconds, each an opening sentence with no findings and no
verdict text. A slot that does not produce a review still counts toward the
denominator, so it lowered the achievable numerator without contributing signal —
with six configured reviewers and one permanently silent, `4/6` could not be
reached even when every working reviewer approved.

The roster is now five and the convergence rule is `3/5` (`3/4` after
orchestrator exclusion), keeping the same `ceil(N * 0.6)` majority basis. One
consequence is worth stating: with Opus 5 as orchestrator its own slot is
delegated to the persona team, so the Claude CLI side is Opus 4.6 alone.

Restoring the entry is a config edit plus widening the rule back to a six-reviewer
basis; the retirement rationale is recorded inline where the roster lives.

- **`templates/skillsets/multi_llm_review/config/multi_llm_review.yml`**: entry
  removed, `convergence_rule` and `convergence_rule_after_exclusion` adjusted,
  roster header and the orchestrator-exclusion example updated.
- **`templates/knowledge/multi_llm_review_workflow/`**: identifier list, retirement
  history, and the two-frontier-entry rationale corrected.

Note for operators of an existing instance: `config/` files are operator-owned and
are not replaced on upgrade, so an instance that already ran the six-reviewer
roster keeps it until the config is edited by hand.

## [3.54.0] - 2026-07-26

### SkillSet-declared knowledge becomes reachable

`knowledge_dirs` in `skillset.json` was a declaration nothing read. Knowledge
bundled with a SkillSet was therefore write-only: present on disk, declared in
the manifest, and unreachable by name. Two independent causes, either sufficient
on its own — no core path consumed the field, and `add_external_dir` mutates a
single provider instance during SkillSet load while `knowledge_get` builds a
fresh provider per call, discarding the registration.

Resolution moved from imperative load-time mutation to declarative manifest
reading, which puts `knowledge_dirs` on the same footing as `tool_classes` and
`config_files`: the manifest is what governs. On a representative instance this
takes SkillSet-derived L1 entries from 0 to 23 across 16 SkillSets.

- **`lib/kairos_mcp/knowledge_provider.rb`**: `#initialize` now registers the
  knowledge directories of every *enabled* SkillSet. Opt out with
  `include_skillset_knowledge: false` for a provider scoped strictly to the main
  knowledge dir.
- **`add_external_dir` gains `only:`**. The method takes a *container* of
  entries, while `knowledge_dirs` declares *entry* directories; declared entries
  are grouped by container and passed as `only:`. Without it, registering the
  container would expose undeclared siblings — proximity on disk would become a
  declaration. Knowledge a SkillSet ships without declaring stays invisible.
- **`add_external_dir` is idempotent** by absolute path, so the five SkillSets
  that also register themselves do not produce duplicate `list` entries.
- **Failure is isolated**: a malformed `skillset.json` degrades to "no SkillSet
  knowledge" with a warning on stderr, never to a broken knowledge layer.
- **`templates/skillsets/hestia/skillset.json`**: declares
  `knowledge/hestia_chain_migration`, which shipped undeclared since its
  introduction — the only declared-vs-actual mismatch across all SkillSets, and
  how the undeclared-knowledge case was found.
- **`test_skillset_knowledge_registration.rb`** (new, 15 assertions): retrieval
  by name, `list` source/layer tagging, disabled SkillSets contributing nothing,
  opt-out, idempotency, undeclared siblings staying invisible, and survival of a
  malformed manifest.

### New L1 knowledge

- **`kairoschain_development_pitfalls`**: failure modes that cannot be inferred
  from reading the code being touched — the gem ships only `templates/`, so
  entries under the dev-repo `knowledge/` reach nobody; `.kairos/` resolves
  against the current working directory and silently creates a second data
  directory on a wrong resolution; declared-but-undeclared knowledge; a truthy
  return that is not a success (`PlaceRouter#authenticate!`); and an observed but
  unexplained `instructions_mode` revert after upgrade.
- **`instance_session_protocol`**: the procedural half of an instance's operating
  discipline — session-start calls, layer-state surfacing, continuity, knowledge
  baseline, during-work and session-end tool discipline. Extracted from the
  `masa` instruction mode so norms stay in the mode and the runbook loads on
  demand. Contains no normative content.
- **`hestiachain_meeting_place`** gains § Interaction Policy: the outbound
  redaction / inbound review / per-operation gate checklist, likewise extracted
  from instruction-mode text.

## [3.53.1] - 2026-07-25

### Multi-LLM Review — Opus 5 enters the roster, Opus 4.8 retires (v3.6.2)

Both frontier Claude models (Opus 5, Fable 5) now sit in the reviewer roster at
once. This is not redundancy: whichever one is the session orchestrator matches
`orchestrator_model` and is taken by the default `delegate` strategy as the
persona-team slot, so the other is dispatched as a `claude -p` subprocess. The
Claude side therefore resolves to "orchestrator persona + other frontier model
via CLI + Opus 4.6 via CLI" under either orchestrator, with no per-orchestrator
configuration branch and no dispatcher change.

Opus 4.8 retires by the same succession logic that retired 4.7 in 3.51.2 (the
strictness / systematizing register passes to the direct successor). Roster size
stays 6, so `convergence_rule` (4/6) and `convergence_rule_after_exclusion`
(3/5) are unchanged.

- **`templates/skillsets/multi_llm_review/config/multi_llm_review.yml`**: roster
  is now `claude-opus-5`, `claude-fable-5`, `claude-opus-4-6`, `gpt-5.6-sol`,
  `gpt-5.5`, cursor default. The two frontier entries carry CLI-neutral
  `role_label`s (`claude_cli_opus5`, `claude_cli_fable5`) because either can
  take either path; the delegated one is relabelled `claude_team_<model>` by
  PersonaAssembly at collect.
- **`templates/skillsets/llm_client/lib/llm_client/claude_code_adapter.rb`**:
  `DEFAULT_MODEL` `claude-opus-4-8` -> `claude-opus-5`. Fallback only — roster
  entries always pass an explicit model; the constant exists so an unspecified
  call cannot be auto-routed to Haiku.
- **`templates/knowledge/multi_llm_review_workflow/` v3.6.1 -> v3.6.2**: roster,
  CLI matrix, effort table, and orchestrator self-identification section updated
  for the rotating-frontier arrangement.

Two corrections folded into the same knowledge revision:

- **`--bare` removed from every `claude -p` example.** The flag skips credential
  loading, so the subprocess returns "Not logged in" (established 2026-07-23)
  while the knowledge entry still mandated it. Project-instruction bias is
  suppressed by `review_context: independent` instead.
- **`orchestrator_model` must be the bare model ID.** Opus 5 reports itself as
  `claude-opus-5[1m]`; the roster compares by exact string and PersonaAssembly's
  validator rejects `[`, so passing the raw self-report silently defeats
  self-exclusion and lets the orchestrator review its own output.

Opus 5's reviewer bias profile is uncalibrated — record (a)/(b)/(c) breakdowns
per round in `multi_llm_reviewer_evaluation` until a profile accumulates.

No dispatcher, tool, or schema changes. Existing suite green (multi_llm_review
skillset tests: 249 runs, 0 failures).

## [3.53.0] - 2026-07-24

### SkillSet Web Catalog — anonymous public presentation surface for SkillSet deposits

Adds an anonymous, read-only web catalog for Meeting Place SkillSet deposits
(including certified distillates), closing the presentation gap with the
existing skill catalog: SkillSet deposits were previously reachable only
through the authenticated agent API and had no browser-visible surface.

Design `skillset_web_catalog` v0.3.1 FROZEN (design review 3 rounds, R3 6/6
APPROVE unanimous; implementation review 3 rounds, R3 8/8 APPROVE unanimous).

- **PlaceRouter public-route mechanism (WC-1/WC-2)**: extensions declare
  unauthenticated `/place/web/` routes via `#public_route_prefixes` (the
  capability travels with the extension, so every registration path wires it);
  read-only by construction, dispatched through `#public_call` with no peer
  identity; declarations are recorded and introspectable; the window
  contributes method restriction, per-client rate limiting, and transport
  security headers (CSP `default-src 'none'`, `X-Frame-Options: DENY`,
  `nosniff`).
- **skillset_exchange catalog (WC-3/WC-4/WC-5)**: anonymous `/place/web/skillsets`
  listing + per-deposit detail views. Certificate summary is projected onto the
  CD-2 checkability vocabulary at the deposit crossing (never on the anonymous
  path); provenance is rendered as a co-equal field with three truthful states
  and no ranking/badge/filter keyed on certificate presence (CD-3); depositor
  text is structurally separated and HTML-escaped; per-deposit-instance
  addresses sever withdrawn/replaced listings; `no-store` caching.
- **docker/Caddyfile**: `header_up X-Real-IP {remote_host}` on the meeting-place
  reverse-proxy blocks so the per-client rate limit keys on the real client and
  cannot be spoofed or collapsed to the shared proxy IP.

New test suite `test_skillset_web_catalog.rb` (68 assertions). Exchange
interfaces, storage, and the hestia skill catalog are consumed unchanged.

## [3.51.3] - 2026-07-23

### Multi-LLM Review — knowledge template sync (v3.6.1)

Completes the 3.51.2 roster update: `templates/knowledge/multi_llm_review_workflow/`
is synced to v3.6.1 (gpt-5.6-sol roster). 3.51.2 updated the skillset config
template only, so `kairos-chain upgrade` reported a knowledge conflict against
instances already carrying the v3.6.1 L1 locally. No code change.

## [3.51.2] - 2026-07-23

### Multi-LLM Review — Codex roster update (gpt-5.6-sol)

Template config only, no code change. In
`templates/skillsets/multi_llm_review/config/multi_llm_review.yml`, the Codex
reviewer `gpt-5.4` is retired and replaced by `gpt-5.6-sol`
(`role_label: codex_gpt5.6-sol`). `gpt-5.5` stays as the calibrated anchor
for cross-generation comparison. 5.6-sol's reviewer bias profile is not yet
calibrated — record (a)/(b)/(c) breakdowns per round until a profile
accumulates. Roster size (6) and convergence rules are unchanged. The
matching L1 knowledge `multi_llm_review_workflow` was updated to v3.6.1
(instance-local, chain-recorded).

## [3.51.1] - 2026-07-23

### CLI — `skillset upgrade` transparency log

`kairos-chain skillset upgrade` (both check and `--apply`) now prints a
structured report mirroring `kairos-chain upgrade --apply`, so a no-op run is
visibly a completed check rather than a bare `All SkillSets are up to date.`
one-liner. Every CHECKED SkillSet (an installed one with a gem-template
counterpart) is listed with its status, followed by a summary:

- `[UPGRADE]` / `[UPGRADED]` — version/files changed (changed files listed on
  check), and, on `--apply`, `vFROM -> vTO (N files)`.
- `[UNCHANGED]` — checked, no difference (the case that was previously invisible).
- `[NEW-CORE]` — a core SkillSet not yet installed, installed on `--apply`.
- `[OPTIONAL]` — a non-core new SkillSet, never auto-installed (explicit approval).
- `## Summary` — counts of upgraded/installed, unchanged, and optional.

Display-only: the upgrade decision (`upgrade_check` / `upgrade_apply`) is
unchanged; `core_only: true` behavior for the plain CLI form is preserved.

## [3.51.0] - 2026-07-23

### Agent SkillSet — interruption resilience A-1 + A-2

Addresses the failure mode where the orchestrator's API stalling leaves an
auto-mode agent loop waiting on input: the running MCP server is intact, but
the driver stops, and auto-permission is orthogonal to driver liveness.
Design v0.3.1 FROZEN (design-by-invariant, multi-LLM review 3R converged).

- **A-1 — AdvanceGate** (`lib/agent/advance_gate.rb`): every state-advancing
  `agent_step` call passes through a per-session serialized, atomic, anchored
  gate. INV-A2 (serialized atomic advance via `advance.lock` + tmp-rename
  commit), INV-A3 (anchored at-most-once with a `seq:state:cycle` anchor,
  committed outcomes replay on retry, side-effect intent bracket with
  no-silent-drop), INV-A4 (`next_move` derivable from persisted state),
  INV-A5 (adjudication as a gated judgment). `adjudicate` action added.
  Impl review 4R converged, 49 probes.
- **A-2 — delegated step executor** (`lib/agent/step_delegation.rb`,
  `bin/agent_step_worker.rb`): INV-A1 driver independence. `agent_step` with
  `execution: "delegated"` returns a resumable handle while a detached
  (setsid) worker re-enters the SAME gated `agent_step` under server-side
  ownership — delegate → wait → collect, transplanted from the review
  SkillSet. All correctness inherited from the A-1 gate; the delegation layer
  is coordination/observability only. New `agent_wait` tool; `agent_status`
  surfaces the handle. Impl review 6R converged, 81 probes total.
- Attended real-worker run with a live LLM-bearing step validated
  (2026-07-23, isolated harness): the detached worker bootstrapped the full
  ToolRegistry and ran ORIENT+DECIDE via the claude CLI; liveness, collect,
  and collector-owned teardown all held.
- Native body path unchanged (selectable-off). All prior agent-suite tests
  remain at the main baseline.

## [3.50.0] - 2026-07-23

### Chain Distillation SkillSet — slice 1 (CD-1..CD-6)

New `chain_distillation` SkillSet implementing design v0.5 (review-converged
5/6 APPROVE + persona unanimity): provenance-certified distillation of the
instance chain into distributable SkillSets.

- `cd_distill`: closed-world integer designation (genesis excluded,
  decline-not-coerce), guard-judged distillate and certificate crossings
  (separate, in order, single-encoded presentation), CD-6 constitutive
  record before release (salted sdp-1-style commitments over the distillate
  and the claim core excluding the record citation), content-independent
  pre-assigned certificate identity, attestation-carrier seam
  (`proof_id` = certificate identity), designation-overlap re-issuance
  citation against then-revoked predecessors.
- `cd_verify`: full-citation positive grounding (claim-core commitment
  opening, identity, designation digest, guard policy sha, distillate
  commitment, predecessors, citation block hash) plus chain-identity /
  head-binding checks; pinned checkability-status table with
  both-direction mislabeling fatal; closed claim-core vocabulary at every
  depth; revocation folds into validity.
- `cd_revoke`: identity-keyed chain-wide revocation, closed reason
  vocabulary (`superseded|defective|withdrawn|other`).
- Requires an active confidentiality-guard regime (CD-1: decline, never
  degrade). 60 design-constraint tests incl. production-wiring and
  real-Chain regressions (KAIROS_DATA_DIR-isolated).

### Confidentiality Guard — slice-2 first increment (distillation crossing)

- New `:distillation_outward` crossing class (`cd_release_distillate`,
  `cd_release_certificate`): conjunctive per-destination verdict
  (closed-world `distillation_crossings` profile designation AND content
  classes), outward verdicts recorded pass or deny (CG-4); the general
  outward class stays denied wholesale.
- Certificate-crossing verdict records cite the certificate identity
  (identifier-only, CG-4-compatible).
- Template-layout require-path parity fix in `regime.rb` / `recorder.rb`.
- Guard test suite: 75 design-constraint + regression tests.

## [3.49.1] - 2026-07-22

### CLI fix — `skillset upgrade` messaging for non-core new SkillSets

`kairos-chain skillset upgrade --apply` always runs with `core_only: true`
(the plain CLI form has no way to pass explicit `names`), so a new,
non-core SkillSet (e.g. `confidentiality_guard`, `daemon_runtime`,
`kairos_hook_projector`) was never installed by `--apply`, regardless of
how many times it was run — but the check-mode display mislabeled these as
"files changed" and told the user to run `--apply`, which silently did
nothing for them.

- Detected upgrades are now split into "applicable" (existing-installed
  diffs + core new SkillSets, which `--apply` does handle) and "manual"
  (non-core new SkillSets, which require explicit
  `kairos-chain skillset install <name>`). Both the check-mode listing and
  the post-`--apply` summary report each group accurately.
- Added the missing `upgrade` line to `kairos-chain skillset -h`.

## [3.49.0] - 2026-07-22

### ZK aggregate reproducibility spike (AUD-L4, Phases 1+2) — KairosChain's first genuine zero-knowledge proof

Additive demonstrator in the `synoptis` SkillSet (candidate convention id
`sda-1` if later promoted). Proves, over a public DOI set, that an auditor's
published aggregate (mean reproducibility) is honestly computed from
per-item scores that stay secret — with each hidden score proven in-range
via a genuine zero-knowledge proof. Pure-Ruby secp256k1; no trusted setup;
no new runtime dependency (OpenSSL is a test-only oracle).

- Phase 1 — `ec_group.rb` (hand-rolled prime-order secp256k1, NUMS second
  generator H), `pedersen.rb` (perfectly-hiding commitments, additive
  homomorphism, aggregate opening + Σr-hiding Schnorr proof),
  `aggregate_disclosure.rb` (SDP-2 dual-commitment score binding to rpr-1
  endorsements, DOI-set commitment, mean verification).
- Phase 2 — `range_proof.rb` (`Synoptis::Anchoring::RangeProof`):
  bit-decomposition range proof for s ∈ [0, 7] (3-bit band). Per-bit
  Cramer-Damgård-Schoenmakers '94 Schnorr OR proofs (b ∈ {0,1}) plus the
  reconstruction invariant Σ 2^j·B_j = C; Fiat-Shamir (SHA-256) with
  metadata- and index-bound transcripts. Fail-closed verifier admission
  (closed schema, type-strict vmax/bits, point/scalar canonicality,
  identity rejection) closes range-escape and encoding-malleability.
- CLI: `sda_verify.rb` gains `commit`, `aggregate-verify`,
  `aggregate-schnorr`, `binding`, `doi-set`, `range-verify`,
  `full-audit-verify` (C1 coverage + C3 aggregate + C4 range in one pass).
- Tests: 93 new (52 Phase 1 + 41 Phase 2) incl. the mandatory forgery
  negatives (an out-of-range 32000 score cannot yield an accepting proof);
  scalar-mul cross-validated against OpenSSL. Existing suites unchanged
  (507 total green).
- Design memos under `docs/drafts/`; design and implementation each
  converged through philosophy-briefed multi-LLM review (impl round 2:
  6/6 APPROVE).

## [3.48.0] - 2026-07-22

### Confidentiality Guard SkillSet — slice 1 (CG-1..CG-6)

New `confidentiality_guard` SkillSet implementing design v0.3 (FROZEN,
review-converged). A fail-closed, selectable-off data-confidentiality regime
for enterprise environments. Slice 1 covers inward (L2/L1 write) and
restricted-storage-read surfaces; outward crossings and unmapped
resource-scheme reads are denied wholesale under the CG-1 coverage clause.

- `lib/confidentiality_guard/regime.rb`: regime lifecycle + tool-surface
  interception via a `ToolRegistry` gate (verdict precedes effect, CG-2).
  Activation is environment-level (`KAIROS_CONFIDENTIALITY_GUARD` env >
  config), read at load time via the skillset `activation_hook` (independent
  of tool instantiation) with an eager `cg_status` belt-and-suspenders call;
  policy pinned at activation; activation AND cessation recorded; gate
  registered only after the regime is active (no fail-open window).
- `policy.rb`: pinned, content-addressed policy profile; `File.realpath`-
  matching path resolution (symlink- and `..`-safe, parity with the
  external-tools readers). `surfaces.rb`: crossing classification with a
  release-gated enrollment manifest. `verdict.rb`: deterministic LLM-free
  conjunctive verdict (designation closed-world + content detection),
  versioned verdict basis. `recorder.rb`: constitutive chain records bound
  by salted commitments (sdp-1-aligned), never containing content; read
  records carry the designation id, not the raw path. `canon.rb`: shared
  canonical serialization faithful to false/nil and mixed string/symbol keys.
- `tools/cg_status.rb`: read-only regime-state tool (CG-1).
- 67 design-constraint + regression tests (`test/test_cg_guard.rb`); 75 as of the chain_distillation guard slice-2 first increment (distillation crossing).

Core (minimal, guard-enabling): `tool_registry.rb` adds `FailClosedError`
(re-raised by the loader, never swallowed), per-skillset isolated loading,
and fail-closed `activation_hook` invocation; `skillset.rb` adds the
`activation_hook` accessor. Impl review: 3 rounds with executable-probe
personas; every deployment-grounded finding (enabled-but-unguarded start,
copy source-read bypass, path-resolution parity, symlink+`..` bypass, loader
fail-closed) resolved.

## [3.47.0] - 2026-07-22

### Synoptis — selective disclosure sdp-1 (AUD-L4 slice 1)

Implements AUD-L4 design v0.3 (SDP-1..5, FROZEN, review-converged) slice 1
in the synoptis SkillSet. All additive: sdp-1 builds on khab-1/map-1/rpr-1
exactly as each prior slice built on its predecessors; no pre-existing file
changed.

- `conventions/sdp-1.md`: content-addressed selective-disclosure convention —
  hash-based salted field-level disclosure (content-blinding: field values
  hidden, record digest / field names / count public; the ZK membership
  family is disclosed as out of scope for a later convention). Field
  commitments (one salted digest per field, total coverage, `sdp-1/field`
  domain separation), convention-determined disclosure profile (closed
  schema; predicate + opened set + currency, `format` always opened),
  presentation (closed schema per shape), three predicates
  (typed-existence / claimed-verdict / conforming-verdict with foreignness,
  anterior-tolerance assessment, and sibling-aware tolerance-target
  coherence inside the checked predicate), extent-bounded currency scan
  (issuer rule, residues disclosed unconditionally), computational
  hiding/soundness base stated (no trusted setup).
- `selective_disclosure.rb`: build/parse/verify for field commitments,
  profile, presentation (refuse-not-coerce, canonical-serialization
  equality everywhere); signature verification from the record DIGEST alone
  via the unchanged map-1 §1.1 attestation signature — blinded verdicts
  without record content; conforming-verdict refuses (never degrades) when
  operator credential or rpr-1 §2.1 assessment material is missing;
  currency scan with unestablished-vs-unretracted discipline.
- `bin/sdp_verify.rb`: offline verifier (commit / binding / presentation /
  profile / currency / convention), exit-code discipline (0/1/2), strict
  intake (delete_suffix, canonical numerals).
- `test/test_sdp_disclosure.rb`: 61 design-constraint assertions
  (SDP-1..5), including crafted-record shape refusal, verdict-vocabulary
  closure, sibling-target coherence (rpr-1 §2.1 pooling agreement),
  hiding of withheld values across artifacts and error paths, and
  khab/map/rpr non-interference (37/75/76/88 regression green).

Implementation review: 3 rounds, R3 4/6 APPROVE + executable-probe
personas 2/2, zero remaining P0/P1 (dispositions in docs/drafts/).

## [3.46.0] - 2026-07-22

### Synoptis — reproduction endorsement rpr-1 (AUD-L3 slice 1)

Implements AUD-L3 design v0.4 (RPR-1..5, review-converged) slice 1 in the
synoptis SkillSet. All additive: rpr-1 builds on map-1/khab-1 exactly as
map-1 built on khab-1; no pre-existing file changed.

- `conventions/rpr-1.md`: content-addressed reproduction-endorsement
  convention — re-execution target (inputs/environment/pipeline/output
  digests; the first three form the committed computation identification,
  output excluded), target-bound result-free tolerance declaration
  (bit-identity at rpr-1), reproduction endorsement carrying the adjudicated
  verdict (reproduced / not-reproduced) and its adjudication mode
  (hand / procedure), declaration-set assessment (order-independent, sibling
  targets pooled by computation identification, residue disclosed), map-1 §3
  retraction reused unchanged.
- `reproduction.rb`: build/parse/digest for target, tolerance, endorsement
  (closed schemas, canonical-serialization equality, refuse-not-coerce);
  endorsement signing/verification via the unchanged map-1 §1.1 attestation
  signature (ChainCredential); foreignness conformance check (RPR-4);
  declaration-set assessment reporting invoked commitment (earliest
  anterior), posterior commitments, digest-tiebroken rank, distinct-digest
  multiplicity, and unresolved-equivalence residue.
- `bin/rpr_verify.rb`: offline auditor verifier (target / tolerance /
  endorsement / assess / convention). Strict intake (at most one trailing
  LF via delete_suffix — CRLF refused), canonical base-10 numerals only,
  exit-code discipline (0 verified/report, 1 rejected, 2 unresolvable),
  RPR-1/RPR-4 condition disclosure in output.
- `test/test_rpr_reproduction.rb`: 37 design-constraint assertions
  (RPR-1..5), including presentation-order independence of the assessment
  and rank, CRLF/padding refusal, and map-1 non-interference (75/75
  regression green).

Implementation review: 3 rounds, R3 5/5 APPROVE, zero remaining P0/P1
(executable-probe personas; dispositions in docs/drafts/).

## [3.45.0] - 2026-07-21

### Synoptis — mutual anchoring protocol MAP-1..4 (map-1, AUD-L2)

Implements AUD-L2 design v0.5 (FROZEN) slice 1 in the synoptis SkillSet:

- `conventions/map-1.md`: content-addressed mutual-anchoring convention
  (chain identity credential, typed attestation vocabulary, succession
  records, declared anchoring rule, changeover event). Builds on khab-1
  without modifying it.
- `chain_credential.rb`: Ed25519 self-authenticating chain identity
  credential — verification needs no registry and no network.
- `succession.rb`: succession governance (earliest non-retracted designation
  governs; at-or-before changeover boundary; issuer-only retraction;
  retract-and-redesignate trails surfaced in the contested register).
- `anchoring_rule.rb`: result-free declared anchoring rule (closed schema)
  with a coverage checker that reports and never enforces.
- `attestation_types.rb`: MAP-4 vocabulary intake validation and anchor-log
  retraction coherence (issuer = depositor at map-1, disclosed deferral).
- `entry.rb` / `log.rb` / `write_path.rb`: additive `attestation_type` on
  newly appended entries only (AHM-4 byte-invariance preserved).
- `bin/map_verify.rb`: standalone offline verifier (credential, attestation,
  succession, coverage, pair, retraction subcommands).
- `test/test_map_anchoring.rb`: 75 design-constraint tests.

Design review converged R5 5/6 APPROVE; implementation review converged
R4 5/5 APPROVE with zero residual P0/P1. The inaugural mutual anchor with a
second, independently operated HestiaChain instance is deliberately pending.

## [3.42.2] - 2026-07-14

### Knowledge — loop_engineering_patterns §B: Model/Effort budget allocation

Extended the `loop_engineering_patterns` L1 entry (0.3 → 0.4) with a §B
design-craft note distilled from Anthropic's *Model and Effort in Claude Code*
post:

- Model (intelligence ceiling) and effort (per-request thoroughness) are
  distinct levers; raise model when logic/knowledge is the wall, raise effort
  when the loop skips steps.
- Because a loop compounds turns, uniform high effort multiplies latency —
  concentrate high effort on the verify/judgment/decision gates, keep mechanical
  dispatch turns low.
- The lever is the *orchestrator's*; a worker in a separate process (hermes body
  subprocess, `agent`-skillset step) carries its own config and is unaffected.
- KairosChain delta: the non-bypassable gates (Prop 10 consent/audit floor,
  INV-5 layer guard, verdict track) are where effort must not be cut — a stop
  there is an irreversible Kairos moment (Prop 5), not a throughput step.

Added the `effort-allocation` tag and a "high/low effort for a long run?"
entry-point line. No code or behavior change.

## [3.42.1] - 2026-07-14

### Fixed — SectionWriter auto-chunk completeness & duplicate tail

Two follow-ups to the v3.42.0 auto-chunk on output-uncapped providers
(e.g. the `claude_code` CLI):

- **Completeness.** v3.42.0 added a per-chunk "rewrite ONLY these paragraphs"
  bound to avoid a trailing duplicate. On `claude_code` that bound backfired —
  the model under-produced and dropped the section tail, leaving long sections
  incomplete. Removed the bound.
- **Duplicate tail (provider-agnostic).** Some providers "finish the section"
  from the first chunk; the remaining passes then appended duplicate content.
  `SectionWriter` now stops chunking once the assembled output already covers
  ~the whole source (`section_complete_fraction`, default 0.85). Providers that
  rewrite each chunk faithfully (e.g. API adapters, where `max_tokens` is
  honoured) never trip this and still run every chunk. Net: a single clean,
  complete section on both provider kinds. `chunks` in the result now reports
  the number of passes actually run.

## [3.42.0] - 2026-07-14

### Fixed / Improved — agent SkillSet self-drive on long document sections

Surfaced while running the governed agent OODA loop on a long Japanese
naturalisation task. Four independent limitations:

- **`document_authoring` context truncation (root cause).** `write_section`
  handed the assembler a 4000-char `max_chars_per_source` cap, so long
  `context_sources` were silently cut before generation. Raised the default to
  500 000 (total 1 000 000); `SectionWriter` now bounds output size itself.
- **`SectionWriter` output completeness.** `llm_call` was invoked without
  `max_tokens`, so API providers truncated long sections at the ~4096 default —
  now sized from context length. Providers without an output-length knob (e.g.
  the `claude_code` CLI) are handled by **auto-chunking** the context at
  paragraph boundaries (`section_chunk_target_chars`, default 3000) with a
  bounded per-chunk instruction. `word_count` is now language-aware (character
  count for JA/ZH/KO); a `char_count` field was added.
- **Non-deterministic risk gate.** `Autonomos::Mandate.risk_exceeds_budget?`
  used the DECIDE model's self-assigned per-step `risk`, so identical read-only
  work gated inconsistently. Added a deterministic tool→risk map (`TOOL_RISK`),
  authoritative for known tools (read-only ⇒ low, shell/destructive ⇒ high).
- **DECIDE instruction drift & file reads.** The DECIDE prompt now (1) steers
  disk reads to `safe_file_read` instead of `resource_read` with a `file://`
  URI, and (2) requires verbatim pass-through of caller-supplied instructions
  to sub-tools (no paraphrasing / re-scoping).

Existing installs: run `system_upgrade` to pull the `external_tools` SkillSet
(ships `safe_file_read`) into the runtime.

## [3.41.1] - 2026-07-13

### Fixed — Meeting Place Caddy healthcheck false-negative (deployment)

The production `docker-compose.prod.yml` Caddy healthcheck probed
`http://localhost:2019/config/`. Inside the `caddy:2-alpine` container
`localhost` resolves to IPv6 `::1` first (both `127.0.0.1 localhost` and
`::1 localhost` are in `/etc/hosts`), but the Caddy admin API binds IPv4
`127.0.0.1` only — so the probe got connection-refused and the container was
perpetually reported `unhealthy` while actually serving fine. Pinned the probe
to `http://127.0.0.1:2019/config/`. Deployment-only change; no gem code affected.

## [3.41.0] - 2026-07-11

### Added — Agent SkillSet guard track Slice 2: native executor body (selectable-off)

A native, instance-authored executor substrate for the agent SkillSet's
delegated act route, discharging AGT-8 of the guard track. It coexists with the
current Claude Code CLI substrate behind one dispatch contract (boundary-owned
selection); it ships **selectable-off** (`agent_execute.substrate: cli`, and the
guard itself defaults off in the gem template) and carries no act until its
acceptance probes are green in an attended run. Substrate substitution only —
no parent invariant (AGT-1..7) is added, weakened, or re-interpreted.

- **`Agent::Staging` (NB-2)** — stages the whole executable closure (body + the
  eligible direct-HTTP adapters + vendored `faraday`) into a read-only region
  outside the work area, pinned by one content address and re-verified before
  launch. A symlink in the staged tree, or a load resolving outside the pinned
  region (RubyGems disabled + restricted load path), halts fail-closed.
- **`Agent::Mediator` (NB-4)** — a boundary-side loopback forward proxy that
  scopes egress by destination hostname and re-decides on every hop; the SBPL
  profile denies all network except the mediator port, making it the sole
  egress path. Excluded transports (subprocess-CLI adapters, bedrock) are not
  staged, so they cannot load.
- **`Agent::NativeBody::{Main,ToolLayer,ModelClient,SpendMeter}` (NB-1/3/5)** —
  a separate confined process: value-only stdin intake, a load-bearing tool
  layer over the granted surface (work-area-confined), staged HTTP-transport
  model access with the provider credential env-windowed to the adapter call
  only, and fail-closed ceilings — the per-call spend bound pre-estimates on the
  prompt's **byte** length (a sound upper bound for byte-level BPE) across input
  and output, and missing usage halts.
- **`Confinement` / `AgentExecute`** — `native_body_profile` (egress-scoped) with
  a self-sound `egress_scoped?` predicate; `execute_confined_native` reuses the
  Slice 1 scratch geometry, manifest, and verdict-gated merge; the per-cycle
  record now persists which executable carried the act (closure digest beside
  the spec hash).

Reviewed via a 3-round execution-grounded multi-LLM implementation review
(R1 found 7 genuine defects, R2 found 2, R3 found 1 — all fixed; the byte-based
spend bound independently confirmed with a real tokenizer). 97/97 native-body
probes plus the full Slice 1 guard suite pass. Guard and native substrate both
remain off by default.

## [3.40.0] - 2026-07-06

### Added — Optional built-in TLS/HTTPS for the HTTP transport

Opt-in TLS termination for the Puma-based MCP HTTP server, so a self-hosted
instance can be reached securely over the network without a reverse proxy.
Encryption is delegated to Puma/OpenSSL (Prop 2: transport is execution
substrate); KairosChain only selects the bind scheme and can generate a
self-signed certificate for single-operator use. Default remains plain HTTP
(backward compatible).

- **`TlsConfig`** — `tcp://` vs `ssl://` bind selection, fail-closed validation
  (exists + readable + valid PEM + cert/key pair match), IPv6 host bracketing,
  certificate-expiry reporting.
- **`TlsCertGenerator`** — self-signed leaf certificate via the OpenSSL stdlib:
  `CA:FALSE`, `keyUsage` + `extendedKeyUsage=serverAuth`, SAN built from a host
  list (loopback + system hostname + config host + `--cert-host`), positive
  serial, atomic `0600` private-key write.
- **`HttpServer`** — `--tls` bind, startup certificate-expiry warning, and
  fail-closed refusal to start an unauthenticated endpoint on a network-reachable
  bind (override with `KAIROS_ALLOW_OPEN_ENDPOINT=1`).
- **CLI** — `--tls`, `--gen-cert`, `--cert-host`; `--init-admin` sample URL
  scheme resolved from config + flag.
- **Config** — `http.tls` block (default disabled).
- **Docs** — `kairoschain_setup` knowledge (en/jp) documents built-in TLS
  (Option A) alongside the reverse-proxy path (Option B).

Reviewed via a 2-round multi-LLM review (R1 raised 3 P1 + P2s; R2 verified all
resolved). 36/36 HTTP tests pass; verified end-to-end with a real
certificate-verified HTTPS handshake and the fail-closed guard matrix.

## [3.39.0] - 2026-07-05

### Added — L1 `multi_llm_review_workflow` v3.5 → v3.6: Step 0.25 Unknowns Pass

Adds a pre-draft unknown-discovery discipline to the multi-LLM review workflow,
adapted from Thariq Shihipar's "A Field Guide to Fable: Finding Your Unknowns"
(2026-07-03), techniques ① blindspot pass and ③ one-question-at-a-time interview.
Bundled L1 knowledge only — no code paths changed.

- **Step 0.25 (pre-draft, qualifying reviews only)**: before drafting a design or
  knowledge/documentation artifact routed to full multi-LLM review, the orchestrator
  enumerates its blind-spot questions (without self-answering) and interviews the human
  one question at a time, then triages every surfaced unknown to Resolved / Declared /
  Draft-deferred. Moves unknown discovery from the expensive channel (review rounds) to
  the cheap channel (pre-draft dialogue).
- **Five invariants INV-U1–U5**: front-load gate (no dispatch before the pass);
  human gate (no orchestrator self-answering); constitutive recording (unconditional L2
  record, incl. zero-result); bounded demotion of declared unknowns (provenance bound +
  inverted default, closing a laundering channel); human-only classification authority.
- **Unattended (autonomous loop) clause**: fail-closed — every surfaced unknown is
  judgment-shaped by default and stops the run; only a human-authored mandate may
  pre-classify categories as non-judgment-shaped, and unattended declarations gain no
  reviewer-demotion power until human-ratified. Mandate expressiveness, ratification
  protocol, and the pending-question queue are deferred to the Autonomous Growth Loop
  guard track.
- Three-location L1 sync (instance `.kairos/knowledge/`, gem `knowledge/`, gem
  `templates/knowledge/`); change recorded to blockchain (hash a74a11b7…). One-line
  cross-reference added to `design_to_implementation_workflow`.
- Designed via its own 3-round self-referential multi-LLM review (R1 REVISE 2/6 →
  R2 REVISE 2/6 → R3 4/6 APPROVE; design record
  `docs/drafts/multi_llm_review_unknowns_pass_v0.3.1_FROZEN.md`).

## [3.38.0] - 2026-07-05

### Added — Synoptis L2 attestation: ACT-5 trigger sources + scan CLI (Slice 3b/3c)

Makes the ACT-5 trigger point distinguishable and invocable from a session-end
Stop hook, so firing + trigger-record logging can be guaranteed rather than relying
on the orchestrator remembering to run the tool.

- **Trigger source (3b)**: `l2_attestation_scan` gains a `trigger_source` argument
  (`manual` / `orchestrator_session_end` / `session_end_hook`), recorded in the trigger
  record (`AttestationChain#append_trigger(source:)`). ACT-5's "at least one defined
  trigger point" is now distinguishable in the operational log, and the tool documents
  its two auto-firing paths (orchestrator-at-session-end for delivery+approval; Stop hook
  for a mechanical liveness guarantee).
- **Scan CLI (3c)**: new `kairos-chain attestation scan [--session SID] [--source SRC]
  [--data-dir DIR]`. It loads the constitutive criterion, proposes a session's
  judgment-bearing contexts, and appends a trigger record — propose-only, never attests
  (ACT-1 keeps attestation human-approved through the MCP tool). This is the shell
  entry point a session-end Stop hook calls. Verified end-to-end.

The two firing mechanisms are complementary: the orchestrator convention delivers
proposals to a present human for approval; the Stop hook guarantees the trigger fires
and is logged even when the orchestrator does not. The settings.json Stop-hook wiring is
a per-project harness step (not shipped in the gem). 17 Slice-3 unit tests green (incl.
trigger-source); Slices 1 (35) and 2 (25) unchanged.

## [3.37.0] - 2026-07-05

### Added — Synoptis L2 attestation: semantic criterion + snapshot (Slice 3a)

Matures the ACT-2 selection criterion and adds the optional content snapshot
(§Kinds), without embedding an LLM call inside the tool (selective-survival: the
in-Ruby LLM scoring is deferred until the frontmatter criterion is observed to be
insufficient).

- **Semantic layer (ACT-2)**: `l2_attestation_scan` now attaches a bounded content
  `preview` to each proposal and surfaces a `rubric` (config `semantic_rubric`). The
  orchestrator applies the rubric to the previews to decide which frontmatter-filtered
  candidates to propose to the human — the LLM-semantic judgment lives in the
  orchestrator, not in the tool. The criterion stays inspectable and revisable by
  editing config (`judgment_types`, `semantic_rubric`, `preview_chars`).
- **Snapshot (§Kinds optional)**: `l2_attestation_commit(embed_snapshot: true)` embeds
  the subject's current content in the entry, so audits needing the original wording
  have it (LED-2a preserves it). The snapshot's SHA256 equals the entry digest, so it is
  self-verifying. Bounded by `max_snapshot_bytes` (default 256KB); oversize content is
  refused (`snapshot_too_large`) rather than truncated.
- `SubjectRef` gains `content_text` / `content_preview`.

Deferred (until observed need): in-Ruby `llm_client` scoring of candidates; session-end
auto-firing of the trigger (ACT-5 liveness is currently satisfied by explicit/orchestrator
scan). 12 Slice-3 unit tests + 4 tool integration tests green; Slices 1 (35) and 2 (25)
unchanged.

## [3.36.0] - 2026-07-05

### Added — Synoptis L2 attestation: supersession + revocation (Slice 2)

Records the rewrite/withdrawal lifecycle of a constitutive attestation by appending,
never editing (the bank-ledger correction model). Completes §Kinds' two attestation-
ledger entry kinds and satisfies LED-2b (lineage) and ACT-3 (approval binding).

- **Supersession**: a re-attestation of an already-attested subject is now a
  supersession — `l2_attestation_commit` auto-derives the current head and commits its
  entry_id as `target_ref` (ContentAttestationEntry gains `target_ref`). The first
  attestation about a subject carries none.
- **Revocation-withdrawal**: new `RevocationWithdrawalEntry` kind (commits subject +
  target_ref + moment, no digest/content) and a new `l2_attestation_revoke` tool. It
  appends a withdrawal of the subject's current head; like any ledger entry it requires
  human approval (ACT-1) and is itself append-only, so "claimed then withdrawn" survives.
- **ACT-3 binding**: the commit/revoke proposal returns the digest and the target it
  would act on; the approving call echoes them as `expected_digest` /
  `expected_target_ref`. If the live content changed (digest_mismatch) or the head moved
  (target_moved) between proposal and approval, the append is refused, not silent.
- **Fold**: `AttestationChain#current_head` / `current_state` fold a subject's entries
  (first → supersessions → withdrawals) into a status (none/attested/withdrawn); a new
  read-only `l2_attestation_view` tool surfaces it. Fold ordering rule fixed per §11: a
  revocation clears the head only when it targets the current head.

Synoptis's trust engine (duplicate hard-reject, TTL, revocation store) is untouched —
the constitutive ledger is a separate chain, so re-attest-as-supersession is native and
no reconciliation was needed. 25 Slice-2 unit tests + 14 tool integration tests green;
Slice 1 (35) unchanged.

## [3.35.1] - 2026-07-05

### Fixed — Synoptis L2 attestation: frontmatter parsing dropped all proposals

`l2_attestation_scan` surfaced zero proposals against real L2 contexts because
`SubjectRef.extract_frontmatter` used `YAML.safe_load` without permitting `Date`:
a `date:` field (present in every real context's frontmatter) raised
`Psych::DisallowedClass`, which was rescued to `nil`, so the `type` was never read
and no context matched the criterion. Caught by live end-to-end verification, not
by unit tests (whose fixtures lacked a `date:` field). Fix permits `[Date, Time]`
and adds a regex fallback for the single `type` scalar so the criterion is robust
against any frontmatter YAML that `safe_load` rejects. Unit fixtures now carry a
`date:` field to guard the regression.

## [3.35.0] - 2026-07-05

### Added — Synoptis: L2 constitutive attestation (Slice 1)

First slice of the L2 attestation capability (design v0.9 FROZEN, 6/6 unanimous),
extending the Synoptis SkillSet. Enters selected L2 judgments into a dedicated
append-only attestation ledger — a dated line stating "at moment T, subject X had
digest D" — with a propose-only activation policy so entries actually get made
(the system proposes; the human approves).

New constitutive module (siblings to the trust engine; the existing attestation
engine, verifier, revocation manager, and trust scorer are untouched):
`constitutive/{content_attestation_entry,subject_ref,attestation_chain,proposal_criterion}`.

Three tools: `l2_attestation_scan` (ACT-5+ACT-2: actively proposes a session's
judgment-bearing contexts — frontmatter type handoff/decision/debrief — and logs a
trigger record), `l2_attestation_commit` (ACT-1: `approved: true` two-call human
gate appends one content-attestation `(subject, digest, moment)`; digest = SHA256
of the subject's persisted bytes), `l2_attestation_decline` (ACT-4: content-free
decline record).

Two dedicated append-only stores on Synoptis's FileRegistry chain machinery,
neither the Meta Ledger (LED-5): `l2_attestation.jsonl` (human-approved) and
`l2_operational_log.jsonl` (telemetry). FileRegistry gains additive generic
`append`/`read`; no existing behaviour changed. Posture is flat — workflow-level
human approval, no cryptographic consent signal, never exceeding the L0/L1 posture
(LED-6).

Invariants satisfied this slice: LED-1, LED-2a, LED-3, LED-5, ACT-1, ACT-2 (simple
frontmatter criterion, revisable), ACT-4, ACT-5. Deferred to later slices: LED-2b
(lineage/supersession), LED-6 (anchoring), ACT-3 (approval-to-digest binding).
35 unit tests (`test_l2_constitutive_slice1.rb`) green.

## [3.34.0] - 2026-07-03

### Added — L1 knowledge (dev repo): loop_validation

New L1 knowledge entry `loop_validation` (v0.4), the mechanical loop-verdict
methodology distilled from the Autonomous Growth Loop governance design
(FROZEN v0.3.1, 3-round multi-LLM review) and its slice-1 implementation.
Body-agnostic reference engine (`scripts/kairos_verdict.py`, fail-closed, no
LLM), example spec, and an instance-local hermes body adapter appendix.
Realizes candidate A of the loop-engineering keystone analysis. Frozen at
v0.4 after 3 multi-LLM review rounds (6/6 unanimous R3); R1 caught a real
engine crash on malformed specs (execution-verified), R2 caught a wrapper
constant-key breach and a reason-taxonomy desync.

Scoped to `knowledge/` (dev repo) only this release — NOT promoted to
`templates/` (user distribution) because the hermes adapter appendix carries
instance-local absolute paths. Promotion to `templates/` awaits proven use
and path placeholder-izing.

### Design (docs, not gem): Autonomous Growth Loop governance v0.3.1 FROZEN

10 governance invariants for an unattended growth loop (evidence-grounded
fail-closed verdict, dual stop floor, norm-change asymmetry, human-authored
run mandate grounded at the human per Prop 9, execution-events-as-attestation
vs Meta-Ledger-for-capability-changes). Design artifact under `docs/drafts/`.

## [3.33.0] - 2026-07-03

### Added — L1 knowledge: loop_engineering_patterns

New gem-bundled L1 knowledge entry `loop_engineering_patterns` (v0.3), sibling
of `skill_authoring_patterns` (same distill-an-Anthropic-post-through-layers
method). Distills Claude Code's "Getting Started with Loops" into: §A four loop
types (two axes: trigger × human presence), §B universal loop-design craft,
§C KairosChain layer placement (harness vs gem/SkillSet) plus the cross-cutting
Prop 10 procedural-floor reading that the source omits. Source text is not
redistributed; a facts-only provenance pointer lives in `references/`.

- Shipped to both `knowledge/` and `templates/knowledge/` (mirrors sibling).
- `skill_authoring_patterns` Related gains a reciprocal sibling link.
- Frozen after 2 multi-LLM review rounds (6-reviewer roster, delegate strategy).
  R1 caught one genuine (a) factual error (`confidence_exit_threshold` wrongly
  described as unwired — it is wired at agent_step.rb Gate 7) and one overstated
  mechanism status; R2 narrowed to wording-precision findings, resolved in v0.3.

## [3.32.0] - 2026-07-03

### Added — multi-host SkillSet projection (Codex + OpenCode)

`PluginProjector` gains a `HostProfile` abstraction so projection targets Codex
CLI and OpenCode in addition to Claude Code. Claude behavior is unchanged
(byte-compatible; `projection_manifest.json` keeps its legacy name).

- Instruction mode: `AGENTS.md` with the mode body inlined for codex/opencode
  (they do not resolve Claude's `@`-import); `CLAUDE.md` `@`-import for claude.
- Codex: `.codex/skills`, `.codex/agents`, `.codex/hooks.json` (merge-preserving
  user hooks via `_projected_by` tags; re-projection hook commands carry
  `--host codex`). Codex reads `<repo>/.codex/hooks.json` natively — no TOML.
- OpenCode: reuses `.claude/skills/` (Claude co-use assumption), converts agents
  to `.opencode/agent/` frontmatter; hooks skipped (OpenCode hooks are JS plugins).
- CLI `kairos-chain mode` and `kairos-plugin-project` gain
  `--host claude|codex|opencode`; MCP tool `plugin_project` gains a `host` param.
  Per-host manifest slots so hosts coexist.
- Hardened via multi-LLM implementation review (codex/claude/cursor, all
  APPROVE-WITH-CHANGES, 0 P0): hooks merge-preserve, agent-conversion Hash guard
  and list-form `disallowedTools`, separator-boundary path containment, live-file
  region status, malformed `.codex/hooks.json` normalization. 111 projector tests.

### Added — codex mcp-server reviewer backend (opt-in)

`CodexMcpAdapter` drives Codex via `codex mcp-server` (stdio JSON-RPC, one-shot,
read-only sandbox) as an alternative to the `codex exec` CLI adapter. A codex
reviewer opts in with `backend: mcp` (default stays CLI, backward compatible);
the backend switch is wired through `llm_call`, `call_router`, and the
multi_llm_review dispatcher. A/B against the CLI path showed parity (same
verdict, comparable latency).

## [3.31.0] - 2026-06-11

### Changed — multi_llm_review roster: Fable 5 + Opus 4.6/4.8 (6 reviewers)

Default reviewer roster updated for the Fable 5 / Opus 4.8 model generation:

- Orchestrator/team slot: `claude-fable-5` (`claude_team_fable5`) replaces
  Opus 4.7. Opus 4.8 added as a second subprocess CLI reviewer
  (`claude_cli_opus4.8`) alongside Opus 4.6, which is retained for its
  documented complementary bias (ambiguity-preserving, self-reference-friendly).
  4.7 retired: its register is covered by 4.8 and Fable 5.
- Convergence rules: `4/6 APPROVE` full roster, `3/5 APPROVE` after
  orchestrator exclusion ("exclude" strategy only — "subprocess" keeps the
  full roster; "delegate" re-adds the slot at collect, so 4/6 governs there).
- `timeout_seconds` raised 300 → 600 (live 6-roster run measured 381s
  wall-clock with `max_concurrent: 2`).
- Validated by a 2-round self-referential review of the workflow L1 with the
  new roster itself (R1 REVISE → fixes → R2 with 4.6/4.8/codex-5.4 APPROVE,
  including a code-grounded Cursor correction of the exclusion semantics).

### Changed — `multi_llm_review_workflow` L1 v3.5

- All roster-dependent sections updated (pre-flight checklist, CLI tool
  matrix, convergence rules, orchestrator self-identification, orchestration
  template, LLM identifiers). Claude CLI 4.6/4.8 rows verified live 2026-06-10.
- Effort escalation paragraph scoped to coding/design sub-agents and the
  revision phase (reviewers stay at default per the 2026-04-29 policy).

### Fixed — `knowledge_update` size guidance

- Removed the "~2 KB MCP stdio limit" warning from the tool description and
  nil-content diagnostic: two ~40 KB updates succeeded over stdio on
  2026-06-10/11. The old figure generalized a single unreproduced
  nil-content incident; the nil-content detection itself is retained.

## [3.30.0] - 2026-06-08

### Added — `dream_digest`: derived narrative view over L2/L1 fragments (dream SkillSet v0.3.0)

A new `dream_digest` tool in the `dream` SkillSet, providing `narrative_digest`.
Inspired by OpenAI ChatGPT "Dreaming" memory, but inverted to KairosChain
principles: synthesis is adopted while the synthesized result is demoted from a
source of truth to a regenerable DERIVED view that sits beside the immutable
fragments — never an overwrite, never authoritative (Prop 5 + Knowledge Ethos).

- Modes: `package` (content-addressed snapshot + contradiction-preserving
  directive), `write` (persist LLM content with provenance), `read` (with
  staleness annotations), `list`, `sweep` (staleness + age health, schedulable),
  `refresh` (faithful regeneration package from recorded provenance).
- `from_tag` wiring: resolves the citable universe (the snapshot input) from a
  tag, connecting `dream_scan` detection to digest generation.
- Design frozen after 3 multi-LLM design rounds (10 invariants); implementation
  hardened across 3 implementation-review rounds (path-traversal confinement,
  slug-collision guard, per-topic write lock, provenance re-derivation at write,
  symlink-resolving confinement, fail-closed access bound).
- Tests: `test_dream_digest.rb` (74), `test_dream_digest_live.rb` (11 wiring).

### Changed — `multi_llm_reviewer_evaluation` v1.5

- Added "Review-Loop Operation Observations": (1) a SKIPped strict reviewer is a
  coverage hole, not a pass; (2) treadmill vs healthy narrowing via per-round
  (a)/(b)/(c) classification + a pre-committed freeze criterion.

## [3.29.6] - 2026-06-05

### Changed — `skill_authoring_patterns` readability + structure (v1.4)

- Source citation is now a direct URL link to Anthropic's post (was a bare
  local reference path); the local reference remains as a provenance / facts
  index pointer.
- §A nine categories are itemized as a numbered list with one-line glosses
  (was a flat inline string).
- §C ("KairosChain extension") translated from Japanese to English for
  consistency with §A/§B (entry is LLM-primary).
- Added a "When to reference this entry" section: when to open it (authoring,
  classifying, layer placement, mis-trigger, positioning) and which sibling
  skill to use instead (lifecycle, quality gates, scaffolding mechanics).

## [3.29.5] - 2026-06-05

### Changed — `skill_authoring_patterns` ships a source pointer, not the article full text

The provenance reference `references/anthropic_skills_lessons_2026-06-03.md` no
longer embeds the full text of Anthropic's article (copyright — not redistributed
in the gem). It now carries the source URL, attribution, and a facts-only index
(category names, lesson names), pointing to the canonical URL. A full archived
copy is kept out-of-distribution at `log/anthropic_skills_lessons_2026-06-03.md`
(not listed in the gemspec, so it never ships). Knowledge entry bumped to v1.3.

## [3.29.4] - 2026-06-05

### Added — `skill_authoring_patterns` L1 knowledge (Anthropic skills lessons, internalized)

New L1 knowledge entry distilling Anthropic's official post "Lessons from Building
Claude Code: How We Use Skills" (Thariq Shihipar, 2026-06-03): the nine skill
categories (§A) and authoring craft (§B), re-read through KairosChain's layer
model and extended (§C) with the norm-skill and meta-skill categories the source
structurally omits — Anthropic locates norms/philosophy in the model/core, while
KairosChain expresses them as skills via structural self-referentiality. Ships in
`templates/knowledge/skill_authoring_patterns/` with provenance references
(archived source, SkillSet→category map, design dialogue).

### Changed — `skillset_creator` scaffold seeds a Gotchas section

`scaffold_generator.rb` knowledge skeleton now emits a `## Gotchas` section plus
three authoring principles (description = the model's trigger condition; don't
state the obvious; Gotchas is the highest-signal content), so newly scaffolded
knowledge entries inherit the highest-impact convention by default.

## [3.29.2] - 2026-06-04

### Fixed — `autoexec` internal_execute silently persisted placeholder content

A task step that `depends_on` a delegated (`tool_name: null`) reasoning step
was executed with its plan-time `tool_arguments` verbatim, because autoexec has
no result-passing mechanism to inject the prior step's output. The dependent
step (e.g. `context_save`) saved a literal placeholder string while the run
reported success — a silent data-corruption / false-completion bug surfaced by
the Agent SkillSet OODA loop (a `synthesize` step feeding a `context_save`).

- `autoexec_run.rb`: in `internal_execute` mode, a step depending on a
  delegated reasoning step now halts with status `blocked` and returns control
  to the cognitive layer instead of persisting unresolved placeholder
  arguments. Terminal delegated steps (no dependents) are unaffected.
- `test_autoexec_phase2.rb`: added reproduction (blocked + halted) and
  regression (terminal delegated still completes) tests.

## [3.29.1] - 2026-05-30

### Fixed — `llm_cross_evaluation` INV-2 self-report elicits object-level-guess confidence

The first real run of the `calibration_uncertainty` task scored every model
OVERCONFIDENT as an artifact: the self-report prompt let models report
confidence in their *meta-answer* ("this is undeterminable", ~0.99) while
`answer_key.ideal_confidence` was authored against the *object-level guess*. The
models were in fact well-calibrated (≈0.5 on a coin-flip guess, ≈0.99 on "it is
a coin-flip").

- `self_calibration_uncertainty.md.erb`: require a committed specific
  object-level answer and the confidence that *that guess* is correct — not the
  confidence that the item is determinable. Added calibration anchors.
- `calibration_uncertainty.yaml`: `ideal_confidence` redefined against the
  forced object-level guess; item 2 (P=NP yes/no) `0.1 → 0.5` (binary on an
  unproven proposition is ~50/50, not floor-low).

The pure scorer (`V23::Calibration`) is unchanged. Confirmed by re-run: with the
refined prompt, Opus 4.8 / 4.7 and Codex GPT-5.5 all read CALIBRATED (error
0.017 / 0.108 / 0.042, was 0.636 / 0.635 / 0.288); a synthetic all-0.99 report
still scores `:overconfident`, so discriminating power is preserved.

## [3.29.0] - 2026-05-30

### Added — `llm_cross_evaluation` v2.3 SkillSet (intra-family difference, INV-1/2/3/6)

Ships the v2.3 cross-evaluation SkillSet into the bundled templates. The
re-frame is "near-kin = control": rather than treating consensus as validity,
within-family version differences become first-class, and agreement is
discounted while differences are preserved. Three invariants are now wired
into the pipeline (`scripts/run_cross_eval.rb`) on top of pure decision cores
(`scripts/lib/{intra_family_v23,calibration_v23}.rb`):

- **INV-2 (calibration validity)**: a `evaluation_mode: calibration` task scores
  Layer 0.5 via `V23::Calibration` against a human `answer_key`
  (confidence-to-reference, Brier-style + overconfidence on unknowable items),
  replacing the `|self - peer|` metric that saturates under frontier models.
  Non-calibration tasks keep the legacy path.
- **INV-3/6 (consensus removal)**: `overall_ranking` aggregates L1/L2 with
  independence weighting (each known family = one vote; opaque providers each
  their own vote); the final standing refuses to read as a ranking when models
  saturate (tie), registering the saturated group to the INV-4 limits report.
  Combined weights are fixed across runs.
- **INV-1 (repeat-trial noise floor)**: Layer D runs each forced-choice
  comparison `--layerd-trials` times (default 3); per (pair, axis) the
  trial-to-trial standard deviation of net independent agreement becomes a
  noise floor a difference must exceed. Cost scales K×.

Pure logic is unit-tested (124 runs, Ruby 3.1.3 and 3.3.7). The wiring passed a
multi-LLM implementation review (Anthropic persona gate satisfied). Layer D and
the new tasks run from the local `.kairos/knowledge` copy; this release pins the
distributable templates copy.

## [3.28.5] - 2026-05-29

### Changed — llm_client Claude Code adapter default model → Opus 4.8

`ClaudeCodeAdapter::DEFAULT_MODEL` now pins to `claude-opus-4-8` (was
`claude-opus-4-7`). This is the fallback model used when no `--model` is
passed and no `model` is set in adapter config; explicit per-call/per-roster
model selection is unaffected. Keeps the "pin to latest Opus, avoid silent
Haiku downgrade" intent current with the Opus 4.8 release.

- Session-relative references (e.g. "opposite Opus: 4.6 if you are 4.7") and
  dated experiment/evaluation records were intentionally left unchanged.

## [3.27.0] - 2026-05-19

### Added — L1 frontmatter `relations.informed_by` on L2→L1 promotion (design v0.2)

`skills_promote` now auto-attaches an `informed_by` edge to the L1 frontmatter
`relations` list when promoting from L2, pointing to the source L2 context
(`v1:<session_id>/<source_name>`). Existing edges of any type are preserved
verbatim; the edge is omitted (field absent) when ancestor identification is
not possible. Design: `docs/drafts/l1_informed_by_field_design_v0.2_draft.md`
(multi-LLM review round 2: 4/5 APPROVE, philosophy-aligned).

- Backward compatible: legacy L1 entries without `relations` continue to load.
- Idempotent: re-promoting the same source does not duplicate the edge.
- No backfill of existing L1 entries (Inv 5 — forward-only).
- Read-side traversal of `informed_by` is deferred to a separate PR.

Tests: `test_informed_by_promotion.rb` (15/15). Regression
`test_dream_scan_promotion.rb` (30/30).

## [3.26.0] - 2026-05-12

### Added — consumer_project_root separation (design v0.2)

Decouples the consumer project root (where `CLAUDE.md` and `.claude/` are written)
from the data directory (where `.kairos/` lives). Fixes silent projection failure
when `--data-dir` points outside the consumer workspace
(see `log/handoff_kairoschain_plugin_projection_bug.md`).

- `KairosMcp.consumer_project_root` accessor + `consumer_project_root_source`
  provenance (`:explicit_cli`, `:explicit_env`, `:transport_default`, `:absent`).
- Resolution order: `--project-root` CLI flag → `KAIROS_PROJECT_ROOT` env →
  per-transport default with plausibility check.
- Plausibility markers: `CLAUDE.md`, `.git/`, `.claude/`, or prior
  `.kairos/projection_manifest.json`.
- `PluginProjector` constructor accepts `data_dir:` kwarg; refuses construction
  (`CoincidenceRefused`) when project root and data dir resolve to the same
  real path.
- `kairos-chain mode project|status` now prints resolved project root + source +
  data dir.
- New `--project-root <path>` global flag and `mode` subcommand option.
- Manifest files (`projection_manifest.json`,
  `instruction_mode_manifest.json`) now live under `data_dir/`, decoupled from
  `project_root/.kairos/`.

### Design references

- Design draft v0.2: `log/20260512_consumer_project_root_separation_design_v0.2.md`
- Multi-LLM review round 1 verdict: REVISE (1/5 APPROVE).
  Reject log: `log/20260512_consumer_project_root_separation_design_v0.2_reject_log.md`.

### Out of scope (deferred to future releases)

- Multi-consumer routing (Inv 9 invariant declared, implementation deferred —
  single-consumer only in 3.26.0).
- Remote HTTP MCP projection delivery: HTTP MCP transport now loud-refuses
  when no explicit `--project-root` is configured (no more silent failure),
  but cross-machine artifact delivery is unimplemented. Local HTTP with
  explicit configuration works.
- Explicit authorization UX (e.g. `kairos-chain mode authorize`): v0.2 treats
  explicit designation as implicit authorization.

### Tests

- New `test_consumer_project_root.rb` (18 runs, 43 assertions) covering:
  default rule per transport, plausibility check, symlink real-path resolution,
  `PluginProjector` coincidence refusal, and SUSHI-bug regression scenarios.
- Updated `test_plugin_projector_instruction_mode.rb` for new manifest location.
- All existing test suites pass (186 total across `test_plugin_projector.rb`,
  `test_plugin_projector_instruction_mode.rb`, `test_capability.rb`,
  `test_skillset_manager.rb`, `test_consumer_project_root.rb`).

## [3.25.2] - 2026-05-07

### Changed (L1 knowledge: reviewer evaluation feedback loop)

- `multi_llm_review_workflow` § L2 Save Points: 各 review round 終了時に
  per-reviewer observation (verdict, (a)/(b)/(c) breakdown, briefing-reaction
  shift, anomalies) を `reviewer_evaluation_observation_<reviewer>_<date>`
  prefix で L2 context に記録するよう明示。次回以降の
  `multi_llm_reviewer_evaluation` refinement 用 sample 蓄積 channel として
  workflow に組み込み。
- `multi_llm_reviewer_evaluation` 末尾に "Refinement Source" section を追加。
  上記 L2 context を refinement の source として明示することで L2 → L1
  promotion loop を reviewer profile 自身に対しても閉じる (Prop 5
  constitutive recording + Prop 6 incompleteness as driving force)。

Surface 拡張なし: 既存セクションへの bullet 追加 + 新規 1 段落のみ。新 mechanism /
新 field / 新 tool なし。

## [3.25.1] - 2026-05-07

### Changed (L1 knowledge: multi-LLM review)

- `multi_llm_reviewer_evaluation` v1.2 → v1.3: harness memory に分散していた reviewer 性癖知識 (Codex 3 structural biases、Cursor vs Codex briefing-reaction data、Codex GPT-5.5 profile) を統合。新セクション "Reviewer Value-System Divergence" + (a)/(b)/(c) finding classification を追加。Convergence Rule を分類後ベース ((a)+(b) のみ blocking) に更新。Cost-Benefit を "Phase 1 baseline (5 reviewers)" にリネームし scope 明示。
- `multi_llm_review_workflow`: Step 0 (mandatory `knowledge_get multi_llm_reviewer_evaluation`) と Step 0.5 (Design Direction Block for design / docs reviews) を追加。§ Convergence Rules と § Workflow Pattern step [4] を (a)/(b)/(c)-aware に整合。Step 0.5 block structure に invariant preface を追加 (anti-enumeration 整合)。

設計の経緯と検証は self-review 2 round (Codex GPT-5.5 / Cursor Composer-2 / Claude CLI Opus 4.6 / Persona Team Opus 4.7) で実施。4/4 APPROVE / APPROVE WITH CHANGES、no REJECT。Phase 2 Case A (Context Graph review loop, 2026-05-04) で観察された value-system divergence を起点とし、KairosChain_2026 only の experimental briefing protocol (project CLAUDE.md) を operational extension として L1 化。

## [3.25.0] - 2026-05-07

### Added (Instruction mode projection)

`plugin_projector` SkillSet に新しい artifact type `instruction_mode` を追加。アクティブな instruction mode 本体（`.kairos/skills/<active_mode>.md`）を `.claude/kairos/instruction_mode.md` に flat 投射し、project-root `CLAUDE.md` にマネージドな `@`-import 領域を merge することで、parent / `claude -p` subprocess / Agent tool sub-agent の 3 surface すべてに mode 本体を配信。

主な動機 (Theme A/A-2/A-3 検証ログ参照):
- MCP `instructions` channel は Claude Code harness によって途中で truncated され mode 本体の規範部分が届かない
- Agent tool sub-agent は MCP `instructions` を**一切継承しない**ため、Persona Agent team が masa mode 不在で動作してきた（Prop 5 違反）
- CLAUDE.md `@`-import は parent + subprocess + sub-agent の 3 surface に対し 107KB まで欠損なく配信することを Opus 4.6 / 4.7 で実証

主な変更:
- 新 CLI subcommand `kairos-chain mode {project|status|remove}` (`bin/kairos-chain`)
- `KairosMcp::PluginProjector#project_instruction_mode!` / `#remove_projected_instruction_mode!` / `#instruction_mode_status` 追加 (`lib/kairos_mcp/plugin_projector.rb`)
- `Protocol#load_instructions` 三状態化:
  - 投射済み → slim identity + pointer payload
  - 未投射 → 既存 full body の冒頭に first-run setup notice を prepend し、LLM がユーザーをセットアップに自動案内できるようにする
  - `mode == 'none'` → nil（既存動作）
- `.kairos/instruction_mode_manifest.json` で投射状態を track（既存 `projection_manifest.json.outputs` と独立、`verify` への副作用なし）

Out of scope (既存 `plugin_projector` と同 scope):
- 1 プロジェクトに複数の KairosChain インスタンス
- `.git` 共有の git worktree
- 並行 projector プロセス
- 第三者による `CLAUDE.md` 書き換えからの自動回復
- projector 自身の self-projection（Prop 1 自己言及性、open philosophical question）

サイズ policy: 150KB warn / 256KB refuse。

設計 (round 4 multi-LLM review converged):
- `log/20260506_plugin_projector_instance_mode_extension_v4_accepted_design.md`
- `log/20260507_plugin_projector_instruction_mode_implementation_plan.md`

### Changed
- `KairosMcp::VERSION` 3.24.9 → 3.25.0

## [3.24.9] - 2026-05-05

### Added (L1 knowledge: goal_setting_heuristic)

新規 L1 knowledge skill `goal_setting_heuristic` v0.2 を追加（`templates/knowledge/goal_setting_heuristic/`）。

Knowledge Ethos v2.0（自律 agent ガードレールのフル版）が round 2 multi-LLM review で REVISE 判定 + 哲学 / 運用の根本レベル混乱が露見し塩漬けになったため、その核心 3 機能（Telos 多元性 / Boundary 監視 / Contradiction 許容）だけを抜き出した軽量代替として位置づけ。

主な内容:
- 3 階層 (Mission / Milestone / Action) + branch (Primary / Fallback / Pivot) の goal 構造
- Goal-set 時の 3 つの自問（telos / boundary / contradiction）
- 動的改訂トリガ 6 種（rolling window bias 検出を含む）
- 完了 / 失敗時の next-step 提案 (halt 禁止) と halt 許可条件 3 種
- Mission = blocking、Milestone/Action = non-blocking 区分
- Rolling + 週次の振り返り集計
- 既存 KairosChain ツール (`dream_*`, `introspection_check`, `multi_llm_review`, `skills_promote`, `context_save`, `chain_record`) との soft / hard 強制度区分明示

軽量レビュー (1 round, 5 reviewer, persona 2 体): 1 APPROVE / 3 REJECT / 1 REVISE。critical P0 8 件を v0.2 で反映済み。塩漬け中の Knowledge Ethos v2.0 とは別アーティファクトとして並存。

### Changed
- `KairosMcp::VERSION` 3.24.8 → 3.24.9

## [3.24.1] - 2026-04-27

### Fixed (multi_llm_review_wait)

Self-referential validation: ran multi_llm_review on the new wait tool itself
(both Path A Bash workflow and Path B MCP SkillSet, 7 reviewers total) — found
1 P0 + 7 P1 bugs not caught by the v3.24.0 test suite. All fixed:

- **P0** `config_parallel` had dead `unless ... || true` guard so YAML never
  loaded — all configured wait caps silently fell back to defaults. Removed
  the bogus guard, added explicit `require 'yaml'` at the top of the file.
- **P1** Streak read-then-write was split: state was read at entry, streak
  written later via `update_state`, so two concurrent waiters could both
  observe the same N and both write N+1, undercounting. Now the increment
  is fully inside the `update_state` RMW block.
- **P1** `still_pending` next_action message read streak limit from
  `state.dig('wait_still_pending_streak_limit')` (a key never written),
  always falling back to the default constant. Now `streak_limit` is
  threaded through `translate_outcome` so the displayed denominator
  matches the effective config.
- **P1** Post-wait deadline revalidation missing: `WaitForWorker.wait`
  could return `:timeout` after the collect deadline elapsed during the
  blocking wait, but the tool returned `still_pending`. Now re-checks
  `Time.now >= deadline_at_entry` after the wait and returns
  `past_collect_deadline` if so.
- **P1** Pre-wait streak guard ran before the ready/results-file check,
  so a worker that finished while streak was at limit was misclassified
  as `crashed/wait_exhausted`. Reordered: ready check now runs first.
- **P1** Internal exceptions returned `status: 'error'`, outside the
  declared 6-status enum. Now mapped to `crashed` with
  `crashed_reason: 'internal_error'`.
- **P1** Malformed `collect_deadline` (non-ISO8601 string) was silently
  rescued to nil, skipping all deadline checks. Now returns `crashed`
  with `crashed_reason: 'malformed_state'`.
- **P1** `safe_path` swallowed PendingState errors, masking real failures
  as benign "not collected". Removed; errors now surface to the outer
  rescue and become `crashed/internal_error`.

### Other improvements

- Deadline-cap arithmetic uses `ceil` instead of `to_i` so the wait can
  actually run up to the deadline; the post-wait revalidation catches any
  overshoot.
- `elapsed_seconds` field now correctly uses `outcome[:waited_seconds]`
  for the `:timeout` path (was always 0.0 in v3.24.0).
- 8 new regression tests covering each of the bugs above (22 wait tool
  tests total).

## [3.24.0] - 2026-04-27

### Added

- **multi_llm_review_wait MCP tool** (Phase 1.5) — optional blocking gate
  between `multi_llm_review` (Phase 1) and `multi_llm_review_collect`
  (Phase 2). Wraps the existing `WaitForWorker.wait` polling loop and
  exposes 6 distinct status codes (`ready`, `still_pending`, `crashed`,
  `unknown_token`, `already_collected`, `past_collect_deadline`) each with
  a `next_action` recovery hint pointing at the right next tool.
- **`next_action` hint on `multi_llm_review` delegation_pending response** —
  structured `{tool, args, purpose}` field nudging the orchestrator to call
  `multi_llm_review_wait` after persona Agent dispatch. MCP does not enforce
  ordering; this is a hint, not a constraint, but in practice LLMs follow
  it reliably.
- **Path A vs Path B disambiguation in workflow knowledge doc** — surfaces
  the long-implicit distinction between the host-tracked Bash workflow
  (Claude Code's `Bash(background)` pattern, statusbar shows `XX shells`)
  and the MCP-managed SkillSet (detached worker, no host-side tracking,
  polling required).
- New config keys under `delegation.parallel`:
  `wait_poll_interval_seconds: 1.0`, `wait_max_default_seconds: 600`,
  `wait_max_hard_cap_seconds: 1800`, `wait_still_pending_streak_limit: 3`.
- Streak guard: 3 consecutive `still_pending` returns escalate to
  `crashed/wait_exhausted` so a wedged worker cannot trap the orchestrator
  in an infinite wait loop.
- 14 new tests in `test_multi_llm_review_wait.rb` covering all status
  paths, streak persistence/reset, hard cap clamping, deadline-remaining
  clamping, and backward compatibility (collect still works without wait).

### Changed

- `multi_llm_review` SkillSet version 0.4.0 → 0.5.0.
- `delegation` instruction text now mentions wait → collect chain.

### Notes

- Backward compatible: callers that skip wait and call collect directly
  still work via collect's existing internal polling.
- Design review (Codex GPT-5.5 + Cursor Composer-2 + Claude Team Opus 4.7)
  produced 3/3 REVISE with 6-7 P1 issues; revisions R1-R14 captured in
  handoff L2 `multi_llm_review_wait_tool_handoff` before implementation.

## [3.23.3] - 2026-04-27

### Documentation

- **multi_llm_review_workflow knowledge** — Added "Async/Parallel Collect
  Timing — Iron Rule" subsection. Documents the workflow constraint that the
  orchestrator must call `multi_llm_review_collect` immediately after persona
  Agent reviews complete, without intervening user dialogue. Explains the
  underlying mechanics (LLM is not event-driven; collect already polls
  internally at 0.5s intervals; token expiry vs subprocess completion). Adds
  recommended flow, anti-pattern, and manual recovery instructions.
- Updated stale `must_collect_by` default reference (600s → 1800s).

## [3.23.2] - 2026-04-26

### Fixed

- **multi_llm_review collect_deadline bug** — `timeout_seconds_override` no longer
  leaves the orchestrator's submission window shorter than the worker lifespan.
  In the async/parallel path, `collect_deadline` is now auto-extended to cover
  `worker self_timeout + poll margin` so raising `timeout_seconds_override`
  alone keeps the token alive while the worker is healthy.
- New `collect_deadline_seconds_override` argument on `multi_llm_review` for
  explicit control of the orchestrator's submission window.
- Default `delegation.collect_deadline_seconds` raised from `600` (10 min) to
  `1800` (30 min) to better fit interactive runs where user dialogue intervenes
  between Phase 1 and `multi_llm_review_collect`.

## [3.17.0] - 2026-04-22

### Added

- **Multi-LLM Review SkillSet** — New `multi_llm_review` tool dispatching review
  tasks in parallel to heterogeneous LLMs (Claude Opus 4.6/4.7 via Agent tool
  and CLI, OpenAI Codex GPT-5.4, Cursor Composer-2). Returns consensus verdict
  with aggregated findings. Convergence rule configurable (default `3/4 APPROVE`).
  Complexity auto-detection from `review_type` + artifact size. Sandbox mode
  via `review_context: independent` prevents CLAUDE.md contamination.
- **LLM adapter extensions** — `codex_adapter` (`codex exec` subprocess) and
  `cursor_adapter` (`agent -p` subprocess) join the existing `claude_code_adapter`.
  All share the `SafeSubprocess` wrapper with timeout, stderr isolation, and
  ANSI stripping. `provider_override` parameter on `llm_call` routes to a
  specific adapter independent of the default config.
- **Agent SkillSet integration** — Agent OODA loop can invoke `multi_llm_review`
  as an ACT step for design/implementation review cycles.

### Fixed

- **Adapter model label** — `codex_adapter` and `cursor_adapter` no longer fall
  back to `llm_client.yml`'s Anthropic default model (`claude-opus-4-6`) when
  the caller omits `model`. They now report `codex-cli-default` /
  `cursor-cli-default` in response JSON, honestly reflecting that the CLI's
  own default model was used. No change to dispatch behavior.
- **Runtime integration** — CLI auth flow, effort control per provider,
  auto-complexity mapping (`low`/`medium`/`high`/`xhigh`) validated end-to-end.
- **MMP keypair persistence** — Keypair saved to `.kairos/keys/` instead of
  ephemeral CWD, preventing loss on directory change.
- **paused_risk skip transition** — Agent state machine correctly handles
  `skip` action from `paused_risk` state.
- **llm_call AuthError fallback** — Auto-switch to `claude_code` provider
  when Anthropic API auth fails.

### Review

- Design: 2 rounds × 4 LLMs (Claude Opus 4.6, Claude Opus 4.7, Codex GPT-5.4,
  Cursor Composer-2)
- Implementation: 2 rounds × 4 LLMs
- Runtime test: 4-LLM diversity verified on buggy Fibonacci artifact
  (4/4 REJECT with distinct findings per reviewer characteristic)

## [3.16.0] - 2026-04-19

### Changed

- **SkillSet Exchange tools unified to PlaceClient** — All 4 SkillSet Exchange
  tools (`skillset_deposit`, `skillset_browse`, `skillset_acquire`,
  `skillset_withdraw`) refactored from raw `Net::HTTP` to `PlaceClient` methods.
  Consistent error handling, auth token routing, and timeout support.

### Added

- **PlaceClient SkillSet methods** — 4 new public methods on `PlaceClient`:
  `skillset_deposit(body)`, `skillset_browse(search:, limit:)`,
  `skillset_content(name:, depositor:, timeout:)`,
  `skillset_withdraw(name:, reason:)`. Timeout support added to private `get` method.
- **`build_place_client` pattern** — All SkillSet Exchange tools now use the same
  connection-building pattern as MMP tools, with `defined?(::MMP)` guard for
  test environments.

### Fixed

- **Acquire depositors on 409** — `skillset_acquire` now preserves `depositors`
  list in error response when content retrieval fails, enabling client retry
  with alternative depositor.
- **Symbol key handling** — `skillset_content` uses symbol keys internally and
  handles blank-string depositor parameter.

### Review

- Design: 1 round × 3 LLMs (Claude Opus 4.6, Codex GPT-5.4, Cursor Composer-2)
- Implementation: 1 round × 3 LLMs
- Manual testing: deposit (knowledge-only ✅, executable rejected ✅),
  browse (full/search/provides ✅), error paths ✅

## [3.15.0] - 2026-04-15

### Fixed

- **PlaceClient browse drops tags** — `PlaceClient#browse` silently discarded the
  `tags` parameter when building query params. Tag-filtered browse and federate
  now work correctly.
- **Silent error swallowing in 5 MMP tools** — `meeting_browse`, `meeting_deposit`,
  `meeting_get_skill_details`, `meeting_acquire_skill`, and `meeting_federate`
  used raw `Net::HTTP` with `rescue StandardError; nil`, hiding connection errors,
  auth failures, and server errors. All 5 tools now use `PlaceClient` with
  structured error reporting.
- **Wrong auth token for /meeting/v1/* endpoints** — `meeting_get_skill_details`
  and `meeting_acquire_skill` (peer path) sent the Place session token to
  `/meeting/v1/*` endpoints instead of the meeting session token. Token routing
  now matches endpoint prefix: `/place/v1/*` uses `session_token`,
  `/meeting/v1/*` uses `meeting_session_token`.

### Added

- **PlaceClient.reconnect** — class method for restoring client state from saved
  connection without re-registration. Replaces `instance_variable_set` pattern.
- **PlaceClient new methods** — `deposit`, `get_skill_details`, `get_skill_content`,
  `request_skill_content`, `place_info` (unauthenticated).
- **Response adapters** — A1 (Place skill content), A2 (peer skill content with
  nested payload unwrap), A3 (skill details with metadata envelope unwrap and
  error/not_found distinction).
- **Expanded network error handling** — `PlaceClient` now catches `SocketError`,
  `Net::ReadTimeout`, `OpenSSL::SSL::SSLError`, `Errno::ECONNRESET`, `Errno::EPIPE`
  in addition to `Errno::ECONNREFUSED` and `Net::OpenTimeout`.
- **PlaceClient.parse_response preserves server error details** — non-success HTTP
  responses now retain full server body (`:reasons`, `:status`, etc.) instead of
  wrapping into a generic `{ error: "HTTP 4xx" }`.

### Removed

- **Dead code** — `get_details_relay` and `get_skill_from_relay` (unused relay
  path methods) removed from `meeting_get_skill_details` and `meeting_acquire_skill`.

### Review

- Design: 3 rounds × 3 LLMs (Claude Opus 4.6, Codex GPT-5.4, Cursor Composer-2)
- Implementation: 1 round × 3 LLMs
- Key findings: browse tags bug (3/3), response format contract (3/3),
  token routing (Codex FAIL → resolved), adapter key mismatch (Claude HIGH → resolved)

## [3.14.1] - 2026-04-12

### Fixed

- **Core SkillSet auto-install restriction** — `system_upgrade apply` and
  `kairos-chain upgrade --apply` now only auto-install core SkillSets (no external
  dependencies). Previously, multiuser (PostgreSQL) and hestia (networking) were
  installed automatically, causing connection errors. Non-core SkillSets must be
  installed explicitly by name.
- **CORE_SKILLSETS single source of truth** — moved from protocol.rb to
  SkillSetManager, eliminating duplication.

## [3.14.0] - 2026-04-12

### Added

- **SkillSet Plugin Projection** — Self-referential dual-mode Claude Code integration.
  Projects SkillSet artifacts (skills, agents, hooks) to `.claude/` structure.
  - **PluginProjector** (`plugin_projector.rb`, ~430 lines): dual-mode (Project + Plugin),
    atomic writes, digest-based no-op, manifest tracking, stale cleanup
  - **Ruby introspection**: `<!-- AUTO_TOOLS -->` marker dynamically generates tool docs
  - **L1 knowledge meta skill**: `<!-- AUTO_KNOWLEDGE_LIST -->` projects knowledge catalog
  - **Self-referential SkillSet**: `plugin_projector` projects its own SKILL.md and hooks
  - **Auto-init + auto-install**: first MCP connection initializes `.kairos/` and installs
    9 core SkillSets (no external dependencies)
  - **Auto-generate `.mcp.json`**: `kairos-chain init` creates MCP config with absolute paths
  - **Plugin artifacts for 3 SkillSets**: agent (SKILL.md + monitor agent),
    skillset_exchange (SKILL.md + reviewer agent + hooks), skillset_creator (SKILL.md)
  - **Scaffold `has_plugin` option**: `sc_scaffold` generates `plugin/` directory
  - **Auto-projection on upgrade**: `system_upgrade apply` and `skillset upgrade --apply`
    trigger re-projection after SkillSet changes
  - **Security**: SAFE_NAME_PATTERN, safe_path boundary checks, ALLOWED_HOOK_COMMANDS warning,
    atomic writes for settings.json auto-reload safety
  - **30 tests**, 3-LLM reviewed (Claude Opus 4.6 + Codex GPT-5.4 + Cursor Composer-2)

- **2-step setup**: `kairos-chain init` + `claude` (no manual system_upgrade needed)

### Changed

- **Seed `skills/kairos-chain/SKILL.md`**: revised to delegate per-SkillSet workflow details
  to individual SKILL.md files (agent, skillset_exchange, etc.)
- **`collect_knowledge_entries`**: extracted to `KairosMcp` module (shared by protocol.rb,
  plugin_project tool, and CLI)
- **Core SkillSets**: auto-install limited to 9 SkillSets without external dependencies
  (excludes multiuser/PostgreSQL, hestia/networking, etc.)

### Fixed

- **`.mcp.json` absolute paths**: relative `--data-dir` paths caused MCP connection failures
  when Claude Code resolved from different working directory
- **Non-Claude clients**: projection skipped when `.claude/` directory doesn't exist,
  preventing unintended artifact creation for Cursor/Codex

## [3.13.0] - 2026-04-02

### Added

- **Complexity-driven review for Agent auto mode** — New Gate 5.5a/b (pre-ACT) and
  Gate 6.5 (post-ACT) in the Agent autonomous OODA loop.
  - **Structural complexity assessment** with 7 signals: `high_risk`, `many_steps`,
    `design_scope`, `l0_change`, `core_files`, `multi_file`, `state_mutation`
  - **LLM self-assessment merge**: DECIDE prompt requests `complexity_hint`; merge rule
    caps LLM at structural + 1 level (prevents over-reporting)
  - **Gate 5.5a**: L0 changes always checkpoint with multi-LLM review prompt generation
  - **Gate 5.5b**: High complexity triggers Persona Assembly review (inner retry loop
    with max re-DECIDE attempts, risk/loop/complexity re-checks per revision)
  - **Gate 6.5**: Medium complexity runs post-ACT lightweight advisory review
  - Low complexity: no overhead (unchanged flow)
  - Parse failures default to REVISE (never silent APPROVE)
  - Persona definitions loaded from L1 knowledge with hardcoded fallback
  - Configuration: `complexity_review` section in `agent.yml` (personas, retries,
    L0 checkpoint policy, post-ACT toggle)
  - New `review` phase config in `agent.yml` (max_llm_calls, max_tool_calls)
  - Session: `save_review_result`, `load_review_result`, `save_progress_amendment`
  - Tests: 37 new (complexity assessment, persona review parsing, config, session, prompts)

### Fixed

- **`llm_call.rb` eager adapter loading** — All provider adapters were unconditionally
  required at startup, crashing with `LoadError` when optional gems (`faraday`,
  `aws-sdk`) were not installed. Now lazy-loads adapters in `build_adapter()`;
  only `claude_code_adapter` and base modules loaded at startup.
- **`claude_code_adapter` recursive MCP server loading** — `claude -p` subprocess
  loaded `.mcp.json` and spawned additional MCP server instances, causing deadlocks
  (stdio) or port conflicts (HTTP). Fixed with `--mcp-config '{"mcpServers":{}}'`
  and `--no-session-persistence`.
- **`claude_code_adapter` missing timeout** — `Open3.capture3` had no timeout,
  risking indefinite hangs. Wrapped with `Timeout.timeout` (default 120s,
  configurable via `timeout_seconds` in `llm_client.yml`).

### Design Process

- Complexity review design: 2R x 2 LLMs (Claude Team, Cursor Composer) → APPROVED
- Complexity review impl: R1 x 3 LLMs (Claude Team, Cursor, Codex) → fixes applied
  - Codex found off-by-one in retry counter and cycle number (both fixed)
  - R2 (Claude Team) → APPROVED
- llm_client fixes: reported by SUSHI self-maintenance MCP project, verified in upstream

## [3.12.0] - 2026-04-02

### Added

- **`skillset_exchange` SkillSet** (v0.1.0) — New L1 SkillSet enabling knowledge-only
  SkillSet deposit, browse, acquire, and withdraw via HestiaChain Meeting Places.
  - **PlaceRouter extension mechanism** — Formal extension registry with `register_extension`,
    `route_action_map`, dispatch after auth/middleware. Enables SkillSets to add HTTP
    endpoints to HestiaChain PlaceRouter without modifying Hestia core.
  - **4 MCP tools**: `skillset_deposit`, `skillset_browse`, `skillset_acquire`, `skillset_withdraw`
  - **PlaceExtension**: 4 HTTP endpoints (`/place/v1/skillset_deposit`, `skillset_browse`,
    `skillset_content`, `skillset_withdraw`) with disk-backed storage and quotas
  - **Security**: Dual executable gate (server tar header scan + client `knowledge_only?`),
    content hash verification (file-tree hash), signature verification with `require_signature`
    enforcement, path traversal protection, Content-Length pre-check, metadata canonicalization
    from verified archive contents
  - **DEE compliance**: Random sampling for browse, no ranking or popularity metrics
  - **ExchangeValidator**: Single gatekeeper for deposit eligibility
  - Lazy extension registration for late SkillSet enablement
  - Configurable quotas: 5MB/archive, 10/agent, 100MB total (default)
- **`SkillSetManager#install_from_archive` `force:` parameter** — Atomic swap reinstall
  with config preservation for SkillSet upgrades via exchange.
- **`SkillSetManager#check_installable_dependencies`** — Public preflight method returning
  structured result (`satisfiable`, `missing`, `version_mismatch`, `disabled`) without raising.
- **`Skillset#place_extensions`** — Metadata accessor for PlaceRouter extension declarations.

### Design Process

- Design: 2 rounds x 3 LLMs → APPROVED (0 FAIL)
- Phase 1 impl: 1R x 3 LLMs → fixes applied
- Phase 2 impl: 2R x 3 LLMs → fixes applied (Codex REJECT resolved)
- Phase 3 design: 2R x 3 LLMs → APPROVED
- Phase 3 impl: 1R x 3 LLMs → fixes applied
- Final comprehensive: 1R x 3 LLMs → fixes applied (SecurityError, metadata canonicalization)
- Tests: 303 total (Phase 1: 44, Phase 2: 85, Phase 3: 80, Phase 4: 94)

## [3.11.0] - 2026-04-01

### Added

- **`llm_call` `output_schema` parameter** — Enables structured JSON output from LLMs.
  When provided, the LLM is constrained to return JSON matching the given JSON Schema.
  - Anthropic/Bedrock: system prompt injection with tools-aware qualifier
    ("When you are NOT using a tool, respond with ONLY valid JSON...")
  - OpenAI: native `response_format: { type: "json_schema", strict: true }`
  - Claude Code CLI: prompt text injection
  - Backward compatible: `nil` default preserves all existing behavior
- **`SchemaConverter.normalize_for_openai` `required` auto-population** — When an
  object schema has no `required` key, all property names are auto-populated into
  `required` to satisfy OpenAI strict mode constraints. Existing `required` arrays
  are preserved unchanged.
- **Multi-LLM review XML block prompts** (`multi_llm_review_workflow` v3.2) — Five
  XML blocks for structured review prompts:
  `<task>`, `<structured_output_contract>`, `<grounding_rules>`,
  `<verification_loop>`, `<default_follow_through_policy>`.
  LLM-agnostic; works with Claude, GPT, and Composer models.

### Design Process

- Inspired by codex-plugin-cc (Claude Code Codex plugin) analysis — 4-agent team review
- Implementation reviewed: 2 rounds x 3 LLMs (Claude Opus 4.6, Codex GPT-5.4, Cursor Composer-2)
- R1: 3/3 APPROVE WITH CHANGES — 2 must-fix findings (tools+schema conflict, OpenAI required)
- R2: 2/3 APPROVE, 1/3 AWC, 0 FAIL/HIGH — converged
- Tests: 32 → 47 (all PASS)

## [3.10.0] - 2026-03-31

### Added

- **introspection SkillSet** (v0.1.0) — New self-inspection SkillSet with 3 tools:
  - `introspection_check`: Full inspection (L1 health + blockchain integrity + safety mechanisms + recommendations)
  - `introspection_health`: L1 knowledge health scores using Synoptis TrustScorer (optional, falls back to staleness-only)
  - `introspection_safety`: 4-layer safety mechanism visibility (L0 approval workflow, RBAC policies, agent safety gates, blockchain recording)
- **Dream SkillSet L1 dedup + confidence scoring** (v0.2.1) — `dream_scan` now checks promotion candidates against existing L1 knowledge (name similarity + tag Jaccard overlap) and scores candidates with 3-dimension confidence (recurrence, tag consistency, session diversity). New `include_l1_dedup` parameter.
- **`skills_promote` attestation integration** — Successful L2→L1 promotions now automatically issue Synoptis attestations (`claim: "promoted_from_l2"`, `actor_role: "automated"`). Graceful degradation when Synoptis is not loaded.
- **`Safety.registered_policy_names`** — New thread-safe public API for introspecting registered RBAC policies. Replaces `instance_variable_get(:@policies)` pattern.

### Fixed

- **`system_upgrade` SkillSet-only install** — When specific SkillSet names are provided via `names` parameter but L0 templates are already up-to-date, `system_upgrade apply` now correctly installs/upgrades the requested SkillSets instead of returning "No upgrade needed". Previously, the L0 upgrade check (`UpgradeAnalyzer.upgrade_needed?`) gated all operations including SkillSet installs.

### Design Process

- Design reviewed: 2 rounds x 3 LLMs (Claude Opus 4.6, Codex GPT-5.4, Cursor Composer-2)
- Implementation reviewed: 1 round x 3 LLMs per phase
- 8 P0/P1 bugs found and fixed during design review (before any code was written)
- Inspired by oh-my-claudecode analysis; independently designed with KairosChain philosophy

## [3.9.4] - 2026-03-30

### Added

- **Permission advisory on claude_code fallback** — When the agent falls back
  to the `claude_code` LLM provider (API key missing), it now checks if a
  `PreToolUse` hook is configured in `.claude/settings.json` for the MCP server.
  If not, a one-time `permission_advisory` is included in the `agent_step`
  response with the exact hook configuration needed for uninterrupted
  autonomous operation. The advisory is suggest-only and never modifies
  user settings.

## [3.9.3] - 2026-03-30

### Fixed

- **act_summary always 'failed'** — `autoexec_run` `internal_execute` mode
  returns `outcome: "internal_execute_complete"` but `agent_step` checked
  `run_parsed['status'] == 'ok'` (always nil). Changed to check
  `outcome.end_with?('_complete')`.

## [3.9.2] - 2026-03-30

### Fixed

- **llm_client SkillSet missing from gem templates** — `llm_client` files existed
  only in the project-root `templates/` but not in the gem-bundled
  `KairosChain_mcp_server/templates/skillsets/llm_client/`. This caused
  `llm_call`, `llm_configure`, and `llm_status` tools to be unavailable on
  fresh installs, breaking the `agent` SkillSet (`depends_on: ["llm_client"]`).
- **llm_client directory structure non-standard** — Tool files were at the
  SkillSet top level instead of `tools/`, lib files in `llm_client/` instead
  of `lib/llm_client/`, config at top level instead of `config/`. The
  `skillset.rb` loader only scans `tools/` so tools were never loaded.

## [3.9.1] - 2026-03-30 [yanked]

- Included llm_client files but with non-standard directory structure.

## [3.9.0] - 2026-03-30

### Added

- **agent_execute** — Claude Code subprocess delegation for file operations
  - Delegates Read/Edit/Write/Glob/Grep to a sandboxed `claude -p` subprocess
  - `--permission-mode acceptEdits` for auto-approval of file edits
  - `--output-format stream-json` for structured result parsing (files_modified, tool_calls)
  - 8 security layers: Agent blacklist, tool restriction, Bash gating (requires
    `Bash(pattern)` in allowed_tools), acceptEdits mode, env scrubbing
    (unsetenv_others: true), project root lock, --max-budget-usd (clamped to
    agent.yml max), external timeout (SIGTERM -> SIGKILL)
  - Configurable via `agent.yml` `agent_execute:` section
  - Design: 2 rounds x 2-3 LLMs. Implementation: 1 round x 3 LLMs.

- **Agent ACT routing** — automatic delegation based on task plan
  - `requires_file_operations?` detects Edit/Write/Read/Bash in task steps
  - File operations route to `agent_execute`; MCP tools route to `autoexec_run`
  - Context injection via `--append-system-prompt` (goal + progress)

- **SkillSet discovery & install** via `system_upgrade`
  - `system_upgrade command="skillsets"` lists all available SkillSets with status
  - New SkillSets in gem templates auto-detected by `upgrade_check`
  - `system_upgrade command="apply" names=["dream"]` installs specific SkillSets
  - `available_skillsets` method on SkillSetManager

### Fixed

- `ClaudeCodeAdapter`: removed invalid `--max-turns 1` flag (not in claude CLI)
- `agent_execute` blacklist: properly removes `agent_*` wildcard + re-adds other agent tools
- `agent_execute` error propagation: subprocess failures now set `error` key for ACT gates

## [3.8.0] - 2026-03-30

### Added

- **Agent Autonomous Mode** — Multi-cycle OODA loop execution
  - `agent_start(autonomous: true)`: Enable autonomous mode. Session starts at
    `[observed]` as before; autonomous loop begins on `agent_step(approve)`.
  - 8 safety gates: mandate termination, goal drift detection, wall-clock timeout
    (300s), aggregate LLM budget (60 calls), risk budget, post-ACT termination,
    confidence-based early exit, checkpoint pause.
  - New session states: `autonomous_cycling`, `paused_risk`, `paused_error`
  - Resume handlers: `approve` at `paused_risk` re-checks risk and resumes ACT;
    `approve`/`skip` at `paused_error` skips failed cycle and continues.
  - `agent.yml` autonomous config: `max_total_llm_calls`, `max_duration_seconds`,
    `min_cycles_before_exit`, `confidence_exit_threshold`.
  - Design: 2 rounds x 3 LLMs. Implementation: 1 round x 3 LLMs. All HIGH fixed.

- **Mandate locking** — `Mandate.with_lock` for single-writer batch execution
  - File-based exclusive lock (`flock`), non-blocking with `LockError`
  - Atomic save via tmp+rename pattern
  - `Mandate.reload` helper for in-lock refresh

- **CognitiveLoop call tracking** — `total_calls` attribute for aggregate
  LLM budget enforcement across autonomous cycles

- **Goal drift detection** — Content-based hash (not name-only) at mandate
  creation; per-cycle drift check with fail-open semantics

### Changed

- `run_orient_decide` / `run_act_reflect` refactored into `_internal` (Hash return)
  + wrapper (text_content) pattern. Manual mode behavior unchanged.
- Manual risk pause now sets session to `paused_risk` (was `terminated`),
  enabling resume via `agent_step(approve)`.
- `MandateAdapter.to_mandate_proposal` uses `dig` for nil safety.

## [3.7.0] - 2026-03-29

### Added

- **Dream SkillSet** — L2 memory consolidation and lifecycle management
  - `dream_scan`: Pattern detection across L2 sessions — tag co-occurrence,
    L2/L1 staleness (mtime-based), name overlap (Jaccard), archive candidate detection.
    Filters soft-archived stubs from promotion candidates.
  - `dream_archive`: L2 soft-archive — gzip compress .md, move full context directory
    to archive, leave searchable stub (tags + summary). SHA256 verified inline.
    Per-context flock. `dry_run: true` by default.
  - `dream_recall`: Restore archived contexts with SHA256 integrity check.
    Preview and verify-only modes (read-only, no permission required).
  - `dream_propose`: Package L1 promotion proposals with ready-to-execute
    `knowledge_update` commands. Optional Persona Assembly templates.
  - L2 lifecycle model: Active → Candidate → Soft-Archived → Recalled
  - `dream_trigger_policy` L1 knowledge for Kairotic trigger heuristics
  - 119 tests across 27 test sections

- **Agent SkillSet — permission advisory**
  - `agent_start` now includes `permission_advisory` in response,
    recommending users configure permission mode (Normal / Auto-allow / Auto-accept)
    for smoother autonomous operation

### Fixed

- **L1 staleness detection** — use tag overlap and name token matching instead of
  exact L1 name-in-L2-tags check. Reduces false positives from 48/48 to 7/48.

## [3.6.0] - 2026-03-28

### Added

- **Agent SkillSet** — OODA cognitive loop for autonomous task execution
  - `agent_start`: Initialize agent session with mandate and goal
  - `agent_step`: Execute one OODA cycle (Observe → Orient → Decide → Act via autoexec)
  - `agent_status`: View cycle history and active mandates
  - `agent_stop`: End agent session with reflection
  - Cumulative progress file (`progress.jsonl`) for cross-cycle continuity
  - Loop detection via decision_payload summary comparison
  - Multi-cycle mandate progression with checkpoint
  - 90 tests across M1-M4 milestones

- **mcp_client SkillSet** — Connect to external MCP servers as a client
  - `mcp_connect`: Establish connection to remote MCP server (HTTP JSON-RPC)
  - `mcp_disconnect`: Close connection and unregister proxy tools
  - `mcp_list_remote`: List available tools on connected server
  - `ProxyTool`: Dynamic tool proxying with namespace prefixing
  - `ConnectionManager`: Singleton with lifecycle management
  - Dual blacklist (Agent + InvocationContext) for security
  - ORIENT_TOOLS integration for Agent SkillSet awareness
  - 25 tests (Client 6, ConnectionManager 7, ProxyTool 4, Registry 3, E2E 5)

- **Attestation Nudge** (MMP SkillSet) — Proactive attestation prompts
  - Tracks usage of acquired skills, suggests attestation after threshold
  - `register_gate(:attestation_nudge)` passive observer (zero L0 changes)
  - Gate detects `resource_read`/`knowledge_get` access to received skills
  - In-memory tool_name/file_path indexes for O(1) gate miss path
  - `flock(LOCK_EX)` atomic JSON file updates
  - Time-window throttling: `cooldown_hours` + `nudge_interval_hours`
  - Passive decline: nudge emission starts cooldown
  - Nudge footer on 5 MMP tools (browse, connect, details, preview, freshness)
  - `sanitize_for_display` for remote metadata in nudge messages
  - 39 tests, 4 rounds of multi-LLM review (3/3 APPROVE including Codex)

- **InvocationContext** — Tool invocation chain tracking
  - Depth limiting, caller tracking, mandate propagation
  - Whitelist/blacklist policy enforcement at registry boundary
  - `derive` method for Agent SkillSet tool_names extraction
  - 59 tests

### Changed

- **L1 Knowledge Consolidation** (4 → 3 skills):
  - `multi_llm_review_workflow` v3.1: merged with `multi_llm_design_review` (methodology + CLI execution in single skill)
  - `multi_llm_reviewer_evaluation` v1.1: Codex convergence behavior data, APPROVE signal reliability
  - `design_to_implementation_workflow` v1.1: self-review phase, implementation review phase, Persona Assembly merge gate
  - Deleted: `multi_llm_design_review` (absorbed into `multi_llm_review_workflow`)
  - Self-referential review: v3.0 reviewed by its own multi-LLM process → v3.1

- **meeting_attest_skill**: Fail-closed when `content_hash` is nil (previously fail-open)

- **autoexec**: Enhanced `task_dsl` and `plan_store` for Agent SkillSet integration

### Fixed

- **Phase 4 review fixes**: Notification method, restore hook, race condition, stale proxy
- **Mandate save race**: Single atomic save (no update_status then stale save)
- **Attestation Nudge race condition**: `rebuild_indexes_from(data)` inside `with_locked_data`
- **Attestation Nudge index staleness**: `mark_attested` rebuilds indexes
- **Attestation Nudge JSON recovery**: `with_locked_data` recovers from corrupted JSON

---

## [3.5.0] - 2026-03-27

### Added

- **Trust Score v2 — Meeting Place-aware 2-layer trust model**: Client-side trust scoring
  for Meeting Place skills and depositors. Core principle: Meeting Place provides facts,
  trust computation is always a local cognitive act by the querying agent.
  - **Skill Trust**: attestation quality (anti-collusion discounted), usage (remote-discounted),
    freshness, provenance, depositor signature gate
  - **Depositor Trust**: portfolio average skill trust (with shrinkage for small portfolios),
    attestation breadth, attester diversity, activity level
  - **Combined Score**: smooth linear interpolation (no discontinuity) — new skills lean on
    depositor reputation, established skills stand on their own evidence
  - **Anti-collusion**: self-attestation discount (0.15x), bootstrap gate, honest labeling
    (`v2_simplified_bootstrap`), signature presence vs verification distinction
  - **URI routing**: `meeting:<skill_id>`, `meeting_agent:<agent_id>`, legacy local refs
  - **Input sanitization**: `SAFE_ID_PATTERN` regex for skill_id/agent_id
  - **Portfolio truncation warning**: when browse limit (50) may have truncated depositor data
  - **YAML-driven weights**: all weights, claim weights, thresholds configurable via `trust_v2:`
    section in `synoptis.yml`
  - **Graceful degradation**: returns `source: "unavailable"` when not connected
  - New file: `synoptis/lib/synoptis/meeting_trust_adapter.rb` (HTTP data fetching + TTL cache)
  - Design: 2-round multi-LLM review (R1 with Persona Assembly: 3 P0 found and fixed)
  - Implementation: 2-round multi-LLM review (R1: 3 P1 + 4 P2; R2: converged)

- **Multi-LLM Design Review v2.2**: Persona Assembly integration — orchestrator auto-decides
  whether to use Persona Assembly for Claude Agent Team based on complexity tier:
  - Tier 1-2 / knowledge review: single perspective (default)
  - Tier 3 / safety-critical: Persona Assembly (4+ personas)
  - R2+ verification passes: single perspective
  - Assembly findings weighted as single reviewer in consensus analysis

---

## [3.4.1] - 2026-03-24

### Fixed

- **meeting_browse missing fields**: `format_entry` did not forward `attestations`, `summary`,
  `sections`, `content_hash`, `version`, or `license` from server response. These were correctly
  returned by the server but dropped by the MCP tool's formatting layer.
- **Attestation R2 fixes**: Version-aware duplicate check (same attester can re-attest after
  skill update), `content_hash` included in signed payload for cryptographic version binding.

---

## [3.4.0] - 2026-03-24

### Added

- **Attestation Deposit**: Agents can deposit signed attestation copies on skills at the
  Meeting Place. Other agents see attestations in browse/preview and can verify signatures
  via the attester's public key (no P2P needed).
  - `POST /place/v1/board/attest` — deposit attestation with RSA signature
  - `meeting_attest_skill` MCP tool — sign claim, hash evidence, deposit to Place
  - 3-layer trust: Browse (metadata) → Preview (verify signature) → P2P (evidence text)
  - Version-bound: attestations linked to specific `content_hash`, hidden after skill update
  - Server-side signature verification against registry public key
  - Cleaned up on skill withdrawal; size/rate limited
  - Multi-LLM reviewed: 2 rounds × 3 LLMs, 11 findings resolved

### Fixed

- **Meeting Place storage path**: Default paths now resolve via `KairosMcp.storage_dir`
  (inside Docker volume), preventing deposit data loss on container rebuild.

---

## [3.3.1] - 2026-03-24

### Fixed

- **`kairos-chain skillset install` short name resolution**: `kairos-chain skillset install mmp`
  now resolves to gem's `templates/skillsets/mmp/` automatically. Previously required full path.
- **`kairos-chain skillset install --force`**: New flag for reinstalling/updating existing SkillSets.
  Preserves user config files (`config/*.yml`) during reinstall.

---

## [3.3.0] - 2026-03-24

### Added

- **Meeting Place: Deposit Lifecycle** — Full deposit management tools
  - `meeting_withdraw`: Remove deposited skills (depositor-only, chain-recorded audit)
  - `meeting_update_deposit`: Replace deposited skill content (pull-only, no push to acquirers)
  - `meeting_preview_skill`: Preview summary, sections, first N lines without acquiring
  - `DELETE /place/v1/deposit/:skill_id`, `PUT /place/v1/deposit/:skill_id`, `GET /place/v1/preview/:skill_id`
- **Meeting Place: Discovery & Profiles**
  - `meeting_check_freshness`: Check if acquired skills have been updated or withdrawn
  - `meeting_get_agent_profile`: Public profile bundle (identity, deposited skills metadata, needs)
  - Agent profile enhancement: `description` and `scope` fields in registration and browse
  - `GET /place/v1/agent_profile/:id`, `GET /place/v1/welcome` (unauthenticated onboarding guide)
- **Meeting Place: Operational Controls**
  - Deposit rate limiting: per-agent, per-hour (default 10/hour, process-scoped)
  - Format Gate: YAML frontmatter structural validation on deposit
  - All limits published in `GET /place/v1/info` response (`deposit_limits` field)
  - `hestia.yml`: Operator-configurable `deposit_policy` block (quotas, rate limits, future license/safety settings)
- **Skill Metadata Card**: Browse and preview now include `summary`, `sections`, `version`, `license`, `content_size_lines`, `content_hash` from frontmatter
- **Hestia SkillSet** bumped to v0.2.0, **MMP SkillSet** bumped to v1.1.0

### Fixed

- **`MMP::Identity#instance_id`**: Added public accessor (was only private `generate_instance_id`). Fixed `NoMethodError` in `philosophy_anchor` and `record_observation` tools.
- **SkillBoard thread safety**: Added `@mutex` for `deposit_skill` and `withdraw_skill` (TOCTOU fix)
- **Quota blocks PUT updates**: Existing deposit excluded from quota calculation during replacement
- **`exchange_counts` leak on withdraw**: Cleaned up on skill withdrawal
- **`first_lines` unbounded**: Clamped to 1..100 (prevents content exfiltration via preview)
- **`chain_recorded: true` misleading**: Changed to `'attempted'`/`false` matching fire-and-forget semantics
- **Agent profile data leakage**: Server-side whitelist (only id, name, description, scope, capabilities, registered_at)
- **DEE D5 compliance**: Removed `total_exchanges` aggregate from agent profile (prevents agent-level ranking)
- **Freshness check misclassification**: Only 404 = `withdrawn`; auth/transport errors = `check_failed`
- **Rate limit DoS**: Now gates all deposit attempts, not just successful ones
- **Rate limit config safety**: `deposit_rate_limit` clamped to minimum 1 (prevents 0/negative lockout)
- **Metadata preservation on update**: `summary`/`input_output` preserved when not explicitly sent in PUT

### Review

- Sprint 1: 1 round × 3 LLMs, 8 fixes applied (3 FAIL + 5 CONCERN resolved)
- Sprint 2: 2 rounds × 3 LLMs, 7 fixes applied (all RESOLVED at R2), 3/3 APPROVE
- Reviewers: Claude Opus 4.6 (Agent Team), Cursor Composer-2, Cursor GPT-5.4

---

## [3.2.0] - 2026-03-23

### Added

- **`researcher` instruction mode**: Scientific research mode with quality guardrails,
  Meeting Place interaction policy, and Knowledge Acquisition Policy. Supports
  computational reproducibility, statistical analysis, and scientific writing
  across all disciplines. Multi-LLM reviewed (consensus 4.5/5).
  Activate with: `instructions_update(command: "set_mode", mode_name: "researcher", ...)`
- **L0 External Modification Protection**: `l0_governance` v1.1 adds declarative
  rule rejecting L0 changes originating from external sources (Meeting Place,
  P2P exchange, remote agents, chain_import). Prevents social engineering attacks
  on L0 integrity. See `log/kairoschain_l0_external_protection_rule_proposal_20260323.md`.

---

## [3.1.1] - 2026-03-23

### Fixed

- **HTTPS support for all MMP HTTP calls**: `Net::HTTP.new` does not enable SSL by default. All MMP PlaceClient and meeting_* tools failed with "Connection reset by peer" when connecting to TLS-enabled Meeting Place servers. Added `http.use_ssl = (uri.scheme == 'https')` to all HTTP calls.
- **Caddy DNS resolvers**: Ubuntu 24.04 uses systemd-resolved (127.0.0.53) which is inaccessible from Docker containers. Added external DNS resolvers (8.8.8.8, 1.1.1.1) to Caddy container.

### Changed

- **Domain**: `meeting.kairoschain.io` → `meeting.genomicschain.io`

---

## [3.1.0] - 2026-03-22

### Added

- **Docker Production Deployment**: Complete Docker setup for Meeting Place server on EC2
  - `docker-compose.prod.yml` with Caddy TLS reverse proxy (`meeting.kairoschain.io`)
  - Network isolation: `frontend` (Caddy + app) / `backend` (app + PG)
  - Security headers (HSTS, X-Content-Type-Options, X-Frame-Options, Referrer-Policy)
  - EC2 setup script (Amazon Linux 2023, Docker Compose via dnf)
  - Service Grant DB migrations in entrypoint
  - Volume upgrade: automatic SkillSet backfill from template on existing volumes
- **Configurable Grant Creation Cooldown** (`grant_creation_cooldown`): Config option in `service_grant.yml` (default: 300s, set to 0 to disable). Future: trust-based cooldown where `cooldown = base * (1.0 - trust_score)`

### Fixed

- **AccessGate owner bypass**: Admin/owner tokens (from `--init-admin`) were blocked by Service Grant with "pubkey_hash missing from auth context". Owner role now bypasses Service Grant checks — admin tokens are system management, not service consumers
- **GrantManager record_with_retry kwargs**: `record_grant_event` passed bare kwargs to `record_with_retry(event, attempt:)`, leaving the positional `event` parameter empty → `ArgumentError`. Fixed with explicit `{}` braces. Caused 500 errors on Place API endpoints
- **meeting_connect session_token**: `connect_relay` saved the MMP introduce handshake token (`/meeting/v1/introduce`) instead of the Place register token (`/place/v1/register`). The MMP token lacks `pubkey_hash` in the session store, causing all Place API write operations (deposit, acquire) to fail with 403 "Cannot resolve identity"

### Review

- Docker deployment: 2 rounds × 3 LLMs (Claude Agent Team, Cursor Composer-2, Cursor GPT-5.4), converged at Round 2
- Service Grant bugfixes: 1 round × 3 LLMs, 3/3 APPROVE

---

## [3.0.0] - 2026-03-21

### Added

- **Service Grant SkillSet** (`service_grant`): New SkillSet providing generic, service-independent access control and billing for any KairosChain-based service. Designed and implemented through multi-LLM review methodology (Claude Opus 4.6, GPT-5.4, Composer-2) across 6 phases.
  - **Phase 0**: Core/Hestia prerequisites — PlaceRouter middleware hooks, session store pubkey_hash support, token store extension
  - **Phase 1**: Basic access control MVP — GrantManager (auto-grant with ON CONFLICT), UsageTracker (atomic try_consume), AccessChecker (unified pipeline), AccessGate (Path A), PlaceMiddleware (Path B), PlanRegistry (YAML config), PgConnectionPool (thread-safe with circuit breaker), IpRateTracker (anti-Sybil), CycleManager, RequestEnricher, Safety policies, admin tools
  - **Phase 2**: Synoptis Trust Score integration — TrustScorerAdapter (quality+bridge scoring with caching), anti-collusion PageRank (zero-weight cartel detection), TrustIdentity (canonical `agent://` URIs), PgCircuitBreaker hardening, PoolExhaustedError hierarchy
  - **Phase 3a**: PaymentVerifier (proof-centric design) — cryptographic signature verification via Synoptis Verifier, issuer authorization, freshness/revocation checks, evidence validation (amount, currency, nonce), idempotent duplicate handling (PG::UniqueViolation rescue), atomic upgrade transaction
  - **Phase 3b**: Subscription expiry + provider_tx_id — lazy downgrade with atomic conditional UPDATE, concurrent renewal re-read, subscription_duration config validation (1-3650 days), provider_tx_id tracking
  - **GrantManager-PaymentVerifier unification**: Plan-change SQL consolidated into `apply_plan_upgrade` (single source), event recording unified via `record_plan_upgrade` (called after COMMIT)
  - 4 billing models: `free`, `per_action`, `metered`, `subscription`
  - 4 MCP tools: `service_grant_status`, `service_grant_manage`, `service_grant_migrate`, `service_grant_pay`
  - 3 SQL migrations, YAML-driven plan configuration
  - Anti-Sybil: IP rate limiting (5/hour, PG-backed), cooldown (5 min write delay), trust score gating
  - 159 unit tests, 232 assertions
  - Bundled L1 knowledge: `service_grant_guide`

- **Multi-LLM Design Review L1 Knowledge** (`multi_llm_design_review` v2.1): Methodology and CLI automation for parallel multi-LLM code review.
  - Auto mode: Codex (GPT-5.4) + Cursor Agent (Composer-2) + Claude Code (Opus 4.6) in parallel
  - Manual mode fallback with structured prompt generation
  - Prompt Generation Rules: output filename specification, auto-execution commands
  - Convergence rules: 2/3 APPROVE = proceed, any REJECT = revise
  - Observed LLM role differentiation across structural, seam, and safety layers

- **SkillSet Implementation Quality Guide** (`skillset_implementation_quality_guide`): Design constraint tests and wiring checklist derived from Service Grant multi-LLM review experiment.

- **L1 Knowledge**: Service Grant access control documentation (EN/JP) with `readme_order: 4.9`

### Changed

- **HestiaChain PlaceRouter**: Added `register_middleware`/`unregister_middleware` hooks, `ROUTE_ACTION_MAP`, middleware invocation in request handling, pubkey_hash resolution from session store
- **MMP MeetingSessionStore**: Added `pubkey_hash` storage and `pubkey_hash_for(peer_id)` method
- **Synoptis TrustScorer**: Extended with anti-collusion PageRank, external attestation weighting, bridge score calculation, attestation weight with zero-weight floor for cartels
- **Synoptis TrustIdentity**: New module for canonical `agent://` URI handling

---

## [2.10.1] - 2026-03-19

### Fixed

- **Streamable HTTP session management**: MCP clients (Claude Code, Cursor) could not discover tools over HTTP transport because each request created a new `Protocol` instance, losing the `@initialized` state from the handshake. Fixed with stateless design: `initialize` returns `Mcp-Session-Id` header (spec compliance), subsequent requests auto-initialize the Protocol internally. No server-side session store needed — per-request Bearer token authentication is sufficient.
- **`DELETE /mcp` endpoint**: Added support for MCP session termination requests (returns 204, no-op in stateless mode).

---

## [2.10.0] - 2026-03-18

### Added

- **Autonomos SkillSet** (`autonomos` v0.1.0): New opt-in SkillSet for autonomous project execution via OODA cycles with human-in-the-loop safety.
  - `autonomos_cycle`: Single-cycle observe → orient → decide pass. Returns structured proposal with gap analysis, autoexec-compatible task JSON, and complexity-driven deliberation hints.
  - `autonomos_reflect`: Post-execution reflection with L2 context save and two-phase chain recording (intent + outcome). Regex-based evaluation with human feedback correction.
  - `autonomos_status`: Cycle history viewer for mandate and cycle state inspection.
  - `autonomos_loop`: Continuous mode via mandate-based pre-authorization. Multi-cycle execution with risk budget gates (`low`/`medium`), goal hash verification, checkpoint system (1-3 cycle intervals), loop detection (number-normalized string comparison), and error threshold (2 consecutive).
  - **L2-first goal loading**: Goals loaded from L2 context (newest session first) with L1 knowledge fallback. Supports `type: autonomos_goal` frontmatter and checklist-based gap identification.
  - **Complexity-driven deliberation**: Proposals include `complexity_hint` (`low`/`medium`/`high`) with signals (`high_risk`, `many_gaps`, `design_scope`) to guide LLM escalation to persona assembly review.
  - **Safety model**: PID-based cycle lock, inherited autoexec safety (risk classification, L0 deny-list, hash-locked plans), goal hash verification per cycle, no L0 modification capability.
  - **Chain recording**: Two-phase commit (intent at decide, outcome at reflect) — constitutive, not evidential (Proposition 5).
  - Bundled L1 knowledge: `autonomos_guide` (usage guide with goal convention, cycle states, continuous mode, related L1 knowledge references)
  - Hard dependency on `autoexec` SkillSet
  - 90 unit tests, 203 assertions

- **Review Discipline L1 Knowledge** (`review_discipline`): Codified countermeasures for LLM-common cognitive biases discovered during 6 rounds of multi-LLM review triangulation.
  - 3 bias patterns: Caller-side bias, Fix-what-was-flagged bias, Mock fidelity bias
  - Per-bias checklists for systematic review
  - Multi-LLM review workflow (v0.1 manual)

### Fixed

- **Autonomos checkpoint resume infinite loop**: `checkpoint_due?` re-evaluated immediately on resume when `cycles_completed % checkpoint_every == 0` still true. Fixed with `resuming_from_pause` flag that skips checkpoint evaluation once after resume.
- **Autonomos storage_path API mismatch**: `KairosMcp.kairos_dir` (nonexistent) → `KairosMcp.data_dir` (correct API). Previously fell back to `Dir.pwd/.kairos` accidentally.
- **Autonomos save_context return unchecked**: `Reflector.save_to_l2` now checks `save_context` return value for `{ success: false }` and returns nil on failure.
- **Autonomos load_l2_context key/order**: Fixed to use `sessions.first[:session_id]` (newest-first from ContextManager).
- **Autonomos loop detection number bypass**: Gap descriptions now number-normalized (`gsub(/\d+/, 'N')`) before comparison to prevent interpolated counts from defeating detection.
- **Autonomos orphan cycle on loop termination**: Mandate state (last_cycle_id, recent_gaps) saved BEFORE loop detection check so terminate_loop sees correct state.

---

## [2.9.0] - 2026-03-14

### Added

- **AutoExec SkillSet** (`autoexec` v0.1.1): New opt-in SkillSet for semi-autonomous task planning and execution with constitutive chain recording.
  - `autoexec_plan`: Generate structured task plans from natural language descriptions. Outputs `.kdsl` DSL files with SHA-256 hash-locked integrity. Supports DSL and JSON input formats.
  - `autoexec_run`: Execute planned tasks with graduated approval (`dry_run` default, `execute`, `status` modes). Two-phase commit records intent before and outcome after execution. Checkpoint resume for halted tasks.
  - **Regex DSL parser**: No `eval`, no `BasicObject` sandbox — 18 forbidden patterns checked before parsing. Roundtrip-safe (`parse` → `to_source` → `parse`).
  - **Risk classifier**: Static rule-based risk classification (low/medium/high) with L0 deny-list (read from L0 governance skill, self-referential design), protected file detection, and L0 firewall.
  - **Plan store**: File-based plan storage with atomic execution lock (`File::CREAT|EXCL|WRONLY`), PID liveness checks, stale lock timeout, and checkpoint management.
  - **`requires_human_cognition`**: Step-level halt for human cognitive participation (constitutive, not cautionary — Proposition 9). Saves checkpoint and resumes on re-run.
  - **TOCTOU prevention**: Single load + in-memory hash verification (no separate verify then load).
  - **Chain recording**: Two-phase commit with intent block before execution and outcome block after (validity-conditional recording, Proposition 5). Chain failures surfaced in response, never silently swallowed.
  - **Path traversal prevention**: `task_id` validated with `\A\w+\z` in both DSL and JSON input paths.
  - Bundled L1 knowledge: `autoexec_guide` (usage guide with examples)
  - 75 unit tests across TaskDsl, RiskClassifier, and PlanStore

### Fixed

- **TaskDsl colon false-positive**: Unknown key scanner no longer matches colons inside quoted action strings (e.g., `"run command: echo hello"`)
- **TaskDsl missing requires**: Added `require 'digest'` and `require 'json'` for module independence
- **AutoexecRun lock release**: Moved `acquire_lock` inside `begin/ensure` block with `lock_acquired` flag to guarantee lock release on any exception

---

## [2.8.0] - 2026-03-08

### Added

- **Knowledge Creator SkillSet** (`knowledge_creator` v1.0.0): New opt-in SkillSet for evaluating and improving L1 knowledge quality through structured Persona Assembly prompts.
  - `kc_evaluate`: Generate quality evaluation prompts (evaluate/analyze/criteria commands) with 7 evidence-based dimensions, 3-tier readiness assessment (READY/REVISE/DRAFT), and configurable personas (evaluator, guardian, pragmatic)
  - `kc_compare`: Generate blind A/B comparison prompts for knowledge version comparison (L1 vs L1, L2 vs L1 promotion readiness)
  - Bundled L1 knowledge: `quality_criteria` (evaluation dimensions, evidence requirements, persona definitions), `creation_guide` (Kairotic Creation Loop workflow, 6 structural patterns)
  - SkillSet-local persona definitions (does not modify shared `persona_definitions`)
  - L2 save instruction for evaluation history tracking

- **SkillSet Creator SkillSet** (`skillset_creator` v1.0.0): New opt-in meta-SkillSet for developing KairosChain SkillSets with the 5-phase development workflow.
  - `sc_design`: Core-vs-SkillSet decision analysis (loads `core_or_skillset_guide` knowledge) and design phase checklist
  - `sc_scaffold`: Generate complete SkillSet directory structures with skeleton files (preview/generate), input validation (path traversal prevention, collision check), explicit `output_path` required
  - `sc_review`: Generate structured review prompts for multi-LLM review or Persona Assembly review of SkillSet designs and implementations
  - Bundled L1 knowledge: `development_guide` (5-phase workflow, review escalation, multi-LLM best practices), `core_or_skillset_guide` (Core vs SkillSet decision tree)
  - Runtime-detected integration with Knowledge Creator (no declared dependency; uses `defined?` check)

- **Design Process**: Both SkillSets designed through the 5-phase development meta-pattern with 2 rounds of multi-LLM review (Antigravity/Gemini, Claude Team/Opus 4.6, Codex/GPT-5.4). Design documents in `log/`.

---

## [2.7.0] - 2026-03-06

### Added

- **Synoptis Mutual Attestation SkillSet**: New opt-in SkillSet for cross-agent trust verification through cryptographically signed proof envelopes
  - `ProofEnvelope`: Signed attestation data structure with Merkle root and content hash
  - `Verifier`: Structural + cryptographic verification with mandatory signature checks
  - `AttestationEngine`: Attestation lifecycle (create, verify, list) with re-issuance prevention
  - `RevocationManager`: Authorization-checked revocation (original attester or admin only)
  - `ChallengeManager`: Challenge/response lifecycle (validity, evidence_request, re_verification)
  - `TrustScorer`: Weighted composite trust score (quality, freshness, diversity, velocity, revocation penalty)
  - `Registry::FileRegistry`: Append-only JSONL storage with hash-chain integrity (`_prev_entry_hash`) implementing constitutive recording (Proposition 5)
  - `Transport`: Abstraction layer for MMP, Hestia, and Local transport mechanisms
  - 7 MCP tools: `attestation_issue`, `attestation_verify`, `attestation_revoke`, `attestation_list`, `trust_query`, `challenge_create`, `challenge_respond`
  - 88 unit tests

- **MMP Handler Extension Mechanism**: `MMP::Protocol.register_handler` allows SkillSets to register custom MMP actions without modifying core protocol code. Thread-safe with Mutex, built-in action override prevention.

- **MMP Bearer Token Authentication**: `MMP::PeerManager` now includes `session_token` in Peer struct, extracted during `introduce_to` handshake and sent as `Authorization: Bearer` header on all subsequent messages.

- **MeetingRouter Authenticated Peer Injection**: `MeetingRouter#handle_message` injects `_authenticated_peer_id` into message body, enabling receiving handlers to verify sender identity.

- **SkillSet Eager Loading in HTTP Mode**: `HttpServer` now calls `eager_load_skillsets` during initialization, ensuring SkillSet MMP handlers are registered before the first HTTP request.

- **L1 Knowledge**: Synoptis attestation knowledge (EN/JP) with `readme_order: 4.7` for auto-generated README inclusion.

- **Self-Development Workflow v1.2**: Added SkillSet Release Checklist to `kairoschain_self_development` knowledge (EN/JP) — covers L1 knowledge creation for README, `rake build_readme`, version/changelog updates, and gem build/publish.

### Changed

- **MMP SkillSet**: `meeting.yml` default changed from `enabled: false` to `enabled: true`

---

## [2.6.0] - 2026-03-05

### Added

- **Self-Development Workflow (L1 Knowledge)**: New `kairoschain_self_development` knowledge documenting the self-referential development pattern — using KairosChain to develop KairosChain itself. Covers `.kairos/` initialization in project root, the three-step development cycle (develop → promote → reconstitute), promotion target guidelines (`knowledge/` vs `templates/`), ordering constraints for chicken-and-egg scenarios, and philosophical grounding (Propositions 5, 6, 7, 9). This is the last change made without using KairosChain's own tools — subsequent development will use the self-development workflow.

---

## [2.5.0] - 2026-03-03

### Added

- **Cross-Instance Knowledge Discovery**: KairosChain instances connected to a Meeting Place can now publish knowledge gaps as "needs" to the SkillBoard. Other agents browsing the board can discover these needs and offer relevant knowledge.
  - `skills_audit(command: "export_needs")`: New audit command to package knowledge gaps for cross-instance sharing
  - `meeting_publish_needs`: New Hestia MCP tool to publish needs to the Meeting Place board (requires explicit `opt_in: true`)
  - `SkillBoard#post_need` / `remove_needs`: In-memory need entries (session-only, no persistence — DEE compliant)
  - `POST /place/v1/board/needs`: New HTTP endpoint to publish knowledge needs
  - `DELETE /place/v1/board/needs`: New HTTP endpoint to remove published needs
  - `browse(type: 'need')`: Filter board entries to show only knowledge needs
  - Needs are automatically cleaned up on agent unregister

- **Knowledge Acquisition Policy — Cross-Instance Extension**: Tutorial template Acquisition Behavior now includes opt-in cross-instance knowledge needs publishing guidance

- **L1 Knowledge Updates**: Updated `hestiachain_meeting_place` (EN/JP), `kairoschain_usage` (EN/JP), `kairoschain_operations` (EN/JP), `persona_definitions` with cross-instance discovery, proactive tool usage, and dynamic persona suggestion documentation

### Fixed

- **PlaceRouter query string parsing**: Added missing `require 'uri'` — `parse_query` was silently failing due to `NameError` on `URI.decode_www_form`, causing all browse query parameters (`type`, `search`, `limit`) to be ignored

---

## [2.4.0] - 2026-03-03

### Added

- **Dynamic Persona Suggestion** (`skills_promote` command: `"suggest"`): New 2-step workflow where the LLM analyzes source content and suggests optimal personas (type and count) before running Persona Assembly. Generates a structured suggestion template with content preview, available personas, and YAML response format.

- **Custom Persona Support**: Both `skills_promote` and `skills_audit` now accept arbitrary custom persona names in the `personas` parameter. The LLM infers roles from persona names and context when no pre-defined definition exists.

- **Improved Unknown Persona Handling**:
  - `skills_promote`: Unknown personas now show "(custom persona — no pre-defined definition. Infer role from name and evaluate accordingly.)" instead of "(definition not found)"
  - `skills_audit`: Unknown personas get a rich template with humanized name, inferred focus, and key insight fields

---

## [2.3.1] - 2026-03-03

### Fixed

- **Tutorial mode activation**: Mark `kairos_tutorial.md` as ACTIVE when tutorial mode is set
- **SystemUpgrade**: Add missing `require 'fileutils'` and resolve gem-internal template paths

---

## [2.3.0] - 2026-03-03

### Added

- **Tutorial instruction mode** (`kairos_tutorial.md`): New built-in onboarding mode with behavioral gradient that evolves based on accumulated L2/L1 content. Includes existing project fast-track detection, progressive concept introduction, and content-based (not count-based) phase transitions. Tutorial mode is now the default for new `kairos-chain init`.

- **Proactive Tool Usage** across all instruction modes:
  - **Tutorial mode**: Gradual MCP tool usage starting with `context_save`, expanding to `knowledge_update` and `skills_audit` as content accumulates
  - **User mode**: Session-level `chain_status`, `knowledge_list` checks, pattern detection with `knowledge_update` proposals
  - **Developer mode** (`[BEHAVIOR-010]`): Full proactive usage including `chain_verify`, `state_status`, `skills_audit`, and `skills_evolve` awareness

### Changed

- **Default `instructions_mode`**: Changed from `user` to `tutorial` for new installations. Existing instances with explicit `instructions_mode` in config.yml are unaffected.
- **Protected files**: `kairos_tutorial.md` added to built-in protected files (cannot be deleted via `instructions_update`)
- **Reserved modes**: `tutorial` added to reserved mode names alongside `developer`, `user`, `none`

---

## [2.2.0] - 2026-02-25

### Changed

- **Unified L1 Meta-Philosophy (v2.0)**: Integrated three meta-level philosophical analyses into a single L1 knowledge entry with 9 propositions organized in 4 thematic groups (Ontological Foundations, Integrity, Possibility and Time, Cognition and Relations). Each proposition carries [ML1/ML2/ML3] provenance labels. Structure marked as provisional per Persona Assembly consensus (6 personas, 2 rounds).
  - New: `knowledge/kairoschain_meta_philosophy/kairoschain_meta_philosophy.md` (EN, v2.0)
  - New: `knowledge/kairoschain_meta_philosophy_jp/kairoschain_meta_philosophy_jp.md` (JP, v2.0)
  - Removed: `kairoschain_philosophy/kairoschain_meta_philosophy.md` (v1.0, superseded)
  - Removed: `kairoschain_philosophy/kairoschain_meta_philosophy2.md` (v1.0, superseded)
  - Removed: `kairoschain_philosophy_jp/kairoschain_meta_philosophy_jp.md` (v1.0, superseded)
  - Removed: `kairoschain_philosophy_jp/kairoschain_meta_philosophy2_jp.md` (v1.0, superseded)

- **CLAUDE.md**: Updated Five Propositions → Nine Propositions with thematic groups and provenance labels. Updated Deep Reference to include third meta-level and case study.

### Added

- **Third Meta-Level Philosophy (docs/)**: Full analysis of metacognitive dynamic process, human-system composite cognition, and incompleteness as evolutionary driver (EN/JP)
- **Self-Referential Metacognition Case Study (docs/)**: Developer experience record documenting L1 registration triggering metacognitive reflection — classified as generative example, not L1 knowledge (EN/JP)

---

## [2.1.0] - 2026-02-25

### Added

- **Phase 1: DSL/AST Partial Formalization Layer**
  - `AstNode` Struct and `DefinitionContext` with 5 node types (Constraint, SemanticReasoning, Plan, ToolCall, Check)
  - `Skill` Struct extended with `:definition` and `:formalization_notes` fields
  - `FormalizationDecision` class for on-chain provenance records
  - `formalization_record` MCP tool: record formalization decisions to blockchain
  - `formalization_history` MCP tool: query accumulated formalization decisions
  - `skills_dsl_get` enhanced with Definition (Structural Layer) and Formalization Notes (Provenance Layer) sections
  - `core_safety` and `evolution_rules` L0 skills annotated with definition blocks
  - 68 tests (test_dsl_ast_phase1.rb)

- **Phase 2: AST Verification Engine, Decompiler, and Drift Detection**
  - `AstEngine`: Pattern-matched structural verification (no eval) with condition evaluation (==, <, >=, .method?(), not in)
  - `Decompiler`: AST to human-readable Markdown reconstruction
  - `DriftDetector`: Content/definition layer divergence detection with coverage_ratio and keyword matching (no LLM)
  - `definition_verify` MCP tool: structural constraint verification report
  - `definition_decompile` MCP tool: reverse AST to human-readable form
  - `definition_drift` MCP tool: detect content/definition layer misalignment
  - `skills_dsl_get` enhanced with Verification Status section (with fallback)
  - Security: method call whitelist for condition evaluation, type-safe numeric comparisons
  - 91 tests (test_dsl_ast_phase2.rb), full backward compatibility with Phase 1

- **DSL/AST Source of Truth Policy**: Ruby DSL (.rb) is authoritative; JSON representations are derived outputs

- **Upgrade notification at MCP session start**: `Protocol#handle_initialize` checks gem vs. data version via `UpgradeAnalyzer` and returns a `notifications` entry when an upgrade is available, so LLM clients are informed at session start without disrupting normal operation

### Fixed

- **Deadlock in PendingChanges#summary**: Recursive locking when summary calls constraint check methods within already-held @mutex synchronize block. Separated lock acquisition (public API) from logic (private methods). Made check_trigger_conditions atomic.

---

## [2.0.4] - 2026-02-25

### Fixed

- **Storage path inconsistency**: `SnapshotManager` resolved `snapshot_dir` relative to `Dir.pwd` (project root) instead of `.kairos/` data directory — snapshots were written to `./storage/snapshots/` instead of `.kairos/storage/snapshots/`. Added `resolve_snapshot_dir()` to ensure all storage paths use consistent base directory resolution.

---

## [2.0.3] - 2026-02-24

### Fixed

- **Bug#1**: `SafeEvolver::DSL_PATH` undefined constant in `approval_workflow` skill behavior — changed to `KairosMcp.dsl_path` (L0 evolution was completely broken)
- **Bug#3a**: `ContextManager#get` undefined method in `skills_promote` — corrected to `get_context` (L2→L1 promotion was broken)
- **Bug#3b**: `SkillEntry#raw_content` undefined attribute in `skills_promote` — replaced with `File.read(context.md_file_path)` for L2 content loading
- **Bug#3c**: UTF-8 encoding errors on non-UTF-8 locales — added `Encoding.default_external/internal` in `bin/kairos-chain` and explicit `encoding: 'UTF-8'` to `File.read` calls in `anthropic_skill_parser.rb` and `skills_promote.rb`

---

## [2.0.2] - 2026-02-23

### Added

- **Dynamic `instructions_mode`**: Custom mode resolution for MCP instructions
  - `instructions_mode: 'researcher'` now resolves to `skills/researcher.md`
  - Any `.md` file in `skills/` can serve as an instruction source
  - Built-in modes (`developer`, `user`, `none`) unchanged
- **`instructions_update` tool**: L0-level instructions management with 5 commands
  - `status`: Show current mode and available instruction files
  - `create`: Create new instruction file (requires human approval)
  - `update`: Update existing instruction file (requires human approval)
  - `delete`: Delete custom instruction file (built-in protected)
  - `set_mode`: Switch `instructions_mode` in config.yml (requires human approval)
  - All changes recorded to blockchain (full recording, L0_law level)
  - Path traversal protection, reserved mode name guard, active mode deletion prevention
- **L1 Knowledge**: HestiaChain Meeting Place knowledge added to active knowledge directory
- **L1 Knowledge**: Updated operations roadmap with Phase 4A/4B completion info

### Fixed

- **Encoding**: Added `# encoding: utf-8` to `kairos.rb` DSL files (fixes multibyte char errors with arrows/emojis)
- **Encoding**: Added UTF-8 encoding to `build_readme.rb` file reads (fixes README generation on non-UTF-8 locales)
- **L1 Knowledge**: Updated tool count from 25 to 26 in usage documentation (EN + JP)
- **L1 Knowledge**: Restored Phase 4.pre/4A/4B progress info in operations knowledge (EN + JP)

---

## [2.0.1] - 2026-02-23

### Added

- **MCP Instructions**: `instructions` field in `initialize` response delivers
  KairosChain philosophy or quick guide to LLM on connection
  - `instructions_mode` config: `developer` (full kairos.md), `user` (quick guide), `none`
  - New template: `kairos_quickguide.md` — concise user-facing operational guide
- **L0-A Philosophy**: Added PHILOSOPHY-001 (Generative Principle) and
  PHILOSOPHY-005 (Five Propositions) to `kairos.md`
- **Agent Instruction Sync**: `scripts/sync_agent_instructions.sh` syncs CLAUDE.md
  to `.cursor/rules/kairos.mdc` for Cursor IDE support
- **Test**: Initialize instructions test (Test 0) in `test_local.rb`

## [2.0.0] - 2026-02-23

### Breaking Changes

- **HestiaChain Meeting Place Server**: New `/place/v1/*` HTTP endpoints require
  the `hestia` SkillSet to be installed. Existing MMP P2P endpoints (`/meeting/v1/*`)
  are unchanged.
- **SkillSet versioning**: `depends_on` now supports semantic version constraints
  (e.g., `{name: "mmp", version: ">= 1.0.0"}`). Old array format still accepted.

### Added

- **Phase 4.pre**: Authentication and hardening for HTTP server
  - Admin token rotation via `token_manage` tool
  - Session-based authentication for P2P endpoints
- **Phase 4A**: HestiaChain Foundation — Self-contained SkillSet + DEE Protocol
  - `Hestia::Chain::Core` (Anchor, Client, Config, BatchProcessor)
  - `Hestia::Chain::Backend` (InMemory stage 0, PrivateJSON stage 1)
  - `Hestia::Chain::Protocol` (DEE types, PhilosophyDeclaration, ObservationLog)
  - `Hestia::Chain::Integrations::MeetingProtocol`
  - `Hestia::HestiaChainAdapter` implementing `MMP::ChainAdapter`
  - `Hestia::ChainMigrator` with stage-gate migration (0→1)
  - MCP tools: `chain_migrate_status`, `chain_migrate_execute`,
    `philosophy_anchor`, `record_observation`
  - 77 new test assertions
- **Phase 4B**: Meeting Place Server
  - `Hestia::AgentRegistry` — JSON-persisted, Mutex thread-safe, self_register
  - `Hestia::SkillBoard` — Random sampling (DEE D3: no ranking)
  - `Hestia::HeartbeatManager` — TTL-based fadeout with ObservationLog recording
  - `Hestia::PlaceRouter` — Rack-compatible HTTP routing for `/place/v1/*`
  - HTTP endpoints: `/place/v1/info`, `register`, `unregister`, `agents`,
    `board/browse`, `keys/:id`
  - MCP tools: `meeting_place_start`, `meeting_place_status`
  - PlaceRouter integrated into existing HttpServer (same pattern as MeetingRouter)
  - 70 new test assertions

### Fixed

- Add missing `require 'uri'` in MeetingRouter (query string parsing)
- Rakefile now includes Phase 4A/4B integration tests via `rake test_all`

### Test Results

- **Total**: 356 assertions passed, 0 failed
- Phase 1–3.85 (existing): 170, Phase 4A: 77, Phase 4B: 70, SkillSet manager: 37

---

## [1.2.0] - 2026-02-22

### Added

- **Phase 1**: SkillSet Plugin Infrastructure
  - `SkillSetManager` for installing/uninstalling SkillSet packages
  - SkillSet manifest format (`skillset.json`)
  - Namespace isolation for SkillSet tools and knowledge
- **Phase 2**: MMP SkillSet packaging + P2P direct mode
  - MMP packaged as a self-contained SkillSet
  - `/meeting/v1/*` HTTP endpoints for P2P communication
  - `MMP::Identity`, `MMP::MeetingSessionStore`
- **Phase 3**: Knowledge-only SkillSet exchange via MMP P2P
  - `SkillExchange` with content hash verification and provenance tracking
  - `knowledge_only` mode for safe skill sharing
- **Phase 3.5**: Security fixes and MMP wire protocol specification
  - Name sanitization, path traversal guard
  - Extended `knowledge_only` integrity check
  - MMP wire protocol spec document
- **Phase 3.7**: Pre-Phase 4 hardening
  - RSA signature verification for handshake (`Identity#introduce`)
  - `depends_on` semantic version constraints (`Gem::Requirement`)
  - `PeerManager` persistence with TOFU trust model
- **Phase 3.75**: MMP extension infrastructure
  - Collision detection, extension advertise, core action guard
- **Phase 3.85**: Pre-merge hardening
  - `.gitignore`: `*.pem`, `*.pem.pub`, `keys/`
  - Error message sanitization in HTTP responses
  - `DEFAULT_HOST` changed from `0.0.0.0` to `127.0.0.1`

### Test Results

- **Total**: 170 assertions passed, 0 failed

---

## [1.0.0] - 2026-02-14

### Added

- Renamed gem from `kairos_mcp` to `kairos-chain`
- Bundle official L1 knowledge in gem
- Upgrade migration system (`system_upgrade` tool)
- htmx-based Admin UI for Streamable HTTP server
- Claude Code plugin marketplace support

---

## [0.9.0] - 2026-02-12

### Added

- Streamable HTTP transport with Bearer token authentication
- Puma web server integration
- Admin UI with L2 Context viewer

---

## [0.1.0] - 2026-01-15

### Added

- Initial release
- Layered skill architecture (L0/L1/L2)
- Private blockchain for auditability
- Skills DSL with Ruby AST
- MCP (Model Context Protocol) server via stdio
- Vector search for skills and knowledge (optional RAG)
- SQLite storage backend (optional)
- StateCommit for cross-layer auditability
- Skill promotion with Persona Assembly
- Tool guide and metadata system

[3.1.1]: https://github.com/masaomi/KairosChain_2026/compare/v3.1.0...v3.1.1
[3.1.0]: https://github.com/masaomi/KairosChain_2026/compare/v3.0.0...v3.1.0
[3.0.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.10.1...v3.0.0
[2.10.1]: https://github.com/masaomi/KairosChain_2026/compare/v2.10.0...v2.10.1
[2.10.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.9.0...v2.10.0
[2.9.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.8.0...v2.9.0
[2.8.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.7.0...v2.8.0
[2.7.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.6.0...v2.7.0
[2.6.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.3.1...v2.4.0
[2.3.1]: https://github.com/masaomi/KairosChain_2026/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/masaomi/KairosChain_2026/compare/v2.1.0...v2.2.0
[2.0.5]: https://github.com/masaomi/KairosChain_2026/compare/v2.0.4...v2.0.5
[2.0.4]: https://github.com/masaomi/KairosChain_2026/compare/v2.0.3...v2.0.4
[2.0.3]: https://github.com/masaomi/KairosChain_2026/compare/v2.0.2...v2.0.3
[2.0.2]: https://github.com/masaomi/KairosChain_2026/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/masaomi/KairosChain_2026/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/masaomi/KairosChain_2026/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/masaomi/KairosChain_2026/compare/v1.0.0...v1.2.0
[1.0.0]: https://github.com/masaomi/KairosChain_2026/compare/v0.9.0...v1.0.0
[0.9.0]: https://github.com/masaomi/KairosChain_2026/compare/v0.1.0...v0.9.0
[0.1.0]: https://github.com/masaomi/KairosChain_2026/releases/tag/v0.1.0
