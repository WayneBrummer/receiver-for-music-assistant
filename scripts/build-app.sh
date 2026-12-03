#!/bin/zsh
# Build a release binary and wrap it into "Receiver.app" (ad-hoc signed).
# Usage: scripts/build-app.sh [--install]   (--install copies it to /Applications)
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release
APP="build/Receiver.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Receiver "$APP/Contents/MacOS/Receiver"
[[ -f Resources/AppIcon.icns ]] || swift scripts/make-icon.swift Resources
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Translations (SwiftPM resource bundle, looked up via Bundle.module). The app crashes without it.
cp -R .build/release/Receiver_Receiver.bundle "$APP/Contents/Resources/"
# Languages = the translation folders in Sources/Receiver/Resources (e.g. de.lproj).
LANGS=($(ls -d Sources/Receiver/Resources/*.lproj | xargs -n1 basename | sed 's/\.lproj$//'))
# Localized Info.plist strings (e.g. the Location permission prompt); English if none yet.
for lang in "${LANGS[@]}"; do
    mkdir -p "$APP/Contents/Resources/$lang.lproj"
    src="Resources/InfoPlist/$lang.lproj/InfoPlist.strings"
    [[ -f "$src" ]] || src="Resources/InfoPlist/en.lproj/InfoPlist.strings"
    cp "$src" "$APP/Contents/Resources/$lang.lproj/"
done
LOCALIZATIONS=$(printf '<string>%s</string>' "${LANGS[@]}")

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Receiver</string>
    <key>CFBundleDisplayName</key><string>Receiver</string>
    <key>CFBundleIdentifier</key><string>io.github.receiver-ma</string>
    <key>CFBundleExecutable</key><string>Receiver</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array>$LOCALIZATIONS</array>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSLocalNetworkUsageDescription</key><string>Connects to Music Assistant on your home network.</string>
    <key>NSLocationWhenInUseUsageDescription</key><string>Used only to read the Wi-Fi name so the app can tell when you are at home.</string>
    <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x Receiver 2>/dev/null || true
    rm -rf "/Applications/Receiver.app"
    cp -R "$APP" /Applications/
    open "/Applications/Receiver.app"
    echo "Installed to /Applications"
fi
