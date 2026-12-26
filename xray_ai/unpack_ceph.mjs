// CephViT's download is encrypted with a key its authors print in their README.
//   node unpack_ceph.mjs <best.pt.enc> <out.pt> <key>
import { createDecipheriv } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'

const [from, to, key] = process.argv.slice(2)
const all = readFileSync(from) // nonce (12), data, tag (16)
const d = createDecipheriv('aes-256-gcm', Buffer.from(key, 'utf8'), all.subarray(0, 12))
d.setAuthTag(all.subarray(-16))
const out = d.update(all.subarray(12, -16))
d.final() // throws if one byte is wrong
writeFileSync(to, gunzipSync(out))
