import type { EngineInterface, Register, SessionMessage } from 'claude-code'

// compaction_handoff mod (design log/compaction_handoff_design_v0.8.md, INV-2, INV-10..14, INV-22, INV-29, INV-31, INV-33).
// Claude Code layer only. Two ways lead from the threshold to a compaction that a
// handoff precedes. Between turns the mod drives a cycle: it asks for the handoff
// as a turn of its own, compacts as soon as that turn has ended, then asks for the
// read-back. Inside a turn Claude Code compacts by itself; the mod holds that off
// for a few model requests and asks the running work for the handoff. Everything
// about L2 (config, recognition, wording) comes from the SkillSet's
// ../hooks/probe.rb; this file holds no L2 rule.

type Entry = { name: string; session: string; written_at: string }

type Probe = {
  ok: true
  session: string
  compact_at_tokens: number
  request_ratio: number
  request_point: number
  compact_after_handoff?: boolean
  handoff: Entry | null
  fresh: boolean
  request_text: string
  note_text: string
  compact_instructions: string
  readback_text: string
}

// The driven cycle. armed: waiting for the threshold; requested / compacting:
// under way; disarmed: waiting for usage below the threshold; paused: the
// operator interrupted it, waiting a few turns.
type Phase = 'armed' | 'requested' | 'compacting' | 'disarmed' | 'paused'

// The request and one repeat (INV-11).
const MAX_REQUESTS = 2
// Main-thread turn ends after a request that may pass without its turn being
// seen (a hook rewrote the marker, the prompt was never started) before the
// cycle moves on as if the request turn had ended.
const REQUEST_PATIENCE = 3
// Request turns that ended in an error or refusal that are not counted as
// answered; past this they count, so a lasting error still ends in a compaction.
const MAX_ERRORED = 2
// Main-thread turn ends the mod waits after the operator interrupted its cycle.
const PAUSE_TURNS = 3
// Held-off compactions in a row before waiting for the next turn end.
const MAX_VETOES = 2
// A compaction refused because a turn still runs is tried again this often.
const BUSY_RETRY_MS = 2000
const MAX_BUSY_RETRIES = 5
const MARK = '[compaction_handoff request'
// Holds of Claude Code's own compaction in one cycle (INV-2). Two were enough in
// the live checks: one where context_save was loaded, two where it had to be.
const MAX_HOLDS = 4
// Tokens kept free below the model's window, so that a handoff still fits.
const HANDOFF_ROOM = 20_000
// The host's estimate of the next request is not the mod's.
const START_MARGIN = 0.97
// Auto mode's check refused a tool call because the conversation is too long for
// it: the compaction that follows is what lets the session go on.
const TOO_LONG_FOR_CHECK = /too long for (?:auto mode's|its) (?:safety check|classifier)|classifier transcript exceeded/i

// What the mod has seen of the conversation itself. Module-level, like the
// cycle: a reload of the mod starts both over.
const main = {
  // The running main-thread turn; undefined between turns, or when this load of
  // the mod has not seen one start.
  turn: undefined as string | undefined,
  // The last model request of the running turn got an answer. One the API refused
  // as too long gets none, and the compaction after it is a rescue.
  answered: true,
  // A main-thread turn has ended, not by the operator's interrupt, and no other
  // has begun since: only here may a driven cycle act (INV-31).
  rested: false,
}

// One cycle for both ways; a compaction that stands closes it (INV-31). `gen`
// names the driven part; a step resumed after its cycle ended sees another value
// and does nothing (INV-11).
const cycle = {
  gen: 0,
  phase: 'armed' as Phase,
  marker: '',
  requestTurn: undefined as string | undefined,
  requestEnded: false,
  turnsSinceRequest: 0,
  requestedAt: '',
  requests: 0,
  // The request turn ended in an error or a refusal: the agent had no chance
  // to write, so the request is not counted and is asked again after a turn
  // that is not the mod's own.
  awaitOther: false,
  errored: 0,
  pauseTurns: 0,
  vetoes: 0,
  busyRetries: 0,
  retry: undefined as { cancel: () => void } | undefined,
  // The last usage figure measured in this cycle.
  measured: undefined as { tokens: number; window: number } | undefined,
  // Times Claude Code's own compaction was held off since the last one that stood.
  holds: 0,
  // True while the mod's own $.session.compact call is in flight, so the
  // session.compact hook leaves that cycle to compact() to close.
  inOwnCall: false,
  // Compactions under way that the mod did not start. No step of the driven
  // cycle acts meanwhile; whether they stood decides what becomes of it.
  outside: 0,
  // The time of the request whose read-back is still to be said, after the host
  // compacted inside a turn of a driven cycle (INV-12).
  owed: undefined as string | undefined,
  limits: undefined as { ratio: number; point: number } | undefined,
  chain: Promise.resolve() as Promise<void>,
}

// What the status line says when nothing else is to be said.
const standing = {
  // A compaction ran without the handoff that was asked for; shown until the
  // next turn starts.
  missed: undefined as string | undefined,
  // The points do not stand in order (INV-33).
  order: undefined as string | undefined,
}

// Claude Code shows the plugin's name in front of the line.
function status($: EngineInterface, text?: string) {
  $.ui.status(text ?? standing.missed ?? standing.order)
}

function reason(err: unknown): string {
  return (err instanceof Error ? err.message : String(err)).slice(0, 100)
}

const driven = () => cycle.phase === 'requested' || cycle.phase === 'compacting'

// Ends the driven part alone. What was held inside a turn still counts.
function endDriven(next: Phase) {
  cycle.retry?.cancel()
  cycle.gen += 1
  cycle.phase = next
  cycle.marker = ''
  cycle.requestTurn = undefined
  cycle.requestEnded = false
  cycle.turnsSinceRequest = 0
  cycle.requestedAt = ''
  cycle.requests = 0
  cycle.awaitOther = false
  cycle.errored = 0
  cycle.pauseTurns = 0
  cycle.vetoes = 0
  cycle.busyRetries = 0
  cycle.retry = undefined
}

// A compaction stood, or the conversation ended: nothing of this cycle counts in
// the next.
function closeCycle(next: Phase) {
  endDriven(next)
  cycle.measured = undefined
  cycle.holds = 0
  cycle.owed = undefined
}

// One step at a time, in arrival order. A step that fails shows why in the
// status line and leaves the cycle where the next main-thread turn end takes
// it up again (INV-11, INV-13).
function enqueue($: EngineInterface, work: () => Promise<void>) {
  cycle.chain = cycle.chain.then(work).catch((err: unknown) => {
    status($, `skipped, will retry after the next turn: ${reason(err)}`)
  })
}
// Work that outlives the hook that noticed it runs from a timer.
function later($: EngineInterface, ms: number, work: () => Promise<void>) {
  return $.clock.after(ms, () => enqueue($, work))
}

async function probe($: EngineInterface, ...args: string[]): Promise<Probe> {
  const root = await $.session.root()
  const argv = ['ruby', `${$.plugin.root}/../hooks/probe.rb`, '--session', await $.session.id(), ...args]
  const run = await $.process.run(argv, { cwd: root, env: { CLAUDE_PROJECT_DIR: root }, timeoutMs: 30000 })
  let parsed: { ok?: boolean; error?: string }
  try {
    parsed = JSON.parse(run.stdout)
  } catch {
    throw new Error(`probe printed no JSON (exit ${run.exitCode})`)
  }
  if (run.exitCode !== 0 || parsed.ok !== true) throw new Error(`probe: ${parsed.error ?? `exit ${run.exitCode}`}`)
  return parsed as Probe
}

// The operator's switch in the SkillSet's config (INV-22). It stops the driven
// cycle, not the holds: inside a turn it is Claude Code that compacts. Asking and
// compacting each look at a config just read, so turning it off also ends a
// cycle under way; armed again, the mod acts after the first turn that ends once it is back on.
function switchedOff($: EngineInterface, p: Probe): boolean {
  if (p.compact_after_handoff !== false) return false
  endDriven('armed')
  status($, 'off (compact_after_handoff: false)')
  return true
}

function threshold(limits: { ratio: number; point: number }, window: number): number {
  return window > 0 ? Math.min(limits.point, Math.floor(limits.ratio * window)) : limits.point
}

// INV-33: the threshold lies below the start of the host's own compaction, and
// that below the ceiling. Otherwise one of the two ways never gets its turn.
async function order($: EngineInterface, limits: { ratio: number; point: number }): Promise<string | undefined> {
  const { window, breakdown } = (await $.session.usage({ breakdown: 'summary' })).context
  const start = breakdown?.autoCompactThreshold
  const from = threshold(limits, window)
  if (start === undefined || breakdown?.isAutoCompactEnabled === false) {
    return 'automatic compaction is off in this session: inside a long turn nothing compacts it before the limit'
  }
  if (from >= start) {
    return `Claude Code compacts by itself from ${start} tokens, before the request point of ${from}: the handoff is asked for only there`
  }
  if (start >= window - HANDOFF_ROOM) {
    return `Claude Code compacts by itself only from ${start} of ${window} tokens: too late to ask for a handoff inside a turn`
  }
  return undefined
}

// What the last figure of this cycle calls for. The driven cycle begins only
// after a turn has ended that the operator did not interrupt; while one runs, the
// host's own compaction is the way (INV-31).
async function weigh($: EngineInterface) {
  const gen = cycle.gen
  const seen = cycle.measured
  if (seen === undefined) return
  if (!cycle.limits) {
    const p = await probe($)
    const limits = { ratio: p.request_ratio, point: p.request_point }
    // A session whose figures cannot be read is told nothing about their order.
    const line = await order($, limits).catch(() => undefined)
    if (cycle.gen !== gen) return
    cycle.limits = limits
    if (line !== standing.order) {
      standing.order = line
      if (cycle.phase === 'armed') status($)
    }
  }
  const from = threshold(cycle.limits, seen.window)
  if (cycle.phase === 'disarmed' && seen.tokens < from) {
    cycle.phase = 'armed'
    cycle.limits = undefined // the config is read again for the next cycle
    status($)
  } else if (cycle.phase === 'disarmed') {
    status($, `off until usage falls below ${from} tokens (now ${seen.tokens})`)
  } else if (cycle.phase === 'armed' && seen.tokens >= from && main.rested) {
    await request($)
  }
}

async function request($: EngineInterface) {
  const gen = cycle.gen
  const at = cycle.requests === 0 ? new Date(await $.clock.now()).toISOString() : cycle.requestedAt
  const p = await probe($, '--since', at)
  if (cycle.gen !== gen || cycle.outside > 0 || !main.rested || switchedOff($, p)) return
  cycle.requestedAt = at
  cycle.marker = `${MARK} ${Math.random().toString(16).slice(2, 10)}]`
  cycle.requestTurn = undefined
  cycle.requestEnded = false
  cycle.turnsSinceRequest = 0
  cycle.requests += 1
  cycle.phase = 'requested'
  cycle.owed = undefined
  status($, `handoff requested (${cycle.requests}/${MAX_REQUESTS})`)
  // A request that never becomes a turn counts as one that ended without a
  // handoff; the next turn end moves the cycle on.
  const marker = cycle.marker
  const missed = (why: string) => {
    if (cycle.gen !== gen || cycle.marker !== marker) return
    cycle.requestEnded = true
    status($, `request not delivered (${why}); will move on after the next turn`)
  }
  void $.prompt.submit({ text: `${cycle.marker}\n${p.request_text}` }).then(
    r => {
      if ('drop' in r && r.drop !== undefined) missed(`dropped by a hook: ${r.drop}`)
    },
    (err: unknown) => missed(reason(err)),
  )
}

// After the request turn (or the patience) has passed: compact when a fresh
// handoff exists or the repeat is spent, else ask once more.
async function advance($: EngineInterface) {
  const gen = cycle.gen
  const p = await probe($, '--since', cycle.requestedAt)
  if (cycle.gen !== gen || cycle.phase !== 'requested') return
  if (p.fresh || cycle.requests >= MAX_REQUESTS) {
    cycle.phase = 'compacting'
    await compact($, p)
  } else {
    await request($)
  }
}

function retryCompact($: EngineInterface, ms: number) {
  cycle.retry?.cancel()
  cycle.retry = later($, ms, () => compact($))
}

// `known` is a probe the caller has just made in this cycle; without it the
// probe is read again (a retry, a later turn end).
async function compact($: EngineInterface, known?: Probe) {
  const gen = cycle.gen
  if (cycle.phase !== 'compacting') return
  const p = known ?? (await probe($, '--since', cycle.requestedAt))
  if (cycle.gen !== gen || cycle.phase !== 'compacting' || cycle.outside > 0 || switchedOff($, p)) return
  let result: Awaited<ReturnType<EngineInterface['session']['compact']>>
  cycle.inOwnCall = true
  try {
    result = await $.session.compact({ instructions: p.compact_instructions })
  } catch (err) {
    // Most often a turn still runs (INV-11): try again shortly, then at the next turn end.
    if (cycle.gen !== gen) return
    if (cycle.busyRetries < MAX_BUSY_RETRIES) {
      cycle.busyRetries += 1
      retryCompact($, BUSY_RETRY_MS)
      status($, `compaction not started (${reason(err)}); retrying`)
    } else {
      status($, `compaction not started (${reason(err)}); trying again after the next turn`)
    }
    return
  } finally {
    cycle.inOwnCall = false
  }
  if (cycle.gen !== gen) return
  if (result.skip !== undefined) {
    cycle.vetoes += 1
    if (cycle.vetoes < MAX_VETOES) {
      retryCompact($, 0)
      status($, `compaction held off (${result.skip}); trying once more`)
    } else {
      status($, `compaction held off ${cycle.vetoes} times (${result.skip}); trying again after the next turn`)
    }
    return
  }
  // Re-armed only by a measurement below the threshold (INV-10).
  closeCycle('disarmed')
  status($, p.fresh ? 'compacted; read-back requested' : 'compacted; no handoff was found')
  readBack($, p)
}

// INV-12: without this prompt nothing starts the next turn, since a driven cycle
// begins where one has ended.
function readBack($: EngineInterface, p: Probe) {
  void $.prompt.submit({ text: p.readback_text }).then(
    r => {
      if ('drop' in r && r.drop !== undefined) status($, `read-back not delivered (dropped by a hook: ${r.drop})`)
    },
    (err: unknown) => status($, `read-back not delivered (${reason(err)})`),
  )
}

// The read-back after the host compacted in a driven cycle: at the end of the
// turn it compacted in, unless a new driven cycle has begun there.
async function payOwed($: EngineInterface) {
  const since = cycle.owed
  if (since === undefined) return
  const p = await probe($, '--since', since)
  // A new driven cycle clears it; so does an interrupt. Where the next turn has
  // begun already, its end is the place.
  if (cycle.owed !== since || !main.rested) return
  cycle.owed = undefined
  if (p.compact_after_handoff !== false) readBack($, p)
}

// What has come in since the last answer.
function since(messages: readonly SessionMessage[]): readonly SessionMessage[] {
  let from = messages.length
  while (from > 0 && messages[from - 1]!.role !== 'assistant') from -= 1
  return messages.slice(from)
}

function refusedByCheck(rows: readonly SessionMessage[]): boolean {
  return rows.some(m => (m.toolResults ?? []).some(r => TOO_LONG_FOR_CHECK.test(r.text.slice(0, 500))))
}

// INV-2: whether a compaction Claude Code is about to make waits for the handoff.
// It waits only when it is early (made because the start is reached, not after a
// request that failed), no handoff counts, and the next answer can still bring
// one. `counts` is undefined when it was not looked up.
async function hold($: EngineInterface, messages: readonly SessionMessage[]): Promise<{ skip?: string; counts?: boolean }> {
  const turn = main.turn
  const rows = since(messages)
  if (turn === undefined || !main.answered || refusedByCheck(rows)) return {}
  const { tokens, window, breakdown } = (await $.session.usage({ breakdown: 'summary' })).context
  const start = breakdown?.autoCompactThreshold
  if (tokens === undefined || start === undefined) return {}
  // About what the next request will hold: the last answer's usage and what has come in since.
  const size = tokens + Math.ceil(JSON.stringify(rows).length / 3)
  if (size < start * START_MARGIN) return {}
  const p = driven()
    ? await probe($, '--since', cycle.requestedAt)
    : await probe($, '--transcript', (await $.session.info()).transcriptPath, '--window', String(window), '--start', String(start))
  if (p.fresh) return { counts: true }
  if (main.turn !== turn || size >= window - HANDOFF_ROOM || cycle.holds >= MAX_HOLDS) return { counts: false }
  // INV-29: a hold is an ask, once a cycle, unless this very turn is already
  // answering the driven cycle's request. A hold nobody hears of is only a delay.
  if (cycle.holds === 0 && !(cycle.phase === 'requested' && cycle.requestTurn === turn)) {
    const row = await $.session.append({ message: { type: 'user', content: [{ type: 'text', text: p.note_text }] } })
    if ('deny' in row && row.deny !== undefined) throw new Error(`the request was not taken: ${row.deny}`)
  }
  cycle.holds += 1
  status($, `Claude Code's compaction waits for the handoff (${cycle.holds}/${MAX_HOLDS})`)
  return { skip: 'waiting for the handoff', counts: false }
}

export const register: Register = on => {
  on('session.measure', ($, e, next) => {
    const { tokens, window } = e.context
    if (tokens !== undefined && e.changed.includes('context')) {
      // A figure belongs to the cycle it was measured in (INV-7, INV-11).
      const gen = cycle.gen
      later($, 0, async () => {
        if (cycle.gen !== gen) return
        cycle.measured = { tokens, window }
        await weigh($)
      })
    }
    return next(e)
  })

  on('turn.start', ($, e, next) => {
    if (e.agentId === undefined) {
      main.turn = e.turnId
      main.answered = true
      main.rested = false
      if (cycle.phase === 'requested' && cycle.marker !== '' && e.text.includes(cycle.marker)) cycle.requestTurn = e.turnId
      if (standing.missed !== undefined) {
        standing.missed = undefined
        status($)
      }
    }
    return next(e)
  })

  // Whether each model request of the main conversation got an answer.
  on('turn.step', async function* ($, e, next) {
    const answer = yield* next(e)
    if (e.agentId === undefined) main.answered = answer.stopReason !== null
    return answer
  })

  // Every main-thread turn end takes up whatever the cycle left unfinished.
  on('turn.complete', ($, e, next) => {
    if (e.agentId !== undefined) return next(e)
    const { turnId, reason: ended } = e
    main.turn = undefined
    // Synchronously, so a step already queued or probing sees it: the operator
    // interrupted, so the driven cycle is theirs, its read-back included. The mod
    // asks again only after a few more turns (INV-12, INV-13).
    const interrupted = ended === 'aborted' && driven()
    if (ended === 'aborted') cycle.owed = undefined
    if (interrupted) {
      endDriven('paused')
      cycle.pauseTurns = PAUSE_TURNS
      status($, `cycle cancelled: the turn was interrupted; asking again after ${PAUSE_TURNS} turns`)
    }
    later($, 0, async () => {
      main.rested = ended !== 'aborted' && main.turn === undefined
      if (interrupted) return
      if (cycle.phase === 'requested') {
        if (turnId === cycle.requestTurn) {
          if ((ended === 'error' || ended === 'refusal') && cycle.errored < MAX_ERRORED) {
            cycle.errored += 1
            cycle.requests -= 1
            cycle.awaitOther = true
            status($, `request turn ended with ${ended}; asking again after the next turn`)
            return
          }
          cycle.requestEnded = true
        } else {
          cycle.turnsSinceRequest += 1
          if (cycle.awaitOther) {
            cycle.awaitOther = false
            cycle.requestEnded = true
          }
        }
        if (cycle.requestEnded || cycle.turnsSinceRequest >= REQUEST_PATIENCE) await advance($)
      } else if (cycle.phase === 'compacting') {
        cycle.busyRetries = 0
        cycle.vetoes = 0
        cycle.retry?.cancel()
        cycle.retry = undefined
        await compact($)
      } else {
        if (cycle.phase === 'paused') {
          cycle.pauseTurns -= 1
          if (cycle.pauseTurns <= 0) {
            cycle.phase = 'armed'
            status($)
          }
        }
        if (cycle.phase === 'armed') await weigh($)
        await payOwed($)
      }
    })
    return next(e)
  })

  // A /clear or a resume ends the conversation the cycle belongs to; the next
  // one starts armed, its config read again (INV-7: sessions do not cross).
  on('session.end', ($, e, next) => {
    closeCycle('armed')
    cycle.limits = undefined
    main.turn = undefined
    main.rested = false
    standing.missed = undefined
    standing.order = undefined
    status($)
    return next(e)
  })

  // Every compaction of the main conversation the mod did not start. Claude Code's
  // own waits for the handoff where it can (INV-2). One that stands closes the
  // cycle for both ways; one that was held off or failed closes neither (INV-31).
  // A subagent's compaction is its own (INV-7), and a summary prepared ahead
  // installs nothing.
  on('session.compact', async ($, e, next) => {
    if (cycle.inOwnCall || e.agentId !== undefined || e.trigger === 'precompute') return next(e)
    const host = e.trigger === 'auto'
    let counts: boolean | undefined
    if (host) {
      try {
        const h = await hold($, e.messages)
        if (h.skip !== undefined) return { skip: h.skip }
        counts = h.counts
      } catch (err) {
        // What cannot be told or read means no hold.
        status($, `Claude Code's compaction was not held off (${reason(err)})`)
      }
    }
    cycle.outside += 1
    let stood = false
    try {
      const result = await next(e)
      stood = result.skip === undefined
      return result
    } finally {
      cycle.outside -= 1
      if (stood) {
        const since = host && driven() ? cycle.requestedAt : undefined
        const asked = cycle.holds > 0
        closeCycle('disarmed')
        if (since !== undefined) {
          cycle.owed = since
          if (main.turn === undefined) later($, 0, () => payOwed($))
        }
        if (host && asked && counts !== true) standing.missed = 'compacted by Claude Code without the handoff that was asked for'
        status($)
      }
    }
  })
}
