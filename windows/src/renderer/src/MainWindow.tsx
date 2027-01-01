import { useEffect, useState } from 'react'
import type { AppState, Availability, ModelView } from '../../shared'
import mark from '../../../shared/logo/munshi-icon.svg'

const ACTIONS = {
  fix: { name: 'Fix', text: 'Corrects spelling and grammar and keeps your own words. Hinglish stays Hinglish.' },
  polish: { name: 'Polish', text: 'Rewrites as clear, professional English, also from Hindi or Hinglish.' },
}

const STATUS: Record<Availability, { dot: string; text: string }> = {
  'no-model': { dot: 'bg-gray-400', text: 'Not ready yet. Download a model below to get started.' },
  loading: { dot: 'bg-marigold animate-pulse', text: 'Getting ready. The AI model is loading…' },
  ready: { dot: 'bg-green-500', text: 'Ready. Select text in any app and press a shortcut.' },
  working: { dot: 'bg-marigold animate-pulse', text: 'Working on your text…' },
  stopped: { dot: 'bg-gray-400', text: 'Not running. It starts when you press a shortcut.' },
}

const gigabytes = (bytes: number): string => `${(bytes / 1e9).toFixed(1)} GB`

export function MainWindow() {
  const [state, setState] = useState<AppState>()
  useEffect(() => {
    const stop = window.munshi.onState(setState)
    void window.munshi.getState().then(setState)
    return stop
  }, [])
  if (!state) return null

  return (
    <div className="flex h-screen flex-col gap-5 overflow-y-auto bg-ink-50 p-6 text-sm text-ink-900">
      <header className="flex items-center gap-3">
        <img src={mark} alt="" className="-m-1 size-14" />
        <div>
          <h1 className="text-xl font-semibold">Munshi</h1>
          <Status {...STATUS[state.availability]} />
        </div>
      </header>

      <Shortcuts shortcuts={state.shortcuts} />
      <Models state={state} />

      {state.lastError && (
        <p role="alert" className="select-text rounded-lg bg-amber-100 px-3 py-2 text-amber-950">
          {state.lastError}
        </p>
      )}

      <footer className="mt-auto flex items-end justify-between gap-4">
        <div className="space-y-2 text-xs text-ink-500">
          <Checkbox checked={state.askBeforeInserting} onChange={window.munshi.setAskBeforeInserting}>
            Ask me before inserting
          </Checkbox>
          <Checkbox checked={state.showShortcuts} onChange={window.munshi.setShowShortcuts}>
            Show shortcuts when I select text
          </Checkbox>
          {state.startWithWindows !== undefined && (
            <Checkbox checked={state.startWithWindows} onChange={window.munshi.setStartWithWindows}>
              Start Munshi with Windows
            </Checkbox>
          )}
          <p>Closing this window keeps Munshi running in the taskbar tray. Version {state.version}</p>
        </div>
        <Button onClick={window.munshi.closeWindow}>Done</Button>
      </footer>
    </div>
  )
}

function Status({ dot, text }: { dot: string; text: string }) {
  return (
    <p role="status" className="flex items-center gap-2 text-ink-500">
      <span className={`size-2.5 shrink-0 rounded-full ${dot}`} />
      {text}
    </p>
  )
}

function Shortcuts({ shortcuts }: { shortcuts: AppState['shortcuts'] }) {
  return (
    <section className="grid grid-cols-2 gap-3">
      {shortcuts.map(({ mode, keys, available }) => (
        <div key={mode} className="rounded-xl border border-ink-200 bg-white p-4">
          <div className="flex items-center justify-between">
            <h2 className="font-semibold">{ACTIONS[mode].name}</h2>
            <kbd className="rounded-md bg-ink-100 px-2 py-0.5 font-sans text-xs font-medium">{keys}</kbd>
          </div>
          <p className="mt-1.5 text-[13px] leading-snug text-ink-500">{ACTIONS[mode].text}</p>
          {!available && (
            <p className="mt-2 text-[13px] text-amber-800">Another app already uses this shortcut. Close it and restart Munshi.</p>
          )}
        </div>
      ))}
    </section>
  )
}

function Models({ state }: { state: AppState }) {
  const { models, download, downloadHost, downloadError } = state
  return (
    <section>
      <h2 className="font-semibold">AI model</h2>
      <p className="mt-1 text-[13px] leading-snug text-ink-500">
        A one-time download from {downloadHost}, which starts only when you click Download. After that Munshi works
        offline, and your text never leaves this PC.
      </p>
      <ul className="mt-3 divide-y divide-ink-100 rounded-xl border border-ink-200 bg-white">
        {models.map((model) => (
          <li key={model.id} className="p-4">
            <div className="flex min-h-9 items-center justify-between gap-4">
              <div>
                <p className="flex items-center gap-2 font-medium">
                  {model.name}
                  {model.recommended && (
                    <span className="rounded-full bg-marigold/20 px-2 py-0.5 text-xs text-amber-950">Recommended</span>
                  )}
                </p>
                <p className="text-[13px] text-ink-500">
                  {gigabytes(model.sizeBytes)}
                  {!model.fits && `, needs a PC with ${model.minRamGB} GB of memory`}
                </p>
              </div>
              <ModelAction model={model} download={download} />
            </div>
            {download?.id === model.id && <Progress {...download} />}
          </li>
        ))}
      </ul>
      {downloadError && (
        <p role="alert" className="mt-3 select-text rounded-lg bg-amber-100 px-3 py-2 text-amber-950">
          {downloadError}
        </p>
      )}
    </section>
  )
}

function ModelAction({ model, download }: { model: ModelView; download: AppState['download'] }) {
  if (model.inUse) return <span className="font-medium text-ink-600">In use</span>
  if (model.installed) return <Button onClick={() => window.munshi.useModel(model.id)}>Use</Button>
  if (download?.id === model.id) return <Button onClick={window.munshi.cancelDownload}>Cancel</Button>
  if (!model.fits) return null
  return (
    <Button primary={model.recommended} disabled={download !== undefined} onClick={() => window.munshi.download(model.id)}>
      Download
    </Button>
  )
}

function Progress({ received, total }: { received: number; total: number }) {
  const percent = Math.floor((received * 100) / total)
  return (
    <div className="mt-3">
      <div
        role="progressbar"
        aria-label="Download"
        aria-valuenow={percent}
        className="h-1.5 overflow-hidden rounded-full bg-ink-100"
      >
        <div className="h-full rounded-full bg-ink-600" style={{ width: `${percent}%` }} />
      </div>
      <p className="mt-1.5 text-xs tabular-nums text-ink-500">
        {percent}%, {gigabytes(received)} of {gigabytes(total)}. You can close this window while it downloads.
      </p>
    </div>
  )
}

interface CheckboxProps {
  children: string
  checked: boolean
  onChange: (on: boolean) => void
}

function Checkbox({ children, checked, onChange }: CheckboxProps) {
  return (
    <label className="flex items-center gap-2 text-sm text-ink-900">
      <input
        type="checkbox"
        className="size-4 accent-ink-600"
        checked={checked}
        onChange={(e) => onChange(e.target.checked)}
      />
      {children}
    </label>
  )
}

interface ButtonProps {
  children: string
  onClick: () => void
  primary?: boolean
  disabled?: boolean
}

function Button({ children, onClick, primary, disabled }: ButtonProps) {
  const look = primary
    ? 'bg-ink-600 text-white hover:bg-ink-700'
    : 'border border-ink-200 bg-white text-ink-900 hover:bg-ink-100'
  return (
    <button
      type="button"
      disabled={disabled}
      onClick={() => onClick()}
      className={`shrink-0 rounded-lg px-4 py-1.5 font-medium outline-offset-2 focus-visible:outline-2 focus-visible:outline-ink-600 disabled:opacity-40 ${look}`}
    >
      {children}
    </button>
  )
}
