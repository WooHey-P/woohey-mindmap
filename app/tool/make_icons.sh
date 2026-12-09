#!/bin/sh
# Regenerates the macOS, Android and web app icons from assets/icon/*.svg.
# Needs rsvg-convert (brew install librsvg). Run from app/: sh tool/make_icons.sh
# shortcut: iOS and Windows icons are not generated yet; add them when those builds ship.
set -eu
cd "$(dirname "$0")/.."
src=assets/icon/icon.svg
full=assets/icon/icon-full.svg
png() { rsvg-convert -w "$2" -h "$2" "$1" -o "$3"; }

for s in 16 32 64 128 256 512 1024; do
  png "$src" "$s" "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$s.png"
done

for d in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  png "$src" "${d#*:}" "android/app/src/main/res/mipmap-${d%%:*}/ic_launcher.png"
done

png "$src" 32 web/favicon.png
png "$src" 192 web/icons/Icon-192.png
png "$src" 512 web/icons/Icon-512.png
png "$full" 192 web/icons/Icon-maskable-192.png
png "$full" 512 web/icons/Icon-maskable-512.png
echo "icons written"
