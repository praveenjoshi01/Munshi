import { beforeEach, expect, test, vi } from 'vitest'
import type { Tone } from '../src/core/tones'
import type { PillState } from '../src/shared'

type Reply = { tone: Tone; signal: AbortSignal; resolve: (text: string) => void; reject: (e: Error) => void }

const fake = vi.hoisted(() => ({
  ask: true,
  keys: new Map<string, () => void>(),
  replies: [] as unknown[],
  card: undefined as unknown,
  insert: vi.fn(),
  copy: vi.fn(),
}))

vi.mock('electron', () => ({
  globalShortcut: {
    register: (key: string, run: () => void) => fake.keys.set(key, run),
    unregister: (key: string) => fake.keys.delete(key),
    isRegistered: (key: string) => fake.keys.has(key),
  },
}))
vi.mock('../src/main/engine', () => ({
  engineState: () => 'ready',
  refine: (_text: string, _mode: string, tone: string, signal: AbortSignal) =>
    new Promise((resolve, reject) => fake.replies.push({ tone, signal, resolve, reject })),
}))
vi.mock('../src/main/selection', () => ({ copySelection: fake.copy }))
vi.mock('../src/main/log', () => ({ log: () => {} }))
vi.mock('../src/main/store', () => ({ askBeforeInserting: () => fake.ask }))
vi.mock('../src/main/windows', () => ({
  showPill: (state: unknown) => (fake.card = state),
  placeCard: () => {},
  closePill: () => (fake.card = undefined),
}))

const { chooseTone, discardJob, hasJob, insertJob, isWorking, startJob } = await import('../src/main/job')

const card = () => fake.card as PillState | undefined
const reply = (index: number) => fake.replies[index] as Reply
const settle = () => new Promise((resolve) => setTimeout(resolve))

async function preview(): Promise<void> {
  void startJob('fix')
  await settle()
  reply(0).resolve('Fixed')
  await settle()
}

beforeEach(() => {
  discardJob()
  Object.assign(fake, { ask: true, replies: [], card: undefined })
  fake.insert.mockReset().mockResolvedValue('inserted')
  fake.copy.mockReset().mockResolvedValue({ text: 'fixd', insert: fake.insert })
})

test('shows the result and inserts it only when asked', async () => {
  void startJob('fix')
  expect(card()).toMatchObject({ kind: 'working', ask: true })
  expect(isWorking()).toBe(true)
  await settle()
  reply(0).resolve('Fixed')
  await settle()
  expect(card()).toMatchObject({ kind: 'preview', tone: 'original', text: 'Fixed', insertKeys: 'Ctrl+Alt+Enter' })
  expect(isWorking()).toBe(false)
  expect(fake.insert).not.toHaveBeenCalled()

  fake.keys.get('Control+Alt+Enter')?.()
  await settle()
  expect(fake.insert).toHaveBeenCalledExactlyOnceWith('Fixed', true)
  expect(card()).toMatchObject({ kind: 'done' })
  expect(fake.keys.size).toBe(0)
  expect(hasJob()).toBe(false)
})

test('without asking, inserts straight away', async () => {
  fake.ask = false
  await preview()
  expect(fake.insert).toHaveBeenCalledExactlyOnceWith('Fixed', false)
  expect(fake.keys.size).toBe(0)
})

test("Don't insert changes nothing and frees the keys", async () => {
  await preview()
  fake.keys.get('Control+Alt+X')?.()
  expect(card()).toBeUndefined()
  expect(fake.keys.size).toBe(0)
  expect(fake.insert).not.toHaveBeenCalled()
})

test('Cancel stops the first request, and its late answer is ignored', async () => {
  void startJob('fix')
  await settle()
  discardJob()
  expect(reply(0).signal.aborted).toBe(true)
  reply(0).reject(new Error('aborted'))
  await settle()
  expect(card()).toBeUndefined()
})

test('Cancel while the text is still being copied asks the model nothing', async () => {
  void startJob('fix')
  discardJob()
  await settle()
  expect(fake.replies).toHaveLength(0)
})

test('a feeling is made once, from the original text, and remembered', async () => {
  await preview()
  void chooseTone('polite')
  expect(card()).toMatchObject({ text: 'Fixed', tone: 'original', running: { tone: 'polite' } })
  await insertJob()
  expect(fake.insert).not.toHaveBeenCalled()
  reply(1).resolve('Please')
  await settle()
  expect(card()).toMatchObject({ text: 'Please', tone: 'polite', running: undefined })
  void chooseTone('original')
  expect(card()).toMatchObject({ text: 'Fixed', tone: 'original' })
  void chooseTone('polite')
  expect(card()).toMatchObject({ text: 'Please' })
  expect(fake.replies).toHaveLength(2)
})

test('another feeling aborts the one being made', async () => {
  await preview()
  void chooseTone('polite')
  void chooseTone('excited')
  expect(reply(1).signal.aborted).toBe(true)
  reply(1).reject(new Error('aborted'))
  reply(2).resolve('Yay')
  await settle()
  expect(card()).toMatchObject({ text: 'Yay', tone: 'excited', error: undefined })
})

test('a feeling that fails keeps the text and says why', async () => {
  await preview()
  void chooseTone('polite')
  reply(1).reject(new Error('no luck'))
  await settle()
  expect(card()).toMatchObject({ text: 'Fixed', tone: 'original', error: 'no luck', running: undefined })
})

test('the shortcut starts again during a preview, but not during the first result', async () => {
  await preview()
  void startJob('polish')
  expect(card()).toMatchObject({ kind: 'working', mode: 'polish' })
  void startJob('fix')
  expect(card()).toMatchObject({ kind: 'working', mode: 'polish', again: true })
  await settle()
  expect(fake.copy).toHaveBeenCalledTimes(2)
})

test('says so when the text had to go to the clipboard', async () => {
  await preview()
  fake.insert.mockResolvedValue('window-closed')
  await insertJob()
  expect(card()).toMatchObject({ kind: 'note', message: expect.stringContaining('Ctrl+V') })
})
