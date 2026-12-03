// Pure part of the harness-workers mod: parse `harness status --json --all`, pick and order the
// workers to show, build the band's summary line and the /workers pane's list and detail, decide
// notifications from two snapshots.
// No `$` access here, so it is unit-testable (tests/model.test.ts).
import type { Run, Snapshot, Step, Worker, WorkerState } from '../types'

export const SUPPORTED_VERSION = 1
export const HISTORY_WINDOW_S = 7200 // a finished run is listed in the history this long
export const HISTORY_MAX = 3

export type ExitEvent = { key: string; text: string; notify: boolean }

// ---------- text helpers ----------

/**
 * One line of plain text: whole escape sequences (CSI `ESC [ … final`, OSC `ESC ] … BEL|ESC \`, and
 * two-byte `ESC x`) are dropped, then any other control character (newline, tab) becomes a space.
 */
export function clean(s: string): string {
  return s
    .replace(/\u001b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\u001b\][^\u0007\u001b]*(?:\u0007|\u001b\\)?/g, '')
    .replace(/\u001b[@-Z\\-_]/g, '')
    .replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ')
    .trim()
}

function cellWidth(cp: number): number {
  if (cp === 0 || (cp >= 0x200b && cp <= 0x200f) || (cp >= 0x300 && cp <= 0x36f) || (cp >= 0xfe00 && cp <= 0xfe0f)) return 0
  if (
    (cp >= 0x1100 && cp <= 0x115f) ||
    (cp >= 0x2e80 && cp <= 0xa4cf) ||
    (cp >= 0xac00 && cp <= 0xd7a3) ||
    (cp >= 0xf900 && cp <= 0xfaff) ||
    (cp >= 0xfe30 && cp <= 0xfe6f) ||
    (cp >= 0xff00 && cp <= 0xff60) ||
    (cp >= 0xffe0 && cp <= 0xffe6) ||
    (cp >= 0x1f300 && cp <= 0x1faff) ||
    (cp >= 0x20000 && cp <= 0x3fffd)
  )
    return 2
  return 1
}

/** Terminal cells the text takes (wide Korean/CJK characters count 2). */
export function width(s: string): number {
  let w = 0
  for (const ch of s) w += cellWidth(ch.codePointAt(0) as number)
  return w
}

/** Cut to at most `cols` cells, ending in `…` when something was cut. */
export function truncate(s: string, cols: number): string {
  if (cols <= 0) return ''
  if (width(s) <= cols) return s
  let out = ''
  let w = 0
  for (const ch of s) {
    const cw = cellWidth(ch.codePointAt(0) as number)
    if (w + cw > cols - 1) break
    out += ch
    w += cw
  }
  return out + '…'
}

/**
 * Split `text` into lines of at most `cols` cells: at a space when the line has one, else mid-word;
 * a wide character is never split. Continuation lines start with `indent` spaces (clamped so a
 * line keeps room for a wide character). Always makes progress, even for a tiny `cols`. Text that fits is
 * returned as is; text that needs wrapping loses its leading spaces, so the first line is never empty.
 */
export function wrapCells(text: string, cols: number, indent: number): string[] {
  const chars = Array.from(text)
  const cw = (c: string) => cellWidth(c.codePointAt(0) as number)
  const ind = Math.max(0, Math.min(indent, cols - 2))
  const pad = ' '.repeat(ind)
  const out: string[] = []
  let i = 0
  if (width(text) > cols) while (i < chars.length && chars[i] === ' ') i++ // all spaces: the loop below returns ['']
  while (true) {
    const prefix = out.length === 0 ? '' : pad
    const limit = cols - prefix.length
    let w = 0
    let end = i
    while (end < chars.length && w + cw(chars[end] as string) <= limit) w += cw(chars[end] as string), end++
    if (end >= chars.length) {
      out.push(prefix + chars.slice(i).join(''))
      return out
    }
    if (end === i) end = i + 1 // nothing fits: take one character so the loop ends
    let brk = end // line is chars[i, brk)
    if (chars[end] !== ' ') {
      for (let k = end - 1; k > i; k--) {
        if (chars[k] === ' ') {
          brk = k
          break
        }
      }
    }
    out.push(prefix + chars.slice(i, brk).join('').replace(/ +$/, ''))
    i = brk
    while (i < chars.length && chars[i] === ' ') i++
    if (i >= chars.length) return out
  }
}

export function formatDuration(s: number): string {
  const t = Math.max(0, Math.floor(s))
  const pad = (n: number) => String(n).padStart(2, '0')
  if (t < 60) return `${t}s`
  if (t < 3600) return `${Math.floor(t / 60)}m${pad(t % 60)}s`
  return `${Math.floor(t / 3600)}h${pad(Math.floor((t % 3600) / 60))}m`
}

// ---------- parsing ----------

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null)
const str = (v: unknown): string | null => (typeof v === 'string' ? v : null)

function baseName(p: string): string {
  const parts = p.split('/').filter(Boolean)
  return parts[parts.length - 1] ?? p
}

/** A string field made one clean line; null when it is absent, not a string, or empty after cleaning. */
function cleanOrNull(v: unknown): string | null {
  const t = str(v)
  const c = t === null ? '' : clean(t)
  return c === '' ? null : c
}

function parseWorker(raw: unknown, folder: string, path: string): Worker | null {
  if (!isObj(raw)) return null
  const role = str(raw.role)
  const state = str(raw.state)
  if (role === null || (state !== 'running' && state !== 'exited' && state !== 'dead')) return null
  const steps = parseSteps(raw.steps)
  const step = num(raw.step)
  const exit = isObj(raw.exit) ? raw.exit : null
  const now = str(raw.now)
  return {
    key: `${path}|${role}`,
    role,
    state: state as WorkerState,
    folder,
    askId: str(raw.ask_id),
    startedAt: num(raw.started_at),
    elapsedS: num(raw.elapsed_s),
    turns: num(raw.turns),
    ctx: num(raw.ctx),
    now: now === null || clean(now) === '' ? null : clean(now),
    titleKo: cleanOrNull(raw.title_ko),
    steps,
    step: step !== null && steps.some(s => s.n === step) ? step : null, // a step the list lacks is unknown, not certain
    verify: str(raw.verify),
    rc: exit ? num(exit.rc) : null,
    verdict: exit ? str(exit.verdict) : null,
    durationS: exit ? num(exit.duration_s) : null,
  }
}

function parseSteps(raw: unknown): Step[] {
  const steps: Step[] = []
  if (Array.isArray(raw)) {
    for (const s of raw) {
      if (isObj(s) && num(s.n) !== null && str(s.text) !== null) steps.push({ n: s.n as number, text: clean(s.text as string), ko: cleanOrNull(s.ko) })
    }
  }
  return steps
}

/** The `recent` array: items that are malformed are skipped; anything but an array is no history. */
function parseRecent(raw: unknown): Run[] {
  if (!Array.isArray(raw)) return []
  const runs: Run[] = []
  const seen = new Set<string>()
  for (const r of raw) {
    if (!isObj(r)) continue
    const ts = str(r.ts)
    const agent = cleanOrNull(r.agent)
    const tsS = ts === null ? NaN : Date.parse(ts) / 1000
    if (ts === null || agent === null || Number.isNaN(tsS)) continue
    const folder = cleanOrNull(r.folder) ?? '?'
    const key = `${ts}|${agent}|${folder}`
    if (seen.has(key)) continue
    seen.add(key)
    const steps = parseSteps(r.steps)
    const step = num(r.step)
    runs.push({ key, tsS, agent, folder, exit: num(r.exit), verify: str(r.verify), durS: num(r.dur_s), titleKo: cleanOrNull(r.title_ko), steps, step: step !== null && steps.some(s => s.n === step) ? step : null })
  }
  return runs
}

/** Parse the output of `harness status --json --all [--recent N]`; a reason when it cannot be shown. */
export function parseStatus(raw: string): Snapshot {
  let doc: unknown
  try {
    doc = JSON.parse(raw)
  } catch {
    return { ok: false, reason: 'harness status printed unparsable output' }
  }
  if (!isObj(doc)) return { ok: false, reason: 'harness status printed unparsable output' }
  if (doc.version !== SUPPORTED_VERSION) {
    const v = typeof doc.version === 'number' || typeof doc.version === 'string' ? String(doc.version) : '?'
    return { ok: false, reason: `status format v${clean(v).slice(0, 12)} is not supported` }
  }
  if (!Array.isArray(doc.folders)) return { ok: false, reason: 'harness status printed no folders list' }
  const workers: Worker[] = []
  for (const f of doc.folders) {
    if (!isObj(f) || !Array.isArray(f.workers)) continue
    const path = str(f.path) ?? '?'
    const lane = num(f.lane)
    const branch = str(f.branch)
    const folder = lane !== null ? `#${lane}` : f.primary === true ? 'main' : clean(branch ?? baseName(path))
    for (const w of f.workers) {
      const one = parseWorker(w, folder, path)
      if (one) workers.push(one)
    }
  }
  return { ok: true, workers, recent: parseRecent(doc.recent), generatedAt: num(doc.generated_at) }
}

export function anyRunning(s: Snapshot | null): boolean {
  return s !== null && s.ok && s.workers.some(w => w.state === 'running')
}

// ---------- which workers, in which order ----------

/** The workers to draw: the running ones, oldest first. A finished worker leaves at the next poll and shows up in the history. */
export function selectWorkers(s: { workers: Worker[] }): Worker[] {
  return s.workers.filter(w => w.state === 'running').sort((a, b) => (a.startedAt ?? 0) - (b.startedAt ?? 0) || a.key.localeCompare(b.key))
}

/** The runs of the history list: those finished within HISTORY_WINDOW_S, newest first, at most HISTORY_MAX. */
export function selectHistory(s: { recent: readonly Run[] }, nowS: number): Run[] {
  return s.recent
    .filter(r => nowS - r.tsS <= HISTORY_WINDOW_S)
    .sort((a, b) => b.tsS - a.tsS)
    .slice(0, HISTORY_MAX)
}

// ---------- notifications ----------

function elapsedOf(w: Worker, nowS: number): number | null {
  if (w.state === 'running') return w.startedAt !== null ? nowS - w.startedAt : w.elapsedS
  return w.durationS ?? w.elapsedS
}

function exitText(w: Worker): string {
  if (w.state === 'dead') return 'dead'
  return w.rc === null ? 'exited' : `exit ${w.rc}`
}

/**
 * Compare two consecutive snapshots. An event is a worker that was running in `prev` and has
 * stopped in `next` (same ask). A worker that vanished, or whose ask was replaced, gives none.
 */
export function diffSnapshots(prev: Snapshot | null, next: Snapshot, nowS: number): { events: ExitEvent[] } {
  const events: ExitEvent[] = []
  if (prev === null || !prev.ok || !next.ok) return { events }
  const before = new Map<string, Worker>()
  for (const w of prev.workers) before.set(w.key, w)
  for (const w of next.workers) {
    const p = before.get(w.key)
    if (!p || p.state !== 'running' || w.state === 'running' || p.askId !== w.askId) continue
    const parts = [`harness: ${w.role} ${w.folder} ${exitText(w)}`]
    if (w.verify === 'pass' || w.verify === 'fail') parts.push(`verify ${w.verify}`)
    if (w.verdict) parts.push(w.verdict)
    const dur = w.durationS ?? (p.startedAt !== null ? nowS - p.startedAt : null)
    if (dur !== null) parts.push(formatDuration(dur))
    const failed = w.state === 'dead' || (w.rc !== null && w.rc !== 0) || w.verify === 'fail'
    events.push({ key: w.key, text: parts.join(' · '), notify: failed })
  }
  return { events }
}

// ---------- the band: one summary line ----------

export type Color = 'green' | 'red' | 'yellow' | 'blue'
/** A coloured piece of a drawn line (`dim`: the secondary text). */
export type Part = { text: string; color?: Color; dim?: boolean }
/** One line of the pane: plain text with a colour or dim/bold. */
export type Line = { text: string; color?: Color; dim?: boolean; bold?: boolean }

export const SHORT_ROLE: Record<string, string> = { implementer: 'impl', analyst: 'anl', reviewer: 'rev' }
export const HINT = '/workers'
const SEP = ' · '

const stepName = (s: Step): string => s.ko ?? s.text

/** One running worker in the band: short role, the `#N` tag of a work folder (dim), `step/total` when known. */
function workerItem(w: Worker): Part[] {
  const out: Part[] = [{ text: SHORT_ROLE[w.role] ?? w.role }]
  if (/^#\d+$/.test(w.folder)) out.push({ text: ` ${w.folder}`, dim: true })
  if (w.step !== null && w.steps.length > 0) out.push({ text: ` ${w.step}/${w.steps.length}` })
  return out
}

const joinGroups = (groups: Part[][]): Part[] => groups.flatMap((g, i) => (i === 0 ? g : [{ text: SEP }, ...g]))
const widthOf = (ps: readonly Part[]): number => width(ps.map(p => p.text).join(''))

/**
 * The band: one line, `● 3 running · impl #341 4/9 · anl 1/4 · /workers`, or `[]` while no worker runs
 * (finished runs live in the pane and the toasts). `workers` is selectWorkers' result. It shrinks to
 * `columns` cells in steps: the `/workers` hint goes first, then trailing workers fold into `+N`, then
 * only `● N running`, and last the end is cut with `…`.
 */
export function summaryLine(workers: readonly Worker[], columns: number): Part[] {
  const n = workers.length
  if (n === 0) return []
  const hint: Part[] = [{ text: HINT, dim: true }]
  const head: Part[] = [{ text: '●', color: 'blue' }, { text: ` ${n} running` }]
  const items = workers.map(workerItem)
  const forms: Part[][] = [joinGroups([head, ...items, hint]), joinGroups([head, ...items])]
  for (let k = n - 1; k >= 1; k--) {
    const shown = items.slice(0, k)
    const last = shown[k - 1] as Part[]
    shown[k - 1] = [...last, { text: ` +${n - k}` }]
    forms.push(joinGroups([head, ...shown]))
  }
  forms.push(head)
  const fit = forms.find(f => widthOf(f) <= columns)
  if (fit) return fit
  return [{ text: truncate((forms[forms.length - 1] as Part[]).map(p => p.text).join(''), columns) }]
}

// ---------- the /workers pane ----------

export const PANE_ITEMS_MAX = 9 // the digits 1-9

function glyphOf(w: Worker): { g: string; color?: Color } {
  return w.state === 'running' ? { g: '●', color: 'blue' } : w.state === 'exited' && w.rc === 0 ? { g: '✓', color: 'green' } : { g: '✗', color: 'red' }
}

const runExit = (r: Run): string => [r.exit === null ? 'exit ?' : `exit ${r.exit}`, ...(r.verify ? [`verify ${r.verify}`] : [])].join(SEP)

/** `<step>/<n> <name>` of a running worker, else `→ <now>`, else nothing. */
function middle(w: Worker): string {
  if (w.step !== null) {
    const s = w.steps.find(x => x.n === w.step)
    if (s) return `${w.step}/${w.steps.length} ${stepName(s)}`
  }
  return w.now ? `→ ${w.now}` : ''
}

export type ListItem = { key: string; n: number; label: string; recent: boolean }
export type PaneList = { items: ListItem[]; more: number; running: number; recent: number }

/**
 * The list view: the running workers (as selectWorkers orders them), then the recent runs (selectHistory),
 * numbered from 1, at most 9. `more` counts what the 9 left out. A label is cut to `columns` less the
 * `1: ` the hotkey button puts in front.
 */
export function paneList(workers: readonly Worker[], history: readonly Run[], nowS: number, columns: number): PaneList {
  const cols = Math.max(10, columns - 3)
  const all: Omit<ListItem, 'n'>[] = [
    ...workers.map(w => {
      const dur = elapsedOf(w, nowS)
      const parts = [dur === null ? null : formatDuration(dur), middle(w) || null].filter((x): x is string => x !== null)
      return { key: w.key, recent: false, label: `● ${w.role} ${w.folder}${parts.length > 0 ? ` · ${parts.join(SEP)}` : ''}` }
    }),
    ...history.map(r => ({
      key: r.key,
      recent: true,
      label: `${r.exit === 0 ? '✓' : '✗'} ${r.agent} ${r.folder}${r.durS === null ? '' : ` · ${formatDuration(r.durS)}`} · ${runExit(r)}`,
    })),
  ]
  const items = all.slice(0, PANE_ITEMS_MAX).map((it, i) => ({ ...it, n: i + 1, label: truncate(it.label, cols) }))
  return { items, more: all.length - items.length, running: workers.length, recent: history.length }
}

/**
 * The step lines of a running worker: `✓` done, `▸` the current one, `·` pending. `cur`: the current number or null.
 * `act` (a running worker's current action) goes right after the last wrapped line of the current step.
 */
function stepLines(steps: readonly Step[], cur: number | null, cols: number, act: Line | null = null): Line[] {
  return steps.flatMap(s => {
    const done = cur !== null && s.n < cur
    const isCur = s.n === cur
    const sym = done ? '✓' : isCur ? '▸' : '·'
    const own = wrapCells(`${sym} ${s.n} ${stepName(s)}`, cols, 4).map(text => ({ text, color: done ? 'green' : undefined, dim: !done && !isCur, bold: isCur }) as Line)
    return isCur && act ? [...own, { ...act, text: `  ${act.text}` }] : own
  })
}

/**
 * The detail view of the running worker or recent run named `key`; `null` when it is no longer listed
 * (the pane then falls back to the list). Lines: header, `지시`, every step, then for a running worker the
 * current action; for a finished run the last marker, and its end state with exit code and verify result.
 */
export function paneDetail(key: string | null, workers: readonly Worker[], history: readonly Run[], nowS: number, columns: number): Line[] | null {
  if (key === null) return null
  const cols = Math.max(10, columns)
  const w = workers.find(x => x.key === key)
  if (w) {
    const dur = elapsedOf(w, nowS)
    const g = glyphOf(w)
    const lines: Line[] = [{ text: truncate(`${g.g} ${w.role} ${w.folder}${dur === null ? '' : ` · ${formatDuration(dur)}`}`, cols), color: g.color, bold: true }]
    if (w.titleKo) lines.push(...wrapCells(`지시: ${w.titleKo}`, cols, 4).map(text => ({ text })))
    const cur = w.step !== null && w.steps.some(s => s.n === w.step) ? w.step : null
    const act: Line | null = w.now ? { text: truncate(`→ ${w.now}`, cols - 2), dim: true } : null
    lines.push(...stepLines(w.steps, cur, cols, cur === null ? null : act))
    if (act && cur === null) lines.push(act)
    return lines
  }
  const r = history.find(x => x.key === key)
  if (!r) return null
  const ok = r.exit === 0
  const lines: Line[] = [{ text: truncate(`${ok ? '✓' : '✗'} ${r.agent} ${r.folder}${r.durS === null ? '' : ` · ${formatDuration(r.durS)}`}`, cols), color: ok ? 'green' : 'red', bold: true }]
  if (r.titleKo) lines.push(...wrapCells(`지시: ${r.titleKo}`, cols, 4).map(text => ({ text })))
  // A finished run draws no ✓/▸/· marks (they read as a run still going); its last STEP marker is named as past.
  lines.push(...r.steps.flatMap(s => wrapCells(`${s.n} ${stepName(s)}`, cols - 2, 2).map(text => ({ text: `  ${text}`, dim: true }) as Line)))
  if (r.step !== null) lines.push({ text: truncate(`마지막 단계 표시: ${r.step}`, cols), dim: true })
  lines.push({ text: truncate(`${ok ? 'done' : 'failed'}${SEP}${runExit(r)}`, cols), color: ok ? 'green' : 'red' })
  return lines
}

/** A stored selection as a key: the host keeps atoms across a reload, so any value of another shape is none. */
export const asSelected = (v: unknown): string | null => (typeof v === 'string' && v !== '' ? v : null)

/** `sel` while it still names a listed worker or run, else null (the pane is back on the list). */
export function pruneSelected(sel: unknown, workers: readonly Worker[], history: readonly Run[]): string | null {
  const k = asSelected(sel)
  return k !== null && (workers.some(w => w.key === k) || history.some(r => r.key === k)) ? k : null
}

export function failureLine(reason: string, columns: number): Line {
  return { text: truncate(`harness-workers: ${clean(reason)}`, Math.max(10, columns)), dim: true }
}

// ---------- the poll loop's decisions (kept pure: register.tsx only calls these) ----------

/**
 * What the loop does when `session.end` fires, by `SessionEndReason` (types of Claude Code 2.1.332:
 * `'clear' | 'resume' | 'logout' | 'prompt_input_exit' | 'other'`):
 * - `retire`: the process ends (`prompt_input_exit` /exit, ctrl+c; `logout`; `other` -p finish or a signal).
 * - `continue`: the process goes on under a new session id and no `session.start` fires (`clear`, `resume`),
 *   so the loop keeps running and its state stays: the pane selection survives, and the snapshot
 *   survives so an old exit is not toasted again.
 * An unknown future reason continues: a timer of a process that is ending dies with it anyway.
 */
export function sessionEndAction(reason: string): 'retire' | 'continue' {
  return reason === 'prompt_input_exit' || reason === 'logout' || reason === 'other' ? 'retire' : 'continue'
}

/** The snapshot of one finished `harness status` run: the process result, or a reason string. */
export function snapshotOf(out: { exitCode: number; stdout: string } | string): Snapshot {
  if (typeof out === 'string') return { ok: false, reason: out }
  if (out.exitCode !== 0) return { ok: false, reason: `harness status failed (rc ${out.exitCode})` }
  return parseStatus(out.stdout)
}

/** The snapshot for a stage of the poll that threw: shown as the dim `harness-workers: <reason>` row. */
export function failureSnapshot(stage: string, err: unknown): Snapshot {
  const msg = err instanceof Error ? err.message : String(err)
  return { ok: false, reason: `${stage} failed${msg ? `: ${msg}` : ''}` }
}

/**
 * The harness root for a session cwd: the nearest dir at or above `cwd` with `.harness/asks`, searched
 * up to the dir holding `.git` inclusive; outside git only `cwd` counts. Same search as lib/harness-root.sh
 * with two differences: it walks the logical cwd (the shell version resolves `pwd -P` first, so a symlinked
 * cwd can find a different root) and `exists` only checks existence (the shell version tests `-d`).
 * `$.fs.stat(path, { resolve: true })` could close both, but costs a call per level; not used.
 * `exists` is the host's `$.fs.exists`. The walk is bounded and stops at the filesystem root.
 */
export async function findHarnessRoot(cwd: string, exists: (path: string) => Promise<boolean>, maxDepth = 64): Promise<string | null> {
  if (!cwd.startsWith('/')) return null
  const parts = cwd.split('/').filter(Boolean)
  let hit: string | null = null
  for (let i = 0; i <= Math.min(parts.length, maxDepth); i++) {
    const d = '/' + parts.slice(0, parts.length - i).join('/')
    const dir = d === '//' ? '/' : d
    const base = dir === '/' ? '' : dir
    if (hit === null && (await exists(`${base}/.harness/asks`))) hit = dir
    if (await exists(`${base}/.git`)) return hit
  }
  return (await exists(`${cwd.replace(/\/+$/, '')}/.harness/asks`)) ? cwd : null
}

