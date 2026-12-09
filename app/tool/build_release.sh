#!/bin/sh
# Builds the release files attached to a GitHub release, with fixed names:
#   build/release/woohey-mindmap-macos.zip     (universal: Apple Silicon + Intel, not notarized)
#   build/release/woohey-mindmap-android.apk   (signed with the upload key, see android/app/build.gradle.kts)
# Run from app/ on macOS: sh tool/build_release.sh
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

# --- macOS ---
flutter build macos --release
app=$(ls -d build/macos/Build/Products/Release/*.app | head -1)
archs=$(lipo -archs "$app/Contents/MacOS/$(defaults read "$PWD/$app/Contents/Info" CFBundleExecutable)")
case "$archs" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "not universal: $archs" >&2; exit 1 ;; esac
stage=$(mktemp -d)
ditto "$app" "$stage/woohey-mindmap.app"
ditto -c -k --keepParent "$stage/woohey-mindmap.app" "$out/woohey-mindmap-macos.zip"
rm -rf "$stage"
echo "macos zip ($archs)"
ls -l "$out"
