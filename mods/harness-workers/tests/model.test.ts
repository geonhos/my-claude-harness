import { expect, test } from 'claude-code/testing'

import type { Run, Snapshot, Worker } from '../types'
import {
  anyRunning,
  clean,
  diffSnapshots,
  failureLine,
  failureSnapshot,
  findHarnessRoot,
  layout,
  pruneExpanded,
  toggleKey,
  mergeDeadAt,
  NARROW_COLS,
  asKeys,
  HISTORY_KEY,
  parseStatus,
  selectHistory,
  selectWorkers,
  sessionEndAction,
  snapshotOf,
  truncate,
  width,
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
// Old-style `expanded: boolean` in the tests: true opens every worker, false none.
const lay = (workers: Worker[], o: Omit<Parameters<typeof layout>[1], 'expanded'> & { expanded: boolean | string[] }) =>
  layout(workers, { ...o, expanded: typeof o.expanded === 'boolean' ? (o.expanded ? workers.map(x => x.key) : []) : o.expanded })
const texts = (workers: Worker[], o: { expanded: boolean | string[]; maxRows: number; columns?: number }) => lay(workers, { columns: 100, nowS: NOW, ...o }).lines.map(l => l.text)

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

test('collapsed rows: step, now, neither', () => {
  const a = w({ step: 2, steps: STEPS, now: 'ignored while a step is known' })
  const b = w({ role: 'analyst', folder: 'main', startedAt: NOW - 63, now: 'Read lib/harness-dash.sh' })
  const c = w({ role: 'reviewer', folder: 'main', startedAt: NOW - 5 })
  expect(texts([a, b, c], { expanded: false, maxRows: 10 })).toEqual([
    '● implementer #305  4m12s · 2/4 Add failing tests',
    '● analyst     main  1m03s · → Read lib/harness-dash.sh',
    '● reviewer    main  5s',
  ])
})

test('collapsed rows: finished ✓ ✗, exit, verify, verdict, duration', () => {
  const ok = w({ role: 'reviewer', folder: '#301', state: 'exited', rc: 0, verdict: 'PASS', durationS: 220, startedAt: NOW - 230 })
  const bad = w({ role: 'implementer', folder: '#301', state: 'exited', rc: 5, verify: 'fail', durationS: 61, startedAt: NOW - 70 })
  const dead = w({ role: 'analyst', folder: '#301', state: 'dead', startedAt: null, elapsedS: null })
  const out = texts([ok, bad, dead], { expanded: false, maxRows: 10 })
  expect(out[0]).toBe('✓ reviewer    #301  3m40s · exit 0 · PASS')
  expect(out[1]).toBe('✗ implementer #301  1m01s · exit 5 · verify fail')
  expect(out[2]).toBe('✗ analyst     #301  dead')
  const lines = lay([ok, bad], { expanded: false, maxRows: 10, columns: 100, nowS: NOW }).lines
  expect(lines.map(l => l.color)).toEqual(['green', 'red'])
})

test('expanded: step list marks done, current with now, pending', () => {
  const a = w({ step: 2, steps: STEPS, now: 'Run the dash suite' })
  expect(texts([a], { expanded: true, maxRows: 10 })).toEqual([
    '● implementer #305  4m12s · 23 turns · ctx 61k',
    '  ✓ 1 Read AGENTS.md',
    '  ▸ 2 Add failing tests',
    '      → Run the dash suite',
    '  · 3 Implement',
    '  · 4 Run the full tests',
  ])
})

test('expanded: no step shows only the now line; a stale step is shown as is', () => {
  const a = w({ role: 'analyst', folder: 'main', startedAt: NOW - 63, turns: 6, ctx: 40000, now: 'Read lib/harness-dash.sh' })
  expect(texts([a], { expanded: true, maxRows: 10 })).toEqual(['● analyst main  1m03s · 6 turns · ctx 40k', '  → Read lib/harness-dash.sh'])
  const none = w({ turns: null, ctx: null })
  expect(texts([none], { expanded: true, maxRows: 10 })).toEqual(['● implementer #305  4m12s'])
  const stale = w({ step: 1, steps: STEPS, startedAt: NOW - 3000, turns: 300 })
  expect(texts([stale], { expanded: true, maxRows: 10 })[1]).toBe('  ▸ 1 Read AGENTS.md')
})

test('maxRows overflow, collapsed: as many as fit then +N more', () => {
  const ws = [1, 2, 3, 4, 5].map(i => w({ key: `k${i}`, role: `r${i}`, step: 1, steps: STEPS }))
  const out = texts(ws, { expanded: false, maxRows: 3 })
  expect(out.length).toBe(3)
  expect(out[2]?.trim()).toBe('+3 more')
  expect(texts(ws, { expanded: false, maxRows: 5 }).length).toBe(5)
  expect(texts(ws, { expanded: false, maxRows: 4 }).slice(-1)[0]?.trim()).toBe('+2 more')
  expect(texts(ws, { expanded: false, maxRows: 0 })).toEqual([])
  expect(texts(ws, { expanded: false, maxRows: 1 }).length).toBe(1)
})

test('maxRows overflow, expanded: current step and its action line of each worker beat done and pending steps', () => {
  const a = w({ key: 'a', role: 'implementer', step: 3, steps: STEPS, now: 'X' })
  const b = w({ key: 'b', role: 'analyst', step: 2, steps: STEPS, now: 'Y' })
  // 2 workers x (header + current step + action line) = 6 rows: nothing else fits
  const six = texts([a, b], { expanded: true, maxRows: 6 })
  expect(six.length).toBe(6)
  expect(six.filter(t => t.includes('▸')).length).toBe(2)
  expect(six.filter(t => t.includes('→')).length).toBe(2)
  expect(six.some(t => t.includes('✓') || t.includes('·  '))).toBe(false)
  // a seventh and eighth row go to the steps nearest the current one, one per worker
  const eight = texts([a, b], { expanded: true, maxRows: 8 })
  expect(eight.length).toBe(8)
  expect(eight.filter(t => t.includes('▸')).length).toBe(2)
  // all three headers fit, so all three are shown, each with its current step first
  const c = w({ key: 'c', role: 'reviewer', step: 1, steps: STEPS })
  const seven = texts([a, b, c], { expanded: true, maxRows: 7 })
  expect(seven.length).toBe(7)
  expect(seven.filter(t => /^[●✓✗]/.test(t)).length).toBe(3)
  expect(seven.filter(t => t.includes('▸')).length).toBe(3)
  // headers that do not all fit: as many as fit beside `+N more`
  const d = w({ key: 'd', role: 'x', step: 1, steps: STEPS })
  const four = texts([a, b, c, d], { expanded: true, maxRows: 3 })
  expect(four.length).toBe(3)
  expect(four.filter(t => /^[●✓✗]/.test(t)).length).toBe(2)
  expect(four[2]?.trim()).toBe('+2 more')
  // order of lines stays the order of steps, the action line stays under its step
  const ordered = texts([a], { expanded: true, maxRows: 5 })
  expect(ordered.slice(1).map(t => t.trim().slice(0, 3))).toEqual(['✓ 2', '▸ 3', '→ X', '· 4'])
})

const KO_STEPS = [
  { n: 1, text: 'Read the mod code', ko: 'mod 코드와 계약 읽기' },
  { n: 2, text: 'Add failing tests', ko: '실패하는 테스트 추가' },
  { n: 3, text: 'No Korean name', ko: null },
  { n: 4, text: 'Run all tests', ko: '전체 테스트 실행' },
]

test('Korean: collapsed row uses the step ko, else the English text', () => {
  const a = w({ step: 2, steps: KO_STEPS, titleKo: 'band에 한글 지시' })
  expect(texts([a], { expanded: false, maxRows: 5 })).toEqual(['● implementer #305  4m12s · 2/4 실패하는 테스트 추가'])
  const b = w({ step: 3, steps: KO_STEPS })
  expect(texts([b], { expanded: false, maxRows: 5 })).toEqual(['● implementer #305  4m12s · 3/4 No Korean name'])
})

test('Korean: expanded shows 지시 first, ko names, the action line under the current step', () => {
  const a = w({ step: 2, steps: KO_STEPS, titleKo: 'band에 한글 지시와 단계 표시', now: 'Run the dash suite' })
  expect(texts([a], { expanded: true, maxRows: 10 })).toEqual([
    '● implementer #305  4m12s · 23 turns · ctx 61k',
    '  지시: band에 한글 지시와 단계 표시',
    '  ✓ 1 mod 코드와 계약 읽기',
    '  ▸ 2 실패하는 테스트 추가',
    '      → Run the dash suite',
    '  · 3 No Korean name',
    '  · 4 전체 테스트 실행',
  ])
  // no step known: 지시 line, then the action line
  const n = w({ titleKo: '한글 지시', now: 'Read it' })
  expect(texts([n], { expanded: true, maxRows: 10 })).toEqual(['● implementer #305  4m12s · 23 turns · ctx 61k', '  지시: 한글 지시', '  → Read it'])
  // without a title or ko the layout is the old one
  const plain = w({ step: 1, steps: STEPS })
  expect(texts([plain], { expanded: true, maxRows: 10 }).some(t => t.includes('지시'))).toBe(false)
})

test('Korean: the 지시 line counts toward maxRows and is cut by cells', () => {
  const a = w({ key: 'a', step: 2, steps: KO_STEPS, titleKo: '아주 긴 한글 지시 문장입니다 정말로 매우 깁니다', now: 'X' })
  const b = w({ key: 'b', role: 'analyst', step: 1, steps: KO_STEPS, titleKo: '두 번째' })
  // both headers and both current steps come first, the 지시 line of a takes the fifth row
  const out = texts([a, b], { expanded: true, maxRows: 5 })
  expect(out.length).toBe(5)
  expect(out[1]).toContain('지시:')
  expect(out.filter(t => /^[●✓✗]/.test(t)).length).toBe(2)
  expect(out.filter(t => t.includes('지시')).length).toBe(1)
  for (const cols of [12, 20, 30]) {
    const lines = lay([a], { expanded: true, maxRows: 10, columns: cols, nowS: NOW }).lines
    for (const l of lines) expect(width(l.text)).toBeLessThanOrEqual(cols)
  }
  const cut = lay([a], { expanded: true, maxRows: 10, columns: 20, nowS: NOW }).lines[1]?.text ?? ''
  expect(cut.endsWith('…')).toBe(true)
})

test('row priority when maxRows is short: header, current step, 지시, action line, other steps', () => {
  const a = w({ key: 'a', step: 2, steps: KO_STEPS, titleKo: '한글 지시', now: 'Run it' })
  const b = w({ key: 'b', role: 'analyst', folder: '#7', step: 1, steps: KO_STEPS, titleKo: '둘째 지시', now: 'Read it' })
  const head = '● implementer #305  4m12s · 23 turns · ctx 61k'
  expect(texts([a], { expanded: true, maxRows: 2 })).toEqual([head, '  ▸ 2 실패하는 테스트 추가'])
  expect(texts([a], { expanded: true, maxRows: 3 })).toEqual([head, '  지시: 한글 지시', '  ▸ 2 실패하는 테스트 추가'])
  expect(texts([a], { expanded: true, maxRows: 4 })).toEqual([head, '  지시: 한글 지시', '  ▸ 2 실패하는 테스트 추가', '      → Run it'])
  // both headers come before any 지시 line
  const two = texts([a, b], { expanded: true, maxRows: 3 })
  expect(two.length).toBe(3)
  expect(two[0]).toBe('● implementer #305  4m12s · 23 turns · ctx 61k')
  expect(two[1]).toBe('  ▸ 2 실패하는 테스트 추가')
  expect(two[2]?.startsWith('● analyst')).toBe(true)
  expect(two.some(t => t.includes('지시'))).toBe(false)
})

test('narrow: a long folder tag is dropped before elapsed is lost', () => {
  const a = w({ folder: 'my-very-long-lane-directory-name', step: 1, steps: [{ n: 1, text: 'Read the code', ko: null }] })
  for (const expanded of [false, true]) {
    for (const cols of [30, 40, 50]) {
      const h = lay([a], { expanded, maxRows: 5, columns: cols, nowS: NOW }).lines[0]?.text ?? ''
      expect(width(h)).toBeLessThanOrEqual(cols)
      expect(h).toContain('4m12s')
    }
  }
  expect(texts([a], { expanded: false, maxRows: 5, columns: 30 })).toEqual(['● impl 4m12s 1/1 Read the code'])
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
  const a = w({ step: 1, steps: [{ n: 1, text: '한국어로 된 아주 긴 단계 이름입니다 정말로 깁니다', ko: null }] })
  const line = texts([a], { expanded: false, maxRows: 5, columns: 40 })[0]
  expect(width(line ?? "")).toBeLessThanOrEqual(40)
  expect(line?.includes('4m12s')).toBe(true) // the duration survives the cut
  expect(line?.endsWith('…')).toBe(true)
  const fail = failureLine('매우 긴 사유 '.repeat(20), 30)
  expect(width(fail.text)).toBeLessThanOrEqual(30)
})

test('failure line text', () => {
  expect(failureLine('harness status failed (rc 1)', 80)).toEqual({ text: 'harness-workers: harness status failed (rc 1)', dim: true })
})

test('notifications: running to exited rc 0 is a toast only', () => {
  const prev = snap(w({ askId: 'a1' }))
  const next = snap(w({ askId: 'a1', state: 'exited', rc: 0, verify: 'pass', durationS: 422, startedAt: NOW - 422 }))
  const { events, deadAt } = diffSnapshots(prev, next, NOW)
  expect(events).toEqual([{ key: '/p|implementer', text: 'harness: implementer #305 exit 0 · verify pass · 7m02s', notify: false }])
  expect(deadAt).toEqual({ '/p|implementer': NOW })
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

test('layout never returns more rows than maxRows', () => {
  const many = Array.from({ length: 6 }, (_, i) => w({ key: `/p|r${i}`, role: `r${i}`, step: 2, steps: STEPS, now: 'editing' }))
  for (const workers of [[many[0]!], many]) {
    for (const maxRows of [1, 2]) {
      for (const expanded of [false, true]) {
        const out = lay(workers, { expanded, maxRows, columns: 80, nowS: NOW })
        expect(out.lines.length <= maxRows).toBe(true)
        expect(out.lines.length >= 1).toBe(true)
      }
    }
  }
  // a hidden worker with maxRows >= 2: the last row says how many
  for (const expanded of [false, true]) {
    for (const maxRows of [2, 3]) {
      const out = lay(many, { expanded, maxRows, columns: 80, nowS: NOW })
      expect(out.lines.length).toBe(maxRows)
      expect(out.lines[maxRows - 1]!.text.trim()).toBe(`+${out.hidden} more`)
      expect(out.hidden >= 1).toBe(true)
    }
  }
  const two = lay(many, { expanded: true, maxRows: 2, columns: 80, nowS: NOW })
  expect(two.lines.map(l => l.text.trim()).slice(1)).toEqual(['+5 more'])
  const one = lay([many[0]!], { expanded: true, maxRows: 1, columns: 80, nowS: NOW })
  expect(one.lines.length).toBe(1)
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

test('deadAt merge keeps new times and drops old ones', () => {
  expect(mergeDeadAt({ a: NOW - 400, b: NOW - 10 }, { c: NOW }, NOW)).toEqual({ b: NOW - 10, c: NOW })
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

test('narrow: the wide form keeps full role names, aligned, at 80 columns', () => {
  const a = w({ step: 2, steps: KO_STEPS })
  const b = w({ key: 'b', role: 'analyst', folder: 'main', now: 'Read lib/harness-dash.sh', startedAt: NOW - 63 })
  expect(texts([a, b], { expanded: false, maxRows: 5, columns: 80 })).toEqual([
    '● implementer #305  4m12s · 2/4 실패하는 테스트 추가',
    '● analyst     main  1m03s · → Read lib/harness-dash.sh',
  ])
})

test('narrow: short roles, single spaces; the end of the step name goes first', () => {
  const a = w({ step: 2, steps: KO_STEPS, folder: '#331', now: 'Run the dash suite' })
  expect(texts([a], { expanded: false, maxRows: 5, columns: 30 })).toEqual(['● impl #331 4m12s 2/4 실패하…'])
  expect(texts([a], { expanded: false, maxRows: 5, columns: 40 })).toEqual(['● impl #331 4m12s 2/4 실패하는 테스트 …'])
  const long = w({ step: 1, folder: '#331', steps: [{ n: 1, text: 'A very long English step name that cannot fit', ko: null }] })
  expect(texts([long], { expanded: false, maxRows: 5, columns: 40 })).toEqual(['● impl #331 4m12s 1/1 A very long Engli…'])
})

test('narrow: main tag is dropped before the step name is cut, #N stays', () => {
  const a = w({ role: 'analyst', folder: 'main', step: 1, steps: [{ n: 1, text: 'Read the code', ko: null }] })
  expect(texts([a], { expanded: false, maxRows: 5, columns: 24 })).toEqual(['● anl 4m12s 1/1 Read th…'])
  const b = w({ role: 'reviewer', folder: '#7', step: 1, steps: [{ n: 1, text: 'Read the code', ko: null }] })
  expect(texts([b], { expanded: false, maxRows: 5, columns: 24 })[0]).toBe('● rev #7 4m12s 1/1 Read…')
})

test('narrow: expanded header drops ctx, then turns', () => {
  const a = w({ folder: '#331' })
  expect(texts([a], { expanded: true, maxRows: 5, columns: 80 })).toEqual(['● implementer #331  4m12s · 23 turns · ctx 61k'])
  expect(texts([a], { expanded: true, maxRows: 5, columns: 40 })).toEqual(['● impl #331 4m12s 23 turns ctx 61k'])
  expect(texts([a], { expanded: true, maxRows: 5, columns: 30 })).toEqual(['● impl #331 4m12s 23 turns'])
  expect(texts([a], { expanded: true, maxRows: 5, columns: 22 })).toEqual(['● impl #331 4m12s'])
})

test('narrow: action line is indented 6 when wide, 2 below NARROW_COLS', () => {
  const a = w({ step: 2, steps: KO_STEPS, folder: '#331', now: 'Run the dash suite' })
  expect(texts([a], { expanded: true, maxRows: 10, columns: 80 })[3]).toBe('      → Run the dash suite')
  expect(texts([a], { expanded: true, maxRows: 10, columns: NARROW_COLS })[3]).toBe('      → Run the dash suite')
  expect(texts([a], { expanded: true, maxRows: 10, columns: NARROW_COLS - 1 })[3]).toBe('  → Run the dash suite')
})

test('narrow: at 80, 60, 40 and 30 columns no line is wider than the width and elapsed stays', () => {
  const korean = w({ step: 2, steps: KO_STEPS, titleKo: '아주 긴 한글 지시 문장입니다 정말로 매우 깁니다', folder: '#331', now: '한글이 섞인 아주 긴 동작 Run the whole dash suite now' })
  const english = w({ key: 'e', role: 'reviewer', folder: 'main', step: 3, steps: [{ n: 1, text: 'a', ko: null }, { n: 2, text: 'b', ko: null }, { n: 3, text: 'A long English step name for the width test', ko: null }], now: 'Reading a long file path lib/harness-dash.sh', startedAt: NOW - 3700 })
  const done = w({ key: 'd', role: 'analyst', folder: '#12', state: 'exited', rc: 1, verify: 'fail', verdict: 'FAIL', durationS: 75, startedAt: NOW - 90 })
  const samples: Record<string, string[]> = {}
  for (const cols of [80, 60, 40, 30]) {
    for (const expanded of [false, true]) {
      const lines = lay([korean, english, done], { expanded, maxRows: 30, columns: cols, nowS: NOW }).lines.map(l => l.text)
      samples[`${cols}${expanded ? 'x' : 'c'}`] = lines
      for (const t of lines) expect(width(t)).toBeLessThanOrEqual(cols)
      // the exact elapsed token of each head is present
      const heads = lines.filter(t => /^[●✓✗]/.test(t))
      expect(heads.length).toBe(3)
      ;['4m12s', '1h01m', '1m15s'].forEach((tok, i) => expect(heads[i]).toContain(tok))
    }
  }
  // elapsed text of each worker is visible in every head at 30 columns, Korean step names are cut with …
  const heads30 = samples['30c']!
  expect(heads30[0]).toContain('4m12s')
  expect(heads30[1]).toContain('1h01m')
  expect(heads30[2]).toContain('1m15s')
  // collapsed heads at 60/40/30 are the compact form, written out by hand from the rules: short role, one space
  // between fields, the `main` tag dropped when the line is too wide (`#N` stays), the end cut with `…` to fit
  const WIDE: Record<number, string[]> = {
    60: ['● impl #331 4m12s 2/4 실패하는 테스트 추가', '● rev 1h01m 3/3 A long English step name for the width test', '✗ anl #12 1m15s exit 1 verify fail FAIL'],
    40: ['● impl #331 4m12s 2/4 실패하는 테스트 …', '● rev 1h01m 3/3 A long English step nam…', '✗ anl #12 1m15s exit 1 verify fail FAIL'],
    30: ['● impl #331 4m12s 2/4 실패하…', '● rev 1h01m 3/3 A long Englis…', '✗ anl #12 1m15s exit 1 verify…'],
  }
  for (const cols of [60, 40, 30]) expect(samples[`${cols}c`]).toEqual(WIDE[cols])
  expect(samples['60c']![0]?.endsWith('…')).toBe(false)
  expect(samples['30c']![0]?.endsWith('…')).toBe(true)
  expect(samples['30x']!.some(t => t.endsWith('…'))).toBe(true)
  expect(samples['80c']![0]).toBe('● implementer #331  4m12s · 2/4 실패하는 테스트 추가')
})

test('per-worker expand: only the listed keys open their step list', () => {
  const a = w({ key: 'a', role: 'implementer', step: 2, steps: STEPS, now: 'X' })
  const b = w({ key: 'b', role: 'analyst', step: 2, steps: STEPS, now: 'Y' })
  const c = w({ key: 'c', role: 'reviewer', step: 2, steps: STEPS, now: 'Z' })
  const out = lay([a, b, c], { expanded: ['b'], maxRows: 30, columns: 100, nowS: NOW }).lines
  const heads = out.filter(l => l.key !== undefined).map(l => l.key)
  expect(heads).toEqual(['a', 'b', 'c']) // every header carries its worker key, no other line does
  expect(out.filter(l => l.key === undefined && l.text.includes('→')).map(l => l.text.trim())).toEqual(['→ Y']) // only B shows steps and its action
  expect(out.length).toBe(3 + 5) // B: header, four steps, action line; A and C: one header each
  expect(lay([a, b, c], { expanded: [], maxRows: 30, columns: 100, nowS: NOW }).lines.length).toBe(3)
  expect(lay([a, b, c], { expanded: ['a', 'c'], maxRows: 30, columns: 100, nowS: NOW }).lines.filter(l => l.text.includes('→')).length).toBe(2)
})

test('expanded keys: toggle flips one key, prune drops workers that are gone', () => {
  expect(toggleKey([], 'a')).toEqual(['a'])
  expect(toggleKey(['a'], 'a')).toEqual([])
  expect(toggleKey(['a'], 'b')).toEqual(['b']) // one at a time: B opens, A closes
  const keep = w({ key: 'keep' })
  expect(pruneExpanded(['keep', 'gone'], [keep])).toEqual(['keep'])
  expect(pruneExpanded([], [keep])).toEqual([])
})

// ---------- history (#338) ----------

const TS = (ago: number) => new Date((NOW - ago) * 1000).toISOString().replace('.000Z', 'Z')
const RS = [{ n: 1, text: 'Read it', ko: '읽기' }, { n: 2, text: 'Do it', ko: null }, { n: 3, text: 'Ship', ko: null }]
function run(ago: number, over: Record<string, unknown> = {}): Record<string, unknown> {
  return { ts: TS(ago), agent: 'reviewer', folder: 'main', exit: 0, verify: null, dur_s: 220, steps: [], step: null, summary: 's', title_ko: null, ...over }
}
const withRecent = (recent: unknown) => parseStatus(doc([], { recent })) as Extract<Snapshot, { ok: true }>
const hist = (recent: unknown[], nowS = NOW): Run[] => selectHistory(withRecent(recent), nowS)
const histLay = (history: Run[], expanded: string[], maxRows = 20, workers: Worker[] = []) => layout(workers, { expanded, maxRows, columns: 100, nowS: NOW, history }).lines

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

test('history row: collapsed it is one `최근 N건` toggle row after the workers; closed there are no run rows', () => {
  const runs = hist([run(60), run(120)])
  const worker = w({ key: 'a', role: 'analyst', step: 2, steps: STEPS, now: 'X' })
  const lines = histLay(runs, [], 20, [worker])
  expect(lines.length).toBe(2)
  expect(lines[1]).toMatchObject({ text: '최근 2건', key: HISTORY_KEY })
  expect(histLay([], [])).toEqual([])
  expect(histLay(runs, []).map(l => l.text)).toEqual(['최근 2건'])
})

test('history open: one header per run, newest first, ✓ for exit 0 and ✗ otherwise, folder as recent gives it', () => {
  const runs = hist([run(60, { agent: 'implementer', folder: '#21', exit: 5, verify: 'fail', dur_s: 400 }), run(120, { dur_s: 220 })])
  const lines = histLay(runs, [HISTORY_KEY])
  expect(lines.map(l => l.text)).toEqual(['최근 2건', '✗ implementer #21 6m40s · exit 5 · verify fail', '✓ reviewer main 3m40s · exit 0'])
  expect(lines[1]).toMatchObject({ color: 'red', key: runs[0]!.key, child: true })
  expect(lines[2]).toMatchObject({ color: 'green', key: runs[1]!.key })
  // a running worker in the same folder is not matched to a run (#345): both stay as they are
  const lane = w({ key: '/x|implementer', folder: '#21' })
  const both = histLay(runs, [HISTORY_KEY], 20, [lane]).map(l => l.text)
  expect(both.filter(t => t.includes('#21')).length).toBe(2)
})

test('history run toggle: its steps show, ✓ up to the reached step and · after; empty steps show none', () => {
  const runs = hist([run(60, { steps: RS, step: 2 }), run(120, { steps: RS, step: null }), run(180)])
  const open = histLay(runs, [HISTORY_KEY, runs[0]!.key])
  expect(open.map(l => l.text.trim())).toEqual(['최근 3건', expect.stringContaining('reviewer'), '✓ 1 읽기', '✓ 2 Do it', '· 3 Ship', expect.stringContaining('reviewer'), expect.stringContaining('reviewer')])
  expect(open.filter(l => l.child && l.key === undefined).map(l => l.dim)).toEqual([false, false, true])
  const none = histLay(runs, [HISTORY_KEY, runs[1]!.key]).map(l => l.text.trim())
  expect(none.filter(t => /^[✓·] \d/.test(t))).toEqual(['· 1 읽기', '· 2 Do it', '· 3 Ship'])
  expect(histLay(runs, [HISTORY_KEY, runs[2]!.key]).length).toBe(4) // empty steps: no list
})

test('history is the lowest tier: 3 running workers at maxRows 8 keep every header, history goes first', () => {
  const ws = ['a', 'b', 'c'].map(k => w({ key: `/p|${k}`, role: k, step: 2, steps: STEPS, now: `do ${k}`, titleKo: `지시 ${k}` }))
  const runs = hist([run(60), run(120)])
  for (const expanded of [[], ['/p|a'], [HISTORY_KEY]]) {
    for (const maxRows of [3, 4, 5, 6, 7, 8]) {
      const base = layout(ws, { expanded: expanded.filter(k => k !== HISTORY_KEY), maxRows, columns: 100, nowS: NOW }).lines
      const out = layout(ws, { expanded, maxRows, columns: 100, nowS: NOW, history: runs }).lines
      expect(out.length).toBeLessThanOrEqual(maxRows)
      expect(out.filter(l => l.key?.startsWith('/p|')).length).toBe(3)
      // the worker lines are exactly the ones drawn without history: history only takes rows they left
      expect(out.slice(0, base.length).map(l => l.text)).toEqual(base.map(l => l.text))
    }
  }
  // all three expanded-tier lines (cur, 지시, act) of the one open worker survive before any history row
  const tight = layout(ws, { expanded: ['/p|a'], maxRows: 8, columns: 100, nowS: NOW, history: runs }).lines.map(l => l.text.trim())
  expect(tight.some(t => t.startsWith('지시: 지시 a'))).toBe(true)
  expect(tight.includes('→ do a')).toBe(true)
  expect(tight.some(t => t.startsWith('최근'))).toBe(false)
  // when every worker row fits, the history row takes what is left
  const roomy = layout(ws, { expanded: [], maxRows: 4, columns: 100, nowS: NOW, history: runs }).lines.map(l => l.text.trim())
  expect(roomy.length).toBe(4)
  expect(roomy[3]).toBe('최근 2건')
  // the +N more rule still holds: workers hidden, no history
  const many = Array.from({ length: 6 }, (_, i) => w({ key: `/p|r${i}`, role: `r${i}` }))
  const hidden = layout(many, { expanded: [], maxRows: 4, columns: 100, nowS: NOW, history: runs }).lines.map(l => l.text.trim())
  expect(hidden).toEqual([expect.stringContaining('r0'), expect.stringContaining('r1'), expect.stringContaining('r2'), '+3 more'])
})

test('history never exceeds maxRows, with or without workers', () => {
  const runs = hist([run(60, { steps: RS, step: 1 }), run(120, { steps: RS, step: 1 }), run(180, { steps: RS, step: 1 })])
  for (const maxRows of [1, 2, 3, 4, 5, 6, 7, 8]) {
    const lines = histLay(runs, [HISTORY_KEY, runs[0]!.key], maxRows)
    expect(lines.length).toBeLessThanOrEqual(maxRows)
    expect(lines[0]!.key).toBe(HISTORY_KEY)
  }
  expect(histLay(runs, [HISTORY_KEY], 0)).toEqual([])
})

test('one at a time: opening B closes A; a run is a child of the history row', () => {
  const r1 = hist([run(60)])[0]!.key
  const r2 = hist([run(120)])[0]!.key
  expect(toggleKey(['/p|a'], '/p|b')).toEqual(['/p|b'])
  expect(toggleKey([HISTORY_KEY], '/p|b')).toEqual(['/p|b']) // a worker closes the history
  expect(toggleKey(['/p|a'], HISTORY_KEY)).toEqual([HISTORY_KEY]) // the history row closes a worker
  expect(toggleKey([HISTORY_KEY], HISTORY_KEY)).toEqual([])
  expect(toggleKey([HISTORY_KEY, r1], HISTORY_KEY)).toEqual([]) // closing the history closes its run
  expect(toggleKey([HISTORY_KEY], r1)).toEqual([HISTORY_KEY, r1])
  expect(toggleKey([HISTORY_KEY, r1], r2)).toEqual([HISTORY_KEY, r2]) // another run replaces it
  expect(toggleKey([HISTORY_KEY, r1], r1)).toEqual([HISTORY_KEY])
  expect(toggleKey(['/p|a'], r1)).toEqual([HISTORY_KEY, r1]) // opening a run closes a worker
})

test('stored value: a list of several keys keeps the first; a run stays only right after the history row', () => {
  const r1 = '2026-11-29T05:00:00Z|reviewer|main'
  expect(asKeys(['/p|a', '/p|b', '/p|c'])).toEqual(['/p|a'])
  expect(asKeys([5, '/p|b', '/p|c'])).toEqual(['/p|b'])
  expect(asKeys([HISTORY_KEY, r1, '/p|a'])).toEqual([HISTORY_KEY, r1])
  expect(asKeys([HISTORY_KEY, '/p|a'])).toEqual([HISTORY_KEY])
  expect(asKeys(['/p|a', r1])).toEqual(['/p|a'])
  for (const v of [true, 'x', null, {}, []]) expect(asKeys(v)).toEqual([])
})

test('prune: history keys go with their rows', () => {
  const runs = hist([run(60)])
  const k = runs[0]!.key
  expect(pruneExpanded([HISTORY_KEY, k], [], runs)).toEqual([HISTORY_KEY, k])
  expect(pruneExpanded([HISTORY_KEY, k], [], [])).toEqual([])
  expect(pruneExpanded([HISTORY_KEY, k], [], hist([run(120)]))).toEqual([HISTORY_KEY])
  expect(pruneExpanded([k], [], runs)).toEqual([]) // a run without its open history row
})
