import { allowed, wake } from "./push.mjs"
import { DurableObject } from "cloudflare:workers"

// Rooms carry single-pair ciphertext. Neither payloads nor permissions are stored here.
// The routing capability travels as a subprotocol to keep it out of request URLs.
export default {
  async fetch(request, env) {
    if (new URL(request.url).pathname !== "/v1" || request.method !== "GET") return new Response(null, {status: 404})
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket" || request.headers.has("Origin")) {
      return new Response(null, {status: 400})
    }
    const parts = request.headers.get("Sec-WebSocket-Protocol")?.split(",").map(s => s.trim()) || []
    const [version, role, room] = parts
    if (parts.length !== 3 || version !== "coffee-v1" || !["computer", "phone"].includes(role) ||
        !/^[0-9a-f]{64}$/.test(room)) return new Response(null, {status: 400})
    return env.ROOMS.getByName(room).fetch(request)
  }
}

export class PairRoom extends DurableObject {
  async fetch(request) {
    const role = request.headers.get("Sec-WebSocket-Protocol").split(",")[1].trim()
    if (role === "phone" && !this.peers("computer").length) return new Response(null, {status: 503})
    if (this.peers(role).length) return new Response(null, {status: 409})
    const {0: client, 1: server} = new WebSocketPair()
    this.ctx.acceptWebSocket(server, [role])
    server.serializeAttachment({role, start: Date.now(), count: 0})
    return new Response(null, {status: 101, webSocket: client, headers: {"Sec-WebSocket-Protocol": "coffee-v1"}})
  }

  peers(role) {
    return this.ctx.getWebSockets(role).filter(peer => peer.readyState === WebSocket.OPEN)
  }

  async deliver(token) {
    if (!await allowed(this.env, token)) return
    // Per device across rooms. This object persists only a rate-limit timestamp.
    const next = await this.ctx.storage.get("next")
    if (next && next > Date.now()) return
    await this.ctx.storage.put("next", Date.now() + 20 * 60 * 1000)
    await wake(this.env, token)
  }

  async webSocketMessage(ws, data) {
    const meta = ws.deserializeAttachment()
    if (meta.role === "computer" && typeof data === "string" && data.startsWith("wake:") && data.length <= 261) {
      try {
        const token = data.slice(5)
        const id = await allowed(this.env, token)
        if (id) await this.env.ROOMS.getByName("push-" + id).deliver(token)
      } catch { /* Push delivery is best effort. Never log provider errors or tokens. */ }
      return
    }
    const recipient = meta.role === "computer" ? "phone" : "computer"
    if (!(data instanceof ArrayBuffer) || data.byteLength < 28 ||
        data.byteLength > (recipient === "computer" ? 4096 : 65536)) {
      ws.close(1008, "Invalid frame")
      return
    }
    // Enforce the inbound request budget on the long-lived computer socket.
    const target = this.peers(recipient)[0]
    if (!target) return
    const budget = target.deserializeAttachment()
    if (Date.now() - budget.start >= 10000) {
      budget.start = Date.now()
      budget.count = 0
    }
    if (++budget.count > 12) {
      ws.close(1008, "Rate limit")
      return
    }
    target.serializeAttachment(budget)
    target.send(data)
  }

  webSocketClose(ws) {
    if (ws.deserializeAttachment()?.role === "computer") {
      for (const phone of this.peers("phone")) phone.close(1001, "Offline")
    }
  }
}
