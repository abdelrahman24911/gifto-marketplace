import { createCipheriv, randomBytes } from 'node:crypto'
import { createReadStream, createWriteStream, renameSync, unlinkSync } from 'node:fs'
import { once } from 'node:events'
import { finished } from 'node:stream/promises'
import { resolve } from 'node:path'

const [, , inputArg, outputArg] = process.argv
if (!inputArg || !outputArg) {
  console.error('usage: node encrypt.mjs <input> <output>')
  process.exit(2)
}

const keyB64 = process.env.GIFTO_BACKUP_KEY
if (!keyB64) {
  console.error('GIFTO_BACKUP_KEY is not set')
  process.exit(2)
}

const key = Buffer.from(keyB64, 'base64')
if (key.length !== 32) {
  console.error('GIFTO_BACKUP_KEY must decode to 32 bytes')
  process.exit(2)
}

const input = resolve(inputArg)
const output = resolve(outputArg)
const tmp = `${output}.${process.pid}.tmp`
const magic = Buffer.from('GIFTOBK1', 'ascii')
const iv = randomBytes(12)
const cipher = createCipheriv('aes-256-gcm', key, iv)
const out = createWriteStream(tmp, { flags: 'wx' })

try {
  out.write(magic)
  out.write(iv)
  for await (const chunk of createReadStream(input)) {
    const enc = cipher.update(chunk)
    if (enc.length > 0 && !out.write(enc)) await once(out, 'drain')
  }
  const final = cipher.final()
  if (final.length > 0 && !out.write(final)) await once(out, 'drain')
  out.end(cipher.getAuthTag())
  await finished(out)
  renameSync(tmp, output)
  console.log(`encrypted ${input} -> ${output}`)
} catch (err) {
  out.destroy()
  try {
    unlinkSync(tmp)
  } catch {}
  console.error(err.message)
  process.exit(1)
}
