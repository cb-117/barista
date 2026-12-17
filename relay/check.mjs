import assert from "node:assert/strict"
import { randomBytes } from "node:crypto"
import { once } from "node:events"

const endpoint = "ws://127.0.0.1:8799/v1"
const room = () => randomBytes(32).toString("hex")
function socket(role, id) {
  return new WebSocket(endpoint, ["coffee-v1", role, id])
}
async function connect(role, id) {
  const ws = socket(role, id)
  ws.binaryType = "arraybuffer"
  await once(ws, "open", {signal: AbortSignal.timeout(3000)})
  return ws
}
async function rejected(role, id) {
  const ws = socket(role, id)
  ws.binaryType = "arraybuffer"
  const result = await Promise.race(["open", "error"].map(event =>
    new Promise(resolve => ws.addEventListener(event, () => resolve(event)))))
  assert.equal(result, "error")
}
const deadline = setTimeout(() => process.exit(1), 10000)
const id = room()
await rejected("phone", id)
await rejected("computer", "bad")
const computer = await connect("computer", id)
await rejected("computer", id)
const phone = await connect("phone", id)
await rejected("phone", room())
const cipher = randomBytes(256)
const read = once(computer, "message")
phone.send(cipher)
assert.deepEqual(Buffer.from((await read)[0].data), cipher)
const response = once(phone, "message")
computer.send(cipher)
assert.deepEqual(Buffer.from((await response)[0].data), cipher)
const closed = once(phone, "close")
phone.send("plaintext")
assert.equal((await closed)[0].code, 1008)
computer.close()
clearTimeout(deadline)
console.log("PASS relay rejects unpaired peers, duplicate computers and plaintext, forwards binary within room")
