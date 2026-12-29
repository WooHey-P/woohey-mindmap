#!/bin/sh
# Adds the in-app updater (Sparkle) to a built macOS app and signs its parts. Only the dmg gets it:
# the project never links Sparkle, because App Store apps may not carry their own updater (guideline 2.4.5).
#   sh tool/embed_sparkle.sh <app> <signing identity> <work dir>
# Leaves <work dir>/sparkle/bin (generate_appcast) and <work dir>/dmg.entitlements, to sign the app with.
# The update key lives in the login keychain (account woohey-mindmap); only its public half is here.
set -eu
app=$1 signer=$2 work=$3
version=2.11.1
sha=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
feed="${WOOHEY_MINDMAP_FEED:-https://github.com/WooHey-P/woohey-mindmap/releases/latest/download/appcast.xml}"
key="${WOOHEY_MINDMAP_ED_KEY:-iOvcvmfu78uUaqK0ojZlha2kM9Kdv2cwuxj9wDzxHTo=}"

curl -fsSL -o "$work/sparkle.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
echo "$sha  $work/sparkle.tar.xz" | shasum -a 256 -c - >/dev/null || { echo "Sparkle $version checksum mismatch" >&2; exit 1; }
rm -rf "$work/sparkle" && mkdir "$work/sparkle"
tar -xf "$work/sparkle.tar.xz" -C "$work/sparkle"

fw="$app/Contents/Frameworks/Sparkle.framework"
ditto "$work/sparkle/Sparkle.framework" "$fw"
for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
  codesign --force --timestamp --options runtime --preserve-metadata=entitlements -s "$signer" "$fw/Versions/B/$part"
done
codesign --force --timestamp --options runtime -s "$signer" "$fw"

plist="$app/Contents/Info.plist"
plutil -insert SUFeedURL -string "$feed" "$plist"
plutil -insert SUPublicEDKey -string "$key" "$plist"
plutil -insert SUAllowsAutomaticUpdates -bool false "$plist"          # checks may be automatic, installing always asks
plutil -insert SUEnableInstallerLauncherService -bool true "$plist"   # the app is sandboxed
plutil -insert CFBundleAllowMixedLocalizations -bool true "$plist"    # update windows in the user's language

id=$(plutil -extract CFBundleIdentifier raw "$plist")
ent="$work/dmg.entitlements"
cp macos/Runner/Release.entitlements "$ent"
lookup=com.apple.security.temporary-exception.mach-lookup.global-name
/usr/libexec/PlistBuddy -c "Add :$lookup array" -c "Add :$lookup:0 string $id-spks" -c "Add :$lookup:1 string $id-spki" "$ent"
