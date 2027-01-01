// The bundled model runtime (llama-server) as a child process on 127.0.0.1. Text never goes further.
import { type ChildProcess, spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { request } from 'node:http'
import { createServer } from 'node:net'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'
import { isLoopback } from '../core/catalog'
import { messageOf, MunshiError } from '../core/error'
import type { Mode } from '../core/refinement'
import { refineWithTone, type Tone } from '../core/tones'
import { modelInUse, modelPath } from './store'
import { killWithParent } from './win32'

const HEALTH_TIMEOUT_MS = 120_000
// Laptops without a fast GPU can need minutes for a long passage.
const REPLY_TIMEOUT_MS = 300_000

interface Running {
  child: ChildProcess
  model: string
  /** Settles when the model has loaded, or could not. */
  base: Promise<URL>
  loaded: boolean
}

export type EngineState = 'off' | 'loading' | 'ready'

let running: Running | undefined
let onChange = (): void => {}

export function engineState(): EngineState {
  if (!running || !isAlive(running.child)) return 'off'
  return running.loaded ? 'ready' : 'loading'
}

export const onEngineChange = (listener: () => void): void => void (onChange = listener)

/** Loads the model in use ahead of time, so that the first shortcut does not have to wait for it. */
export async function warmUp(): Promise<void> {
  if (!externalEngine()) await ownEngine()
}

export async function refine(text: string, mode: Mode, tone: Tone = 'original', signal?: AbortSignal): Promise<string> {
  return refineWithTone(text, mode, tone, async (system, user) => {
    const base = externalEngine() ?? (await ownEngine())
    signal?.throwIfAborted()
    return chat(base, system, user, signal)
  })
}

/** MUNSHI_ENGINE: an engine that is already running, only ever on this PC. */
function externalEngine(): URL | undefined {
  const address = process.env.MUNSHI_ENGINE
  if (!address) return undefined
  const url = URL.canParse(address) ? new URL(address) : undefined
  if (url?.protocol !== 'http:' || !isLoopback(url)) {
    throw new MunshiError('MUNSHI_ENGINE must be an http address on this PC.')
  }
  return url
}

function engineBinary(): string {
  if (process.env.MUNSHI_ENGINE_BIN) return process.env.MUNSHI_ENGINE_BIN
  const name = process.platform === 'win32' ? 'llama-server.exe' : 'llama-server'
  // Installed: <resources>/app.asar/out/main next to <resources>/engine. Development: windows/out/main.
  const installed = join(__dirname, '../../../engine', name)
  return existsSync(installed) ? installed : join(__dirname, '../../vendor/engine', name)
}

async function ownEngine(): Promise<URL> {
  const model = modelInUse()
  if (!model) throw new MunshiError('No model is installed yet. Open Munshi and download one first.')
  const path = modelPath(model)
  if (running?.model === path && isAlive(running.child)) return running.base
  await stopEngine()

  const port = await freePort()
  // Another call may have started it in the meantime.
  if (running) return ownEngine()
  const child = spawn(
    engineBinary(),
    // One request at a time, so one slot: it gets the whole context and uses the least memory.
    ['-m', path, '--host', '127.0.0.1', '--port', String(port), '--reasoning', 'off', '-c', '4096', '-np', '1'],
    { stdio: 'ignore', windowsHide: true },
  )
  if (child.pid) killWithParent(child.pid)
  child.on('exit', () => onChange())
  const current: Running = { child, model: path, loaded: false, base: untilHealthy(child, port) }
  running = current
  onChange()
  try {
    const base = await current.base
    current.loaded = true
    return base
  } catch (e) {
    if (running === current) await stopEngine()
    throw e
  } finally {
    onChange()
  }
}

async function untilHealthy(child: ChildProcess, port: number): Promise<URL> {
  let spawnError: Error | undefined
  child.on('error', (e) => (spawnError = e))
  const base = new URL(`http://127.0.0.1:${port}`)
  const deadline = Date.now() + HEALTH_TIMEOUT_MS
  while (true) {
    const status = await http('GET', new URL('/health', base), 2000).then((r) => r.status, () => 0)
    if (spawnError) throw new MunshiError(`Could not start the model engine: ${spawnError.message}`)
    if (!isAlive(child)) throw new MunshiError(exitReason(child.exitCode))
    if (status === 200) return base
    if (Date.now() >= deadline) throw new MunshiError('The model engine did not become ready within 120 seconds.')
    await sleep(200)
  }
}

const isAlive = (child: ChildProcess): boolean =>
  child.pid !== undefined && child.exitCode === null && child.signalCode === null

function exitReason(code: number | null): string {
  // STATUS_DLL_NOT_FOUND: the engine needs Microsoft's C++ runtime, which nearly every PC already has.
  if (code !== null && code >>> 0 === 0xc0000135) {
    return 'The model engine needs the Microsoft Visual C++ runtime. Install it from https://aka.ms/vs/17/release/vc_redist.x64.exe'
  }
  return 'The model engine stopped before it was ready. The PC may be low on memory.'
}

export async function stopEngine(): Promise<void> {
  const child = running?.child
  running = undefined
  if (!child || !isAlive(child)) return
  const exited = new Promise((resolve) => child.once('exit', resolve))
  child.kill()
  const force = setTimeout(() => child.kill('SIGKILL'), 5000)
  await exited
  clearTimeout(force)
}

function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = createServer()
    server.once('error', reject)
    server.listen(0, '127.0.0.1', () => {
      const address = server.address()
      server.close(() => resolve(typeof address === 'object' && address ? address.port : 0))
    })
  })
}

async function chat(base: URL, system: string, user: string, signal?: AbortSignal): Promise<string> {
  const body = JSON.stringify({
    stream: false,
    temperature: 0.2,
    messages: [
      { role: 'system', content: system },
      { role: 'user', content: user },
    ],
  })
  let response: { status: number; body: string }
  try {
    response = await http('POST', new URL('/v1/chat/completions', base), REPLY_TIMEOUT_MS, body, signal)
  } catch (e) {
    throw new MunshiError(`The local model did not answer: ${messageOf(e)}`)
  }
  let json
  try {
    json = JSON.parse(response.body)
  } catch {
    json = undefined
  }
  if (json?.error) {
    const detail = typeof json.error === 'string' ? json.error : (json.error.message ?? 'unknown error')
    throw new MunshiError(`The local model reported an error: ${detail}`)
  }
  if (response.status !== 200) throw new MunshiError(`The local model answered HTTP ${response.status}.`)
  const content = json?.choices?.[0]?.message?.content
  if (typeof content !== 'string') throw new MunshiError('Empty reply from the local model.')
  return content
}

/** Plain node:http, because it never sends loopback traffic through a proxy. */
function http(
  method: string,
  url: URL,
  timeoutMs: number,
  body?: string,
  cancel?: AbortSignal,
): Promise<{ status: number; body: string }> {
  return new Promise((resolve, reject) => {
    const timeout = AbortSignal.timeout(timeoutMs)
    const signal = cancel ? AbortSignal.any([timeout, cancel]) : timeout
    const headers = body === undefined ? {} : { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) }
    const req = request(url, { method, signal, headers, agent: false }, (res) => {
      const chunks: Buffer[] = []
      res.on('data', (chunk: Buffer) => chunks.push(chunk))
      res.on('end', () => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks).toString('utf8') }))
      res.on('error', reject)
    })
    req.on('error', reject)
    req.end(body)
  })
}
