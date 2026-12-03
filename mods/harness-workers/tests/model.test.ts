import { expect, test } from 'claude-code/testing'

import type { Run, Snapshot, Worker } from '../types'
import {
  anyRunning,
  clean,
  diffSnapshots,
  failureLine,
  failureSnapshot,
  findHarnessRoot,
  asSelected,
  paneDetail,
  paneList,
  pruneSelected,
  summaryLine,
  parseStatus,
  selectHistory,
  selectWorkers,
  sessionEndAction,
  snapshotOf,
  truncate,
  width,
  wrapCells,
} from '../hooks/model'

const NOW = 10_000

function w(over: Partial<Worker> = {}): Worker {
  return {
    key: '/p|implementer',
    role: 'implementer',
    state: 'running',
    folder: '#305',
    askId: 'a1',
    startedAt: NOW - 252,
    elapsedS: 252,
    turns: 23,
    ctx: 61000,
    now: null,
    titleKo: null,
    steps: [],
    step: null,
    verify: null,
    rc: null,
    verdict: null,
    durationS: null,
    ...over,
  }
}
const STEPS = ['Read AGENTS.md', 'Add failing tests', 'Implement', 'Run the full tests'].map((text, i) => ({ n: i + 1, text, ko: null }))
const snap = (...workers: Worker[]): Snapshot => ({ ok: true, workers, recent: [], generatedAt: NOW })
const okSnap = (...workers: Worker[]) => snap(...workers) as Extract<Snapshot, { ok: true }>

function doc(workers: unknown[], extra: Record<string, unknown> = {}): string {
  return JSON.stringify({ version: 1, generated_at: NOW, folders: [{ path: '/p', primary: true, lane: null, branch: 'main', workers }], ...extra })
}

test('parse: lane, main and other folder labels', () => {
  const one = { role: 'analyst', state: 'running' }
  const s = parseStatus(
    JSON.stringify({
      version: 1,
      folders: [
        { path: '/r', primary: true, lane: null, branch: 'main', workers: [one] },
        { path: '/r-305', primary: false, lane: 305, branch: 'feat/x', workers: [one] },
        { path: '/r-other', primary: false, lane: null, branch: 'topic', workers: [one] },
        { path: '/r-nobranch', primary: false, lane: null, branch: null, workers: [one] },
      ],
    }),
  )
  expect(s.ok && s.workers.map(x => x.folder)).toEqual(['main', '#305', 'topic', 'r-nobranch'])
})

test('parse: unsupported version, bad json, failures keep a reason', () => {
  expect(parseStatus(doc([], { version: 2 }))).toEqual({ ok: false, reason: 'status format v2 is not supported' })
  expect(parseStatus('not json')).toEqual({ ok: false, reason: 'harness status printed unparsable output' })
  expect(parseStatus('[]').ok).toBe(false)
  expect(parseStatus('{"version":1}').ok).toBe(false)
})

test('parse: unknown fields ignored, missing optional fields are null', () => {
  const s = parseStatus(doc([{ role: 'analyst', state: 'running', future_field: { a: 1 } }]))
  expect(s.ok && s.workers[0]).toMatchObject({ role: 'analyst', now: null, step: null, steps: [], turns: null, rc: null, verify: null })
  // a worker with an unknown state or no role is skipped, not a crash
  const t = parseStatus(doc([{ role: 'x', state: 'paused' }, { state: 'running' }, 5]))
  expect(t.ok && t.workers).toEqual([])
})

test('parse: a step number the list lacks is treated as unknown', () => {
  const s = parseStatus(doc([{ role: 'a', state: 'running', step: 9, steps: [{ n: 1, text: 'x' }] }]))
  expect(s.ok && s.workers[0]?.step).toBeNull()
})

test('select: only running workers, oldest first; a finished or dead one is not listed (no linger)', () => {
  const run1 = w({ key: 'r1', role: 'analyst', startedAt: NOW - 10 })
  const run2 = w({ key: 'r2', role: 'reviewer', startedAt: NOW - 100 })
  const fresh = w({ key: 'f1', state: 'exited', rc: 0, startedAt: NOW - 130, durationS: 100 }) // finished 30 s ago
  const dead = w({ key: 'd', state: 'dead' })
  const rows = selectWorkers(okSnap(fresh, run1, dead, run2))
  expect(rows.map(r => r.key)).toEqual(['r2', 'r1'])
  expect(selectWorkers(okSnap(fresh, dead))).toEqual([])
})

test('parseStatus reads title_ko and steps[].ko; absent or empty is null', () => {
  const s = parseStatus(doc([
    { role: 'a', state: 'running', title_ko: '지시 문장', steps: [{ n: 1, text: 'x', ko: '하나' }, { n: 2, text: 'y', ko: null }, { n: 3, text: 'z' }, { n: 4, text: 'q', ko: '  ' }] },
    { role: 'b', state: 'running', title_ko: null, steps: [] },
    { role: 'c', state: 'running' },
  ]))
  expect(s.ok).toBe(true)
  if (!s.ok) return
  expect(s.workers[0]?.titleKo).toBe('지시 문장')
  expect(s.workers[0]?.steps.map(x => x.ko)).toEqual(['하나', null, null, null])
  expect(s.workers[1]?.titleKo).toBeNull()
  expect(s.workers[2]?.titleKo).toBeNull()
})

test('truncation counts wide Korean characters as two cells', () => {
  expect(width('가나다')).toBe(6)
  expect(truncate('가나다라마', 6)).toBe('가나…')
  expect(truncate('가나다라마', 10)).toBe('가나다라마')
  expect(truncate('abcdef', 4)).toBe('abc…')
  const fail = failureLine('매우 긴 사유 '.repeat(20), 30)
  expect(width(fail.text)).toBeLessThanOrEqual(30)
})

test('failure line text', () => {
  expect(failureLine('harness status failed (rc 1)', 80)).toEqual({ text: 'harness-workers: harness status failed (rc 1)', dim: true })
})

test('notifications: running to exited rc 0 is a toast only', () => {
  const prev = snap(w({ askId: 'a1' }))
  const next = snap(w({ askId: 'a1', state: 'exited', rc: 0, verify: 'pass', durationS: 422, startedAt: NOW - 422 }))
  const { events } = diffSnapshots(prev, next, NOW)
  expect(events).toEqual([{ key: '/p|implementer', text: 'harness: implementer #305 exit 0 · verify pass · 7m02s', notify: false }])
})

test('notifications: rc 5, dead and verify fail also notify', () => {
  const prev = snap(w(), w({ key: '/p|analyst', role: 'analyst' }), w({ key: '/p|reviewer', role: 'reviewer' }))
  const next = snap(
    w({ state: 'exited', rc: 5, durationS: 10 }),
    w({ key: '/p|analyst', role: 'analyst', state: 'dead' }),
    w({ key: '/p|reviewer', role: 'reviewer', state: 'exited', rc: 0, verify: 'fail', verdict: 'FAIL', durationS: 5 }),
  )
  const { events } = diffSnapshots(prev, next, NOW)
  expect(events.map(e => e.notify)).toEqual([true, true, true])
  expect(events[0]?.text).toBe('harness: implementer #305 exit 5 · 10s')
  expect(events[1]?.text.startsWith('harness: analyst #305 dead')).toBe(true)
  expect(events[2]?.text).toBe('harness: reviewer #305 exit 0 · verify fail · FAIL · 5s')
})

test('notifications: a vanished worker, a replaced ask, the next poll and a first snapshot give none', () => {
  const run = snap(w({ askId: 'a1' }))
  expect(diffSnapshots(run, snap(), NOW).events).toEqual([])
  expect(diffSnapshots(run, snap(w({ askId: 'a2' })), NOW).events).toEqual([])
  const exited = snap(w({ askId: 'a1', state: 'exited', rc: 0, durationS: 5 }))
  expect(diffSnapshots(exited, exited, NOW + 3).events).toEqual([]) // no duplicate on the next poll
  expect(diffSnapshots(null, exited, NOW).events).toEqual([])
  expect(diffSnapshots(run, { ok: false, reason: 'x' }, NOW).events).toEqual([])
  expect(diffSnapshots({ ok: false, reason: 'x' }, exited, NOW).events).toEqual([])
})

test('anyRunning', () => {
  expect(anyRunning(null)).toBe(false)
  expect(anyRunning({ ok: false, reason: 'x' })).toBe(false)
  expect(anyRunning(snap(w({ state: 'exited' })))).toBe(false)
  expect(anyRunning(snap(w()))).toBe(true)
})

test('clean strips whole escape sequences and control characters', () => {
  expect(clean('a\x1b[31mred\x1b[0m')).toBe('ared')
  expect(clean('x\x1b]0;title\x07y')).toBe('xy')
  expect(clean('x\x1b]8;;http://a\x1b\\link\x1b]8;;\x1b\\')).toBe('xlink')
  expect(clean('a\nb\tc')).toBe('a b c')
})

test('session.end: only the reasons that end the process retire the loop', () => {
  for (const r of ['prompt_input_exit', 'logout', 'other']) expect(sessionEndAction(r)).toBe('retire')
  for (const r of ['clear', 'resume']) expect(sessionEndAction(r)).toBe('continue')
  expect(sessionEndAction('something_new')).toBe('continue')
})

test('poll stages: a result becomes a snapshot, a throw becomes a failure row', () => {
  expect(snapshotOf('harness status timed out')).toEqual({ ok: false, reason: 'harness status timed out' })
  expect(snapshotOf({ exitCode: 2, stdout: '' })).toEqual({ ok: false, reason: 'harness status failed (rc 2)' })
  expect(snapshotOf({ exitCode: 0, stdout: 'not json' }).ok).toBe(false)
  const f = failureSnapshot('update', new Error('boom'))
  expect(f).toEqual({ ok: false, reason: 'update failed: boom' })
  expect(failureLine((f as { reason: string }).reason, 80).text).toBe('harness-workers: update failed: boom')
  expect(failureSnapshot('toast', 'x')).toEqual({ ok: false, reason: 'toast failed: x' })
})

test('harness root: nearest ancestor with .harness/asks, up to .git inclusive', async () => {
  const fs = (paths: string[]) => async (p: string) => paths.includes(p)
  // a subdirectory of a checkout
  expect(await findHarnessRoot('/w/repo/src/deep', fs(['/w/repo/.harness/asks', '/w/repo/.git']))).toBe('/w/repo')
  // the nearest one wins
  expect(await findHarnessRoot('/w/repo/sub', fs(['/w/repo/.harness/asks', '/w/repo/sub/.harness/asks', '/w/repo/.git']))).toBe('/w/repo/sub')
  // the search stops at the dir holding .git: an ancestor above it does not count
  expect(await findHarnessRoot('/w/repo/src', fs(['/w/.harness/asks', '/w/repo/.git']))).toBe(null)
  // outside git only the start dir counts
  expect(await findHarnessRoot('/w/plain/src', fs(['/w/plain/.harness/asks']))).toBe(null)
  expect(await findHarnessRoot('/w/plain', fs(['/w/plain/.harness/asks']))).toBe('/w/plain')
  // the filesystem root, a relative path and the depth bound end the walk
  expect(await findHarnessRoot('/', fs([]))).toBe(null)
  expect(await findHarnessRoot('relative/dir', fs(['relative/dir/.harness/asks']))).toBe(null)
  let calls = 0
  const counting = async () => (calls++, false)
  expect(await findHarnessRoot('/' + Array.from({ length: 200 }, () => 'd').join('/'), counting, 5)).toBe(null)
  expect(calls <= 2 * 6 + 1).toBe(true)
})

// ---------- narrow terminals ----------

const TS = (ago: number) => new Date((NOW - ago) * 1000).toISOString().replace('.000Z', 'Z')
const RS = [{ n: 1, text: 'Read it', ko: '읽기' }, { n: 2, text: 'Do it', ko: null }, { n: 3, text: 'Ship', ko: null }]
function run(ago: number, over: Record<string, unknown> = {}): Record<string, unknown> {
  return { ts: TS(ago), agent: 'reviewer', folder: 'main', exit: 0, verify: null, dur_s: 220, steps: [], step: null, summary: 's', title_ko: null, ...over }
}
const withRecent = (recent: unknown) => parseStatus(doc([], { recent })) as Extract<Snapshot, { ok: true }>
const hist = (recent: unknown[], nowS = NOW): Run[] => selectHistory(withRecent(recent), nowS)

test('history: parse reads recent; absent, not an array or malformed items are no history and never an error', () => {
  expect(withRecent([run(60)]).recent.length).toBe(1)
  for (const bad of [undefined, null, 'x', 5, {}, [null, 3, 'x', {}, { ts: 'nope', agent: 'a' }, { ts: TS(5) }, { agent: 'a' }]]) {
    const s = parseStatus(doc([], bad === undefined ? {} : { recent: bad }))
    expect(s.ok).toBe(true)
    expect(s.ok && s.recent).toEqual([])
  }
  const r = withRecent([run(60, { steps: [{ n: 1, text: 'a' }, 'junk', { n: 'x' }], step: 9, exit: 'x', dur_s: null, folder: '#21' })]).recent[0]!
  expect(r).toMatchObject({ agent: 'reviewer', folder: '#21', exit: null, durS: null, step: null })
  expect(r.steps.length).toBe(1) // a step the list lacks is unknown
  expect(withRecent([run(60), run(60)]).recent.length).toBe(1) // the same key twice is one run
})

test('history: only runs within 2 h, newest first, at most 3', () => {
  const rows = hist([run(5000, { agent: 'analyst' }), run(60, { agent: 'a1' }), run(7201, { agent: 'old' }), run(120, { agent: 'a2' }), run(300, { agent: 'a3' }), run(10, { agent: 'a4' })])
  expect(rows.map(r => r.agent)).toEqual(['a4', 'a1', 'a2'])
  expect(hist([run(7200, { agent: 'edge' })]).map(r => r.agent)).toEqual(['edge'])
  expect(hist([run(7201)])).toEqual([])
  expect(hist([])).toEqual([])
})


// ---------- the band: one summary line ----------

const line = (workers: Worker[], cols: number): string => summaryLine(workers, cols).map(p => p.text).join('')
const four = [
  w({ key: 'a', role: 'implementer', folder: '#341', step: 4, steps: Array.from({ length: 9 }, (_, i) => ({ n: i + 1, text: `s${i}`, ko: null })) }),
  w({ key: 'b', role: 'analyst', folder: 'main', step: 1, steps: STEPS }),
  w({ key: 'c', role: 'implementer', folder: 'main', step: 1, steps: STEPS }),
  w({ key: 'd', role: 'reviewer', folder: 'main', step: 1, steps: STEPS }),
]
const three = four.filter(x => x.key !== 'c')

test('band: full line at 80 columns, short roles, #N only for a work folder, colours', () => {
  expect(line(three, 80)).toBe('● 3 running · impl #341 4/9 · anl 1/4 · rev 1/4 · /workers')
  const parts = summaryLine(three, 80)
  expect(parts[0]).toEqual({ text: '●', color: 'blue' })
  expect(parts.find(p => p.text === ' #341')?.dim).toBe(true)
  expect(parts.find(p => p.text === '/workers')?.dim).toBe(true)
  expect(parts.find(p => p.text === ' 3 running')?.dim).toBeUndefined()
  expect(parts.some(p => p.text.includes('main'))).toBe(false)
})

test('band: one worker, with and without a known step', () => {
  expect(line([four[0]!], 80)).toBe('● 1 running · impl #341 4/9 · /workers')
  expect(line([w({ folder: 'main', step: null })], 80)).toBe('● 1 running · impl · /workers')
})

test('band: 4 workers at 80, 60 and 40 columns never exceed the width (display cells)', () => {
  for (const cols of [80, 60, 40, 30, 20, 10]) {
    expect(width(line(four, cols))).toBeLessThanOrEqual(cols)
    expect(width(line(three, cols))).toBeLessThanOrEqual(cols)
  }
  expect(line(four, 80)).toBe('● 4 running · impl #341 4/9 · anl 1/4 · impl 1/4 · rev 1/4 · /workers')
  expect(line(four, 60)).toBe('● 4 running · impl #341 4/9 · anl 1/4 · impl 1/4 · rev 1/4')
  expect(line(four, 40)).toBe('● 4 running · impl #341 4/9 · anl 1/4 +2')
})

test('band: the hint is dropped before any worker is folded', () => {
  const full = line(three, 80)
  const noHint = '● 3 running · impl #341 4/9 · anl 1/4 · rev 1/4'
  expect(width(full)).toBeGreaterThan(width(noHint))
  expect(line(three, width(full) - 1)).toBe(noHint) // one cell short: only the hint goes
  expect(line(three, width(noHint))).toBe(noHint)
  expect(line(three, width(noHint) - 1)).toBe('● 3 running · impl #341 4/9 · anl 1/4 +1') // only then a worker folds
})

test('band: +N folds trailing workers, the head alone is the last step, then the end is cut', () => {
  expect(line(four, 36)).toBe('● 4 running · impl #341 4/9 +3')
  expect(line(four, 20)).toBe('● 4 running')
  expect(line(four, 10)).toBe('● 4 runni…')
})

test('band: nothing running draws nothing', () => {
  expect(summaryLine([], 80)).toEqual([])
})

// ---------- the /workers pane ----------

const RUNNING = w({ key: 'run1', role: 'implementer', folder: '#341', titleKo: '밴드 요약 구현', now: 'edit model.ts', step: 2, steps: [{ n: 1, text: 'Read', ko: '읽기' }, { n: 2, text: 'Implement', ko: null }, { n: 3, text: 'Test', ko: null }], startedAt: NOW - 125, elapsedS: 125 })
const PAST = hist([run(60, { agent: 'reviewer', folder: '#21', exit: 1, verify: 'fail', dur_s: 90, steps: RS, step: 2, title_ko: '검토' })])[0]!

test('pane list: running first, then recent, numbered from 1, labels carry the state', () => {
  const l = paneList([RUNNING], [PAST], NOW, 80)
  expect(l.items.map(i => i.n)).toEqual([1, 2])
  expect(l.items.map(i => i.recent)).toEqual([false, true])
  expect(l.items[0]).toMatchObject({ key: 'run1', label: '● implementer #341 · 2m05s · 2/3 Implement' })
  expect(l.items[1]!.label).toBe('✗ reviewer #21 · 1m30s · exit 1 · verify fail')
  expect(l).toMatchObject({ more: 0, running: 1, recent: 1 })
})

test('pane list: at most 9 items, `more` counts the rest, labels are cut to the width', () => {
  const many = Array.from({ length: 8 }, (_, i) => w({ key: `k${i}`, folder: 'main' }))
  const l = paneList(many, hist([run(10), run(20), run(30)]), NOW, 80)
  expect(l.items.map(i => i.n)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(l).toMatchObject({ more: 2, running: 8, recent: 3 })
  const narrow = paneList([RUNNING], [], NOW, 20)
  expect(width(narrow.items[0]!.label)).toBeLessThanOrEqual(17)
  expect(paneList([], [], NOW, 80)).toEqual({ items: [], more: 0, running: 0, recent: 0 })
})

test('pane detail: a running worker shows header, 지시, step marks and the action under the current step', () => {
  const d = paneDetail('run1', [RUNNING], [], NOW, 80)!
  expect(d.map(l => l.text)).toEqual(['● implementer #341 · 2m05s', '지시: 밴드 요약 구현', '✓ 1 읽기', '▸ 2 Implement', '  → edit model.ts', '· 3 Test'])
  expect(d[0]).toMatchObject({ bold: true, color: 'blue' })
  expect(d[2]).toMatchObject({ color: 'green' })
  expect(d[3]).toMatchObject({ bold: true })
  expect(d[5]).toMatchObject({ dim: true })
})

test('pane detail: no known step puts the action last; no steps and no action is just the header', () => {
  const a = paneDetail('x', [w({ key: 'x', folder: 'main', now: 'waiting', steps: STEPS, step: null })], [], NOW, 80)!
  expect(a.map(l => l.text).slice(-2)).toEqual(['· 4 Run the full tests', '→ waiting'])
  const b = paneDetail('x', [w({ key: 'x', folder: 'main' })], [], NOW, 80)!
  expect(b.length).toBe(1)
})

test('pane detail: a finished run shows its end state, never live step progress', () => {
  // PAST stopped after STEP 2 of 3: no ✓/▸/· marks (they would read as a run still going), the marker is named as past
  const d = paneDetail(PAST.key, [], [PAST], NOW, 80)!
  expect(d.map(l => l.text)).toEqual(['✗ reviewer #21 · 1m30s', '지시: 검토', '  1 읽기', '  2 Do it', '  3 Ship', '마지막 단계 표시: 2', 'failed · exit 1 · verify fail'])
  expect(d[0]).toMatchObject({ color: 'red' })
  for (const l of d.slice(2, 6)) expect(l).toMatchObject({ dim: true })
  const ok = hist([run(60, { exit: 0, steps: [] })])[0]!
  expect(paneDetail(ok.key, [], [ok], NOW, 80)!.map(l => l.text)).toEqual(['✓ reviewer main · 3m40s', 'done · exit 0'])
  const unmarked = hist([run(60, { exit: 0, steps: STEPS.slice(0, 2), step: null })])[0]!
  expect(paneDetail(unmarked.key, [], [unmarked], NOW, 80)!.some(l => l.text.startsWith('마지막'))).toBe(false)
})

test('pane detail: lines are cut to the width; a gone or empty key is null', () => {
  const d = paneDetail('run1', [RUNNING], [], NOW, 12)!
  for (const l of d) expect(width(l.text)).toBeLessThanOrEqual(12)
  expect(paneDetail('gone', [RUNNING], [PAST], NOW, 80)).toBeNull()
  expect(paneDetail(null, [RUNNING], [PAST], NOW, 80)).toBeNull()
})

test('wrapCells: text that fits is one unchanged line', () => {
  expect(wrapCells('지시: 밴드 요약 구현', 80, 4)).toEqual(['지시: 밴드 요약 구현'])
  expect(wrapCells('', 80, 4)).toEqual([''])
})

test('wrapCells: breaks at a space, every line within cols, continuation lines indented', () => {
  const lines = wrapCells('alpha beta gamma delta epsilon zeta', 14, 4)
  expect(lines).toEqual(['alpha beta', '    gamma', '    delta', '    epsilon', '    zeta'])
  for (const l of lines) expect(width(l)).toBeLessThanOrEqual(14)
})

test('wrapCells: a string without a space is split mid-word', () => {
  const lines = wrapCells('abcdefghijklmnopqrstuvwxyz', 10, 2)
  expect(lines).toEqual(['abcdefghij', '  klmnopqr', '  stuvwxyz'])
  for (const l of lines) expect(width(l)).toBeLessThanOrEqual(10)
})

test('wrapCells: Hangul is split by cells and no character is broken', () => {
  const text = '가나다라마바사아자차카타파하'
  const lines = wrapCells(text, 9, 4)
  for (const l of lines) expect(width(l)).toBeLessThanOrEqual(9)
  expect(lines.map(l => l.trim()).join('')).toBe(text)
  expect(lines.slice(1).every(l => l.startsWith('    '))).toBe(true)
  expect(lines[0]).toBe('가나다라')
})

test('wrapCells: a cols too small to make progress still terminates and keeps every character', () => {
  const lines = wrapCells('가나다 abc', 1, 4)
  expect(lines.join('').replace(/ /g, '')).toBe('가나다abc')
  expect(wrapCells('abc', 0, 4).join('').replace(/ /g, '')).toBe('abc')
})

test('pane detail: a long 지시 and a long step wrap with indent 4; no line is cut', () => {
  const longKo = '밴드 요약을 구현하고 그 결과를 상세 화면에서 끝까지 읽을 수 있게 줄바꿈 처리합니다'
  const longStep = { n: 2, text: 'Implement the wrapping of long lines in the detail view of the pane', ko: null }
  const wk = w({ key: 'x', folder: '#9', titleKo: longKo, steps: [{ n: 1, text: 'Read', ko: null }, longStep], step: 2, now: null })
  const d = paneDetail('x', [wk], [], NOW, 30)!
  const text = d.map(l => l.text)
  for (const t of text) expect(width(t)).toBeLessThanOrEqual(30)
  expect(text.some(t => t.includes('…'))).toBe(false)
  const i = text.findIndex(t => t.startsWith('지시: '))
  const j = text.findIndex(t => t.startsWith('▸ 2 '))
  expect(j - i).toBeGreaterThan(2)
  expect(text.slice(i + 1, j).filter((_, k) => k < 2).every(t => t.startsWith('    '))).toBe(true)
  expect(text.slice(i, j - 1).join('').replace(/\s+/g, '')).toContain(longKo.replace(/\s+/g, ''))
  expect(text.slice(j).join(' ').replace(/\s+/g, ' ')).toContain('Implement the wrapping of long lines in')
  expect(text.slice(j + 1).every(t => t.startsWith('    '))).toBe(true)
})

test('wrapCells: the first line is never empty when leading spaces force a wrap', () => {
  const lines = wrapCells('  bxx나가', 7, 4)
  expect(lines[0]).not.toBe('')
  expect(lines.map(l => l.trim()).join('')).toBe('bxx나가')
  for (const l of lines) expect(width(l)).toBeLessThanOrEqual(7)
  expect(wrapCells('          ', 5, 2)).toEqual([''])
})

test('pane detail: the action line follows the last wrapped line of the current step', () => {
  const steps = [
    { n: 1, text: 'Read the long plan and the diff of the branch against main', ko: null },
    { n: 2, text: 'Run the long running tests of the whole suite now', ko: null },
    { n: 3, text: 'Ship', ko: null },
  ]
  const wk = w({ key: 'x', folder: '#9', steps, step: 2, now: 'editing model.ts' })
  const text = paneDetail('x', [wk], [], NOW, 30)!.map(l => l.text)
  for (const t of text) expect(width(t)).toBeLessThanOrEqual(30)
  const cur = text.findIndex(t => t.startsWith('▸ 2 '))
  const act = text.indexOf('  → editing model.ts')
  const next = text.findIndex(t => t.startsWith('· 3 '))
  expect(text.slice(cur, act).length).toBeGreaterThan(1) // the current step wrapped
  expect(text.slice(cur + 1, act).every(t => t.startsWith('    '))).toBe(true)
  expect(act).toBe(next - 1)
  expect(text.filter(t => t.includes('→')).length).toBe(1)
})

test('pane list: a long label stays one cut line', () => {
  const wk = w({ key: 'x', folder: '#9', titleKo: '아주 긴 지시 '.repeat(10), steps: STEPS, step: 1 })
  const it = paneList([wk], [], NOW, 20).items[0]!
  expect(width(it.label)).toBeLessThanOrEqual(17)
})

test('selection: a stored value of another shape is none; prune keeps only a listed key', () => {
  for (const bad of [undefined, null, 5, '', {}, ['a']]) expect(asSelected(bad)).toBeNull()
  expect(asSelected('run1')).toBe('run1')
  expect(pruneSelected('run1', [RUNNING], [])).toBe('run1')
  expect(pruneSelected(PAST.key, [], [PAST])).toBe(PAST.key)
  expect(pruneSelected('run1', [], [PAST])).toBeNull()
  expect(pruneSelected(7, [RUNNING], [PAST])).toBeNull()
})
