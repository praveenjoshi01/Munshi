import { beforeEach, expect, test, vi } from 'vitest'

const MINE = 100
const OTHER = 200

const pc = vi.hoisted(() => ({
  front: 100,
  /** What happens when Munshi asks for its window back. */
  asked: () => {},
  exists: true,
  sequence: 0,
  clipboard: 'what the user had',
  /** What the app puts on the clipboard for Ctrl+C. Undefined when it copies nothing. */
  copies: undefined as string | undefined,
  pressed: [] as string[],
  pasted: [] as { window: number; text: string }[],
}))

vi.mock('../src/main/log', () => ({ log: () => {} }))
vi.mock('../src/main/win32', () => ({
  foregroundWindow: () => pc.front,
  windowExists: () => pc.exists,
  bringToFront: () => pc.asked(),
  modifiersHeld: () => false,
  pressCtrl: (key: string) => {
    pc.pressed.push(key)
    if (key === 'V') pc.pasted.push({ window: pc.front, text: pc.clipboard })
    else if (pc.copies !== undefined) {
      pc.clipboard = pc.copies
      pc.sequence++
    }
  },
}))
vi.mock('../src/main/clipboard', () => ({
  clipboardSequence: () => pc.sequence,
  readAll: async () => pc.clipboard,
  readText: async () => pc.clipboard,
  writeAll: async (contents: string) => void (pc.clipboard = contents),
  writeText: async (text: string) => void (pc.clipboard = text),
}))

const { copySelection } = await import('../src/main/selection')

beforeEach(() => {
  Object.assign(pc, { front: MINE, exists: true, asked: () => {}, clipboard: 'what the user had', copies: 'helo\r\nyou' })
  Object.assign(pc, { pressed: [], pasted: [] })
})

test('reads the selection and gives the clipboard back at once', async () => {
  const selection = await copySelection()
  expect(selection.text).toBe('helo\nyou')
  expect(pc.clipboard).toBe('what the user had')
})

test.each([
  ['the same text', 'helo\r\nyou'],
  ['the text in another form', 'helo\nyou\n'],
  ['nothing', undefined],
])('pastes straight away when the app would now copy %s', async (_name, copies) => {
  const selection = await copySelection()
  pc.copies = copies
  expect(await selection.insert('Hello\nyou', true)).toBe('inserted')
  expect(pc.pasted).toEqual([{ window: MINE, text: 'Hello\r\nyou' }])
  expect(pc.clipboard).toBe('what the user had')
  expect(pc.pressed).toEqual(['C', 'V'])
})

test('goes back to the window of the text before pasting', async () => {
  const selection = await copySelection()
  pc.front = OTHER
  pc.asked = () => void setTimeout(() => (pc.front = MINE), 100)
  expect(await selection.insert('Hello', true)).toBe('inserted')
  expect(pc.pasted).toEqual([{ window: MINE, text: 'Hello' }])
})

test('never pastes into another window', async () => {
  const selection = await copySelection()
  pc.front = OTHER
  expect(await selection.insert('Hello', true)).toBe('not-in-front')
  pc.exists = false
  expect(await selection.insert('Hello', true)).toBe('window-closed')
  expect(pc.pasted).toEqual([])
  expect(pc.clipboard).toBe('Hello')
})

test('without a preview, leaves the user in the window they moved to', async () => {
  const selection = await copySelection()
  pc.front = OTHER
  pc.asked = () => (pc.front = MINE)
  expect(await selection.insert('Hello', false)).toBe('not-in-front')
  expect(pc.front).toBe(OTHER)
})

test('says when nothing is selected', async () => {
  pc.copies = undefined
  await expect(copySelection()).rejects.toThrow('No text was selected')
})
