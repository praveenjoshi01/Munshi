import { expect, test } from 'vitest'
import { systemPrompt } from '../src/core/refinement'
import { isHinglish, isTone, refineWithTone, tonePrompt, TONES } from '../src/core/tones'

const feelings = TONES.filter((t) => t !== 'original')

test('only the known names are feelings', () => {
  for (const tone of TONES) expect(isTone(tone)).toBe(true)
  for (const other of ['Friendly', 'toString', '', undefined, 3, ['friendly']]) expect(isTone(other)).toBe(false)
})

test('original sends exactly the Fix and Polish instructions', async () => {
  for (const mode of ['fix', 'polish'] as const) {
    let sent: string[] = []
    await refineWithTone('helo', mode, 'original', async (...messages) => {
      sent = messages
      return 'Hello'
    })
    expect(sent).toEqual([systemPrompt[mode], '<text>\nhelo\n</text>'])
  }
})

test.each(feelings)('%s has its own instructions, and keeps the language only after Fix', async (tone) => {
  let sent: string[] = []
  const result = await refineWithTone(' helo\n', 'fix', tone, async (...messages) => {
    sent = messages
    return 'Hello there!'
  })
  expect(sent).toEqual([tonePrompt('fix', tone, 'helo'), '<text>\nhelo\n</text>'])
  expect(result).toBe(' Hello there!\n')
  expect(tonePrompt('fix', tone, 'helo')).toMatch(/Never translate/)
  expect(tonePrompt('fix', tone, 'helo')).not.toMatch(/Hinglish/)
  expect(tonePrompt('fix', tone, 'kal aana')).toMatch(/must be Hinglish/)
  expect(tonePrompt('polish', tone, 'kal aana')).toMatch(/express it in English/)
  expect(tonePrompt('polish', tone, 'kal aana')).not.toMatch(/Never translate/)
})

test('every feeling is different', () => {
  expect(new Set(feelings.map((tone) => tonePrompt('fix', tone, 'helo'))).size).toBe(feelings.length)
})

test('a feeling may change the length as much as Polish, but not answer the text', async () => {
  const input = 'a'.repeat(100)
  const reply = (length: number) => refineWithTone(input, 'fix', 'polite', async () => 'b'.repeat(length))
  await expect(reply(340)).resolves.toHaveLength(340)
  await expect(reply(341)).rejects.toThrow('not an edit')
})

test.each([
  ['kal meeting hai, please sab log time pe aa jana', true],
  ['Sorry yaar, office nahi aa paunga', true],
  ['i has went to office yesterday and meet the client', false],
  ['The main point is to meet the team so we are ready', false],
  ['कल मीटिंग है', false],
])('%j is Hinglish: %s', (text, expected) => {
  expect(isHinglish(text)).toBe(expected)
})
