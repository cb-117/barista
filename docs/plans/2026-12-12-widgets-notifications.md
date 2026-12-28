# Plan: widgets and notifications (phase 1 of the macOS 27 overhaul)

Date: 2026-12-12. Status: draft, not started. Branch when started: `widgets-notifications`.

## Goal

Add native macOS widgets (desktop and Notification Center) and richer, actionable notifications, in the macOS 27 look. Later phases: panel and menu redesign, dashboard window.

## Starting point

- Swift package, no Xcode project. `scripts/build-app.sh` builds and signs (ad hoc unless `BARISTA_SIGN_IDENTITY` is set).
- Bundle id `com.connorbescos.barista`. macOS 13 minimum.
- Notifications already exist in `Sources/Barista/AppRuntime.swift` (session end, limit alerts, weekly summary). They have no actions or categories.
- State lives in `~/Library/Application Support/Barista` and behind the control socket.
- Build and all `BaristaChecks` pass on macOS 27.3 / Xcode 27.2.

## Decisions

1. Widgets: a small Xcode project, `Widgets/BaristaWidgets.xcodeproj`, holding only the WidgetKit extension. SwiftPM targets stay as they are. `build-app.sh` builds the extension with `xcodebuild` and copies it into `Barista.app/Contents/PlugIns/`.
2. Shared state: the app writes a small JSON snapshot (awake state, time left, tasks, limit percentages) to an App Group container and calls `WidgetCenter.reloadAllTimelines()` when it changes. The widget only reads the snapshot. The sandboxed widget cannot use the control socket.
3. Widget actions: App Intents (start 1h, stop, toggle) that open the app over a `barista://` URL. The app does the work. Nothing in the widget touches power assertions.
4. Signing: team id and App Group id are build settings (`BARISTA_TEAM_ID`, `BARISTA_APP_GROUP`). Local builds use Patrick's development team. The upstream PR uses Connor's values and needs his provisioning, so the PR must say that.
5. Minimum OS: widgets need macOS 14 for interactive intents. The app stays on 13. The extension is only loaded on 14+.

## Widgets

- Small: cup, awake or resting, time left, one button (keep awake / stop).
- Medium: state plus up to three tasks (agent, command, app) with time left.
- Large: state, tasks, Claude and ChatGPT session and weekly limits with pace marks.
- Accented and vibrant rendering for desktop widgets. Liquid Glass styling through the system container background.

## Notifications

- Categories with actions: session ending ("Add 30 min", "Stop"), limit alert ("Open Usage"), weekly summary ("Open History").
- Thread ids per kind so they group.
- Time-sensitive level for "limit used up" only, behind a setting.
- Handle actions in the existing `notificationDelegate`.

## Steps

1. Snapshot model and writer in `BaristaCore`, with a check in `BaristaChecks`. (TDD)
2. Xcode project and widget extension skeleton, built by `build-app.sh`; app builds unchanged when the env vars are absent (widgets skipped).
3. Small, medium, large widgets with previews.
4. App Intents and `barista://` URL handling in the app.
5. Notification categories, actions and delegate handling, with checks.
6. Settings rows: widget info, time-sensitive toggle.
7. Verify: build universal, install to Applications, add each widget, run each action, trigger each notification, run all checks.

## Out of scope for this phase

Panel and menu redesign, dashboard window, Windows and Linux (`rust/`). No changes to release workflows until Connor agrees on signing.

## Shipping

Local only until Patrick says otherwise. Then: fork `cb-117/barista` (Patrick has read access only), push the branch to the fork, open a PR for Connor to approve.
