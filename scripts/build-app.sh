#!/bin/sh
# Builds build/suRemover.app. Usage: scripts/build-app.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."
config="${1:-debug}"
app="build/suRemover.app"

swift build -c "$config" --product suRemoverApp --disable-index-store
binary="$(swift build -c "$config" --show-bin-path)/suRemoverApp"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/suRemover"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>suRemover</string>
    <key>CFBundleExecutable</key><string>suRemover</string>
    <!-- Placeholder: choose a permanent ID on a domain you own before releasing. -->
    <key>CFBundleIdentifier</key><string>dev.suremover.app</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <!-- Lets apps be dropped on the Dock icon. -->
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Application</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array><string>com.apple.application-bundle</string></array>
        </dict>
    </array>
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
# Finder and the Dock keep showing an old icon unless the bundle itself looks newer.
touch "$app"
echo "Built $app"
