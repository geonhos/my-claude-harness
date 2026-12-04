// Lifetime tests of the poll loop (hooks/register.tsx) through the engine's test kit: a mocked clock,
// a `process.run` that answers after a delay, and `session.start` / `session.end` raised by hand.
// Pure-model tests cannot see this class of bug: how many loops are alive after a restart.
// Run through tests/mod.test.sh (it writes ./golden.ts).
import { expect, mock, test as kitTest } from 'claude-code/testing'

import { golden } from './golden'

if (golden === '') throw new Error('tests/golden.ts is the empty placeholder: run these tests through bash tests/mod.test.sh')

// The kit's 5 s per-test limit is real time, and every event the mod dispatches costs real time (#395).
// Measured: the whole mod run took 2.3 s alone on a dev machine and 80 s on a loaded 3-core CI runner
// (35x); the slowest test here takes 0.23 s alone, so about 8 s there. 30 s is about 4x that. A poll loop
// that stops or doubles still fails on its assertions under the mock clock, not on this limit.
// Cost: a promise that never settles takes 30 s per test, not 5 s. If all 40 hang (20 min, the CI job limit),
// `install.sh --test` kills the suite at its 300 s default first, so the output names no hanging test.
// biome-ignore lint: the kit's types are structural
const test = (name: string, body: ($: any, on: any) => unknown) => kitTest(name, { timeoutMs: 30_000 }, body)

type Opts = { failOnce?: 'fs' | 'env' | 'cwd'; slowStateMs?: number; slowSetMs?: number; slowEnvMs?: number; env?: Record<string, string>; cwd?: string; dirs?: string[]; delayMs?: number; mode?: 'ok' | 'reject' | 'hang'; stdout?: string; stale?: Record<string, unknown> }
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
    on('env.get', async (_: unknown, e: { name: string }) => {
      if (o.slowEnvMs) await clock.sleep(o.slowEnvMs) // a slow env read: a retire lands while the gate awaits it
      st.envGets++
      return failNow('env') ? { deny: 'env down' } : { value: vars[e.name] }
    })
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
  const st = { argvs: [] as string[][], runs: 0, active: 0, maxActive: 0, cwds: [] as string[], toasts: 0, faults: 0, envGets: 0, exited: false, commands: [] as string[], panes: [] as string[], cwd: o.cwd ?? '/w/repo', mode: o.mode ?? 'ok', delayMs: o.delayMs ?? 0 }
  on('session.cwd', () => (failNow('cwd') ? { deny: 'cwd down' } : { value: st.cwd }))
  on('fs.exists', (_: unknown, e: { path: string }) => (failNow('fs') ? { deny: 'fs down' } : { value: dirs.has(e.path) }))
  on('ui.toast', () => (st.toasts++, { value: undefined }))
  // the pane and its command: the engine's record of open panes is answered by `ui.panes`
  on('command.register', (_: unknown, e: { name: string }) => (st.commands.push(e.name), { value: { command: e.name } }))
  on('ui.open', (_: unknown, e: { id: string }) => (st.panes.includes(e.id) || st.panes.push(e.id), { value: { isPlaced: true } }))
  on('ui.close', (_: unknown, e: { id: string }) => ((st.panes = st.panes.filter(x => x !== e.id)), { value: undefined }))
  on('ui.panes', () => ({ value: st.panes.map(id => ({ id, title: id, isPlaced: true })) }))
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

// Virtual time the two loop-count tests advance: 18 s holds 5+ polls at the 3 s cadence and keeps the
// two-loops bound (about double) well apart. The real-time cost grows with the events in it, not the time.
const LOOP_MS = 18_000

test('/clear during the first poll: polling continues, never two runs at once', async ($, on) => {
  const r = rig($, on, { delayMs: 500 })
  await r.start()
  await r.clock.advance(100) // the first poll is in flight
  expect(r.st.runs).toBe(1)
  await r.end('clear')
  await r.clock.advance(LOOP_MS)
  expect(r.st.runs).toBeGreaterThanOrEqual(5)
  expect(r.st.maxActive).toBe(1)
})

test('a second session.start during a poll leaves exactly one loop', async ($, on) => {
  const r = rig($, on, { delayMs: 500 })
  await r.start()
  await r.clock.advance(100)
  await r.start()
  await r.clock.advance(LOOP_MS)
  expect(r.st.runs).toBeGreaterThanOrEqual(5)
  expect(r.st.maxActive).toBe(1)
  // one loop: about one run per 3 s while a worker runs (6-7 here), not two (about 13)
  expect(r.st.runs).toBeLessThanOrEqual(9)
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

// Retire while the start gate is failing (#328; mutants: the `me.dead` check of `schedule`, and the one in the gate's catch).
test('retire while the failing start gate writes its row: the gate is not retried', async ($, on) => {
  const r = rig($, on, { failOnce: 'env', slowSetMs: 500 })
  await r.start()
  await r.clock.advance(100) // the gate failed once; its row is being written
  expect(r.st.faults).toBe(1)
  await r.end('logout')
  const gets = r.st.envGets
  await r.clock.advance(SLOW + 120_000) // a leftover retry timer would read the env again (the retired gate stops there, so no run)
  expect(r.st.envGets).toBe(gets)
  expect(r.st.runs).toBe(0)
})

test('retire while the start gate awaits a read that then fails: no row is written', async ($, on) => {
  const r = rig($, on, { failOnce: 'env', slowEnvMs: 500 })
  await r.start()
  await r.clock.advance(100) // the gate is inside env.get
  await r.end('logout')
  await r.clock.advance(1_000) // the read fails after the retire
  expect(r.st.faults).toBe(1)
  expect(await hasGateRow($)).toBe(false)
  await r.clock.advance(SLOW + 120_000)
  expect(r.st.runs).toBe(0)
})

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

// Three running workers, each with a full step block.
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
const WIDE = { ...BAND, props: { ...BAND.props, maxRows: 40, scroll: { offset: 0, bodyRows: 40 } } } as const
const PANE = { plugin: 'harness-workers', surface: 'terminal', component: 'Pane', requestId: 'harness-workers', props: { title: 'Harness workers', isFocused: true, bodyColumns: 80, placement: 'dock', scroll: { offset: 0, bodyRows: 30 }, view: {} } } as const
const cmd = { command: 'workers', args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 80 } } as never

// the drawn Text nodes that are not blank
// biome-ignore lint: the kit's types are structural
const texts = async (ui: any): Promise<string[]> => (await ui.findAll({ type: 'Text' })).map((n: { text: string }) => n.text.trim()).filter((t: string) => t !== '')
// the band is one outer Text holding a Text per part: the first node is the whole line
const bandLine = async (ui: any): Promise<string> => ((await ui.find({ type: 'Text' }))?.text ?? '').trim()

// a status document with a `recent` array: runs 1, 2 and 3 minutes ago, and one 3 h ago. `n` running workers (0 to 3)
const recentDoc = (n: 0 | 1 | 3, ago = [60, 120, 180, 10_800]) => {
  const d = JSON.parse(threeRunning)
  d.folders[0].workers = d.folders[0].workers.slice(0, n)
  const steps = [{ n: 1, text: 'Read it', ko: '읽기' }, { n: 2, text: 'Do it', ko: null }]
  d.recent = ago.map((a, i) => ({
    ts: new Date(Date.now() - a * 1000).toISOString().replace(/\.\d+Z$/, 'Z'), agent: ['reviewer', 'implementer', 'analyst', 'old'][i], folder: i === 1 ? '#21' : 'main',
    exit: i === 1 ? 5 : 0, verify: i === 1 ? 'fail' : null, dur_s: 220, steps: i === 0 ? [] : steps, step: i === 0 ? null : 1, summary: 's', title_ko: i === 1 ? '구현 검토' : null,
  }))
  return JSON.stringify(d)
}

test('polling asks for --recent 3', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(100)
  expect(r.st.argvs[0]!.slice(-5)).toEqual(['status', '--json', '--all', '--recent', '3'])
})

test('the band is one line and holds no Button, at maxRows 5 and 40', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(1_000)
  for (const props of [BAND, WIDE]) {
    const ui = await $.ui.mount(props)
    expect(await bandLine(ui)).toBe('● 3 running · anl 2/5 · impl 2/5 · rev 2/5 · /workers')
    expect((await ui.findAll({ type: 'Button' })).length).toBe(0)
    await ui.unmount()
  }
})

test('the band narrows with the columns and never wraps', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(1_000)
  for (const cols of [80, 60, 40, 30]) {
    const ui = await $.ui.mount({ ...BAND, props: { ...BAND.props, bodyColumns: cols } })
    const line = await bandLine(ui)
    expect(line.length).toBeLessThanOrEqual(cols) // cells are checked exactly in model.test.ts
    expect(line.startsWith('● 3 running')).toBe(true)
    expect(line.includes('최근')).toBe(false)
    await ui.unmount()
  }
})

test('no worker running, a run within 2 h: no band', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(0) })
  await r.start()
  await r.clock.advance(1_000)
  const ui = await $.ui.mount(WIDE)
  expect(await texts(ui)).toEqual([])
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

// the finished worker leaves the band at the next poll; the toast fires once
test('a finished worker leaves the band at the next poll and its exit toasts exactly once', async ($, on) => {
  const r = rig($, on)
  await r.start()
  await r.clock.advance(1_000) // golden: the analyst is running
  const ui = await $.ui.mount(WIDE)
  expect((await bandLine(ui)).startsWith('● 1 running · anl')).toBe(true)
  r.st.exited = true
  await r.clock.advance(35_000) // the exit poll, then several slow ones
  expect(await bandLine(ui)).not.toMatch(/running/)
  expect(r.st.toasts).toBe(1)
  await r.clock.advance(120_000)
  expect(r.st.toasts).toBe(1)
  await ui.unmount()
})

// ---------- the /workers pane ----------

test('session.start registers `workers`; the command opens the pane, again it closes it, and says nothing', async ($, on) => {
  const r = rig($, on, { stdout: threeRunning })
  await r.start()
  expect(r.st.commands).toEqual(['workers'])
  const a = await $.command.run(cmd)
  expect(a.text).toBeUndefined()
  expect(r.st.panes).toEqual(['harness-workers'])
  await $.command.run(cmd)
  expect(r.st.panes).toEqual([])
  await $.command.run(cmd)
  expect(r.st.panes).toEqual(['harness-workers']) // closed by another way (the engine's list), the command opens it again
})

test('pane list: one hotkey button per running worker and recent run; the first digit opens the detail', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(1_000)
  await $.command.run(cmd)
  const ui = await $.ui.mount(PANE)
  const buttons = await ui.findAll({ type: 'Button' })
  const labels = buttons.map((b: { props: { label?: string; hotkey?: string; plain?: boolean } }) => `${b.props.hotkey ?? ''}|${b.props.label ?? ''}`)
  expect(labels.slice(0, 6).map((l: string) => l.split('|')[0])).toEqual(['1', '2', '3', '4', '5', '6'])
  expect(labels[0]).toMatch(/^1\|● analyst main/)
  expect(labels[3]).toMatch(/^4\|✓ reviewer main/)
  expect(labels[4]).toMatch(/^5\|✗ implementer #21 .* exit 5 · verify fail/)
  expect(buttons.slice(0, 6).every((b: { props: { plain?: boolean } }) => b.props.plain === true)).toBe(true)
  await ui.unmount()
})

test('pane: a digit opens the detail, `b` goes back, `q` closes the pane', async ($, on) => {
  const r = rig($, on, { stdout: recentDoc(3) })
  await r.start()
  await r.clock.advance(1_000)
  await $.command.run(cmd)
  const ui = await $.ui.mount(PANE)
  await ui.press({ key: 'item-/FIXTURE|analyst' })
  let t = await texts(ui)
  expect(t.some(x => x.startsWith('● analyst main'))).toBe(true)
  expect(t).toContain('지시: 지시 analyst')
  expect(t.filter(x => /^[✓▸·] \d Step/.test(x)).map(x => x[0]).join('')).toBe('✓▸···')
  expect(t).toContain('→ Run analyst')
  await ui.press({ key: 'back' })
  t = await texts(ui)
  expect(t.some(x => x.includes('3 running · 3 recent'))).toBe(true)
  const runKey = ((await ui.findAll({ type: 'Button' })) as { key?: string }[]).map(b => b.key).find(k => k?.includes('|implementer|#21'))
  await ui.press({ key: runKey ?? 'missing' }) // a finished run
  t = await texts(ui)
  expect(t).toContain('지시: 구현 검토')
  expect(t).toContain('failed · exit 5 · verify fail')
  await ui.press({ key: 'close' })
  expect(r.st.panes).toEqual([])
  await ui.unmount()
})

test('pane: a detail whose run is gone falls back to the list at the next poll', async ($, on) => {
  const opts: Opts = { stdout: threeRunning }
  const r = rig($, on, opts)
  await r.start()
  await r.clock.advance(1_000)
  await $.command.run(cmd)
  const ui = await $.ui.mount(PANE)
  await ui.press({ key: 'item-/FIXTURE|implementer' })
  expect((await texts(ui)).some(x => x.startsWith('● implementer'))).toBe(true)
  const gone = JSON.parse(threeRunning)
  gone.folders[0].workers = gone.folders[0].workers.filter((x: { role: string }) => x.role !== 'implementer')
  opts.stdout = JSON.stringify(gone)
  await r.clock.advance(4_000)
  const t = await texts(ui)
  expect(t.some(x => x.includes('2 running'))).toBe(true) // the list again
  expect((await ui.findAll({ type: 'Button', key: 'back' })).length).toBe(0)
  // the stale key must be gone, not only hidden: the same role running again in the same folder stays on the list
  opts.stdout = threeRunning
  await r.clock.advance(4_000)
  const t2 = await texts(ui)
  expect(t2.some(x => x.includes('3 running'))).toBe(true)
  expect(t2.some(x => x.startsWith('● implementer'))).toBe(false) // a detail header
  expect((await ui.findAll({ type: 'Button', key: 'back' })).length).toBe(0)
  await ui.unmount()
})

test('opening the command resets a detail left open before', async ($, on) => {
  const r = rig($, on, { stdout: threeRunning })
  await r.start()
  await r.clock.advance(1_000)
  await $.command.run(cmd)
  const ui = await $.ui.mount(PANE)
  await ui.press({ key: 'item-/FIXTURE|analyst' })
  await $.command.run(cmd) // closes
  await $.command.run(cmd) // opens: the list
  expect((await texts(ui)).some(x => x.includes('3 running'))).toBe(true)
  await ui.unmount()
})

// The host keeps an atom's value across a hot reload; a stale `selected` of another shape must not break either draw.
for (const stale of [{ selected: true }, { selected: 7 }, { selected: ['/FIXTURE|analyst'] }, { selected: '/FIXTURE|ghost' }]) {
  test(`a stale stored value ${JSON.stringify(stale)}: the band and the pane list still draw`, async ($, on) => {
    const r = rig($, on, { stdout: threeRunning, stale })
    await r.start()
    await r.clock.advance(1_000)
    const band = await $.ui.mount(WIDE)
    expect((await bandLine(band)).startsWith('● 3 running')).toBe(true)
    await band.unmount()
    const ui = await $.ui.mount(PANE)
    expect((await texts(ui)).some(x => x.includes('3 running · 0 recent'))).toBe(true)
    expect((await ui.findAll({ type: 'Button' })).length).toBeGreaterThanOrEqual(4)
    await ui.unmount()
  })
}

test('pane: no data yet shows a reason and a Close button', async ($, on) => {
  const ui = await $.ui.mount(PANE)
  expect((await texts(ui)).join(' ')).toMatch(/No harness data/)
  expect((await ui.findAll({ type: 'Button' })).length).toBe(1)
  await ui.unmount()
})
