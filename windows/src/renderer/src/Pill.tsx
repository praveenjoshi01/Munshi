import { type PointerEvent, type ReactNode, useEffect, useRef, useState } from 'react'
import mark from '../../../shared/logo/munshi-icon.svg'
import { TONES, type Tone } from '../../core/tones'
import type { Hint, PillState } from '../../shared'

const WORKING = { fix: 'Fixing your text…', polish: 'Polishing your text…' }
const ACTIONS = { fix: 'Fix', polish: 'Polish' }
const DONE = { fix: 'Your text is fixed', polish: 'Your text is polished' }
const FEELINGS: Record<Tone, string> = {
  original: 'Original',
  friendly: 'Friendly',
  polite: 'Polite',
  professional: 'Professional',
  confident: 'Confident',
  apologetic: 'Apologetic',
  excited: 'Excited',
}

type Preview = Extract<PillState, { kind: 'preview' }>
const LOADING = 'The AI model is loading first. This happens once after Munshi starts.'

function describe(state: Exclude<PillState, Preview | { kind: 'hint' }>): { title: string; detail?: string } {
  switch (state.kind) {
    case 'working':
      return {
        title: WORKING[state.mode],
        detail: state.again
          ? 'Still working on it. Please wait.'
          : state.loading
            ? LOADING
            : state.ask
              ? 'You can read it before it is inserted.'
              : 'Stay in this window. Your text will change by itself.',
      }
    case 'done':
      return { title: DONE[state.mode] }
    case 'ready':
      return { title: 'Munshi is ready', detail: 'Select text, then press Ctrl+Alt+F to fix or Ctrl+Alt+P to polish.' }
    case 'note':
      return { title: 'Your text is ready', detail: state.message }
    case 'error':
      return { title: 'Nothing was changed', detail: state.message }
  }
}

export function Pill() {
  const [card, setCard] = useState<{ state?: PillState; maxHeight: number }>()
  useEffect(() => window.munshi.onPill(setCard), [])
  if (!card?.state) return null
  const { state, maxHeight } = card
  if (state.kind === 'hint') return <ShortcutHint shortcuts={state.shortcuts} />
  if (state.kind === 'preview') return <PreviewPanel {...state} maxHeight={maxHeight} />

  const { title, detail } = describe(state)
  return (
    <Card maxHeight={maxHeight}>
      <div className="flex items-center gap-3" {...dragHandle(state.kind === 'working')}>
        <img src={mark} alt="" draggable={false} className="size-10 shrink-0" />
        <div role="status" className="min-w-0 flex-1">
          <p className="text-[15px] font-semibold">{title}</p>
          {detail && <p className="mt-0.5 text-[13px] leading-snug text-white/80">{detail}</p>}
        </div>
        {state.kind !== 'working' && (
          <span className={`size-3 shrink-0 rounded-full ${state.kind === 'error' ? 'bg-marigold' : 'bg-green-400'}`} />
        )}
      </div>
      {state.kind === 'working' && (
        <>
          <div className="mt-3 flex items-center justify-between">
            <Elapsed since={state.startedAt} />
            <PanelButton onClick={window.munshi.discard} compact>Cancel</PanelButton>
          </div>
          <WorkingBar />
        </>
      )}
    </Card>
  )
}

const ShortcutHint = ({ shortcuts }: { shortcuts: Hint[] }) => (
  <div className="flex h-screen items-center p-1.5">
    <p className="flex h-full items-center gap-4 rounded-full border border-white/20 bg-ink-900 px-4 text-[13px] whitespace-nowrap text-white shadow-md">
      {shortcuts.map(({ mode, keys }) => (
        <span key={mode}>
          <span className="font-semibold">{ACTIONS[mode]}</span> <kbd className="ml-0.5 font-sans text-white/80">{keys}</kbd>
        </span>
      ))}
    </p>
  </div>
)

/** The new text, to read before it is inserted. */
function PreviewPanel({ mode, tone, text, running, error, insertKeys, discardKeys, maxHeight }: Preview & { maxHeight: number }) {
  return (
    // Never lower than it was, so that the buttons do not jump while the user tries feelings.
    <Card maxHeight={maxHeight} keepHeight>
      <div className="flex h-8 shrink-0 items-center gap-2.5" {...dragHandle(true)}>
        <img src={mark} alt="" draggable={false} className="size-8 shrink-0" />
        <p role="status" className="min-w-0 flex-1 truncate text-[15px] font-semibold">
          {running ? 'Changing the feeling…' : DONE[mode]}
        </p>
        {running && <Elapsed since={running.startedAt} />}
        <button
          type="button"
          aria-label="Close without inserting"
          title="Close without inserting"
          onClick={() => window.munshi.discard()}
          onPointerDown={(e) => e.stopPropagation()}
          className="-mr-1 grid size-8 shrink-0 cursor-pointer place-items-center rounded-lg text-white/80 hover:bg-white/15 hover:text-white active:bg-white/25"
        >
          <svg viewBox="0 0 12 12" className="size-3 stroke-current stroke-2" strokeLinecap="round" aria-hidden="true">
            <path d="M1 1l10 10M11 1L1 11" />
          </svg>
        </button>
      </div>

      <p
        key={tone}
        className={`mt-3 min-h-16 flex-1 overflow-y-auto rounded-lg bg-white p-3 text-sm leading-relaxed break-words whitespace-pre-wrap text-ink-900 ${running ? 'opacity-50' : ''}`}
        style={{ maxHeight: Math.round(window.screen.availHeight * 0.45) }}
      >
        {text.trim()}
      </p>
      {error && (
        <p role="alert" className="mt-2 line-clamp-3 shrink-0 text-[13px] text-marigold">
          {error}
        </p>
      )}

      <p className="mt-3 shrink-0 text-[13px] text-white/80">
        {running?.loading ? 'The AI model is loading first.' : 'What feeling do you want?'}
      </p>
      <div className="mt-1.5 flex shrink-0 flex-wrap gap-1.5">
        {TONES.map((name) => (
          <Feeling key={name} name={name} chosen={name === (running?.tone ?? tone)} busy={name === running?.tone} />
        ))}
      </div>

      <div className="mt-4 flex shrink-0 gap-2">
        <PanelButton onClick={window.munshi.discard} keys={discardKeys}>
          Don't insert
        </PanelButton>
        <PanelButton primary disabled={running !== undefined} onClick={window.munshi.insert} keys={insertKeys}>
          Insert
        </PanelButton>
      </div>
      {running && <WorkingBar />}
    </Card>
  )
}

/** The dark box. It tells the main process how high it is, so that the window covers nothing else. */
function Card({ children, maxHeight, keepHeight = false }: { children: ReactNode; maxHeight: number; keepHeight?: boolean }) {
  const box = useRef<HTMLDivElement>(null)
  const [least, setLeast] = useState(0)
  useEffect(() => {
    const element = box.current
    if (!element) return
    const observer = new ResizeObserver(() => {
      window.munshi.setCardHeight(element.offsetHeight)
      if (keepHeight) setLeast((now) => Math.max(now, element.offsetHeight))
    })
    observer.observe(element)
    return () => observer.disconnect()
  }, [keepHeight])

  return (
    <div ref={box} className="flex flex-col p-2" style={{ maxHeight, minHeight: Math.min(least, maxHeight) }}>
      <div className="relative flex min-h-0 flex-1 flex-col overflow-hidden rounded-2xl border border-white/20 bg-ink-900 p-4 text-white shadow-lg">
        {children}
      </div>
    </div>
  )
}

/** Not the browser's own window dragging, which would take the focus from the user's app. */
function dragHandle(on: boolean) {
  if (!on) return {}
  return {
    style: { cursor: 'move', touchAction: 'none' },
    onPointerDown: (e: PointerEvent<HTMLElement>) => {
      if (e.button !== 0) return
      e.currentTarget.setPointerCapture(e.pointerId)
      window.munshi.startDragging()
    },
    onPointerMove: (e: PointerEvent<HTMLElement>) => {
      if (e.currentTarget.hasPointerCapture(e.pointerId)) window.munshi.drag()
    },
    onLostPointerCapture: () => window.munshi.stopDragging(),
  }
}

function Feeling({ name, chosen, busy }: { name: Tone; chosen: boolean; busy: boolean }) {
  const look = chosen
    ? 'border-marigold bg-marigold text-ink-900'
    : 'border-white/15 bg-white/10 hover:border-white/40 hover:bg-white/20 active:bg-white/30'
  return (
    <button
      type="button"
      aria-pressed={chosen}
      aria-busy={busy}
      onClick={() => window.munshi.chooseTone(name)}
      className={`cursor-pointer rounded-full border px-3 py-1 text-[13px] font-medium ${look} ${busy ? 'animate-pulse' : ''}`}
    >
      {FEELINGS[name]}
    </button>
  )
}

interface PanelButtonProps {
  children: ReactNode
  onClick: () => void
  keys?: string
  primary?: boolean
  disabled?: boolean
  compact?: boolean
}

function PanelButton({ children, onClick, keys, primary, disabled, compact }: PanelButtonProps) {
  const look = primary
    ? 'flex-[3] bg-white text-ink-900 hover:bg-ink-100 active:bg-ink-200'
    : 'flex-[2] border border-white/30 hover:bg-white/10 active:bg-white/20'
  return (
    <button
      type="button"
      disabled={disabled}
      onClick={() => onClick()}
      className={`rounded-lg px-4 leading-tight not-disabled:cursor-pointer disabled:opacity-40 ${compact ? 'max-w-28 py-1.5' : 'py-2'} ${look}`}
    >
      <span className={`block font-semibold ${primary ? 'text-base' : 'text-sm'}`}>{children}</span>
      {keys && <span className="mt-0.5 block text-xs whitespace-nowrap opacity-75">{keys}</span>}
    </button>
  )
}

const WorkingBar = () => <div className="working-bar absolute bottom-0 left-0 h-1 w-1/3 bg-marigold" />

/** Counting seconds show that Munshi is still working, however long the model takes. */
function Elapsed({ since }: { since: number }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 250)
    return () => clearInterval(timer)
  }, [])
  return (
    <div className="flex shrink-0 items-center gap-2 text-[13px] tabular-nums text-white/80">
      <span className="size-4 animate-spin rounded-full border-2 border-white/20 border-t-marigold" />
      {Math.max(0, Math.floor((now - since) / 1000))} s
    </div>
  )
}
