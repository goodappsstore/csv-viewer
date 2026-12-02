# CSV Viewer

A fast, native macOS app for looking at CSV and other delimited files. Open a file, search and filter across every column, sort by clicking a header, inspect a row, and copy or export what you see.

CSV Viewer is read-only by design: it never modifies your source files.

## Screenshots

![CSV Viewer showing a CSV file with the row inspector open](screenshots/full-view.png)

![Filters panel with per-column filters and a regex transform](screenshots/filters-panel.png)

## Features

- Fast, smooth scrolling even with very large files
- Opens CSV, TSV, PSV, and other delimited text files
- Detects the delimiter automatically, with a manual override
- Detects text encoding automatically (UTF-8, UTF-16, Windows-1252, ISO Latin-1, and Mac Roman)
- Handles quoted fields, escaped quotes, embedded newlines, Windows line endings, BOMs, and uneven rows
- Multi-file tabs with drag-and-drop and recent files
- New tabs from clipboard text (`⇧⌘V`), with tab detection for pasted spreadsheets
- Restores your last open tabs, active tab, and per-file view settings on launch
- Search the whole table, with highlighted matches and `⌘G` / `⇧⌘G` to jump between them
- Go to row (`⌘L`) by row number in the current view
- Filters panel with per-column operators that adapt to each column's type, including value checklists with counts and one-click "Filter by This Value" from a cell's context menu
- Per-column regex display transforms with a live preview: rewrite the text shown in the table, search, filters, sorting, the inspector, copying, and export — while the original data stays untouched
- Automatic column type detection (text, number, date, boolean) with manual override
- Type-aware sorting, so numbers, dates, and booleans sort by value rather than text
- Files appear as they load: rows are visible, searchable, filterable, sortable, and exportable while the rest of a large file is still being read
- Reorder columns by dragging headers; order is kept per tab
- Fit one column or all visible columns to their content
- Show or hide columns per tab; hidden columns still take part in search and filters
- Freeze leading columns in place while scrolling wide files
- Row inspector with per-field copy buttons
- Copy selected rows (`⌘C`) or rows with headers (`⇧⌘C`), limited to visible columns
- Copy a column with or without its header, or copy a rectangular cell range as tab-separated text
- Export the current filtered, sorted, and visible view as CSV
- Optional header row, row numbers, alternating row colors, and row density
- Configurable via Settings (`⌘,`)
- System, light, and dark appearance (View › Appearance, or `⌘⌥D` to toggle)

## Requirements

- macOS 14 or later
- Swift 6 toolchain (Xcode or the Command Line Tools)
- No third-party dependencies

## Build and run

```sh
./scripts/build-app.sh
open "build/CSV Viewer.app"
```

`build-app.sh` builds a release binary by default and assembles an ad-hoc signed app bundle at `build/CSV Viewer.app`. For a debug build:

```sh
./scripts/build-app.sh debug
```

If you have a Developer ID certificate and want a stable code signature:

```sh
CSVVIEWER_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

The app icon can be regenerated with:

```sh
swift scripts/make-icon.swift
```

## Usage

1. Open a file with `⌘O`, drag it onto the window, or paste clipboard text with `⇧⌘V`.
2. Click a column header to sort, and click again to reverse the order.
3. Press `⌘F` to search and `⌘⌥L` to open the Filters panel.
4. Press `⇧⌘E` to export the current view as CSV.

Press `⌘?` inside the app for a full list of keyboard shortcuts.

## Project structure

- `Sources/CSVViewer/` — application source
- `Resources/` — app metadata and icon
- `screenshots/` — README screenshots
- `scripts/` — build and icon-generation scripts
- `PROJECT.md` — architecture and developer notes

## Contributing

Contributions are welcome. Feel free to open an issue to report a bug or suggest a feature, or send a pull request.

## AI Assistance Disclosure

This is fully AI-generated, but not vibe-coded. If any issues are there, log them in repo issues and we will fix them asap.

## License

Released under the [MIT License](LICENSE).

Copyright © 2026 GoodAppsStore.
