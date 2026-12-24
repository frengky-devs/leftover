#!/bin/bash
# Builds build/Leftover.app from the Swift package.
#
#   scripts/build-app.sh                  # version from the latest git tag, ad-hoc signed
#   VERSION=1.2.0 scripts/build-app.sh
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#
# Environment:
#   VERSION        version shown in Finder and About. Default: latest tag "vX.Y.Z" without the "v",
#                  plus "-dev" when there are commits after it; "0.0.0-dev" when there is no tag.
#   BUILD_NUMBER   increasing build number (default: number of commits)
#   BUNDLE_ID      bundle identifier (default: dev.frengky.leftover)
#   SIGN_IDENTITY  codesign identity (default: "-" = ad-hoc)
#   UNIVERSAL      1 = Apple silicon and Intel (default), 0 = this Mac's architecture only (faster)
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/version.sh

BUNDLE_ID="${BUNDLE_ID:-dev.frengky.leftover}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP=build/Leftover.app

# macOS bash 3.2 treats an empty array as unset, so it is expanded below only when it has a value.
ARCH_FLAGS=()
if [ "${UNIVERSAL:-1}" = 1 ]; then ARCH_FLAGS=(--arch arm64 --arch x86_64); fi

swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product LeftoverApp
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/LeftoverApp" "$APP/Contents/MacOS/Leftover"
# Debug symbols name the folders the app was built in. Remove them before signing.
xcrun strip -S "$APP/Contents/MacOS/Leftover"
# The app reads the table from Contents/Resources (see KnownApps.bundled()).
cp Sources/LeftoverCore/Resources/known_apps.json "$APP/Contents/Resources/"

# The layered icon (made with Icon Composer) becomes Assets.car, plus an .icns for older places that need one.
ICON_LOG="$(mktemp)"
# Full paths: the tool actool talks to may still be running with another folder as its working directory.
xcrun actool "$PWD/Assets/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --target-device mac \
  --output-partial-info-plist /dev/null --errors --warnings > "$ICON_LOG" 2>&1 || true
if [ ! -s "$APP/Contents/Resources/Assets.car" ] || [ ! -s "$APP/Contents/Resources/AppIcon.icns" ]; then
  echo "The app icon could not be built:" >&2
  cat "$ICON_LOG" >&2
  exit 1
fi
rm -f "$ICON_LOG"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Leftover</string>
  <key>CFBundleDisplayName</key><string>Leftover</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>Leftover</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>MIT License. github.com/frengky-devs/leftover</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Leftover looks for build output in your projects and reads which tool versions they use. Nothing is changed without your confirmation.</string>
</dict></plist>
PLIST

codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"
echo "Built $APP $VERSION ($BUILD_NUMBER)"
