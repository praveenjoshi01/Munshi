import { expect, test } from 'vitest'
import { clean, looksLikeEdit, refine, systemPrompt } from '../src/core/refinement'

test('sends the instructions and the marked, trimmed text, and restores the whitespace around it', async () => {
  let sent: string[] = []
  const result = await refine('\n  helo world \n', 'fix', async (...messages) => {
    sent = messages
    return 'Hello world.'
  })
  expect(sent).toEqual([systemPrompt.fix, '<text>\nhelo world\n</text>'])
  expect(result).toBe('\n  Hello world. \n')
})

test('instructions have plain newlines even when git checked them out with CRLF', () => {
  expect(systemPrompt.fix).not.toMatch(/\r|\n$/)
  expect(systemPrompt.fix).not.toBe(systemPrompt.polish)
})

test('blank text never reaches the model', async () => {
  const result = await refine(' \n', 'polish', () => Promise.reject(new Error('called')))
  expect(result).toBe(' \n')
})

test.each(['', '<text>\n</text>', '""'])('an empty reply %j is a failure', async (reply) => {
  await expect(refine('helo', 'fix', async () => reply)).rejects.toThrow('Empty reply')
})

test('an answer instead of an edit is refused', async () => {
  await expect(refine('what is the capital of france', 'fix', async () => 'Paris. '.repeat(30))).rejects.toThrow('not an edit')
})

test.each([
  ['<text>\n```\nHello.\n```\n</text>', 'helo', 'Hello.'],
  ['```text\nHello.\n```', 'helo', 'Hello.'],
  ['“Hello.”', 'helo', 'Hello.'],
  ['"Hello."', '"helo"', '"Hello."'],
  ['Use the <text> tag.', 'use the <text> tag', 'Use the <text> tag.'],
])('cleans %j', (reply, original, expected) => {
  expect(clean(reply, original)).toBe(expected)
})

test('length is measured in characters as the reader sees them', () => {
  // Eight Hindi letters with their vowel signs are 16 code units; the limit of 1.5n + 20 is 32.
  const input = 'कि'.repeat(8)
  expect(looksLikeEdit('a'.repeat(32), input, 'fix')).toBe(true)
  expect(looksLikeEdit('a'.repeat(33), input, 'fix')).toBe(false)
})
