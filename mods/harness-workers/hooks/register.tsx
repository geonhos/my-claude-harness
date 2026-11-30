// harness-workers: worker progress above the prompt, read from `harness status --json --all`.
// Wiring only: parsing, selection, the summary line, the pane models and notification decisions live in ./model.ts.
// Draws only: nothing here writes a file or puts text into the conversation.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { Snapshot } from '../types'
import { anyRunning, asSelected, diffSnapshots, failureLine, failureSnapshot, findHarnessRoot, paneDetail, paneList, pruneSelected, selectHistory, selectWorkers, sessionEndAction, snapshotOf, summaryLine } from './model'

const FAST_MS = 3_000 // while a worker runs
const SLOW_MS = 30_000 // otherwise, and after a failed poll
const RUN_TIMEOUT_MS = 10_000
const PANE = 'harness-workers'

// Held by the host, so the state survives a hot reload of this file.
const snapshot = atom({ plugin: 'harness-workers', key: 'snapshot' } as const, null as Snapshot | null)
const now = atom({ plugin: 'harness-workers', key: 'now' } as const, 0)
const selected = atom({ plugin: 'harness-workers', key: 'selected' } as const, null as string | null) // the open detail view; not stored across sessions

const nowS = () => Math.floor(Date.now() / 1000)

type Dollar = EngineInterface

/** `harness` from PATH, else the install location of install.sh. */
async function runStatus($: Dollar, cwd: string): Promise<{ exitCode: number; stdout: string } | string> {
  const argv = ['status', '--json', '--all', '--recent', '3']
  const home = await $.env.get('HOME')
  const bins = ['harness', ...(home ? [`${home}/.local/bin/harness`] : [])]
  let last = 'harness status did not run'
  for (const bin of bins) {
    try {
      const r = await $.process.run([bin, ...argv], { timeoutMs: RUN_TIMEOUT_MS, cwd })
      return { exitCode: r.exitCode, stdout: r.stdout }
    } catch (err) {
      last = /still running|timed? ?out/i.test(String(err)) ? 'harness status timed out' : 'harness status did not run'
      if (last === 'harness status timed out') break
    }
  }
  return last
}

// One loop instance owns everything with a lifetime: its timers, its in-flight guard and its `dead`
// flag. `current` is the one live instance (or null), so after any sequence of session.start and
// session.end exactly one loop is alive, and a retired loop's late poll can neither reschedule nor
// start a clock. start() is idempotent: while a loop is alive it does nothing (each poll re-resolves
// the harness root, so a changed cwd needs no restart).
type Loop = { dead: boolean; isPolling: boolean; poller: Timer | null; clock: Timer | null }
let current: Loop | null = null

function retire(): void {
  const l = current
  current = null
  if (l === null) return
  l.dead = true
  l.poller?.cancel()
  l.clock?.cancel()
  l.poller = l.clock = null
}

// Start: a loop is claimed (`current`) and its gate runs as the loop's first step. The gate is "not a
// worker, and the cwd is in a harness checkout"; `harness status` runs in that root. A gate call that
// throws is a poll failure like any other: the dim row `harness-workers: start gate failed: <msg>` is
// drawn and the gate is retried at the slow interval, so a claimed loop is never left without a timer.
// HARNESS_ROLE=worker (or no root) releases the claim and is silent; if `env.get` itself fails, it is
// not assumed to be a worker.
async function start($: Dollar): Promise<void> {
  if (current !== null) return
  const me: Loop = { dead: false, isPolling: false, poller: null, clock: null }
  current = me // claimed before the first await: a second start() during the gate sees it

  const schedule = (ms: number, fn: () => Promise<void>) => {
    if (me.dead) return
    me.poller = $.clock.after(ms, () => void fn())
  }
  // A clock for the elapsed times, only while something runs.
  const syncClock = (isRunning: boolean) => {
    if (me.dead) return
    if (isRunning && me.clock === null) {
      me.clock = $.clock.every(1000, () => void update($, now, () => Date.now()).catch(() => {}))
    } else if (!isRunning && me.clock !== null) {
      me.clock.cancel()
      me.clock = null
    }
  }
  // One poll. Every stage that can throw is caught and shown as the dim `harness-workers: <reason>` row,
  // and the next poll is scheduled in `finally`, so the loop never dies silently. After every await a
  // retired loop (`me.dead`) returns without drawing, toasting, writing, starting a clock or rescheduling.
  const poll = async (): Promise<void> => {
    if (me.dead || me.isPolling) return
    me.isPolling = true
    let running = false
    try {
      let fresh: Snapshot | null // null: not in a harness checkout (no band)
      try {
        // The gate again: the cwd can change with a new session id (/clear, resume); no root, no band.
        const dir = await findHarnessRoot(await $.session.cwd(), p => $.fs.exists(p))
        fresh = dir === null ? null : snapshotOf(await runStatus($, dir))
      } catch (err) {
        fresh = failureSnapshot('harness status', err)
      }
      if (me.dead) return
      const t = nowS()
      try {
        if (fresh?.ok) {
          const prev = await read($, snapshot)
          if (me.dead) return
          const d = diffSnapshots(prev, fresh, t)
          for (const ev of d.events) {
            try {
              $.ui.toast(ev.text)
              if (ev.notify) void $.ui.notify(ev.text, { title: 'harness-workers', key: `harness-workers:${ev.key}` }).catch(() => {})
            } catch (err) {
              fresh = failureSnapshot('toast', err)
              break
            }
          }
        }
      } catch (err) {
        fresh = failureSnapshot('read', err)
      }
      if (me.dead) return
      try {
        await update($, snapshot, () => fresh)
        if (me.dead) return
        if (fresh?.ok) {
          // a detail view whose worker or run is no longer listed falls back to the list
          const listed = selectWorkers(fresh)
          const hist = selectHistory(fresh, t)
          await update($, selected, old => pruneSelected(old, listed, hist))
          if (me.dead) return
        }
        await update($, now, () => Date.now())
      } catch (err) {
        // the failure row cannot be stored either: nothing left to show it with
      }
      running = fresh !== null && fresh.ok && anyRunning(fresh)
    } catch (err) {
      // unreachable by design; the finally below still reschedules
    } finally {
      me.isPolling = false
      try {
        syncClock(running)
      } catch (err) {
        // a clock that cannot start must not stop the poll
      }
      schedule(running ? FAST_MS : SLOW_MS, poll)
    }
  }
  let gateFailed = false
  const gate = async (): Promise<void> => {
    let root: string | null
    try {
      const isWorker = (await $.env.get('HARNESS_ROLE')) === 'worker'
      root = isWorker ? null : await findHarnessRoot(await $.session.cwd(), p => $.fs.exists(p))
    } catch (err) {
      if (me.dead) return
      gateFailed = true
      try {
        await update($, snapshot, () => failureSnapshot('start gate', err))
      } catch (e) {
        // nothing left to show it with; the retry below still runs
      }
      schedule(SLOW_MS, gate)
      return
    }
    if (me.dead) return // retired while the gate ran
    if (root === null) {
      current = null // not a harness conductor: no polling; a later session.end may try again
      if (gateFailed) await update($, snapshot, () => null).catch(() => {}) // take the failure row away
      return
    }
    void poll()
  }
  void gate()
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const r = await next(e)
    await $.command.register({ name: 'workers', description: 'Show the running harness workers and recent runs in a pane' }).catch(() => {}) // a built-in's name is refused (registering a name again replaces it): the band still works
    await start($)
    return r
  })

  // `/workers` opens the pane on the list; again, it closes it. Nothing goes into the conversation.
  on('command.run', { command: 'workers' }, async $ => {
    if ((await $.ui.panes()).some(p => p.id === PANE)) {
      await $.ui.close({ id: PANE })
      return {}
    }
    await update($, selected, () => null)
    await $.ui.open({ id: PANE, title: 'Harness workers', focus: true })
    return {}
  })

  // The process ends: retire the loop. /clear and resume go on under a new session id and fire no
  // session.start, so the loop keeps running (or starts, if the gate failed before); see sessionEndAction.
  on('session.end', async ($, e, next) => {
    if (sessionEndAction(e.reason) === 'retire') retire()
    else await start($) // no-op while a loop is alive; starts one if the gate failed before
    return next(e)
  })

  // The band: one line, no buttons. The detail lives in the pane (`/workers`).
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const snap = await read($, snapshot)
    if (snap === null || e.props.hasSurvey || e.props.maxRows <= 0) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const columns = Math.max(10, e.props.bodyColumns)

    if (!snap.ok) {
      const f = failureLine(snap.reason, columns)
      return (
        <Box>
          <Text dimColor>{f.text}</Text>
        </Box>
      )
    }
    await read($, now) // redraw on the clock tick
    const parts = summaryLine(selectWorkers(snap), selectHistory(snap, nowS()), columns)
    if (parts.length === 0) return next(e)
    return (
      <Box>
        <Text wrap="truncate-end">
          {parts.map(p => (
            <Text color={p.color} dimColor={p.dim}>
              {p.text}
            </Text>
          ))}
        </Text>
      </Box>
    )
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const close = <Button key="close" label="Close" hotkey="q" role="dismiss" onPress={() => $.ui.close({ id: PANE })} />
    const snap = await read($, snapshot)
    await read($, now) // redraw on the clock tick
    const columns = Math.max(10, e.props.bodyColumns - 2)
    if (snap === null || !snap.ok) {
      return (
        <Box flexDirection="column">
          <Text dimColor>{snap === null ? 'No harness data: not in a harness checkout, or not polled yet.' : failureLine(snap.reason, columns).text}</Text>
          {close}
        </Box>
      )
    }
    const t = nowS()
    const workers = selectWorkers(snap)
    const history = selectHistory(snap, t)
    const detail = paneDetail(asSelected(await read($, selected)), workers, history, t, columns)
    if (detail !== null) {
      return (
        <Box flexDirection="column">
          {detail.map(l => (
            <Text color={l.color} dimColor={l.dim} bold={l.bold}>
              {l.text}
            </Text>
          ))}
          <Box flexDirection="row" gap={1}>
            <Button key="back" label="Back" hotkey="b" variant="primary" onPress={() => update($, selected, () => null)} />
            {close}
          </Box>
        </Box>
      )
    }
    const list = paneList(workers, history, t, columns)
    return (
      <Box flexDirection="column">
        <Text bold>{`${list.running} running · ${list.recent} recent`}</Text>
        {list.items.length === 0 && <Text dimColor>No running worker and no run in the last 2 hours.</Text>}
        {list.items.map(it => (
          <Button key={`item-${it.key}`} plain hotkey={String(it.n)} dimColor={it.recent} label={it.label} onPress={() => update($, selected, () => it.key)} />
        ))}
        {list.more > 0 && <Text dimColor>{`… ${list.more} more`}</Text>}
        {close}
      </Box>
    )
  })
}
