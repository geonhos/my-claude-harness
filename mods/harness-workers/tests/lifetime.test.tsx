// Lifetime tests of the poll loop (hooks/register.tsx) through the engine's test kit: a mocked clock,
// a `process.run` that answers after a delay, and `session.start` / `session.end` raised by hand.
// Pure-model tests cannot see this class of bug: how many loops are alive after a restart.
// Run through tests/mod.test.sh (it writes ./golden.ts).
import { expect, mock, test } from 'claude-code/testing'

import { golden } from './golden'

if (golden === '') throw new Error('tests/golden.ts is the empty placeholder: run these tests through bash tests/mod.test.sh')

type Opts = { failOnce?: 'fs' | 'env' | 'cwd'; slowStateMs?: number; slowSetMs?: number; env?: Record<string, string>; cwd?: string; dirs?: string[]; delayMs?: number; mode?: 'ok' | 'reject' | 'hang'; stdout?: string; stale?: Record<string, unknown> }
const SLOW = 30_000

// The golden status with its running analyst turned into an exited one: the next poll toasts it.
const exitedGolden = (() => {
  const doc = JSON.parse(golden)
  for (const f of doc.folders) for (const w of f.workers ?? []) if (w.state === 'running') Object.assign(w, { state: 'exited', now: null, exit: { cost_usd: 0.1, duration_s: 10, rc: 0, result: 'success', verdict: null } })
  return JSON.stringify(doc)
})()

// `on` and `$` are the test kit's; a hook here stands for the engine beneath the plugin.
// biome-ignore lint: the kit's types are structural
function rig($: any, on: any, o: Opts = {}) {
  // every state write counts: a live 1 s clock writes the `now` atom each second
  const everys = { writes: 0, keys: [] as string[] }
  const clock = mock.clock(on)
  // a slow store write (slowSetMs): the poll is inside its last `update` while a retire lands
  const stale: Record<string, unknown> = { ...(o.stale ?? {}) }
  const stl = { armed: false }
  on('state.set', async (_: unknown, e: { key: string }, next: (e: unknown) => unknown) => {
    if (o.slowSetMs) await clock.sleep(o.slowSetMs)
    everys.writes++
    everys.keys.push(e.key)
    const r = await next(e)
    if (stl.armed) delete stale[e.key] // a write made after the press ends the stale value
    return r
  })
  const vars: Record<string, string> = { HOME: '/home/u', ...(o.env ?? {}) }
  let failed = false // the one failure of `failOnce`
  const failNow = (what: string) => (o.failOnce === what && !failed ? ((failed = true), (st.faults++, true)) : false)
  if (o.failOnce === 'env') {
    on('env.get', (_: unknown, e: { name: string }) => (failNow('env') ? { deny: 'env down' } : { value: vars[e.name] }))
  } else {
    mock.env(on, vars)
  }
  // a value the host kept from an older version of the mod (a hot reload keeps the atoms)
  // (served on every read of that key, the render's and each update's among them, with the store's real version so
  // an update can still land; the first write made while `armed` replaces it, as a press does)
  if (o.stale) {
    on('state.get', async (_: unknown, e: { key: string }, next: (e: unknown) => Promise<{ value?: { version?: number } }>) => {
      if (!(e.key in stale)) return next(e)
      const real = await next(e)
      return { value: { value: stale[e.key], version: real?.value?.version ?? 0 } }
    })
  }
  // a slow store read: a poll is inside its read/update awaits for that long
  if (o.slowStateMs) {
    on('state.get', async (_: unknown, e: unknown, next: (e: unknown) => unknown) => {
      await clock.sleep(o.slowStateMs!)
      return next(e)
    })
  }
  const dirs = new Set(o.dirs ?? ['/w/repo/.harness/asks', '/w/repo/.git'])
  const st = { argvs: [] as string[][], runs: 0, active: 0, maxActive: 0, cwds: [] as string[], toasts: 0, faults: 0, exited: false, cwd: o.cwd ?? '/w/repo', mode: o.mode ?? 'ok', delayMs: o.delayMs ?? 0 }
  on('session.cwd', () => (failNow('cwd') ? { deny: 'cwd down' } : { value: st.cwd }))
  on('fs.exists', (_: unknown, e: { path: string }) => (failNow('fs') ? { deny: 'fs down' } : { value: dirs.has(e.path) }))
  on('ui.toast', () => (st.toasts++, { value: undefined }))
  on('ui.notify', () => ({ value: { isShown: true } }))
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  on('session.end', () => ({ sessionId: 's' }))
  on('process.run', async (_: unknown, e: { argv?: string[]; init?: { timeoutMs?: number; cwd?: string } }) => {
    st.runs++
    st.argvs.push(e.argv ?? [])
    st.cwds.push(e.init?.cwd ?? '')
    st.active++
    st.maxActive = Math.max(st.maxActive, st.active)
    try {
      if (st.mode === 'reject') return { deny: 'no harness' }
      if (st.mode === 'hang') {
        // a run that never answers is cut at its own timeout, as the engine does
        await clock.sleep(e.init?.timeoutMs ?? 3_600_000)
        return { deny: 'timed out' }
      }
      await clock.sleep(st.delayMs)
      return { value: { exitCode: 0, stdout: o.stdout ?? (st.exited ? exitedGolden : golden), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    } finally {
      st.active--
    }
  })
  const start = () => $.session.start({ cwd: st.cwd, surface: 'terminal', isInteractive: true })
  const end = (reason: string) => $.session.end({ reason, sessionId: 's', resume: { id: 's' } })
  return { clock, st, start, end, everys, stl }
}

const BAND = { plugin: 'harness-workers', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 5, bodyColumns: 80, scroll: { offset: 0, bodyRows: 5 }, view: {} } } as const

test('/clear during the first poll: polling continues, never two runs at once', async ($, on) => {
  const r = rig($, on, { delayMs: 500 })
  await r.start()
  await r.clock.advance(100) // the first poll is in flight
  expect(r.st.runs).toBe(1)
  await r.end('clear')
  await r.clock.advance(60_000)
  expect(r.st.runs).toBeGreaterThanOrEqual(5)
  expect(r.st.maxActive).toBe(1)
})

test('a second session.start during a poll leaves exactly one loop', async ($, on) => {
  const r = rig($, on, { delayMs: 500 })
  await r.start()
  await r.clock.advance(100)
  await r.start()
  await r.clock.advance(60_000)
  expect(r.st.runs).toBeGreaterThanOrEqual(5)
  expect(r.st.maxActive).toBe(1)
  // one loop: about one run per 3 s while a worker runs, not two
  expect(r.st.runs).toBeLessThanOrEqual(25)
})

test('/clear and resume between polls: continues with one loop', async ($, on) => {
  const r = rig($, on)
  await r.start()
  await r.clock.advance(1_000)
  const before = r.st.runs
  await r.end('clear')
  await r.end('resume')
  await r.clock.advance(60_000)
  expect(r.st.runs - before).toBeGreaterThanOrEqual(10)
  expect(r.st.runs - before).toBeLessThanOrEqual(25)
  expect(r.st.maxActive).toBe(1)
})

for (const reason of ['prompt_input_exit', 'logout', 'other']) {
  test(`${reason}: no further runs and no timer left, even from a poll in flight`, async ($, on) => {
    const r = rig($, on, { delayMs: 500 })
    await r.start()
    await r.clock.advance(100) // retire while a poll is in flight: its finally must not start a loop or a clock
    await r.end(reason)
    await r.clock.advance(600)
    const after = r.st.runs
    await r.clock.advance(120_000)
    expect(r.st.runs).toBe(after)
    // (the 1 s clock race is pinned by the store-read tests below: here the retire lands before the
    // poll can see a snapshot, so no clock could have started either way)
  })
}

test('a process.run that rejects: the loop goes on at the slow interval and the band shows the reason', async ($, on) => {
  const r = rig($, on, { mode: 'reject' })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.runs).toBeGreaterThanOrEqual(1) // the bin on PATH, then ~/.local/bin
  const first = r.st.runs
  await r.clock.advance(SLOW * 3)
  expect(r.st.runs).toBeGreaterThanOrEqual(first * 3)
  expect(r.st.runs).toBeLessThanOrEqual(first * 5)
  const ui = await $.ui.mount(BAND)
  expect((await ui.find({ type: 'Text', text: /harness-workers: harness status did not run/ }))?.text).toMatch(/did not run/)
  await ui.unmount()
})

test('a process.run that never answers: it times out, the loop goes on slowly and the band shows it', async ($, on) => {
  const r = rig($, on, { mode: 'hang' })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.runs).toBe(1)
  await r.clock.advance(10_000) // the 10 s timeout
  await r.clock.advance(SLOW * 3 + 10_000)
  expect(r.st.runs).toBeGreaterThanOrEqual(3)
  expect(r.st.runs).toBeLessThanOrEqual(6)
  expect(r.st.maxActive).toBe(1)
  const ui = await $.ui.mount(BAND)
  expect((await ui.find({ type: 'Text', text: /harness-workers: harness status timed out/ }))?.text).toMatch(/timed out/)
  await ui.unmount()
})

test('HARNESS_ROLE=worker: zero runs', async ($, on) => {
  const r = rig($, on, { env: { HARNESS_ROLE: 'worker' } })
  await r.start()
  await r.clock.advance(120_000)
  expect(r.st.runs).toBe(0)
})

test('a cwd outside any checkout: zero runs', async ($, on) => {
  const r = rig($, on, { cwd: '/elsewhere/dir' })
  await r.start()
  await r.clock.advance(120_000)
  expect(r.st.runs).toBe(0)
})

test('a harness subdirectory: runs `harness status` in the root', async ($, on) => {
  const r = rig($, on, { cwd: '/w/repo/src/deep' })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.runs).toBeGreaterThanOrEqual(1)
  expect(r.st.cwds[0]).toBe('/w/repo')
})

// A gate call that fails once must not leave a claimed loop that never polls (review round 3, probe P8).
for (const what of ['fs', 'env', 'cwd'] as const) {
  test(`${what} rejects once in the start gate: dim row, then polling starts by itself, one loop`, async ($, on) => {
    const r = rig($, on, { failOnce: what, delayMs: 500 })
    await r.start()
    await r.clock.advance(100)
    expect(r.st.runs).toBe(0)
    const ui = await $.ui.mount(BAND)
    expect((await ui.find({ type: 'Text', text: /harness-workers: start gate failed/ }))?.text).toMatch(/start gate failed/)
    await ui.unmount()
    await r.clock.advance(SLOW + 1_000) // the retry, with no /clear
    expect(r.st.runs).toBeGreaterThanOrEqual(1)
    await r.clock.advance(60_000)
    expect(r.st.runs).toBeGreaterThanOrEqual(10)
    expect(r.st.runs).toBeLessThanOrEqual(25)
    expect(r.st.maxActive).toBe(1)
  })
}

const GATE_ROW = /harness-workers: start gate failed/
async function hasGateRow($: any): Promise<boolean> {
  const ui = await $.ui.mount(BAND)
  const found = await ui.find({ type: 'Text', text: GATE_ROW })
  await ui.unmount()
  return !!found
}

// The release path after a failed gate: the retry finds no root. The row goes, the claim is released
// (so a later /clear can start a loop), nothing polls. (review round 4, Q6/Q6b; mutants m10, m12)
test('a gate that fails once outside a checkout: row, then gone and released; a later /clear in a checkout polls', async ($, on) => {
  const r = rig($, on, { failOnce: 'fs', cwd: '/elsewhere/dir' })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.faults).toBe(1) // the injected fault fired
  expect(await hasGateRow($)).toBe(true)
  await r.clock.advance(SLOW + 1_000) // the retry finds no root
  expect(await hasGateRow($)).toBe(false)
  await r.clock.advance(120_000)
  expect(r.st.runs).toBe(0)
  r.st.cwd = '/w/repo' // the session moved into a checkout; only a /clear or resume looks again
  await r.end('clear')
  await r.clock.advance(100)
  expect(r.st.runs).toBeGreaterThanOrEqual(1)
  expect(r.st.faults).toBe(1)
})

test('env.get rejects once, then says worker: the row appears, then is gone, zero runs', async ($, on) => {
  const r = rig($, on, { failOnce: 'env', env: { HARNESS_ROLE: 'worker' } })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.faults).toBe(1)
  expect(await hasGateRow($)).toBe(true)
  await r.clock.advance(SLOW + 1_000)
  expect(await hasGateRow($)).toBe(false)
  await r.clock.advance(120_000)
  expect(r.st.runs).toBe(0)
  await r.end('clear') // still a worker: stays silent
  await r.clock.advance(SLOW + 1_000)
  expect(r.st.runs).toBe(0)
  expect(r.st.faults).toBe(1)
})

test('HARNESS_ROLE=worker never reaches the file check: zero runs, no row', async ($, on) => {
  const r = rig($, on, { env: { HARNESS_ROLE: 'worker' } })
  await r.start()
  await r.clock.advance(120_000)
  expect(r.st.runs).toBe(0)
  expect(await hasGateRow($)).toBe(false)
})

// A retire that lands while the poll is inside its read/update awaits: nothing late is shown (review round 3, P5).
// A later poll sees the analyst go running → exited, which toasts; a retire landing while that poll reads
// the store must stop the toast. `retireAt` null is the control: the same flow toasts.
async function exitFlow($: any, on: any, retire: boolean) {
  const r = rig($, on, { slowStateMs: 400 })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.runs).toBe(1) // poll 1 answers golden (analyst running); its slow store writes take a while
  r.st.exited = true
  for (let i = 0; i < 100 && r.st.runs < 2; i++) await r.clock.advance(100)
  await r.clock.advance(100) // poll 2 has its answer (exited) and waits in a store read
  expect(r.st.runs).toBe(2)
  if (retire) await r.end('prompt_input_exit')
  await r.clock.advance(2_000) // a store call already in flight settles
  const writes = r.everys.writes
  await r.clock.advance(30_000)
  return { r, writes }
}

test('control: without a retire the exit poll toasts', async ($, on) => {
  const { r } = await exitFlow($, on, false)
  expect(r.st.toasts).toBeGreaterThanOrEqual(1)
})

test('retire during the store reads of an exit poll: no toast, no write, no further run', async ($, on) => {
  const { r, writes } = await exitFlow($, on, true)
  expect(r.st.toasts).toBe(0)
  expect(r.everys.writes).toBe(writes)
  expect(r.st.runs).toBe(2)
})

// The retire-time clock race (review round 3, P7): the poll sees a running worker, is retired while it
// still reads the store, and must not start the 1 s clock that nothing would cancel.
test('retire during the store reads with a running worker: no 1 s clock starts', async ($, on) => {
  const r = rig($, on, { slowStateMs: 400 })
  await r.start()
  await r.clock.advance(100)
  await r.end('prompt_input_exit')
  await r.clock.advance(1_000) // the in-flight reads finish
  const writes = r.everys.writes
  await r.clock.advance(20_000)
  expect(r.everys.writes).toBe(writes)
})

// Retire, then start again in the same process (an in-process resume): the new loop must not be blocked
// by the retired loop's poll still in flight (review round 3, P3: a module-global in-flight guard).
test('retire during a poll, then session.start: exactly one loop resumes', async ($, on) => {
  const r = rig($, on, { delayMs: 500 })
  await r.start()
  await r.clock.advance(100) // first poll in flight
  await r.end('logout')
  await r.start()
  await r.clock.advance(60_000)
  expect(r.st.runs).toBeGreaterThanOrEqual(5)
  expect(r.st.runs).toBeLessThanOrEqual(25)
  // the retired poll's run cannot be cancelled, so one overlap with the new loop's first run is allowed
  expect(r.st.maxActive).toBeLessThanOrEqual(2)
})

// The last await of a poll is the `now` write; a retire landing there leaves `running` true in the
// finally, whose syncClock must not start the 1 s clock (review round 3, P7; mutant: no dead check there).
test('retire during the last store write with a running worker: no 1 s clock starts', async ($, on) => {
  const r = rig($, on, { slowSetMs: 400 })
  await r.start()
  await r.clock.advance(1_000) // snapshot (400) and the prune (400) written; the `now` write is in flight
  await r.end('prompt_input_exit')
  await r.clock.advance(2_000) // the write settles
  const writes = r.everys.writes
  await r.clock.advance(20_000)
  expect(r.everys.writes).toBe(writes)
})

// Three running workers, each with a full step block (#336: the mod must stay within its own cap).
const threeRunning = JSON.stringify({
  version: 1,
  generated_at: 1795867300,
  folders: [
    {
      path: '/FIXTURE',
      primary: true,
      lane: null,
      branch: 'main',
      workers: ['analyst', 'implementer', 'reviewer'].map((role, i) => ({
        ask_id: `a-${i}`, brief_title: 't', ctx: 1000, elapsed_s: 100 + i, exit: null, idle_s: 1, model: 'sonnet', now: `Run ${role}`, role,
        started_at: 1795867200 + i, state: 'running', step: 2, title_ko: `지시 ${role}`, turns: 3, verify: null,
        steps: [1, 2, 3, 4, 5].map(n => ({ n, text: `Step ${n}`, ko: null })),
      })),
    },
  ],
})
// the drawn rows: the Text nodes that are not a row's blank gutter
// biome-ignore lint: the kit's types are structural
const bandRows = async (ui: any): Promise<{ text: string }[]> => (await ui.findAll({ type: 'Text' })).filter((n: { text: string }) => n.text.trim() !== '')
const WIDE = { ...BAND, props: { ...BAND.props, maxRows: 40, scroll: { offset: 0, bodyRows: 40 } } } as const

const isHead = (n: { text: string }) => /^[●✓✗] /.test(n.text)
const headCount = async (ui: any) => (await bandRows(ui)).filter(isHead).length

test('props.maxRows 40, one worker open at a time: at most 8 rows drawn, all three headers, one toggle each', async ($, on) => {
  const r = rig($, on, { stdout: threeRunning })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  for (const role of ['analyst', 'implementer', 'reviewer']) {
    await ui.press({ key: `/FIXTURE|${role}` })
    const rows = await bandRows(ui)
    expect(rows.filter(isHead).length).toBe(3)
    expect(rows.length).toBeLessThanOrEqual(8)
    expect(rows.filter(n => n.text.includes('지시')).map(n => n.text)).toEqual([`  지시: 지시 ${role}`]) // only the pressed one is open
  }
  expect((await ui.findAll({ type: 'Button' })).length).toBe(3)
  await ui.unmount()
})

test('pressing one worker toggle expands only that worker, and pressing it again closes it', async ($, on) => {
  const r = rig($, on, { stdout: threeRunning })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  const before = (await bandRows(ui)).length
  await ui.press({ key: '/FIXTURE|implementer' })
  const after = await bandRows(ui)
  expect(after.length).toBeGreaterThan(before)
  expect(after.filter(n => n.text.includes('지시')).length).toBe(1)
  expect(after.length).toBeLessThanOrEqual(8)
  await ui.press({ key: '/FIXTURE|implementer' })
  expect((await bandRows(ui)).length).toBe(before)
  await ui.unmount()
})

test('a toggle is forgotten when its worker leaves the list: it returns collapsed', async ($, on) => {
  const opts: Opts = { stdout: threeRunning }
  const r = rig($, on, opts)
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  await ui.press({ key: '/FIXTURE|implementer' })
  expect((await bandRows(ui)).some(n => n.text.includes('지시'))).toBe(true)
  const gone = JSON.parse(threeRunning)
  gone.folders[0].workers = gone.folders[0].workers.filter((x: { role: string }) => x.role !== 'implementer')
  opts.stdout = JSON.stringify(gone)
  await r.clock.advance(4_000) // a poll without the implementer prunes its key
  opts.stdout = threeRunning
  await r.clock.advance(4_000) // it is listed again
  expect(await headCount(ui)).toBe(3)
  expect((await bandRows(ui)).some(n => n.text.includes('지시'))).toBe(false)
  await ui.unmount()
})

// The host keeps an atom's value across a hot reload: the old `expanded` was a boolean (review round 1).
// The stale value is served on every read, so a draw that trusted it raw would break or open the wrong rows.
const STALE: Record<string, unknown>[] = [
  { expanded: true },
  { expanded: false },
  { expandedKeys: true },
  { expandedKeys: ['/FIXTURE|ghost', 7] }, // an array with a non-string element
  { expandedKeys: ['/FIXTURE|analyst', '/FIXTURE|reviewer'] }, // several keys: only the first counts
]
for (const stale of STALE) {
  test(`a stale stored value ${JSON.stringify(stale)}: the band still draws and a pressed worker is expanded`, async ($, on) => {
    const r = rig($, on, { stdout: threeRunning, stale })
    await r.start()
    await r.clock.advance(1_000)
    const ui = await $.ui.mount(WIDE)
    expect(await headCount(ui)).toBe(3)
    const open = (await bandRows(ui)).filter(n => n.text.includes('지시')).length
    expect(open).toBe(Array.isArray(stale.expandedKeys) && stale.expandedKeys[0] === '/FIXTURE|analyst' ? 1 : 0) // at most the first key
    r.stl.armed = true // the press writes the new value, which ends the stale one
    await ui.press({ key: '/FIXTURE|implementer' })
    expect(await headCount(ui)).toBe(3)
    expect((await bandRows(ui)).some(n => n.text.includes('지시: 지시 implementer'))).toBe(true)
    await ui.unmount()
  })
}

// ---------- history (#338) ----------

// a status document with a `recent` array: runs 1, 2 and 3 minutes ago, and one 3 h ago. `n` running workers:
// 0, 1 (two steps, so its open block is 5 rows) or 3 (threeRunning)
const recentDoc = (n: 0 | 1 | 3, ago = [60, 120, 180, 10_800]) => {
  const d = JSON.parse(threeRunning)
  d.folders[0].workers = d.folders[0].workers.slice(0, n)
  if (n === 1) d.folders[0].workers[0].steps = d.folders[0].workers[0].steps.slice(0, 2)
  const steps = [{ n: 1, text: 'Read it', ko: '읽기' }, { n: 2, text: 'Do it', ko: null }]
  d.recent = ago.map((a, i) => ({
    ts: new Date(Date.now() - a * 1000).toISOString().replace(/\.\d+Z$/, 'Z'), agent: ['reviewer', 'implementer', 'analyst', 'old'][i], folder: i === 1 ? '#21' : 'main',
    exit: i === 1 ? 5 : 0, verify: i === 1 ? 'fail' : null, dur_s: 220, steps: i === 0 ? [] : steps, step: i === 0 ? null : 1, summary: 's', title_ko: null,
  }))
  return JSON.stringify(d)
}
const texts = async (ui: any) => (await bandRows(ui)).map(n => n.text.trim())
// the key the poll gives a run: `<ts>|<agent>|<folder>`
function recentKey(stdout: string, agent: string): string {
  const x = JSON.parse(stdout).recent.find((q: { agent: string }) => q.agent === agent)
  return `${x.ts}|${x.agent}|${x.folder}`
}

test('polling asks for --recent 3', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.argvs[0]!.slice(-5)).toEqual(['status', '--json', '--all', '--recent', '3'])
})

test('the history row counts only runs within 2 h; pressing it opens run headers; a run opens its steps', async ($, on) => {
  const stdout = recentDoc(1)
  const r = rig($, on, { stdout })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  expect((await texts(ui)).filter(t => t.startsWith('최근'))).toEqual(['최근 3건']) // the 3 h old run is not counted
  expect((await texts(ui)).some(t => t.includes('exit'))).toBe(false) // closed: no run headers
  await ui.press({ key: 'history' })
  const open = await texts(ui)
  expect(open.filter(t => t.includes('exit'))).toEqual(['✓ reviewer main 3m40s · exit 0', '✗ implementer #21 3m40s · exit 5 · verify fail', '✓ analyst main 3m40s · exit 0'])
  expect(open.some(t => t.startsWith('● analyst'))).toBe(true) // the running worker's header is still there
  expect(open.some(t => /^[✓·] \d/.test(t))).toBe(false)
  await ui.press({ key: recentKey(stdout, 'implementer') })
  const steps = await texts(ui)
  expect(steps).toContain('✓ 1 읽기')
  expect(steps).toContain('· 2 Do it')
  await ui.press({ key: recentKey(stdout, 'implementer') })
  expect((await texts(ui)).some(t => /^[✓·] \d/.test(t))).toBe(false)
  await ui.press({ key: recentKey(stdout, 'reviewer') }) // empty steps: no list
  expect((await texts(ui)).some(t => /^[✓·] \d/.test(t))).toBe(false)
  await ui.unmount()
})

test('opening a worker closes the history; opening the history closes a worker; a run closes a worker too', async ($, on) => {
  const stdout = recentDoc(1)
  const r = rig($, on, { stdout })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  await ui.press({ key: 'history' })
  expect((await texts(ui)).some(t => t.includes('exit 5'))).toBe(true)
  await ui.press({ key: '/FIXTURE|analyst' })
  let now = await texts(ui)
  expect(now.some(t => t.includes('exit 5'))).toBe(false)
  expect(now.some(t => t.startsWith('지시: 지시 analyst'))).toBe(true)
  await ui.press({ key: 'history' })
  now = await texts(ui)
  expect(now.some(t => t.includes('exit 5'))).toBe(true)
  expect(now.some(t => t.startsWith('지시:'))).toBe(false)
  await ui.unmount()
})

for (const bad of ['"x"', '{"a":1}', '[1,"x",null]', 'null']) {
  test(`malformed recent ${bad}: no history row and no error row`, async ($, on) => {
    const d = JSON.parse(threeRunning)
    d.recent = JSON.parse(bad)
    const r = rig($, on, { stdout: JSON.stringify(d) })
    await r.start()
    await r.clock.advance(1_000)
    const ui = await $.ui.mount(WIDE)
    expect((await texts(ui)).some(x => x.startsWith('최근') || x.includes('harness-workers:'))).toBe(false)
    expect(await headCount(ui)).toBe(3)
    await ui.unmount()
  })
}

test('no worker running, a run within 2 h: the band is the history row alone', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(0) })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  expect(await texts(ui)).toEqual(['최근 3건'])
  await ui.unmount()
})

test('no worker running, the only run is 3 h old: no band', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(0, [10_800]) })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  expect(await texts(ui)).toEqual([])
  await ui.unmount()
})

// #338: the 60 s linger is gone. A worker that finished is not listed at the next poll; the toast fires once.
test('a finished worker leaves the band at the next poll and its exit toasts exactly once', async ($, on) => {
  const r = rig($, on)
  await r.start()
  await r.clock.advance(1_000) // golden: the analyst is running
  const ui = await $.ui.mount(WIDE)
  expect((await texts(ui)).some(t => t.startsWith('● analyst'))).toBe(true)
  r.st.exited = true
  await r.clock.advance(35_000) // the exit poll, then several slow ones
  expect((await texts(ui)).some(x => /analyst/.test(x))).toBe(false)
  expect(r.st.toasts).toBe(1)
  await r.clock.advance(120_000)
  expect(r.st.toasts).toBe(1)
  await ui.unmount()
})

// #350: the poll prunes the stored keys through the same guard. Nothing is running, so no 1 s clock: the only
// `now` write is the poll's own, after the prune. A prune that trusted the raw value throws and skips it.
for (const bad of [true, ['/FIXTURE|ghost', 7], 'x']) {
  test(`the poll prunes a stored ${JSON.stringify(bad)} without aborting its last write`, async ($, on) => {
    const r = rig($, on, { stdout: recentDoc(0), stale: { expandedKeys: bad } })
    await r.start()
    await r.clock.advance(1_000)
    expect(r.everys.keys.filter(k => k === 'now').length).toBeGreaterThan(0)
  })
}

// the rows as drawn: [indent Text?, Button, Text]. The indent is its own Text, so compare it untrimmed.
async function rowsOf(ui: any): Promise<{ key: string; indent: string; label: string }[]> {
  const boxes = (await ui.findAll({ type: 'Box' })).filter((b: { props?: { key?: string } }) => /^row\d+$/.test(b.props?.key ?? ''))
  type Kid = { type: string; props?: { key?: string; label?: string }; children?: string[] }
  return boxes.filter((b: { children: Kid[] }) => b.children.some(c => c.type === 'Button')).map((b: { children: Kid[] }) => {
    const btn = b.children.find(c => c.type === 'Button')!
    return { key: btn.props!.key!, indent: b.children[0]!.type === 'Text' ? (b.children[0]!.children ?? []).join('') : '', label: btn.props!.label! }
  })
}

test('a history row and a run inside it are drawn with ▾ when open and ▸ when closed; runs are indented', async ($, on) => {
  const stdout = recentDoc(1)
  const r = rig($, on, { stdout })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  const run = recentKey(stdout, 'implementer')
  let rows = await rowsOf(ui)
  expect(rows.map(x => x.label)).toEqual(['▸ ', '▸ ']) // the worker and the closed history row
  await ui.press({ key: 'history' })
  rows = await rowsOf(ui)
  expect(rows.find(x => x.key === 'history')!.label).toBe('▾ ')
  expect(rows.find(x => x.key === '/FIXTURE|analyst')!.label).toBe('▸ ')
  const runs = rows.filter(x => x.key !== 'history' && x.key !== '/FIXTURE|analyst')
  expect(runs.length).toBe(3)
  for (const x of runs) expect(x.label).toBe('▸ ')
  for (const x of runs) expect(x.indent).toBe('  ') // children of the history row
  expect(rows.filter(x => !runs.includes(x)).map(x => x.indent)).toEqual(['', '']) // the worker and history rows are not
  await ui.press({ key: run })
  rows = await rowsOf(ui)
  expect(rows.find(x => x.key === run)!.label).toBe('▾ ')
  expect(rows.filter(x => x.key !== run && x.key !== 'history').every(x => x.label === '▸ ')).toBe(true)
  await ui.unmount()
})

// review round 1: the poll prunes with the history, so an open history row and its open run survive a poll.
test('an open history row and run survive the next polls', async ($, on) => {
  const stdout = recentDoc(1)
  const r = rig($, on, { stdout })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  await ui.press({ key: 'history' })
  await ui.press({ key: recentKey(stdout, 'implementer') })
  const before = await texts(ui)
  expect(before).toContain('✓ 1 읽기')
  const polls = r.st.runs
  await r.clock.advance(10_000) // a worker runs: fast polls, 3 s apart
  expect(r.st.runs).toBeGreaterThan(polls)
  const after = await texts(ui)
  expect(after.filter(t => t.includes('exit'))).toEqual(before.filter(t => t.includes('exit')))
  expect(after).toContain('✓ 1 읽기')
  expect(after).toContain('· 2 Do it')
  await ui.unmount()
})
