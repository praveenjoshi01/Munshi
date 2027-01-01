// Command-line mode, the contract in section 6 of the Mac repository's SPEC.md. Runs without any window.
// Success: exit 0. Failure: nothing on stdout, one line on stderr, exit 1.
import { messageOf, MunshiError } from '../core/error'
import { download } from './downloader'
import { refine, stopEngine } from './engine'
import { findModel, isInstalled, modelStatuses, setPick } from './store'

async function run([command, ...rest]: string[]): Promise<string> {
  switch (command) {
    case '--models':
      return JSON.stringify(
        modelStatuses().map((s) => ({
          id: s.model.id,
          name: s.model.name,
          size_bytes: s.model.sizeBytes,
          fits: s.fits,
          recommended: s.recommended,
          installed: s.installed,
          in_use: s.inUse,
        })),
      )

    case '--download': {
      if (!rest.includes('--accept')) throw new MunshiError('Downloading a model needs your consent: add --accept.')
      const ids = rest.filter((a) => a !== '--accept')
      if (ids.length !== 1) throw new MunshiError('Usage: munshi-cli --download <id> --accept')
      const model = findModel(ids[0])
      if (isInstalled(model)) return model.id
      let shown = -1
      await download(model, {
        onProgress: (received, total) => {
          const percent = Math.floor((received * 100) / total)
          if (percent === shown) return
          shown = percent
          process.stderr.write(`Downloading ${model.name}: ${percent}%\r`)
        },
      })
      process.stderr.write('\n')
      return model.id
    }

    case '--use': {
      if (rest.length !== 1) throw new MunshiError('Usage: munshi-cli --use <id>')
      const model = findModel(rest[0])
      if (!isInstalled(model)) throw new MunshiError(`Model ${model.id} is not installed.`)
      setPick(model.id)
      return model.id
    }

    case '--fix':
    case '--polish':
      if (rest.length < 1) throw new MunshiError(`Usage: munshi-cli ${command} "<text>"`)
      return refine(rest[0], command === '--fix' ? 'fix' : 'polish')

    default:
      throw new MunshiError('Usage: munshi-cli --models | --download <id> --accept | --use <id> | --fix "<text>" | --polish "<text>"')
  }
}

for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP'] as const) {
  process.on(signal, () => void stopEngine().finally(() => process.exit(1)))
}

run(process.argv.slice(2))
  .then(
    (output) => ({ stream: process.stdout, line: output, code: 0 }),
    (e) => ({ stream: process.stderr, line: `Munshi: ${messageOf(e).replace(/\s+/g, ' ')}`, code: 1 }),
  )
  .then(async ({ stream, line, code }) => {
    await stopEngine()
    stream.write(`${line}\n`, () => process.exit(code))
  })
