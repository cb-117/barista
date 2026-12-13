const encode = value => btoa(String.fromCharCode(...new Uint8Array(value)))
  .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")
const bytes = text => new TextEncoder().encode(text)
let cached

async function authorization(env) {
  const now = Math.floor(Date.now() / 1000)
  if (cached && cached.id === env.APNS_KEY_ID && cached.until > now) return cached.value
  const pem = env.APNS_KEY.replace(/-----[^-]+-----|\s/g, "")
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
    {name: "ECDSA", namedCurve: "P-256"}, false, ["sign"])
  const head = encode(bytes(JSON.stringify({alg: "ES256", kid: env.APNS_KEY_ID})))
  const body = encode(bytes(JSON.stringify({iss: env.APNS_TEAM, iat: now})))
  const input = head + "." + body
  const signature = await crypto.subtle.sign({name: "ECDSA", hash: "SHA-256"}, key, bytes(input))
  cached = {id: env.APNS_KEY_ID, until: now + 2700, value: "bearer " + input + "." + encode(signature)}
  return cached.value
}

export async function allowed(env, token) {
  if (!env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM || !env.APNS_TOPIC ||
      !env.APNS_ALLOWED || !/^(?:[0-9a-f]{2}){16,128}$/.test(token)) return false
  const hash = await crypto.subtle.digest("SHA-256", bytes(token))
  const id = Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, "0")).join("")
  return env.APNS_ALLOWED.split(",").map(s => s.trim()).includes(id) ? id : false
}

export async function wake(env, token, send = fetch) {
  if (!await allowed(env, token)) return false
  const host = env.APNS_ENVIRONMENT === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
  const result = await send("https://" + host + "/3/device/" + token, {
    method: "POST", redirect: "error", signal: AbortSignal.timeout(8000),
    headers: {
      authorization: await authorization(env), "apns-topic": env.APNS_TOPIC,
      "apns-push-type": "background", "apns-priority": "5", "apns-expiration": "0",
      "content-type": "application/json"
    },
    body: JSON.stringify({aps: {"content-available": 1}})
  })
  return result.ok
}
