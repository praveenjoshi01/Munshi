// What the main process and the windows say to each other.
import type { Mode } from './core/refinement'
import type { Tone } from './core/tones'

export interface ModelView {
  id: string
  name: string
  sizeBytes: number
  minRamGB: number
  fits: boolean
  recommended: boolean
  installed: boolean
  inUse: boolean
}

/** Whether a shortcut would work right now. */
export type Availability = 'no-model' | 'loading' | 'ready' | 'working' | 'stopped'

export interface AppState {
  availability: Availability
  version: string
  models: ModelView[]
  /** Where models are downloaded from, for the consent text. */
  downloadHost: string
  download?: { id: string; received: number; total: number }
  downloadError?: string
  shortcuts: { mode: Mode; keys: string; available: boolean }[]
  askBeforeInserting: boolean
  showShortcuts: boolean
  /** Missing in development builds, where there is no installed app to start. */
  startWithWindows?: boolean
  lastError?: string
}

/** An action and its shortcut. */
export interface Hint {
  mode: Mode
  keys: string
}

export type PillState =
  /** `again`: the user pressed a shortcut while the last one was still running. */
  | { kind: 'working'; mode: Mode; ask: boolean; loading: boolean; startedAt: number; again?: boolean }
  /** `text` has the feeling `tone`. While `running` is there, the model is making another one. */
  | {
      kind: 'preview'
      mode: Mode
      tone: Tone
      text: string
      running?: { tone: Tone; startedAt: number; loading: boolean }
      error?: string
      /** Missing when another app uses the shortcut. */
      insertKeys?: string
      discardKeys?: string
    }
  | { kind: 'done'; mode: Mode }
  | { kind: 'ready' }
  /** The shortcuts, next to text that was just selected. */
  | { kind: 'hint'; shortcuts: Hint[] }
  | { kind: 'note' | 'error'; message: string }

export interface MunshiApi {
  getState(): Promise<AppState>
  onState(listener: (state: AppState) => void): () => void
  /** `maxHeight` is the room that the card has. Without a state there is no card. */
  onPill(listener: (card: { state?: PillState; maxHeight: number }) => void): () => void
  download(id: string): void
  cancelDownload(): void
  useModel(id: string): void
  setStartWithWindows(on: boolean): void
  setAskBeforeInserting(on: boolean): void
  setShowShortcuts(on: boolean): void
  chooseTone(tone: Tone): void
  insert(): void
  /** Also cancels the first result while it is being made. */
  discard(): void
  setCardHeight(height: number): void
  /** Moves the card along with the mouse, until `stopDragging`. */
  startDragging(): void
  drag(): void
  stopDragging(): void
  closeWindow(): void
}
