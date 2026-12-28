<p align="center"><img src="site/assets/app-icon-1024.png" width="96" alt=""></p>

# Barista

Keep your computer awake for a timer, a build or a coding session. Barista tracks each one separately. When the build finishes, the timer keeps running. When the last session ends, your normal sleep settings take over.

**[Download the latest release](https://github.com/cb-117/barista/releases/latest)** · [Website](https://baristatime.app/) · [What's new](CHANGELOG.md) · [Build from source](docs/BUILD.md)

This page describes the current source, which can be ahead of the [latest release](https://github.com/cb-117/barista/releases/latest). The screenshots use sample data.

<p align="center">
  <img src="docs/images/dashboard-dark.png" width="900" alt="Mac Dashboard with four active agents, today’s tokens, estimated API cost, available capacity and an hourly activity chart">
</p>

## Install

| Platform | Download | First launch |
| --- | --- | --- |
| macOS 13 or later | [Barista.dmg](https://github.com/cb-117/barista/releases/latest/download/Barista.dmg) | Drag Barista to Applications, open it and click the cup in the menu bar. |
| Windows 10 or 11 | [Barista-Setup.exe](https://github.com/cb-117/barista/releases/latest/download/Barista-Setup.exe) | Run Setup, then look for the cup in the notification area. |
| Linux | [x86_64](https://github.com/cb-117/barista/releases/latest/download/barista-linux-x86_64.tar.gz) · [arm64](https://github.com/cb-117/barista/releases/latest/download/barista-linux-arm64.tar.gz) | Extract the archive, keep both binaries together and run `barista-app`. |

The timer works offline without a provider account. Barista saves no prompts unless you turn it on for an agent, in **Prompts → Save prompts** on Mac or **Settings → Save prompts locally** on Windows and Linux. The optional [shell](site/install.sh) and [PowerShell](site/install.ps1) installers run agent setup automatically. Review the scripts and [hook behavior](docs/AGENTS.md) before using them.

## Keep awake

On Mac, click the cup for **15 minutes**, **1 hour**, **4 hours** or **until stopped**. **More** lets you enter a duration, choose an end time or watch an app. Hold the cup or Option-click to toggle your timer. Right-click for quick actions. One-click mode reverses the click and hold actions.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/screenshots/panel-active-dark.png">
    <img src="site/assets/screenshots/panel-active-light.png" width="320" alt="Expanded panel showing duration, display, task progress and plan controls">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-compact-dark.png">
    <img src="docs/images/panel-compact-light.png" width="320" alt="Compact mode showing the awake state, four active tasks and a timer button">
  </picture>
</p>

- **Stop my timer** leaves other sessions alone. **Stop all** releases wake requests. Your commands and apps continue running.
- **Keep display on** controls the screen separately. Agent and command sessions let it sleep by default.
- **Battery** can release all sessions at a chosen charge level. The default is 20%. You can still put the computer to sleep manually. Closing the lid can also put it to sleep.
- **Notifications** separates timer reminders, agent completions, plan limits and workload warnings. Quiet hours and a one-hour mute silence routine alerts. Battery protection can still notify you.

## Explore the Mac app

Open Barista again from Finder or Spotlight for the main window. Use **⌘K** for search, **⌘0** to collapse the sidebar and **⌘,** for Settings. **⌘W** closes the window while sessions continue. **⌘Q** quits the app.

| Open | What you can do |
| --- | --- |
| Dashboard and Sessions | See which work is keeping the Mac awake. Rearrange, resize or hide dashboard sections. Select a session for details. |
| Activity and Projects | Select a day on the heat map, filter by project and compare periods. |
| Usage, Limits, Spend and Models | Check forecasted plan exhaustion, compare token use and inspect model IDs. Dollar amounts are API list-price estimates. Subscription bills can differ. |
| Agents and Prompts | Connect hooks, test MCP registration and control prompt saving. The prompt table loads 100 rows at a time. |
| Performance, Battery and Automations | Inspect CPU, memory and thermal conditions, set battery protection and schedule hours. |

**Sharing usage:** Mac exports include only the selected data and use anonymous project labels by default. Include project names only when appropriate. The separate `barista report` command writes a private, multi-period HTML file that can include local paths. [How usage and prices are calculated](docs/USAGE.md).

## Connect a coding agent

Open **Agents**, choose a client and review the settings before connecting. New hook registrations can require a client restart.

| Client | Hooks | Built-in MCP setup | Account and usage |
| --- | --- | --- | --- |
| Claude Code | Yes | Yes | Plan limits come from your Claude account, using Claude Code’s saved login, or from its status line. |
| Codex | Yes | Yes | Review hooks with `/hooks`. Plan limits come from your ChatGPT account, using Codex’s saved login, or from Codex’s logs. |
| GitHub Copilot CLI | Yes | Yes | Check registration with `copilot mcp get barista`. Session tracking only. |
| Grok Build | Yes | No | Session tracking only. |

On Mac, hover over an account to check the reported identity or select it to set a local nickname. When a provider exposes no identity, the nickname labels the local profile. Barista only reads those logins, and you can turn account limits off. Privacy mode hides account details, prompts and project names on screen.

Hooks and MCP are independent. **MCP prompt access starts off.** System reads, usage reads and session control have separate permissions. Each MCP connection controls only its own awake sessions. A client can send permitted results to its model provider. See [setup, removal, sample requests and MCP tools](docs/AGENTS.md).

## Use the CLI

On Mac, the helper is inside the app. Windows and Linux installations put `barista` on the command path.

```sh
# macOS
/Applications/Barista.app/Contents/Helpers/barista run --name "Build" -- make

# With barista on PATH
barista status
barista run --name "Tests" -- make test
barista usage --period week --json
```

The wrapper forwards the command's input, output and exit status. It renews a short wake request while the child runs. See [session ownership and time limits](docs/AGENTS.md#ownership-limits-and-transport).

## Windows and Linux

Windows uses a native tray and WebView2. Linux uses a tray menu and a read-only browser dashboard. The browser fallback connects to a temporary local endpoint. Linux needs a StatusNotifierItem tray for the icon. The CLI and hooks also work headlessly. See [desktop differences and build instructions](rust/README.md).

| | Mac | Windows | Linux |
| --- | --- | --- | --- |
| Timers, schedules, battery protection, CLI, hooks and MCP | Yes | Yes | Yes |
| Live plan limits, usage reports and limit alerts | Yes | Yes | Yes |
| Prompt history and saving | Yes | Yes | Yes |
| Dashboard | App window | App window | Browser, read-only |
| Session, timer and workload notifications | Yes | Yes, except heat | Yes, except heat |
| Quiet hours | Any hours | 22:00 to 07:00 | 22:00 to 07:00 |
| Automatic updates | Yes | Yes | No |
| `barista://` links, account nicknames, light or dark setting | Yes | No | No |
| Desktop widgets and Control Center | Signed App Group builds | No | No |

Windows and Linux follow the system’s light or dark setting. In scripts there, use `barista timer` and `barista stop` instead of links.

## Widgets

Mac desktop widgets show whether your Mac is awake, your timer, active tasks and plan limits. They require a signed App Group build and macOS 14 or later. The personal timer control in Control Center requires macOS 26. See [widget builds](docs/BUILD.md#mac-app).

## Privacy and updates

- **Local data.** The app keeps the last 20 session summaries. **Prompts** reads Claude Code’s and Codex’s own logs, plus any prompts you chose to save, and only when you open it. Clearing saved prompts permanently deletes Barista's copies and leaves provider logs intact. Screen privacy does not revoke MCP access.
- **Network use.** Plan limits, price updates and release checks use the network. You can turn each off. The optional [active-user count](docs/ACTIVE-USERS.md) sends platform, version and first-run flags without an installation ID. Control it under **Settings → Updates**.
- **Updates.** Mac and Windows clients from 0.1.2 onward can install verified stable releases after 24 hours when checks are enabled. Linux users can install the latest archive or rerun the installer.

## Contribute

[Build and test](docs/BUILD.md) · [Contributing](CONTRIBUTING.md) · [Report an issue](https://github.com/cb-117/barista/issues/new/choose) · [Accessibility](ACCESSIBILITY.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Report a vulnerability privately](SECURITY.md)

Barista is available under the [MIT license](LICENSE).
