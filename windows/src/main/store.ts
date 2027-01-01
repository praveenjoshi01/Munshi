// Where Munshi keeps its files, the settings, and the catalogue as it applies to this PC.
import { mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs'
import { homedir, totalmem } from 'node:os'
import { join } from 'node:path'
import shippedCatalog from '../../shared/catalog.json?raw'
import { type CatalogModel, inUse, type ModelStatus, parseCatalog, statuses } from '../core/catalog'
import { MunshiError } from '../core/error'

// LOCALAPPDATA, not APPDATA: multi-gigabyte models must not roam between PCs.
export const homeDir = (): string =>
  process.env.MUNSHI_HOME || join(process.env.LOCALAPPDATA || join(homedir(), 'AppData', 'Local'), 'Munshi')

export const modelsDir = (): string => join(homeDir(), 'models')
export const modelPath = (m: CatalogModel): string => join(modelsDir(), m.file)
const settingsFile = (): string => join(homeDir(), 'settings.json')

function readSettings(): Record<string, unknown> {
  try {
    const value = JSON.parse(readFileSync(settingsFile(), 'utf8'))
    return value && typeof value === 'object' && !Array.isArray(value) ? value : {}
  } catch {
    return {}
  }
}

function pickedModel(): string | undefined {
  const id = readSettings().model
  return typeof id === 'string' ? id : undefined
}

function saveSetting(key: string, value: unknown): void {
  mkdirSync(homeDir(), { recursive: true })
  const temporary = `${settingsFile()}.tmp`
  writeFileSync(temporary, JSON.stringify({ ...readSettings(), [key]: value }, null, 2))
  renameSync(temporary, settingsFile())
}

export const setPick = (id: string): void => saveSetting('model', id)

/** Whether to show the new text first, instead of inserting it straight away. */
export const askBeforeInserting = (): boolean => readSettings().askBeforeInserting !== false
export const setAskBeforeInserting = (on: boolean): void => saveSetting('askBeforeInserting', on)

/** Whether to show the shortcuts next to text that was just selected. */
export const showShortcuts = (): boolean => readSettings().showShortcuts !== false
export const setShowShortcuts = (on: boolean): void => saveSetting('showShortcuts', on)

export function loadCatalog(): CatalogModel[] {
  const override = process.env.MUNSHI_CATALOG
  if (!override) return parseCatalog(shippedCatalog)
  let json: string
  try {
    json = readFileSync(override, 'utf8')
  } catch {
    throw new MunshiError('The model catalogue is missing or invalid.')
  }
  return parseCatalog(json)
}

export function findModel(id: string): CatalogModel {
  const model = loadCatalog().find((m) => m.id === id)
  if (!model) throw new MunshiError(`Unknown model id: ${id}`)
  return model
}

export function ramGB(): number {
  const override = (process.env.MUNSHI_RAM_GB ?? '').trim()
  if (/^\d+$/.test(override) && Number(override) > 0) return Number(override)
  return Math.round(totalmem() / 2 ** 30)
}

export function isInstalled(m: CatalogModel): boolean {
  const info = statSync(modelPath(m), { throwIfNoEntry: false })
  return info !== undefined && info.isFile() && info.size === m.sizeBytes
}

export const modelInUse = (): CatalogModel | undefined => inUse(loadCatalog(), ramGB(), pickedModel(), isInstalled)

export const modelStatuses = (): ModelStatus[] => statuses(loadCatalog(), ramGB(), pickedModel(), isInstalled)
