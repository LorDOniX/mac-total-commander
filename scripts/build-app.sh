#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFT_MODULECACHE_PATH="$PWD/.build/module-cache"
swift build -c release --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security "$@"
binary_dir=$(swift build -c release --show-bin-path --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security "$@")
app_path="$PWD/dist/Mac Commander.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$binary_dir/MacCommander" "$app_path/Contents/MacOS/MacCommander"
cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>MacCommander</string>
  <key>CFBundleIdentifier</key><string>cz.makudera.maccommander</string>
  <key>CFBundleName</key><string>Mac Commander</string>
  <key>CFBundleDisplayName</key><string>Mac Commander</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Pro zobrazení a správu vašich dokumentů.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Pro zobrazení a správu souborů na ploše.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Pro zobrazení a správu stažených souborů.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Pro správu souborů na připojených discích.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Pro správu souborů na připojených síťových discích.</string>
</dict></plist>
PLIST
codesign --force --sign - "$app_path"
print "Vytvořeno: $app_path"
