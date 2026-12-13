#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

# Pass --universal for Intel + Apple Silicon. Other flags go to SwiftPM.
architectures=("$(uname -m)")
if [[ "${1:-}" == "--universal" ]]; then
    architectures=(arm64 x86_64)
    shift
fi
mkdir -p build
staging="$PWD/build/.Barista-stage-$$.app"
trap 'rm -rf "$staging"' EXIT
launcher="$staging/Contents/Library/LoginItems/BaristaLauncher.app"
mkdir -p "$staging/Contents/MacOS" "$staging/Contents/Helpers" "$staging/Contents/Resources" "$launcher/Contents/MacOS"
app_binaries=()
cli_binaries=()
launcher_binaries=()
for architecture in "${architectures[@]}"; do
    triple="${architecture}-apple-macosx13.0"
    swift build -c release --triple "$triple" --product BaristaApp "$@"
    swift build -c release --triple "$triple" --product barista "$@"
    swift build -c release --triple "$triple" --product BaristaLauncher "$@"
    bin_dir="$(swift build -c release --triple "$triple" --show-bin-path "$@")"
    app_binaries+=("$bin_dir/BaristaApp")
    cli_binaries+=("$bin_dir/barista")
    launcher_binaries+=("$bin_dir/BaristaLauncher")
done
lipo -create "${app_binaries[@]}" -output "$staging/Contents/MacOS/Barista"
lipo -create "${cli_binaries[@]}" -output "$staging/Contents/Helpers/barista"
lipo -create "${launcher_binaries[@]}" -output "$launcher/Contents/MacOS/BaristaLauncher"
cp Support/LauncherInfo.plist "$launcher/Contents/Info.plist"
cp Support/Barista.icns "$staging/Contents/Resources/Barista.icns"
cp Support/Info.plist "$staging/Contents/Info.plist"
# The version lives only in Sources/BaristaCore/Version.swift; stamp it into both bundles.
version="$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' Sources/BaristaCore/Version.swift)"
[[ -n "$version" ]] || { print -u2 "Couldn't read the version from Version.swift"; exit 1; }
for plist in "$staging/Contents/Info.plist" "$launcher/Contents/Info.plist"; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $version" "$plist"
done
cp docs/AGENTS.md "$staging/Contents/Resources/AgentGuide.md"
# Vendor logos for a local build only (git-ignored; their owners' permission is needed to ship them).
# Without them the app shows generic symbols.
if [[ -d LocalAssets/Logos ]]; then
    mkdir -p "$staging/Contents/Resources/Logos"
    cp LocalAssets/Logos/*.png "$staging/Contents/Resources/Logos/" 2>/dev/null || true
fi
# Ad-hoc by default. Set BARISTA_SIGN_IDENTITY (e.g. "Developer ID Application: …") to sign for
# distribution; that adds a secure timestamp, which notarization requires.
identity="${BARISTA_SIGN_IDENTITY:--}"
sign_flags=(--force --sign "$identity" --options runtime)
[[ "$identity" == "-" ]] || sign_flags+=(--timestamp)
codesign "${sign_flags[@]}" "$staging/Contents/Helpers/barista"
codesign "${sign_flags[@]}" "$launcher"

# Widgets need an App Group shared by the app and the extension, and a real signing identity.
# Set BARISTA_APP_GROUP (e.g. "TEAMID.com.connorbescos.barista") to build them; otherwise they're skipped.
app_group="${BARISTA_APP_GROUP:-}"
if [[ -n "$app_group" ]]; then
    [[ "$identity" != "-" ]] || { print -u2 "Widgets need BARISTA_SIGN_IDENTITY (ad-hoc signing can't use an App Group)"; exit 1; }
    command -v xcodegen >/dev/null || { print -u2 "Widgets need xcodegen (brew install xcodegen)"; exit 1; }
    xcodegen generate --quiet --spec Widgets/project.yml
    xcodebuild -quiet -project Widgets/BaristaWidgets.xcodeproj -scheme BaristaWidgets -configuration Release \
        -derivedDataPath .build/widgets ARCHS="${architectures[*]}" ONLY_ACTIVE_ARCH=NO BARISTA_APP_GROUP="$app_group" build
    mkdir -p "$staging/Contents/PlugIns"
    cp -R .build/widgets/Build/Products/Release/BaristaWidgets.appex "$staging/Contents/PlugIns/"
    /usr/libexec/PlistBuddy -c "Add :BaristaAppGroup string $app_group" "$staging/Contents/Info.plist"
    for name in Barista BaristaWidgets; do
        sed "s/\$(BARISTA_APP_GROUP)/$app_group/" "Support/$name.entitlements" > "build/.$name-$$.entitlements"
    done
    codesign "${sign_flags[@]}" --entitlements "build/.BaristaWidgets-$$.entitlements" "$staging/Contents/PlugIns/BaristaWidgets.appex"
    codesign "${sign_flags[@]}" --entitlements "build/.Barista-$$.entitlements" "$staging"
    rm -f build/.Barista-$$.entitlements build/.BaristaWidgets-$$.entitlements
else
    codesign "${sign_flags[@]}" "$staging"
fi

# Swap complete bundles; never overwrite a running executable in place.
if [[ -e "$PWD/build/Barista.app" ]]; then
    previous="$PWD/build/.Barista-previous-$$.app"
    mv "$PWD/build/Barista.app" "$previous"
    if ! mv "$staging" "$PWD/build/Barista.app"; then
        mv "$previous" "$PWD/build/Barista.app"
        exit 1
    fi
    rm -rf "$previous"
else
    mv "$staging" "$PWD/build/Barista.app"
fi
ln -sfn Barista.app/Contents/Helpers/barista "$PWD/build/barista"
print "Built: $PWD/build/Barista.app ($version)"
print "Agent CLI: $PWD/build/barista"
