# Windows: library, reader, Claude panel

Spec: `harness/features/library.md`, `reader.md`, `claude-panel.md`. Most of their AC are about what the user sees and clicks.

## Sub-features

- `library` the library window lists items and collections.
- `reader` opening a PDF makes a reader tab.
- `claude` the Claude panel in a reader tab.

## How to get to it (user POV)

- The library window opens at launch. Double-clicking an item with a PDF opens it in a reader tab. The Claude panel opens from the reader.

## Driving it with orca computer

Preconditions: `scripts/doctor.sh` passes, and `"${ORCA_CLI_COMMAND:-orca}" computer get-app-state --app com.inextro.paperlibrary.test --no-screenshot --json` returns a tree (not `permission_denied`).

- Accessibility for Orca Computer Use was granted by 2026-12-17. Hidden-app element clicks work; keys, menus and
  coordinate clicks need the window in front, so ask the owner first, then `osascript -e 'tell application id
  "com.inextro.paperlibrary.test" to activate'` and pass `--restore-window` on each action.
- Opening a PDF tab (2026-12-17 run): put PDFs under the test workspace, select **Not in Library**, click a row, `⌘A`,
  click **Add to Library**, select **All Items**, then double-click a library row (`click --x --y --click-count 2`).
  The library row opens the PDF inside the app as a reader tab.
- Settings: `⌘,`. Its toolbar tabs are not in the tree; click them by coordinates from a screenshot. Read stored
  shortcuts with `defaults export com.inextro.paperlibrary.test -` (key `shortcuts`).

## Gotchas

- Never double-click a row in **Not in Library**: it opens the file with the system default PDF app, which is the
  real Quillo (it then hands the file to Preview). That drives the real app.
- `open -a "build/Quillo Test.app" file.pdf` does not open a tab either; the PDF ends up in Preview.
- `⌘O` opens the Open panel in a separate system process that `orca computer` cannot see or drive.
- Floating panels (the Colors panel) are not in `list-windows`. Check the app's on-screen windows with
  `CGWindowListCopyWindowInfo` filtered by the test app's pid, then drive the panel with `--window-id`.
- `type-text` sends characters without a key position (keyCode 0). Use `press-key` to test key recorders.

- The app is hidden, so only element actions work (`click --element-index`, `set-value`, `type-text --element-index`). Coordinate clicks, keys and screenshots are refused. If a journey needs them, ask the owner before showing the window.
- For panel rendering without the app, `pmcheck --claude-preview <folder>` draws the Claude panel to PNG.
