# Build, test and release Barista

Run the commands from the repository root.

## Mac app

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

## Verify

For a synthetic UI pass, run `zsh Tests/screens.sh`. It renders the Mac workspace and all three panel states under an isolated home and checks scrolling in the actual prompt table. Run `node Tests/report_check.mjs` for portable analytics and export isolation. If GitHub Copilot CLI with offline mode is installed, `python3 Tests/copilot_check.py` exercises registration, real CLI hooks and MCP with a synthetic local model. Add `--bin-dir rust/target/debug` for the portable CLI.

```sh
swift build
swift run BaristaChecks
zsh Tests/profile_check.sh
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

## Releasing

The version lives in one place: `Sources/BaristaCore/Version.swift`. `scripts/build-app.sh` stamps it into the app, and `barista version` prints it.

1. Bump `BaristaVersion.current` (for example `0.0.1` → `0.0.2`).
2. In [`CHANGELOG.md`](../CHANGELOG.md), rename **Unreleased** to `## [0.0.2] - YYYY-MM-DD` and start a new empty **Unreleased** section above it. CI fails, and nothing is released, until the new version has an entry.
3. Review the branch diff and CI results before merging into `main`. A version change on that branch starts the release workflow.

The **Release** workflow checks the new version, builds a universal app and publishes a matching tag on GitHub Releases. The release notes are that version’s `CHANGELOG.md` entry, followed by install instructions. The release includes:

- `Barista-<version>.dmg` and `Barista.dmg` (the same disk image; the website links to the stable name)
- `Barista-<version>.zip` and `Barista-<version>.zip.sig`, which the in-app updater uses
- `barista-<version>-windows-x86_64.zip`, `barista-<version>-linux-x86_64.tar.gz`, and `barista-<version>-linux-arm64.tar.gz`, built from `rust/` (which reads the same version), plus copies without the version for `install.sh` and `install.ps1`
- `SHA256SUMS.txt`

The Mac app checks the ZIP signature. Windows checks the Ed25519 signature on `SHA256SUMS.txt`, then matches the versioned installer against its signed SHA-256 before running it. The signing key comes from the `BARISTA_UPDATE_KEY` Actions secret, and the public key is `UpdateSignature.publicKey` in `Sources/BaristaCore/UpdateCheck.swift`. The workflow refuses to publish if they don’t match. To package a disk image locally: `pip install dmgbuild==1.6.5`, then `zsh scripts/make-dmg.sh`. Pushes that don’t change the version don’t create a release. Automatic updates use the GitHub release publication time. A sleeping or offline client catches up on a successful check after the deadline. A device still needs to be able to write its install location.

WidgetKit requires XcodeGen, a signing identity and the matching App Group. Without the group the packaging script omits the extension. The desktop release workflow does not publish the iPhone, Watch or relay targets. Check those version settings separately in [the mobile spec](../mobile/ios/project.yml).

The [website workflow](../.github/workflows/pages.yml) deploys changes under `site/` or `worker/` on upstream `main`. Check the website and release runs independently. Download links resolve to the latest published assets even if the site changes first.

Every push to `main` also attaches a universal `Barista.zip` to its **CI** run (kept for 30 days), so you can try any commit without releasing it.
