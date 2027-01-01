// The Munshi window, and the card at the right of the screen that shows what a shortcut is doing
// and lets the user read the new text before it is inserted.
import { join } from 'node:path'
import { BrowserWindow, Notification, type Rectangle, screen, shell } from 'electron'
import { choosePlace, keepInside, left, MARGIN, type Place, textRect } from '../core/place'
import type { AppState, Hint, PillState } from '../shared'
import { log, logError } from './log'
import { frontWindowAndCaret } from './win32'

const WIDTH = 376
/** Until the page says how high it is. */
const FIRST_HEIGHT = 130
/** With three lines of text and everything else, the preview is about this high. */
const PREVIEW_HEIGHT = 400
/** The hint, with its shadow. */
export const HINT = { width: 260, height: 48 }
const ANSWER_MS = 4000
const SHOW_FOR_MS = { ready: 4000, hint: 4000, done: 2000, note: 6000, error: 6000 }

let main: BrowserWindow | undefined
let pill: BrowserWindow | undefined
let hidePill: NodeJS.Timeout | undefined
/** What the card shows now. */
let card: PillState | undefined
let answer: NodeJS.Timeout | undefined
let replaced = false
let losses: number[] = []
let quitting = false
let area: Rectangle | undefined
let place: Place = { side: 'right', edge: 'bottom', maxHeight: PREVIEW_HEIGHT }
let height = FIRST_HEIGHT
let hintAt: Rectangle | undefined
/** Where the user dragged the card to. */
let dragged: { x: number; y: number } | undefined
/** From the corner of the card to the mouse. */
let grip: { x: number; y: number } | undefined

const webPreferences = { preload: join(__dirname, '../preload/index.js'), sandbox: true, contextIsolation: true }

function load(window: BrowserWindow, view: 'main' | 'pill'): void {
  // The pages are the app's own: they never navigate or open windows.
  window.webContents.on('will-navigate', (event) => event.preventDefault())
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('https://')) void shell.openExternal(url)
    return { action: 'deny' }
  })
  const devServer = process.env.ELECTRON_RENDERER_URL
  if (devServer) void window.loadURL(`${devServer}#${view}`)
  else void window.loadFile(join(__dirname, '../renderer/index.html'), { hash: view })
}

export function showMainWindow(): void {
  if (main) {
    if (main.isMinimized()) main.restore()
    main.show()
    main.focus()
    return
  }
  main = new BrowserWindow({
    title: 'Munshi',
    width: 560,
    height: 708,
    useContentSize: true,
    resizable: false,
    maximizable: false,
    autoHideMenuBar: true,
    backgroundColor: '#f8f8fc',
    show: false,
    webPreferences,
  })
  main.once('ready-to-show', () => main?.show())
  main.on('closed', () => (main = undefined))
  load(main, 'main')
}

export const closeMainWindow = (): void => main?.close()
export const sendState = (state: AppState): void => main?.webContents.send('state', state)

// MARK: The card

/**
 * Created hidden at startup so that it appears at once when a shortcut is used. If it is lost, a new
 * one takes its place: without it the shortcuts would seem to do nothing.
 */
export function createPill(): void {
  const window = new BrowserWindow({
    width: WIDTH,
    height: FIRST_HEIGHT,
    show: false,
    frame: false,
    transparent: true,
    resizable: false,
    skipTaskbar: true,
    alwaysOnTop: true,
    // It must never take the focus from the app the user is typing in.
    focusable: false,
    webPreferences: { ...webPreferences, backgroundThrottling: false },
  })
  pill = window
  // Above full-screen apps and the taskbar too.
  window.setAlwaysOnTop(true, 'screen-saver')
  window.setIgnoreMouseEvents(true)
  window.on('closed', () => losePill(window, 'window closed'))
  window.webContents.on('render-process-gone', (_e, { reason }) => losePill(window, `page ended (${reason})`))
  window.webContents.ipc.on('pill-ready', () => {
    if (card) sendCard(window, card)
  })
  window.webContents.ipc.on('card-height', (_e, wanted: unknown) => {
    if (typeof wanted !== 'number' || !Number.isFinite(wanted) || !window.isVisible() || card?.kind === 'hint') return
    height = Math.round(Math.max(60, Math.min(wanted, place.maxHeight)))
    setBounds()
  })
  // The page only says when; where the mouse is comes from Windows. A window that is dragged by its
  // title bar would take the focus.
  window.webContents.ipc.on('start-dragging', () => {
    const mouse = screen.getCursorScreenPoint()
    const { x, y } = window.getBounds()
    grip = { x: mouse.x - x, y: mouse.y - y }
  })
  window.webContents.ipc.on('drag', () => {
    if (!grip) return
    const mouse = screen.getCursorScreenPoint()
    area = screen.getDisplayNearestPoint(mouse).workArea
    dragged = { x: mouse.x - grip.x, y: mouse.y - grip.y }
    setBounds()
  })
  window.webContents.ipc.on('stop-dragging', () => (grip = undefined))
  window.webContents.ipc.on('pill-shown', () => {
    clearTimeout(answer)
    replaced = false
  })
  load(window, 'pill')
}

export const stopCard = (): void => void (quitting = true)

function losePill(window: BrowserWindow, why: string): void {
  if (pill !== window) return
  pill = undefined
  clearTimeout(answer)
  if (!window.isDestroyed()) window.destroy()
  if (quitting) return
  log(`card: ${why}`)
  // A card that keeps failing is left alone until the next shortcut.
  const now = Date.now()
  losses = [...losses.filter((time) => now - time < 60_000), now]
  if (losses.length > 3) {
    if (card) sayCardFailed()
    return
  }
  setTimeout(() => {
    if (!pill && !quitting) present()
  }, 100)
}

const sendCard = (window: BrowserWindow, state?: PillState): void =>
  window.webContents.send('pill', { state, maxHeight: place.maxHeight })

/** Chooses the place for the text that is selected now. The card stays there until the next text. */
export function placeCard(): void {
  dragged = undefined
  grip = undefined
  const mouse = screen.getCursorScreenPoint()
  try {
    const front = frontWindowAndCaret()
    if (front) {
      const window = screen.screenToDipRect(null, front.window)
      const text = textRect(window, front.caret && screen.screenToDipRect(null, front.caret), mouse)
      area = screen.getDisplayMatching(text ?? window).workArea
      place = choosePlace(area, text, WIDTH, PREVIEW_HEIGHT)
      return
    }
  } catch (e) {
    logError('place', e)
  }
  area = screen.getDisplayNearestPoint(mouse).workArea
  place = choosePlace(area, undefined, WIDTH, PREVIEW_HEIGHT)
}

export function showPill(state: PillState): void {
  card = state
  present()
}

export const isCardOpen = (): boolean => card !== undefined && card.kind !== 'hint'

/** Uses the window of the card, which has nothing else to show then. */
export function showHint(at: Rectangle, shortcuts: Hint[]): void {
  if (isCardOpen()) return
  hintAt = at
  showPill({ kind: 'hint', shortcuts })
}

export function hideHint(): void {
  if (card?.kind === 'hint') closePill()
}

/** Shows `card`, if there is one, in a new window if need be. Never throws: that would stop the text too. */
function present(): void {
  clearTimeout(hidePill)
  try {
    if (!pill) createPill()
    if (!pill || !card) return
    const state = card
    const buttons = state.kind === 'working' || state.kind === 'preview'
    sendCard(pill, state)
    // Clicks go through to the app below, except while the card has buttons.
    pill.setIgnoreMouseEvents(!buttons)

    if (!area) placeCard()
    setBounds()
    if (!pill.isVisible()) pill.showInactive()
    pill.moveTop()
    if (state.kind !== 'working' && state.kind !== 'preview') hidePill = setTimeout(closePill, SHOW_FOR_MS[state.kind])
    clearTimeout(answer)
    answer = setTimeout(noAnswer, ANSWER_MS)
  } catch (e) {
    logError('card', e)
    sayCardFailed()
  }
}

/** The page did not say that it shows the card, so what the user sees is old or empty. */
function noAnswer(): void {
  if (!pill) return
  if (replaced) {
    log('card: the new page does not answer either')
    return sayCardFailed()
  }
  replaced = true
  losePill(pill, 'page does not answer')
}

function sayCardFailed(): void {
  if (!Notification.isSupported()) return
  const body = 'Munshi could not show its card. Quit Munshi from its icon near the clock and open it again.'
  new Notification({ title: 'Munshi', body }).show()
}

function setBounds(): void {
  if (!pill || !area) return
  const y = place.edge === 'top' ? area.y + MARGIN : area.y + area.height - height - MARGIN
  const next =
    card?.kind === 'hint' && hintAt
      ? hintAt
      : keepInside(area, { x: left(area, place.side, WIDTH), y, ...dragged, width: WIDTH, height })
  const now = pill.getBounds()
  if (now.x !== next.x || now.y !== next.y || now.width !== next.width || now.height !== next.height) pill.setBounds(next)
}

export function closePill(): void {
  card = undefined
  height = FIRST_HEIGHT
  clearTimeout(hidePill)
  clearTimeout(answer)
  grip = undefined
  pill?.setIgnoreMouseEvents(true)
  pill?.hide()
  // So that the next card does not start with a glimpse of this one.
  if (pill) sendCard(pill)
}
