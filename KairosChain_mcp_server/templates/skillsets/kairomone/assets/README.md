# Local status snapshot

`status.html` is the snapshot page: a self-contained, offline, view-only page
the owner can hand to friends who cannot run commands (design 0.9 Inv 10, N6).
`kairomone_status(render_html: true)` and `scripts/kairomone.rb status --html`
write it at the Kairomone's fixed `exports/status.html` (mode 0600). Both still
return the full status to their caller; the page carries only what
`Instance#status_public` assembles. It is not a hosted Site: no login, network
request, external font, storage, polling, live data, link, form or input. The
only controls are the JA/EN switch (Japanese by default) and the disclosure of
each cycle's synthesis. It is a picture of one moment and is never synced.

## What the page carries

Only the public subset: what the individual publicly is and what each of its
own growth cycles learned. Never a cycle's request or its topic, any other
entry (owner-written, received or inherited), chat, the direction, the lean,
skills or their sources, a waiting proposal, profile text beyond the name, a
local path or anything secret. Every text — a drawing's markup included, since
its title and desc are readable by whoever holds the file — passes the
credential guard, a check for secrets URLs commonly carry (signed-URL and
token-named parameters, well-known token prefixes) and a local-path check
(`/Users/`, `/home/`, `~/`, `file:` as a word of its own, and this host's own
directory) when the page is written; one that fails is left out and counted in
`withheld`, and the page says how many were left out. A source address is
checked whole and shown as its scheme, host and path only: never its query or
fragment, which can carry the words a search was made of or a token.

Sections, in order: header (title, JA/EN); hero (the current drawing as an
image, the name, stage and level, the line that the level measures stored
records and not ability or feeling, and when the snapshot was written); a
withheld note when `withheld` > 0; drawing history (every accepted drawing in
the order accepted, labelled by its level, or by its stage for a drawing
recorded before 0.9; one absent or failing a check is shown as missing, never as
another); stat cards (lifetime cycles, learned sources, own growth L1 and L2);
profession (its name, or 「まだ職業はない」 / "No profession yet", and lineage
names nearest first); one card per own growth cycle, newest first (its learned
subject names as its label, knowledge title, finding, the synthesis behind a
disclosure, and source addresses as text, not links); and what the snapshot
shows, never shows and promises.

## Renderer contract

Replace the single `__KAIROMONE_STATUS_JSON__` marker inside the
`application/json` script with the serialized `status_public` value. Escape
`<`, `>`, `&`, U+2028 and U+2029 as JSON Unicode escapes **before** insertion.
Use a replacement block/callback so payload backslashes remain literal.
Never interpolate data into the surrounding markup or executable script.

The executable script and the one style element are each pinned by a SHA-256
hash in the Content-Security-Policy meta (`default-src 'none'`, `connect-src
'none'`, `img-src data:`, no `unsafe-inline`). If either element's bytes change,
regenerate its hash; the JSON payload affects neither. From this directory:

    ruby -rdigest -rbase64 -e 'h = File.read(ARGV[0]); %w[script style].each { |t| puts "#{t}-src sha256-" + Base64.strict_encode64(Digest::SHA256.digest(h[%r{<#{t}>(.*?)</#{t}>}m, 1])) }' status.html

Because the style is pinned, the markup holds no `style` attribute. Every
dynamic string goes through `textContent`; images are set only from
`data:image/svg+xml;base64,` URIs; the script creates no link, form or input.

Schema `kairomone-snapshot-1` fields consumed:

- `schema` (any other value, or no object, shows the read error and nothing
  else), `version`, `generated_at`
- `name`, `level` (1–999), `stage: { id, en, ja }`
- `drawing: { shown: "egg" | "starter" | "drawing", data_uri?, form? }`; `shown: "drawing"`
  without `data_uri` is a drawing left out by the check
- `drawings: [{ data_uri?, missing, form?, stage?: { id, en, ja }, level?,
  milestone? }]`, at most the newest 30, oldest first
- `profession: { chosen, name, lineage: [name] }`; `chosen: false` is no
  profession yet, `chosen: true` with `name: null` is a name left out
- `counts: { lifetime_cycles, learned_sources, own_growth_l1, own_growth_l2 }`;
  `lifetime_cycles` is null when it cannot be established
- `cycles: [{ subjects: [{ id, en, ja }], title, synthesis, finding, sources:
  [address] }]`, at most the newest 100, newest first; an address is a URL's
  scheme, host and path
- `withheld`: how many texts and drawings were left out

Counts are displayed only as nonnegative safe integers; unknown is never
presented as zero. Source data is preserved verbatim; the language switch
translates only the page's own words, never a name, title, finding or address.

## Development checks

- `ruby test_kairomone_ui.rb` from `KairosChain_mcp_server/` tests the production
  renderer, hostile JSON round trips, output location/mode, both CSP digests,
  that the written page holds exactly `status_public`, and that the page written
  for a crafted individual holds no topic, direction, lean, chat, owner-written
  entry, skill, waiting drawing, retrieval reference or local path.
- `ruby test_kairomone_09_snapshot.rb` tests the public subset itself.
- `node templates/skillsets/kairomone/assets/test_status_ui.mjs` runs standalone
  dependency-free syntax, offline-resource, DOM text-sink, JA/EN, section,
  bounds, unknown-count and malformed-data checks.
- `KAIROMONE_BROWSER_QA=1 node templates/skillsets/kairomone/assets/test_status_browser.mjs`
  is the optional Chromium check (widths, disclosure, CSP, no requests); it
  needs Playwright and a Chromium and skips otherwise.
- `fixtures/status_xss.json` contains **synthetic test data only**, including
  script-closing tags, event-handler text, angle brackets, ampersands and Unicode
  line separators. It is not an individual's snapshot. Never install it as
  runtime state.

The DOM harness is not a browser. CSS contains narrow-screen safeguards,
44-pixel controls, visible focus states and long-string wrapping, but real
320-pixel, tablet and desktop visual checks should be performed in a supported
browser before claiming browser-level verification. No browser installation is
needed by the runtime or these tests.

# Owner console page

`console.html` is served only by `scripts/kairomone_console.rb`, at `GET /` on
`127.0.0.1`. Unlike `status.html` it is live: it long-polls the console and
sends the owner's messages, permission answers and mode changes. It is never
written to the instance or rendered with data. It writes nothing itself: a
request button sends its text at once as the owner's message (and places it
instead, for the owner to send, when the message box already holds the
owner's words), and the hosted session does what that text asks. A request
button's text never accepts or chooses. An answer button (design 2026-12-17)
sends at once the owner's acceptance or choice of exactly one recorded item —
the host's waiting creation draft, a waiting drawing, profile, profession or
skill of the individual shown, one candidate of its open offer, or a find of
the walk that waits (kept, or the rest let go) — in fixed
words with identifiers only, never a name; with the owner's words in the box
it sends nothing and says so. No button consents to remembering a
conversation; the owner types that.

The page has two views of the same content (design 2026-11-30). The usual
view, the default, lays out the individual, the conversation and the learn
card, the wait card unless it is known that nothing waits, and the record
card unless everything in it is known to be fine (and not while the host
shows nobody: there is then no record of an individual to be wrong). Before
the first status answer nothing is known, so both cards are laid out. The
detailed view lays out everything. The header's button switches; the choice stays in the tab. No
view leaves out anything the companion says, and a view changes no state:
both are built from the same events.

In one column the usual view keeps the individual at the window's top while
the page scrolls, never taller than half the window. It goes back into the
flow while a permission request waits, while it holds a warning, and in any
window at most 480px high. Everything under it carries that half window as
its scroll margin, so whatever a jump, a focus moved by the keyboard or the
browser brings into view comes to rest below it; while a permission request
waits there is no margin, so a landing is not pushed down under the held box
of waiting requests. That box lies over the page and can cover Interrupt and
Stop beside Send, so in one column its head, which stays in view while the box
is scrolled, holds the two a second time. They call the same functions, the head also says what became of a press on them,
and like a request's own buttons they wait 400 ms after the box has moved them. These rules are written with class selectors
only, not with `:has()`: WebKit keeps the style of a rule on the root after the
`:has()` it hangs on stopped matching.

## Starting it

The owner runs it at a terminal in the project folder, directly or through
the CLI's `console` subcommand (which runs the same script, given the Ruby
load path it was given):

    ruby .kairos/skillsets/kairomone/scripts/kairomone.rb console [--ask] [--open [--detach] | --stop] [--project DIR]
    ruby .kairos/skillsets/kairomone/scripts/kairomone_console.rb [--project DIR] [--port N] [--resume ID] [--claude PATH] [--ask] [--open [--detach] | --stop]

- The console asks Claude Code for auto mode first, in which Claude Code's
  own check decides each tool use and the page asks the owner nothing: not
  for a shell command, and not for a Kairomone call that accepts a proposal,
  remembers a conversation, deletes a memory, copies an entry into the host's L1
  or exports.
  With `--ask` it asks for the asking mode, as every console did before the
  design of 2026-11-30. No message is
  accepted until Claude Code has confirmed a mode. When Claude Code answers
  the request for auto without confirming it, the console asks for the
  asking mode and says so in a notice. A session resumed with `--resume` is
  brought to the start mode too. The owner can switch between the two modes on the
  page.
- Without `--open` it stays in the foreground and prints the one-time URL at
  the owner's terminal, as in 0.8; Enter prints a new one (the open page is
  signed out), Ctrl-C stops. Not for Claude Code's `!`: the URL would enter the
  session's context.
- `--open` hands the URL to the system browser (macOS `open`, else
  `xdg-open`) as its one argument, with no shell, and prints only that it
  opened; the launcher's own output goes nowhere. If the browser cannot be
  launched, the console stops and says so, without the URL. In the foreground,
  Enter hands a new URL to the browser.
- `--detach` is accepted only with `--open`. The console then continues in a
  process of its own session that keeps none of the starting process's
  descriptors, so the starting process (and a `!` reading it) ends at once,
  after printing one line: opened (with the stop command), or why not. The
  detached console's standard output and error go to
  `.kairos/run/kairomone_console_detached.log` only through a filter that
  drops any line holding a value its secret ever issued (bootstrap or
  session) or the shape `127.0.0.1:<port>/#`. A new URL means `--stop` and
  start again.
- `--stop` signals (TERM) the PID the console recorded in its lock
  (`.kairos/run/kairomone_console.lock`), only while that lock is held and only
  when that process's command line is a Ruby running `kairomone_console.rb`;
  otherwise it refuses and signals nothing.
- From Claude Code the owner types
  `! ruby .kairos/skillsets/kairomone/scripts/kairomone.rb console --open --detach`;
  the assistant hands that line and never runs it.

In every `--open` combination no start URL or session secret reaches
standard output, standard error, a log or a pipe. The session log
(`kairomone_console.log`) passes the same filter in every mode. The URL is
still visible, for the instant before the page spends it, to a same-user
process reading the launcher's arguments.

For tests only: `KAIROMONE_CONSOLE_BROWSER` names the program `--open` hands
the URL to, the same way `KAIROMONE_CONSOLE_CLAUDE` names the claude
executable; it selects no more than `PATH` would, from the same environment,
and the owner has no reason to set it.

## Layout

- Left: the individual shown — its drawing (an image only), name, the form
  its drawing names or, for a figure of the picture library, that figure's name
  and whether it is borrowed (`art.layers` `name` and `named`: true when the
  profile's own word chose it), stage, level, profession (「まだ職業はない」 when
  `status.profession.current` is null), a bar to the next level
  (`status.progression.level_progress`, 0 to 100; hidden when unknown and at
  the last level), XP, chat memory, L1 and L2; its lean
  (the subjects in force and the owner's words the latest change quoted, with
  a control that sends the request to clear it); the skills in force, under how
  many are accepted of how many the growth stage allows (`status.skills`) and
  whether the next stage raises that limit (never at which level); the record
  state (integrity, host L0, paths). While a profession branch is due and no
  offer waits, a line 「職業を選べるようになりました」 (text, never a level).
  A line says whether it is learning. A step taken is said to have stopped
  only once its lease has passed; while the lease runs and its worker has been
  silent for a minute, with no turn on this page, the line says that it goes
  on elsewhere or has stopped. The page then reads the status once more after
  that minute, once after the lease and once after the run's end time, without
  being asked.
- Centre: the conversation. Each reply is shown with the drawing of the
  individual its message named; permission requests and the composer below.
  The composer is headed by the row 返事, which holds answer buttons only: those
  of the newest item of each kind the companion's latest reply created, where
  the latest status read lists it as waiting (a profile, a skill, an offer and
  the finds of a walk only while the individual it was made for is shown, the
  host's creation draft whoever is shown; an offer gives a button for each of
  its three candidates, a walk one for each find not kept and one that lets the
  rest go; a drawing is answered in the wait card alone,
  beside its picture, reached through 「待っている案へ（n）」); a reply that
  created nothing leaves it empty, except in a turn the console started, which
  takes nothing out of the row. Right after the row stands one line of its own
  (`#reply-says`), only while the row holds the creation answer of the draft
  whose boxes the console holds and no other answer ("Turns the console starts"): the button above
  it names the draft, so the sentence has its subject. It says which of a
  greeting, a diary and a walk come on when that draft is accepted, or that none
  does, and that the card 「新しい Kairomone」 is where to choose (its words leave
  "on this page" unsaid, so that it takes one line in a small laptop's window),
  and it follows the ticks. In every other state it is hidden: the row holds
  other answers, the row is empty, a turn is open, no boxes are held. Where the
  layout takes the row away for a waiting request (three columns), the line goes
  with it. When the page itself brings the row into view, the lower end of the
  two is what it brings in, also when the line is drawn up to three seconds
  after that move, to an owner who has touched nothing since. Below it are two rows that are never mixed.
  The first moves the page and sends nothing, each label ending in へ:
  「学習の欄へ」, 「待っている案へ（n）」
  only while something waits, and, with no individual on the host,
  「最初の Kairomone を作る欄へ」 alone, which goes while a creation draft waits.
  The second sends: 「いまの状態を
  教えて」, 「最近覚えたことを見せて」, 「バックアップを取って、検証して」,
  only while a drawing is due and none waits, 「いまの姿の絵の案を描いて
  見せて」, and, last and only while a profession branch is due and no offer
  waits, 「職業の候補を出して」. Each row keeps its order, the buttons shown by a
  fact last; none of them stops a run. The mode row (the switch, the model and effort selects and what each mode means) is at
  the conversation's head in the detailed view and at its foot in the usual
  one. In a low window of three columns (at most 800 px high, a small laptop's) the
  usual view gives all of this less room, so that a reply can be read: the two rows
  run on as one, those that move the page first; the empty message box is two
  lines high and grows with what is typed; and what each mode means is left to
  the detailed view. A select stands on 不明, which cannot be chosen, until Claude Code's value is known and whenever it is none of
  the select's words. The conversation's first sentence stays until something the usual view
  shows arrives; with no individual on the host it, and a line in the left
  column, name the card where the first one is made; while a creation draft waits
  there the sentence sends the owner to the draft instead. On such a host that card
  comes first in the right column (in one column right after the conversation)
  with its fold open, and the usual view leaves out the learn card and the row of
  stages. The left column's line for what waits speaks of a waiting creation draft
  and leads to that card whenever such a draft waits and nothing else does: on a
  host with nobody, and with somebody listed too (update of 2026-12-24), where
  the line under the 返事 row names that card and nothing else in the first screen
  led to it. While something of the individual shown waits as well, the line
  counts that and leads to the wait card, as before, and says nothing of the
  draft. The conversation follows
  its newest line until the owner scrolls away from the end or opens a detail
  in it, however many are opened and closed after it, and again once the owner
  scrolls to the end or sends a message. A scroll of less than 120 px still
  counts as at the end, but not while a reply is being written: there any scroll
  up stops the following, the finished reply does not pull the log down either,
  and the next reply is followed again from within 120 px.
- Right: the learn panel (a topic field, a cycle count with 「学習を始める」, a stop control,
  the live run's used / maximum / remaining in both views, the topic of the run's open cycle or of its queued
  request as the request wrote it, or that there is neither, on one line whose room is kept while someone is shown
  (while the line on the left cannot tell whether the cycle goes on, this one does not call its topic learned now),
  lifetime cycles, the operator
  limit only when one is declared, learned subjects, and one closed fold 「自分からすること」
  with the switches for a greeting, a diary and a walk of the one shown, each under a caption that says how often a day
  in the column in use (filled from the `acts` event's `plan`; before an event, or with a plan the page cannot read
  whole, no number is named), a walk now, and learning at
  intervals: every how many minutes, how many times, until when, what is planned and how to stop it, which names the one to show first when the signals are another one's); the drawing history in
  the order accepted (a drawing absent or failing the check is shown as
  missing, one accepted before 0.9 by its stage); the diary (`#sec-diary`, the
  detailed view only: the newest three entries, the earlier ones in a fold; a
  week's reflection stands among them under its date followed by 週のふりかえり);
  what waits (drawings,
  profiles, professions and skills, and the open branch offer's three
  candidates, each with a request to see it and its answer button, a
  drawing's beside its picture; a press on one of the two pictures shows it
  large in a layer over the page, which sends nothing, moves nothing, lies
  under a waiting request, and closes at a press, at Escape or when the
  keyboard moves on to something it hides;
  a skill or a profession stands with its own description, and a skill the
  Kairomone proposed by itself is
  marked so; and the finds of the walk that waits, under a line that says where they
  are from and that 「もっと学ぶ」 only fills the topic field, each
  with its title, note and page address as text, its answer button or 「残しました」,
  and 「もっと学ぶ」, then one answer button that lets the rest go, white like
  those that ask, for it cannot be taken back); the skills
  panel (a request to draft a skill from a named own growth entry); the
  export preview; the memory card (detailed view: the memory switch and how to
  change it in words, the saved conversation summaries, newest first, each
  with its time and first words, its text in a fold and a delete button); the creation panel (kind, traits by their Japanese names,
  ID, free text — no profession — and, while a creation draft waits, that
  draft with the figure it would hatch as, or that it would borrow one, a request
  to see it in full and its answer button; over those two buttons, and only
  while the console's latest `acts` event names that draft in `birth`, the row
  「受け入れると、自分からすること:」 with a box each for あいさつ, 日記 and 散歩, and
  under it what the three are, that they run only while the console runs and this
  page shows that Kairomone, and use the owner's Claude plan, that the diary and the walk run in
  「確認なし（auto）」 only, how often a day each, and that each can be switched later under
  「自分からすること」 in the learn card once that Kairomone is the one shown); notes. The
  page never names a branch level or what a branch holds, and offers no fixed
  profession list.

The figure moves by classes alone; none of it sends, keeps or announces
anything, and none of it moves a request button. An egg is drawn at 73% of the
frame's width, so that what hatches is not smaller than its egg. A shipped
starter is drawn a little larger as a young one, an adult and a legend (1.06,
1.10, 1.12); a figure of the picture library keeps one size, since it brings parts
of its own for each stage. A fresh reply of the one shown makes its picture hop once, as it is
finished and not while it is being written; replies
replayed as the page opens do not. A press rocks it, except the press that ends
a growth scene. A closed page stands it still: nothing moves by itself, and a
press or a drag moves nothing either.

Dragging the picture sideways, with a mouse or a finger, turns it about its
vertical axis: 20 degrees for each 12 px, one full turn at most, and back as the
pointer comes back. Let go, it turns to the nearer front. The layered starter
turns with what it wears and leaves its ground still. It is a flat picture that
turns: there is no drawing from behind, so its far side is the same drawing
mirrored, and the tooltip says so. A drag let go over a button presses nothing
(checked in Chromium). Under reduced motion the figure neither hops, rocks nor
turns, and the page then offers no turn: no tooltip, no grab hand. A closed page
offers none either.

## What the page sends

Every message the page sends begins with one line naming the listing ID of
the individual shown, which the page adds when sending:

    [Kairomone: <listing ID>]

or `[Kairomone: (none shown)]` when the host lists none. The box opens only
once the first status answer has come, so the line names what the page
shows. Switching individuals changes only what the page shows and the ID the
line and the buttons' texts name; a placed text left untouched since it was
placed goes with the switch, with one sentence beside Send that says so, and
what the owner typed stays. The notes beside presses go too. The same holds
when a status read shows another individual than before, because the one shown
is no longer listed.

What each request control sends when pressed (`{who}` is `Kairomone「<name>」（識別子: <listing ID>）`;
none carries acceptance, choice or consent wording or a branch level). Beside
`{who}`, a text is filled only with identifiers, hashes and numbers and with
what the owner chose or wrote in that control's own fields: never a title, a
candidate's name or other stored text, because a press sends it unread. A
topic is one line; control characters and the marks 「」 in it become spaces.
The name inside `{who}` is treated the same way, so it cannot close the marks
it stands in; a name with nothing left is replaced by the listing ID.
A press sends nothing while the box is closed or another message is on its
way: from the press until the console refused it or, after the console took it,
until the page has read it among the events. What counts as the owner's own is
what was typed or edited since the page
last wrote to the message box, not who first put the words there: words typed
before a placed text count, and so does a placed text the owner has edited,
even back to the same words. With the owner's own in the box, the press places
its text after it, sends nothing and says so; the owner then sends the box. A
placed text left as it was placed is replaced and the new one sent.

An answer button sends one of the six answer texts in the table below
(design 2026-12-17; the two of a walk since 2026-12-24). It holds no `{who}` and no name: only fixed words, the
item's identifiers taken from the latest status read that succeeded —
`{draft}`, `{proposal}` and `{offer}` must be 64 hexadecimal digits and `{id}`
(the drafted listing ID) and `{kid}` (the listing ID shown) listing IDs, or no
button is made — `{what}` from the fixed words プロフィール, 職業 and スキル, and
for a candidate its number `{n}` (1–3) in the stored offer, as for a find its
number among those the walk brought back. Its label names
the item from the record (its name with 「」 and control characters made
spaces, a candidate's number, and where another of its kind waits too the first
eight characters of its ID, written into the same button when that one comes) and is
never sent. An answer button never places its text: with the owner's words in
the box, a press sends nothing and says so. The companion takes an answer
text as the owner's acceptance or choice only when it is the whole of a
message after the ID line, only for the item and the individual it names,
and only after checking that the item still waits (for the creation answer
the tool itself checks, under its lock, that the draft still waits); the
creation answer is about the host's creation draft whatever individual the
ID line names; for a walk the tool itself refuses one that no longer waits. No
text, request or answer, consents to remembering a conversation: the owner
types that.

The memory card's delete button (update of 2026-12-24) is held, dropped and
noted as an answer button is, and never places its text either. Its press
first asks the owner whether to delete (`window.confirm`, saying that it cannot
be undone and what still holds the text), and only OK sends the text, with
`{kid}` the listing ID shown and `{id}` the memory's own request ID, both of the
ID shape or no button is made. No word of the summary is ever sent.

「もっと学ぶ」 beside a find is neither a request nor an answer button: it sends
nothing. A find's title is stored text from an outside page, which no press may
send unread, so the button puts it in the learn card's topic field (a topic the
owner wrote there stays) and moves to that card, where 「学習を始める」 sends the
ordinary request. When another individual is shown, by a switch or by a status
read, a topic the owner has not edited is cleared.

A box beside the waiting creation draft (update of 2026-12-24) is neither a
request nor an answer button, and sends no message: a press posts one tick to
`POST /acts`, naming the draft by its sha256 and never an individual. No tick
is taken from the moment a message is accepted until its turn has ended, so that
the ticks at a birth are those that stood when the owner's message was taken:
for that time the boxes are off, and a sentence beside them says why. The choice is the console's to hold and is
no part of the creation answer's text, of any message or of a tool call, so no
model stands between the owner's tick and the switch ("Turns the console
starts"). Its boxes belong to the host's draft and not to the individual shown:
they work on a host that lists nobody, where the first one is made.

In one column a message, from the box or from a press, moves the view to the
end of the conversation once the console has taken it (202), because the reply
and an answer to a new draft stand there. When its turn then brings answers and
the 返事 row stands below the window, the view moves once more, to the row.
Neither move is made once the owner has pressed, typed or turned the wheel since
the message was sent: the console's answer can come after the page has read the
message among the events. While a turn runs, the row of Send, Interrupt and Stop rests at the
window's lower edge. A refused or unanswered press moves nothing:
its note stands beside it. Either move is the page's own, so the buttons it
brings are held like any others the page moves (below), and so is the move of a
button that leads to another place of the page: a second press at the same place
reaches nothing that move has brought there until the page has stood still for
400 ms, and what is scrolled after that is the owner's. Interrupt, Stop, the
mode and the two selects come with it and act at a press too, so until 400 ms
after the composer last moved the pointer reaches nothing of the page but the
request buttons, which say why they send nothing, the held box and a picture
shown large, which both lie still over the page.

A status answer draws only the items of a list that changed; a button whose
item stayed is the same element as before, so a press or the keyboard's focus
across the read stays on it. A press that is lost all the same, because its
button went or moved from under the pointer before the release, sends nothing
and says so where the owner is looking: beside the button if it still stands,
else in the item now in its place, else after its list, and beside Send when
none of these is in sight. A click that lands on another request button than the one the press began on is stopped.

A press counts only on a request button (answer buttons included) that stood still. The page watches
every change to its document, and every image that finishes loading or fails
to (a capturing listener on the document: an element's load never reaches the
window), and after each reads where the request buttons stand and, for a
button of the wait card, which item it asks for. When one stands elsewhere
than at the last reading, or asks for another item at the same place (a card
or a button appeared, went away or changed size, the list of what waits was
drawn with other items, whatever caused it: an answer, an event, the end of a
turn, a notice), no request button can be pressed for 400 ms, the wait a
permission card's buttons keep after they appear. The owner's own scrolling
and resizing only refresh the reading and hold nothing, and the owner's own
Send is not held. The reading does not see a change with no change to the
document, no image event, no scroll and no resize behind it, nor a button
that did not move but was uncovered by something above it. Nor does it see a
change of the individual a request button will name while that button stands
still: when the individual shown is no longer listed on the host, the next
status answer shows the first one listed, with a notice, and a press then names
that one (after the last one has gone nobody is shown, and there is nobody to
name). That holds for a request of the wait card too, when the one now shown
has the same item waiting (a twin restored from a backup can); an answer
button's item names its individual, so its change is seen. And the skill card's
select is filled anew with every status answer, so it can come to hold another
entry. An image's own
event can come a moment after the frame that first draws its new size
(measured in Chromium): for that frame a button the picture moved can still
be pressed.

| Control | Text |
|---|---|
| requests row: state | `{who}のいまの状態を教えて` |
| requests row: recent | `{who}が最近覚えたことを見せて` |
| requests row: backup | `{who}のバックアップを取って、検証して` |
| requests row: drawing (while one is due and none waits) | `{who}のいまの姿の絵の案を描いて見せて` |
| requests row: profession (while a branch is due and no offer waits) | `{who}の職業の候補を出して` |
| 学習を始める (N cycles, 1–999), no topic | `{who}、{N}回学習して` |
| 学習を始める, with a topic (up to 120 characters) | `{who}に「{topic}」について {N}回学習させて` |
| 学習を止める | `{who}の学習を止めて` |
| この間隔で学習を頼む | `{who}に、{minutes}分おきに{n}回、{end}まで学習させて`, or with a topic `{who}に「{topic}」について、{minutes}分おきに{n}回、{end}まで学習させて` (`{end}`: `12月24日22時00分（2026-12-24T22:00:00+01:00）`, computed for that day's zone; the console arms its signals by this sentence, see "Turns the console starts") |
| いま散歩に行かせる | `{who}を散歩に行かせて` |
| 傾きを消して | `{who}の傾きを消して` |
| この記憶を消す (after the page's question) | `Kairomone {kid} の会話の記憶 {id} を消して` |
| skill draft | `{who}の学んだ知識（{entry ID}、sha256: {hash}）から、スキルの案を作って全部見せて` |
| a waiting profile, profession or skill | `{who}の{プロフィール\|職業\|スキル}の案 {proposal}（中身の sha256: {hash}）を全部見せて` |
| a waiting drawing | `{who}の絵の案 {proposal}（絵の sha256: {hash}）を見せて` |
| an offer candidate | `{who}の職業の候補（offer {offer}）の {n} 番目で、学び方がどう変わるか教えて` |
| export preview | `{who}を書き出す前の下見を見せて。入れる知識の種類: {kinds}` |
| new Kairomone ({traits}: the Japanese names of the traits chosen) | `新しい Kairomone の案を作って。種類: {kind}。性格・好きなこと: {traits}。識別子: {id}。ほかに: {free}。プロフィールの案を全部見せて` |
| the waiting creation draft | `新しい Kairomone の案 {draft} を全部見せて` |
| answer: the waiting creation draft | `新しい Kairomone の案 {draft}（識別子: {id}）を受け入れて作って` |
| answer: a waiting drawing | `Kairomone {kid} の絵の案 {proposal} を受け入れる` |
| answer: a waiting profile, profession or skill | `Kairomone {kid} の{プロフィール\|職業\|スキル}の案 {proposal} を受け入れる` |
| answer: an offer candidate | `Kairomone {kid} の職業の候補（offer {offer}）の {n} 番目を選ぶ` |
| answer: a find of the walk that waits | `Kairomone {kid} の散歩 {proposal} の {n} 番目を残す` |
| answer: letting the rest of that walk's finds go | `Kairomone {kid} の散歩 {proposal} はもう残さない` |

## Page contract

- Exactly one `<style>` and one `<script>` element; no other script, no inline
  event handler or style attribute, no external resource. Every dynamic string
  goes through `textContent`. Every image gets its source in one place, and
  only from a `data:image/svg+xml;base64,` value; drawings are never markup.
- The console reads the page once when it starts and pins both elements by
  SHA-256 in its Content-Security-Policy, hashed over the element text as a
  browser parses it (CR and CRLF become LF). Editing either element needs no
  hash update; a second `<script>` or `<style>` makes the console refuse to start.
- Bootstrap: the start URL is `http://127.0.0.1:<port>/#<bootstrap>`. The page
  removes the fragment with `history.replaceState`, posts it once as the
  `X-Kairomone-Bootstrap` header, and keeps the returned session secret in
  `sessionStorage`. It sends that secret as `X-Kairomone-Session` on every later
  request. No cookie is used.

## Console contract

Every response carries `Content-Security-Policy: default-src 'none'; script-src
'sha256-…'; style-src 'sha256-…'; connect-src 'self'; img-src 'self' data:;
frame-ancestors 'none'; base-uri 'none'; form-action 'none'`, `X-Frame-Options:
DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`,
`X-Content-Type-Options: nosniff` and `Cross-Origin-Resource-Policy:
same-origin`; never `Set-Cookie` or a CORS header. That includes the answers
WEBrick gives to requests it cannot parse (a path that climbs above the root
once decoded, an over-long URI or header block, a malformed request line); their
body is `{"error":"<reason>"}`, never a page naming the machine or the server
software. A request whose `Host` is not exactly `127.0.0.1:<port>`, a POST whose
`Origin` is not exactly `http://127.0.0.1:<port>`, a request carrying any other
`Origin`, and anything but `GET /` and `POST /session` without a valid session
secret get 403; `OPTIONS *` is no exception. A POST acts only if its session is
still valid once its whole body has arrived: one whose session was revoked while
the body was on the way gets 403 and changes nothing. A body over 64 KiB gets 413;
malformed JSON gets 400. Routes are matched on the path as it was sent, before
any decoding: `<request_id>` below is one path segment, written as
`encodeURIComponent` writes it and decoded once.

| Request | Body | Answer |
|---|---|---|
| `GET /` | — | 200, the page |
| `POST /session` | header `X-Kairomone-Bootstrap` | 200 `{"session"}`, or 403 (wrong, spent, or older than 10 minutes) |
| `GET /events?after=<n>&draft=<rev>` | — (optional `&kairomone=<listing ID>`: the one the page shows; `&typing=1`: its owner is typing) | waits up to 25 s; 200 `{"events":[…],"last":<seq>}`, or 403 if the session was revoked while it waited. With `draft` (the revision of the unfinished reply last read, 0 at first), the answer also carries `"draft":{"rev":<n>,"text":<the reply so far, or null>}` when there is another one; a change of the draft alone is answered after at least 0.1 s, and an answer that names no draft has no news of one. Without `draft` nothing is said of it |
| `GET /status?kairomone=<listing ID>` | — | 200 `{"data_dir","kairomones","shown","kinds","creation_draft","status","waiting","lean","skills","own_growth","own_growth_total","lifetime_cycles","lifetime_unknown","learned_subjects","art_history","memories","diary_older"}`: every individual the host lists, the one shown (the one named, else the first), the starters the creation panel offers (`kinds`: `{kind, label, traits}`, each trait `{word, label}`, its word and its Japanese name), the host's creation draft that waits (`creation_draft` `{draft, listing_id, name, kind_label, figure}`, or null; there whether or not anyone is listed; `figure` is the name `{ja, en}` of the figure it would hatch as, null when it would borrow another one of its kind, and absent where the picture library is off or has none of that kind), its schema-version-1 `status`, and `waiting` — its drawing as a `data:` image with its form, the newest three waiting drawings that pass the art check (`art.waiting_more` is true when more wait), and the profiles, professions and skills waiting for the owner, with their names, descriptions (`""` for a profile), proposal IDs and hashes (`unasked` is true for a skill the Kairomone proposed by itself), and the open branch offer (each candidate's name and description); `lean` `{subjects, owner_words, request_id}`; `skills` in force `{sha256, name, description, methods, focus}`, with `status.skills` `{cap, accepted, in_force, more_next_stage}` beside them (each null when the ledger cannot be read); `own_growth` — the newest 50 own growth entries `{entry_id, sha256, title}`, newest first, of `own_growth_total`; `lifetime_cycles` (null with `lifetime_unknown` `{reason, at_least}` when it cannot be established) and `learned_subjects`; `art_history` `{digest, count}`; `memories` `{count, list}` — the saved conversation summaries, the newest 50 in `list` as `{request_id, at, state, text}` (`text` null when it cannot be read, `state` `reserved` when a save or a deletion stopped halfway). Inside `status`, `walk` is the walk whose finds wait (`{walk, proposal, found_at, left, finds: [{index, title, note, url, kept}], notice}`, `notice` saying that the finds are text from outside, or null for none; the key is absent when the status broke off before it) and `diary` is `{count, written_today, entries}` with the newest three entries `{id, date, span, text}` (`span` is `day`, or `week` for a week's reflection, which also carries `week` as `2026-W52`, counts in `count` and is never the entry `written_today` speaks of); `diary_older` holds the entries before those in the same shape, newest first, 30 with them. No fixed profession list and no branch level. 400 for a malformed ID. An ID the host does not list shows the first listed, with `notice` saying so. Without a listed individual, `shown` is null, `status` says not initialized and the per-individual keys are absent. When what waits cannot be read, `waiting` is null; when the lean, skills and history cannot be read, those keys are null; when the memories cannot be read, `memories` is null; when the diary cannot, `diary_older` is null; when the creation draft cannot be read, `creation_draft` is null; `error` says why. When the shown individual cannot be read at all, `kairomones` still lists every individual, `shown` and `status` are null and `error` says why. After a read that succeeded, the console hands the `creation_draft` it answers with to its scheduler (`Scheduler#draft_seen`), which may then hold the boxes of that draft ("Turns the console starts"); the answer is the same whatever comes of that |
| `GET /art-history?kairomone=<listing ID>` | — | 200 `{"shown","digest","drawings"}`: every accepted drawing in the order accepted `{sha256, stage, stage_name, form, level, milestone, present, valid, missing, data_uri}` (`level` and `milestone` only where its record holds them; `data_uri` only for one that passes the art check now), and the digest `/status` names for it. The page reads it once per load and again only when that digest changes. An ID the host does not list: `shown`, `digest` and `drawings` null and `error`. 400 without a well-formed ID |
| `POST /message` | `{"text"}` | 202 `{"accepted":true}`, or 409 `{"error":"not_accepting","reason"}` |
| `POST /permission/<request_id>` | `{"decision":"allow"\|"deny"}` | 200, 404 (not pending), 409 `answered` (already answered) or `not_allowable` (an allow for a request with `exact: false`) |
| `POST /mode` | `{"mode":"auto"\|"ask"}` | 202 `{"sent":true,"seq":<n>}`: this call opened a mode request and handed it to the writer; `n` is the number of the `mode_request` event it opened, and no other answer carries one. Or 409 `{"error":"refused","reason"}` |
| `POST /model` | `{"model":"opus"\|"fable"\|"sonnet"\|"haiku"}` | 202 `{"sent":true,"seq":<n>}`: this call opened a change of the model and handed it to the writer; `n` is the number of the `choice_request` event it opened. Only the word is read. Or 409 `{"error":"refused","reason"}` |
| `POST /effort` | `{"effort":"low"\|"medium"\|"high"\|"xhigh"\|"max"}` | the same for the effort |
| `POST /acts` | `{"act","kairomone","on"}` or `{"act","draft","on"}` | with `kairomone`, the owner's switch for one act of that individual (`greet`, `diary`, `walk`; `learn` takes `false` only and ends the signals); with `draft`, the sha256 of the creation draft that waits, their tick in one box beside that draft (`greet`, `diary`, `walk`). Exactly one of the two is given. 202 `{"sent":true,"seq":<n>}`: `n` is the number of the `acts` event that shows it. Or 409 `{"error":"refused","reason"}` with `invalid_act`, `invalid_kairomone` (also for both or neither of `kairomone` and `draft`), `invalid_value`, `no_draft` (the console holds no boxes for the draft named, and it holds none once Claude Code has exited. A press after the end of the owner's turn first has that turn's birth settled, so it gets this answer when the turn made the Kairomone), `turn_in_progress` (a box, from the moment the session has accepted a message until its turn has ended: the ticks that count at a birth are those that stood when the owner's message was taken), `unwritable` (it could not be kept, so it stays off), `broken` or `stopped`. A switch is taken during a turn, a box is not. 404 from a console without signals |
| `POST /interrupt` | `{}` | 202 `{"sent":true}`: an interrupt was handed to the writer. Or 409 `{"error":"refused","reason"}` with `stopped`, `child_exited` or `not_started` (the first that holds, in that order): nothing was handed over |
| `POST /stop` | `{}` | 202 `{"stopping":true}`: the session is stopped, by this call or already (a repeated stop is answered the same); pending requests are denied and the console ends |

A 2xx on `/mode`, `/model`, `/effort` and `/interrupt` says what the console did before answering, and
no more: the console never knows that a request reached Claude Code until Claude
Code answers, and says that in events only.

Events are numbered from 1 without gaps and each carries `seq`, `at` and `kind`.
A connection that polls from 0 receives the whole session; a large backlog comes
in parts, so poll again after the last `seq` received. Kinds and fields:
`child_started {session_id, resumed, mcp_server}` (`mcp_server`: the one MCP server the child runs, from `.mcp.json`; the page reads Kairomone tool results of that server only), `mode {word, asking, source}` (source
`echo`, `status` or `init`; only the word `default` asks), `accepting {value,
reason}`, `owner_message {text}`, `assistant_text {text}`, `tool_use
{tool_use_id, name, input}`, `permission_request {request_id, tool_use_id,
tool_name, display_name, description, input, exact}`, `permission_answered {request_id,
decision, by}`, `tool_result {tool_use_id, is_error, content, decision,
decision_source, decided_by_page}`, `foreign_turn {text, origin}`, `console_turn {act, kairomone, text}`,
`console_turn_over {act, kairomone}`, `acts {offered, kairomones, learn, trouble, birth, plan}` (below), `turn_end
{subtype, is_error, interrupted_by}`, `mode_mismatch {expected, reported}`, `mode_request {request, target, by}` and
`mode_request_closed {request, target, by, outcome, word}` (below), `choice {what, word, source, resolved}`,
`choice_request {request, what, target}`, `choice_request_closed {request, what, target, outcome, value}` and
`choosing {value, reason}` (below), `child_exited
{status}`, `notice {text}`.

A reply that is still being written is not an event. Claude Code sends it in
pieces (`--include-partial-messages`); the console keeps the text so far of the
one block being written, up to 64 KiB, beside the events (`draft` above), and
drops it in the step that adds the finished `assistant_text`, or that ends the
message without one. It is never numbered, counted toward the memory limit or
logged. The page shows it as the last entry of the conversation, spreads each
answer's new characters over about 0.1 s (at once while the tab is hidden, under
reduced motion, and in a reply of more than 6,000 characters), and puts the
finished text in its place. The words of a reply that never got a finished text
go away; on a page that closed they stay, with a line saying that no more came.
`fixtures/stream_lines.json` holds four turns captured from Claude Code on
2026-12-24, shortened, for the tests.

The line Claude Code writes for the console's own interrupt
(`[Request interrupted by user]`, or the same with `for tool use`) is no
`foreign_turn`: it is passed over while a turn the console interrupted has not
ended, and only when it is exactly that text and unmarked. Claude Code ends such a
turn as an error (`error_during_execution`). `turn_end` carries `interrupted_by:
"owner"` when the owner's own Interrupt was the first the console sent for that
turn, `"act_limit"` when the time limit of a turn the console started was (below),
and is without the field otherwise. For these two the page says 「あなたが中断しました」
or 「時間切れのため、コンソールが止めました」 and shows no error, and names the tools only
when the turn called one.

| Event | Fields | When |
|---|---|---|
| `mode_request` | `request` (the request's name), `target` (`auto` or `default`), `by` (`owner` or `console`) | the console opens a mode request, in the same change that queues it. It opens one only while none is open, it has not stopped and the child has not exited |
| `mode_request_closed` | `request`, `target`, `by`, `outcome`, and `word` when the outcome is `other_word` | at most once per `mode_request`: when the session lets go of it, or when the child exits (then in the same change as `child_exited` and after it). The console's stop closes nothing |

`outcome`: `confirmed` (Claude Code's answer, or for a switch back to asking the
`status` report after it, confirmed the mode), `unconfirmed` (the answer was not
a success or carried no mode word), `other_word` (it answered with another word,
given as `word`) or `child_exited`. What the page shows as awaited is read from
these two events and from nothing else.

The model and the effort Claude Code runs on are changed one at a time and only
between turns. In these events `what` is `model` or `effort`.

| Event | Fields | When |
|---|---|---|
| `choice` | `what`, `word` (one of the words `/model` or `/effort` takes, or null for a model of a family the console does not know), `source`, and for a model `resolved` (the full name Claude Code gave, null until it has given one) | what Claude Code runs on, as far as the console knows it, each time that changes. `source`: `start` (what the console started it with), `init` (the model its line at the start of a turn names) or `owner` (its answer to a change) |
| `choice_request` | `request` (the request's name), `what`, `target` (the word asked for) | the console opens a change, in the same change that queues it. It opens one only while `choosing` is true |
| `choice_request_closed` | `request`, `what`, `target`, `outcome`, and `value` when Claude Code named one (a full model name or an effort word) | at most once per `choice_request`: when Claude Code's answer is read, or when the child exits. The console's stop closes nothing |
| `choosing` | `value`, `reason` | whether a change is taken now, at the start and each time that or its reason changes |

`choice_request_closed.outcome`: `confirmed` (Claude Code named the value asked
for), `other_value` (it named another, which is the value the page then shows),
`refused` (it answered with an error), `unnamed` (its answer names no value) or
`child_exited`. After the last three the page goes on showing the earlier value.

### Turns the console starts

While it runs, the console can start a turn by itself (`lib/kairomone/console/scheduler.rb`): a greeting, a
diary entry, a week's reflection or a walk of the individual a page shows, only while its switch is on and as often
a day as the column in use gives (below), and the next cycle of a learning run the owner asked for with
「この間隔で学習を頼む」. A switch comes on only by the owner: by their press on it, or at a birth, by the boxes they left
ticked beside the creation draft on their page (below). The week's reflection has no switch of its own and follows
the diary's. The text is

    [Kairomone console: <act> <listing ID>]

    コンソールからの合図です。持ち主の言葉ではありません。<one fixed sentence>

`<act>` is `greet`, `diary`, `week`, `walk` or `learn`, and the sentence `持ち主に短く話しかけてください。`,
`今日の日記を書いてください。`, `今週のふりかえりを書いてください。`, `散歩に行ってください。` or
`いま動いている学習を、1回だけ進めてください。`. A greeting's is followed by the part of the day at the time of the signal,
so that three greetings of a day are not three times the same: `いまは朝です。` from 7, `いまは昼です。` from 11,
`いまは夜です。` from 17 until 7 the next morning, by local hours and in both columns.

It is reported as `console_turn`, never as `owner_message`; the page heads it 「コンソールの合図（…）」 and shows the
text behind a disclosure. A message of the page always begins with its ID line, so neither can be taken for the
other. None starts while a turn runs, a change of the mode, the model or the effort or a permission request is
open, within a minute (ten for the acts of a day) of the last thing said or finished, while a page says that its
owner is typing, or while the owner's answer to the boxes of a creation draft still waits for the look after its turn
(below). Two acts of a day lie at least half an hour apart, counted over all Kairomones of the host. Each has a time limit: then `console_turn_over` is reported, the turn is interrupted, and what it
asked is denied (`by: "act_limit"`), as is anything it left open at its end. A learning signal is given only while at
least 15 minutes are left before the end time.

How often an act of a day comes stands in one table with a free and a paid column (`Kairomone::Plan::ACTS`,
`lib/kairomone/plan.rb`; the numbers are provisional). The column in use is `free` when the process was started with
`KAIROMONE_PLAN_ROW=free` and `paid` in every other case; nothing in the package sets that variable, and the skills'
limits read the same column (`Plan.row`). A host that serves the free column sets it for its KairosChain server and
for its console alike: the console brakes the signals, the server refuses the walk. A day of the acts begins at
seven in the morning, local time (`Plan.day`).

| Act | free | paid | A signal comes only when |
|---|---|---|---|
| `greet` | one on a day | one in each of three parts of the day: from 7, from 11, from 17 until 7 | no greeting was signalled in this window yet, by the kept time of the last one alone |
| `diary` | one on a day | one on a day | today's entry is not written and something was learned since the last one; auto mode |
| `week` | none | one on a day | the diary's switch is on and the library says that a reflection is due (`diary_material` with `span: "week"`: from seven o'clock on Saturday morning to the end of Sunday by the diary clock's own calendar, two daily entries or more in that week, none written for it); auto mode |
| `walk` | one on a day | three on a day, at least three hours after the last | no finds wait for the owner's answer, and both counts below leave a walk of its own; auto mode |

Walks are counted twice, and a walk signal comes only when both counts leave one. The library's
(`Instance#walk_room`, which `walks` hands out as `room` `{row, a_day, taken, last_at, asked, own}`): the walks that
began on that day by the individual's own ledger, whoever asked for them and from which session, and when the last
one began; `own` says whether one of its own may start now, `asked` whether one the owner asks for may. The
scheduler's own: its walk signals of that day and nothing else, whatever came of them. So a signal that started no
walk (a refused start, a turn that failed) is not repeated at once. A press of 「いま散歩に行かせる」, which the
scheduler knows by the page's sentence as the whole of an accepted message after the ID line ("What the page
sends"), is no signal and is not in that count, whether it comes before the day's first signal or after it. The
scheduler keeps the time of the press as the walk's `last`, whether or not a walk began: the page shows it under the
walk's switch (「前回」), and the half hour between two acts and the column's hours before the next walk of its own
are counted from it. A walk the owner asked for that began is one of the day's by the ledger, which the scheduler
asks before every signal of its own, and a press that started no walk costs no walk in either column. In the free
column the library itself refuses a further walk of the day, whoever asks and from which session (`walk_start`:
`This Kairomone has taken today's walk; on this host's plan it walks once a day. The walk did not start.`), before
anything is counted at the operator policy, and hands back today's walk while it is still out. In the paid column it
refuses none for their number: three a day and three hours apart bind only the walks the console signals, and a walk
the owner asks for is one of the three once it has begun, by the ledger. In either column it still refuses one when the
ledger cannot be read, when there is no room for the finds, or when an operator policy does.

A Kairomone made from the creation draft on the owner's page starts with those of `greet`, `diary` and `walk`
switched on whose boxes stood ticked beside that draft; the boxes start ticked (`Scheduler::BIRTH`; with `false` no
boxes are held, the page draws none and every Kairomone starts with no switch). The scheduler holds at most one
entry, for the draft taken last, and one set of ticks, in memory only:

- `GET /status`, after a read that succeeded, hands it the creation draft the answer names (`draft_seen`). It takes
  the boxes of that draft only between turns (no turn open, the session not stopped, Claude Code not exited, nothing
  in `trouble`), so that they stand on the page before the owner answers the draft, and only when its own read of the
  host names the same draft and does not list that draft's ID. The two reads are not one instant: a birth by another
  session can fall between them, and a draft that waits beside its listed ID is the older read. Anything else takes
  no boxes. Between turns, an answer that names a draft other than the held one first has the held one settled by a
  look of its own, which asks as the looks of the clock do (below) and is not counted: the entry does not go at it
  for no draft waiting, and the owner's answer does not lapse at it for its turn having ended. That look may adopt,
  let the boxes go and send an `acts` event, also when the named draft is then not taken: a Kairomone made from the
  held draft in the turn that has just ended still gets its ticks. A newer draft that takes the entry keeps the ticks.
- `POST /acts` with `draft` changes one tick (above), and none from the moment the session has accepted a message
  until its turn has ended (`Session#turn_open?`): the ticks that count at a birth are those that stood when the
  owner's message was taken. A press that comes after the end of that message's turn and before the look that settles
  it first has the turn's birth settled, by a look that is not counted either, with the ticks that stood. It is then
  answered as any press is: `no_draft` when a Kairomone was made and the boxes went, and taken when the turn made
  none. Where that look cannot read, that turn is not settled yet, and the press is refused as during it
  (`turn_in_progress`).
- At every look of its clock, while it holds an entry, it reads first whether that draft still waits and then whom
  the host lists, because a birth deletes its draft before it lists the Kairomone. It asks in this order, and the
  first that holds decides:
  - The draft's listing ID is listed: a Kairomone was made. This is asked before whether the draft waits, because the
    two reads are not one instant, and a draft never waits while its ID is listed. It gets the ticks as its three
    switches (`on` as ticked, `last` null, saved in the switch file) only when a message of the page was taken after
    the boxes were announced and the ID is found listed while that message's turn is open or at the look after its
    end. The scheduler sees that the ID came to be listed, not who listed it: another session, `kairomone_create`
    without a draft, `kairomone_init` or a restore under that ID takes the ticks too when it lists it in that time
    (known and accepted: reading the model's own tool call would put a model into the path the boxes keep free of
    one). Listed at any other time it gets no switch from its birth: in the turn that stored its draft, in a turn the
    console started, before the owner's message. Either way the entry goes and the ticks are three again.
  - Somebody else is listed who was not at the look before: every draft went with that birth, so the entry goes and
    the ticks are three again.
  - The draft still waits: nothing changes. No look that keeps the entry sets the ticks back to three.
  - Another draft waits in its place: the entry goes at that look, and the ticks stay for the draft that follows.
  - No draft waits, at two looks in a row: the entry goes and the ticks stay.
- The owner's answer to the boxes stands from their message until a look whose reads began after its turn had ended,
  so what was made in the turn is still found by the look after its end. Claude Code having exited counts as no turn
  open. While the answer still waits for that look (a look could not read, or the turn ended while it read), the
  scheduler starts no turn of its own.
- A read that fails changes nothing, and the look is made again. If the switches cannot be saved at a birth, every
  switch is turned off and `trouble` is `unwritable`. A restart of the console forgets the ticks.

The page promises only what the console holds: it draws the boxes for the draft the latest `acts` event names in
`birth`, with that event's ticks, and none for an event without `birth`, with another draft or with `trouble`. The
row of boxes comes, changes and goes at an `acts` event, with no status read, and never draws the item's two buttons
anew. While one call of the page for a tick is unsettled, all three boxes are off, and so are the draft's answers and
Send, because typed words can accept the draft too. The boxes are off as well while a turn
is open, with one sentence beside them that says why (`返事の途中はチェックを変えられません。返事が終わってから選んでください。`),
and through every hold of the request buttons (400 ms after the page moved one, "What the page
sends"): the row's own coming moves the item's two buttons down. Once Claude Code has exited the console's event
names no `birth`, so the page draws no box: nothing can be accepted there until the console is started again. What
became of a press that was refused or got no answer is said beside the boxes (for `turn_in_progress`:
`返事の途中だったので、チェックを変えられませんでした。返事が終わってから選んでください。`); after `no_draft` the page reads the
status again.

`acts` carries the whole state, on every change and once at the start: `offered` (the acts with a switch here),
`kairomones` `{<listing ID>: {<act>: {on, last}}}` (none listed: off), `learn` (null, or `{kairomone, every, cycles, end_at,
state, why, next_at, signals, unread}`; `state` `armed`, `live` or `ended`; `next_at` null when no signal comes any more; `why`
one of `owner`, `time`, `count`, `run_ended`, `no_run`, `no_progress`, `restarted`, `exited`, `error`), `trouble` (null,
`unreadable`, `unwritable` or `error`: then every switch is off, and with `error` the learning signals have stopped too),
`birth` (null, or `{draft, kairomone, acts: {greet, diary, walk}}`: the sha256 of the creation draft whose boxes the
console holds, the listing ID it would make and the three ticks; null also while `trouble` is set, and once Claude
Code has exited, which the page learns by an `acts` event at the scheduler's next look at the latest) and `plan`, the
numbers of the column in use as the page says them (`{row, greet: {a_day}, diary: {a_day, week}, walk: {a_day,
apart_hours, binds_asked}}`: `row` is `free` or `paid`, `week` whether the column has a week's reflection, `binds_asked`
whether a walk the owner asks for is bound too). The switches and last times are kept in
`.kairos/run/kairomone_console_acts.json` (schema 1). Beside `on` and `last` this build keeps, each optional when the
file is read: under `walk` the day of its count and the count (`day`, `count`), under `diary` the time of the last
signal for a week's reflection (`week`). A file written before there were any loads as it is: it keeps no count, so
the `last` of its walk is read as one walk of the day it lies on. The ticks of the boxes are in no file.

Values the page should expect:

- `accepting.reason`: `mode_unconfirmed`, `turn_in_progress`, `stopped` (the
  console's own stop), `child_exited` (Claude Code exited; the console still runs),
  `memory_cap`. A message can also be refused as `empty`, `too_long` (over 32 KiB)
  or `invalid_text`; a mode change as `invalid_mode`, `stopped`, `child_exited`,
  `not_started` or `mode_change_pending`.
- `choosing.reason`: `stopped`, `child_exited`, `not_started`,
  `choice_change_pending` or `turn_in_progress` (the first that holds, in that
  order), null while a change is taken. `/model` and `/effort` are refused with
  the same reasons, or with `invalid_word` for a word `/model` or `/effort` does not take.
- `permission_answered.by`: `owner` (the page), `console_stop` (denied because
  the console stopped), `act_limit` (asked in a turn the console started, which has ended, was interrupted or reached its limit) or `console` (denied by a console rule without asking:
  the request came in a turn the console did not start, its id repeats an
  answered one, Claude Code withdrew it, or the console takes no answer under
  its id on `POST /permission/<request_id>`: `.` or `..`, more than 1,024
  bytes as `encodeURIComponent` writes it, or a path that climbs above the root
  once decoded). A `notice` event says which. A request of the owner's turn stays
  pending after that turn has ended, until the owner answers it or the console stops; one asked in a turn the console
  started is denied with that turn. A control request
  whose id is not valid UTF-8 is never shown or pending: no answer can name it,
  and a `notice` says it was not answered.
- `permission_request.exact` is false when the tool name or input holds a value
  JSON cannot carry back unchanged (text that is not UTF-8, a number outside the
  double range, an integer beyond ±(2^53 − 1), which the page's JSON parse
  rounds). Such a request waits like any other but can only be denied,
  because an allow carries back exactly the input shown. In every event, invalid
  bytes are shown as U+FFFD and a number out of range as the text `Infinity`; an
  integer beyond ±(2^53 − 1) stays a JSON number, which the page shows rounded.
- `tool_result.content` is Claude Code's own value: a string or a list of
  content blocks. Show it as text.

The status panel follows the display rules of `status.html` above: unknown is
never shown as zero, and an integrity pass needs `state: "readable"` and
`valid: true`.

## Starter figures (templates/starters/)

One SVG per shipped kind (`templates/characters.json`), shown from the hatchling stage until the owner accepts a
drawing of the individual's own; an individual in the egg stage, one of a kind that ships no file (`unknown`,
`other`), and one whose accepted drawing is absent or fails the check show the egg. A starter is package content:
no record names it, it answers no milestone, and it is read and passed through `Kairomone::Art.check!`, the same
check as any drawing, each time it is given out; a file that is absent, unreadable or fails shows the egg. `kairomone_art material` hands it to the composer as `starter`, so the first drawing
continues from it.

The eight files were drawn on 2026-11-23 by the Codex CLI (0.171.0, model gpt-6.2-astra, read-only sandbox) from one
prompt giving each kind's starter appearance and the art check's rules, and were taken in after passing the check
with one edit: each `<title>` now names the kind's figure only (the drawn titles carried names of their own). The owner page moves the drawing with CSS on the image element; the files themselves are static.

## The picture library (templates/looks/)

128 figures (sixteen per kind), sixty further looks of the ten shipped eggs and forty small items, drawn with Claude Opus 5.6
in December 2026 and copied from the finished set without a change. A figure is a folder of fourteen SVG files: its
ground, moving part, body, paw, six faces, and the parts it gains as a young one, an adult and a legend. `catalogue.json`
names every picture, one to a line, with the points where a head, a neck and a hand are, what each figure is called
(`name`, Japanese and English) and the words that lead to it, and which subjects of a
profession's focus or which stance each item stands for.

Only an individual made with `kairomone_create` or `kairomone_init` since the library was added has one of its figures:
its birth record says so. The `kind_label` of the profile in force chooses the figure when it names one of its kind;
otherwise, and among several named alike, the birth's value chooses, by chance and always the same. Which look of its egg
it has is chance alone. Everyone else, an individual made before, received or
fused, keeps the starter figure and the egg above. From the figure's parts the server makes one flat image of the
current stage (the snapshot, `kairomone_art get` and the composer are given that one) and, for the owner page only, its
layers. A file that is missing or fails the check shows the starter of the kind in both places.

- To take a picture out, add its name to `dropped` as the selection page gives it (`"dropped": ["animal_bear",
  "item_ball"]`; an egg's name begins with `egg_`). Only the Kairomones that had it change. A name that belongs to
  no picture is ignored without a message (test_kairomone_looks.rb names it). Never rename or delete a picture that
  was in a release.
- To add one, put its files in, give its line `"since": <the new version>` and raise `version`: nobody already born changes.
- `"draw": false` gives those born from then on the classic pictures. Nobody loses a figure by it.
- After an edit, ask whether the list can still be used. While it cannot, everyone shows the classic pictures and no
  Kairomone can be made:

```
ruby -I <KairosChain lib> -I lib -e 'require "kairomone"; puts Kairomone::Looks.catalogue ? "usable" : "NOT usable"'
```

In a status payload `art.layers` of such a figure has five keys more than a starter's: `name` (what the figure is called in
Japanese), `named` (true when the profile's own word chose it, false when it is borrowed by chance; a word that names several alike chooses none), `pivot` (the point its moving
part turns about, two even numbers in hundredths of the frame; the page has a style rule for each), `faces` (the six,
of which the page shows one) and, with a profession, `outfit` (`slot`, `data_uri`: what is worn; the item in the hand is
in the stack). These layers come beside an accepted drawing too, and the page then offers 「絵」「姿」, starting on 絵
(both pictures stand in one square, so that a press moves neither this switch nor 効果音 above it); 姿
is kept in the tab. The face says what the page is doing: thinking while a turn of its runs, surprised as it hatches,
happy at any other growth moment, sleepy after ten minutes without a word, a press or a turn, normal otherwise. The
sad one is never shown. None of it is sent, recorded or put into the snapshot.

## Folded tool cards on the owner page

The cards of one stretch of work sit in one closed group whose line says four things and no more: how many calls,
which tools (a call of `kairomone_growth` by its command: 散歩 for a walk's, 学習 for the rest), how many wait for the owner now (確認待ち), and how many did not end as a plain result (要確認: a
refusal, an error, a Kairomone tool answering `success: false`, a call left without a result). The line does not
say which of those it was; the card inside does. Every card is in the group unchanged. While a reply is being made a strip under the
log says so, and 「返事を書いています」 while its words appear. While that reply is for the individual shown and no request
waits, the strip also names, after 学習中 and cut to one line, the topic of that individual's open learning cycle (a claim whose lease has not passed by the page's clock, which is also what the badge and the line on the left go by), whether or not
the reply is the one working it. A request waiting for the owner is not folded: its box shows the exact input, open, under
one plain sentence naming the tool.

