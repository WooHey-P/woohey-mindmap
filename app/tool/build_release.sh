#!/bin/sh
# Builds the release files attached to a GitHub release, with fixed names:
#   build/release/woohey-mindmap-macos.dmg     (universal: Apple Silicon + Intel, Developer ID app, notarized dmg)
#   build/release/appcast.xml                  (update feed for the dmg app, see tool/embed_sparkle.sh)
#   build/release/woohey-mindmap-android.apk   (signed with the upload key, see android/app/build.gradle.kts)
# Run from app/ on macOS: WOOHEY_MINDMAP_TEAM=<Apple team ID> sh tool/build_release.sh
# Needs a Developer ID Application identity (with its private key) in the keychain; no Xcode account,
# so it also works with the screen locked. Notarization uses an App Store Connect API key, either from
# WOOHEY_MINDMAP_NOTARY_KEY (.p8 path) + _KEY_ID + _ISSUER, or from a keychain profile stored once:
#   xcrun notarytool store-credentials woohey-mindmap --key <AuthKey.p8> --key-id <id> --issuer <issuer>
set -eu
cd "$(dirname "$0")/.."
flutter() { if command -v fvm >/dev/null 2>&1; then fvm flutter "$@"; else command flutter "$@"; fi; }
props="${WOOHEY_MINDMAP_KEY_PROPERTIES:-$HOME/.config/woohey-mindmap/key.properties}"
out=build/release
rm -rf "$out" && mkdir -p "$out"

# --- Android ---
[ -f "$props" ] || { echo "missing $props — refusing to ship a debug-signed APK" >&2; exit 1; }
if [ -z "${WOOHEY_MINDMAP_KEY_PASSWORD:-}" ]; then
  WOOHEY_MINDMAP_KEY_PASSWORD=$(security find-generic-password -s woohey-mindmap-upload-key -w)
fi
export WOOHEY_MINDMAP_KEY_PASSWORD
# 클라우드(계정·저장·실시간). 마감 알림은 레포 밖 Firebase 설정이 있을 때만(google-services.json → Gradle 플러그인)
cloud="--dart-define=CLOUD=true --dart-define=LIVE=true"
gs="${WOOHEY_MINDMAP_GOOGLE_SERVICES:-$HOME/.config/woohey-mindmap/google-services.json}"
push=""
if [ -f "$gs" ]; then cp "$gs" android/app/google-services.json && push="--dart-define=PUSH=true"; fi
# shellcheck disable=SC2086
flutter build apk --release $cloud $push
cp build/app/outputs/flutter-apk/app-release.apk "$out/woohey-mindmap-android.apk"

store=$(sed -n 's/^storeFile=//p' "$props")
alias=$(sed -n 's/^keyAlias=//p' "$props")
want=$(keytool -list -v -keystore "$store" -alias "$alias" -storepass:env WOOHEY_MINDMAP_KEY_PASSWORD \
  | sed -n 's/.*SHA256: *//p' | tr -d ':' | tr 'A-F' 'a-f')
apksigner=$(ls "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/apksigner | tail -1)
got=$("$apksigner" verify --print-certs "$out/woohey-mindmap-android.apk" | sed -n 's/.*certificate SHA-256 digest: //p' | head -1)
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "APK is not signed with the upload key ($got)" >&2; exit 1; }
echo "apk signed with upload key $got"

# --- macOS: Developer ID signature from the keychain, app and dmg notarized with notarytool ---
team="${WOOHEY_MINDMAP_TEAM:?set WOOHEY_MINDMAP_TEAM to the Apple team ID}"
signer=$(security find-identity -v -p codesigning | sed -n "s/.*) \([0-9A-F]*\) \"Developer ID Application: .* ($team)\"/\1/p" | head -1)
[ -n "$signer" ] || { echo "no Developer ID Application identity for team $team in the keychain" >&2; exit 1; }
# The keychain profile is unreadable while the screen is locked; an API key file works either way.
if [ -n "${WOOHEY_MINDMAP_NOTARY_KEY:-}" ]; then
  set -- --key "$WOOHEY_MINDMAP_NOTARY_KEY" --key-id "${WOOHEY_MINDMAP_NOTARY_KEY_ID:?}" --issuer "${WOOHEY_MINDMAP_NOTARY_ISSUER:?}"
else
  set -- --keychain-profile woohey-mindmap
fi
notary_auth="$*"
notarize() {
  # shellcheck disable=SC2086
  xcrun notarytool submit "$1" $notary_auth --wait | tee "$notary/$(basename "$1").log"
  grep -q 'status: Accepted' "$notary/$(basename "$1").log" || { echo "notarization failed: $1" >&2; exit 1; }
}
# shellcheck disable=SC2086
flutter build macos --release $cloud   # 맥은 알림 없음(2단계 범위 밖). also generates the ephemeral Flutter files the archive needs
notary=build/notary
rm -rf "$notary" && mkdir -p "$notary"
# Ship the archive build, not flutter's: flutter's binary keeps plugin source paths (~/.pub-cache) in it.
# Swift packages (Firebase) embed their checkout path too, so derived data stays in this tree, not in ~/Library.
xcodebuild archive -quiet -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -derivedDataPath "$notary/dd" -archivePath "$notary/app.xcarchive" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
app="$notary/woohey-mindmap.app"
ditto "$notary"/app.xcarchive/Products/Applications/*.app "$app"
# Plugin resource bundles hold no code but keep a development signature; drop it, the app seal covers them.
rm -rf "$app"/Contents/Resources/*.bundle/Contents/_CodeSignature
for f in "$app"/Contents/Frameworks/*.framework; do
  codesign --force --timestamp --options runtime -s "$signer" "$f"
done
sh tool/embed_sparkle.sh "$app" "$signer" "$notary"
codesign --force --timestamp --options runtime --entitlements "$notary/dmg.entitlements" -s "$signer" "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$notary/app.zip"
notarize "$notary/app.zip"
xcrun stapler staple "$app"
spctl -a -t exec "$app"   # Gatekeeper must accept it as a notarized Developer ID app
archs=$(lipo -archs "$app/Contents/MacOS/$(defaults read "$PWD/$app/Contents/Info" CFBundleExecutable)")
case "$archs" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "not universal: $archs" >&2; exit 1 ;; esac
stage=$(mktemp -d)
ditto "$app" "$stage/woohey-mindmap.app"
ln -s /Applications "$stage/Applications"   # drag-to-install window
hdiutil create -quiet -volname woohey-mindmap -srcfolder "$stage" -format UDZO -ov "$out/woohey-mindmap-macos.dmg"
rm -rf "$stage"
codesign -s "$signer" --timestamp "$out/woohey-mindmap-macos.dmg"
notarize "$out/woohey-mindmap-macos.dmg"
xcrun stapler staple "$out/woohey-mindmap-macos.dmg"
echo "macos dmg ($archs, notarized)"
# Update feed: signs the final dmg with the key in the login keychain (macOS asks once: Always Allow).
version=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' pubspec.yaml)
feed="$notary/feed"
mkdir "$feed"
cp "$out/woohey-mindmap-macos.dmg" "$feed/"
if [ -n "${WOOHEY_MINDMAP_NOTES:-}" ]; then cp "$WOOHEY_MINDMAP_NOTES" "$feed/woohey-mindmap-macos.md"; fi
"$notary/sparkle/bin/generate_appcast" --account woohey-mindmap --embed-release-notes \
  --link https://woohey-mindmap.woohey-p.com/download \
  --download-url-prefix "https://github.com/WooHey-P/woohey-mindmap/releases/download/v$version/" "$feed"
grep -q 'sparkle:edSignature=' "$feed/appcast.xml" || { echo "appcast is not signed" >&2; exit 1; }
cp "$feed/appcast.xml" "$out/"
ls -l "$out"
