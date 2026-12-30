#!/bin/bash
# Builds Macfu.app — a portable bundle you can run without installation
# (copy to Applications, a USB stick, anywhere).
# Requirements: macOS 12+, Xcode Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

echo "==> swift build -c release"
# Try a universal binary (Apple Silicon + Intel) when a full Xcode toolchain
# is available; fall back to the host architecture with CLT-only setups.
if swift build -c release --arch arm64 --arch x86_64 2>/dev/null; then
    BIN=".build/apple/Products/Release/Macfu"
else
    swift build -c release
    BIN=".build/release/Macfu"
fi

APP="build/Macfu.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/Macfu"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Macfu</string>
    <key>CFBundleDisplayName</key>
    <string>Macfu</string>
    <key>CFBundleExecutable</key>
    <string>Macfu</string>
    <key>CFBundleIdentifier</key>
    <string>app.macfu.macfu</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Macfu использует AppleScript для запуска diskutil/dd с правами администратора (стандартный запрос пароля macOS).</string>
    <key>NSHumanReadableCopyright</key>
    <string>MIT License</string>
</dict>
</plist>
EOF

printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc sign so Gatekeeper treats the bundle consistently (unsigned/ad-hoc).
codesign --force -s - "$APP" 2>/dev/null || true

echo "==> Done: $APP"
echo "    Run with: open $APP"
echo "    First launch may require: right-click -> Open (app is not notarized)."
