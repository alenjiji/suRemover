#!/bin/sh
# Builds build/suRemover.app. Usage: scripts/build-app.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."
config="${1:-debug}"
app="build/suRemover.app"

swift build -c "$config" --product suRemoverApp --disable-index-store
binary="$(swift build -c "$config" --show-bin-path)/suRemoverApp"

mkdir -p "$app/Contents/MacOS"
cp "$binary" "$app/Contents/MacOS/suRemover"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>suRemover</string>
    <key>CFBundleExecutable</key><string>suRemover</string>
    <!-- Placeholder: choose a permanent ID on a domain you own before releasing. -->
    <key>CFBundleIdentifier</key><string>dev.suremover.app</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# Ad hoc signature: enough to run on this Mac, not to distribute.
codesign --force --sign - "$app"
echo "Built $app"
