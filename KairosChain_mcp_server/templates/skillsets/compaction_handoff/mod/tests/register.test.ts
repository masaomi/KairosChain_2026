import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'

// The hooks the tests register stand for the engine and for hooks/probe.rb:
// the probe's answer is the one the Ruby side prints (its own tests hold it).

const SID = '11111111-2222-4333-8444-555555555555'
const WINDOW = 1_000_000
const HANDOFF = { name: 'compaction_handoff_11111111_202611031200', session: 'session_x', written_at: '2026-11-03T12:00:05.000Z' }

const SUMMARY = { role: 'user' as const, text: 'summary', toolUses: [] }

type World = {
  compactDelay?: (ms: number) => Promise<void>
  rejectCompact?: boolean
  failOutside?: boolean
  fresh: boolean
  veto?: string
  probeFails?: boolean
  // compact_after_handoff in the SkillSet's config; undefined: a probe that does not name it.
  switch?: boolean
  dropNext?: boolean
  slowProbe?: (ms: number) => Promise<void>
  submits: string[]
  compacts: (string | undefined)[]
  statuses: (string | undefined)[]
  probes: (readonly string[])[]
  // What Claude Code says of its own compaction, and what the running work was sent.
  tokens?: number
  start?: number
  window: number
  autoOn: boolean
  notes: string[]
  denyNote?: string
  unanswered?: boolean
}

function world(on: On, init: Partial<World> = {}): World {
  const w: World = { fresh: false, submits: [], compacts: [], statuses: [], probes: [], notes: [], start: 767_000, window: WINDOW, autoOn: true, ...init }
  on('session.id', () => ({ value: SID }))
  on('session.root', () => ({ value: '/project' }))
  on('process.run', async (_, e) => {
    w.probes.push(e.argv)
    if (w.slowProbe) await w.slowProbe(1000)
    const body = w.probeFails
      ? { ok: false, error: 'config has no compaction_handoff section' }
      : {
          ok: true,
          session: SID,
          compact_at_tokens: 1_000_000,
          request_ratio: 0.7,
          request_point: 700_000,
          compact_after_handoff: w.switch,
          handoff: w.fresh ? HANDOFF : null,
          fresh: w.fresh,
          request_text: 'REQUEST',
          note_text: 'NOTE',
          compact_instructions: w.fresh ? `KEEP ${HANDOFF.name}` : 'NO HANDOFF',
          readback_text: w.fresh ? `READ ${HANDOFF.name}` : 'NONE FOUND',
        }
    const stdout = JSON.stringify(body)
    return { value: { exitCode: w.probeFails ? 1 : 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('prompt.submit', (_, e) => {
    w.submits.push(e.text)
    if (w.dropNext) {
      w.dropNext = false
      return { drop: 'refused by a guard' }
    }
    return { text: e.text }
  })
  on('session.compact', async (_, e) => {
    w.compacts.push(e.instructions)
    if (w.rejectCompact) throw new Error('a turn is running')
    if (w.failOutside && e.instructions === 'the person typed /compact') throw new Error('summary failed')
    if (w.compactDelay) await w.compactDelay(2000)
    return w.veto === undefined ? { messages: [SUMMARY] } : { skip: w.veto }
  })
  on('session.usage', () => ({
    value: {
      context: { tokens: w.tokens, window: w.window, breakdown: { autoCompactThreshold: w.start, isAutoCompactEnabled: w.autoOn } },
    } as never,
  }))
  on('session.info', () => ({ value: { transcriptPath: '/transcripts/s.jsonl' } as never }))
  on('session.append', (_, e, next) => {
    if (w.denyNote !== undefined) return { deny: w.denyNote }
    w.notes.push(e.message.content.map(b => ('text' in b ? String(b.text) : '')).join(''))
    return next(e)
  })
  on('turn.step', async function* (_, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: w.unanswered ? null : 'tool_use', usage: null } as never
  })
  on('ui.status', (_, e) => {
    w.statuses.push(e.text)
    return { value: undefined }
  })
  on('session.measure', (_, e) => ({ changed: e.changed }))
  on('turn.start', (_, e) => ({ turnId: e.turnId }))
  on('turn.complete', (_, e) => ({ text: e.answer }))
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  return w
}

async function measure($: Engine, tokens: number) {
  await $.session.measure({
    context: { tokens, window: WINDOW, percent: Math.round((tokens * 100) / WINDOW) },
    rateLimits: [],
    changed: ['context'],
  })
}

async function turn($: Engine, turnId: string, text: string, reason: 'answer' | 'aborted' = 'answer') {
  await $.turn.start({ text, turnId })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: reason === 'aborted', turnId, reason })
}

// The driven cycle begins only where a turn has ended.
async function rest($: Engine, clock: { settle: () => Promise<void> }) {
  await turn($, 'before', 'earlier work')
  await clock.settle()
}

const lastSubmit = (w: World) => w.submits.at(-1) ?? ''

test('below the threshold nothing is asked', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 699_999)
  await clock.settle()
  expect(w.submits).toEqual([])
  expect(w.compacts).toEqual([])
})

test('past the threshold: ask, compact right after the request turn, then read back', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 700_000)
  await clock.settle()
  expect(w.submits.length).toBe(1)
  expect(lastSubmit(w).startsWith('[compaction_handoff request ')).toBe(true)
  expect(lastSubmit(w)).toContain('REQUEST')
  expect(w.probes.at(-1)?.includes('--since')).toBe(true)

  // A turn the mod did not start (a peer arrival) does not compact.
  await turn($, 'other', 'a peer message arrived')
  await clock.settle()
  expect(w.compacts).toEqual([])

  w.fresh = true
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual([`KEEP ${HANDOFF.name}`])
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)

  // A stale figure after the compaction does not start a second cycle;
  // a figure below the threshold re-arms the mod.
  for (const stale of [800_000, 800_000]) {
    await measure($, stale)
    await clock.settle()
  }
  expect(w.submits.length).toBe(2)
  expect(w.statuses.at(-1)).toBe('off until usage falls below 700000 tokens (now 800000)')
  await measure($, 90_000)
  await clock.settle()
  await measure($, 750_000)
  await clock.settle()
  expect(w.submits.length).toBe(3)
  expect(lastSubmit(w)).toContain('REQUEST')
})

test('without a handoff: one repeat request, then compaction anyway', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  const first = lastSubmit(w)
  await turn($, 'r1', first)
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.submits.length).toBe(2)
  const second = lastSubmit(w)
  expect(second.split('\n')[0]).not.toBe(first.split('\n')[0])
  // The first request's turn cannot be taken for the repeat's.
  await turn($, 'r1-again', first)
  await clock.settle()
  expect(w.compacts).toEqual([])
  await turn($, 'r2', second)
  await clock.settle()
  expect(w.compacts).toEqual(['NO HANDOFF'])
  expect(lastSubmit(w)).toBe('NONE FOUND')
})

test('an interrupted request turn cancels the cycle', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await turn($, 'r1', lastSubmit(w), 'aborted')
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.submits.length).toBe(1)
  expect(w.statuses.at(-1)).toContain('interrupted')
})

test('a held-off compaction is tried once more, then again after the next turn', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true, veto: 'blocked by a hook' })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  expect(w.compacts.length).toBe(2)
  expect(w.submits.length).toBe(1)
  expect(w.statuses.at(-1)).toContain('trying again after the next turn')
  // The next turn end starts a fresh pair of tries.
  await turn($, 'peer', 'a peer message arrived')
  await clock.settle()
  expect(w.compacts.length).toBe(4)
  w.veto = undefined
  await turn($, 'peer2', 'another peer message')
  await clock.settle()
  expect(w.compacts.length).toBe(5)
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
})

test('a probe failing when the request turn ends is taken up at the next turn end', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.probeFails = true
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.statuses.at(-1)).toContain('will retry after the next turn')
  w.probeFails = false
  w.fresh = true
  await turn($, 'peer', 'a peer message arrived')
  await clock.settle()
  expect(w.compacts).toEqual([`KEEP ${HANDOFF.name}`])
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
})

test('a step still waiting on its probe does nothing once an outside compaction ended the cycle', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.fresh = true
  w.slowProbe = ms => clock.sleep(ms)
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  await $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  // Long enough for any continuation of the ended cycle to run all its probes.
  for (let i = 0; i < 5; i++) await clock.advance(1000)
  await clock.settle()
  expect(w.compacts).toEqual(['the person typed /compact'])
  expect(w.submits.length).toBe(1)
})

test('a request a hook drops, or whose turn is never seen, is moved on', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { dropNext: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  expect(w.statuses.at(-1)).toContain('request not delivered')
  await turn($, 'peer', 'a peer message arrived')
  await clock.settle()
  expect(w.submits.length).toBe(2)
  // The repeat's turn is never seen (its marker did not survive): after the
  // patience the cycle compacts without a handoff.
  for (const id of ['p1', 'p2', 'p3']) await turn($, id, 'unrelated')
  await clock.settle()
  expect(w.compacts).toEqual(['NO HANDOFF'])
  expect(lastSubmit(w)).toBe('NONE FOUND')
})

test('a compaction the mod did not start ends its cycle without a read-back', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  await clock.settle()
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual(['the person typed /compact'])
  expect(w.submits.length).toBe(1)
})

test('a failing probe asks nothing and says why', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { probeFails: true })
  await rest($, clock)
  await measure($, 900_000)
  await clock.settle()
  expect(w.submits).toEqual([])
  expect(w.statuses.at(-1)).toContain('config has no compaction_handoff section')
})

test('a model with a smaller window is asked at its own share', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await $.session.measure({ context: { tokens: 140_000, window: 200_000, percent: 70 }, rateLimits: [], changed: ['context'] })
  await clock.settle()
  expect(w.submits.length).toBe(1)
})

test('a /clear ends the cycle: nothing of it reaches the next conversation', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  const request = lastSubmit(w)
  await $.session.end({ reason: 'clear', sessionId: SID, resume: { id: SID } })
  await clock.settle()
  for (const id of ['n1', 'n2', 'n3', 'n4']) await turn($, id, id === 'n1' ? request : 'new conversation')
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.submits.length).toBe(1)
  // The new conversation starts armed.
  await measure($, 720_000)
  await clock.settle()
  expect(w.submits.length).toBe(2)
})

test('a request turn that ends in an error is asked again, not counted', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await $.turn.start({ text: lastSubmit(w), turnId: 'r1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'r1', reason: 'error' })
  await clock.settle()
  expect(w.submits.length).toBe(1)
  expect(w.statuses.at(-1)).toContain('ended with error')
  await turn($, 'peer', 'a peer message arrived')
  await clock.settle()
  expect(w.submits.length).toBe(2)
  // The errored request did not use up the repeat: one more unanswered
  // request turn still asks again rather than compacting.
  await turn($, 'r2', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.submits.length).toBe(3)
})

test('an outside compaction ends the cycle when it starts, not when it finishes', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.slowProbe = ms => clock.sleep(ms / 2)
  w.compactDelay = ms => clock.sleep(ms)
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  const outside = $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  for (let i = 0; i < 6; i++) await clock.advance(500)
  await outside
  await clock.settle()
  expect(w.compacts).toEqual(['the person typed /compact'])
  expect(w.submits.length).toBe(1)
})

test('an interrupt while the mod waits to compact hands the cycle to the operator', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true, veto: 'blocked by a hook' })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  expect(w.compacts.length).toBe(2)
  w.veto = undefined
  await turn($, 'peer', 'a peer message arrived', 'aborted')
  await clock.settle()
  expect(w.compacts.length).toBe(2)
  // Neither the compaction nor a read-back follows behind them; after a few turns
  // the mod asks again.
  for (const id of ['a', 'b']) await turn($, id, 'the operator typed something')
  await clock.settle()
  expect(w.compacts.length).toBe(2)
  expect(w.submits.length).toBe(1)
  await measure($, 730_000)
  await turn($, 'c', 'the operator typed something')
  await clock.settle()
  expect(w.submits.length).toBe(2)
  expect(lastSubmit(w)).toContain('REQUEST')
})

test('a measurement taken before a /clear does nothing after it', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  w.slowProbe = ms => clock.sleep(ms)
  await measure($, 720_000)
  await clock.settle()
  await $.session.end({ reason: 'clear', sessionId: SID, resume: { id: SID } })
  for (let i = 0; i < 4; i++) await clock.advance(1000)
  await clock.settle()
  expect(w.submits).toEqual([])
})

test('an interrupt while a refused compaction waits to retry cancels that retry', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.rejectCompact = true
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  const tried = w.compacts.length
  expect(tried).toBeGreaterThan(0)
  await turn($, 'peer', 'the operator stopped this turn', 'aborted')
  await clock.settle()
  w.rejectCompact = false
  for (let i = 0; i < 6; i++) await clock.advance(2000)
  await clock.settle()
  expect(w.compacts.length).toBe(tried)
  await turn($, 'next', 'the operator typed something')
  await clock.settle()
  expect(w.compacts.length).toBe(tried)
  expect(w.submits.length).toBe(1)
})

test('request turns that keep ending in an error still end in a compaction, after a bounded number', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  for (let i = 0; i < 8 && w.compacts.length === 0; i++) {
    await $.turn.start({ text: lastSubmit(w), turnId: `r${i}` })
    await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: `r${i}`, reason: 'error' })
    await clock.settle()
    await turn($, `peer${i}`, 'a peer message arrived')
    await clock.settle()
  }
  expect(w.compacts).toEqual(['NO HANDOFF'])
  expect(w.submits.filter(t => t.startsWith('[compaction_handoff request')).length).toBeLessThanOrEqual(4)
})

test('after an interrupted request the mod waits a few turns before asking again', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await turn($, 'r1', lastSubmit(w), 'aborted')
  await clock.settle()
  await measure($, 730_000)
  await clock.settle()
  expect(w.submits.length).toBe(1)
  for (const id of ['a', 'b', 'c']) await turn($, id, 'operator work')
  await clock.settle()
  await measure($, 740_000)
  await clock.settle()
  expect(w.submits.length).toBe(2)
})

test('no cycle starts while someone else is compacting', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 100_000)
  await clock.settle()
  w.compactDelay = ms => clock.sleep(ms)
  const outside = $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  await clock.settle()
  await measure($, 900_000)
  await clock.settle()
  expect(w.submits).toEqual([])
  for (let i = 0; i < 3; i++) await clock.advance(1000)
  await outside
  await clock.settle()
  await measure($, 900_000)
  await clock.settle()
  expect(w.submits).toEqual([])
  expect(w.statuses.at(-1)).toContain('off until')
})

test('an outside compaction that fails leaves the mod armed, not stuck', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { failOutside: true })
  await rest($, clock)
  await measure($, 100_000)
  await clock.settle()
  try {
    await $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  } catch {
    // the engine reports the failure to the operator
  }
  await clock.settle()
  await measure($, 900_000)
  await clock.settle()
  expect(w.submits.length).toBe(1)
})

test('an interrupt holds off a retry that is already probing', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.rejectCompact = true
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  const tried = w.compacts.length
  w.rejectCompact = false
  w.slowProbe = ms => clock.sleep(ms)
  // The 2 s retry fires and starts probing; the operator interrupts meanwhile.
  await clock.advance(2000)
  await clock.settle()
  await turn($, 'peer', 'the operator stopped this turn', 'aborted')
  for (let i = 0; i < 4; i++) await clock.advance(1000)
  await clock.settle()
  expect(w.compacts.length).toBe(tried)
  await turn($, 'next', 'the operator typed something')
  for (let i = 0; i < 4; i++) await clock.advance(1000)
  await clock.settle()
  expect(w.compacts.length).toBe(tried)
  expect(w.submits.length).toBe(1)
})

test('switched off in the config nothing is asked; switched on again it needs no restart', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { switch: false })
  await rest($, clock)
  for (const tokens of [700_000, 800_000]) {
    await measure($, tokens)
    await clock.settle()
  }
  expect(w.submits).toEqual([])
  expect(w.compacts).toEqual([])
  expect(w.statuses.at(-1)).toBe('off (compact_after_handoff: false)')

  w.switch = true
  await measure($, 810_000)
  await clock.settle()
  expect(w.submits.length).toBe(1)
  w.fresh = true
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual([`KEEP ${HANDOFF.name}`])
})

test('switched off while the request turn runs, its end does not compact', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { switch: true })
  await rest($, clock)
  await measure($, 700_000)
  await clock.settle()
  w.fresh = true
  w.switch = false
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  await turn($, 'later', 'go on')
  await clock.settle()
  expect(w.compacts).toEqual([])
  expect(w.submits.length).toBe(1)
})

test('switched off while a refused compaction waits to retry, no retry compacts', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { switch: true, rejectCompact: true })
  await rest($, clock)
  await measure($, 700_000)
  await clock.settle()
  w.fresh = true
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  expect(w.compacts.length).toBe(1)
  w.switch = false
  w.rejectCompact = false
  await clock.advance(20_000)
  await clock.settle()
  expect(w.compacts.length).toBe(1)
  expect(w.statuses.at(-1)).toBe('off (compact_after_handoff: false)')
})

// --- Claude Code's own compaction, inside a turn (INV-2, INV-12, INV-29, INV-31, INV-33) ---

const row = (role: 'user' | 'assistant', text: string, toolText?: string) => ({
  role,
  text,
  toolUses: [],
  ...(toolText === undefined ? {} : { toolResults: [{ tool_use_id: 't1', text: toolText, isError: true }] }),
})
const WORK = [row('user', 'do the long work'), row('assistant', 'step 1'), row('user', '', 'fourteen lines')]

// Claude Code reaches its start and tries to compact, as it does before each request.
const early = ($: Engine, messages: ReturnType<typeof row>[] = WORK) => $.session.compact({ trigger: 'auto', messages })

async function step($: Engine, w: World, answered = true, agentId?: string) {
  w.unanswered = !answered
  const s = $.turn.step({ turnId: 'long', index: 0, model: 'm', messageCount: 3, ...(agentId === undefined ? {} : { agentId }) } as never)
  for await (const _ of s) void _
  await s
}

async function longTurn($: Engine, clock: { settle: () => Promise<void> }, w: World, tokens = 770_000) {
  await $.turn.start({ text: 'do the long work', turnId: 'long' })
  await measure($, tokens)
  await clock.settle()
  w.tokens = tokens
}

const endLong = ($: Engine, reason: 'answer' | 'aborted' = 'answer') =>
  $.turn.complete({ answer: '', durationMs: 1, isAborted: reason === 'aborted', turnId: 'long', reason })

const asksOfTheMod = (w: World) => w.submits.filter(t => t.startsWith('[compaction_handoff request'))

test('passing the threshold inside a turn asks nothing until that turn has ended', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w, 720_000)
  for (const tokens of [730_000, 740_000]) await measure($, tokens)
  await clock.settle()
  expect(w.submits).toEqual([])
  // The config was read once; an answer inside the turn starts no script.
  expect(w.probes.length).toBe(1)
  // The end of a subagent's turn is not the end of this one.
  await $.turn.start({ text: 'a part of it', turnId: 'sub', agentId: 'a1' } as never)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'sub', reason: 'answer', agentId: 'a1' } as never)
  await clock.settle()
  expect(w.submits).toEqual([])
  await endLong($)
  await clock.settle()
  expect(asksOfTheMod(w).length).toBe(1)
})

test('a turn that begins while the mod reads its probe takes the place of the request', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 100_000)
  await clock.settle()
  w.slowProbe = ms => clock.sleep(ms)
  await measure($, 720_000)
  await clock.settle()
  await $.turn.start({ text: 'a peer message arrived', turnId: 'peer' })
  for (let i = 0; i < 3; i++) await clock.advance(1000)
  await clock.settle()
  expect(w.submits).toEqual([])
  w.slowProbe = undefined
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'peer', reason: 'answer' })
  await clock.settle()
  expect(asksOfTheMod(w).length).toBe(1)
})

test('where the next turn has already begun the mod waits for its end', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w, 720_000)
  await endLong($)
  await $.turn.start({ text: 'the next prompt was waiting', turnId: 'next' })
  await clock.settle()
  expect(w.submits).toEqual([])
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'next', reason: 'answer' })
  await clock.settle()
  expect(asksOfTheMod(w).length).toBe(1)
})

test('a turn the operator interrupted begins no cycle; the next one that ends does', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w, 720_000)
  await endLong($, 'aborted')
  await clock.settle()
  await measure($, 721_000)
  await clock.settle()
  expect(w.submits).toEqual([])
  await turn($, 'next', 'the operator typed something')
  await clock.settle()
  expect(asksOfTheMod(w).length).toBe(1)
})

test('before any turn has ended the mod asks for nothing', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await measure($, 900_000)
  await clock.settle()
  expect(w.submits).toEqual([])
})

test('an early compaction waits, the running work is asked once, and it passes when the handoff is there', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w)
  expect((await early($)).skip).toBe('waiting for the handoff')
  await step($, w)
  // A request of a subagent that was refused says nothing of this conversation.
  await step($, w, false, 'a1')
  expect((await early($)).skip).toBe('waiting for the handoff')
  expect(w.notes).toEqual(['NOTE'])
  expect(w.compacts).toEqual([])
  // The mod looked for a handoff written since the threshold or the start was passed.
  const looked = w.probes.at(-1) ?? []
  expect(looked.slice(looked.indexOf('--transcript'))).toEqual(['--transcript', '/transcripts/s.jsonl', '--window', '1000000', '--start', '767000'])
  w.fresh = true
  await step($, w)
  expect((await early($)).skip).toBe(undefined)
  expect(w.compacts.length).toBe(1)
  // The turn goes on; no cycle of the mod was open, so nothing is said after it.
  await endLong($)
  await clock.settle()
  expect(w.submits).toEqual([])
  expect(w.statuses.at(-1)).toBe(undefined)
})

test('the holds of a cycle are bounded, and a compaction without the handoff is said', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w)
  const held: boolean[] = []
  for (let i = 0; i < 5; i++) {
    held.push((await early($)).skip !== undefined)
    await step($, w)
  }
  expect(held).toEqual([true, true, true, true, false])
  expect(w.notes.length).toBe(1)
  await clock.settle()
  expect(w.statuses.at(-1)).toContain('without the handoff')
  await measure($, 90_000)
  await clock.settle()
  expect(w.statuses.at(-1)).toContain('without the handoff')
  await endLong($)
  await turn($, 'next', 'the person goes on')
  await clock.settle()
  expect(w.statuses.at(-1)).toBe(undefined)
  // The next cycle has its own holds and its own request.
  await longTurn($, clock, w)
  expect((await early($)).skip).toBe('waiting for the handoff')
  expect(w.notes.length).toBe(2)
})

test('an interrupt neither ends the holds nor gives new ones', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w)
  for (let i = 0; i < 3; i++) await early($)
  await endLong($, 'aborted')
  await clock.settle()
  await longTurn($, clock, w)
  expect((await early($)).skip).toBe('waiting for the handoff')
  expect((await early($)).skip).toBe(undefined)
  expect(w.notes.length).toBe(1)
})

const passes: [string, (w: World) => void, (($: Engine, w: World) => Promise<void>) | undefined, ReturnType<typeof row>[]][] = [
  ['the request before it got no answer (a rescue)', () => undefined, ($, w) => step($, w, false), WORK],
  ['the next request would pass the ceiling', w => { w.tokens = 981_000 }, undefined, WORK],
  ['what has come in since passes the ceiling', w => { w.tokens = 900_000 }, undefined, [...WORK, row('user', 'x'.repeat(300_000))]],
  ['the start is not reached', w => { w.tokens = 500_000 }, undefined, WORK],
  ['the usage is not known', w => { w.tokens = undefined }, undefined, WORK],
  ['Claude Code reports no start', w => { w.start = undefined }, undefined, WORK],
  ["auto mode's check found the conversation too long", () => undefined, undefined, [row('assistant', 'step'), row('user', '', "The action didn't run because the conversation is too long for auto mode's safety check")]],
  ['the probe cannot be read', w => { w.probeFails = true }, undefined, WORK],
  ['the running work cannot be asked', w => { w.denyNote = 'refused' }, undefined, WORK],
]
for (const [why, make, before, messages] of passes) {
  test(`no hold where ${why}`, async ($, on) => {
    const clock = mock.clock(on)
    const w = world(on)
    await rest($, clock)
    await longTurn($, clock, w)
    make(w)
    if (before) await before($, w)
    expect((await early($, messages)).skip).toBe(undefined)
    expect(w.compacts.length).toBe(1)
    expect(w.notes).toEqual([])
    // Nothing was asked, so nothing is said to be missing.
    expect(w.statuses.filter(s => s?.includes('without the handoff'))).toEqual([])
  })
}

test('a request that failed in an earlier turn does not make the next compaction a rescue', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w)
  await step($, w, false)
  await endLong($)
  await clock.settle()
  await longTurn($, clock, w)
  expect((await early($)).skip).toBe('waiting for the handoff')
})

test('a retry that is reading its probe does not compact while someone else does', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  w.rejectCompact = true
  await turn($, 'r1', lastSubmit(w))
  await clock.settle()
  w.rejectCompact = false
  w.slowProbe = ms => clock.sleep(ms)
  await clock.advance(2000)
  await clock.settle()
  w.compactDelay = ms => clock.sleep(ms)
  const tried = w.compacts.length
  const outside = $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  await clock.settle()
  await clock.advance(1000)
  await clock.settle()
  expect(w.compacts.slice(tried)).toEqual(['the person typed /compact'])
  for (let i = 0; i < 3; i++) await clock.advance(1000)
  await outside
  await clock.settle()
  expect(w.compacts.slice(tried)).toEqual(['the person typed /compact'])
})

test('the operator interrupts while the mod looks for a handoff: no hold, no note', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await longTurn($, clock, w)
  w.slowProbe = ms => clock.sleep(ms)
  const attempt = early($)
  await clock.settle()
  await endLong($, 'aborted')
  for (let i = 0; i < 3; i++) await clock.advance(1000)
  expect((await attempt).skip).toBe(undefined)
  expect(w.notes).toEqual([])
})

test('between turns, for a subagent, for the operator and for a summary made ahead nothing is held', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  w.tokens = 770_000
  expect((await early($)).skip).toBe(undefined)
  await longTurn($, clock, w)
  for (const e of [{ trigger: 'auto', agentId: 'a1' }, { trigger: 'manual' }, { trigger: 'precompute' }]) {
    expect((await $.session.compact({ ...e, messages: WORK } as never)).skip).toBe(undefined)
  }
  expect(w.notes).toEqual([])
})

test("a subagent's compaction leaves the main conversation's cycle as it is", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  await $.session.compact({ trigger: 'auto', agentId: 'a1', messages: WORK } as never)
  await $.session.compact({ trigger: 'precompute', messages: WORK } as never)
  w.fresh = true
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  expect(w.compacts).toEqual([undefined, undefined, `KEEP ${HANDOFF.name}`])
})

test('Claude Code compacts between two turns of a driven cycle: the read-back follows at once', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  expect((await early($)).skip).toBe(undefined)
  await clock.settle()
  expect(w.submits.length).toBe(2)
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
})

test('switched off before the read-back is due, none is said; into a running turn none is sent', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  await longTurn($, clock, w)
  await early($)
  await measure($, 90_000)
  await endLong($)
  await $.turn.start({ text: 'the next prompt was waiting', turnId: 'next' })
  await clock.settle()
  expect(w.submits.length).toBe(1)
  w.switch = false
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 'next', reason: 'answer' })
  await clock.settle()
  expect(w.submits.length).toBe(1)
})

test('in the turn that answers the mod\'s request the compaction waits without a second request', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  const request = lastSubmit(w)
  await $.turn.start({ text: request, turnId: 'long' })
  w.tokens = 770_000
  expect((await early($)).skip).toBe('waiting for the handoff')
  expect(w.notes).toEqual([])
  expect((w.probes.at(-1) ?? []).includes('--since')).toBe(true)
  // Held off, the compaction ended nothing: the cycle goes on where it was.
  w.fresh = true
  await endLong($)
  await clock.settle()
  expect(w.compacts).toEqual([`KEEP ${HANDOFF.name}`])
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
})

test('after Claude Code compacted inside a turn of a driven cycle the read-back follows that turn', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on)
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  // Another prompt was first; the request waits behind it.
  await longTurn($, clock, w)
  w.fresh = true
  expect((await early($)).skip).toBe(undefined)
  await clock.settle()
  expect(w.submits.length).toBe(1)
  await measure($, 90_000)
  await endLong($)
  await clock.settle()
  expect(w.submits.length).toBe(2)
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
  // Said once.
  await turn($, 'later', 'go on')
  await clock.settle()
  expect(w.submits.length).toBe(2)
})

test('no read-back where the operator interrupted the turn, before or after that compaction', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  await longTurn($, clock, w)
  await early($)
  await measure($, 90_000)
  await endLong($, 'aborted')
  await clock.settle()
  await turn($, 'next', 'the operator typed something')
  await clock.settle()
  expect(w.submits.length).toBe(1)

  // Before it: the cycle is the operator's from the interrupt on.
  await measure($, 760_000)
  await turn($, 'work', 'more work')
  await clock.settle()
  expect(asksOfTheMod(w).length).toBe(2)
  await turn($, 'stopped', 'a turn the operator stopped', 'aborted')
  await clock.settle()
  await longTurn($, clock, w)
  await early($)
  await endLong($)
  await clock.settle()
  expect(w.submits.length).toBe(2)
})

test('a new driven cycle at the end of that turn takes the place of the read-back', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { fresh: true })
  await rest($, clock)
  await measure($, 760_000)
  await clock.settle()
  await longTurn($, clock, w)
  await early($)
  await measure($, 90_000)
  await clock.settle()
  await measure($, 750_000)
  await endLong($)
  await clock.settle()
  expect(w.submits.length).toBe(2)
  expect(asksOfTheMod(w).length).toBe(2)
})

test("the config's switch stops the mod's cycle, not the holds", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { switch: false })
  await rest($, clock)
  await longTurn($, clock, w)
  expect((await early($)).skip).toBe('waiting for the handoff')
  expect(w.notes).toEqual(['NOTE'])
  await endLong($)
  await clock.settle()
  expect(w.submits).toEqual([])
})

test('a compaction that failed or was held off by someone else closes no cycle', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, { failOutside: true })
  await rest($, clock)
  await measure($, 720_000)
  await clock.settle()
  try {
    await $.session.compact({ trigger: 'manual', instructions: 'the person typed /compact', messages: [SUMMARY] })
  } catch {
    // reported by the engine
  }
  w.veto = 'blocked by a hook'
  await $.session.compact({ trigger: 'manual', instructions: 'another plugin', messages: [SUMMARY] })
  w.veto = undefined
  w.fresh = true
  await turn($, 'req', lastSubmit(w))
  await clock.settle()
  expect(w.compacts.at(-1)).toBe(`KEEP ${HANDOFF.name}`)
  expect(lastSubmit(w)).toBe(`READ ${HANDOFF.name}`)
})

for (const [name, init, words] of [
  ['automatic compaction is off', { start: undefined, autoOn: false }, 'automatic compaction is off'],
  ['the start lies below the request point', { start: 367_000 }, 'from 367000 tokens, before the request point of 700000'],
  ['the start leaves no room below the window', { start: 985_000 }, 'too late to ask'],
] as [string, Partial<World>, string][]) {
  test(`the status line says when ${name}`, async ($, on) => {
    const clock = mock.clock(on)
    const w = world(on, init)
    await rest($, clock)
    await measure($, 100_000)
    await clock.settle()
    expect(w.statuses.at(-1)).toContain(words)
    // It stands again after other lines, until the figures are in order.
    w.start = 767_000
    w.autoOn = true
    await $.session.end({ reason: 'clear', sessionId: SID, resume: { id: SID } })
    expect(w.statuses.at(-1)).toBe(undefined)
    await measure($, 100_000)
    await clock.settle()
    expect(w.statuses.at(-1)).toBe(undefined)
  })
}
