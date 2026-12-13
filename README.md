<p align="center"><img src="site/assets/app-icon-1024.png" width="128" alt="Barista icon"></p>

# Barista ☕

**Keeps your Mac awake while the work brews.** A free, open-source Mac menu-bar app for people, commands, and AI agents. Also on [Windows and Linux](#windows-and-linux). [Website](https://baristatime.app/) · [What’s new](CHANGELOG.md)

Keep your Mac awake for a timer, until an app quits, or while a command or agent is actually working. Independent tasks share one power assertion; one task finishing never ends somebody else’s session.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/menubar-active-dark.png">
    <img src="site/assets/screenshots/menubar-active-light.png" width="376" alt="Barista's coffee cup in the macOS menu bar showing 53 minutes left">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/panel-idle-dark.png">
    <img src="site/assets/screenshots/panel-idle-light.png" width="322" alt="Barista's panel while resting, with duration chips and a Keep awake button">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/panel-active-dark.png">
    <img src="site/assets/screenshots/panel-active-light.png" width="322" alt="Barista's panel while awake, with a countdown and Claude Code and make test keeping the Mac awake">
  </picture>
</p>

## What’s included

- A coffee-cup menu-bar control with one simple panel: pick 15m, 1h, 4h, or ∞ and press **Keep awake**. **More** has custom minutes, an end time, and “while an app runs.”
- **Right-click** the cup for one-click timers. **Option-click** toggles your last session. Or turn on **One-click mode** in Settings, and a plain click turns keeping awake on and off.
- **Claude Code, Codex, Copilot CLI and Grok Build** Agents → **Connect**. Your Mac stays awake while the agent works and can sleep once it finishes. No MCP setup needed. (Codex asks you to trust the hooks once with `/hooks`.)
- **Cowork and the ChatGPT app:** these apps have no hooks, so Barista keeps your computer awake while they’re busy (judged by their CPU use, including Cowork’s VM) and lets it sleep once they’ve been quiet for 5 minutes. Switch each off in Agents.
- **Dashboard and activity** show active sessions, plan windows, system health and workload suggestions. Use Command-K to find a page or start a timer and Command-comma for Settings. The menu panel has compact, idle and active layouts. Hold the cup to toggle your timer.
- **Usage tracking:** sessions and tokens per agent and model for today, this week, and this month, with an estimated API-price cost, in Usage & Limits, the Dashboard, the panel footer, `barista usage`, and the `barista_usage` MCP tool. Read from Claude Code’s and Codex’s own logs on your Mac; Copilot CLI and Grok Build report sessions through their hooks. Costs are estimates at API list prices, not what your subscription charges. Details: [docs/USAGE.md](docs/USAGE.md).
- **Projects, Spend, Models and Activity** let you inspect consumption and compare activity. Mac exports include only the current selection, with numbered projects unless you explicitly include names. The separate `barista report` command writes a private local file covering all four periods. It can contain paths. Use an in-app export for sharing.
- Tasks that keep the Mac awake (agents, commands, watched apps) appear in the panel with live progress and individual stop buttons, and in the right-click menu. The menu bar shows your own timer’s time left, or how many tasks are running. Sessions shows recent work.
- **Task-owned sessions:** commands renew their own short leases and release them on exit. Agents heartbeat during work and release when done. A missing heartbeat or watched process exit ends the session automatically.
- **Schedule:** keep your Mac awake during set hours, such as weekdays 8–5, by the system clock (Automations).
- Separate display control. Agent/command sessions allow the display to sleep by default.
- Battery protection: stops awake sessions at 20% while on battery by default, with a configurable cutoff. Your actual work continues; awake sessions do not restart automatically.
- Launch at login, configurable global shortcut, Option-click quick toggle, optional completion notifications, and saved preferences.
- A bundled CLI and stdio MCP server with separate system, usage, prompt and session control permissions. Prompt access starts off. The Agents page manages hooks, MCP connections and diagnostics for supported clients.
- **One window (Mac):** Dashboard (timer, CPU, memory, storage, battery, tasks, limits, today and this week), Limits, Projects, Activity, and Settings share a resizable window. Click the menu-bar cup for the panel or hold it to toggle your timer. Open Barista again from Finder or Spotlight for the full window.
- **Widgets (Mac):** desktop and Notification Center widgets show awake state, a live countdown, tasks, and limits, with a button to start or stop. On macOS 26 there's also a Control Center control.
- **Account labels on Mac.** In Agents or Limits, hover over an account to see the email reported by Claude Code or Codex. Click to set a local nickname. The separate ChatGPT profile and the Codex CLI have independent nicknames. For apps without account status, the nickname identifies the local profile only. Privacy mode hides both emails and nicknames.
- **iPhone and Apple Watch** use opt-in pairing through an operator-managed encrypted relay. Phone widgets, Live Activities and the Watch complication use the last synchronized state. See [companion setup and limitations](relay/README.md) for local testing and the optional Windows/Linux bridge. No production relay is configured.
- **Links for Shortcuts and scripts (Mac):** `barista://start?minutes=60`, `barista://stop`, `barista://panel`, `barista://usage`, `barista://settings`, `barista://dashboard`.
- Automatic updates on Mac and Windows. With update checks enabled, Barista installs the latest stable release once it is 24 hours old, verifies the download, and relaunches with your active sessions. Turn automatic updates off or check now in Settings → Updates.

## Install

[Download Barista.dmg](https://github.com/cb-117/barista/releases/latest/download/Barista.dmg), open it, and drag **Barista** into Applications. Barista is signed and notarized by Apple, so it opens like any other app.

Or install from Terminal, which also connects Claude Code and Codex for you. AI agents can run it too (see [llms.txt](https://baristatime.app/llms.txt)):

```sh
curl -fsSL https://baristatime.app/install.sh | sh
```

The script installs the latest release to Applications after checking it against the release’s SHA-256, then runs `barista setup`. Already installed? Run `barista setup` (inside `Barista.app/Contents/Helpers/`) to connect any agents you’ve added since.

Starting with 0.1.2, automatic updates are on for everyone who has update checks enabled. You can still click **Update** in the Mac panel to install sooner. Copies running 0.1.1 or earlier need their usual one-time manual upgrade.

## Windows and Linux

Barista also runs on Windows 10/11 and Linux (x86_64 and arm64), built in Rust from [`rust/`](rust/README.md). It's the same Barista: a coffee cup in the notification area (Windows) or system tray (Linux) with quick timers, your tasks, Stop all, battery protection, launch at login, and notifications, plus the same `barista` CLI, `barista run`, MCP server, and hooks for Claude Code, Codex, GitHub Copilot CLI and Grok Build. Agents and scripts work the same on every platform.

Windows: download **Barista-Setup.exe** from the [latest release](https://github.com/cb-117/barista/releases/latest) (it asks whether to install for just you or for everyone on the PC), or in PowerShell (no administrator rights needed):

```powershell
irm https://baristatime.app/install.ps1 | iex
```

Linux:

```sh
curl -fsSL https://baristatime.app/install.sh | sh
```

Both check the download against the release’s SHA-256, install `barista` and `barista-app` (Windows: `%LOCALAPPDATA%\Programs\Barista`, added to your PATH and Start menu; Linux: `~/.local/bin`, plus an app-menu entry), and run `barista setup`. On Windows, Barista 0.1.2 and later automatically updates the installed or portable copy in place after the release is 24 hours old. An all-users installation can prompt for administrator approval. On Linux, the menu announces updates and you can rerun the installer. Or download `barista-<version>-windows-x86_64.zip` or `barista-<version>-linux-<arch>.tar.gz` from the [latest release](https://github.com/cb-117/barista/releases/latest).

On Linux the tray icon is a StatusNotifierItem (no GTK needed), shown by KDE Plasma, Ubuntu, Xfce, and most desktops; on stock GNOME install the AppIndicator extension, and on trays that only support XEmbed (i3bar, dwm, tint2) run `snixembed`. Left-click or right-click the cup for the menu; the time left appears in the icon’s tooltip. Without a graphical session (a server, WSL, SSH), `barista-app` runs headless and the CLI, hooks, and MCP keep working. Linux keeps the computer awake through the desktop’s power service (GNOME, KDE, and others) and a systemd-logind idle inhibitor; Windows uses a system power request (it shows in `powercfg /requests`).

Windows uses a native tray and WebView2 for its panel and dashboard. Linux uses its tray menu for controls and opens a read-only dashboard in the system browser. The browser fallback binds to IPv4 loopback while in use. It stops after 90 seconds idle or one hour. See [desktop differences](rust/README.md).

## Build and run

Requires macOS 13+ and Swift 6 command-line tools. No package dependencies.

```sh
zsh scripts/build-app.sh
open build/Barista.app
```

To include the widgets, sign with your own identity and give the app and widget a shared App Group (needs `brew install xcodegen`):

```sh
BARISTA_SIGN_IDENTITY="Apple Development: Your Name (XXXXXXXXXX)" BARISTA_APP_GROUP="TEAMID.com.connorbescos.barista" zsh scripts/build-app.sh
```

For a universal Intel + Apple Silicon bundle:

```sh
zsh scripts/build-app.sh --universal
```

Move `build/Barista.app` to Applications for everyday use. The app opens its panel on a normal launch; agent-triggered launches stay in the background. The power icon quits the app. **Stop** ends only your own timer; **Stop all** stops every awake session without terminating work.

Open Settings from the gear icon, the right-click menu, or with ⌘, while Barista is active. Settings opens inside the main window. Press ⌘W to close the window and leave timers running. Press ⌘Q to quit Barista and end its sessions. The default shortcut is **Control–Option–Command–C**. Change it in Settings. The first time Barista runs from Applications, it adds itself to macOS Login Items. At login a tiny bundled helper opens it quietly in the menu bar. Turn this off in Settings → **Launch at login**; it stays off. macOS may ask you to approve it in System Settings → General → Login Items. Weekly and limit alerts can request quiet delivery. Enable session alerts in Notifications to request banners and sounds.

## Claude Code

Choose **Agents → Claude Code → Connect**, or run (the CLI is `/Applications/Barista.app/Contents/Helpers/barista`, or `build/barista` in a source checkout):

```sh
barista setup                   # connects Claude Code and Codex, whichever are set up
barista hooks install           # Claude Code only; also: status | uninstall
```

This adds Barista hooks to `~/.claude/settings.json` and leaves your other settings and hooks in place. A backup is saved next to the file as `settings.json.barista-backup`. Each conversation gets its own session: a prompt starts it, tool calls renew it, and it ends when Claude finishes its turn or exits. If Claude finishes while commands it started in the background are still running (shown as “Waiting” in Claude Code and T3), the session stays on until they exit. If you stop it in Barista, it stays stopped until your next prompt. If you move the app, an installed copy repairs the hooks on its own; if a hook goes missing, Agents shows **Repair**.

## ChatGPT Codex

Choose **Agents → ChatGPT Codex → Connect**, or run `barista hooks install --agent codex` (or `barista setup`). This adds the same hooks to `~/.codex/hooks.json`, used by Codex in the ChatGPT app and the Codex CLI.

Codex asks you to approve new hooks once: type `/hooks` in Codex and trust Barista’s hooks. After that, each Codex task keeps your Mac awake while it works, shown as “Codex · <folder>”.

## Grok Build

Choose **Agents > Grok Build > Connect**, or use `barista hooks install --agent grok`. Start a new session in Grok Build. The prompt starts a hold, tool events renew it, and completion, cancellation or failure ends the hold. Hook-based session tracking does not supply token counts or plan limits.

## GitHub Copilot CLI

Open **Agents** and select **GitHub Copilot**. Review prompt saving, connect the hooks and optionally connect MCP. Restart Copilot CLI and run `copilot mcp get barista` to verify registration. The submitted prompt starts a hold, tool calls renew it and the end of the turn releases it. This integration targets Copilot CLI. It does not attach to inline editor completions. See [the agent guide](docs/AGENTS.md).

## Use from a terminal or agent

```sh
# Automatically keep awake for exactly the lifetime of a command.
build/barista run --name "Build and test" -- make test

# Acquire an independent session; prints its ID.
build/barista start --name "Research agent" --minutes 5

# Renew and publish progress. Replace SESSION_ID with the returned ID.
build/barista heartbeat SESSION_ID --ttl 300 --progress 0.5 --message "Checking sources"
build/barista stop SESSION_ID
build/barista status --json

# Tokens and estimated cost per agent: today, this week, this month (or --period all).
build/barista usage
build/barista usage --period week --json
build/barista report
```

See [the agent guide](docs/AGENTS.md) for MCP setup, all commands, ownership rules, JSON responses, hard limits, and sandbox considerations. Settings also has **Copy CLI path** and **Copy MCP setup**.

## Releasing

The version lives in one place: `Sources/BaristaCore/Version.swift`. `scripts/build-app.sh` stamps it into the app, and `barista version` prints it.

1. Bump `BaristaVersion.current` (for example `0.0.1` → `0.0.2`).
2. In [`CHANGELOG.md`](CHANGELOG.md), rename **Unreleased** to `## [0.0.2] - YYYY-MM-DD` and start a new empty **Unreleased** section above it. CI fails, and nothing is released, until the new version has an entry.
3. Commit and push to `main`.

The **Release** workflow notices the new version, runs the checks, builds a universal app, and publishes `v0.0.2` on GitHub Releases. The release notes are that version’s `CHANGELOG.md` entry, followed by install instructions. The release includes:

- `Barista-<version>.dmg` and `Barista.dmg` (the same disk image; the website links to the stable name)
- `Barista-<version>.zip` and `Barista-<version>.zip.sig`, which the in-app updater uses
- `barista-<version>-windows-x86_64.zip`, `barista-<version>-linux-x86_64.tar.gz`, and `barista-<version>-linux-arm64.tar.gz`, built from `rust/` (which reads the same version), plus copies without the version for `install.sh` and `install.ps1`
- `SHA256SUMS.txt`

The Mac app checks the ZIP signature. Windows checks the Ed25519 signature on `SHA256SUMS.txt`, then matches the versioned installer against its signed SHA-256 before running it. The private key is the `BARISTA_UPDATE_KEY` Actions secret (a backup is in the maintainer’s Keychain as “Barista update signing key”), and the public key is `UpdateSignature.publicKey` in `Sources/BaristaCore/UpdateCheck.swift`. The workflow refuses to publish if they don’t match. To package a disk image locally: `pip install dmgbuild==1.6.5`, then `zsh scripts/make-dmg.sh`. Pushes that don’t change the version don’t create a release. Automatic updates use the GitHub release publication time. A sleeping or offline client catches up on a successful check after the deadline. A device still needs to be able to write its install location.

Every push to `main` also attaches a universal `Barista.zip` to its **CI** run (kept for 30 days), so you can try any commit without releasing it.

## Limits and privacy

This prevents **idle sleep**. It does not override closing a laptop lid, choosing Sleep, shutdown, or a depleted battery. Timers use wall-clock deadlines, so manual sleep does not pause them. Watched-app sessions last exactly as long as the app runs (no time cap) and track process lifetime, not whether the app is doing useful work. Use the command runner or agent heartbeats for precise job lifetimes.

Agent leases default to five minutes and an eight-hour hard cap. Commands renew a 45-second lease every ten seconds, tied to the runner’s PID and process start time. TTL and hard limits cannot exceed 24 hours. An explicit Stop or battery cutoff cannot be reversed by a heartbeat. Never reacquire automatically to override a user’s Stop.

Sessions are visible and controllable in the app. The control socket is restricted to your user account. The browser dashboard has a separate read-only loopback endpoint. History stores only the last 20 task names, start/end times, and completion reasons in local preferences. Command arguments/output are not recorded. Each connected hook saves user-submitted prompts locally by default. Use **Prompts > Save prompts** or an individual agent’s inspector to disable capture before connecting any agent you want to exclude. The Mac table loads 100 rows at a time. It also reads local Claude Code and Codex transcripts for enabled agents. Disable an agent to stop new copies and hide its native transcript. **Clear saved** deletes Barista’s copies after confirmation. It leaves provider logs alone. Active sessions are never restored after an app restart. You can clear history or disable agent access in Settings.

The core timer works offline. Other features can communicate outside the app.

- **Provider accounts.** Claude Code handles its own sign-in and reports limits through its status line. On Mac, Barista can also read a local Claude app snapshot. ChatGPT uses the Codex CLI with a separate profile by default. Follow the existing Codex login only if you want both apps to use that account. The provider manages credentials. Barista caches selected limits locally.
- **MCP.** A connected client can pass permitted tool results to its model provider. Prompt reads require a separate grant, even if hook capture is enabled. Screen privacy masks displays and does not revoke access granted to local tools.
- **Phone.** Pairing is optional. Each paired computer has independent permissions. The relay can observe connection metadata. Opting in to background wakes additionally shares a device token with the selected computer, relay and Apple. See [the protocol and revocation notes](relay/README.md).
- **Updates.** Barista checks GitHub’s public releases API daily, rechecks at the publication deadline, and retries failed requests. Mac and Windows download and verify eligible updates automatically when checks are enabled. With checks on, the app also downloads [LiteLLM's public model price list](https://github.com/BerriAI/litellm) once a day so cost estimates cover new models. These requests send no identifiers, usage, or session data. Turn automatic checks off in Settings → Updates.
- **The active-user count.** Once a day the app tells baristatime.app that a copy is running: its version, whether it’s a Mac, Windows, or Linux, and whether this is its first ping today, this week, this month, and ever. There is no install ID, and nothing about you, your computer, or your usage is sent; the server doesn’t keep your IP address. That is how Barista’s daily, weekly, and monthly users are counted. [docs/ACTIVE-USERS.md](docs/ACTIVE-USERS.md) has every detail, and the server’s code is [worker/index.js](worker/index.js). Turn it off in Settings → Updates → **Help count active users**.

Local builds are ad-hoc signed. Release builds are signed with Developer ID and notarized by the Release workflow (`BARISTA_SIGN_IDENTITY` and `scripts/notarize.sh`). Intel binaries are cross-compiled; testing on an Intel Mac is recommended before a public release.

## Verify

For a synthetic UI pass, run `zsh Tests/screens.sh`. It renders the Mac workspace and all three panel states under an isolated home and checks scrolling in the actual prompt table. Run `node Tests/report_check.mjs` for portable analytics and export isolation. If GitHub Copilot CLI with offline mode is installed, `python3 Tests/copilot_check.py` exercises registration, real CLI hooks and MCP with a synthetic local model. Add `--bin-dir rust/target/debug` for the portable CLI.

```sh
swift build
swift run BaristaChecks --power
python3 Tests/agent_integration.py
python3 Tests/usage_check.py --bin-dir .build/debug   # usage, limits, and pace, against docs/USAGE.md
node Tests/worker_check.mjs                            # the website's /api/ping (no network)
```

For the Windows and Linux build (Rust 1.89+; no system libraries needed):

```sh
cd rust && cargo test --workspace && cargo build --workspace && cd ..
python3 Tests/agent_integration.py --bin-dir rust/target/debug --service rust/target/debug/barista-app
python3 Tests/portable_smoke.py --bin-dir rust/target/debug   # also runs on Windows
```

`BaristaChecks` covers session expiration, independent owners, display aggregation, heartbeat expiry/hard caps, process reuse, battery protection, custom input, history, and concurrent real Unix-socket requests. `--power` briefly creates real macOS sleep-prevention assertions and confirms cleanup. The Python suite uses an isolated service with fake power assertions to exercise the CLI, command runner, JSON output, MCP handshake/tools/errors, user stops, and crash recovery.

Run local-socket integration checks outside a network-restricted command sandbox; a sandbox can prohibit even private Unix sockets. These checks need no administrator privileges. To test a different binary directory, use `python3 Tests/agent_integration.py --bin-dir PATH`.

## License

MIT. See [LICENSE](LICENSE).
