#!/bin/bash
# Builds dist/Architect.app and a zip of it, and runs the self-test on the result.
#   scripts/release.sh 0.1.0
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:-}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: scripts/release.sh <major.minor.patch>" >&2; exit 1; }
# "What's new" shows this section to everyone who updates: move the Unreleased lines under it first.
grep -q "^## \[$version\] - " CHANGELOG.md || { echo "CHANGELOG.md has no '## [$version] - <date>' section" >&2; exit 1; }

swift build -c release
cargo build --release --locked --manifest-path link/Cargo.toml  # the helper that connects to paired computers
bin=$(swift build -c release --show-bin-path)
app=dist/Architect.app
rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/licenses"
cp "$bin/Architect" link/target/release/architect-link "$app/Contents/MacOS/"
cp -R Sources/Architect/Resources/monaco "$app/Contents/Resources/"
cp assets/AppIcon.icns "$app/Contents/Resources/"
cp CHANGELOG.md "$app/Contents/Resources/"
for f in .build/checkouts/*/LICENSE*; do cp "$f" "$app/Contents/Resources/licenses/$(basename "$(dirname "$f")").txt"; done

# App Transport Security: the Browser tab has to open http:// pages, above all the project's own dev servers.
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.renereose.architect</string>
  <key>CFBundleName</key><string>Architect</string>
  <key>CFBundleExecutable</key><string>Architect</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>To find and reach the computers you pair with Architect.</string>
  <key>NSAppTransportSecurity</key><dict>
    <key>NSAllowsArbitraryLoadsInWebContent</key><true/>
    <key>NSAllowsLocalNetworking</key><true/>
  </dict>
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"

# ponytail: ad-hoc signature, so macOS warns on first open; a Developer ID and notarytool go here when there is one.
codesign --force --sign - "$app/Contents/MacOS/architect-link"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/Architect" --check

zip="dist/Architect-$version-$(uname -m).zip"
ditto -c -k --keepParent "$app" "$zip"
echo "$zip"
shasum -a 256 "$zip"
