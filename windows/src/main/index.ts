// Munshi for Windows: tray icon, global shortcuts, and the window for models and settings.
import { join } from 'node:path'
import {
  app,
  globalShortcut,
  ipcMain,
  Menu,
  type MenuItemConstructorOptions,
  nativeImage,
  net,
  powerMonitor,
  screen,
  Tray,
} from 'electron'
import trayBusy from '../../assets/tray-busy.ico?asset'
import trayOff from '../../assets/tray-off.ico?asset'
import trayReady from '../../assets/tray-ready.ico?asset'
import { messageOf } from '../core/error'
import type { Mode } from '../core/refinement'
import { isTone } from '../core/tones'
import type { AppState, Availability } from '../shared'
import { download } from './downloader'
import { engineState, onEngineChange, stopEngine, warmUp } from './engine'
import { watchSelections } from './hints'
import { chooseTone, discardJob, hasJob, insertJob, isWorking, listenToJob, showJob, startJob } from './job'
import { log, logError } from './log'
import {
  askBeforeInserting,
  findModel,
  homeDir,
  isInstalled,
  modelInUse,
  modelStatuses,
  setAskBeforeInserting,
  setPick,
  setShowShortcuts,
  showShortcuts,
} from './store'
import { closeMainWindow, createPill, hideHint, sendState, showMainWindow, showPill, stopCard } from './windows'

const HIDDEN = '--hidden'
const SHORTCUTS: { mode: Mode; title: string; accelerator: string; keys: string }[] = [
  { mode: 'fix', title: 'Fix selected text', accelerator: 'Control+Alt+F', keys: 'Ctrl+Alt+F' },
  { mode: 'polish', title: 'Polish selected text', accelerator: 'Control+Alt+P', keys: 'Ctrl+Alt+P' },
]

const TRAY: Record<Availability, { icon: string; text: string }> = {
  'no-model': { icon: trayOff, text: 'Not ready: download a model first' },
  loading: { icon: trayBusy, text: 'Getting ready…' },
  ready: { icon: trayReady, text: 'Ready' },
  working: { icon: trayBusy, text: 'Working on your text…' },
  stopped: { icon: trayOff, text: 'Not running: it starts when you press a shortcut' },
}

let tray: Tray
let lastError: string | undefined
let downloading: { id: string; received: number; total: number; abort: AbortController } | undefined
let downloadError: string | undefined

// Everything Munshi stores stays in one folder.
app.setPath('userData', join(homeDir(), 'app'))
app.setAppUserModelId('app.munshi.windows')
// Written down instead of shown in Electron's error box. Munshi goes on.
process.on('uncaughtException', (e) => logError('error', e))
process.on('unhandledRejection', (e) => logError('error', e))

if (app.requestSingleInstanceLock()) {
  app.on('second-instance', showMainWindow)
  // Closing the window leaves Munshi in the tray.
  app.on('window-all-closed', () => {})
  app.on('before-quit', stopCard)
  app.on('will-quit', quitCleanly)
  void app.whenReady().then(start)
} else {
  app.quit()
}

function start(): void {
  Menu.setApplicationMenu(null)
  tray = new Tray(nativeImage.createFromPath(trayOff))
  tray.on('click', showMainWindow)
  for (const { accelerator, mode } of SHORTCUTS) globalShortcut.register(accelerator, () => runOnSelection(mode))
  createPill()
  listenToWindow()
  logEvents()
  listenToJob({
    changed: refresh,
    finished: (error) => {
      lastError = error
      refresh()
    },
  })
  onEngineChange(() => {
    showJob()
    refresh()
  })
  refresh()
  void prepareModel()
  if (!process.argv.includes(HIDDEN)) showMainWindow()
}

function logEvents(): void {
  const taken = SHORTCUTS.filter(({ accelerator }) => !globalShortcut.isRegistered(accelerator))
  log(`started: ${app.getVersion()}${taken.map(({ keys }) => `, ${keys} is taken`).join('')}`)
  // What may lie behind a lost card.
  powerMonitor.on('suspend', () => log('PC: sleeps'))
  powerMonitor.on('resume', () => log('PC: wakes'))
  screen.on('display-added', () => log('screen: added'))
  screen.on('display-removed', () => log('screen: removed'))
  app.on('child-process-gone', (_e, { type, reason }) => log(`process ended: ${type} (${reason})`))
}

let quitting = false
function quitCleanly(event: Electron.Event): void {
  if (quitting) return
  quitting = true
  log('quit')
  event.preventDefault()
  discardJob()
  globalShortcut.unregisterAll()
  downloading?.abort.abort()
  void stopEngine().finally(() => app.quit())
}

// MARK: Fix and Polish

function runOnSelection(mode: Mode): void {
  hideHint()
  if (availability() === 'no-model') {
    showPill({ kind: 'error', message: 'Munshi is not ready yet. Download a model first.' })
    return showMainWindow()
  }
  void startJob(mode)
}

// MARK: Models

let preparing = 0

/** Loads the model in the background, so that Munshi is available before the first shortcut. */
async function prepareModel(): Promise<void> {
  if (availability() === 'no-model') return
  const attempt = ++preparing
  try {
    await warmUp()
    if (attempt !== preparing) return
    lastError = undefined
    refresh()
    if (!hasJob()) showPill({ kind: 'ready' })
  } catch (e) {
    // Choosing another model stops this one while it loads.
    if (quitting || attempt !== preparing) return
    lastError = messageOf(e)
    refresh()
  }
}

function availability(): Availability {
  if (isWorking()) return 'working'
  try {
    if (!modelInUse()) return 'no-model'
  } catch {
    return 'no-model'
  }
  const engine = engineState()
  return engine === 'off' ? 'stopped' : engine
}

async function startDownload(id: string): Promise<void> {
  if (downloading) return
  const abort = new AbortController()
  downloadError = undefined
  try {
    const model = findModel(id)
    if (isInstalled(model)) return
    const current = { id, received: 0, total: model.sizeBytes, abort }
    downloading = current
    refresh()
    let shown = 0
    await download(model, {
      signal: abort.signal,
      fetch: net.fetch as typeof fetch,
      onProgress: (received) => {
        current.received = received
        if (Date.now() - shown < 250) return
        shown = Date.now()
        refresh()
      },
    })
    setPick(id)
    void prepareModel()
  } catch (e) {
    if (!abort.signal.aborted) downloadError = messageOf(e)
  } finally {
    downloading = undefined
    refresh()
  }
}

// MARK: Window and tray

function listenToWindow(): void {
  ipcMain.handle('get-state', currentState)
  ipcMain.on('download', (_e, id: string) => void startDownload(id))
  ipcMain.on('cancel-download', () => downloading?.abort.abort())
  ipcMain.on('use-model', (_e, id: string) => useModel(id))
  ipcMain.on('start-with-windows', (_e, on: boolean) => {
    app.setLoginItemSettings({ openAtLogin: on, args: [HIDDEN] })
    refresh()
  })
  ipcMain.on('ask-before-inserting', (_e, on: unknown) => {
    setAskBeforeInserting(on === true)
    refresh()
  })
  ipcMain.on('show-shortcuts', (_e, on: unknown) => {
    setShowShortcuts(on === true)
    refresh()
  })
  ipcMain.on('choose-tone', (_e, tone: unknown) => {
    if (isTone(tone)) void chooseTone(tone)
  })
  ipcMain.on('insert', () => void insertJob())
  ipcMain.on('discard', discardJob)
  ipcMain.on('close-window', closeMainWindow)
}

function useModel(id: string): void {
  try {
    if (isInstalled(findModel(id))) setPick(id)
    lastError = undefined
    // While a text is being worked on, the next shortcut loads the new model.
    if (!isWorking()) void prepareModel()
  } catch (e) {
    lastError = messageOf(e)
  }
  refresh()
}

function currentState(): AppState {
  const state: AppState = {
    availability: availability(),
    version: app.getVersion(),
    models: [],
    downloadHost: '',
    downloadError,
    shortcuts: SHORTCUTS.map(({ mode, keys, accelerator }) => ({
      mode,
      keys,
      available: globalShortcut.isRegistered(accelerator),
    })),
    askBeforeInserting: askBeforeInserting(),
    showShortcuts: showShortcuts(),
    lastError,
  }
  if (downloading) {
    const { id, received, total } = downloading
    state.download = { id, received, total }
  }
  if (app.isPackaged) state.startWithWindows = app.getLoginItemSettings({ args: [HIDDEN] }).openAtLogin
  try {
    const statuses = modelStatuses()
    state.models = statuses.map(({ model, ...status }) => ({
      id: model.id,
      name: model.name,
      sizeBytes: model.sizeBytes,
      minRamGB: model.minRamGB,
      ...status,
    }))
    state.downloadHost = [...new Set(statuses.map((s) => new URL(s.model.url).hostname))].join(', ')
  } catch (e) {
    state.lastError = messageOf(e)
  }
  return state
}

function refresh(): void {
  const state = currentState()
  sendState(state)
  updateTray(state)
  const hints = state.showShortcuts && state.availability === 'ready' && !hasJob() && !quitting
  watchSelections(hints ? state.shortcuts.filter((s) => s.available) : [])
}

function updateTray(state: AppState): void {
  const note = (label: string): MenuItemConstructorOptions => ({ label, enabled: false })
  const inUse = state.models.find((m) => m.inUse)
  const installed = state.models.filter((m) => m.installed)
  const progress = state.download && `Downloading: ${Math.floor((state.download.received * 100) / state.download.total)}%`

  const { icon, text } = TRAY[state.availability]
  tray.setImage(nativeImage.createFromPath(icon))
  tray.setToolTip(`Munshi: ${progress ?? text}`)
  tray.setContextMenu(
    Menu.buildFromTemplate([
      note(text),
      { type: 'separator' },
      ...SHORTCUTS.map(({ title, keys }, i) =>
        note(`${title}\t${state.shortcuts[i].available ? keys : `${keys} is taken by another app`}`),
      ),
      { type: 'separator' },
      installed.length
        ? {
            label: `Model: ${inUse?.name ?? 'none'}`,
            submenu: installed.map((m) => ({
              label: m.name,
              type: 'radio',
              checked: m.inUse,
              click: () => useModel(m.id),
            })),
          }
        : note('Model: none installed'),
      ...(progress ? [note(progress)] : []),
      { label: 'Open Munshi…', click: showMainWindow },
      note('Runs on this PC. Your text never leaves it.'),
      ...(state.lastError ? [note(`⚠ ${state.lastError}`)] : []),
      { type: 'separator' },
      { label: 'Quit Munshi', click: () => app.quit() },
    ]),
  )
}
