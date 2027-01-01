// Recognises from the mouse alone that the user has selected text, and how long the hint may stay.
// Munshi does not look at the text, the clipboard or the keys for this.
import type { Point } from './place'

/** The mouse at one moment. */
export interface Sample extends Point {
  /** In milliseconds. */
  time: number
  down: boolean
  /** The button went down since the last sample, even if it is up again. */
  pressed: boolean
  /** The pointer is the one for text. */
  beam: boolean
  /** The window in front. */
  window: number
  /** When Windows last got input of any kind. This is how a scroll shows. */
  lastInput: number
  /** Ctrl, Alt, Shift or the Windows key is held. */
  modifiers: () => boolean
}

export interface Gesture {
  start: Point
  end: Point
  clicks: number
}

const MOVED = 8
const SHOW_AFTER_MS = 300
/** A sample can see the movement just before or after its input time, so do not take that for a scroll. */
const STILL_MS = 150

const near = (a: Point, b: Point): boolean => Math.hypot(a.x - b.x, a.y - b.y) <= MOVED

/** Give it every sample. It answers with the selection to show the hint for, or with `hide`. */
export function watchGestures(doubleClickMs: number): (now: Sample) => Gesture | 'hide' | undefined {
  let before: Sample | undefined
  let press: (Point & { time: number; beam: boolean; clicks: number; held: boolean }) | undefined
  let waiting: { gesture: Gesture; since: number; window: number } | undefined
  let shownIn: number | undefined
  let movedAt = 0

  const release = (at: Sample, time: number): void => {
    if (!press) return
    press.held = false
    if (!press.beam || (press.clicks < 2 && near(press, at))) return
    const { x, y, clicks } = press
    waiting = { gesture: { start: { x, y }, end: { x: at.x, y: at.y }, clicks }, since: time, window: at.window }
  }

  return (now) => {
    const last = before
    before = now
    if (!last) return undefined
    if (now.x !== last.x || now.y !== last.y) movedAt = now.time

    const pressed = now.pressed || (now.down && !last.down)
    if (press?.held && (pressed || !now.down)) release(pressed ? last : now, now.time)
    if (pressed) {
      const again = press && now.time - press.time <= doubleClickMs && near(press, now)
      const beam = now.beam || (last.beam && near(last, now))
      press = { x: now.x, y: now.y, time: now.time, beam, clicks: again ? press!.clicks + 1 : 1, held: true }
      const wasShown = shownIn !== undefined
      waiting = undefined
      shownIn = undefined
      if (!now.down) release(now, now.time)
      return wasShown ? 'hide' : undefined
    }

    const window = waiting?.window ?? shownIn
    if (window === undefined) return undefined
    const scrolledOrTyped =
      now.lastInput !== last.lastInput && !last.down && now.time - movedAt > STILL_MS && !now.modifiers()
    if (now.window !== window || scrolledOrTyped) {
      const wasShown = shownIn !== undefined
      waiting = undefined
      shownIn = undefined
      return wasShown ? 'hide' : undefined
    }
    if (!waiting || now.time - waiting.since < SHOW_AFTER_MS) return undefined
    const { gesture } = waiting
    shownIn = window
    waiting = undefined
    return gesture
  }
}
