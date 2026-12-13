import assert from "node:assert/strict"
import { generateKeyPairSync, createPublicKey, createCipheriv, createDecipheriv, hkdfSync,
         diffieHellman, randomBytes, randomUUID } from "node:crypto"
import { createBridge, options } from "./portable.mjs"

const relay = "wss://relay.example.org/v1"
assert.throws(() => options(["--barista", "barista", "--relay", relay]))
assert.throws(() => options(["--barista", process.execPath, "--relay", relay]))
const desktop = process.platform === "win32" ? "C:\\barista.exe" : "/usr/bin/barista"
assert.throws(() => options(["--barista", desktop, "--relay", "ws://bad.example.org/v1"]))
assert.throws(() => options(["--barista", desktop, "--relay", relay, "--shell"]))
assert.throws(() => options(["--barista", desktop, "--relay", relay, "--allow-stop-all"]))
assert.equal(options(["--barista", desktop, "--relay", relay]).control, false)

const calls = []
const job = randomUUID()
const manual = randomUUID()
const state = { sessions: [{id: job, title: "PRIVATE", source: "agent", message: "PRIVATE"}],
  history: [{title: "PRIVATE", reason: "released", endedAt: new Date().toISOString()}], stopToken: "PRIVATE" }
function invoke(...args) {
  calls.push(args)
  if (args[0] === "usage") return {
    periods: [{id: "today", agents: [{agent: "claude", name: "PRIVATE", estimatedCost: 0.25, totalTokens: 25}],
      projects: [{name: "PRIVATE"}]}], limits: [] }
  if (args[0] === "timer") state.sessions.push({id: manual, source: "manual", expiresAt: new Date(Date.now()+60000).toISOString()})
  if (args[0] === "cancel") {
    const targets = args.slice(1)
    if (!targets.length || targets.some(id => !state.sessions.some(x => x.id === id))) return {ok:false}
    state.sessions = state.sessions.filter(x => !targets.includes(x.id))
  }
  if (args[0] === "stop") state.sessions = state.sessions.filter(x => args[1] !== "--all" && x.id !== args[1])
  return {ok: true, state}
}

const bridge = createBridge({relay, control: true, usage: true}, invoke)
function handset(bridge) {
  const invite = JSON.parse(bridge.code())
  const {privateKey, publicKey} = generateKeyPairSync("x25519")
  const raw = publicKey.export({type: "spki", format: "der"}).subarray(-32)
  const server = Buffer.from(invite.publicKey, "base64")
  const shared = diffieHellman({privateKey, publicKey: createPublicKey({
    key: Buffer.concat([Buffer.from("302a300506032b656e032100", "hex"), server]), format: "der", type: "spki"
  })})
  const root = hkdfSync("sha256", shared, Buffer.from(invite.secret, "base64"),
    Buffer.concat([Buffer.from("Barista/v1/"), server, raw]), 32)
  const key = purpose => hkdfSync("sha256", root, bridge.id, purpose, 32)
  let counter = 0
  return (command, revision = "", issued = new Date()) => {
    const iv = randomBytes(12), nonce = randomUUID().toUpperCase()
    const data = JSON.stringify({command, counter: ++counter, issued, nonce, revision})
    const box = createCipheriv("chacha20-poly1305", key("request"), iv)
    box.setAAD(raw)
    const frame = Buffer.concat([raw, iv, box.update(data), box.final(), box.getAuthTag()])
    return {frame, send() {
      const reply = bridge.answer(frame)
      const clear = createDecipheriv("chacha20-poly1305", key("reply"), reply.subarray(0, 12))
      clear.setAAD(Buffer.from(nonce))
      clear.setAuthTag(reply.subarray(-16))
      const text = Buffer.concat([clear.update(reply.subarray(12, -16)), clear.final()]).toString()
      assert(!text.includes("PRIVATE") && !text.includes(job) && !text.includes(manual))
      return JSON.parse(text)
    }}
  }
}
const first = handset(bridge)
const other = handset(bridge)
const status = first({status:{}})
const altered = Buffer.from(status.frame)
altered[55] ^= 1
assert.throws(() => bridge.answer(altered))
assert.throws(() => first({start:{minutes:15}}).send())
const reply = status.send()
assert.equal(reply.usage[0].tokens, 25)
assert.throws(() => status.send())
assert.throws(() => other({status:{}}).send())
assert.throws(() => first({status:{}}, "", new Date(0)).send())
assert.throws(() => bridge.code())
assert.throws(() => first({status:{}, start:{minutes: 60}}).send())
assert.throws(() => first({start:{minutes: 60, path: "--all"}}).send())
assert.throws(() => first({start:{minutes: 3}}).send())
const changed = first({start:{minutes:60}}, reply.revision).send()
assert(changed.snapshot.timer)
assert.deepEqual(calls.find(c => c[0] === "timer"), ["timer", "--minutes", "60"])
assert(first({stopTimer:{}}, reply.revision).send().rejected)
assert(!first({extend:{minutes:30}}, changed.revision).send().rejected)
assert.deepEqual(calls.find(c => c[0] === "extend"), ["extend", manual, "--minutes", "30"])
const end = first({stopTimer:{}}, changed.revision).send()
assert.equal(end.snapshot.tasks.length, 1)
assert.deepEqual(calls.filter(c => c[0] === "cancel"), [["cancel", manual]])
assert(first({stopTask:{id:job}}, end.revision).send().rejected)
assert(first({stopAll:{}}, end.revision).send().rejected)
assert(!calls.some(c => c.includes("--all")))
assert(!first({stopTask:{id:end.snapshot.tasks[0].id}}, end.revision).send().snapshot.awake)
assert.deepEqual(calls.filter(c => c[0] === "cancel").at(-1), ["cancel", job])
bridge.revoke()
assert.throws(() => first({status:{}}).send())
const readonly = createBridge({relay}, invoke)
const phone = handset(readonly)
const overview = phone({status:{}}).send()
assert.equal(overview.control, false)
assert.deepEqual(overview.usage, [])
assert(phone({start:{minutes:60}}, overview.revision).send().rejected)
// A job starting between status and the cancellation must survive the phone's Stop All.
const late = randomUUID(), scheduled = randomUUID()
state.sessions = [{id:scheduled, source:"application", title:"Scheduled hours"}, {id:manual, source:"manual"}]
const stops = createBridge({relay, control:true, "allow-stop-all":true}, (...args) => {
  if (args[0] === "cancel" || args[0] === "stop") state.sessions.push({id:late, source:"agent"})
  return invoke(...args)
})
const paired = handset(stops)
const listed = paired({status:{}}).send()
assert.equal(listed.snapshot.tasks[0].kind, "scheduled")
const result = paired({stopAll:{}}, listed.revision).send()
assert(!result.rejected)
assert.deepEqual(calls.filter(c => c[0] === "cancel").at(-1), ["cancel", scheduled, manual])
assert.deepEqual(state.sessions.map(s => s.id), [late])
assert(!calls.some(c => c.includes("--all")))
const forged = paired({stopTask:{id:listed.snapshot.tasks[0].id}}, result.revision).send()
assert(forged.rejected)
assert.deepEqual(state.sessions.map(s => s.id), [late])
console.log("PASS portable pairing, integrity, replay, redaction, CLI isolation, permission and revocation checks")
