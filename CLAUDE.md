# Working on Barista

Start with [README.md](README.md) for the product and [CONTRIBUTING.md](CONTRIBUTING.md) for test commands. [docs/AGENTS.md](docs/AGENTS.md) documents the user-facing CLI and MCP protocol. Running its setup instructions changes real client preferences.

## Where changes belong

| Path | Responsibility |
| --- | --- |
| `Sources/Barista` | SwiftUI and AppKit views, menu panel, window routing and app lifecycle |
| `Sources/BaristaCore` | Session ownership, usage parsing, exports, hooks, permissions and provider interaction |
| `Sources/BaristaShared` | Shared widget snapshots and companion protocol |
| `Sources/BaristaCLI` | Command parsing, hook events, stdio MCP and shared tool catalog |
| `Widgets` and `mobile/ios` | XcodeGen specs, widget extensions, iPhone and Watch targets |
| `rust` | Windows and Linux CLI, tray, usage aggregation and loopback dashboard |
| `site` and `worker` | Static downloads, documentation, website routing and active-user count |
| `relay` | Optional companion transport, push support and portable bridge |

## Behavior to preserve

- Finishing one lease leaves unrelated work awake. A heartbeat cannot revive a user-stopped session. Keep the owner check on every control path.
- Keep the Swift and Rust control formats compatible. Rust extracts the MCP catalog and report template from Swift source at build time. Run both implementations against the shared integration suite when changing either contract.
- Use invented data and isolated directories. Avoid real logins, hook installation, notifications, phone pairing and power assertions in ordinary unit tests. Keep credentials, prompts and device identifiers out of logs, exports and sample images.
- Filter shared exports before serializing them. Preserve anonymous project labels by default. Treat local prompt capture and MCP prompt access as separate permissions.
- Test the smallest window, keyboard navigation, dark and light appearances, reduced motion and missing data. Use `zsh Tests/screens.sh` for synthetic renders.
- Edit XcodeGen specifications instead of generated projects. Keep private vendor art and signing assets out of source control.

## Before submitting

Use the [verification guide](docs/BUILD.md#verify) and run `git diff --check`. List untested platforms. The desktop version lives in `Sources/BaristaCore/Version.swift`. On upstream `main`, changing it can publish a release and changing site files can deploy the website. Keep production publishing separate from local verification.
