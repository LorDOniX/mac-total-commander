#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFT_MODULECACHE_PATH="$PWD/.build/module-cache"
# SwiftTerm can render without Metal when the optional Xcode toolchain is absent.
if [[ -z "${(M)@:#--build-system*}" ]] && ! xcrun metal --version >/dev/null 2>&1; then
    set -- --build-system native "$@"
fi
if [[ -n "${SPARKLE_FRAMEWORK:-}" ]]; then
    [[ -d "$SPARKLE_FRAMEWORK" && "${SPARKLE_FRAMEWORK:t}" == Sparkle.framework ]] || exit 2
    set -- "$@" -Xswiftc -DCOMMANDER_UPDATES -Xswiftc -F -Xswiftc "${SPARKLE_FRAMEWORK:h}" -Xlinker -F -Xlinker "${SPARKLE_FRAMEWORK:h}" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
fi
swift build -c release --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security "$@"
binary_dir=$(swift build -c release --show-bin-path --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security "$@")
app_path="${COMMANDER_APP_OUTPUT:-$PWD/dist/Mac Commander.app}"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"

cp Resources/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
/usr/bin/install -m 644 .build/checkouts/SwiftTerm/LICENSE "$app_path/Contents/Resources/SwiftTerm-LICENSE.txt"
/usr/bin/ditto "$binary_dir/SwiftTerm_SwiftTerm.bundle" "$app_path/Contents/Resources/SwiftTerm_SwiftTerm.bundle"

cp "$binary_dir/MacCommander" "$app_path/Contents/MacOS/MacCommander"
cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>MacCommander</string>
  <key>CFBundleIdentifier</key><string>cz.makudera.maccommander</string>
  <key>CFBundleName</key><string>Mac Commander</string>
  <key>CFBundleDisplayName</key><string>Mac Commander</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.1</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Pro zobrazení a správu vašich dokumentů.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Pro zobrazení a správu souborů na ploše.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Pro zobrazení a správu stažených souborů.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Pro správu souborů na připojených discích.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Pro správu souborů na připojených síťových discích.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Mac Commander hledá služby Bonjour a připojuje se k vybraným serverům na místní síti.</string>
  <key>NSBonjourServices</key><array>
    <string>_smb._tcp</string><string>_webdav._tcp</string><string>_webdavs._tcp</string><string>_sftp-ssh._tcp</string><string>_ftp._tcp</string>
  </array>
</dict></plist>
PLIST
if [[ -n "${SPARKLE_FRAMEWORK:-}" ]]; then
    [[ -n "${DEVELOPER_ID:-}" && "${UPDATE_FEED_URL:-}" == https://* && -n "${UPDATE_PUBLIC_KEY:-}" ]] || exit 2
    mkdir -p "$app_path/Contents/Frameworks"
    ditto "$SPARKLE_FRAMEWORK" "$app_path/Contents/Frameworks/Sparkle.framework"
    plutil -insert SUFeedURL -string "$UPDATE_FEED_URL" "$app_path/Contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$UPDATE_PUBLIC_KEY" "$app_path/Contents/Info.plist"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app_path/Contents/Frameworks/Sparkle.framework"
fi
if [[ -n "${DEVELOPER_ID:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app_path"
else
    codesign --force --sign - "$app_path"
fi
codesign --verify --deep --strict "$app_path"
print "Vytvořeno: $app_path"
