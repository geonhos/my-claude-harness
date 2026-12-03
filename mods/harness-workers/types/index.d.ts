// Data types of the harness-workers mod and its `$.state` contract.
// The document it parses is `harness status --json --all`, version 1 (docs/reference.md).

/** `ko` is the Korean step name the brief gave (`[ko: …]`), else null. */
export type Step = { n: number; text: string; ko: string | null }

export type WorkerState = 'running' | 'exited' | 'dead'

/** One worker, reduced to the fields the display reads (hooks/fields.txt lists their source paths). */
export type Worker = {
  /** `<folder path>|<role>`: identifies a worker across polls */
  key: string
  role: string
  state: WorkerState
  /** `#<lane>`, `main`, the branch, or the folder's base name */
  folder: string
  askId: string | null
  startedAt: number | null
  elapsedS: number | null
  turns: number | null
  ctx: number | null
  now: string | null
  /** the brief's `Title-ko:` line, else null */
  titleKo: string | null
  steps: Step[]
  step: number | null
  verify: string | null
  rc: number | null
  verdict: string | null
  durationS: number | null
}

/** One finished run from the document's top-level `recent` array (hooks/fields.txt lists its source paths). */
export type Run = {
  /** `<ts>|<agent>|<folder>` with the document's own ts text: identifies a run across polls */
  key: string
  /** epoch seconds of `ts` */
  tsS: number
  agent: string
  /** as `recent` gives it (`main`, `#<lane>`): never matched against a running worker's folder */
  folder: string
  exit: number | null
  verify: string | null
  durS: number | null
  /** the brief's `Title-ko:` line, else null (also null for a run recorded before it existed) */
  titleKo: string | null
  /** `[]` for a run recorded before steps existed */
  steps: Step[]
  /** the last STEP marker of the ended run (not a current step), null when unknown */
  step: number | null
}

export type Snapshot = { ok: true; workers: Worker[]; recent: Run[]; generatedAt: number | null } | { ok: false; reason: string }

declare module 'claude-code' {
  interface PluginState {
    'harness-workers': {
      snapshot: Snapshot | null
      /** epoch seconds, moved once a second while a worker runs so elapsed times redraw */
      now: number
      /** the worker or run open in the /workers pane's detail view, null on the list; never persisted */
      selected: string | null
    }
  }
}
