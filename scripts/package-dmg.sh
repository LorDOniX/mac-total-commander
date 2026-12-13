#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p dist .build
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/image"
export COMMANDER_APP_OUTPUT="$stage/image/Mac Commander.app"
if [[ -n "${DEVELOPER_ID:-}${NOTARY_PROFILE:-}${SPARKLE_FRAMEWORK:-}${UPDATE_FEED_URL:-}${UPDATE_PUBLIC_KEY:-}" ]]; then
    : "${DEVELOPER_ID:?Chybí podpisová identita Developer ID Application}"
    : "${NOTARY_PROFILE:?Chybí název profilu notarytool v Klíčence}"
    if [[ -n "${UPDATE_FEED_URL:-}${UPDATE_PUBLIC_KEY:-}" ]]; then
        : "${SPARKLE_FRAMEWORK:?Chybí cesta k distribučnímu Sparkle.framework}"
    fi
    flavor=release
else
    flavor=local
fi
./scripts/build-app.sh "$@"
app="$COMMANDER_APP_OUTPUT"
if [[ "$flavor" == release ]]; then
    ditto -c -k --keepParent "$app" "$stage/application.zip"
    xcrun notarytool submit "$stage/application.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi
ln -s /Applications "$stage/image/Applications"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
arch=$(lipo -archs "$app/Contents/MacOS/MacCommander" | tr ' ' '-')
name="Mac-Commander-$version-$arch-$flavor.dmg"
hdiutil create -quiet -volname 'Mac Commander' -srcfolder "$stage/image" -format UDZO "$stage/$name"
if [[ "$flavor" == release ]]; then
    codesign --sign "$DEVELOPER_ID" --timestamp "$stage/$name"
    xcrun notarytool submit "$stage/$name" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/$name"
    xcrun stapler validate "$stage/$name"
fi
hdiutil verify "$stage/$name"
mv -f "$stage/$name" "dist/$name"
print "Vytvořeno: $PWD/dist/$name"
