import { expect, test } from 'vitest'
import { inUse, parseCatalog, recommended } from '../src/core/catalog'
import { loadCatalog } from '../src/main/store'

const entry = (id: string, min: number, rec: number, more = {}) => ({
  id,
  name: id,
  file: `${id}.gguf`,
  url: `https://example.com/${id}.gguf`,
  sha256: 'ab',
  size_bytes: 1,
  min_ram_gb: min,
  recommended_ram_gb: rec,
  ...more,
})
const parse = (...models: object[]) => parseCatalog(JSON.stringify({ version: 1, models }))
const models = parse(entry('small', 8, 8), entry('large', 16, 24), entry('twin', 16, 24))

test('recommends the most capable model that is comfortable in memory', () => {
  expect(recommended(models, 32)?.id).toBe('large')
  expect(recommended(models, 16)?.id).toBe('small')
  expect(recommended(models, 4)).toBeUndefined()
  expect(recommended(models.slice(1), 16)?.id).toBe('large')
})

test('uses the pick, then the recommendation, then anything, but only if installed', () => {
  const having = (...ids: string[]) => (m: { id: string }) => ids.includes(m.id)
  expect(inUse(models, 8, 'large', having('small', 'large'))?.id).toBe('large')
  expect(inUse(models, 8, 'large', having('small'))?.id).toBe('small')
  expect(inUse(models, 8, undefined, having('twin'))?.id).toBe('twin')
  expect(inUse(models, 8, 'small', having())).toBeUndefined()
})

test.each([
  { url: 'http://example.com/a' },
  { url: 'file:///c:/a' },
  { file: '../a' },
  { file: 'a\\b' },
  { file: 'c:a' },
  { size_bytes: '1' },
])('refuses an entry with %j', (bad) => {
  expect(() => parse(entry('a', 8, 8, bad))).toThrow('catalogue')
})

test('the shipped catalogue is valid', () => {
  expect(loadCatalog().length).toBeGreaterThan(0)
})
