// Deterministic interop fixture with synthetic, public inputs. Never use these bytes for pairing.
import { createCipheriv, createHash, createPrivateKey, createPublicKey, diffieHellman, hkdfSync } from "node:crypto"

const range = (lo, size = 32) => Buffer.from(Array.from({length: size}, (_, i) => lo + i))
const pair = raw => {
  const privateKey = createPrivateKey({
    key: Buffer.concat([Buffer.from("302e020100300506032b656e04220420", "hex"), raw]),
    format: "der",
    type: "pkcs8"
  })
  const publicKey = createPublicKey(privateKey)
  return { privateKey, publicKey, raw: publicKey.export({format: "der", type: "spki"}).subarray(-32) }
}
const desktop = pair(range(0))
const phone = pair(range(32))
const secret = range(64)
const id = createHash("sha256").update(secret).digest("hex")
const shared = diffieHellman({privateKey: phone.privateKey, publicKey: desktop.publicKey})
const info = Buffer.concat([Buffer.from("Barista/v1/"), desktop.raw, phone.raw])
const root = Buffer.from(hkdfSync("sha256", shared, secret, info, 32))
const requestKey = hkdfSync("sha256", root, id, "request", 32)
const nonce = range(96, 12)
const cipher = createCipheriv("chacha20-poly1305", requestKey, nonce, {authTagLength: 16})
cipher.setAAD(phone.raw)
const request = {
  command: {status: {}}, counter: 1, issued: "2027-01-15T08:00:00Z",
  nonce: "01234567-89AB-CDEF-0123-456789ABCDEF", revision: ""
}
const frame = Buffer.concat([phone.raw, nonce, cipher.update(JSON.stringify(request)), cipher.final(), cipher.getAuthTag()])
console.log(JSON.stringify({
  id, phoneKey: phone.raw.toString("base64"), root: root.toString("base64"), frame: frame.toString("base64")
}, null, 2))
