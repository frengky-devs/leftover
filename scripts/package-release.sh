#!/bin/bash
# Builds the files attached to a GitHub release, into dist/:
#   Leftover-<version>.zip          the app (Apple silicon and Intel)
#   leftover-cli-<version>.zip      the command-line tool and its data
#   SHA256SUMS.txt                  checksums for both
#
#   scripts/package-release.sh              # version from the git tag on this commit
#   VERSION=1.2.0 scripts/package-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/version.sh

UNIVERSAL=1 scripts/build-app.sh

# Command-line tool. Its version is embedded as an Info.plist section so `leftover --version` can read it.
INFO="$(mktemp)"
cat > "$INFO" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID:-dev.frengky.leftover}.cli</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
</dict></plist>
PLIST
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}" --product leftover -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$INFO"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"
rm -f "$INFO"

rm -rf dist
mkdir -p dist/cli
cp "$BIN/leftover" dist/cli/
# Debug symbols name the folders the tool was built in. Remove them before signing.
xcrun strip -S dist/cli/leftover
# The table ships as a resource bundle that must sit next to the binary.
cp -R "$BIN/Leftover_LeftoverCore.bundle" dist/cli/
# SwiftPM notes the macOS build of the computer that built the bundle. Nothing reads it.
plutil -remove BuildMachineOSBuild dist/cli/Leftover_LeftoverCore.bundle/Contents/Info.plist
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" dist/cli/leftover

# Leave out extended attributes and other file metadata of this computer. TZ keeps the time zone out of the zips.
ZIP=(ditto -c -k --norsrc --noextattr --noqtn --noacl)
TZ=UTC "${ZIP[@]}" --keepParent build/Leftover.app "dist/Leftover-$VERSION.zip"
(cd dist/cli && TZ=UTC "${ZIP[@]}" . "../leftover-cli-$VERSION.zip")
rm -rf dist/cli
(cd dist && shasum -a 256 ./*.zip > SHA256SUMS.txt)

echo "Packaged $VERSION:"
ls -lh dist
