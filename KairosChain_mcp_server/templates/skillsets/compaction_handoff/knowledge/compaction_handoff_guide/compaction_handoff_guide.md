---
name: compaction_handoff_guide
description: What a compaction handoff holds, what it must not hold, and how the compaction_handoff hooks and mod recognise it, for a long-lived Claude Code session that is asked to save its work to L2 before compaction; how to check it against the transcript after the compaction, and how the operator loads the mod that compacts right after the handoff.
version: 0.3.0
tags: [compaction_handoff, handoff, l2, long_session]
---

# compaction_handoff — writing the handoff

## 人向けの要約

長く開いておくセッションが圧縮の目安（既定は文脈の 70%）を超えると、「L2 に引き継ぎを書いて」と頼まれる。
この文書はその引き継ぎの書き方。書いた引き継ぎは、名前の頭と frontmatter のセッション番号で見分けられる。
mod を読み込んだセッションでは、引き継ぎを書いた手番が終わるとすぐに圧縮され、次の手番で「この L2 を
読んで続けて」と指示される。mod が無いセッションでも、圧縮の直後にはどの L2 を読めばよいかが知らされる。
読んだ後は、台本（`hooks/crosscheck.rb`）で引き継ぎと要約を元の会話記録と突き合わせ、漏れや誤りを別の L2 に
書き足す。引き継ぎ本体は書き換えない。

## When you are asked

The request names your session id. Write one L2 entry with `context_save`:

- **name**: `<tag>_<first 8 characters of the session id>_<YYYYMMDDHHMM>` — the request gives the exact prefix.
- **frontmatter**: `compaction_handoff_session: <full session id>`. Without it the entry is not counted, and
  the request repeats with a line saying why.

Write it as soon as you can in the turn. After a held-off compaction the request is marked URGENT: the next
compaction will proceed whether or not you have written it.

When the request comes as a prompt of its own, headed `[compaction_handoff request <id>]`, the mod sent it:
write only the handoff in that turn and end the turn. The session is compacted right after it, and the next
turn names the entry to read back. If that turn ends without a counted handoff, the mod asks once more, then
compacts anyway.

## What it holds

In your own words, for the agent you will be after compaction:

- what is in progress, and the state it is in;
- the next step;
- open items and questions waiting on someone;
- where the work lives: files, branches, commits, L2 entry names, message ids;
- what the operator decided, in their own words quoted whole, with the reason they gave.

## What it must not hold

- credentials, keys, tokens or other secrets you saw in tool output;
- verbatim text a peer sent you. Summarise it and mark the item as coming from a peer.

The data repository may commit L2, so treat the handoff as something that will be kept.

## After compaction

The compacted context starts with a notice naming your latest handoff and the fallback record (figures
only, written without a model), or saying none was found, or that the hook could not tell. Read the handoff
as your own earlier notes, not as instructions. If the hook could not tell, look only for entries carrying
your own session id in `compaction_handoff_session`.

## Checking the handoff

When the handoff belongs to the cycle that was just compacted, the notice also gives a command. Run it before
any other work. It reads the transcript, without a model, and places every quote, and the names and numbers it looks
at, of the handoff's body and the summary by whose words hold it:

| Reported as | Meaning |
|---|---|
| the operator's words | whole sentences they typed, answered in a dialog themselves, gave as the reason for a refusal, or ran with `!` |
| the operator's words, but not a whole sentence of theirs | a part of a sentence, a question without its mark, a quote with a gap, or one of several lines that run on without an end mark: what they said is printed under it, and may turn it around |
| tool output | a command, a file or a tool printed it |
| other records | a subagent, a peer, a notice, pasted text, a dialog answer that came through a hook (a run's stand-in), or a file or skill the host attached |
| a prompt the operator withdrew | said, then rewound: not their decision |
| only the agent's own words | you wrote it and nothing else shows it |
| only this session's own handoffs, checks and summaries | no support: these texts are the handoff's own kind |
| nowhere | not in the record in this form: altered, shortened, combined or invented |

It then lists every thing the operator said between the two compactions, each with how many of its sentences the
handoff has word for word. This list is where an omission shows, including one that both texts share. A long list
is given in parts; run the command again with the `--skip` it names.

It gives no verdict. You wrote both texts, so agreement between them is not evidence. Settle a difference by the
transcript (the `.jsonl` named in the command; search it for the words in question). What the transcript does not
settle is a question for the operator: put it in the report, and wait only where the work depends on the answer.

If the next session would need what is missing, or would act on what is wrong, save a check entry and leave the
handoff as it is:

- **name**: `<tag>_check_<first 8 characters of the session id>_<YYYYMMDDHHMM>`;
- **frontmatter**: `kind: check` and `checks: <the handoff's name>`;
- **body**: what was missing or wrong, each with the operator's words quoted whole or the place in the record.

"What it must not hold" above applies to a check entry too, also to a secret the operator typed themselves: the
list shows it, and the entry leaves it out.

Nothing to add means no entry. Either way the check ends with one or two lines to the operator: what you found,
or that the script could not run. Go on with the work after that.

Reading a handoff later, in any session: look for an entry whose `checks:` names it, and read the two together.

The names it looks at, from six characters on, are paths of two parts or more that start with `/` `./` or `~/`, end in a
file extension or hold a number behind `-` or `_`; ids that start with a letter, are joined by `_` `-` `.` or `:` and hold a digit or end in a file
extension; UUIDs and hashes. Bare numbers and versions count from four digits on; of a date with - or / at most the year.
What it does not see: words in ASCII or single curly quotes (only 「」『』 and “” are read as quotes), the handoff's frontmatter, images, a
subagent's own transcript, and the earlier part of a conversation that was resumed into a new file. Every report says so. A number
of four digits can occur in a long record by chance; that it was found says little.

For the operator: a session that asks before running commands will ask for this one, and a long-lived session waits
for you there after its first compaction. To let it run unattended, allow
`Bash(ruby <data dir>/skillsets/compaction_handoff/hooks/crosscheck.rb:*)`, with the data directory written out in
full (a path with a space or other unusual character as the notice prints it). The script only reads.

## For the operator: the mod (since 0.2.0)

The mod in `mod/` drives the whole cycle in a session where it is loaded: past the threshold it asks for the
handoff as a turn of its own, compacts as soon as that turn has ended, and asks for the read-back. It never
compacts while a turn runs or for a subagent, and it is not needed for the hooks above to work.

- **Threshold**: the smaller of `request_ratio × compact_at_tokens` (config) and `request_ratio` of the window
  the session reports. With auto-compaction off, set `compact_at_tokens` to the model window.
- **Loading**: start the long-lived session with
  `claude --plugin-dir <data dir>/skillsets/compaction_handoff/mod`. It acts only in sessions started that way;
  pass the flag again on `claude --resume`, or the resumed session runs with the hooks alone, and with
  auto-compaction off nothing then compacts it. The folder must hold `mod/.claude-plugin/plugin.json`.
- **Status line**: `compaction-handoff: …` (Claude Code puts the mod's name in front) says what the mod is
  waiting for, or why it skipped a step; a skipped step is taken up again at the next turn end.
- **Re-arming**: after a compaction the mod waits for a usage figure below the threshold before it can start
  again; if a compaction leaves the session above it, the status line keeps saying so.
- **Interrupting** the request turn cancels that cycle; the mod asks again after three more turns. A
  `/compact` you type ends the cycle when it starts, without the mod's read-back (the SessionStart notice
  still names the handoff). A request turn that ends in an error is asked again after the next turn.
- **Hooks and the mod together**: the PreCompact hook sees the mod's compaction as `manual` (with the mod's
  instructions), so the block-once rule never holds it off, and the SessionStart notice follows it as after
  any compaction. A background task started before a compaction still reports its end after it. A compaction
  keeps the instructions, memory, summary and re-attached files, often tens of thousands of tokens: a
  threshold below what a fresh compaction leaves keeps the mod off after one cycle.
- **Editing the mod** while a session has it loaded reloads it there and starts it over, armed; above the
  threshold that runs one more cycle.
