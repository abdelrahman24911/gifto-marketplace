import { createDecipheriv } from 'node:crypto'
import { createReadStream, createWriteStream, openSync, readSync, closeSync, statSync, renameSync, unlinkSync } from 'node:fs'
import { once } from 'node:events'
import { finished } from 'node:stream/promises'
import { resolve } from 'node:path'

const [, , inputArg, outputArg] = process.argv
if (!inputArg || !outputArg) {
  console.error('usage: node decrypt.mjs <input> <output>')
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
const size = statSync(input).size
if (size < 36) {
  console.error('encrypted file is too short')
  process.exit(1)
}

const fd = openSync(input, 'r')
const header = Buffer.alloc(20)
readSync(fd, header, 0, 20, 0)
const tag = Buffer.alloc(16)
readSync(fd, tag, 0, 16, size - 16)
closeSync(fd)

if (header.subarray(0, 8).toString('ascii') !== 'GIFTOBK1') {
  console.error('bad file magic')
  process.exit(1)
}

const iv = header.subarray(8, 20)
const decipher = createDecipheriv('aes-256-gcm', key, iv)
decipher.setAuthTag(tag)
const ciphertextLength = size - 36
const tmp = `${output}.${process.pid}.tmp`
const out = createWriteStream(tmp, { flags: 'wx' })

try {
  if (ciphertextLength > 0) {
    const rs = createReadStream(input, { start: 20, end: size - 17 })
    for await (const chunk of rs) {
      const dec = decipher.update(chunk)
      if (dec.length > 0 && !out.write(dec)) await once(out, 'drain')
    }
  }
  const final = decipher.final()
  if (final.length > 0 && !out.write(final)) await once(out, 'drain')
  out.end()
  await finished(out)
  renameSync(tmp, output)
  console.log(`decrypted ${input} -> ${output}`)
} catch (err) {
  out.destroy()
  try {
    unlinkSync(tmp)
  } catch {}
  console.error(err.message)
  process.exit(1)
}
