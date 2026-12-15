#!/bin/sh
# Regenerates the macOS, Android and web app icons from assets/icon/*.svg.
# Needs rsvg-convert (brew install librsvg). Run from app/: sh tool/make_icons.sh
# shortcut: Windows icons are not generated yet; add them when that build ships.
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
# iOS: full-bleed (the system rounds the corners) and no alpha channel, which App Store Connect rejects.
ios=ios/Runner/Assets.xcassets/AppIcon.appiconset
tmp=$(mktemp -d)
for f in 20@1:20 20@2:40 20@3:60 29@1:29 29@2:58 29@3:87 40@1:40 40@2:80 40@3:120 60@2:120 60@3:180 \
         76@1:76 76@2:152 83.5@2:167 1024@1:1024; do
  n=${f%%:*}; px=${f#*:}
  png "$full" "$px" "$tmp/a.png"
  sips -s format jpeg -s formatOptions 100 "$tmp/a.png" --out "$tmp/a.jpg" >/dev/null
  sips -s format png "$tmp/a.jpg" --out "$ios/Icon-App-${n%@*}x${n%@*}@${n#*@}x.png" >/dev/null
done
rm -rf "$tmp"
echo "icons written"
