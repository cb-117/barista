#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
mkdir -p .build/screens .build/screen-fixture
sources=(Sources/Barista/*.swift)
# Keep public captures independent of logos bundled for local development.
mkdir -p .build/screen-runner
runner="$PWD/.build/screen-runner/screen-checks"
[[ ! -e .build/screen-runner/Logos ]] || exit 1
swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 6 -I .build/debug .build/debug/BaristaCore.o .build/debug/BaristaShared.o \
    "${(@)sources:#*/BaristaApp.swift}" Tests/ScreenChecks.swift -o "$runner"
fixture="$PWD/.build/screen-fixture"
if [[ "${1:-}" == "--preview" ]]; then
    app="$PWD/.build/Barista Preview.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$runner" "$app/Contents/MacOS/Preview"
    cp Support/Barista.icns "$app/Contents/Resources/Barista.icns"
    cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.barista.preview</string>
<key>CFBundleName</key><string>Barista Preview</string>
<key>CFBundleIconFile</key><string>Barista</string>
<key>CFBundleExecutable</key><string>Preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
    codesign --force --sign - "$app"
    open -n --env HOME="$fixture" --env CFFIXED_USER_HOME="$fixture" --env BARISTA_DATA_DIR="$fixture" \
        --env CLAUDE_CONFIG_DIR="$fixture/.claude" --env CODEX_HOME="$fixture/.codex" "$app" --args --preview
else
HOME="$fixture" CFFIXED_USER_HOME="$fixture" BARISTA_DATA_DIR="$fixture" \
    CLAUDE_CONFIG_DIR="$fixture/.claude" CODEX_HOME="$fixture/.codex" "$runner"
fi
