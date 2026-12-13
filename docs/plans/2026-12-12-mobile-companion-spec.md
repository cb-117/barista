# Spec: Barista mobile companion (iPhone first)

This document records the initial design. See [the implemented relay and trust model](../../relay/README.md) for setup, data sharing and current platform behavior. Production hosting remains undecided.


Date: 2026-12-12. Status: draft spec for discussion, nothing built.

## The problem

You start a long agent run or build, walk away, and want to know from your phone: is the computer still awake, is the work still running, did it finish, and how close am I to my plan limits. Sometimes you also want to keep it awake longer or let it sleep.

## What it does

1. **Status at a glance:** each paired computer (Mac or Windows) shows awake or resting, your timer's time left, and battery state.
2. **Sessions:** the live list of what keeps each computer awake (agents, commands, watched apps, scheduled hours), with progress and message. Recent history (finished, why it ended).
3. **Control, limited on purpose:**
   - Keep awake for 15m / 1h / 4h / ∞, extend your timer, stop your timer.
   - Stop one session, or Stop all.
   - Nothing else. No running commands, no screen, no files, no input. Stopping a session releases the awake hold only; it never kills the work, the same as on the computer.
4. **Usage and limits:** Claude and ChatGPT plan limits with pace, today/week/month tokens and estimated cost per agent and project. Read-only.
5. **Alerts:** push notifications for task finished, timer ending (with "Add 30 min"), battery protection stopped a session, limit at 80% / 95% / used up, computer went offline while a task was running.
6. **Phone surfaces:** home and lock screen widgets, a Live Activity while a task runs (Dynamic Island shows the countdown), Control Center control for "keep awake 1h", Shortcuts / Siri intents.
7. **Watch (later):** complication with awake state and time left.

## The hard constraint: no network listener

Barista promises "no network listener" and "nothing is uploaded". The phone cannot connect to the computer directly without breaking that. So the companion is opt-in and goes through a relay the computer reaches outward to. Options:

| Option | How | Mac | Windows | Cost to run | Privacy |
|---|---|---|---|---|---|
| A. iCloud (CloudKit private database) | Computer writes a status record, phone writes command records, both in the user's own iCloud | Yes | No (no CloudKit on Windows, only the web API with a user token, awkward) | None for the project | Data stays in the user's iCloud, end-to-end with Advanced Data Protection |
| B. Small relay (Cloudflare Worker + Durable Object) | Computer holds an outbound WebSocket; phone talks to the same pairing room | Yes | Yes | Low, per user | Must encrypt end to end so the relay only sees ciphertext |
| C. Local network only (Bonjour) | Phone talks to the computer on the same Wi-Fi | Yes | Yes | None | Breaks "no listener"; useless away from home |

**Recommendation: B, with end-to-end encryption.** It is the only one that covers Windows and works away from home. The project already runs a Cloudflare Worker for the website ping, so the stack is familiar. A, iCloud, is a fallback for Mac-only users who don't want any Barista server.

## Pairing and security

- Off by default. Settings → Phone → **Pair a phone** shows a QR code holding a one-time pairing secret and the room id.
- Pairing derives a shared key (X25519 key agreement, then HKDF). Every message is sealed with ChaCha20-Poly1305 before it reaches the relay. The relay stores nothing beyond the room and a few minutes of queued commands, and can't read them.
- Each paired phone shows in Settings with its name and last seen time, and can be removed. Removing it rotates the room.
- Commands carry a counter and a timestamp. The computer rejects old or replayed ones.
- The computer chooses what it shares: status and sessions (on by default once paired), usage and limits (switch), session titles (switch, off hides titles like "deploy prod").
- Abuse cases to design against: a stolen phone (remove it from the computer; Face ID gate in the app for control), a compromised relay (only ciphertext), a leaked QR code (one-time, expires in 5 minutes), flooding commands (rate limit on the computer and at the relay).

## How it fits the code

- **Shared protocol:** reuse `ControlRequest` / `ControlReply` and `SessionSnapshot` from `BaristaCore` (Swift) and `rust/barista` (Rust). The phone sends a subset of `ControlAction` (`status`, `acquire`, `extend`, `release`, `stopAll`, `history`) wrapped in an envelope with the counter and phone id.
- **Mac:** a `PhoneLink` component in the app (not the CLI) holds the outbound connection, decrypts, and feeds requests into the same `AwakeSession.handle` the control socket uses, tagged as source `phone` so history shows where they came from.
- **Windows and Linux:** the same in `rust/barista-app`.
- **Usage:** send a trimmed `UsageReport` (the same data the widget snapshot and `barista usage --json` use), only when it changes, at most once a minute.
- **Push:** the relay sends APNs pushes. The payload is only "something changed"; the app wakes, fetches and decrypts. For Live Activities, the push carries an encrypted content state.
- **Phone app:** SwiftUI, iOS 18+, its own small Xcode project under `mobile/ios/`, sharing `BaristaCore` models through the Swift package the widget work already exposes.

## Phases

1. **Read-only, Mac only, foreground:** pairing, status, sessions, limits, usage. Pull to refresh.
2. **Control:** keep awake, extend, stop, Stop all, with Face ID for control.
3. **Push and Live Activities:** task finished, timer ending, offline while running, limits.
4. **Windows and Linux** through the Rust app.
5. Widgets, Control Center, Shortcuts, Watch.

## Open questions

- Is a hosted relay acceptable for an app that promises nothing is uploaded? Even encrypted, it changes the privacy story. It must be opt-in and the README must say exactly what goes where.
- Who pays for and runs the relay and the Apple developer account for the phone app: Connor's project or a fork?
- Android: later, or never? The relay design allows it.
- Should the phone be able to start a timed session when the computer is asleep? Not possible without Wake on LAN or Power Nap tricks; the spec assumes no.

## Out of scope

Remote desktop, running commands, file access, starting agents, anything that types or clicks on the computer.
