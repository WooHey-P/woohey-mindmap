# woohey-mindmap

A keyboard-first mind map. Maps are saved as a single `.whmind` file — images and styling
included — and Markdown (`.md`) can be imported and exported.

[한국어](README.ko.md) · **[Download](https://woohey-mindmap.woohey-p.com/download)** · [Website](https://woohey-mindmap.woohey-p.com)

![Map and outline on macOS](site/img/desktop-map-outline.webp)

<p>
  <img src="site/img/desktop-structures.webp" width="520" alt="Styling panel with 11 structures on macOS">
  <img src="site/img/android-tree.webp" width="200" alt="Tree structure and bottom toolbar on Android">
</p>

> The user interface is currently Korean only.

## Features

- **One file per map** — `.whmind` is a zip package holding the tree (JSON) and images.
- **11 structures** — right and left tree, two-sided radial, downward and upward org chart, indented
  tree, timeline, fishbone, tree table, matrix and grid, with line and topic shapes.
- **Styling and images** — topic shape, colors and branch colors, map themes, backgrounds and fonts,
  pasted images (`⇧⌘K` style panel).
- **Relationships, boundaries and summaries** — link distant topics (`⌘L`), group a branch (`⇧⌘B`),
  summarize a run of siblings, floating topics, free layout with tidy. Drag a topic near another to
  attach it, with a preview of where it lands.
- **Schedule** — start and end dates on topics, shown as a Gantt chart or calendar (`⇧⌘G`).
- **Multi-select** — fold, to-do, boundary, styling and schedule apply to every selected topic, undone
  in one step.
- **Markdown import and export** — opening a `.md` file imports it as a new map and leaves the original
  untouched; any map can be exported to `.md` (images go to `assets/`; relationships are not exported,
  floating topics become branches of the root).
- **Keyboard editing** — `Tab` child, `Enter` sibling, `⌘Enter` insert parent, `⌥↑↓` reorder,
  `⌥←→` outdent/indent, `Space`/`F2` edit title, `⌥.` fold, `⇧↑↓` select a range of siblings,
  `⌘C`/`⌘X`/`⌘V` subtrees, `⌘Z`/`⇧⌘Z` undo/redo. `⌘/` shows all shortcuts — search them in Korean or English, find by key, and
  rebind keys (saved on the device). `Ctrl` on Windows/Android.
- **Outline panel** kept in sync with the map both ways, sharing one undo history.
- **Notes** for the body text under a node (`⌥Enter`).
- **Paste** Markdown or XMind-style indented text as subtrees.
- **Cloud (optional)** — sign in with Google or Apple to keep up to 3 maps in the cloud and open and edit the
  same map live from the apps and the web. The Android app can also notify you of deadlines. Without signing
  in, maps are never uploaded.
- **Safe saving** — maps opened from a file auto-save after 3 seconds, external changes are detected
  before writing, unsaved work is backed up, and a copy of the original is kept if a write fails midway.
- **Korean IME aware** — commands never fire while a character is being composed.
- **Touch editing** on phones and tablets — bottom toolbar, long-press menu, full-screen outline on phones.

## Platforms

Get the current release (v0.2.3) from the [download page](https://woohey-mindmap.woohey-p.com/download)
or [GitHub Releases](https://github.com/WooHey-P/woohey-mindmap/releases/latest).

| Platform | Status |
|---|---|
| macOS 12+ | `.dmg`, notarized by Apple. Apple Silicon and Intel. |
| Android 7.0+ | [Google Play](https://play.google.com/store/apps/details?id=com.woohey.mindmap). New versions arrive after review. |
| Web (desktop Chrome / Edge) | No install. Needs the File System Access API; other browsers show a notice. |
| iOS / iPadOS | [App Store](https://apps.apple.com/app/id6847382387). New versions arrive after review. |
| Windows | Planned — use the web version for now |

## Build

Requires Flutter **3.50.1** (pinned with [fvm](https://fvm.app) in `app/.fvmrc`).

```sh
cd app
fvm flutter pub get
fvm flutter run -d macos            # or ios / android / web-server
fvm flutter build web --no-web-resources-cdn
```

## Test

```sh
cd app && fvm flutter test                        # app (widget) tests
cd app/packages/mindmap_core && fvm dart test     # parser, tree operations, safety check, document session
```

The parser is a Dart port of micromark/mdast. Its expected outputs in
`app/packages/mindmap_core/test/golden/` were generated from the original JavaScript libraries
and are kept fixed; `test/fixtures/` holds the sample documents the tests read.

## Project layout

```
app/                          Flutter app (web, macOS, Windows, iOS, Android)
  lib/                        UI, input, file access per platform
  packages/mindmap_core/      Pure Dart core: Markdown parser with source offsets,
                              tree operations, edit safety check, document session
test/fixtures/                Sample Markdown documents used by the tests
```

## Known limitations

- Only UTF-8 files open. Files using lone CR line endings are refused, and files mixing LF and
  CRLF are converted to one style after you confirm.
- Keys pressed within the first frame (about 16 ms) after a dialog opens can still reach the
  title being edited behind it.
- Only one window/tab of the app can be active at a time.

## License

[MIT](LICENSE). Ported code, test data and fonts keep their own licenses — see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
