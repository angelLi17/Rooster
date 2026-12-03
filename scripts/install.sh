#!/bin/bash
# Builds WakeAlarm.app, installs it to /Applications, and adds a narrow sudo rule
# so the app can run exactly these pmset commands without a password prompt:
#   pmset schedule wake <date>         (hardware wake before the alarm)
#   pmset schedule cancel wake <date>
#   pmset -a disablesleep 0|1          (stay awake with the lid closed)
set -euo pipefail
cd "$(dirname "$0")/.."

ME="$(id -un)"
APP="WakeAlarm.app"

echo "==> Building (needs Xcode or Command Line Tools: xcode-select --install)"
swift build -c release

echo "==> Assembling $APP"
rm -rf "build/$APP"
mkdir -p "build/$APP/Contents/MacOS"
cp ".build/release/WakeAlarm" "build/$APP/Contents/MacOS/WakeAlarm"
cat > "build/$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>WakeAlarm</string>
  <key>CFBundleIdentifier</key><string>com.$ME.wakealarm</string>
  <key>CFBundleExecutable</key><string>WakeAlarm</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --deep -s - "build/$APP"

echo "==> Installing to /Applications"
rm -rf "/Applications/$APP"
cp -R "build/$APP" /Applications/

echo "==> Adding sudo rule for pmset (you'll be asked for your password once)"
RULE="/etc/sudoers.d/wakealarm"
TMP="$(mktemp)"
cat > "$TMP" <<EOF
# Installed by WakeAlarm. Remove with: sudo rm $RULE
$ME ALL=(root) NOPASSWD: /usr/bin/pmset schedule wake *, /usr/bin/pmset schedule cancel wake *, /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
EOF
if sudo visudo -cf "$TMP" >/dev/null; then
  sudo install -m 0440 -o root -g wheel "$TMP" "$RULE"
else
  echo "sudoers rule failed validation; not installed." >&2; exit 1
fi
rm -f "$TMP"

echo "==> Done. Opening WakeAlarm (look for the alarm icon in the menu bar)."
open "/Applications/$APP"
echo "Tip: add it under System Settings > General > Login Items so it's always running."
