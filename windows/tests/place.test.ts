import { expect, test } from 'vitest'
import { choosePlace, isFullScreen, keepInside, left, MARGIN, placeHint, type Rect, textRect } from '../src/core/place'

const WIDTH = 376
const NEEDED = 400
const screen: Rect = { x: 0, y: 0, width: 1536, height: 816 }
const line = (right: number, y: number): Rect => ({ x: 0, y, width: right, height: 20 })

/** Where the card is when it is as high as it may get. */
function card(area: Rect, text: Rect | undefined): Rect {
  const place = choosePlace(area, text, WIDTH, NEEDED)
  const y = place.edge === 'top' ? area.y + MARGIN : area.y + area.height - MARGIN - place.maxHeight
  return { x: left(area, place.side, WIDTH), y, width: WIDTH, height: place.maxHeight }
}

const overlap = (a: Rect, b: Rect): boolean =>
  a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height

test('is on the right, in the half of the screen without the text', () => {
  expect(choosePlace(screen, undefined, WIDTH, NEEDED)).toEqual({ side: 'right', edge: 'bottom', maxHeight: 784 })
  expect(choosePlace(screen, line(500, 100), WIDTH, NEEDED)).toEqual({ side: 'right', edge: 'bottom', maxHeight: 784 })
  expect(choosePlace(screen, line(500, 700), WIDTH, NEEDED)).toEqual({ side: 'right', edge: 'top', maxHeight: 784 })
})

test('text up to the far right of a maximised window stays free', () => {
  expect(choosePlace(screen, line(1520, 100), WIDTH, NEEDED)).toMatchObject({ side: 'right', edge: 'bottom' })
  expect(choosePlace(screen, line(1520, 700), WIDTH, NEEDED)).toMatchObject({ side: 'right', edge: 'top' })
})

test('takes the left side when the right has no room above or below the text', () => {
  const window = { x: 700, y: 300, width: 800, height: 20 }
  expect(choosePlace(screen, { ...window, y: 390 }, WIDTH, NEEDED)).toMatchObject({ side: 'left', maxHeight: 784 })
})

test.each([
  ['100%', { x: 0, y: 0, width: 1920, height: 1032 }],
  ['a second screen on the left', { x: -1920, y: -200, width: 1920, height: 1040 }],
  ['a taskbar at the top', { x: 0, y: 48, width: 1536, height: 816 }],
  ['a taskbar on the right', { x: 0, y: 0, width: 1456, height: 864 }],
])('never leaves the screen or covers the text: %s', (_name, area) => {
  for (let y = area.y; y <= area.y + area.height - 20; y += 20) {
    for (const right of [200, 900, area.width]) {
      const text = { x: area.x, y, width: right, height: 20 }
      const at = card(area, text)
      expect(keepInside(area, at)).toEqual(at)
      const room = Math.max(y - area.y, area.y + area.height - y - 20) - 2 * MARGIN
      if (right < area.width || room >= NEEDED) expect(overlap(at, text)).toBe(false)
    }
  }
})

test('on a tiny screen the card stays usable', () => {
  const tiny = { x: 0, y: 0, width: 800, height: 420 }
  expect(choosePlace(tiny, line(790, 200), WIDTH, NEEDED)).toMatchObject({ side: 'right', maxHeight: 388 })
})

test('the text ends at the text cursor, or else at the mouse', () => {
  const window = { x: 100, y: 100, width: 800, height: 600 }
  const caret = { x: 500, y: 300, width: 1, height: 18 }
  expect(textRect(window, caret, { x: 0, y: 0 })).toEqual({ x: 100, y: 300, width: 401, height: 18 })
  expect(textRect(window, undefined, { x: 400, y: 200 })).toEqual({ x: 100, y: 188, width: 300, height: 24 })
  expect(textRect(window, { ...caret, x: 5000 }, { x: 400, y: 200 })).toMatchObject({ y: 188 })
  expect(textRect(window, undefined, { x: 5, y: 5 })).toBeUndefined()
})

test('a dragged card stays on the screen', () => {
  expect(keepInside(screen, { x: 5000, y: -50, width: 376, height: 300 })).toEqual({ x: 1160, y: 0, width: 376, height: 300 })
})

const HINT = { width: 316, height: 48 }
const at = (x: number, y: number) => ({ x, y })

test('the hint is just after a selection within a line, whichever way it was dragged', () => {
  const expected = { x: 512, y: 276 }
  expect(placeHint(screen, { start: at(200, 300), end: at(500, 300), clicks: 1 }, undefined, HINT)).toEqual(expected)
  expect(placeHint(screen, { start: at(500, 300), end: at(200, 300), clicks: 1 }, undefined, HINT)).toEqual(expected)
})

test('without room on the right the hint is below the line, or above it at the bottom', () => {
  expect(placeHint(screen, { start: at(900, 300), end: at(1500, 300), clicks: 1 }, undefined, HINT)).toEqual({ x: 1220, y: 324 })
  expect(placeHint(screen, { start: at(900, 790), end: at(1500, 790), clicks: 1 }, undefined, HINT)).toEqual({ x: 1220, y: 718 })
})

test('the hint is below or above several lines, on the side where the mouse is', () => {
  expect(placeHint(screen, { start: at(200, 300), end: at(500, 400), clicks: 1 }, undefined, HINT)).toEqual({ x: 512, y: 424 })
  expect(placeHint(screen, { start: at(500, 400), end: at(200, 300), clicks: 1 }, undefined, HINT)).toEqual({ x: 212, y: 228 })
  expect(placeHint(screen, { start: at(500, 40), end: at(200, 800), clicks: 1 }, undefined, HINT)).toBeUndefined()
})

test('the hint is below a word, and below a paragraph as far as the text cursor tells', () => {
  const click = { start: at(400, 300), end: at(400, 300) }
  expect(placeHint(screen, { ...click, clicks: 2 }, undefined, HINT)).toEqual({ x: 412, y: 324 })
  const caret = { x: 600, y: 360, width: 1, height: 20 }
  expect(placeHint(screen, { ...click, clicks: 3 }, caret, HINT)).toEqual({ x: 412, y: 404 })
})

test('the hint never leaves the screen or touches the lines that the mouse was on', () => {
  const wrong: unknown[] = []
  for (const area of [screen, { x: -1920, y: -200, width: 1920, height: 1040 }, { x: 48, y: 48, width: 752, height: 400 }]) {
    for (let sx = area.x; sx < area.x + area.width; sx += 90)
      for (let sy = area.y; sy < area.y + area.height; sy += 45)
        for (let ex = area.x; ex < area.x + area.width; ex += 90)
          for (let ey = area.y; ey < area.y + area.height; ey += 45) {
            const hint = placeHint(area, { start: at(sx, sy), end: at(ex, ey), clicks: 1 }, undefined, HINT)
            if (!hint) continue
            const box = { ...hint, ...HINT }
            const top = Math.min(sy, ey)
            const text = { x: Math.min(sx, ex), y: top, width: Math.abs(ex - sx), height: Math.abs(ey - sy) + 1 }
            const inside = keepInside(area, box)
            if (inside.x !== box.x || inside.y !== box.y || overlap(box, text)) wrong.push({ box, text })
          }
  }
  expect(wrong).toEqual([])
})

test('full screen is the whole screen, but not a maximised window', () => {
  const display = { x: 0, y: 0, width: 1536, height: 864 }
  expect(isFullScreen(display, display, false)).toBe(true)
  expect(isFullScreen({ x: -7, y: -7, width: 1550, height: 878 }, display, true)).toBe(false)
  expect(isFullScreen({ x: -7, y: -7, width: 1550, height: 830 }, display, false)).toBe(false)
})
