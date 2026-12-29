#!/bin/bash
# Mac で ClaudeMail.app と ClaudeMail.dmg を作る（出力先は app/dist）。
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="0.1.0"

(cd extension && npm ci && npm run pack)
(cd app && swift build -c release --arch arm64)

APP=app/dist/ClaudeMail.app
rm -rf app/dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(cd app && swift build -c release --arch arm64 --show-bin-path)/ClaudeMail" "$APP/Contents/MacOS/"
cp extension/ClaudeMail.mcpb "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.barista9409.mailer</string>
<key>CFBundleName</key><string>ClaudeMail</string>
<key>CFBundleExecutable</key><string>ClaudeMail</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER:-1}</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname ClaudeMail -srcfolder "$STAGE" -format UDZO app/dist/ClaudeMail.dmg
