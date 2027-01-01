// Fetches the llama.cpp runtime that Munshi bundles (Windows, x64) into vendor/engine/. It is the
// same release as the Mac app's (scripts/fetch_engine.sh), checked against a fixed SHA-256.
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { unzipSync } from 'fflate'

const TAG = 'b13358'
const URL = `https://github.com/ggml-org/llama.cpp/releases/download/${TAG}/llama-${TAG}-bin-win-cpu-x64.zip`
const SHA256 = 'ac4bc027dd63c53e43baf0f9eedaeeedafc0e4abe71e482c0443bbc22fc500c6'
// The server and what it loads. The ggml-cpu-* files are one per processor generation, chosen at run time.
const WANTED =
  /^(llama-server\.exe|(llama-server-impl|llama-common|llama|mtmd|ggml|ggml-base|ggml-cpu-\w+|libomp)\.dll|LICENSE.*)$/

const vendor = join(import.meta.dirname, '..', 'vendor')
const archive = join(vendor, `llama-${TAG}.zip`)
const engine = join(vendor, 'engine')
mkdirSync(vendor, { recursive: true })

if (!existsSync(archive)) {
  console.log(`Downloading ${URL}`)
  const response = await fetch(URL)
  if (!response.ok) throw new Error(`The download server answered HTTP ${response.status}`)
  writeFileSync(archive, Buffer.from(await response.arrayBuffer()))
}
const data = readFileSync(archive)
if (createHash('sha256').update(data).digest('hex') !== SHA256) {
  rmSync(archive)
  throw new Error('The checksum of the downloaded engine does not match. Run this again.')
}

rmSync(engine, { recursive: true, force: true })
mkdirSync(engine)
const files = unzipSync(data, { filter: (file) => WANTED.test(file.name) })
for (const [name, content] of Object.entries(files)) writeFileSync(join(engine, name), content)
writeFileSync(join(engine, 'LICENSE-llama.cpp'), readFileSync(join(import.meta.dirname, 'LICENSE-llama.cpp')))
console.log(`Engine ready in ${engine}`)
