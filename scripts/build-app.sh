#!/bin/bash
# Build LimitBar.app from this checkout. Used by install.sh --from-source and by the release workflow.
#   scripts/build-app.sh <out-dir> [--universal]
# Produces <out-dir>/LimitBar.app, ad-hoc signed. Needs Command Line Tools (or Xcode for --universal).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: build-app.sh <out-dir> [--universal]}"
VERSION="$(cat VERSION)"
SCRATCH_ARGS=()
if [[ -n "${LIMITBAR_SCRATCH_PATH:-}" ]]; then
  SCRATCH_ARGS=(--scratch-path "$LIMITBAR_SCRATCH_PATH")
else
  FREE_G=$(df -g /System/Volumes/Data 2>/dev/null | awk 'NR==2{print $4}' || echo 99)
  if (( FREE_G < 15 )) && [[ -d /Volumes/Seagate ]]; then
    SCRATCH_ARGS=(--scratch-path "/Volumes/Seagate/Developer/DerivedData-Agents/limitbar-spm.noindex")
  fi
fi

if [[ "${2:-}" == "--universal" ]]; then
  # One arch at a time, then lipo: SwiftPM's multi-arch (xcbuild) path rejects the Swift 5 language mode.
  for a in arm64 x86_64; do swift build "${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}" -c release --product LimitBar --arch "$a"; done
  BIN="$(mktemp -d)/LimitBar"
  lipo -create -output "$BIN" \
    "$(swift build "${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}" -c release --arch arm64 --show-bin-path)/LimitBar" \
    "$(swift build "${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}" -c release --arch x86_64 --show-bin-path)/LimitBar"
  lipo -info "$BIN"
else
  swift build "${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}" -c release --product LimitBar   # only the menu bar app: never the CloudKit companion targets
  BIN="$(swift build "${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}" -c release --show-bin-path)/LimitBar"
fi

APP="$OUT/LimitBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/marks"
cp "$BIN" "$APP/Contents/MacOS/LimitBar"
cp Resources/marks/*.svg "$APP/Contents/Resources/marks/"
cp Resources/cli.sb "$APP/Contents/Resources/cli.sb"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.dancik.limitbar</string>
  <key>CFBundleName</key><string>Roomies</string>
  <key>CFBundleDisplayName</key><string>Roomies</string>
  <key>CFBundleExecutable</key><string>LimitBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>io.github.dancik.limitbar.porter</string>
    <key>CFBundleURLSchemes</key><array><string>roomies-porter</string></array>
  </dict></array>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Ad-hoc signature: no Apple Developer ID (see README → Security). It still seals the bundle, so
# `codesign --verify --strict` detects any byte changed after the build.
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "built $APP ($VERSION)"
