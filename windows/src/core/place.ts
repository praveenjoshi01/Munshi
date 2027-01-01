// Where the card goes, so that it does not cover the text the user is working on.

export interface Point {
  x: number
  y: number
}

export interface Rect extends Point {
  width: number
  height: number
}

export interface Place {
  side: 'right' | 'left'
  /** The edge of the screen it stays at when its height changes. */
  edge: 'top' | 'bottom'
  /** How high it can get without covering the text. */
  maxHeight: number
}

export const MARGIN = 16

/**
 * What is known of where the text is: from the left of its window to the text cursor, or else to the
 * mouse, on that line. Windows does not say where the rest of a selection is.
 */
export function textRect(window: Rect, caret: Rect | undefined, mouse: Point): Rect | undefined {
  const inside = (p: Point): boolean =>
    p.x >= window.x && p.x <= window.x + window.width && p.y >= window.y && p.y <= window.y + window.height
  const end = caret && inside(caret) ? caret : { x: mouse.x, y: mouse.y - 12, width: 0, height: 24 }
  if (!inside(end)) return undefined
  return { x: window.x, y: end.y, width: end.x + end.width - window.x, height: end.height }
}

/**
 * On the right, in the half of the screen where the text is not. `needed` is the height with which
 * everything in the card can be used. The left side is only for when the right has no room.
 */
export function choosePlace(area: Rect, text: Rect | undefined, width: number, needed: number): Place {
  const full = area.height - 2 * MARGIN
  if (!text) return { side: 'right', edge: 'bottom', maxHeight: full }

  const above = text.y - area.y - 2 * MARGIN
  const below = area.y + area.height - (text.y + text.height) - 2 * MARGIN
  const edges = below >= above ? (['bottom', 'top'] as const) : (['top', 'bottom'] as const)
  const places = (['right', 'left'] as const).flatMap((side) =>
    edges.map((edge): Place => {
      const x = left(area, side, width)
      const beside = x >= text.x + text.width + MARGIN || x + width + MARGIN <= text.x
      return { side, edge, maxHeight: beside ? full : Math.min(full, edge === 'top' ? above : below) }
    }),
  )
  const fitting = places.find((place) => place.maxHeight >= needed)
  // On a tiny screen something has to give, and the buttons must stay in reach.
  return fitting ?? { ...places[0], maxHeight: Math.min(full, needed) }
}

export const left = (area: Rect, side: Place['side'], width: number): number =>
  side === 'right' ? area.x + area.width - width - MARGIN : area.x + MARGIN

/** Keeps something the user dragged on the screen. */
export const keepInside = (area: Rect, { x, y, width, height }: Rect): Rect => ({
  x: Math.max(area.x, Math.min(x, area.x + area.width - width)),
  y: Math.max(area.y, Math.min(y, area.y + area.height - height)),
  width,
  height,
})

// MARK: The hint with the shortcuts

const GAP = 12
/** The mouse is somewhere on a line of text, which reaches at most about this far above and below it. */
const LINE = 24
/** A drag along one line is not perfectly level. */
const LEVEL = 10

/**
 * Next to the text that was selected by dragging, or with two or three clicks, and not on it. After
 * the end of a selection within one line. For more lines, and for words and paragraphs whose ends are
 * not known, below or above them. Undefined when there is no room.
 */
export function placeHint(
  area: Rect,
  { start, end, clicks }: { start: Point; end: Point; clicks: number },
  caret: Rect | undefined,
  { width, height }: { width: number; height: number },
): Point | undefined {
  let top = Math.min(start.y, end.y)
  let bottom = Math.max(start.y, end.y)
  const fits = (y: number): boolean => y >= area.y && y + height <= area.y + area.height

  if (clicks === 1 && bottom - top <= LEVEL) {
    const x = Math.max(start.x, end.x) + GAP
    const y = Math.round((top + bottom - height) / 2)
    if (x + width <= area.x + area.width && fits(y)) return { x, y }
  }
  // After two or three clicks the text cursor is at the end of the word or paragraph.
  if (clicks > 1 && caret) {
    top = Math.min(top, caret.y)
    bottom = Math.max(bottom, caret.y + caret.height)
  }
  const above = top - LINE - height
  const below = bottom + LINE
  const y = (end.y < start.y - LEVEL ? [above, below] : [below, above]).find(fits)
  if (y === undefined) return undefined
  return { x: Math.max(area.x, Math.min(end.x + GAP, area.x + area.width - width)), y }
}

/** A maximised window can cover the screen too, when the taskbar hides itself. */
export const isFullScreen = (window: Rect, screen: Rect, maximized: boolean): boolean =>
  !maximized &&
  window.x <= screen.x &&
  window.y <= screen.y &&
  window.x + window.width >= screen.x + screen.width &&
  window.y + window.height >= screen.y + screen.height
