#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "[1/4] Building native-mac daemon..."
./native-mac/build.sh

echo "[2/4] Building app-mac menu bar host..."
./app-mac/build.sh

echo "[3/4] Assembling dist/FreeSkydive.app..."
APP="$ROOT/dist/FreeSkydive.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/engine/native-mac/bin"

cp "$ROOT/app-mac/bin/FreeSkydive" "$APP/Contents/MacOS/FreeSkydive"
chmod +x "$APP/Contents/MacOS/FreeSkydive"

cp "$ROOT/native-mac/bin/freeskydive-native" "$APP/Contents/Resources/engine/native-mac/bin/freeskydive-native"
chmod +x "$APP/Contents/Resources/engine/native-mac/bin/freeskydive-native"

rsync -a --exclude node_modules "$ROOT/orchestrator/" "$APP/Contents/Resources/engine/orchestrator/"
rsync -a --exclude .venv --exclude __pycache__ --exclude '*.pyc' "$ROOT/audio-daemon/" "$APP/Contents/Resources/engine/audio-daemon/"
if [[ "${1:-}" == "--dev-link" ]]; then
  printf '%s\n' "$ROOT" > "$APP/Contents/Resources/engine_root.txt"
fi

VERSION="${FREESKYDIVE_VERSION:-0.3.0}"
VERSION="${VERSION#v}"

cat > "$APP/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>FreeSkydive</string>
  <key>CFBundleIdentifier</key>
  <string>com.freeskydive.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>FreeSkydive</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>3</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>FreeSkydive 需要访问麦克风以进行本地实时语音识别与随时打断。</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>FreeSkydive 需要屏幕录制权限以理解当前窗口画面并辅助操作。</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>FreeSkydive 需要系统控制权限以配合辅助功能执行桌面操作。</string>
</dict>
</plist>
PLIST

echo "[4/4] Signing dist/FreeSkydive.app (ad-hoc local signature)..."
codesign --force --deep --sign - "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Done: $APP"
