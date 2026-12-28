# Barista agent guide

Barista exposes independent, expiring awake sessions to local agents. Prefer **command wrapping** for a discrete job, or **MCP tools** for a multi-step agent task.

## Quick setup

Download the app from the [latest release](https://github.com/cb-117/barista/releases/latest). For a command that only needs to keep the computer awake while it runs, use the bundled CLI without connecting any agents.

```sh
/Applications/Barista.app/Contents/Helpers/barista run --name "Build" -- make
```

On Mac, open **Agents** to connect Claude Code, Codex, GitHub Copilot CLI or Grok Build individually. Barista saves no prompts by default. To keep local copies, turn on an agent in **Prompts > Save prompts**. MCP access to prompt text is a separate permission and starts off.

The optional installer scripts run `barista setup`, which connects supported agents it finds. Ask before installing or changing hook settings. Review new Codex hooks with `/hooks`. See the [setup summary](https://baristatime.app/llms.txt) for platform differences.

## Windows and Linux

The Windows and Linux builds (see the README) speak the same protocol with the same commands, MCP tools, hooks, JSON, and limits as the Mac app. Differences:

- The CLI is `barista` (Windows: `barista.exe`) on the PATH, installed next to `barista-app`, which it starts automatically when needed (`BARISTA_APP` overrides the path).
- Control endpoint: Linux uses the same private Unix socket as macOS. Windows uses the named pipe `\\.\pipe\com.connorbescos.barista-<your user SID>`, whose access list allows only your account; remote clients are refused, and clients check that the pipe belongs to your account. Hook state lives in `%LOCALAPPDATA%\Barista`.
- Hook commands quote the CLI path for each platform (Windows: `"C:/Users/…/barista.exe" hook`, accepted by both cmd.exe and Git Bash).
- `barista run` runs the command directly (on Windows, `.cmd`/`.bat` scripts need `cmd /c`, for example `barista run -- cmd /c npm test`). On Windows, Ctrl-C reaches the command and `barista` waits for it to exit.
- Background-command tracking after Claude’s `Stop` works on Linux; on Windows the session is released at `Stop`.

## Claude Code hooks (recommended)

In the app choose **Agents → Claude Code → Connect**, or run `barista hooks install` (or `barista setup`). Use `hooks status` (reports *Needs repair* if any event is missing or points at another copy) or `hooks uninstall` to check or remove it, and `--settings PATH` to target a different settings file. Barista adds one `barista hook` command to each of these events in `~/.claude/settings.json`. Other hooks and settings are preserved, and the previous file is saved as `settings.json.barista-backup`.

| Event | Effect |
| --- | --- |
| `UserPromptSubmit` | Start a turn: acquire or renew this conversation’s session (20-minute lease, 8-hour cap per turn, launches the app if needed). Only a prompt can start a session. |
| `PreToolUse`, `PostToolUse` | Renew the turn’s lease. If it lapsed during a long tool call it is replaced within the turn’s cap, but only if Barista confirms nothing was stopped since the turn began. Never restarts a session after a user Stop or Stop all (including stopping your own timer), battery protection, an app restart, Claude’s `Stop`, or the cap; never launches the app. |
| `Stop` | Release the session, unless Bash commands Claude started in the background are still running. Then a detached `barista hook-wait` renews a two-minute lease every 30 seconds until they exit, shown as “Waiting on background work”. A new prompt, a user Stop, or the turn’s cap ends the wait. Other child processes, like MCP servers, never count. |
| `SessionEnd` | Release the session. |

Each conversation (`session_id`) gets its own lease, tied to the Claude Code process. If Claude exits or crashes, the session ends. The hook never writes to stdout and always exits 0, so it can’t block or alter Claude. The lease is renewed on tool calls. A single tool call that runs longer than 20 minutes can lapse until the next call (which restores it), so wrap long jobs with `barista run`. Interrupting Claude with Esc skips the `Stop` hook. The lease then expires within 20 minutes, or immediately when Claude exits.

`barista hook` reads the Claude Code hook JSON (`session_id`, `hook_event_name`, `cwd`) from stdin. Any tool that emits the same events can use it.

## Codex hooks (ChatGPT and the Codex CLI)

In the app choose **Agents → ChatGPT Codex → Connect**, or run `barista hooks install --agent codex`. This writes the same five events to `~/.codex/hooks.json` with the command `barista hook --agent codex`. Each entry has a `statusMessage`, which Codex shows while the hook runs and uses to title it in its review list (otherwise it shows just “Hook 1”…“Hook 5”): `UserPromptSubmit` “Barista: keep this computer awake while Codex works”, `PreToolUse` “Barista: keep the computer awake during this tool call”, `PostToolUse` “Barista: renew the awake session after this tool call”, `Stop` “Barista: let the computer sleep now that Codex is done”, `SessionEnd` “Barista: end this conversation’s awake session”. When Barista creates the file it also sets the top-level `description` to “Barista keeps this computer awake while Codex works, then lets it sleep. https://github.com/cb-117/barista”, and removes exactly that description when disconnecting. Hooks written by 0.0.7 (without these messages) still count as connected; reconnecting or `barista setup` adds the labels, after which Codex asks you to review them once (10-second timeout; 3 seconds for `SessionEnd`, Codex’s maximum).

Codex runs new or changed hooks only after you trust them: type `/hooks` in Codex and trust Barista’s hooks once. Until then Codex skips them silently and doesn’t keep the Mac awake. Barista never trusts its own hooks for you.

Differences from Claude Code:
- Sessions are titled “Codex · <folder>” and never share a lease with a Claude session, even if IDs collide.
- On `Stop`, the hook prints `{}` because Codex requires JSON from Stop hooks; every other event prints nothing.
- Background-command tracking after `Stop` is Claude-only.
- Codex runs `SessionEnd` when a conversation is archived, deleted, Codex quits, or it’s idle for 30 minutes.

Disconnecting removes Barista’s entries, and deletes `hooks.json` if nothing else is left in it.

## Cowork and the ChatGPT app

The Claude desktop app (Cowork, and anything else it runs) and the ChatGPT desktop app have no hooks Barista can connect to, so Barista watches how busy they are. Each can be turned off in Settings (the tray menu on Windows); both are on by default. Neither app exists for Linux.

- Every 10 seconds Barista sums the CPU time of the app's main process (macOS: `Claude.app/Contents/MacOS/Claude`, `ChatGPT.app/Contents/MacOS/ChatGPT`; Windows: `claude.exe` under an `AnthropicClaude` folder, `ChatGPT.exe`), all its descendants, and, on macOS, every process macOS reports the app as responsible for (this includes Cowork's VM).
- The app is **busy** when that adds up to at least 10% of one core over the last 30 seconds (idle, both apps use about 1–2%). Processes that started since the previous sample count from zero.
- While busy, Barista holds an app-owned session titled “Claude app” or “ChatGPT app” (display allowed to sleep, tied to the app's process, 8-hour cap) and renews it to 5 minutes from each busy sample, so pauses while the agent waits on the server don't let the computer sleep. It lapses on its own 5 minutes after the app goes quiet, and ends when the app quits.
- If you stop that session (or battery protection does), Barista doesn't start another until the app has been quiet for 2 minutes.
- The 8-hour cap covers the whole burst of activity, not each session: when it's reached, Barista waits for 2 quiet minutes before starting again. Turning an app off cancels its session and discards any sample in progress.
- Agent work in the ChatGPT app runs on Codex, so Codex's hooks (below) also cover it and its tokens appear under Codex in usage. Busy-watching adds keep-awake for everything else the app does.

## Older connections

Cursor is now Grok Build. `barista setup`, `hooks install` and `mcp install` refuse `--agent cursor` and point to `--agent grok`, which covers the desktop app’s `~/.cursor/hooks.json`. Hooks connected by an earlier version keep working. Older usage records retain their original labels. To remove a previously installed hook, run `barista hooks uninstall --agent cursor`. Remove an old MCP registration with `barista mcp uninstall --agent cursor`.

## Usage

`barista usage [--period today|week|month|all] [--json]` and the MCP tool `barista_usage` (`period`, default `week`) report sessions, requests, and tokens per agent and model, with costs estimated at API list prices, plus active time, sessions, tokens, models, and cost per project (`projects` in each period). They also report each plan’s limits (`limits`): for every window, the percent used, when it resets, and its pace: `projectedPercent` (where it will be at the reset at this rate), `pace` (`over` when it is on course to run out first), and `limitAt` (when it runs out). Before a large job (many subagents, a long refactor), check that the plan has room; if a window is `over` or nearly used, do less at once or wait for `resetsAt`. `barista limits refresh [--agent claude|codex]` fetches a plan’s limits from the user’s account now. `barista report` writes the same data as a visual HTML report and opens it in the browser (`--no-open` to only write it). They read local logs in the calling process and never need the app. The JSON shape and counting rules are in [USAGE.md](USAGE.md). Treat costs as estimates, not a bill.

## Copilot CLI and Grok Build

Use `barista hooks install --agent copilot` or `barista hooks install --agent grok` to register a user hook. The CLI writes `hooks/barista.json` under the agent’s configuration directory. For Grok Build it writes `~/.grok/hooks/barista.json` for the `grok` CLI, `~/.cursor/hooks.json` for the desktop app and `cursor-agent`, or both, depending on which folders or commands exist. If both report the same `grok` session, Barista counts it once. Restart the agent. Check the registration with `barista hooks status --agent copilot`. Replace `install` with `uninstall` to disconnect. For Copilot, each event carries a session ID and the command names the event. Prompt submission acquires a hold, tool calls renew it and agent stop or session end releases it.

Claude Code, Codex, Copilot CLI and Grok Build hooks can save user submissions in `prompts.jsonl`. Saving is off by default. Preferences in `prompt-settings.json` use the keys `claude`, `codex`, `copilot` and `grok`, and only `true` saves new copies. Malformed settings save nothing. Saved copies remain until cleared. Claude Code’s and Codex’s own logs can be browsed either way.

## MCP setup

Use `barista mcp install --agent copilot` to add the bundled helper and `barista mcp status --agent copilot` to inspect its configuration. Restart Copilot and check `copilot mcp get barista`. To disconnect use `barista mcp uninstall --agent copilot`. The same operations support `claude` and `codex`. Running `barista mcp` with no subcommand starts the stdio server.


On the Mac, open Agents and select an agent. Hook registration and MCP registration are independent. Claude Code, Codex and GitHub Copilot CLI support MCP setup here. Grok Build supports hooks. Review changes before trusting an agent and restart clients after updating their configuration. The manual stdio entry looks like this.

```json
{
  "mcpServers": {
    "barista": {
      "command": "/Applications/Barista.app/Contents/Helpers/barista",
      "args": ["mcp"]
    }
  }
}
```

Use your app’s actual path if it is installed elsewhere. The copied setup uses its current location. The app opens automatically when a tool first needs it. Configuration key placement varies by agent client; use its supported MCP settings. Nothing is installed into or changed in other agent clients automatically.

Call `tools/list` to discover permitted operations and their schemas. Each name below uses the `barista_` prefix.

| Task | Operations |
| --- | --- |
| Inspect status and readiness | `overview`, `status`, `system`, `doctor`, `capabilities` |
| Inspect agent work | `agents`, `sessions`, `history`, `activity` |
| Control your current connection’s sessions | `acquire`, `heartbeat`, `extend`, `release` |
| Inspect consumption | `usage`, `limits`, `spend`, `projects`, `days`, `compare` |
| Estimate workload and remaining capacity | `preflight`, `capacity`, `forecast`, `anomalies`, `recommendations` |
| Search user prompts with explicit access | `prompts` |

Settings control system reads, usage reads, prompt reads and session control independently. Prompt reads are disabled by default. A grant applies to local MCP clients and may disclose results to their provider. Saving prompts from hooks is off by default and independent of MCP access. With prompt access on, a client can also search the prompts in Claude Code’s and Codex’s own logs. Local call history omits arguments and results. A stdio connection can update only leases it acquired. A new connection cannot inherit control by supplying a known ID.

Use `resources/list` and `resources/read` for permitted read-only snapshots. Check generation times before acting. For list results, request only the fields needed, set a limit and follow the returned cursor. Requests outside the schema are rejected. Check `isError` before using structured results.

**Agent behavior:** acquire only for active work that needs the Mac awake. Keep the returned ID. Heartbeat well before expiry (for example every 60 seconds for a 300-second lease). Release on success, failure, cancellation, or when waiting for user input. Do not stop another owner’s session. If your lease disappears because the user stopped it or battery protection ended it, do not automatically reacquire to override that choice. If work legitimately needs a new session, let the user initiate or authorize that work.

MCP uses newline-delimited JSON-RPC 2.0 over stdin/stdout. Supported protocol versions: 2025-11-25, 2025-06-18, 2025-03-26, and 2024-11-05. Tool results include text JSON and `structuredContent`; `isError` indicates tool errors. No diagnostic text is written to protocol stdout.

## Command wrapper

```sh
"/Applications/Barista.app/Contents/Helpers/barista" run \
  --name "Build and test" -- make test
```

The wrapper preserves stdin, stdout, stderr, and the child’s exit code. It renews a 45-second lease every ten seconds, detects runner exit by PID/start-time identity, and releases its session when the command exits. SIGINT, SIGTERM, and SIGHUP are forwarded to the direct child. Descendants that detach may outlive the direct child; wrap the actual long-lived job.

`--display` also keeps the screen on. `--max-awake SECONDS` changes the eight-hour hard cap (maximum 86,400 seconds). Reaching that cap, stopping the session in the UI, or battery protection ends **sleep prevention**, not the running command. Heartbeats never revive a stopped/expired lease.

Arguments after `--` are passed directly to `/usr/bin/env`; they are not interpreted as shell source. For pipelines, explicitly invoke your shell:

```sh
"/Applications/Barista.app/Contents/Helpers/barista" run \
  --name "Pipeline" -- /bin/zsh -c 'make build && make test'
```

## Direct CLI control

```sh
CTL="/Applications/Barista.app/Contents/Helpers/barista"
SESSION_ID="$("$CTL" start --name "Research" --minutes 5)"
"$CTL" heartbeat "$SESSION_ID" --ttl 300 --progress 0.4 --message "Checking sources"
"$CTL" extend "$SESSION_ID" --minutes 15
"$CTL" status --json
"$CTL" stop "$SESSION_ID"
"$CTL" history --json
"$CTL" timer --minutes 60
```

`timer` starts the user’s own timer (0, 15, 60 or 240 minutes; 0 means until stopped) and fails if one is running. `cancel ID [ID ...]` stops every listed session, or none if any has ended. `acquire` aliases `start`; `release` aliases `stop`. `--pid PID` attaches a lease to a local process and its start-time token. `--seconds` is an alternative to `--minutes`. `stop --all` is for an explicit user request to end all awake sessions; prefer releasing your own ID.

`--json` returns a machine-readable object with `ok`, optional `session`, `state`, and `error`. Errors exit nonzero. Human-readable `start` and `heartbeat` print the session ID. `run` leaves stdout for the child, even with `--json`. Global options go after the command: `--json`, `--no-launch`, and `--socket PATH` (for isolated testing). `BARISTA_APP` can point to an app bundle if automatic discovery cannot locate it.

## Ownership, limits, and transport

- All sessions combine their requirements. If any active session needs the display on, it stays on. Stopping one session leaves others alone.
- Agent sessions must expire; TTL and hard caps are greater than zero and at most 24 hours. The hard cap starts at acquisition. Ordinary heartbeats cannot extend it; a heartbeat that sets `maxSeconds` restarts it from now (the Claude Code hook does this only when you send a new prompt). The cap is a safety net for stuck agents, not a security boundary: any local client can also acquire a new lease.
- At most 64 sessions are active simultaneously. Task names fit on one line and are at most 100 characters.
- Battery protection applies to every owner. Low battery while on external power does not block sessions. Reconnecting power permits new sessions; old sessions stay ended.
- The private Unix socket is `/tmp/com.connorbescos.barista-UID/control.sock` (directory mode 700, socket mode 600). Peer user IDs are checked. No TCP port or network service is used. This is user-account isolation, not isolation between mutually untrusted processes running as the same account.
- Sandboxed command tools may need permission to reach the local socket. A client-managed MCP server runs under that client’s applicable permissions. The app cannot override a host’s sandbox policy.
- Disabling **Local agent access** makes the control socket reply “disabled” to every request (it stays bound so clients don’t try to relaunch Barista), ends agent/command awake leases, and revokes any lapsed Claude turn so it needs a new prompt. It does not kill their work. App-owned/manual sessions remain.
- Closing the laptop lid or manually choosing Sleep can still put the Mac to sleep. Barista does not claim to bypass those actions.
