// The Windows clipboard with every format on it. Electron's clipboard cannot save and put back
// copied files, or mark text as private.
import { setTimeout as sleep } from 'node:timers/promises'
import { MunshiError } from '../core/error'
import { api } from './win32'

type Contents = { format: number; data: Buffer }[]

const CF_UNICODETEXT = 13

/** Changes every time any app writes to the clipboard. */
export const clipboardSequence = (): number => api().GetClipboardSequenceNumber()

export async function readText(): Promise<string> {
  const text = await withClipboard(() => readFormat(CF_UNICODETEXT))
  return text ? text.toString('utf16le').replace(/\0[^]*$/, '') : ''
}

export const readAll = (): Promise<Contents> =>
  withClipboard(() => {
    const w = api()
    const live = ['DataObject', 'Ole Private Data'].map((name) => w.RegisterClipboardFormatW(name))
    const contents: Contents = []
    for (let format = w.EnumClipboardFormats(0); format; format = w.EnumClipboardFormats(format)) {
      // Skip what is not plain memory. Windows recreates bitmaps and the like from the formats that are.
      if (isHandle(format) || live.includes(format)) continue
      const data = readFormat(format)
      if (data) contents.push({ format, data })
    }
    return contents
  })

export const writeText = (text: string): Promise<void> =>
  writeAll([{ format: CF_UNICODETEXT, data: Buffer.from(`${text}\0`, 'utf16le') }])

/** Marked so that Windows keeps it out of the clipboard history and does not sync it to other devices. */
export const writeAll = (contents: Contents): Promise<void> =>
  withClipboard(() => {
    const w = api()
    w.EmptyClipboard()
    if (!contents.length) return
    for (const { format, data } of contents) writeFormat(format, data)
    writeFormat(w.RegisterClipboardFormatW('ExcludeClipboardContentFromMonitorProcessing'), Buffer.alloc(4))
  })

/** CF_BITMAP, CF_METAFILEPICT, CF_PALETTE, CF_ENHMETAFILE, and the display, private and GDI ranges. */
const isHandle = (format: number): boolean =>
  [2, 3, 9, 14].includes(format) || (format >= 0x80 && format <= 0x8f) || (format >= 0x200 && format <= 0x3ff)

async function withClipboard<T>(work: () => T): Promise<T> {
  const w = api()
  // Only one app can have it open at a time, normally for a few milliseconds.
  for (let attempt = 0; !w.OpenClipboard(0); attempt++) {
    if (attempt === 50) throw new MunshiError('Another app is using the clipboard. Try again.')
    await sleep(20)
  }
  try {
    return work()
  } finally {
    w.CloseClipboard()
  }
}

function readFormat(format: number): Buffer | undefined {
  const w = api()
  const memory = w.GetClipboardData(format)
  const size = memory ? Number(w.GlobalSize(memory)) : 0
  const source = size ? w.GlobalLock(memory) : null
  if (!source) return undefined
  const data = Buffer.alloc(size)
  w.copyOut(data, source, size)
  w.GlobalUnlock(memory)
  return data
}

function writeFormat(format: number, data: Buffer): void {
  const w = api()
  const memory = w.GlobalAlloc(0x0002, data.length) // GMEM_MOVEABLE
  const target = memory ? w.GlobalLock(memory) : null
  if (!target) throw new MunshiError('The PC is out of memory.')
  w.copyIn(target, data, data.length)
  w.GlobalUnlock(memory)
  // Once it is on the clipboard, Windows owns the memory.
  if (!w.SetClipboardData(format, memory)) w.GlobalFree(memory)
}
