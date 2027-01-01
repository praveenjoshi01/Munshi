// Model catalogue and device-fit rules: core/README.md in the Mac repository, "Model
// catalogue". Mirrors its Sources/MunshiCore/Catalog.swift.
import { MunshiError } from './error'

export interface CatalogModel {
  id: string
  name: string
  file: string
  url: string
  sha256: string
  sizeBytes: number
  minRamGB: number
  recommendedRamGB: number
}

export interface ModelStatus {
  model: CatalogModel
  fits: boolean
  recommended: boolean
  installed: boolean
  inUse: boolean
}

type IsInstalled = (m: CatalogModel) => boolean

export const isLoopback = (url: URL): boolean =>
  ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname.toLowerCase())

export function parseCatalog(json: string): CatalogModel[] {
  try {
    const root = JSON.parse(json)
    if (!Array.isArray(root.models)) throw new Error('no models')
    return root.models.map(parseEntry)
  } catch {
    throw new MunshiError('The model catalogue is missing or invalid.')
  }
}

function parseEntry(d: Record<string, unknown>): CatalogModel {
  const text = (key: string, allowEmpty = false): string => {
    const v = d[key]
    if (typeof v !== 'string' || (!v && !allowEmpty)) throw new Error(key)
    return v
  }
  const number = (key: string): number => {
    const v = d[key]
    if (typeof v !== 'number' || !Number.isFinite(v) || v < 0) throw new Error(key)
    return v
  }
  const file = text('file')
  // Backslashes and colons can also leave the models folder on Windows.
  if (/[\\/:]/.test(file) || file.includes('..')) throw new Error('file')
  const url = new URL(text('url'))
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && isLoopback(url))) throw new Error('url')
  return {
    id: text('id'),
    name: text('name', true),
    file,
    url: url.href,
    sha256: text('sha256', true),
    sizeBytes: number('size_bytes'),
    minRamGB: number('min_ram_gb'),
    recommendedRamGB: number('recommended_ram_gb'),
  }
}

/** The highest `recommended_ram_gb` within memory, else the fitting model with the lowest `min_ram_gb`. */
export function recommended(models: CatalogModel[], ram: number): CatalogModel | undefined {
  const fitting = models.filter((m) => m.minRamGB <= ram)
  const comfortable = fitting.filter((m) => m.recommendedRamGB <= ram)
  // reduce() keeps the earlier entry on a tie.
  if (comfortable.length) return comfortable.reduce((a, b) => (b.recommendedRamGB > a.recommendedRamGB ? b : a))
  return fitting.length ? fitting.reduce((a, b) => (b.minRamGB < a.minRamGB ? b : a)) : undefined
}

/** The user's pick if installed, else the recommended model if installed, else the first installed one. */
export function inUse(
  models: CatalogModel[],
  ram: number,
  pick: string | undefined,
  isInstalled: IsInstalled,
): CatalogModel | undefined {
  const picked = models.find((m) => m.id === pick)
  if (picked && isInstalled(picked)) return picked
  const rec = recommended(models, ram)
  if (rec && isInstalled(rec)) return rec
  return models.find(isInstalled)
}

export function statuses(
  models: CatalogModel[],
  ram: number,
  pick: string | undefined,
  isInstalled: IsInstalled,
): ModelStatus[] {
  const rec = recommended(models, ram)
  const use = inUse(models, ram, pick, isInstalled)
  return models.map((model) => ({
    model,
    fits: model.minRamGB <= ram,
    recommended: model === rec,
    installed: isInstalled(model),
    inUse: model === use,
  }))
}
