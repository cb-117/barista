# Contributing to Barista

A useful report can be as small as a numbered list of steps and the point where a timer behaved differently than expected. Check [open issues](https://github.com/cb-117/barista/issues) first. Use the [issue forms](https://github.com/cb-117/barista/issues/new/choose) for bugs, accessibility barriers and proposals. Report security issues [privately](SECURITY.md).

Please follow the [code of conduct](CODE_OF_CONDUCT.md). For changes to permissions, prompt storage, update behavior or the companion protocol, describe the data involved and the intended behavior before starting a large implementation.

## Run locally

Fork the project, branch from `main` and follow [Build, test and release](docs/BUILD.md). The Mac app is a Swift package. Windows and Linux share a Rust workspace under `rust/`. The website lives in `site/`. The optional phone companion and relay have a [separate setup guide](relay/README.md).

Use synthetic sessions for development. The installer and `barista setup` change user hook files. They are unnecessary for running tests. Keep login data, app groups, personal signing files, screenshots of real work and vendor artwork out of commits.

## Check your change

| Area | Checks |
| --- | --- |
| Mac sessions and CLI | `swift build`, `swift run BaristaChecks`, `python3 Tests/agent_integration.py` |
| Usage and account handling | `python3 Tests/usage_check.py --bin-dir .build/debug`, `zsh Tests/profile_check.sh` |
| Mac interface | `zsh Tests/screens.sh`, then check keyboard focus, appearance and reduced motion. See [Accessibility](ACCESSIBILITY.md). |
| Windows and Linux | From `rust/` run `cargo test --workspace --locked` and `cargo build --workspace --locked`. From the root run `python3 Tests/portable_smoke.py --bin-dir rust/target/debug`. |
| Reports and website | `node Tests/report_check.mjs`, `node Tests/worker_check.mjs`. Verify download links, keyboard access and phone-width layouts. |
| Companion protocol | `node relay/portable-check.mjs`, `node relay/push-check.mjs` and the [interoperability checks](relay/README.md). |

For a behavior change, include a regression check. If a platform is unavailable, say which checks still need someone on that platform.

## Submit a pull request

1. Keep the diff focused. Explain platform differences and preserve existing client behavior unless a migration is documented.
2. Add a short user-facing entry under **Unreleased** in [the changelog](CHANGELOG.md) when behavior changes. Leave release version changes to the release PR.
3. Run `git diff --check`. Review new files for generated projects, backups, private information and unnecessary dependencies.
4. Open the PR against `cb-117/barista` on `main`. Include verification results, known gaps and how to reverse changes to local data. Use examples with invented names and paths.

Publishing a release or deploying the website is a maintainer operation. Both workflows use the upstream repository's configuration.
