// Downloads one catalogue model to <home>/models/<file>.part, verifies its size and SHA-256, then
// renames it. Anything that goes wrong removes the .part file.
import { createHash } from 'node:crypto'
import { mkdir, open, rename, rm, statfs } from 'node:fs/promises'
import type { CatalogModel } from '../core/catalog'
import { messageOf, MunshiError } from '../core/error'
import { modelPath, modelsDir } from './store'

interface Options {
  signal?: AbortSignal
  onProgress?: (received: number, total: number) => void
  /** The app passes Electron's fetch, which follows the Windows proxy settings. */
  fetch?: typeof globalThis.fetch
}

export async function download(model: CatalogModel, options: Options = {}): Promise<void> {
  const { signal, onProgress, fetch = globalThis.fetch } = options
  const part = `${modelPath(model)}.part`
  await mkdir(modelsDir(), { recursive: true })
  await rm(part, { force: true })
  await requireSpace(model)
  try {
    const response = await fetch(model.url, { signal, headers: { 'accept-encoding': 'identity' } })
    if (response.status !== 200 || !response.body) {
      throw new MunshiError(`The download server answered HTTP ${response.status}.`)
    }
    const hash = createHash('sha256')
    const file = await open(part, 'w')
    let received = 0
    try {
      for await (const chunk of response.body) {
        received += chunk.length
        if (received > model.sizeBytes) break
        hash.update(chunk)
        await file.writeFile(chunk)
        onProgress?.(received, model.sizeBytes)
      }
    } finally {
      await file.close()
    }
    if (received !== model.sizeBytes) {
      throw new MunshiError(`The downloaded size does not match the catalogue (expected ${model.sizeBytes} bytes).`)
    }
    if (hash.digest('hex') !== model.sha256.toLowerCase()) {
      throw new MunshiError('The checksum of the downloaded file does not match the catalogue.')
    }
    signal?.throwIfAborted()
    await rename(part, modelPath(model))
  } catch (e) {
    await rm(part, { force: true })
    if (signal?.aborted) throw new MunshiError('Download cancelled.')
    if (e instanceof MunshiError) throw e
    throw new MunshiError(`Download failed: ${messageOf(e)}`)
  }
}

async function requireSpace(model: CatalogModel): Promise<void> {
  const { bavail, bsize } = await statfs(modelsDir())
  if (bavail * bsize < model.sizeBytes) {
    const gb = (bytes: number): string => (bytes / 1e9).toFixed(1)
    throw new MunshiError(
      `Not enough disk space: ${model.name} needs ${gb(model.sizeBytes)} GB and ${gb(bavail * bsize)} GB is free.`,
    )
  }
}
