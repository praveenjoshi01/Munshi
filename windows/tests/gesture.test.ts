import { beforeEach, expect, test } from 'vitest'
import { type Gesture, type Sample, watchGestures } from '../src/core/gesture'

const STEP = 50
let step: (now: Sample) => Gesture | 'hide' | undefined
let now: Sample

/** The next moment, 50 ms later, with what has changed. */
function tick(change: Partial<Sample> = {}): Gesture | 'hide' | undefined {
  now = { ...now, pressed: false, time: now.time + STEP, ...change }
  return step(now)
}
/** What is answered within `ms`, and after how long. */
function wait(ms: number): { answer: Gesture | 'hide'; after: number } | undefined {
  for (let after = STEP; after <= ms; after += STEP) {
    const answer = tick()
    if (answer) return { answer, after }
  }
  return undefined
}
const press = (at: Partial<Sample> = {}) => tick({ down: true, pressed: true, lastInput: now.lastInput + 1, ...at })
const release = (at: Partial<Sample> = {}) => tick({ down: false, lastInput: now.lastInput + 1, ...at })
function drag(): void {
  press({ x: 100, y: 200 })
  tick({ x: 200, lastInput: now.lastInput + 1 })
  release({ x: 300 })
}

beforeEach(() => {
  step = watchGestures(500)
  now = { time: 1000, x: 100, y: 200, down: false, pressed: false, beam: true, window: 1, lastInput: 0, modifiers: () => false }
  step(now)
})

test('a drag over text is a selection, shown 300 ms after the button is up', () => {
  drag()
  expect(wait(1000)).toEqual({ answer: { start: { x: 100, y: 200 }, end: { x: 300, y: 200 }, clicks: 1 }, after: 300 })
  expect(wait(5000)).toBeUndefined()
})

test('a click, a shaky click and a drag without the text pointer are not', () => {
  press()
  release()
  expect(wait(1000)).toBeUndefined()
  press()
  release({ x: 104 })
  expect(wait(1000)).toBeUndefined()
  now.beam = false
  tick()
  drag()
  expect(wait(1000)).toBeUndefined()
})

test('only the pointer at the start of the drag counts', () => {
  press()
  tick({ x: 200, beam: false })
  release({ x: 300 })
  expect(wait(1000)?.answer).toMatchObject({ clicks: 1 })
})

test('two and three clicks are selections, two slow or distant ones are not', () => {
  for (const clicks of [1, 2]) {
    press()
    release()
    if (clicks === 2) expect(wait(300)?.answer).toMatchObject({ clicks: 2 })
  }
  expect(press({ time: now.time + 10 })).toBe('hide')
  release()
  expect(wait(1000)?.answer).toMatchObject({ clicks: 3 })

  wait(600)
  press()
  release()
  wait(600)
  press()
  release()
  expect(wait(1000)).toBeUndefined()
  press({ x: 400 })
  release()
  expect(wait(1000)).toBeUndefined()
})

test('clicks shorter than the time between two looks count', () => {
  tick({ pressed: true, lastInput: now.lastInput + 1 })
  tick({ pressed: true, lastInput: now.lastInput + 1 })
  expect(wait(1000)?.answer).toMatchObject({ clicks: 2 })
})

test('a button that is already down when it starts is ignored', () => {
  step = watchGestures(500)
  step({ ...now, down: true })
  tick({ down: true, x: 300 })
  release()
  expect(wait(1000)).toBeUndefined()
})

test.each<[string, () => unknown]>([
  ['a click', () => press()],
  ['another window in front', () => tick({ window: 2 })],
  ['a scroll or a key', () => tick({ lastInput: now.lastInput + 1 })],
])('%s hides it, or keeps it from showing', (_name, event) => {
  drag()
  expect(wait(1000)).toBeDefined()
  expect(event()).toBe('hide')
  tick({ down: false, window: 1 })
  wait(1000)

  drag()
  wait(200)
  expect(event()).toBeUndefined()
  expect(wait(1000)).toBeUndefined()
})

test('moving the mouse, or holding Ctrl for the shortcut, leaves it there', () => {
  drag()
  wait(1000)
  expect(tick({ x: 350, lastInput: now.lastInput + 1 })).toBeUndefined()
  expect(tick({ lastInput: now.lastInput + 1 })).toBeUndefined() // the input time of that movement, seen late
  wait(500)
  expect(tick({ lastInput: now.lastInput + 1, modifiers: () => true })).toBeUndefined()
})
