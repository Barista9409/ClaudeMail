#!/bin/bash
# Mac で ClaudeMail.app と ClaudeMail.dmg を作る（出力先は app/dist）。
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)

(cd extension && npm ci && npm run pack)
(cd app && swift build -c release --arch arm64)

APP=app/dist/ClaudeMail.app
rm -rf app/dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(cd app && swift build -c release --arch arm64 --show-bin-path)/ClaudeMail" "$APP/Contents/MacOS/"
# 組み立てた Mac のフォルダ名（利用者の名前が入る）を残さない。
strip -S "$APP/Contents/MacOS/ClaudeMail"
if grep -aq "$HOME/" "$APP/Contents/MacOS/ClaudeMail"; then echo "注意：アプリの中に、この Mac のフォルダ名が残っています"; fi
cp extension/ClaudeMail.mcpb "$APP/Contents/Resources/"
ICONS=$(mktemp -d)/icon.iconset
mkdir "$ICONS"
for size in 16 32 128 256 512; do
  sips -z $size $size app/icon/icon.png --out "$ICONS/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) app/icon/icon.png --out "$ICONS/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONS" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.barista9409.mailer</string>
<key>CFBundleName</key><string>ClaudeMail</string>
<key>CFBundleExecutable</key><string>ClaudeMail</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER:-1}</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>io.github.barista9409.mailer.threads</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" app/dist/ClaudeMail.zip

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname ClaudeMail -srcfolder "$STAGE" -format UDZO app/dist/ClaudeMail.dmg
