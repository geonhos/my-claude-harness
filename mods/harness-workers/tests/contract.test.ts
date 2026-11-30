// Contract test: the mod's parser against the golden file that tests/dash.test.sh compares the
// real `harness status --json` output with. If the harness changes a field the mod reads, one of
// the two tests fails before the change is committed.
//
// A test module cannot read files, so tests/mod.test.sh copies the mod to a temp dir and writes
// ./golden.ts there from the two real files (tests/fixtures/status-v1.json, hooks/fields.txt).
// Run this test through that suite, not by pointing `claude plugin test` at the repo folder.
import { expect, test } from 'claude-code/testing'

import { paneDetail, paneList, parseStatus, selectHistory, selectWorkers, summaryLine } from '../hooks/model'
import { fields, golden, goldenRecent } from './golden'

if (golden === '' || goldenRecent === '') throw new Error('tests/golden.ts is the empty placeholder: run these tests through bash tests/mod.test.sh')

test('every field path the mod reads exists in the golden', () => {
  const has = (v: unknown, parts: string[]): boolean => {
    if (parts.length === 0) return true
    const [head = "", ...rest] = parts
    const isArr = head.endsWith('[]')
    const key = isArr ? head.slice(0, -2) : head
    if (typeof v !== 'object' || v === null || !(key in v)) return false
    const child = (v as Record<string, unknown>)[key]
    if (!isArr) return has(child, rest)
    return Array.isArray(child) && child.some(c => has(c, rest))
  }
  // `recent[]` paths live in the `--recent` golden, the others in the plain one
  const missing = fields.filter(f => !has(JSON.parse(f.startsWith('recent') ? goldenRecent : golden), f.split('.')))
  expect(missing).toEqual([])
  expect(fields.length).toBeGreaterThan(15)
  expect(fields.filter(f => f.startsWith('recent')).length).toBeGreaterThan(5)
})

test('the golden parses into the expected rows', () => {
  const s = parseStatus(golden)
  expect(s.ok).toBe(true)
  if (!s.ok) return
  const now = 1795867512 // the golden's generated_at
  expect(s.workers.map(w => [w.role, w.state, w.folder, w.step, w.steps.length, w.rc, w.verify, w.verdict, w.durationS])).toEqual([
    ['analyst', 'running', 'main', null, 0, null, null, null, null],
    ['implementer', 'exited', 'main', 2, 2, 0, 'pass', null, 220],
    ['reviewer', 'exited', 'main', null, 0, 0, null, 'PASS', 220],
  ])
  // the golden's implementer brief has a Title-ko and one [ko:] step; the others have none
  expect(s.workers.map(w => w.titleKo)).toEqual([null, '상태 JSON에 한글 필드', null])
  expect(s.workers[1]?.steps.map(x => x.ko)).toEqual(['AGENTS.md 읽기', null])
  expect(s.workers[0]).toMatchObject({ askId: 'a-1', startedAt: 1795867260, turns: 2, ctx: 61000, now: 'Run the "dash" suite' })
  // only running workers are listed: a finished one leaves at the next poll (no linger)
  const rows = selectWorkers(s)
  expect(rows.map(r => r.role)).toEqual(['analyst'])
  expect(summaryLine(rows, [], 80).map(p => p.text).join('')).toBe('● 1 running · anl · /workers')
  expect(paneList(rows, [], now, 100).items.map(i => i.label)).toEqual(['● analyst main · 4m12s · → Run the "dash" suite'])
})

test('the --recent golden parses into the expected runs, and the band, the pane list and the run detail draw from them', () => {
  const s = parseStatus(goldenRecent)
  expect(s.ok).toBe(true)
  if (!s.ok) return
  expect(s.recent.map(r => [r.agent, r.folder, r.exit, r.verify, r.durS, r.step, r.steps.length])).toEqual([
    ['implementer', 'main', 0, 'pass', 900, 1, 2],
    ['implementer', '#21', 5, 'fail', 400, 2, 2],
    ['reviewer', 'main', 0, null, 220, null, 0],
  ])
  expect(s.recent[0]?.steps.map(x => x.ko)).toEqual(['읽기', null])
  const now = Date.parse('2026-11-29T05:00:00Z') / 1000 // the 03:00 run is exactly 2 h old: still listed
  const history = selectHistory(s, now)
  expect(history.length).toBe(3)
  expect(selectHistory(s, now + 1).length).toBe(2) // one second later it is older than 2 h
  expect(s.recent.map(r => r.titleKo)).toEqual(['본작업', '작업', '리뷰'])
  expect(summaryLine([], history, 80).map(p => p.text).join('')).toBe('최근 3 · /workers')
  expect(paneList([], history, now, 100).items.map(i => i.label)).toEqual([
    '✓ implementer main · 15m00s · exit 0 · verify pass',
    '✗ implementer #21 · 6m40s · exit 5 · verify fail',
    '✓ reviewer main · 3m40s · exit 0',
  ])
  expect(paneDetail(history[1]!.key, [], history, now, 100)?.map(l => l.text)).toEqual(['✗ implementer #21 · 6m40s', '지시: 작업', expect.stringMatching(/^[✓▸·] 1 /), expect.stringMatching(/^[✓▸·] 2 /), 'exit 5 · verify fail'])
})
