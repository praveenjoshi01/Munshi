// Shows the shortcuts next to text that was just selected with the mouse.
import { screen } from 'electron'
import { type Gesture, watchGestures } from '../core/gesture'
import { isFullScreen, placeHint } from '../core/place'
import type { Hint } from '../shared'
import { logError } from './log'
import { doubleClickTime, frontWindowAndCaret, hasSelection, isOwnWindow, readMouse } from './win32'
import { HINT, hideHint, isCardOpen, showHint } from './windows'

// Windows rounds this up to 47.
const EVERY_MS = 45

let timer: NodeJS.Timeout | undefined
let hint: Hint[] = []
let current = 0

/** Watches the mouse while there are shortcuts to show. With none, it does nothing at all. */
export function watchSelections(shortcuts: Hint[]): void {
  hint = shortcuts
  if ((timer !== undefined) === shortcuts.length > 0) return
  if (!shortcuts.length) return stop()
  try {
    const step = watchGestures(doubleClickTime())
    timer = setInterval(() => {
      try {
        const answer = step(readMouse())
        if (!answer) return
        const id = ++current
        if (answer === 'hide') hideHint()
        else show(answer, id).catch(fail)
      } catch (e) {
        fail(e)
      }
    }, EVERY_MS)
  } catch (e) {
    fail(e)
  }
}

function stop(): void {
  clearInterval(timer)
  timer = undefined
  current++
  hideHint()
}

/** The shortcuts work without the hint, so it only goes away, until Munshi is ready the next time. */
function fail(e: unknown): void {
  logError('hint', e)
  stop()
}

async function show(gesture: Gesture, id: number): Promise<void> {
  const front = frontWindowAndCaret()
  if (!front || isCardOpen() || isOwnWindow()) return
  const window = screen.screenToDipRect(null, front.window)
  const end = screen.screenToDipPoint(gesture.end)
  const { bounds, workArea } = screen.getDisplayNearestPoint(end)
  if (isFullScreen(window, bounds, front.maximized)) return
  if ((await hasSelection()) === false || id !== current) return

  const start = screen.screenToDipPoint(gesture.start)
  const caret = front.caret && screen.screenToDipRect(null, front.caret)
  const at = placeHint(workArea, { ...gesture, start, end }, caret, HINT)
  if (at) showHint({ ...at, ...HINT }, hint)
}
