// The platform-neutral Fix/Polish pipeline: core/README.md in the Mac repository, "Pipeline".
// It mirrors Sources/MunshiCore/Core.swift there and must give the same result for the same input.
import fixPrompt from '../../shared/prompts/fix.txt?raw'
import polishPrompt from '../../shared/prompts/polish.txt?raw'
import { MunshiError } from './error'

export type Mode = 'fix' | 'polish'

/** Receives exactly two messages and returns the model's reply. */
export type Complete = (system: string, user: string) => Promise<string>

const OPEN = '<text>'
const CLOSE = '</text>'

/** The provided instructions, whatever line endings git checked them out with. */
const instructions = (raw: string): string => raw.replace(/\r\n/g, '\n').replace(/\n+$/, '')

export const systemPrompt: Record<Mode, string> = {
  fix: instructions(fixPrompt),
  polish: instructions(polishPrompt),
}

export const userMessage = (core: string): string => `${OPEN}\n${core}\n${CLOSE}`

/** Blank text is returned unchanged without calling the model. */
export const refine = (text: string, mode: Mode, complete: Complete): Promise<string> =>
  edit(text, systemPrompt[mode], mode, complete)

/** The pipeline with any instructions. `limits` names the mode whose edit check applies. */
export async function edit(text: string, system: string, limits: Mode, complete: Complete): Promise<string> {
  const core = text.trim()
  if (!core) return text
  const cleaned = clean(await complete(system, userMessage(core)), core)
  if (!cleaned) throw new MunshiError('Empty reply from the local model.')
  if (!looksLikeEdit(cleaned, core, limits)) {
    throw new MunshiError("The model's reply was not an edit of your text, so nothing was changed.")
  }
  const start = text.indexOf(core)
  return text.slice(0, start) + cleaned + text.slice(start + core.length)
}

/** Trims the reply and strips echoed markers, a wrapping code fence, then wrapping quotes. */
export function clean(reply: string, original: string): string {
  let s = reply.trim()
  if (s.startsWith(OPEN)) s = s.slice(OPEN.length)
  if (s.endsWith(CLOSE)) s = s.slice(0, -CLOSE.length)
  s = s.trim()
  if (s.length > 6 && s.startsWith('```') && s.endsWith('```')) {
    s = s.slice(3, -3)
    const newline = s.indexOf('\n')
    if (newline >= 0 && !s.slice(0, newline).includes(' ')) s = s.slice(newline + 1)
    s = s.trim()
  }
  for (const [open, close] of [['"', '"'], ['“', '”']]) {
    if (s.length > 1 && s.startsWith(open) && s.endsWith(close) && !original.startsWith(open)) s = s.slice(1, -1)
  }
  return s
}

const graphemes = new Intl.Segmenter()

/** Characters as a reader counts them (like Swift's `count`), so Hindi is measured as on the Mac. */
function characterCount(s: string): number {
  let n = 0
  for (const _ of graphemes.segment(s)) n++
  return n
}

/** A reply far longer or shorter than the input means the model answered the text instead of editing it. */
export function looksLikeEdit(output: string, input: string, mode: Mode): boolean {
  const n = characterCount(input)
  const m = characterCount(output)
  return mode === 'fix' ? m >= n * 0.5 - 20 && m <= n * 1.5 + 20 : m >= n * 0.3 - 20 && m <= n * 3 + 40
}
