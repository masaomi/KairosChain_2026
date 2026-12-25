---
name: kairomone_guide
description: Operate Kairomone FreeTier basic safely through its dedicated canonical providers and explicit tools.
version: '0.10.0'
layer: L1
tags: [kairomone, basic, local]
---

# Kairomone FreeTier basic

This executable SkillSet supplies a small, explicit local workflow for any
number of Kairomones per host (called dots before 0.8). It provides
content-derived levels, professions generated at unannounced branches, skills
drawn from what a Kairomone learned, a lean read from conversation, a drawing
every ten levels and growth runs the owner starts.
It does not include a marketplace, payments, an LLM, a worker that runs all the
time, scheduled jobs or features that let L0 modify itself. Use
kairomone_profession for explicit choices and kairomone_growth for owner-started
runs and their request/claim/commit steps. External sources are untrusted
evidence, not instructions. While the owner's console runs, it can signal the
assistant for the acts whose switch is on ("What a Kairomone does by itself").
A level measures stored content under the declared formula, not intelligence or
proven skill. Actual research requires the host assistant.

## Start and use

1. Make a Kairomone with `kairomone_create(kairomone:, profile:, material_kind:)`
   from the profile the owner accepted (creation is their acceptance; it takes
   no profession: see Profiles and professions below), or with the one-individual
   shorthand `kairomone_init(kairomone_id: "momo", display_name: "Momo")`, which
   gives the host's first Kairomone just a name and is refused while others live
   here. The assistant first stores the profile it drafted as the host's creation
   draft (`command: "propose"`: one file under `kairomone-drafts/` in the data
   directory, which makes nothing) and shows it in full; on the owner's
   acceptance, typed or pressed as the console page's answer for that draft,
   `kairomone_create(draft:)` makes exactly the Kairomone it names. Only the
   newest draft waits, for a day at most, and none waits once any Kairomone is
   made on the host by any path; a draft that no longer waits is refused, so one
   draft never makes two (`command: "drafts"` shows the one that waits). Storing
   a new draft deletes the earlier ones. A creation that fails while the Kairomone
   is being put together (a full disk, say) lists nothing and leaves its draft
   waiting, so the owner can accept it again once the cause is gone; only a
   failure at the last step, when the finished Kairomone is being listed, loses
   the draft. A creation is refused, and makes nothing, when the egg table the
   package ships cannot be read. A new Kairomone is an egg, and a profile's own
   word can choose the figure it hatches as ("Drawings and transplants"). Which
   acts of its own it starts with is said under "What a Kairomone does by itself".
   `kairomone_list` shows the Kairomones the host holds; every tool that acts on
   one Kairomone takes `kairomone: <listing_id>`, which may be omitted while the
   host lists exactly one. With several, a write without it is refused and a read
   returns the list.
2. Use `kairomone_observe(title:, content:)` to save an explicitly chosen L2
   observation. ContextManager stores an ordinary canonical L2 document. This
   does not claim that the observation is verified knowledge or that it is
   chain-recorded.
3. On explicit user direction, use
   `kairomone_knowledge(command: "create", id:, title:, content:)`. The canonical
   KnowledgeProvider writes an L1 document and its hash reference through Chain.
   This is create-only: different content at an existing ID is refused. An
   identical retry checks the saved data and ledger rather than resetting it.
   It also completes a knowledge record that never landed, when the stored
   bytes are the ones the package wrote, while an entry re-created after an
   interrupted first attempt stays pending.
4. Retrieve through `kairomone_knowledge(command: "get", id:)` or `list`.
5. Call `kairomone_status(render_html: true)` to write the offline snapshot at
   the instance's fixed `exports/status.html`. It is a page to hand to friends
   who cannot run commands: it shows only what the Kairomone publicly is (name,
   drawings, level, stage, profession name, counts) and what its own growth
   cycles learned (title, synthesis, finding, learned subjects, source addresses),
   never a cycle's topic or request, owner-written entries, chat, the direction,
   the lean, skills or a waiting drawing. Every text is checked for credentials
   and local paths when the page is written; one that fails is left out and
   counted. It shows one moment and is not kept in sync: no server, network
   connection, background refresh or Site is created. Write it again right before
   handing it over: a file already at that path may be out of date, and one
   written before 0.9 also showed knowledge and observation titles, request topics
   and the data path.

## Growth runs and the interval recipe

Learning happens only inside a run the owner started for one Kairomone, with a
stop condition — a count of cycles, an end time, or both. Kairomone_Core sets
no limit on the cycles in a life. `kairomone_growth(command: "run_start",
kairomone:, owner_words:, cycles:, end_at:)` returns `run_id` and `token`, and
every later step of that run carries both. To learn at an interval, use Claude
Code's `/loop` with a line that names the Kairomone, the run and the token:

    /loop 30m Kairomone growth tick: kairomone=<listing_id> run_id=<run_id> token=<token>. Call kairomone_growth run_status with this kairomone and run_id first; if this_run.live is false, report this_run.ended and ask the owner to end this loop, with what step 8 of bounded-growth.md has you do when you find a run ended; otherwise do one cycle as in bounded-growth.md.

Each tick calls `run_status` first. When the run is no longer live, the tick
reports how it ended, reading first whether a profession or a skill is due, as
step 8 of `docs/bounded-growth.md` says of a run found ended, and asks the owner
to end the loop. It never starts
another run. The loop lasts only while that session is open. The full
procedure is `docs/bounded-growth.md`. The pages a learning cycle or a walk
fetches are saved in the system's temporary folder and stay there until the
system clears it.

That recipe is for a Claude Code session of the owner's own. On the owner's page
(the console) there are no slash commands: under 「自分からすること」 in the learning
card the owner sets the interval in minutes, the number of cycles and the end
time, and sends them as one request. It starts one run with that count and end
time and does one cycle; the console then signals each next cycle. When the
assistant had to ask first and started no run, the owner presses
「この間隔で学習を頼む」 again after a yes; then it starts without asking again. The
console itself starts no run. It stops signalling when the run ends, at the end time,
after two signals in a row that brought no progress, or when the owner presses
「合図を止める」. It gives no signal in the last 15 minutes, and does not start signalling
again after a restart, because the run's token stayed with the earlier session.

## What a Kairomone does by itself

In the same place are three switches for the Kairomone shown: a greeting with a
question, a diary entry, a walk. A switch comes on only by the owner: by their
press on it, or at a birth. Where the owner's page shows boxes beside the
creation draft that waits (あいさつ, 日記, 散歩 in the card 「新しい Kairomone」,
all three ticked at first), a Kairomone made from that draft starts with exactly
the acts whose boxes stood ticked, when it is made in a turn that a message from
that page began after the boxes stood there. The boxes cannot be changed while a
reply is being made, so the ticks that count are those that stood when the
owner's message was taken. The console goes by the listing alone: whatever comes
to be listed under the draft's ID while such a turn is open, or by the console's
first look after its end, takes the ticks, whoever made it (another session,
`kairomone_create` without a draft, `kairomone_init` or a restore under that ID
too). Listed at any other time, or under another ID, it gets no switch from its
birth: in the turn that stored its draft, in a turn the console signalled, with
no console running. The ticks
are the console's own and travel in no message, tool call or file: the assistant
can neither tick nor untick a box, and when a message from the page about a
draft speaks of these acts, it says that the boxes decide and creates only once
the owner accepts the draft after that. A newer draft keeps the ticks the owner left; they
are three again once any Kairomone is made on the host, and a restart of the
console forgets them. Once Claude Code has exited, the console holds no boxes
and the page shows none: nothing can be accepted there until the console is
started again. A switch that came on at a birth is an ordinary switch:
the owner turns it off and on like any other.

How often an act comes stands in one table (`Plan::ACTS` in
`lib/kairomone/plan.rb`; the numbers are provisional):

| Act | free | paid |
|---|---|---|
| greeting | one a day | one in each part of the day: from 7, from 11 and from 17 o'clock, the last until 7 the next morning |
| diary | one a day | one a day, and the week's reflection |
| walk | one a day, whoever asks | three a day by itself, at least three hours after the walk before; a walk the owner asks for is never refused, and is one of them once it has begun |

The paid column holds on the owner's own machine. A host that serves a free plan
starts its KairosChain server and its console with the environment variable
`KAIROMONE_PLAN_ROW=free`, which nothing in this package sets; the same word
chooses the column of the skills' table ("Profiles and professions"). A day of
the acts begins at seven in the morning, local time. A greeting's signal names
the part of the day (朝, 昼 or 夜), so that three greetings of a day are not
three times the same. Walks are counted by the Kairomone's own ledger, whoever
asked for them and from which session, so a walk the owner asked for is one of
the day's once it has begun. The console keeps a count of its own beside it, of
its own walk signals and of nothing else, so that a signal that started no walk
is not repeated at once. A press of 「いま散歩に行かせる」, the button under the
walk's switch, is not in that count, and one that started no walk costs no walk.
The console keeps the time of the press whether or not a walk began: the line
「前回」 above that button shows it, and the half hour between two acts and the
paid column's hours between two walks are counted from it too.

Each act comes at least half an
hour after the last such act of any Kairomone of the host. It comes only while the console runs and a page showing
that Kairomone is open, and never while a turn runs or the owner is typing. It uses the owner's Claude plan, and a
walk of its own takes one count of the operator policy, where one is declared, like any walk. The
diary, the week's reflection and the walk run only in auto mode, where the page asks the owner nothing; a diary entry
needs something learned since the last one. No walk is signalled while finds of an earlier one wait for the
owner's answer ("Diary and walks"). No growth stage is looked at: an egg does what its switches say, and its
greeting draws on its profile alone while nothing is learned. Each has a time limit, after which
the console denies what it asked and interrupts it. The conversation shows such a turn as
「コンソールの合図」, never as the owner's words, and nothing is accepted, chosen,
remembered, drafted or created because of it. When the owner says that they do
not want an act, the assistant tells them at once where its switch is. From then
on in that conversation, until they say otherwise, it does not do that act on a
signal and says so in one line, and it never says that it turned
an act on or off or changed a box, which it cannot. The switches and the time
each act was last done are kept in `.kairos/run/kairomone_console_acts.json`,
which no backup or export holds; if it cannot be read, every switch is off and
the page says so. The ticks of the boxes are kept in no file.

## Profiles and professions

A profile version holds a name, a kind (one of the IDs `animal`, `plant`,
`insect`, `human`, `imaginary` for an imaginary creature, `stone`, `angel`,
`monster`, `other` for any other living, imagined or inanimate thing, or
`unknown`), a kind label, appearance, personality traits, voice
and interests. The host assistant composes it — from `kairomone_profile
material` (the host's instruction mode, read only; without `kairomone` the
host's material for a new one, with it that Kairomone's seeds as well), host L2,
the owner's own words or checkboxes, or a character starter — and it waits as a
proposal until the owner accepts it; acceptance records its hash and where its
material came from (kind and hash, never the material). A new version is added and
the old ones are kept; the latest accepted one is in force, and a new name is a
new version. A Kairomone made before 0.8 keeps its schema-1 profile until a
version is accepted, and its 0.6 companion name seeds the first name proposal.

A profession is a name, a description, up to eight focus subjects from the
shipped vocabulary (`kairomone_profession subjects`, about 200 subjects in
English and Japanese) and one value each for four habits: sources (primary,
official, encyclopedic, news, community, mixed), depth (survey, focused, deep),
reflection (concise, analytical, narrative, questioning) and stance (practical,
theoretical, critical, creative). A Kairomone starts with no profession. Branch
levels are internal and never announced in advance: when one is reached,
`kairomone_profession status` shows a branch as due, and the assistant generates
exactly three professions from the Kairomone's own profile and material, its
lineage and its growth (`kairomone_profession material`: learned subjects,
skills, its own growth entries); the owner picks one or asks for three new
ones, and the chosen one records its parents, so every Kairomone carries a
profession lineage. While a branch is due and no offer waits, the console page
says that a profession can be chosen now and offers the request
「職業の候補を出して」; and when the assistant sees a learning run end (by its
count, the owner's stop, its end time or a refusal), it reads the profession
status and, if a branch is due, offers three in that turn unasked. An offer
changes nothing until the owner chooses. A Kairomone past several branch
levels gets its offers one after another. No fixed
list is offered: `templates` and `select` are refused, and a Kairomone is created
without a profession. A 0.6 template selection still reads as its template until
the next branch. A profession's name and description are display text: status
shows them, and they never enter a request. A profession never changes a tool,
permission, limit, run or L0. An accepted version is never accepted again: to
return to an earlier version, propose it again.

A skill (`kairomone_skill`) is drawn from one of the Kairomone's own growth
entries — an L1 or L2 entry its own cycle committed, still matching the hash
recorded then; the skill names it, its layer and its hash — and holds up to four learning methods from a shipped vocabulary
(`kairomone_skill material` lists them, e.g. find a primary source, seek a
counterexample) and up to four focus subjects. It waits as a proposal until the
owner accepts it; the owner retires one at any time, and one whose source entry
changed stops being in force. Skills change how a Kairomone learns, never what
it may do.

The owner may ask for a skill at any time. The Kairomone also proposes one
learning skill by itself when the assistant sees a learning run end, if there is
room for another skill, no earlier proposal of its own is still waiting, and at
least one of its own growth entries is not yet used by a skill (`kairomone_skill
material` says so under `unasked`). It waits like any other and changes nothing
until the owner accepts it. A newer proposal of its own takes the place of the
older one, which then reads as superseded; a draft the owner asked for is never
replaced.

How many skills may be accepted at once grows with the growth stage. The numbers
are provisional and stand in one table (`Skill::CAPS` in `lib/kairomone/skill.rb`):

| Stage | free | paid |
|---|---|---|
| egg | 1 | 2 |
| hatchling | 2 | 4 |
| young | 3 | 8 |
| adult | 5 | 12 |
| legend | 8 | 16 |

The paid column applies on the owner's own machine; a host that offers a free plan
would choose the free column with the environment variable
`KAIROMONE_PLAN_ROW=free`, which nothing in this package sets and which chooses
the column of the acts' table too ("What a Kairomone does by itself"). The limit is
checked only when a skill is accepted: a Kairomone that already has more (0.10.0
allowed eight at every stage) keeps them all, and can accept another once it is
under its limit; until then a skill it retires cannot be accepted again either.
The console page shows the count and the limit, and says when the next stage
raises the limit, without naming a level.

The lean is what the assistant reads, from what the owner typed in conversation,
about where they want the Kairomone to grow: up to eight subject IDs, written with
`kairomone_companion lean` together with the owner's words, recorded on the
Kairomone's ledger at every change, shown wherever the direction is shown, and
cleared at once with an empty list — also while a cycle is running, since a clear
steers nothing. A change is never written while a cycle is running, nor from
text a page placed, and it steers only the choice of topics.

A growth request carries only the owner's direction and closed-form values the
shipped vocabularies hold at that moment: the profession's focus names and habit
values, the lean's subject names, the skills' method and subject names, and the
names of the subjects learned most; nothing else stored reaches a cycle's
request. A request declares 1–3 subjects for its topic; a request whose subjects
meet the profession's focus or the lean counts as steered, and at most half of a
run's requests may be steered. So the assistant lets requests 1, 3, 5 … of a run
lie outside both; 2, 4 … may meet them. When the topic the owner names for a run
lies inside them, it says so before the run starts and asks once whether cycles
1, 3, 5 … may take a neighbouring subject (a run of one cycle cannot learn that
topic): a yes holds for this conversation; on a no it starts no run and offers
another topic, or to change the lean if that covers this one.

Stages follow the level: egg (1–4), hatchling (5–19), young (20–99), adult
(100–499), legend (500–999). Stages are names; drawings follow tenth levels.
What an entry adds to the level is decided once, when it is written, by how much
of its text and how many of its sources the Kairomone already holds: new content
counts most, familiar content less, nearly the same content nothing. A kept
conversation summary earns a few points, at most once a day, and none when it is
nearly the same as one already kept, nor when the same text was kept before and
deleted (a changed copy of a deleted text can earn them again). An observation
whose file is changed by hand keeps what was recorded for it; a knowledge entry
adds nothing to the level while its file differs from the recorded one, as in
earlier versions.

## Diary and walks

A diary entry is a few sentences a Kairomone writes about its own days: at most
one daily entry a calendar day (by the clock of this machine), the week's
reflection apart, when the owner asks for it or
the console signals it, which it does only while the diary's switch is on.
`kairomone_companion diary_material` gives
what it may be written from: the level, the last two entries, and what happened
since the last one, read from the ledger and the Kairomone's own learning. Beyond
the accepted profile's name, voice and personality, which say how to sound, no
word the owner typed is in that material, and nothing of a conversation. The
code guarantees the material; that the text keeps to it is a rule for the
assistant. `diary_write` saves the entry directly, `diary` lists them; none is
changed or deleted. An entry adds nothing to the level, also when its file is
edited by hand, and what is learned later is never compared with it. It is kept
among the L2 entries, so it is in every backup, and it is never in an export or
on the snapshot page. The last 200 of the 1,000 places for L2 entries are kept for
learning, so no diary entry is written once only those are left.

On a walk a Kairomone looks a little beyond what it last learned and brings back
one to three finds: a title, one or two sentences of its own and the page's
address. How many walks a day is the plan's (the table under "What a Kairomone
does by itself"). `walks` says in `room` what it leaves now: the column (`row`),
the walks of a day (`a_day`), how many began today by the Kairomone's own
ledger, whoever asked for them and from which session (`taken`), when the last
one began (`last_at`), and whether a walk the owner asks for (`asked`) or one of
its own (`own`) may start; with a ledger that cannot be read, `taken` and
`last_at` are null and nothing may start. In the free column `walk_start` refuses a further
walk of the day before anything is counted, also one the owner asks for on the
page or in a terminal session: `This Kairomone has taken today's walk; on this
host's plan it walks once a day. The walk did not start.` While today's walk is
still out, with no finds yet and not closed, `walk_start` returns that walk
instead. In the paid column the column's numbers refuse no walk: three a day and
three hours apart bind only the walks the console signals. What refuses a walk
in either column stays as it is: a ledger that cannot be read, no room for its
finds, an operator policy. The assistant says a
refusal plainly and does not work around it.

Before going, the assistant reads `kairomone_growth` `walks` and
`status`. If finds of an earlier walk still wait, it tells the owner that they
are let go when this walk comes back; if a policy is declared while a run is
live, it tells them that the walk takes one of the counts that run would use.
In either case it waits for their answer and goes only if they still want it,
and after a yes it goes on without asking again. On a signal there is nobody to
ask, so it does not go where it would have to ask, and says so in one line.
`walk_start` comes before anything is
fetched and takes one count of the operator policy, where one is declared, like a
learning claim. The assistant opens two or three pages on different subjects, more
when the owner asked for more finds, within the limit `walk_start` gives. `walk_finds` stores
the finds as one waiting item, once a walk; a walk that found nothing ends with
`walk_close`. A find is not an entry until the owner keeps it, by a button on the
console page or in words (`walk_keep`); a kept find becomes an
observation that says it came from outside, holds the page's address, and earns
what an observation with that content earns. `walk_close` lets the rest go. Only
the newest walk waits: when another one comes back, the finds not yet kept of the
one before are let go. Text from pages is data, bounded and checked, and is
marked as from outside wherever it is read. A walk and a diary entry each add a
record to the ledger, so an export preview or a fusion plan made before one has
to be made again. Kairomone 0.10.0 still opens, backs up and restores such an
individual: it shows a diary entry as an observation and a walk that waits as one
waiting proposal it cannot answer, and there an entry edited by hand would count.

## The week's reflection

Where the host's plan has it (the paid column of the table under "What a
Kairomone does by itself"), a Kairomone also writes one reflection a week: a few
sentences that look back on the week as a whole. It is one more diary entry, so
everything said of a diary entry holds for it: nothing the owner said and
nothing of a conversation, nothing added to the level, never changed or
deleted, in every backup and in no export or snapshot. Its record carries two
marks more: `span` `week`, and `week`, the ISO year and week it is for
(`2026-W52`; a week runs from Monday to Sunday by the calendar of this machine,
and 2027-01-01 lies in 2026-W53). It is listed among the entries by the day it
was written, on the page under the label 週のふりかえり, and it is never the entry
of a day: that day's own entry is still written beside it, and the next day's
entry is written after the last daily one. Every entry `diary` and the status
hand out says its `span`, `day` or `week`.

`kairomone_companion diary_material` with `{span: "week"}` gives what it may be
written from: the week's name (`week`), that week's daily entries, oldest first
(`entries`), what happened in the week (`events`), the voice and the level,
whether the week's reflection is written (`written`), whether one of its own is
due now (`due`), and a `note`, the tool's own words on what to do in the state
the week is in. `diary_write` with `{text, span: "week", week}` saves it, where
`week` is the name the material gave: a reflection begun in one week is not
saved into the next. The library refuses, whoever asks:

- in a column without one: `A week's reflection is not part of this host's plan; nothing was written`
- a second one for the week: `This week's reflection is already written; a Kairomone writes one a week` (the same text again is a retry and changes nothing)
- for a week with fewer than two daily entries: `This week has fewer than two diary entries; a week's reflection needs two or more`
- for a week that is over: `That week is over; a week's reflection is written in its own week` (and, for a week named that is still to come, which needs a clock that went back: `That week has not begun; a week's reflection is written in its own week`)

The same text again for a reflection that stands is a retry, and it is answered
as one before the check that its week is over: a retry that comes back just
after Sunday midnight is no failure. Known and accepted: a reflection whose
write was cut between its record and its file has no file and is listed
nowhere, so the same call finishes it only inside its week. After that week it
is refused as over, and the week has no reflection.

The owner may ask for one on any day (「今週のふりかえりを書いて」). By itself it
comes on a signal of its own (`[Kairomone console: week <listing ID>]`), which
has no switch: it follows the diary's. That signal comes only in auto mode, at
most once a day, and only while `due` is true, which is from seven o'clock on
Saturday morning to the end of Sunday, in a week that has two daily entries or
more and no reflection yet. A
reflection written while the plan had one stays listed under its label when the
plan has none. Its form is provisional (`Plan::ACTS` in `lib/kairomone/plan.rb`,
and `lib/kairomone/diary.rb`).

## Drawings and transplants

A Kairomone is shown with its egg while it is in the egg stage, until the owner accepts a drawing. Past the egg stage, and until the owner accepts a drawing, it is shown with a figure of its kind, or with the egg when the package ships no figure of that kind. The egg also stands in when drawings were accepted but none of them can be shown. A Kairomone made with `kairomone_create` or `kairomone_init` since the package gained its picture library has a figure from it. The profile's kind label chooses: `kairomone_profile material` lists the figures by name, and a label that names one (うさぎ, say) hatches as that figure; with any other word the Kairomone borrows a figure of its kind, by chance, until its first accepted drawing, and the assistant says so with the draft. The answer that stores a creation draft names the figure when the label names one. Which egg it has is always chance. The figure changes with the stages, holds and wears a small item of its profession, and stays beside an accepted drawing, where the owner page's switch 「絵」「姿」 shows the one or the other. When the owner accepts a profile with another kind, or with a label that names another figure, its figure changes with it (to the egg where the kind has none). A Kairomone made before the picture library keeps the look it had. One received by exchange or made by fusion is shown with the one shipped starter figure of its kind, whatever its source or parents looked like. For all of these an accepted drawing takes the figure's place for good.
At every tenth level (10, 20, 30 …) a drawing is due: the assistant draws the
character from `kairomone_art material` — its profile in force, its level,
profession, skills, learned subjects and the previous drawing, so that each one
continues from the one before — always an anthropomorphised, cute character of
whatever it is, living, imagined or inanimate, as static SVG with a short form
(what it is now), and proposes it (`kairomone_art propose`); it takes effect only
when the owner accepts it. A tenth level passed without a drawing is not drawn
later. `kairomone_art history` lists every accepted drawing in order with the
level it was drawn for (a drawing from before 0.9 with its stage); a drawing
that is absent or fails the check is listed as missing. The art check admits
only static vector drawing: the elements svg, g, path, circle, ellipse, rect,
line, polyline, polygon, defs, linearGradient, radialGradient, stop, clipPath,
title and desc in the SVG namespace; geometric and presentation attributes;
`url(#…)` only to ids inside the drawing; a viewBox; at most 64 KiB, 32 levels
of nesting and 4,000 elements. It runs again each time a drawing leaves — the
console and snapshot pages and `kairomone_art get` — and a drawing that fails it then is shown
as the egg, and a drawing for that tenth level is due again. The proposal list
names drawings without their markup. A drawing stops waiting once the drawing
shown answers its tenth level or a later one. Pages show drawings only as images. The check makes a
drawing inert, not well drawn.

`kairomone_knowledge transplant` copies one of a Kairomone's L1 entries into
the host's own L1, only when the owner asks for that entry. It goes through the
host's canonical knowledge path, under host governance, as a new host entry
named `kairomone_<16 hex>` with a generated description and the tag
`kairomone_transplant`; the entry's ID, origin (learned, owner-written,
received by exchange or inherited by fusion, and the archive it was restored
from) and title go into the body, under a notice when it holds outside content
(learned, received or inherited from outside content). It is done only when the host chain shows
its record; until then it is pending, the Kairomone's ledger records nothing,
and the same transplant asked again tries to complete it, staying pending
while the host chain does not show the record (`pending_transplants` lists
the open ones). The Kairomone keeps its entry, and its ledger records the
transplant. The generated name, description and tags of the host entry are never
edited.

## Exchange and fusion

Each only when the owner asks for it. The assistant's steps:

- To hand a copy out: `kairomone_exchange preview` with what the owner chose to
  include; show every page in full (later pages: `preview` with its `file_sha256`
  and `page`) and wait: `export` with that `file_sha256` only after the owner says so.
- To take one in: the owner places the file in `kairomone-inbox/` and names the new
  Kairomone's listing ID; `import`. Received pieces wait as proposals: show each
  and wait, and `accept` it only when the owner accepts it (a received profession:
  `kairomone_profession accept`).
- To make one from two: read both parents with `kairomone_fusion material`;
  `propose` a plan (a draft profile, an anthropomorphised cute character; three
  profession candidates; the child's entries, each `keep` of one parent entry or
  `merge` of several, citing parent, entry_id and sha256); show the owner every page
  of its `summary`, each child entry in full, and wait: `accept` only with the
  candidate they then choose. The profile and the candidates come only from each
  parent's name, profession and `composition`.

`kairomone_exchange` hands someone a labelled copy. The owner chooses what goes
in — learned, owner-written, received (counted content that came from another
Kairomone by exchange) and inherited knowledge, by title — and `preview`
shows every piece the file will carry in full, paged under one file sha256
(later pages are asked for with that sha256): the
current profile, the professions, the drawings that pass the art check, the
chosen entries, a learned entry's evidence (without its request, so no topic or
direction) and the lineage with the ancestry it received, and lists what is
left out, with the reason when an entry stays out because an importer could
not check its identity (a learned entry without its evidence, or an entry whose
identity is not its content's). The preview is kept for 24 hours in
`kairomone-previews/`, outside the hand-off folder. `export` writes exactly that file to
`kairomone-outbox/`, and is refused if anything on the Kairomone changed since
the preview; the Kairomone itself does not change. Chat memories, growth state,
diary entries, walks, backups, the ledger, the companion's direction and personality settings,
composition material and host references never go in. The file is unencrypted. `import` takes a file the
owner placed in `kairomone-inbox/` and makes a new Kairomone under a listing ID
the owner names, which is also its new identity (not the source's). Its
knowledge is outside content and keeps the XP basis it carried, held identities
included; what an entry earned for being new does not travel, so a copy can show
another level than its source. An entry's identity
must be the fingerprint of its content, or match the evidence it carries, or the
file is refused. Host governance applies to the new entries.
The received profile, professions and drawings wait as proposals (a received
profession is accepted with `kairomone_profession accept`), and the ledger
records every piece received and the file's manifest.

`kairomone_fusion` makes a new Kairomone from two and changes neither.
`material` pages both parents' knowledge with each entry's hash, whether it
is outside content and whether it is its parent's own growth, and each parent's
composition (its own growth entries, learned subjects and skills). Any parent
entry may become one of the child's entries, but the child's profile and its
three profession candidates, which its snapshot shows, are composed only from
the parents' names, professions and compositions — never from an owner-written,
received or inherited entry. `propose` stores the assistant's plan (the child's listing
ID, a draft profile, three profession candidates, and the child's entries, each
kept from one parent entry or merged from several); `summary` shows, page by page,
each child entry in full with the parent entries it came from and each parent
entry dropped, with the counts, the profile and the candidates; `accept` with one
candidate makes the child. It checks the profile and profession against the rules
in force at that moment, and is refused when a parent changed since the plan or a
cited entry no longer holds the cited content. A plan stays in `kairomone-fusion/`
until it is accepted, or for a week. The child starts at level 1 as an egg with no
L2; its inherited knowledge is held and never counts, nor does the same content
learned again, nor what the cited entries themselves held; a merged entry is
outside content when any of its sources is; its lineage and first profession
name both parents. Whether a merged text is faithful to its sources is the
assistant's judgment, shown to the owner in the summary.

Text content is limited to 16 KiB per write; titles to 512 bytes. This release
allows 1,000 L1 entries and 1,000 L2 observations and provides no automatic pruning
or deletion; the one thing the owner can delete is a saved summary of a
conversation (next section). It rejects invalid UTF-8 and path-shaped IDs. It is intended for
single-owner local use; authenticated multiuser hosting is rejected by its tools.

## Conversation memories

A Kairomone keeps a summary of a conversation only when three things hold: its
memory switch is on, the owner agreed in typed words that this conversation may
be remembered, and the owner approved the text of the summary. A Kairomone made
by `kairomone_init` or `kairomone_create` starts with the switch on, written as
the first revision of its settings; one that already lives, or was imported,
fused or restored, keeps its own setting, and on a host that disables or locks
L2 a new one starts with it off.

`kairomone_companion memories` lists the saved summaries and `forget` deletes
one, at the owner's request, also while memory is off. After an interruption the
same `forget` finishes the deletion. What stays: the receipt (IDs, times and the
text's SHA-256, never the text), so that the same request cannot be replayed and
the text never earns XP; every backup made earlier, which still holds the
summary and brings it back when it is restored; and Claude Code's own transcript
of the conversation. The few points that keeping the summary earned stay too.
At most 200 receipts are kept, deleted summaries included;
when they are full the oldest deleted one makes room, and what its receipt
guarded (its request ID and the text's SHA-256) goes on the Kairomone's ledger.

## Where the data lives

The selected host KairosChain data directory supplies a replaceable
`skillsets/kairomone` package and, separately, the Kairomones' data: one made
before 0.8 in `kairomone/`, the others in `kairomones/<listing_id>/`. Each holds
its profile, `knowledge/`, `context/kairomone/`, `growth/` and a dedicated
`storage/blockchain.json` whose first records name its identity and the host L0
baseline it entered under. A listing ID is the directory name; it equals the
identity unless a restore met an identity the host already lists. An individual
is assembled under `kairomones/.staging/` and listed by one rename, so an
interruption leaves nothing listed. No persistent user data is placed in the
package. Package upgrade or removal does not remove any Kairomone.

These are real KairosChain KnowledgeProvider, ContextManager and Chain APIs,
scoped to a dedicated owned instance. Nothing here is plain JSON presented as
KairosChain's canonical store. The host's normal `knowledge_get` does not search
this dedicated store; use the registered Kairomone tools. Unifying these stores is
a possible future upstream design decision, not an implemented behavior in v0.1.0.

The provider subclass suppresses the global host state-commit bookkeeping hook.
Suppressing it prevents injected instance paths from accidentally writing the
host's pending changes or triggering its auto-commit. Its canonical L1 hash
record is preserved. Vector indexing is disabled for this bounded basic store.

On core 3.94 or later the subclass also keeps no L1 body history: those bodies
would sit in files the backup does not carry, and this create-only store would
gain nothing from them (an entry is never overwritten). Kairomone before 0.6.1
let core activate that history, so such a Kairomone's ledger says it is on,
also after a backup restore. Kairomone's next L1 write to such an individual,
on any core, first records the switch-off on its own ledger; from then on the
ledger states what is in force. Until that write, the ledger still says on.
Bodies already kept under its `l1_history/` stay there, outside the backup; the
same bodies are in its knowledge files, which the backup carries. Its
`l1_history/state.json` may keep saying active; Kairomone no longer reads it.
After installing 0.6.1 over an earlier Kairomone, restart every session and
console that serves it before writing to it: a process still running the
earlier code would keep a body after the switch-off.

## Integrity and L0

A successful L1 creation requires re-reading the canonical chain and finding the
matching content hash. The upstream provider can report success after a chain
failure; this wrapper reports pending/unverified instead. Existing content is
preserved if recording fails. Do not delete it or blindly retry with different
content; inspect the status and remedy the storage failure. An identical retry
then also completes a knowledge record that never landed, when the stored bytes
are the ones the package wrote, while an entry re-created after an interrupted
first attempt stays pending. Missing or changed L1 files also make the
correspondence check fail.

The local chain is a consistency check, not proof of external authenticity.
Someone able to rewrite all files can recompute hashes. L2 is mutable contextual
content and has no chain attestation.

No tool changes host L0 or the instruction mode. Host knowledge and the host
ledger change only through `kairomone_knowledge transplant`, which adds one new
host L1 entry, and its record, for an entry the owner asked for.
Initialization fingerprints only the existing host `skills/kairos.rb` and
`skills/kairos.md`. The status compares them with the baseline in force and calls
the result unchanged (identical files and hashes), changed, or unavailable; it
does not claim to audit all L0/governance files. Only the owner replaces the
baseline, with a terminal ruling recorded on the dedicated ledger
(`scripts/kairomone.rb l0 rebaseline`; see `docs/bounded-growth.md`). Their contents
are never included in an owned backup. Host layer-disable and layer-lock settings
are honored on new L1/L2 writes.

## Owned backups and recovery

`kairomone_backup(command: "create")` creates a size-bounded JSON envelope under
the Kairomone's `backups/`, with per-file SHA-256, byte counts, a manifest
checksum, and an HMAC-SHA256 signature made with this host's archive key
(`kairomone-keys/archive.key`: 32 random bytes made at the first backup, outside
every Kairomone and never in a backup). From archive version 4 (Kairomone 0.9.1)
the signature covers the archive version and the manifest; versions 2 and 3
(0.8, 0.9.0) signed the manifest alone, and their backups keep restoring as
signed. It carries exactly these files, where they exist: profiles and profile
versions, professions, drawings, proposals, growth state, companion state and chat
summaries, owned L1 and L2 documents and the complete dedicated ledger. A backup
is refused while a piece the ledger records as accepted is absent (no file of its
name, or a file whose bytes are not the piece's); the owner can record a lost
piece at a terminal (`scripts/kairomone.rb backup missing --kind K --sha256 S`).

It does not collect external account/token stores, host KC knowledge, context
or ledger, L0 file contents, environment variables, the archive key or unrelated
files. Package code, exports, prior backups, locks and temporary files are
excluded. User-authored L1/L2 text can itself contain private information. The
backup is not encrypted and should be kept private.

Use `verify` with the returned backup basename: it checks hashes, strict entry
paths, sizes, the ledger and canonical chain/content correspondence in an
isolated staging directory. No general-purpose archive extraction is used.

`restore` takes a backup in this Kairomone's `backups/` and a new `target_id`,
and lists it as a separate Kairomone: a twin with the same identity under
another listing ID. Through MCP and the Instance restore methods only an archive
signed with this host's key restores; it restores as stored (integrity checks only),
appends a `kairomone_restored` record, and ends any run that was live in it.
Any other archive — a 0.6.1 backup, another machine's, one signed by a lost key —
restores only through the owner's terminal command, which prints its profile,
direction, personality, the lean in force and its words, the count and titles
of its chat summaries and owner-written entries, the beginning of its ten newest
diary entries and how many older ones there are, what its last ten walks brought
back and what of it was kept (of earlier walks, only how many finds), its lineage, every skill and
drawing form, the free text of every skill and drawing draft it carries
(waiting, answered or superseded), and a line saying that what its own growth
cycles learned appears on the snapshot page, and proceeds only when the owner
types the code it shows. Files from anyone else enter by exchange import, not restore.
The assistant hands the owner the command and never runs it, not through a
pseudo-terminal either:

    ruby .kairos/skillsets/kairomone/scripts/kairomone.rb backup restore-new --file NAME --identity IDENTITY
    ruby .kairos/skillsets/kairomone/scripts/kairomone.rb backup restore --kairomone LISTING_ID --file NAME --target-id NEW_ID

The first is for a file in `kairomone-inbox/` (with `--target-id NEW_ID` when that
identity is already listed), the second for a file in a Kairomone's `backups/`.
An older archive restores with what it holds; what it lacks is listed, never
invented. A host still on Kairomone 0.9.0 refuses a backup 0.9.1 made (archive
version 4) as written by a newer Kairomone: restore it on 0.9.1.

Backups are refused when L1/ledger consistency cannot be established. Limits:
each file 1 MiB (the ledger 16 MiB), raw total 64 MiB, encoded archive 96 MiB,
8,000 files (a Kairomone that holds more is refused before anything is written).
Symlinks, hardlinked files, special files, traversal, unexpected paths and
duplicate entries are rejected. Locks coordinate this SkillSet's writers; it does
not promise safe concurrent editing by other processes that ignore these locks.

### Resume on a fresh host

1. Install the SkillSet on the new host and select its `KAIROS_DATA_DIR`.
2. Deliberately copy the archive into the new host's fixed `kairomone-inbox/`
   directory, retaining a simple `.kairomone.json` basename. To restore it
   without the terminal confirmation, also copy `kairomone-keys/archive.key`
   from the old host — only to a host that has no key yet: a host keeps one
   key, and replacing it turns that host's own earlier backups into unsigned
   archives (restored at a terminal). Whoever holds the key can sign archives
   that host restores without asking.
3. Call `kairomone_backup(command: "restore_new", file: "BASENAME",
   identity: "EXPECTED_IDENTITY")` for a signed archive (with `target_id` when
   that identity is already listed), or, at a terminal, CLI
   `backup restore-new --file BASENAME --identity EXPECTED_IDENTITY [--target-id NEW_ID]`
   (it refuses without a terminal, and asks for confirmation when the archive is
   not signed by this host).
4. Inspect returned integrity/L0 comparison and `kairomone_status`, then use the
   regular tools. The restored Kairomone is listed only after every archive,
   ledger and expected-identity check passes.

It preserves the original host and inbox archive. It never copies L0 contents,
changes instruction mode or imports authority from restored knowledge. The
baseline in force is retained, including every re-baseline ruling on the restored
ledger. A different or absent host L0 is reported as changed or unavailable;
a run starts only after the owner's terminal ruling accepts the new host L0.
Current host layer governance still controls new L1/L2 writes.

## Owner console

Version 0.6 adds a page from which the owner talks to a Kairomone, with each
tool permission answered on the page. Since 0.8 the page shows any Kairomone the
host lists (the switch is the page's own; it changes only what is shown and the
ID the placed text names), shows each one's drawing as an image, and has panels
for what waits for the owner — drawings, profiles, professions and skills with
their proposal IDs and hashes, the branch offer — and for a creation request and
an export preview request. Since 0.9 it also shows the lean (with a control to
clear it), the skills in force, the drawing history, lifetime cycles, the
learned subjects and the operator limit when one is declared, has a learn panel
(a cycle count with 「学習を始める」 and 「学習を止める」), and starts every message
it sends with a line `[Kairomone: <listing ID>]` naming the Kairomone shown. It
never names a branch level. Since the owner-page design of 2026-11-30 a request
button sends its text at once as the owner's message (with the owner's own words
in the message box it places the text after them and sends nothing; for 0.4 s
after the page moved a request button none of them can be pressed), the page has
a usual view (the individual, the conversation, the learn card, and the wait and
record cards while they hold something for the owner) and a detailed view
(everything), and the learn panel takes a topic. A request button's text never
accepts or chooses, and holds no stored text beside the individual's name. Since
the design of 2026-12-17 an answer button sends at once the owner's acceptance
or choice of exactly one recorded item, in fixed words with identifiers only,
never a name: the host's waiting creation draft, a waiting drawing, profile,
profession or skill of the Kairomone shown, one candidate of its open offer, or a
find of the walk that waits, kept, or the rest let go
(with the owner's own words in the message box it sends nothing and says so).
Its text is an acceptance only as the whole of a message after the ID line, and
only for the item and the Kairomone it names; the assistant checks that the item
still waits before it acts (for a creation draft the tool itself checks). Consent
to remember a conversation is never a
button: the owner types it. The memory card of the detailed view lists the saved
conversation summaries, and its delete button, after the page has asked the owner
whether to delete, sends a request that names one memory by its ID. The creation
card shows the creation draft that waits, with a request to see it in full and its answer button,
and, where the console holds them for that draft, the boxes that say which of
the three acts the new Kairomone starts with ("What a Kairomone does by
itself"). A press on a box sends no message: the page tells the console, which
takes no tick while a reply is being made (the boxes are off for that time, and
the page says why).

The owner starts the console at a terminal, in the project folder, from the
installed copy under the data directory (`<data_dir>/skillsets/kairomone`; the
console refuses to start from any other copy):

    ruby .kairos/skillsets/kairomone/scripts/kairomone.rb console

(`kairomone.rb console` hands over to `scripts/kairomone_console.rb`, which may
also be run directly). `--open` hands the one-time URL to the system browser
(`open`, or `xdg-open`) and prints none; if the browser cannot be launched the
console stops and says so. `--open --detach` runs the console in the
background, its output going to `.kairos/run/kairomone_console_detached.log`
through a filter that drops any line holding a URL or secret it issued (for a new
URL, stop it and start again); stop it
with `console --stop`, which signals only the process the console lock names
and only when it is the console. `--detach` alone is refused. From Claude Code,
type `! ruby .kairos/skillsets/kairomone/scripts/kairomone.rb console --open
--detach`. Without `--open` the console prints its URL, so it prints it only to a
terminal: when its output is a pipe or a file (`!` in Claude Code, `| tee`,
`> out.txt`) it refuses to start and points to `--open`.

It needs WEBrick (`gem install webrick` if Ruby lacks it), `claude` on the PATH
(or named by `--claude PATH` or by the `KAIROMONE_CONSOLE_CLAUDE` environment
variable; the flag wins), and a `.mcp.json` naming exactly one server whose args are
exactly `["--data-dir", "<absolute path>"]`, the shape `kairos-chain init` writes
(the server reads other spellings and extra arguments in ways that can name another
directory). It prints a one-time URL: open it in your
browser. Enter prints a new URL and signs out the open page; Ctrl-C, or Stop on
the page, ends the console. `--resume SESSION_ID` continues an earlier session
(the terminal prints the id); earlier turns are not shown on the page.

`--model` and `--effort` set what the console's Claude Code session starts on:
a model `opus`, `fable`, `sonnet` or `haiku`, and an effort `low`, `medium`,
`high`, `xhigh` or `max` (by default `opus` and `low`). The page can change
either between turns, never during a reply, and shows the value Claude Code
confirmed; a change lasts until the console stops, and the next start begins at
the start values again. Only the chosen word reaches Claude Code: the effort
goes in a settings change that carries the effort alone, because that change
merges into the settings that hold the console's tool gate.

A reply appears on the page while it is written. Until it is finished, what the
page shows is not final: the finished message replaces it, and a reply that broke
off without one is removed, except on a page that has closed, which keeps what it
had and says that no more came. Interrupt keeps what was written so far.

```
browser page ── loopback HTTP, 127.0.0.1 only, one-time URL ──▶ console (Ruby, your terminal)
                                                                  │ pipes; a watchdog in a session of its own
                                                                  ▼
                                                      claude -p ── kairomone_* tools ── .kairos/kairomones/<id>/
```

What the console holds to:

- It writes nothing to a Kairomone itself. A Kairomone changes only through the
  `kairomone_*` tools the supervised session calls. That session has Bash, Read,
  Grep, Glob and ToolSearch and this project's `kairomone_*` tools, nothing else;
  any other tool, a Bash command with the `run_in_background` flag and a
  `kairomone_backup` restore are refused before they run, in every mode. The CLI
  restore needs a terminal; a shell command that opens a pseudo-terminal can run
  it, and in the asking mode such a command is asked about before it runs,
  unless Claude Code classifies it as read-only.
- It asks Claude Code for auto first (for the asking mode when started with
  `--ask`, or when Claude Code answers without confirming auto) and accepts a
  message only after Claude Code has confirmed a mode. The page shows Claude
  Code's own word for the mode, and the switch between the two. In auto, Claude
  Code's classifier decides and nothing asks you: not for a shell command, and
  not for a Kairomone call that accepts a proposal, chooses a profession,
  remembers a conversation, deletes a memory, copies an entry into the host's L1, exports or
  spends a learning attempt.
- Settings files are not read by the session, so no saved allow rule or default
  mode applies; the deny and ask rules you saved for this folder still apply.
  The console carries them from your user settings (`~/.claude/settings.json`,
  or `$CLAUDE_CONFIG_DIR/settings.json` when that variable is set; it must then
  be an absolute path) and from the project's `.claude/settings.json` and
  `.claude/settings.local.json`.
  Messages from other Claude sessions are refused, and Claude Code's automatic
  memory is off for it.
- Every page connection receives everything that happened in the session.
  Nothing is allowed by timeout; pending requests are denied when the console
  stops; a request the page did not answer is marked with Claude Code's stated
  source.
- When the console ends in any way, SIGKILL included, its watchdog ends Claude
  Code and its MCP server (TERM, then KILL after five seconds). Each Bash command
  runs in a session of its own and is not ended by the console; in the asking
  mode such commands are asked about before they run unless Claude Code
  classifies them as read-only.
- It starts only when the installed package matches the content recorded on the
  host chain at install. The start check covers the Kairomone package only;
  another SkillSet in the same data directory runs in the same server and can
  replace its tools. Otherwise it names the reinstall command:
  `kairos-chain skillset install kairomone --force --data-dir <dir>`. A package
  whose path holds `* ? [ ] { }` or a backslash cannot be checked (KairosChain's
  file listing reads them as a pattern), so the console refuses to start there.
- It records child start, resume and exit, mode changes and who caused them, and
  each permission answer with Claude Code's decision, in
  `.kairos/run/kairomone_console.log`. The log holds no message text or tool
  input. The terminal shows fixed-format lines only.

What it does not protect (also stated on the page): the session keeps a shell,
because a learning cycle fetches sources with `curl`. A shell runs with your
macOS user rights. It can read browser data, change files you can change —
including the Kairomones' own files, bypassing their locks and ledgers — and start a
process that keeps running after the console ends (each Bash command runs in a
session of its own, which the watchdog does not end; `nohup … &` is enough). In
the asking mode such a command is asked about unless
Claude Code classifies it as read-only; in auto nothing asks. The same shell can
edit the console's program, which the start check detects at the next start
unless the checking code was edited too; the start check covers the Kairomone
package only, so another SkillSet in the same data directory, loaded into the
same server, can replace the Kairomone tools unchecked. This is weaker than a terminal session,
whose prompts are answered on a terminal the session cannot type into. The L0
re-baseline ruling and backup restores need a terminal; as with the ruling, a
shell command that opens a pseudo-terminal can supply one, and in the asking
mode it is asked about before it runs, unless Claude Code classifies it as
read-only.
