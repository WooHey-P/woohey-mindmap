#!/bin/sh
# Assembles the deployable site in build/site: the static page from site/ plus the web app at /app/.
# Run from the repo root: sh site/build.sh   (then: wrangler deploy)
set -eu
cd "$(dirname "$0")/.."
flutter() { if command -v fvm >/dev/null 2>&1; then fvm flutter "$@"; else command flutter "$@"; fi; }

(cd app && flutter build web --release --no-web-resources-cdn --base-href /app/)

out=build/site
rm -rf "$out" && mkdir -p "$out"
cp -R site/index.html site/download.html site/privacy.html site/style.css site/main.js site/home.css site/home.js site/favicon.svg site/img "$out/"
cp -R app/build/web "$out/app"

# Workers static assets: at most 25 MiB per file.
big=$(find "$out" -type f -size +25M)
[ -z "$big" ] || { echo "files over 25 MiB: $big" >&2; exit 1; }
echo "site: $(find "$out" -type f | wc -l | tr -d ' ') files, $(du -sh "$out" | cut -f1)"
