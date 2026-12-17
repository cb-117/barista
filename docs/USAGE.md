# Usage tracking

Barista reports how much Claude Code, Codex, and Cursor have been used: sessions, requests, and tokens
per agent and model for today, this week, and this month, with an estimated API-price cost, plus active
time, tokens, models, and cost **per project**, and a visual report (`barista report`). Everything
is computed on this computer from files the agents already write; nothing is sent anywhere.

This page is the specification both implementations follow (Swift for macOS, Rust for Windows and
Linux). `Tests/usage_check.py` checks both against the same fixture
(`Tests/fixtures/usage/`), so they must produce identical numbers.

## Where the numbers come from

**Claude Code**: `*.jsonl` files anywhere under each projects folder (subfolders included, for
subagents). Projects folders: each comma-separated entry of `CLAUDE_CONFIG_DIR` plus `/projects`; if
unset, `~/.claude/projects` and `~/.config/claude/projects` (whichever exist).

- Count a line only if it is a JSON object with `"type": "assistant"`, an object at `message.usage`, and
  `message.model` a string other than `<synthetic>`. Skip anything else, including unparseable lines.
- Time: top-level `timestamp` (ISO 8601, with or without fractional seconds). Skip the line if missing.
- Session: top-level `sessionId`, else the file name without `.jsonl`.
- Deduplicate: when `message.id` exists, the key is `message.id + ":" + requestId` (`requestId` may be
  absent: use an empty string). Claude Code writes one line per content block with the same usage, and
  resumed sessions copy earlier messages into new files, so a key is counted once across all files.
- Tokens: `input_tokens` → input, `output_tokens` → output, `cache_read_input_tokens` → cache read.
  Cache writes: if `usage.cache_creation` is an object, `ephemeral_5m_input_tokens` → 5-minute writes and
  `ephemeral_1h_input_tokens` → 1-hour writes; otherwise all of `cache_creation_input_tokens` → 5-minute.
  Missing numbers are 0. One counted line is one request.

**Codex**: `*.jsonl` under `$CODEX_HOME/sessions` and `$CODEX_HOME/archived_sessions` (`CODEX_HOME`
defaults to `~/.codex`), read top to bottom with per-file state:

- `"type": "session_meta"` → session = `payload.id` (else `payload.session_id`, else the file name).
- `"type": "turn_context"` → current model = `payload.model`. Before any, the model is `unknown`.
- `"type": "event_msg"` with `payload.type == "token_count"` and an object at `payload.info.total_token_usage`:
  let `total` be that object and `prev` the last counted total in this file.
  - If `prev` exists and `total.total_tokens <= prev.total_tokens`: duplicate, skip.
  - Else delta = `total - prev` field by field (or `total` itself when there is no `prev`), and `prev = total`.
  - Map: input = `input_tokens - cached_input_tokens` (not below 0), cache read = `cached_input_tokens`,
    output = `output_tokens` (it already includes `reasoning_output_tokens`); no cache writes.
  - Time is the line's `timestamp`. One counted event is one request.

**Cursor**: Cursor's local files have no token counts, so Barista records what its hooks see, in
`cursor-usage.jsonl` in Barista's data folder (below). One JSON object per line, written by
`barista hook --agent cursor` with a single append:

```json
{"conversation":"…","event":"prompt","generation":"…","model":"…","project":"/Users/me/code/app","ts":"2026-11-01T16:20:04Z"}
{"conversation":"…","event":"stop","generation":"…","model":"…","project":"/Users/me/code/app","status":"completed","ts":"2026-11-01T16:25:04Z"}
```

`model`, `project` (the first of Cursor's `workspace_roots`), and `status` are omitted when Cursor
doesn't send them; records written before 0.0.12 have no `project`. Cursor reports a **turn** for each
`stop` (by distinct `generation`), its **active time** as `stop.ts - prompt.ts` for the same generation
(clamped to 0…4 hours; no prompt means 0), and **sessions** as distinct `conversation` values. A turn's
model is its stop's `model`, else its prompt's, else `unknown`, normalized like every model (below). Cursor has no token or cost figures.
Cursor's own token and cost data needs its Admin API (Enterprise teams); Barista doesn't call it.

**For every source**: log files are read in ascending byte order of their full path, so which copy of a
duplicate counts is deterministic. A request's **model** is its model ID cut at the first `[` or `@`
(`claude-haiku-5-5[1m]` → `claude-haiku-5-5`); date suffixes stay (`claude-sonnet-4-5-20250929`). A line
without a trailing newline is still being written: it is read on a later run, not now.

## Periods

Local time, ending now: **today** (from midnight), **week** (from Monday 00:00), **month** (from the 1st,
00:00), and **all**. A Claude or Codex request belongs to the period containing its timestamp; a Cursor
turn to the period containing its `stop`, and a Cursor session to every period with any of its events.

## Projects and active time

Every request, turn, and moment of activity belongs to a **project**: the folder the agent was working
in, grouped by Git repository.

**Folder.** Claude Code: the first top-level `cwd` string in the log file (any line type). Codex:
`payload.cwd` of the file's first `session_meta` that has one, else of its first `turn_context` that has
one. Cursor: a conversation's folder is the `project` of its first record (in file order) that has one.
A file or conversation without one has no folder. The folder is fixed per file (per conversation for
Cursor), so later `cd`s inside a session don't move it. Empty strings count as missing.

**Project.** At report time, drop trailing path separators from the folder, then walk up from it (the
folder itself first, then each parent, purely by path, without resolving symlinks) to the first
directory `D` holding a `.git` entry:

- `.git` is a directory: the project is `D`.
- `.git` is a file whose first line is `gitdir: G` (`G` relative to `D` if not absolute, with `.` and
  `..` resolved by path alone): if `G`'s path components contain `.git` followed by `worktrees` (a
  linked worktree), the project is the directory holding that `.git`, i.e. the main checkout;
  otherwise (a submodule) the project is `D`.
- Nothing found (or the folder no longer exists): the project is the folder itself.

The project's `name` is its last path component. Activity with no folder goes to one project with
`project: null`, named `Unknown`.

**Activity events** (whole seconds since 1970, rounded down):

- Claude Code: every line that parses as a JSON object with top-level `type` `user` or `assistant` and a
  parseable `timestamp` (whether or not it counts for tokens: duplicates and `<synthetic>` lines too).
- Codex: every `event_msg` line whose `payload.type` is `user_message` or `token_count` (including
  repeated totals and `info: null`), at its `timestamp`.
- Cursor: each record's `ts`, and each turn (a `stop` with its `prompt`, as above) as a span from the
  prompt to the stop, at most 4 hours.

**Active time** for a set of events and spans: sort them by start and join any two whose gap is at most
**15 minutes** (900 seconds; overlapping ones always join). Each joined run covers its first to its last
second; active time is the total length of the runs, each clipped to the period (`start` … now). A lone
event adds nothing. It is computed per project (all its agents together), per agent within a project,
and for the whole period (all projects together, so two projects worked on at once count once). It
measures wall-clock time with an agent busy or you replying within 15 minutes; a tool that runs more
than 15 minutes without a log line leaves a gap.

**Per project**, a period reports tokens, requests, and cost from its files' buckets (as for agents),
Cursor turns by their conversation, and **sessions**: distinct agent + session (Claude and Codex sessions
with a bucket in the period, Cursor conversations with a record in the period). A project is listed when
it has a session, request, turn, or active second in the period.

**Days.** Each project also lists the local calendar days in the period with active time or tokens:
active time with runs split at local midnight; tokens and cost by the local date of each bucket's start.

## Plan limits

Claude Code signs in with its own client. The optional Barista status line reads the `rate_limits` field from Claude Code, chains an existing status line and records a timestamp and window values. The Mac can also use a recent local Claude desktop snapshot. Refreshing a status line requires a new response in Claude Code. Barista does not sign in to Claude.ai or retrieve Claude Code credentials.

For ChatGPT, choose **Sign in with ChatGPT** for an isolated Codex profile or explicitly follow the existing Codex login. Authentication and refresh are handled by Codex. Barista requests `account/rateLimits/read` over local app-server stdio and saves the observation time, profile mode, plan, credits and windows. An isolated profile with stale data shows unavailable limits after one hour. It never borrows fresher values from another account’s session logs. Without a connected profile, Codex’s local log observations can still describe that activity. Local token totals always describe the configured agent logs, even when plan limits come from a separate account.

The `limits` array contains the available plans, windows and reset estimates. Missing windows indicate unavailable data. They do not imply unused capacity. An estimate can change as more requests arrive.

### Pace

A percentage alone doesn't say whether a window will run out before it resets. Every window also
reports `elapsedPercent`, `projectedPercent`, `limitAt`, and `pace`, each null when unknown. For a
window with `windowMinutes` W above 0 and a `resetsAt` R after now (so not `reset`):

- S = W × 60 and E = S − (R − now), the seconds of the window that have passed. If E ≤ 0 (the reset is
  more than a whole window away), all four are null.
- e = min(E ÷ S, 1). `elapsedPercent` = e × 100: where even use would put the bar.
- The rate is only trusted once e ≥ 0.08 and `usedPercent` ≥ 1 (early in a window one burst projects
  nonsense). Before that, `projectedPercent`, `limitAt`, and `pace` are null.
- `projectedPercent` = `usedPercent` ÷ e: the percentage at the reset if the rate so far holds (it can
  pass 100).
- `pace` = `"over"` when `usedPercent` ÷ e ≥ 100 (on course to run out before the reset), else `"ok"`.
- `limitAt` = now + (100 − `usedPercent`) × (e × S) ÷ `usedPercent` seconds, as an ISO time, when
  `usedPercent` is under 100 and that time is before R; else null.

`elapsedPercent` and `projectedPercent` are rounded to one decimal (half away from zero). Windows without
a length or a reset time (spend limits, extra usage, the Claude app's snapshot) have no pace. Pace uses
the current time with the last reported percentage, so it assumes nothing was used since the plan was
last observed (`observedAt`).

In the text output a window with a pace adds it after the reset time: `5-hour 62% (resets 3:10 PM · runs
out 1:40 PM)` when `limitAt` is set, else `Weekly 8% (resets Nov 14 · on pace for 30%)` with
`projectedPercent` rounded to a whole number.

### Limit alerts

The Barista app (not the CLI) can notify you as a window fills. It looks at the limits each time it
refreshes usage, when the **Limit alerts** setting is on (preference `limitAlerts`, default on) and
notifications are allowed as for the weekly summary. It remembers, per **slot** (`<agent>|<window id>`),
the window's reset time, the highest **level** already notified (0 to start), whether the window got
**hot**, and its `<Who> <label>` (for the reset notice).

The **running windows** are those of each available plan observed within the last hour that have a
`windowMinutes`, a `resetsAt` after now, and are not `reset`; if two share a slot, only the first counts.
A running window is the **same window**
as the one remembered for its slot unless its `resetsAt` is later than the remembered one by at least
half the window (`windowMinutes` × 30 seconds): reset times can jitter by a second between reports.

1. For each remembered slot whose reset time is at or before now, unless a running window is the same
   window (its reset time was corrected to a moment later, so it hasn't reset): if it was hot and the
   reset passed no more than an hour ago, notify **reset**. Then forget the slot.
2. For each running window:
   - If nothing is remembered for its slot, or it is not the same window, start at level 0, not hot.
     Remember the current `resetsAt` either way.
   - Its level is 100 when `usedPercent` ≥ 99.5; else 95 when ≥ 95; else 80 when ≥ 80; else 1 when
     `usedPercent` ≥ 40, `pace` is `over`, and `limitAt` is set; else 0.
   - If its level is above the remembered level, notify for that level (once, so a jump from 70% to
     96% sends only the 95 notice) and remember it.
   - It is hot once `usedPercent` ≥ 90.

Notifications use `<Who>`: `Claude` for `claude`, `ChatGPT` for `codex`, else the plan's name; `<label>`,
the window's label; `<N>`, `usedPercent` rounded to a whole number; and times written as `at 3:10 PM`
when under 24 hours away, else as a date (`on Nov 14`):

| Level | Title | Body |
| --- | --- | --- |
| 1 | `<Who> <label> limit is running hot` | `<N>% used. At this pace it runs out <limitAt>, before it resets <resetsAt>.` |
| 80, 95 | `<Who> <label> limit: <N>% used` | `At this pace it runs out <limitAt>. It resets <resetsAt>.` when `limitAt` is set, else `It resets <resetsAt>.` |
| 100 | `<Who> <label> limit reached` | `It resets <resetsAt>.` |
| reset | `<Who> <label> limit reset` | `A fresh window has started.` |

Clicking one opens Usage & Limits (Mac), or the panel's usage view (Windows). On Linux the limits are in
the tray menu, which a notification can't open, so the notice has no button.

**Installing the status line.** `barista statusline install|uninstall|status [--settings PATH]` edits
`~/.claude/settings.json` (or PATH), preserving everything else, with the same backup and
concurrent-edit rules as hooks. Install sets `statusLine` to `{"type": "command", "command": <the CLI
quoted as for hooks> + " statusline"}`. If another status line was set, Barista first saves that whole
object, with the settings file's path, in `statusline-chain-<KEY>.json` in its data folder, where KEY is
the first 16 hex digits of the FNV-1a 64-bit hash of the settings file's resolved absolute path (UTF-8),
and the command gets ` --chain KEY` appended. `barista statusline --chain KEY` runs the saved `command`
(through `/bin/sh -c`, or `cmd /C` on Windows) with the same stdin and prints its stdout instead of its
own line (if the backup is missing, it prints its own line). Each settings file has its own backup, so
installing into one never touches another's. Uninstall restores the saved object (or removes `statusLine`
if the command has no `--chain`) and deletes that backup. If the command has `--chain KEY` but the backup
is missing or unreadable, uninstall fails with an error and leaves the settings file unchanged (the
`.barista-backup` copy from install still holds the original). Status prints `Connected`, `Connected (in front of your own status line)`, or
`Not connected`. `barista setup` and connecting Claude Code in the app also install it.

## Cost estimates

Prices come from `Sources/BaristaCore/ModelPrices.swift` (USD per million tokens; the Rust build reads
the same JSON), updated once a day from [LiteLLM's price list](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json)
while the app's update checks are on. The app downloads it with a plain HTTPS GET (no identifiers) when
`model-prices.json` in the data folder is a day old (a failed download waits an hour), and saves its
first-party chat models (Anthropic, OpenAI, Gemini, xAI, DeepSeek, Mistral) by bare name
(`gemini/gemini-4-neon` → `gemini-4-neon`) with their short-context rates: OpenAI's cache writes are 0, a
missing cache-read rate is the input rate, and a missing 1-hour write rate the 5-minute one. A download
with fewer than 50 such models is ignored. Downloaded entries replace built-in ones of the same model;
built-in models it lacks stay. The CLI and MCP server read the saved file but never download, and
`estimateNote` dates the prices by the download (UTC) when there is one. The model is cut at the first `[` or `@`, then the longest price entry that equals it or
is followed in it by `-` wins. Cost = input × `input` + output × `output` + cache read × `cacheRead` +
5-minute writes × `cacheWrite5m` + 1-hour writes × `cacheWrite1h`, divided by 1,000,000. Tokens of an
unlisted model are counted as **unpriced**. These are pay-as-you-go API rates, not what a Claude,
ChatGPT, or Cursor subscription charges, and every display says so.

## Cache

Re-reading every log each time would be slow (Claude Code keeps tens of MB), so each implementation
keeps a private cache in the data folder (`usage-cache.json` for Swift, `usage-cache-portable.json` for
Rust). Per log file it stores the byte offset read so far (always just after a newline, so a line being
written is re-read later), the per-file parser state (Codex `prev`, model, session), the dedupe keys the
file contributed, the file's hourly buckets: `(model, session, hour start)` → input, output, cache
read, 5-minute writes, 1-hour writes, requests, its folder (see Projects), and its activity as runs
(`[first, last]` seconds, joined by the 15-minute rule as lines arrive; runs may overlap or be out of
order, since the report joins them again). Project roots are resolved at report time, never cached. A file that shrinks is re-read from the start (its own
keys and buckets dropped first). Buckets of files that disappear are kept, so totals outlive the agents'
own log cleanup. Deleting the cache rebuilds it from whatever logs remain.

Hourly buckets would miss requests near local midnight in time zones offset by 30 or 45 minutes, so
buckets are **15 minutes** long (`(model, session, quarter-hour start)`), and a bucket counts in a period
when its start is at or after the period's start and at or before now. Codex logs are identified by
**file name** (not path), so archiving a conversation (Codex moves its log from `sessions` to
`archived_sessions`) continues the same cache entry instead of counting it twice. A log that becomes
empty, or shorter than what was read, drops what it contributed and is read again from the start.

**Data folder**: `BARISTA_DATA_DIR` if set; else macOS `~/Library/Application Support/Barista`,
Linux `$XDG_DATA_HOME/barista` or `~/.local/share/barista`, Windows `%LOCALAPPDATA%\Barista`.

## Output

`barista usage [--period today|week|month|all] [--json]`. Without `--period`: today, week, and month. The text output starts with a **Limits** block (one line per plan, e.g. `Claude plan   5-hour 24% (resets 3:10 PM) · Weekly 0% (reset)` with `as of …` when older than 10 minutes).
With `--period`, that period alone, broken down by model. Runs locally; never needs the app.

JSON (keys sorted, like every Barista reply):

```json
{
  "estimateNote": "Costs are estimates at API list prices (checked 2026-11-01), not what a subscription charges.",
  "generatedAt": "2026-11-01T18:00:00Z",
  "limits": [
    {"agent": "claude", "name": "Claude plan", "available": true, "source": "Claude Code",
     "observedAt": "…", "plan": null, "credits": null,
     "windows": [{"id": "five_hour", "label": "5-hour", "windowMinutes": 300, "usedPercent": 23.5,
                  "resetsAt": "…", "reset": false, "elapsedPercent": 50, "projectedPercent": 47,
                  "limitAt": null, "pace": "ok"}]},
    {"agent": "codex", "name": "ChatGPT plan", "available": true, "source": "Codex",
     "observedAt": "…", "plan": "prolite", "credits": {"balance": "75000.0000000000", "unlimited": false},
     "windows": [{"id": "primary", "label": "Weekly", "windowMinutes": 10080, "usedPercent": 6, "resetsAt": "…", "reset": false,
                  "elapsedPercent": null, "projectedPercent": null, "limitAt": null, "pace": null}]},
    {"agent": "cursor", "name": "Cursor", "available": false, "source": null, "observedAt": null,
     "plan": null, "credits": null, "windows": []}
  ],
  "periods": [{
    "id": "today", "label": "Today", "start": "2026-11-01T07:00:00Z",
    "totalTokens": 0, "estimatedCost": 0,
    "agents": [{
      "agent": "claude", "name": "Claude Code",
      "sessions": 0, "requests": 0, "turns": 0, "activeSeconds": 0,
      "inputTokens": 0, "outputTokens": 0, "cacheReadTokens": 0, "cacheWriteTokens": 0,
      "totalTokens": 0, "unpricedTokens": 0, "estimatedCost": 0,
      "models": [{"model": "claude-opus-5-5", "sessions": 0, "requests": 0, "turns": 0,
                  "inputTokens": 0, "outputTokens": 0, "cacheReadTokens": 0, "cacheWriteTokens": 0,
                  "totalTokens": 0, "unpricedTokens": 0, "estimatedCost": 0}]
    }]
  }]
}
```

- `limits` always lists `claude`, `codex`, `cursor` in that order. `available` is false when nothing has
  been observed (then `source`, `observedAt` are null and `windows` empty). Claude `source` is `Claude
  account`, `Claude Code`, or `Claude app`; window ids are `five_hour`, `seven_day`, `spend_limit` (status
  line) or `five_hour`, `seven_day` (app); `spend_limit` adds `usedUSD`, `limitUSD`, `period` when present.
  `resetsAt` is ISO or null. Codex `source` is `ChatGPT account` or `Codex`; its window ids are `primary`,
  `secondary`. `credits` is null unless reported. `plan` is the plan's name when known (`Max 5x`,
  `prolite`), else null. Every window has `elapsedPercent`, `projectedPercent`, `limitAt`, and `pace`
  (see Pace), null when unknown.
- `agents` always lists `claude`, `codex`, `cursor` in that order; `models` is sorted by `totalTokens`
  descending, then `turns` descending, then name.
- `cacheWriteTokens` = 5-minute + 1-hour writes. `totalTokens` = input + output + cache read + cache write.
- `estimatedCost` is `null` when the entry has tokens and none of them are priced, and for Cursor;
  otherwise the priced part's cost rounded to 6 decimals. Period `estimatedCost` sums the agents' non-null
  costs. Claude and Codex report active seconds from merged activity intervals across projects. Their `turns` field stays zero. Legacy Cursor records lack token counts.
- Human output shows tokens as `950`, `12.4K`, `3.1M`, `1.2B`, and cost as `~$9.87` (`<$0.01` when
  positive but under a cent, `no price` when nothing is priced).

Each period also has `activeSeconds` (all projects together) and `projects`:

```json
"projects": [{
  "project": "/Users/me/code/app", "name": "app",
  "activeSeconds": 1145, "sessions": 2, "requests": 6, "turns": 0,
  "inputTokens": 0, "outputTokens": 0, "cacheReadTokens": 0, "cacheWriteTokens": 0,
  "totalTokens": 6745, "unpricedTokens": 110, "estimatedCost": 0.024278,
  "agents": [{"agent": "claude", "name": "Claude Code", "activeSeconds": 665, "sessions": 1, "requests": 3, "turns": 0, "…": "token fields and estimatedCost"}],
  "models": [{"agent": "codex", "model": "gpt-6.1-sol", "sessions": 1, "requests": 2, "turns": 0, "activeSeconds": 0, "…": "token fields and estimatedCost"}],
  "days": [{"date": "2026-10-30", "activeSeconds": 1145, "totalTokens": 6745, "estimatedCost": 0.024278}]
}]
```

- `projects` is sorted by `activeSeconds` descending, then `totalTokens` descending, then `turns`
  descending, then `name`, then `project`; the `Unknown` project is always last.
- A project's (and a project agent's) `estimatedCost` is `null` when none of its tokens are priced
  (including when it has no tokens); otherwise the priced part's cost rounded to 6 decimals. A day's
  `estimatedCost` is always a number (0 when nothing is priced), rounded to 6 decimals.
- A project's `agents` lists only agents with a session, request, turn, or active second there, in the
  order `claude`, `codex`, `cursor`; Cursor's has `estimatedCost: null`. A project's `models` has the
  same fields as an agent's models plus `agent` (`activeSeconds` is the sum of Cursor turn times, 0 for
  the others), sorted like agent models, then by `agent`.
- `days` is in ascending date order (`YYYY-MM-DD`, local).

The text output of `barista usage --period P` ends with a **Projects** block, one line per project (at
most 10, then `  … and N more`): `  app           19m active · 2 sessions · 6.7K tokens · ~$0.02` (name
padded to the longest shown, at most 24 characters; token and cost parts left out when it has no tokens;
`Cursor` turns as `2 turns` before the tokens when it has any).

The MCP tool `barista_usage` (optional `period`, default `week`) returns the same JSON, limits and pace
included, so an agent can check how much of a plan is left, and whether it is on course to run out,
before starting a large job.

## Visual report

`barista report [--period today|week|month|all] [--output PATH] [--no-open] [--json]` writes a
self-contained HTML page (nothing loaded from the network) with every period's usage and projects, then
opens it in the default browser (macOS `open`, Linux `xdg-open`, Windows `explorer.exe`) unless
`--no-open`. `--period` picks the period shown first (default `week`); the page always holds `today`,
`week`, `month`, and `all`. The file goes to PATH, else `usage-report.html` in the data folder, written
atomically. It prints `Wrote <path>`; with `--json`, `{"opened": <bool>, "path": "<path>"}`.

The page is the template in `Sources/BaristaCore/ReportTemplate.swift` (the Rust build extracts the text
between its `#"""` markers) with the one occurrence of `/*BARISTA_REPORT_DATA*/null` replaced by the
report JSON (the `barista usage --json` shape with all four periods, plus `"initialPeriod": "<period>"`),
in which every `<`, `>`, and `&` is written as `\u003c`, `\u003e`, and `\u0026`. The page renders all text
with `textContent`, never as HTML.

### In Barista's window

The Mac workspace uses native tables, charts and inspectors. Select a date, project, agent or model to narrow a report. Sharing uses a separate projection of the selected rows. Project labels are anonymous by default. Including names never includes full folder paths. HTML, CSV, PDF and image exports exclude prompt texts, other periods, account data and session details.

The Windows WebView2 dashboard and the Linux browser dashboard reuse the HTML template. Period, metric and table filters apply to the current view. The browser receives opaque project identifiers and cannot open folders. The loopback listener accepts a single initial navigation, then checks the host, origin and a private page header for refresh requests. Refreshes end after inactivity, a new launch or an hour. To share, use the export actions in the page. Keep the private file written by `barista report` on your own computer.

## Weekly summary

On Mondays from 9:00 local time through Tuesday, Barista sends one notification for the week before
(Monday 00:00 to Sunday 24:00, local): `Last week: <active time> across <n> projects, about $<cost> at API
prices.` (`in 1 project`; the cost is shown to the cent under $10, rounded to whole dollars from $10, and left out
under $0.01).
Active time and cost are the sums of every project's `days` entries for those seven dates, from the
`all` period; a project counts if it has active time or tokens on any of them. Nothing is sent with under a
minute of active time. Each week is sent once (the app remembers the week's Monday). It needs
notifications on (Mac: allowed for Barista; Windows and Linux: **Notify me when sessions end**) and the
**Weekly usage summary** setting (default on). Clicking it, or its **Open history** button, opens History.

The menu-bar popover (Mac) and the panel (Windows) also show the **last 7 days** of active time (each
day's sum over the `all` period's projects, today last) as a small chart; clicking it opens History.

## Cursor hooks

`barista hooks install --agent cursor` (and `barista setup` when `~/.cursor` exists) writes
`~/.cursor/hooks.json` (`{"version": 1, "hooks": {event: [{"command": …, "timeout": 10}]}}`) for
`beforeSubmitPrompt`, `postToolUse`, `afterAgentResponse`, `stop`, and `sessionEnd`. The command is
`'…/barista' hook --agent cursor` on macOS and Linux and `& "C:/…/barista.exe" hook --agent cursor` on
Windows, where Cursor runs hooks through PowerShell.

| Event | Effect | Prints |
| --- | --- | --- |
| `beforeSubmitPrompt` | Record a prompt; start or renew the conversation's lease (may start Barista) | `{"continue":true}` |
| `postToolUse`, `afterAgentResponse` | Renew (same rules as Claude tool events) | `{}` |
| `stop` | Record a stop; release the lease | `{}` |
| `sessionEnd` | Release the lease | `{}` |

Leases are keyed `cursor-<conversation_id>` and titled `Cursor · <first workspace root's folder>`.
Uninstalling removes only Barista's entries and deletes `hooks.json` if nothing but `"version"` remains
(unless it's a symlink).
