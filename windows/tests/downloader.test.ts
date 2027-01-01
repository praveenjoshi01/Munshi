import { createHash } from 'node:crypto'
import { mkdtempSync, readdirSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, expect, test } from 'vitest'
import type { CatalogModel } from '../src/core/catalog'
import { download } from '../src/main/downloader'
import { isInstalled } from '../src/main/store'

const content = Buffer.from('model file')
const model: CatalogModel = {
  id: 'a',
  name: 'A',
  file: 'a.gguf',
  url: 'https://example.com/a.gguf',
  sha256: createHash('sha256').update(content).digest('hex'),
  sizeBytes: content.length,
  minRamGB: 1,
  recommendedRamGB: 1,
}
const serve = (body: Buffer, status = 200) => (async () => new Response(new Uint8Array(body), { status })) as typeof fetch

let home: string
beforeEach(() => {
  home = mkdtempSync(join(tmpdir(), 'munshi-test-'))
  process.env.MUNSHI_HOME = home
})
afterEach(() => {
  delete process.env.MUNSHI_HOME
  rmSync(home, { recursive: true, force: true })
})

test('keeps a file whose size and checksum match', async () => {
  await download(model, { fetch: serve(content) })
  expect(isInstalled(model)).toBe(true)
  expect(readdirSync(join(home, 'models'))).toEqual(['a.gguf'])
})

test.each([
  ['a wrong checksum', serve(Buffer.from('MODEL FILE')), 'checksum'],
  ['a short file', serve(Buffer.from('model')), 'size'],
  ['a long file', serve(Buffer.from('model file and more')), 'size'],
  ['an error page', serve(content, 404), 'HTTP 404'],
])('leaves nothing behind after %s', async (_what, fetch, message) => {
  await expect(download(model, { fetch })).rejects.toThrow(message)
  expect(readdirSync(join(home, 'models'))).toEqual([])
})

test('can be cancelled', async () => {
  const abort = new AbortController()
  const run = download(model, { fetch: serve(content), signal: abort.signal, onProgress: () => abort.abort() })
  await expect(run).rejects.toThrow('cancelled')
  expect(readdirSync(join(home, 'models'))).toEqual([])
})
