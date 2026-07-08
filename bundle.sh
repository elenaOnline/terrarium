#!/bin/bash
# Build Terrarium (release) and assemble a double-clickable Terrarium.app bundle.
# Usage: ./bundle.sh   →   ./Terrarium.app
set -euo pipefail
cd "$(dirname "$0")"

APP="Terrarium.app"
BIN_NAME="Terrarium"        # SPM product/executable name (module target dir is Sources/Clowder)
BUNDLE_ID="net.maherfamily.terrarium"
VERSION="2.0"

echo "▸ Building release…"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/$BIN_NAME"
if [[ ! -x "$BIN_PATH" ]]; then echo "build failed: $BIN_PATH not found" >&2; exit 1; fi

echo "▸ Assembling $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH" "$APP/Contents/MacOS/Terrarium"

# Fonts: copy the raw files into the app's own Resources/Fonts (the primary, machine-independent
# path resolved by TerrariumFonts). Also copy the SPM resource bundle as a belt-and-suspenders.
mkdir -p "$APP/Contents/Resources/Fonts"
cp Sources/Clowder/Resources/Fonts/*.otf Sources/Clowder/Resources/Fonts/*.ttf "$APP/Contents/Resources/Fonts/" 2>/dev/null || true
echo "  fonts → Contents/Resources/Fonts"
for b in "$BIN_DIR"/*.bundle; do
    [[ -e "$b" ]] && cp -R "$b" "$APP/Contents/MacOS/" && echo "  resource bundle: $(basename "$b")"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Terrarium</string>
    <key>CFBundleDisplayName</key><string>Terrarium</string>
    <key>CFBundleExecutable</key><string>Terrarium</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHumanReadableCopyright</key><string>A glass enclosure for your Claudes.</string>
</dict>
</plist>
PLIST

if [[ -f "Resources/AppIcon.icns" ]]; then
    cp "Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

codesign --force --deep --sign - "$APP" 2>/dev/null || echo "  (codesign skipped)"
echo "✓ Built $APP  —  open it with:  open $APP"
