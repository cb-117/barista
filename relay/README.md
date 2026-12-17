# Barista companion relay

Phone pairing is optional. Without a pairing or an open pairing code, Barista makes no companion connection. The Mac and iPhone each open an outbound WebSocket to the relay you choose. Neither device opens a listening port. The Mac must be awake and running Barista. This cannot wake a sleeping computer.

## Host a relay

This Worker is separate from the website and analytics. Use an account you control. Review provider charges, access rules and request limits before deploying. The Worker accepts new rooms from anyone who can reach it. Keep the endpoint private to your devices, for example by restricting access to your own VPN egress IPs. Rate-limit upgrades per IP at the edge. The room limit protects an individual connection pair, not the cost of creating arbitrary rooms. Leave request header and payload logging disabled.

1. Install and authenticate Wrangler for your own Cloudflare account. Choose a unique Worker name in [wrangler.jsonc](wrangler.jsonc). Keep the SQLite Durable Object binding and migration in place.
2. From the repository root, test the Worker locally. Use Wrangler 4 and Node with built-in WebSocket support.

   ```sh
   wrangler dev --local --config relay/wrangler.jsonc --ip 127.0.0.1 --port 8799
   ```

   In another terminal, run `node relay/check.mjs`. It checks isolated rooms, offline handling, a duplicate computer, both directions of binary forwarding and rejection of text frames. Stop the development server with Control-C.
3. After reviewing the selected account and network policy, the operator deploys with `wrangler deploy --config relay/wrangler.jsonc`. Use a TLS endpoint such as `wss://relay.example.org/v1` on port 443. Configure access rules on every public hostname for this Worker. Keep the endpoint free of query parameters and credentials. Clients reject insecure invitations.
4. Remove each phone on its computer to revoke trust. Stop the relay or disable its route separately if retiring the service. An outage does not stop local sessions.

## Build and pair

Use the Apple SDKs, Swift 6 and XcodeGen. Run these from the repository root for an unsigned compile including the iOS 18 app, widgets and watchOS 11 companion.

```sh
xcodegen generate --spec mobile/ios/project.yml
xcodebuild -project mobile/ios/BaristaPhone.xcodeproj -scheme BaristaPhone \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

For devices, assign your own development team, signing profiles and matching bundle identifiers for all four targets. Set the watch companion identifier to the phone bundle identifier. Enable signing and set `BARISTA_PHONE_APP_GROUP` to an App Group registered on the iPhone, Watch and both widget targets. Without that group the widgets ask to refresh. Keep these settings and signing material local.

1. On your Mac, open Phone in Settings. Enter the relay address and a display name safe for the phone. Choose **Pair a phone**. The code expires in five minutes. Leaving Phone settings, switching apps or enabling Privacy Mode cancels the code. Keep it out of screenshots, clips and screen sharing.
2. On iPhone open **Computers** and **Pair a computer**. Allow camera access. Scan the code, compare the relay address and verify pairing. Both device clocks need to agree within 30 seconds. Compare the six-character identifiers on both devices.
3. Select a computer. The default sends awake status, timer, battery percentage, anonymous task types and progress, and recent completion times and reasons. Plan limits and usage summaries are separately opt-in on the Mac. Privacy mode suppresses them. No prompts, task titles, local paths, project names, credentials or process IDs are sent.
4. Optionally allow session controls per phone. Every change requires device-owner authentication on iPhone. Stop timer only releases the manual timer. Stop hold releases a specific task. Stop all requires confirmation. None of these actions terminates a command. A lost response means the action may already have happened. Refresh before retrying.
5. The iPhone polls while open. Widgets and the paired Watch show the selected computer’s last redacted snapshot, marked stale after two minutes or timer expiry. The Watch complication shows last status. Start and stop requests must be confirmed and authenticated on iPhone. Alerts and Live Activities are opt-in. Changes are detected while the app is open. Timer reminders use the last known end time and can become outdated. Optional background refresh is described below.
6. Remove a phone from the Mac to revoke its key and close its room, including after losing a phone. Forgetting a computer on iPhone only removes the local key. If pairing fails partway through, remove the incomplete pairing from the Mac before retrying.

## Optional background refresh

This feature is off by default. Use only a relay you operate and trust. Enable Push Notifications on the iOS app identifier and provisioning profile. Match the build setting `BARISTA_APNS` to the profile (`development` or `production`).

Set Worker secrets through your own provider dashboard. Keep values out of Wrangler configuration files, logs and source.

- `APNS_KEY` holds the Apple provider signing key in PKCS#8 PEM format. `APNS_KEY_ID`, `APNS_TEAM` and `APNS_TOPIC` identify the key, team and iPhone bundle identifier.
- Set `APNS_ENVIRONMENT` to `production` for distribution. Otherwise the relay uses the Apple sandbox.
- Enable Background refresh for the selected computer on iPhone. Add the displayed fingerprint to the comma-separated `APNS_ALLOWED` secret. This is SHA-256 over the lowercase hex token string. Update it when Apple rotates the token.
- The phone shares its APNs device token via encrypted status requests with that computer only. The Mac keeps the route in memory for up to a day after the last request. Disabling refresh, switching computers or forgetting an opted-in computer requests an authenticated, encrypted acknowledgement that the Mac cleared its route. If offline, Barista retries on the next refresh while paired. Forgetting discards the keys even if offline. The old route may last up to 24 hours from the last registration. Revoke the pairing on the Mac to clear it immediately. Remove the fingerprint on the relay to block future deliveries.
- On session changes the computer sends the token over TLS to the relay as a separate text frame. The relay and Apple see the token and delivery timing. The relay rate-limits by fingerprint, storing only a cooldown timestamp in a separate Durable Object. Apple receives only a background wake signal. The phone fetches fresh data through the normal encrypted channel.
- [Apple background delivery](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app) is best effort. The relay attempts at most one wake per device every 20 minutes. Check the phone directly before acting. Run `node relay/push-check.mjs` to test locally with generated keys and a simulated provider.

## Protocol v1

Each pairing has a dedicated room. The relay can observe connection times, network addresses, role, room routing ID, phone public key and traffic sizes. It forwards only live binary frames. There is no mailbox, payload storage, analytics or command queue. A relay can drop messages, deny service or replay prior traffic. Clients authenticate and validate messages independently.

- A one-time QR encodes JSON with version 1, the secure relay URL, X25519 desktop public key, 32 random bytes and ISO 8601 expiry. The desktop keeps the private key in memory until the first authenticated status request, cancellation or expiry. Anyone with the unexpired code may attempt the first pairing.
- The WebSocket subprotocol list is `coffee-v1`, then `computer` or `phone`, then lowercase hex SHA-256 of the QR secret. The selected subprotocol is `coffee-v1`. Never log the negotiation headers.
- Derive a 32-byte root using HKDF-SHA256 over the X25519 agreement with the QR secret as salt and `Barista/v1/` plus the raw desktop and phone public keys as info. Expand the root with HKDF-SHA256, UTF-8 room ID as salt and distinct `request`, `reply`, `ids` labels. Each output is 32 bytes.
- Requests contain the 32-byte phone public key followed by a ChaCha20-Poly1305 combined box (12-byte random nonce, ciphertext, 16-byte tag). Authenticate the phone public key as additional data. Reject stale timestamps, repeated counters, and controls without a matching state revision. Store the accepted counter in the device keychain before applying actions.
- Replies contain only a combined box with the request UUID in uppercase hyphenated UTF-8 as additional data. A reply is valid only for that request. The desktop maps an allowlist of commands to its own session APIs. No raw control requests, files, screen access or process launch are exposed.
- Run `node relay/vector.mjs` for the deterministic synthetic fixture consumed by the Swift companion checks. Implementations should also test altered tags, revoked keys, stale commands, missing permissions and overlapping manual and agent timers.

See [Cloudflare WebSocket hibernation](https://developers.cloudflare.com/durable-objects/best-practices/websockets/), [Apple CryptoKit](https://developer.apple.com/documentation/cryptokit) and [Live Activity state](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities).

## Windows and Linux bridge

An optional standalone bridge uses a local Node 24 installation with built-in WebSocket support and the matching Barista CLI. It needs no packages or background service. Start the desktop app first. In an interactive, unrecorded terminal, run one of these examples from the repository root, substituting the actual installed CLI path and your private relay.

```sh
node relay/portable.mjs --barista /usr/local/bin/barista --relay wss://relay.example.org/v1
```

```powershell
node .\relay\portable.mjs --barista 'C:\Program Files\Barista\barista.exe' --relay wss://relay.example.org/v1
```

1. Copy the complete one-time JSON code directly to your own iPhone over a private channel. Anyone who obtains the code can attempt the first pairing. Avoid clipboard history, screen sharing, logs and messaging services. In **Computers** choose **Pair a computer** and **Paste**. Verify the relay address and pair within five minutes. Clear the clipboard and compare the six-character identifiers.
2. Leave the terminal attached. The default is read-only status, anonymous task kinds and progress, battery level and recent completion reasons. Add `--usage` at startup for per-agent totals and limits. Titles, prompts, local paths and raw lease IDs stay on the computer. The portable bridge does not send APNs wakeups.
3. To control timers and individual holds, start with `--control`. Stop all additionally requires `--allow-stop-all` and explicit confirmation on iPhone. Barista invokes only the CLI path provided locally, with a fixed command allowlist and no shell. Use a CLI that supports `barista timer --minutes` for manual timers and `barista cancel SESSION_ID [SESSION_ID ...]` for confirmed stops.
4. Type `revoke` and press Enter, or press Control-C. Pairing keys and counters exist only for that process. Closing it revokes access and leaves local awake timers intact. Forget the computer on iPhone and pair again after restarting the bridge or changing permissions.

Run `node relay/portable-check.mjs` to exercise synthetic authentication, privacy, permissions, replay, targeting and revocation checks. For Swift interoperability, on a Mac with the project built in debug mode, use these commands. The probe exchanges synthetic frames over anonymous pipes and never starts a desktop app.

```sh
swift build
swiftc -parse-as-library -I .build/debug .build/debug/BaristaShared.o relay/PhoneProbe.swift -o .build/phone-probe
node relay/interop.mjs
```
