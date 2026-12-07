# woohey-mindmap

A keyboard-first mind map that edits your Markdown file **in place**.
Headings and list items become nodes; every edit writes back to the same `.md` file, and map edits
leave everything outside the edited span byte-for-byte unchanged (BOM, CRLF line endings, tabs,
reference links, code blocks).

[한국어](README.ko.md)

![Map and outline on desktop](docs/screenshots/desktop-map-outline.png)

<p>
  <img src="docs/screenshots/ios-toolbar.png" width="260" alt="iPhone toolbar">
  <img src="docs/screenshots/android-range.png" width="260" alt="Android range selection">
</p>

> The user interface is currently Korean only.

## Features

- **Markdown is the source of truth.** The map is a view of your `.md` file. A safety check
  re-parses every map edit and refuses it if anything outside the edited range would change.
  Typing directly in the outline is plain text editing and skips this check.
- **Keyboard editing** — `Tab` child, `Enter` sibling, `⌘Enter` insert parent, `⌥↑↓` reorder,
  `⌥←→` outdent/indent, `Space`/`F2` edit title, `⌥.` fold, `⇧↑↓` select a range of siblings,
  `⌘C`/`⌘X`/`⌘V` subtrees, `⌘Z`/`⇧⌘Z` undo/redo. `⌘/` shows all shortcuts (`Ctrl` on Windows/Android).
- **Outline panel** with the raw Markdown, kept in sync both ways and sharing one undo history.
- **Notes** for the body text under a node (`⌥Enter`).
- **Paste** Markdown or XMind-style indented text as subtrees.
- **Safe saving** — detects external changes before writing, keeps a backup of unsaved work, and
  keeps a copy of the original if a write fails midway.
- **Korean IME aware** — commands never fire while a character is being composed.
- **Touch editing** on phones and tablets — bottom toolbar, long-press menu, full-screen outline on phones.

## Platforms

| Platform | Status |
|---|---|
| Web (desktop Chrome / Edge) | Tested. Needs the File System Access API; other browsers show a notice. |
| macOS | Tested |
| iOS / iPadOS | Tested on the simulator |
| Android | Tested on the emulator |
| Windows | Builds are not verified yet |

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
