import assert from "node:assert/strict"
import { generateKeyPairSync, randomBytes, createHash, verify } from "node:crypto"
import { wake } from "./push.mjs"

const { privateKey, publicKey } = generateKeyPairSync("ec", {namedCurve: "P-256"})
const token = randomBytes(32).toString("hex")
const env = {
  APNS_KEY: privateKey.export({format: "pem", type: "pkcs8"}),
  APNS_TEAM: "EXAMPLE123", APNS_KEY_ID: "TESTKEY123", APNS_TOPIC: "org.example.phone",
  APNS_ALLOWED: createHash("sha256").update(token).digest("hex")
}
let calls = 0
async function mockAPNs(url, options) {
  calls++
  assert.equal(url, "https://api.sandbox.push.apple.com/3/device/" + token)
  assert.deepEqual(JSON.parse(options.body), {aps: {"content-available": 1}})
  assert.equal(options.headers["apns-priority"], "5")
  assert.equal(options.headers["apns-push-type"], "background")
  const [head, body, signature] = options.headers.authorization.slice(7).split(".")
  assert(verify("sha256", Buffer.from(head + "." + body), {key: publicKey, dsaEncoding: "ieee-p1363"}, Buffer.from(signature, "base64url")))
  return new Response()
}
assert.equal(await wake({}, token, mockAPNs), false)
assert.equal(await wake(env, "invalid", mockAPNs), false)
assert.equal(await wake(env, randomBytes(32).toString("hex"), mockAPNs), false)
assert.equal(calls, 0)
assert.equal(await wake(env, token, mockAPNs), true)
assert.equal(calls, 1)
console.log("PASS optional APNs allowlist, provider signature, headers and minimal background payload")
