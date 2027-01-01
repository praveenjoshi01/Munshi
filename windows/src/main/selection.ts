// Reads and replaces the selected text in whatever app is in front, through the clipboard. What the
// user had on the clipboard is put back each time.
import { setTimeout as sleep } from 'node:timers/promises'
import { MunshiError } from '../core/error'
import { clipboardSequence, readAll, readText, writeAll, writeText } from './clipboard'
import { bringToFront, foregroundWindow, modifiersHeld, pressCtrl, windowExists } from './win32'

/** When the text could not be inserted, it is on the clipboard instead, and this says why. */
export type Inserted = 'inserted' | 'window-closed' | 'not-in-front'

export interface Selection {
  text: string
  /**
   * Pastes over the selection, in its own window and never in another one.
   * `goBack` brings that window to the front first when the user has moved to another.
   */
  insert(text: string, goBack: boolean): Promise<Inserted>
}

// One at a time: a second one would take the first one's text for what the user had on the clipboard.
let last: Promise<unknown> = Promise.resolve()
function inTurn<T>(work: () => Promise<T>): Promise<T> {
  const result = last.then(work)
  last = result.catch(() => {})
  return result
}

export const copySelection = (): Promise<Selection> =>
  inTurn(async () => {
    await modifiersReleased()
    const window = foregroundWindow()
    const previous = await readAll()
    const copied = await copy()
    if (copied !== undefined) await writeAll(previous)
    if (!copied?.trim()) throw new MunshiError('No text was selected.')

    // The model works with plain newlines; the app gets back the kind it uses.
    const crlf = copied.includes('\r\n')
    return {
      text: copied.replace(/\r\n/g, '\n'),
      insert: (text, goBack) => inTurn(() => insert(window, crlf ? text.replace(/\r?\n/g, '\r\n') : text, goBack)),
    }
  })

async function insert(window: number, text: string, goBack: boolean): Promise<Inserted> {
  const inFront = (): boolean => foregroundWindow() === window
  await modifiersReleased()
  if (!inFront() && goBack && windowExists(window)) {
    bringToFront(window)
    // The app then puts the cursor back in the text, which takes it a moment.
    if (await until(inFront, 2000)) await sleep(150)
  }

  const previous = await readAll()
  await writeText(text)
  // Checked last, right before the key press.
  if (!inFront()) return windowExists(window) ? 'not-in-front' : 'window-closed'
  pressCtrl('V')
  // The app reads the clipboard a moment after the key press.
  await sleep(500)
  await writeAll(previous)
  return 'inserted'
}

/** Presses Ctrl+C. Undefined when the app copied nothing. */
async function copy(): Promise<string | undefined> {
  const before = clipboardSequence()
  pressCtrl('C')
  return (await until(() => clipboardSequence() !== before, 1000)) ? readText() : undefined
}

/** The shortcut's own Ctrl+Alt would turn Ctrl+C into Ctrl+Alt+C, so wait until they are let go. */
const modifiersReleased = (): Promise<boolean> => until(() => !modifiersHeld(), 2000)

async function until(done: () => boolean, timeoutMs: number): Promise<boolean> {
  const deadline = Date.now() + timeoutMs
  while (!done()) {
    if (Date.now() >= deadline) return false
    await sleep(20)
  }
  return true
}
