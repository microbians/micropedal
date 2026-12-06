#!/bin/zsh
set -e

cd "$(dirname "$0")/KawaiPedalSwiftApp"
echo "Compilando KawaiPedalApp (Release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/KawaiPedalApp"
# Staged outside iCloud: iCloud adds Finder xattrs that codesign rejects.
APP_DIR="${TMPDIR:-/tmp}/KawaiPedalApp-build/KawaiPedalApp.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/KawaiPedalApp"
cp "Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>KawaiPedalApp</string>
    <key>CFBundleIdentifier</key>
    <string>com.microbians.kawaipedal</string>
    <key>CFBundleName</key>
    <string>Kawai F-30 Pedal</string>
    <key>CFBundleDisplayName</key>
    <string>Kawai F-30 Pedal</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "Firmando con Developer ID..."
xattr -cr "$APP_DIR"
codesign --force --deep --options runtime --timestamp \
    --sign "Developer ID Application" "$APP_DIR"
codesign --verify --strict --verbose=2 "$APP_DIR"

echo "Instalando en /Applications..."
pkill -x KawaiPedalApp || true
rm -rf "/Applications/KawaiPedalApp.app"
ditto "$APP_DIR" "/Applications/KawaiPedalApp.app"

echo "Aplicación instalada en /Applications/KawaiPedalApp.app"
