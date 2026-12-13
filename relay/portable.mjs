// Interactive Windows/Linux companion for a running Barista desktop. All pairing state
// belongs to this process. It never opens a listening socket or persists the invitation.
import { createHash, createHmac, generateKeyPairSync, createPublicKey, createCipheriv, createDecipheriv,
         hkdfSync, diffieHellman, randomBytes } from "node:crypto"
import { execFileSync } from "node:child_process"
import { basename, isAbsolute } from "node:path"
import { pathToFileURL } from "node:url"
import { parseArgs } from "node:util"

const invalid = () => { throw new Error("Invalid request") }
const iso = time => new Date(time).toISOString().replace(/\.\d+Z$/, "Z")
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i
const fields = (o, keys) => o && typeof o === "object" && !Array.isArray(o) &&
  Object.keys(o).length === keys.length && keys.every(key => Object.hasOwn(o, key))

export function options(args) {
  const {values} = parseArgs({args, options: {
    barista: {type:"string"}, relay: {type:"string"}, control: {type:"boolean", default:false},
    usage: {type:"boolean", default:false}, "allow-stop-all": {type:"boolean", default:false}
  }})
  const target = new URL(values.relay)
  if (target.protocol !== "wss:" || target.username || target.password || target.port ||
      target.pathname !== "/v1" || target.search || target.hash || target.href.length > 240 ||
      !isAbsolute(values.barista) || basename(values.barista).toLowerCase() !== (process.platform === "win32" ? "barista.exe" : "barista") ||
      (values["allow-stop-all"] && !values.control)) invalid()
  return {...values, relay: target.href}
}

function validate(command) {
  const action = Object.keys(command)[0]
  if (!fields(command, [action])) invalid()
  const payload = command[action]
  switch (action) {
    case "status": case "stopAll": case "stopTimer":
      if (!fields(payload, [])) invalid()
      break
    case "start": case "extend":
      if (!fields(payload, ["minutes"]) ||
          !(action === "start" ? [0, 15, 60, 240] : [15, 30, 60]).includes(payload.minutes)) invalid()
      break
    case "stopTask":
      if (!fields(payload, ["id"]) || typeof payload.id !== "string" || payload.id.length > 64) invalid()
      break
    default: invalid()
  }
  return action
}

function projectUsage(report) {
  const usage = [], limits = []
  const agents = new Map([["claude", "Claude Code"], ["codex", "Codex"], ["cursor", "Cursor"]])
  const periods = new Map([["today", "Today"], ["week", "This week"], ["month", "This month"]])
  for (const period of report.periods) {
    if (!periods.has(period.id)) continue
    for (const row of period.agents) {
      if (!agents.has(row.agent) || !Number.isSafeInteger(row.totalTokens)) continue
      usage.push({period: periods.get(period.id), agent: agents.get(row.agent), tokens: row.totalTokens,
        cost: Number.isFinite(row.estimatedCost) ? row.estimatedCost : null})
    }
  }
  for (const plan of report.limits) {
    if (!agents.has(plan.agent) || !plan.available) continue
    for (const window of plan.windows.slice(0, 2)) {
      if (!Number.isFinite(window.usedPercent)) continue
      const label = window.windowMinutes === 10080 ? "Weekly" : window.windowMinutes === 300 ? "5-hour" : "Window " + (limits.length + 1)
      limits.push({agent: plan.agent, name: agents.get(plan.agent), label, usedPercent: window.usedPercent,
        resetsAt: window.resetsAt ? iso(window.resetsAt) : null, pace: window.pace === "over" ? "over" : null})
    }
  }
  return {usage, limits}
}

function phoneState(state, peer, settings, report) {
  const {usage, limits} = report
  const token = value => createHmac("sha256", peer.ids).update(value).digest("base64")
  const reasons = new Map([["expired", "Timer finished"], ["released", "Work finished"], ["processExited", "Process finished"],
    ["batteryLow", "Battery protection"], ["stopped", "Stopped"], ["appQuit", "App quit"], ["powerError", "Power management error"]])
  const manual = state.sessions.find(s => s.source === "manual")
  const tasks = state.sessions.filter(s => s.source !== "manual").map(s => {
    const scheduled = s.source === "application" && !s.processID && s.title === "Scheduled hours"
    const kind = scheduled ? "scheduled" : s.source === "command" ? "command" : s.source === "agent" ? "agent" : "app"
    return {id: token(s.id), title: kind.charAt(0).toUpperCase() + kind.slice(1), kind,
      endsAt: s.expiresAt ? iso(s.expiresAt) : null, progress: Number.isFinite(s.progress) ? s.progress : null}
  })
  const timer = manual ? {endsAt: manual.expiresAt ? iso(manual.expiresAt) : null, indefinite: !manual.expiresAt} : null
  const revision = token(JSON.stringify([state.stopToken, state.sessions.map(s => s.id).sort(), timer]))
  const windows = process.platform === "win32"
  return {
    name: windows ? "Windows PC" : "Linux PC", platform: windows ? "windows" : "linux",
    control: Boolean(settings.control), rejected: false, revision, usage,
    battery: Number.isInteger(state.battery?.percent) ? state.battery.percent : null,
    history: state.history.slice(0, 10).map(s => ({ended: iso(s.endedAt), reason: reasons.get(s.reason) || "Session ended"})),
    snapshot: {generatedAt: iso(Date.now()), awake: state.sessions.length > 0, tasks, timer, limits}
  }
}

function control(settings, command, action, state, peer, invoke) {
  const manual = state.sessions.find(s => s.source === "manual")
  const target = id => {
    if (typeof id !== "string" || !uuid.test(id)) invalid()
    return id
  }
  switch (action) {
    case "start":
      if (manual) invalid()
      return invoke("timer", "--minutes", String(command.start.minutes))
    case "extend":
      if (!manual?.expiresAt) invalid()
      return invoke("extend", target(manual.id), "--minutes", String(command.extend.minutes))
    case "stopTimer": return invoke("cancel", target(manual?.id))
    case "stopTask": {
      const task = state.sessions.find(s => s.source !== "manual" &&
        createHmac("sha256", peer.ids).update(s.id).digest("base64") === command.stopTask.id)
      return invoke("cancel", target(task?.id))
    }
    case "stopAll":
      // Bind the operation to the confirmed snapshot. New work may start before the CLI runs.
      if (!settings["allow-stop-all"] || !state.sessions.length || state.sessions.length > 64) invalid()
      return invoke("cancel", ...state.sessions.map(s => target(s.id)))
    default: invalid()
  }
}

export function createBridge(settings, invoke) {
  let desktop = generateKeyPairSync("x25519")
  const secret = randomBytes(32)
  const id = createHash("sha256").update(secret).digest("hex")
  const expires = Date.now() + 300000
  const publicKey = desktop.publicKey.export({type:"spki", format:"der"}).subarray(-32)
  let client, revoked = false, lastUsage = 0, report = {usage: [], limits: []}
  function derive(phoneKey) {
    const phone = createPublicKey({format: "der", type: "spki",
      key: Buffer.concat([Buffer.from("302a300506032b656e032100","hex"), phoneKey])})
    const shared = diffieHellman({privateKey: desktop.privateKey, publicKey: phone})
    const info = Buffer.concat([Buffer.from("Barista/v1/"), publicKey, phoneKey])
    const root = hkdfSync("sha256", shared, secret, info, 32)
    const key = purpose => Buffer.from(hkdfSync("sha256", root, id, purpose, 32))
    return {phoneKey: Buffer.from(phoneKey), request: key("request"), reply: key("reply"), ids: key("ids"), counter: 0}
  }
  function status() {
    const reply = invoke("status")
    if (!reply.ok || !Array.isArray(reply.state?.sessions)) invalid()
    return reply.state
  }
  return {
    id, expires,
    get paired() { return !!client },
    code() {
      if (revoked || client || Date.now() >= expires) invalid()
      return JSON.stringify({version:1, relay:settings.relay, expires:iso(expires),
        publicKey:publicKey.toString("base64"), secret:secret.toString("base64")})
    },
    revoke() {
      revoked = true
      desktop = undefined
      secret.fill(0)
      if (client) for (const key of [client.ids, client.request, client.reply]) key.fill(0)
      client = undefined
    },
    answer(frame) {
      if (revoked || (!client && Date.now() >= expires) || frame.length < 61 || frame.length > 4096) invalid()
      const phoneKey = frame.subarray(0, 32)
      const peer = client ?? derive(phoneKey)
      if (!peer.phoneKey.equals(phoneKey)) invalid()
      const box = createDecipheriv("chacha20-poly1305", peer.request, frame.subarray(32, 44))
      box.setAuthTag(frame.subarray(-16))
      box.setAAD(phoneKey)
      const request = JSON.parse(Buffer.concat([box.update(frame.subarray(44, -16)), box.final()]).toString())
      if (!Number.isSafeInteger(request.counter) || request.counter <= peer.counter ||
          typeof request.issued !== "string" || !(Math.abs(Date.parse(request.issued) - Date.now()) <= 30000) ||
          typeof request.nonce !== "string" || !uuid.test(request.nonce)) invalid()
      const action = validate(request.command)
      if (!client && action !== "status") invalid()
      client = peer
      desktop = undefined
      secret.fill(0)
      client.counter = request.counter
      let state = status()
      let rejected = false
      if (action !== "status") {
        if (!settings.control || request.revision !== phoneState(state, peer, settings, report).revision) rejected = true
        else {
          try { rejected = !control(settings, request.command, action, state, peer, invoke).ok }
          catch { rejected = true }
          state = status()
        }
      }
      if (settings.usage && Date.now() - lastUsage > 60000) {
        lastUsage = Date.now()
        try { report = projectUsage(invoke("usage")) }
        catch { report = {usage: [], limits: []} }
      }
      const result = phoneState(state, peer, settings, report)
      result.rejected = rejected
      const iv = randomBytes(12)
      const reply = createCipheriv("chacha20-poly1305", peer.reply, iv)
      reply.setAAD(Buffer.from(request.nonce.toUpperCase()))
      return Buffer.concat([iv, reply.update(JSON.stringify(result)), reply.final(), reply.getAuthTag()])
    }
  }
}

function run(settings) {
  if (!process.stdout.isTTY || !process.stdin.isTTY || typeof WebSocket === "undefined") invalid()
  const invoke = (...args) => JSON.parse(execFileSync(settings.barista, [...args, "--no-launch", "--json"], {
    shell:false, windowsHide:true, timeout:3500, maxBuffer:4 * 1024 * 1024, encoding:"utf8", stdio:["ignore", "pipe", "pipe"]
  }))
  if (!invoke("status").ok) invalid()
  const bridge = createBridge(settings, invoke)
  let socket, retry, stopped = false, backoff = 1000
  const output = line => process.stdout.write(line + "\n")
  const clear = () => process.stdout.write("\x1b[2J\x1b[H")
  function revoke() {
    if (stopped) return
    stopped = true
    bridge.revoke()
    clearTimeout(retry)
    clearTimeout(deadline)
    socket?.close()
    process.stdout.write("\x1b[?1049l")
    output("Phone pairing revoked. Existing awake sessions retain their timers.")
    process.exit(0)
  }
  const deadline = setTimeout(() => { if (!bridge.paired) revoke() }, 300000)
  process.stdout.write("\x1b[?1049h")
  process.stdin.setEncoding("utf8")
  process.stdin.on("data", text => { if (text.trim().toLowerCase() === "revoke") revoke() })
  process.stdin.on("end", revoke)
  process.on("SIGINT", revoke)
  process.on("SIGTERM", revoke)
  function connect() {
    if (stopped) return
    socket = new WebSocket(settings.relay, ["coffee-v1", "computer", bridge.id])
    socket.binaryType = "arraybuffer"
    let last = 0
    socket.onopen = () => {
      backoff = 1000
      clear()
      if (!bridge.paired) {
        output("Private pairing code. Paste into Barista on iPhone within five minutes. Do not share or record it.")
        output(bridge.code())
      }
      output("Type revoke and press Enter to disconnect.")
    }
    socket.onmessage = event => {
      if (!(event.data instanceof ArrayBuffer) || Date.now() - last < 300 || stopped) return
      last = Date.now()
      const first = !bridge.paired
      try { socket.send(bridge.answer(Buffer.from(event.data))) }
      catch { /* Reject malformed traffic without logging private CLI data. */ }
      if (first && bridge.paired) {
        clear()
        output("Paired · " + bridge.id.slice(0, 6) + (settings.control ? " · Controls on" : " · Read only"))
        output("Type revoke and press Enter to disconnect.")
      }
    }
    socket.onerror = () => socket.close()
    socket.onclose = () => {
      if (stopped) return
      clear()
      output("Relay offline. Reconnecting. Type revoke to cancel.")
      retry = setTimeout(connect, backoff)
      backoff = Math.min(backoff * 2, 60000)
    }
  }
  connect()
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { run(options(process.argv.slice(2))) }
  catch {
    console.error("Use an interactive terminal with Node 24, a running desktop, --barista ABSOLUTE_PATH --relay wss://HOST/v1 [--control] [--allow-stop-all] [--usage].")
    process.exitCode = 1
  }
}
