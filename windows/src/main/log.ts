// A small log of what happened, to find faults with: munshi.log in Munshi's folder. It holds events
// only, never the user's text, and nothing sends it anywhere.
import { appendFileSync, mkdirSync, renameSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { homeDir } from './store'

const MAX_BYTES = 200_000

export function log(event: string): void {
  const file = join(homeDir(), 'munshi.log')
  try {
    mkdirSync(homeDir(), { recursive: true })
    if ((statSync(file, { throwIfNoEntry: false })?.size ?? 0) > MAX_BYTES) renameSync(file, `${file}.old`)
    appendFileSync(file, `${new Date().toISOString()} ${event}\n`)
  } catch {
    // Munshi works without its log.
  }
}

/** Only where it happened: the message of an error can quote the text that caused it. */
export function logError(what: string, e: unknown): void {
  const frames = e instanceof Error ? (e.stack ?? '').split('\n').filter((line) => /^\s+at /.test(line)) : []
  log([`${what}: ${e instanceof Error ? e.name : typeof e}`, ...frames.slice(0, 6)].join('\n'))
}
