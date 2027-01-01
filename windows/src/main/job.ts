// The text being worked on, from the shortcut until it is inserted or dropped. There is one at a time.
import { globalShortcut } from 'electron'
import { messageOf } from '../core/error'
import type { Mode } from '../core/refinement'
import type { Tone } from '../core/tones'
import { engineState, refine } from './engine'
import { log } from './log'
import { copySelection, type Inserted, type Selection } from './selection'
import { askBeforeInserting } from './store'
import { closePill, placeCard, showPill } from './windows'

const KEYS = {
  insert: { accelerator: 'Control+Alt+Enter', keys: 'Ctrl+Alt+Enter' },
  discard: { accelerator: 'Control+Alt+X', keys: 'Ctrl+Alt+X' },
}

const NOTES: Record<Exclude<Inserted, 'inserted'>, string> = {
  'window-closed': 'The window with your text was closed. Press Ctrl+V to paste the result somewhere else.',
  'not-in-front': 'You moved to another window. Go back to your text and press Ctrl+V to paste the result.',
}

interface Run {
  tone: Tone
  startedAt: number
  abort: AbortController
}

interface Job {
  mode: Mode
  selection?: Selection
  ask: boolean
  /** The feeling of the text on show. */
  tone: Tone
  results: Map<Tone, string>
  /** The request to the model that is going on now. */
  run?: Run
  inserting: boolean
  error?: string
}

let job: Job | undefined
let listener = { changed: (): void => {}, finished: (_error?: string): void => {} }

/** `finished` gets the reason when a text could not be made or inserted. */
export const listenToJob = (to: typeof listener): void => void (listener = to)

export const hasJob = (): boolean => job !== undefined

/** True while the model or the insertion is busy, not while the user is reading the result. */
export const isWorking = (): boolean => job !== undefined && (job.run !== undefined || job.inserting)

const newRun = (tone: Tone): Run => ({ tone, startedAt: Date.now(), abort: new AbortController() })

export async function startJob(mode: Mode): Promise<void> {
  if (job?.inserting) return
  if (job && !job.results.size) return showJob(true)
  discardJob()

  const run = newRun('original')
  const current: Job = { mode, ask: askBeforeInserting(), tone: 'original', results: new Map(), run, inserting: false }
  job = current
  placeCard()
  // Before anything else, so that the key press is answered at once.
  changed()
  try {
    log(`${mode}: started`)
    current.selection = await copySelection()
    if (job !== current) return
    const result = await refine(current.selection.text, mode, 'original', run.abort.signal)
    if (job !== current) return
    current.results.set('original', result)
    log(`${mode}: result ready`)
    current.run = undefined
    if (!current.ask) return await insertJob()
    for (const [name, { accelerator }] of Object.entries(KEYS)) {
      globalShortcut.register(accelerator, name === 'insert' ? () => void insertJob() : discardJob)
    }
    changed()
  } catch (e) {
    if (job === current) fail(e)
  }
}

export async function chooseTone(tone: Tone): Promise<void> {
  const current = job
  if (!current?.selection || !current.results.size || current.inserting || current.run?.tone === tone) return
  current.run?.abort.abort()
  current.run = undefined
  current.error = undefined
  if (current.results.has(tone)) {
    current.tone = tone
    return changed()
  }

  const run = newRun(tone)
  current.run = run
  changed()
  // Another feeling, or the end of the job, may have taken over while the model was working.
  const stale = (): boolean => job !== current || current.run !== run
  try {
    const result = await refine(current.selection.text, current.mode, tone, run.abort.signal)
    if (stale()) return
    current.results.set(tone, result)
    current.tone = tone
  } catch (e) {
    if (stale()) return
    current.error = messageOf(e)
  }
  current.run = undefined
  changed()
}

export async function insertJob(): Promise<void> {
  const current = job
  const text = current?.results.get(current.tone)
  if (!current?.selection || text === undefined || current.run || current.inserting) return
  current.inserting = true
  releaseKeys()
  closePill()
  listener.changed()
  try {
    const inserted = await current.selection.insert(text, current.ask)
    log(`insert: ${inserted}`)
    job = undefined
    if (inserted === 'inserted') showPill({ kind: 'done', mode: current.mode })
    else showPill({ kind: 'note', message: NOTES[inserted] })
    listener.finished()
  } catch (e) {
    fail(e)
  }
}

/** Drops the text and changes nothing. Also stops the model. */
export function discardJob(): void {
  if (!job || job.inserting) return
  job.run?.abort.abort()
  job = undefined
  releaseKeys()
  closePill()
  listener.changed()
}

/** Shows how far the job is. `again`: the shortcut was pressed while the first result is still being made. */
export function showJob(again = false): void {
  if (!job || job.inserting) return
  const { mode, ask, tone, run, error } = job
  const text = job.results.get(tone)
  const running = run && { tone: run.tone, startedAt: run.startedAt, loading: engineState() !== 'ready' }
  if (text !== undefined) {
    const keys = (name: keyof typeof KEYS): string | undefined =>
      globalShortcut.isRegistered(KEYS[name].accelerator) ? KEYS[name].keys : undefined
    showPill({ kind: 'preview', mode, tone, text, running, error, insertKeys: keys('insert'), discardKeys: keys('discard') })
  } else if (running) {
    showPill({ kind: 'working', mode, ask, loading: running.loading, startedAt: running.startedAt, again })
  }
}

function changed(): void {
  showJob()
  listener.changed()
}

function fail(e: unknown): void {
  const message = messageOf(e)
  // Not the reason: it can come from the model.
  log(job?.inserting ? 'insert: failed' : job?.selection ? 'model: failed' : 'copy: failed')
  job = undefined
  showPill({ kind: 'error', message })
  listener.finished(message)
}

function releaseKeys(): void {
  for (const { accelerator } of Object.values(KEYS)) globalShortcut.unregister(accelerator)
}
