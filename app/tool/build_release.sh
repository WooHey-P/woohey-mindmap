#!/bin/sh
# Builds the release files attached to a GitHub release, with fixed names:
#   build/release/woohey-mindmap-macos.zip     (universal: Apple Silicon + Intel, Developer ID, notarized)
#   build/release/woohey-mindmap-android.apk   (signed with the upload key, see android/app/build.gradle.kts)
# Run from app/ on macOS: WOOHEY_MINDMAP_TEAM=<Apple team ID> sh tool/build_release.sh
# Notarization goes through Xcode: sign in to the team's Apple account in Xcode > Settings > Accounts.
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
flutter build apk --release
cp build/app/outputs/flutter-apk/app-release.apk "$out/woohey-mindmap-android.apk"

store=$(sed -n 's/^storeFile=//p' "$props")
alias=$(sed -n 's/^keyAlias=//p' "$props")
want=$(keytool -list -v -keystore "$store" -alias "$alias" -storepass:env WOOHEY_MINDMAP_KEY_PASSWORD \
  | sed -n 's/.*SHA256: *//p' | tr -d ':' | tr 'A-F' 'a-f')
apksigner=$(ls "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/apksigner | tail -1)
got=$("$apksigner" verify --print-certs "$out/woohey-mindmap-android.apk" | sed -n 's/.*certificate SHA-256 digest: //p' | head -1)
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "APK is not signed with the upload key ($got)" >&2; exit 1; }
echo "apk signed with upload key $got"

# --- macOS: archive, export with Developer ID (Xcode uploads it for notarization), notarized copy ---
team="${WOOHEY_MINDMAP_TEAM:?set WOOHEY_MINDMAP_TEAM to the Apple team ID}"
flutter build macos --release   # also generates the ephemeral Flutter files the archive needs
notary=build/notary
rm -rf "$notary" && mkdir -p "$notary"
xcodebuild archive -quiet -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -archivePath "$notary/app.xcarchive" -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
  '<plist version="1.0"><dict>' \
  '<key>method</key><string>developer-id</string>' \
  '<key>destination</key><string>upload</string>' \
  '<key>signingStyle</key><string>automatic</string>' \
  "<key>teamID</key><string>$team</string>" \
  '</dict></plist>' > "$notary/ExportOptions.plist"
xcodebuild -exportArchive -archivePath "$notary/app.xcarchive" -exportOptionsPlist "$notary/ExportOptions.plist" \
  -exportPath "$notary/upload" -allowProvisioningUpdates
tries=0
until xcodebuild -exportNotarizedApp -archivePath "$notary/app.xcarchive" -exportPath "$notary/notarized" >/dev/null 2>&1; do
  tries=$((tries + 1)); [ "$tries" -lt 60 ] || { echo "notarization did not finish in 30 minutes" >&2; exit 1; }
  rm -rf "$notary/notarized"; sleep 30
done
app=$(ls -d "$notary"/notarized/*.app | head -1)
spctl -a -t exec "$app"   # Gatekeeper must accept it as a notarized Developer ID app
archs=$(lipo -archs "$app/Contents/MacOS/$(defaults read "$PWD/$app/Contents/Info" CFBundleExecutable)")
case "$archs" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "not universal: $archs" >&2; exit 1 ;; esac
stage=$(mktemp -d)
ditto "$app" "$stage/woohey-mindmap.app"
ditto -c -k --keepParent "$stage/woohey-mindmap.app" "$out/woohey-mindmap-macos.zip"
rm -rf "$stage"
echo "macos zip ($archs, notarized)"
ls -l "$out"
