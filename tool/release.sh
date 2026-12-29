#!/bin/sh
# Ships the version in app/pubspec.yaml in one go: GitHub release (dmg and its update feed), then the website.
# The APK is still built and scanned but not attached: Android ships through Google Play.
#   sh tool/release.sh <release-notes.md>
# Builds in a fresh worktree under /tmp, because Flutter embeds the build path in the binaries
# and the repo path holds the user name. Before running: version bumped everywhere, committed, pushed.
# Settings come from the environment or ~/.config/woohey-mindmap/release.env (kept out of the repo):
#   WOOHEY_MINDMAP_TEAM=<Apple team ID>
#   CLOUDFLARE_ACCOUNT_ID=<Cloudflare account ID>
#   WOOHEY_MINDMAP_NOTARY_KEY=<AuthKey.p8 path>, _KEY_ID, _ISSUER   (optional, see app/tool/build_release.sh)
# A draft release with the same tag is reused: its files are replaced and it is published.
set -eu
notes="$(cd "$(dirname "${1:?usage: sh tool/release.sh <release-notes.md>}")" && pwd)/$(basename "$1")"
[ -f "$notes" ] || { echo "no release notes at $notes" >&2; exit 1; }
repo=$(cd "$(dirname "$0")/.." && pwd)
env_file="${WOOHEY_MINDMAP_RELEASE_ENV:-$HOME/.config/woohey-mindmap/release.env}"
if [ -f "$env_file" ]; then
  set -a   # export everything it sets, the build scripts read it
  # shellcheck disable=SC1090
  . "$env_file"
  set +a
fi
: "${WOOHEY_MINDMAP_TEAM:?set WOOHEY_MINDMAP_TEAM (or put it in $env_file)}"
: "${CLOUDFLARE_ACCOUNT_ID:?set CLOUDFLARE_ACCOUNT_ID (or put it in $env_file)}"
export WOOHEY_MINDMAP_TEAM CLOUDFLARE_ACCOUNT_ID
unset WOOHEY_MINDMAP_FEED WOOHEY_MINDMAP_ED_KEY   # test overrides of app/tool/embed_sparkle.sh

version=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' "$repo/app/pubspec.yaml")
tag="v$version"
fail() { echo "release $tag: $*" >&2; exit 1; }

# --- what goes out is exactly origin/main ---
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "working tree is not clean"
git -C "$repo" fetch --quiet --tags origin
head=$(git -C "$repo" rev-parse HEAD)
[ "$head" = "$(git -C "$repo" rev-parse origin/main)" ] || fail "HEAD is not origin/main (push first)"
for f in README.md README.ko.md site/download.html; do
  grep -q "$tag" "$repo/$f" || fail "$f does not mention $tag"
done
state=$(gh release view "$tag" --repo WooHey-P/woohey-mindmap --json isDraft -q .isDraft 2>/dev/null || echo none)
[ "$state" != false ] || fail "already published"
prev=$(git -C "$repo" describe --tags --abbrev=0 --exclude "$tag" "$head" 2>/dev/null || true)
# installed apps compare build numbers, not versions
build=$(sed -n 's/^version: *[0-9.]*+//p' "$repo/app/pubspec.yaml")
last=$(git -C "$repo" show "${prev:-HEAD}:app/pubspec.yaml" | sed -n 's/^version: *[0-9.]*+//p')
[ -z "$prev" ] || [ "$build" -gt "$last" ] || fail "build number $build is not above $last ($prev)"
gitleaks dir --no-banner "$notes" || fail "gitleaks found something in the release notes"
gitleaks git --no-banner ${prev:+--log-opts="$prev..$head"} "$repo" || fail "gitleaks found something"

# --- build in /tmp ---
wt=/tmp/woohey-mindmap-release
git -C "$repo" worktree remove --force "$wt" 2>/dev/null || rm -rf "$wt"
git -C "$repo" worktree add --detach "$wt" "$head"
trap 'git -C "$repo" worktree remove --force "$wt"' EXIT
(cd "$wt/server" && npm ci --silent)   # the server is deployed with the wrangler version it pins
(cd "$wt/app" && WOOHEY_MINDMAP_NOTES="$notes" sh tool/build_release.sh)
(cd "$wt" && sh site/build.sh)

# --- no local paths in anything we ship ---
scan=$(mktemp -d)
unzip -q "$wt/app/build/release/woohey-mindmap-android.apk" -d "$scan/apk"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$scan/dmg" "$wt/app/build/release/woohey-mindmap-macos.dmg"
leaks=$(grep -rl '/Users/' "$scan/apk" "$scan/dmg/woohey-mindmap.app" "$wt/build/site" "$notes" "$wt/app/build/release/appcast.xml" || true)
hdiutil detach -quiet "$scan/dmg"
rm -rf "$scan"
[ -z "$leaks" ] || fail "local paths in: $leaks"

# --- GitHub release, then the site that links to releases/latest ---
files="$wt/app/build/release/woohey-mindmap-macos.dmg $wt/app/build/release/appcast.xml"   # installed apps read the latest appcast.xml
if [ "$state" = true ]; then
  # shellcheck disable=SC2086
  gh release upload "$tag" --repo WooHey-P/woohey-mindmap --clobber $files
  gh release edit "$tag" --repo WooHey-P/woohey-mindmap --target "$head" --notes-file "$notes" --draft=false --latest
else
  # shellcheck disable=SC2086
  gh release create "$tag" --repo WooHey-P/woohey-mindmap --target "$head" --title "$tag" --notes-file "$notes" --latest $files
fi
(cd "$wt" && WRANGLER_HIDE_BANNER=true server/node_modules/.bin/wrangler deploy --config wrangler.jsonc)

# --- what users get ---
for f in woohey-mindmap-macos.dmg appcast.xml; do
  url="https://github.com/WooHey-P/woohey-mindmap/releases/latest/download/$f"
  to=$(curl -s -o /dev/null -w '%{redirect_url}' "$url")
  case "$to" in *"/download/$tag/$f") ;; *) fail "$f: latest points to $to" ;; esac
  [ "$(curl -sIL -o /dev/null -w '%{http_code}' "$url")" = 200 ] || fail "$f does not download"
done
# A fresh deploy takes a few seconds to reach the edge: retry for about 30 s.
tries=0
until curl -sf https://woohey-mindmap.woohey-p.com/download | grep -q "$tag"; do
  tries=$((tries + 1))
  [ "$tries" -lt 10 ] || fail "site does not show $tag"
  sleep 3
done
echo "released $tag"
