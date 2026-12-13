import { spawn } from "node:child_process"
import { randomUUID } from "node:crypto"
import { createInterface } from "node:readline"
import { once } from "node:events"
import assert from "node:assert/strict"
import { createBridge } from "./portable.mjs"

let sessions = [{id: randomUUID(), source: "agent", title: "Private fixture", progress: 0.7}]
const actions = []
const bridge = createBridge({relay:"wss://relay.example.org/v1", control:true, "allow-stop-all":true}, (action, ...ids) => {
  if (action !== "status") actions.push(action)
  if (action === "timer") sessions.push({id: randomUUID(), source:"manual", expiresAt:new Date(Date.now()+900000).toISOString()})
  if (action === "cancel") sessions = sessions.filter(row => !ids.includes(row.id))
  return {ok:true, state:{sessions, history:[], battery:{percent:80}}}
})
const phone = spawn(".build/phone-probe", [], {timeout:10000})
const done = once(phone, "close")
phone.stdin.write(bridge.code() + "\n")
for await (const packet of createInterface({input:phone.stdout})) {
  const reply = bridge.answer(Buffer.from(packet, "base64"))
  phone.stdin.write(reply.toString("base64") + "\n")
}
assert.equal((await done)[0], 0)
assert.deepEqual(actions, ["timer","extend","cancel","cancel"])
bridge.revoke()
console.log("PASS Swift to Node pairing, authenticated status, timer, extend, targeted stop and opt-in Stop all")
