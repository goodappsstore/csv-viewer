# PROJECT.md — CSV Viewer

## 1. What this project is

CSV Viewer is a native, read-only macOS application for quickly exploring delimited
text files (CSV, TSV, PSV, and other plain-text tables). It is written in Swift 6
with SwiftUI for chrome and layout, and AppKit (`NSTableView`) for the data grid so
that only visible rows are materialised. Opening a file decodes it (UTF-8, UTF-16,
Windows-1252, ISO Latin-1, Mac Roman), auto-detects the delimiter, parses quoted
fields, embedded newlines, and CRLF line endings, detects per-column types, and renders a
virtualised, sortable, filterable table. Large files are scanned from mapped source
bytes in batches so rows appear while the rest of the file is still being read, and
the loaded rows stay searchable, filterable, sortable, and exportable during the scan.
Users can hold many files open as tabs, search across every column, apply typed per-column filters, rewrite column
values for display with per-column regex transforms, inspect a row, copy cells/rows, and
export the current filtered+sorted view as CSV from a `NSSavePanel`. The source file is
never written to. The app ships as a hand-assembled `.app` bundle (no Xcode project, no
third-party dependencies) built by `scripts/build-app.sh` on macOS 14+.

## 2. Feature list

**Files and tabs**

- Open one or more files via `⌘O`, drag-and-drop anywhere in the window, File › Open Recent, Finder "Open With", or CLI arguments.
- New tabs from clipboard text (`⇧⌘V`): plain text is parsed with the normal detector, and spreadsheet pastes advertise a tab-separated type that hints the tab delimiter. Clipboard tabs are never persisted.
- Extension-aware delimiter hinting (`.tsv`/`.tab` → tab, `.psv`/`.pipe` → pipe) feeding the detector.
- De-duplicated opening: re-opening a path activates the existing tab instead of creating a second one.
- Multi-file tabs with a horizontally scrolling tab strip, per-tab close button, `⌃⇥` / `⌃⇧⇥` cycling, and `⌘W` closing the tab (or the window when no tabs remain).
- Recent files list (max 10, persisted, pruned when the file disappears) shown in the welcome screen and File menu.
- Session restore: the last open file tabs and active tab are reopened on launch; tabs whose files disappeared are pruned like recent files. Sample and clipboard tabs are not restored.
- Per-file view state persisted as JSON and keyed by path + size + modification date: delimiter, header mode, column order/visibility/widths, frozen columns, filters, transforms, sort, and type overrides.
- Reload from disk (`⌘R`), Reveal in Finder (`⇧⌘R`), Copy File Path.
- Built-in sample dataset ("World Cities.csv") available on first launch and via `--sample`.
- Per-tab failure state with message, recovery suggestion, Try Again, and Close Tab.

**Parsing and decoding**

- Automatic decoding: UTF-8 (with BOM handling), UTF-16 LE/BE (BOM), Windows-1252, ISO Latin-1, Mac Roman fallbacks.
- Binary-content heuristics (control-character sampling) to reject non-text files with a clear error.
- Quoted fields, doubled quotes, embedded delimiters and newlines, CRLF/LF/CR line endings, BOM stripping.
- Automatic delimiter detection (comma, tab, semicolon, pipe) scored by per-record consistency plus column count, with manual override per tab.
- Ragged rows padded to a rectangular shape and reported as a warning.
- Header row on/off per tab (default from Settings); blank headers replaced with `Column N`.
- Incremental byte-level loading: file bytes are memory-mapped, the encoding is detected from a bounded prefix, and UTF-8 is scanned directly without building a full `String` first. UTF-16 and legacy encodings are transcoded in chunks. Parsed row batches publish to the grid immediately, so the first header/data rows appear before the whole file has been scanned.
- Source bytes are retained for file tabs so delimiter/header changes re-parse without touching disk; text is retained for sample and clipboard tabs.
- Rows already loaded remain searchable, filterable, sortable, transformable, exportable, and inspectable while the background scan continues. Each new batch is projected through the active search/filter/sort/transform state.
- Visible activity indicator: an animated line and centered status pill show opening, re-parsing, sorting, filtering, and transform work.

**Table**

- Virtualised `NSTableView` grid with sticky column headers, row numbers, horizontal and vertical scrolling.
- Type-aware cell alignment (numbers right-aligned and monospaced-digit).
- Click a header to sort; click again to reverse. Numeric/date/boolean columns sort by parsed value, not text; empty cells sort last; source order is the stable tie-breaker. Sort values are resolved once per row (and text uses a folded natural-sort key) rather than parsing cells inside every comparison.
- Automatic column-width suggestion from sampled content, user resizing preserved per tab and persisted per file across launches.
- Fit a single column or every visible column to its sampled content from the header/row context menu or Format › Fit Columns to Content.
- Drag column headers to reorder columns; the display order is kept per tab and applied to copy/export order as well.
- Per-tab column visibility: hide/show from a header or row context menu, or the checklist in Format › Columns; at least one column stays visible, and hidden columns still participate in search, filters, sorting, and type detection while copy/export omit them.
- Freeze the first *k* visible columns in a separate pinned `NSTableView` overlay; row numbers move into the pinned strip, vertical scrolling stays aligned, and unfreeze is available from the context menu or Format › Frozen Columns.
- Optional alternating row colours and row numbering; three row densities (Compact/Standard/Comfortable).
- Go to row (`⌘L`) selects and reveals a 1-based row number in the current filtered/sorted view, matching the row-number column; the row indicator in the status bar also opens the sheet.
- Highlighted search matches inside cells, with flattened multi-line/`<TAB>` cell rendering.
- Context menu: Copy Row(s), Copy Row(s) with Headers, Copy Cell, Filter by This Value, Copy Column (with or without header), and Copy Range for a shift-click rectangular selection.
- Empty-state overlay distinguishing "no rows match your filters" from "no data rows".

**Search, filters, types**

- Full-table search across every column (`⌘F`), case- and diacritic-insensitive, debounced ~180 ms.
- Find next/previous matching row (`⌘G` / `⇧⌘G`) with wrap-around, selection follow, and scroll-into-view.
- Filters panel (`⌘⌥L`) with one row per column: operator picker + value field(s), a per-column regex transform editor (live preview, enable toggle, inline invalid-pattern error), `Clear All` (`⇧⌘L`).
- Per-column regex display transforms: one global find-and-replace per column (ICU `$0`/`$1` replacement template, optional enable flag). Transformed text feeds the grid, search, filters, sorting, distinct-value checklists, the inspector, copying, and export; `ParsedCSV.rows` is never mutated. Invalid patterns fall back to raw text and show an inline error. Active transforms are badged in the Filters panel and noted in grid header tooltips.
- Operators adapted to column type: text (`contains`, `does not contain`, `is`, `is not`, `begins with`, `ends with`), number (comparisons + `between`), date (`on`, `before`, `after`, `between`), boolean (`is`/`is not`), plus `is one of` (a distinct-value checklist) and `is empty` / `is not empty` everywhere.
- Per-column distinct values with counts, expandable from the Filters panel over the current view (ignoring that column's own filter so multiple values can be checked); high-cardinality columns are evenly sampled and capped at 200 displayed values.
- Right-click a cell → Filter by This Value filters its column to the clicked value in one step.
- Automatic column-type detection (text/number/date/boolean) from a bounded sample, with per-column manual override and "Reset to Detected".
- Range filters tolerate reversed bounds; currency symbols, thousands separators, non-breaking spaces and parenthesised negatives parse as numbers.
- Filters stay valid across type overrides (operators migrate to sensible equivalents).
- Status bar and filters footer report filtered/total row counts and active filter count; tapping the chip clears filters. While the table is busy, the status bar and a centered pill describe the current opening/sorting/filtering work.

**Inspector, copying, export**

- Right-hand inspector (`⌘⌥I`) showing a single selected row's fields (with per-field copy), a multi-selection summary, or a file summary (format, encoding, row/column counts, size, parse duration, warnings, path).
- Copy selected rows (`⌘C`), rows with headers (`⇧⌘C`), single row from the inspector, or a single cell — always emitted as comma-separated text with RFC-style quoting. Copy and export honour column visibility and use transformed display text; hidden columns are omitted.
- Copy a whole column (values only, or header + values) as newline-separated text; shift-click cells to extend a rectangular range and copy it as tab-separated text for pasting into a spreadsheet.
- Export the current view (`⇧⌘E`) — filtered and sorted order, visible columns only, optional header line, UTF-8, trailing newline.

**Appearance and preferences**

- System / Light / Dark appearance via View › Appearance, `⌘⌥D` light/dark toggle, and Settings.
- Settings window (`⌘,`): appearance, row height, row numbers, alternating rows, match highlighting, default header behaviour for newly opened files.
- Side panel choice (none / inspector / filters) persisted, with migration from the older `window.showInspector` boolean.
- In-app help sheet (`⌘?`) documenting every shortcut.

## 3. File hierarchy

```
csv-viewer/
├── .github/workflows/release.yml  Tag-triggered release: builds the arm64 app bundle and publishes it.
├── Package.swift              SwiftPM manifest: one executable target, macOS 14 minimum, no dependencies.
├── README.md                  User-facing overview, features, build instructions, and layout summary.
├── PROJECT.md                 This document: architecture, data schema, and developer/LLM guidance.
├── .gitignore                 Excludes .build/, build/, .swiftpm/, .DS_Store.
├── Resources/
│   ├── Info.plist             Bundle metadata, ad-hoc bundle id, and the three viewer document types (csv / tsv,tab / psv,txt).
│   └── AppIcon.icns           Generated app icon (media; produced by scripts/make-icon.swift).
├── scripts/
│   ├── build-app.sh           Builds via SwiftPM, assembles "build/CSV Viewer.app", copies plist/icon, ad-hoc or Developer-ID signs.
│   └── make-icon.swift        Standalone AppKit script that renders the iconset PNGs and runs iconutil to regenerate AppIcon.icns.
└── Sources/CSVViewer/
    ├── CSVViewerApp.swift     @main App scene, all menu commands/shortcuts, AppDelegate (⌘W interception, --sample and file CLI args, open-URLs, close-menu rewiring).
    ├── AppModel.swift         Shared @MainActor app state: tabs, active tab, recents, session restore/save, side panel, alerts, open/export panels, tab cycling.
    ├── FileTab.swift          Per-file @MainActor state machine: incremental clipboard/sample/file loading, reparse, type overrides, filters, regex transforms, search, sort, view-row projection, go-to-row selection, copy/export, persisted view state, Clipboard helper.
    ├── CSVParser.swift        Dependency-free decoder (BOM + fallback encodings, binary heuristics), delimiter detector, incremental byte/chunk-level record parser (row batches + final summary), type detection, header normalisation.
    ├── CSVModel.swift         Core value types: CSVDelimiter, DelimiterMode, CSVParseOptions, ParsedCSV, CSVParseError, and Formatting (count/byte formatters).
    ├── ColumnType.swift       ColumnType, FilterOperator (availability, migration, placeholders), ColumnFilter → CompiledFilter compilation + matching, ColumnValue numeric/date/boolean parsing with cached formatters.
    ├── ColumnTransform.swift  Per-column display rewrite: ColumnTransform (pattern/replacement/enable) and CompiledTransform (compiled regex + ICU template) with identity fallbacks for empty or invalid patterns.
    ├── ColumnDistinctValues.swift Sendable distinct-value scan (trimmed values with counts, frequency-sorted) with even row sampling and a 200-value display cap for the filter panel's value checklist.
    ├── CSVExport.swift        CSVExportData plus CSVExporter line/escaping/text generation and column/tab-separated copy helpers.
    ├── ContentView.swift      Root workspace: tab strip, document bar (search + Format menu + toolbar buttons), status bar with row jump, animated table activity line/pill, loading/failure/empty states, go-to-row sheet, drop overlay, WindowReader, side-panel host.
    ├── DataGridView.swift     NSViewRepresentable wrapping NSTableView: column rebuild/sync diffing, display-order reordering, hidden-column filtering, pinned leading-grid overlay for frozen columns, sort descriptors, selection bridging and cell-range selection, cell reuse/highlighting, transformed cell rendering, context menu (copy + Filter by This Value), copy callbacks, column-width capture and fit-to-content.
    ├── InspectorView.swift    Right sidebar: row detail with per-field copy (transformed values), multi-selection summary, and file summary with warnings.
    ├── FiltersPanelView.swift Right sidebar: per-column filter rows, type-override badge menu, regex-transform editor (live preview + invalid-pattern error), active-filter summary, footer row counts.
    ├── WelcomeView.swift      First-launch/empty state: gradient hero, drop zone, Choose Files, sample-data button, recent files list, feature strip.
    ├── SettingsView.swift     Preferences form bound to @AppStorage keys plus the appearance controller.
    ├── Preferences.swift      Central PreferenceKey strings and registerDefaults() for every UserDefaults-backed setting.
    ├── SessionState.swift     SessionFileIdentity (path + size + mtime), persisted per-file view state, and JSON storage/pruning.
    ├── Appearance.swift       AppAppearance enum, global NSApp/window appearance application, light-dark toggle logic.
    ├── HelpView.swift         In-app shortcut guide sheet with sectioned key/value rows.
    ├── Theme.swift            Semantic colours from NSColor, radii, per-extension file colours, and small shared views (FileTypeIcon, IconButton, KeyHint, SectionLabel, Hairline, StatusChip, Hover/DropTarget state).
    └── SampleData.swift       Built-in "World Cities.csv" string (44 lines: 1 header + 43 data rows) for the sample tab and first-run demo.
```

Generated or non-material paths intentionally omitted: `.build/`, `build/`, `.swiftpm/`, `.DS_Store`,
and `Resources/AppIcon.icns` (binary media, regenerable).

## 4. Data schema

### 4.1 In-memory model (no database; only preferences and session/view state are persisted)

```swift
ParsedCSV                     // immutable snapshot of one parse
  headers: [String]           // normalised; blank → "Column N"
  rows: [[String]]            // padded to headers.count, header row removed
  detectedTypes: [ColumnType] // one per column (.text default)
  delimiter: CSVDelimiter     // detected or overridden
  encoding: String            // human label, e.g. "UTF-8", "Windows-1252"
  usesHeaderRow: Bool         // whether row 0 was consumed as headers
  raggedRowCount: Int         // rows whose width differed from the max
  warnings: [String]          // user-facing notes (ragged rows, …)
  parseDuration: TimeInterval // seconds, shown in the inspector
```

```swift
CSVParseOptions               // inputs to a parse
  delimiterMode: DelimiterMode    // .automatic | .comma | .tab | .semicolon | .pipe
  hasHeaderRow: Bool
  preferredDelimiter: CSVDelimiter?  // extension hint that boosts detection score

CSVParser.ParseBatch          // one streamed chunk sent from the parser task
  headers, rows, columnCount
  detectedTypes: [ColumnType]  // sampled-so-far types; final types arrive in ParseSummary
  delimiter, usesHeaderRow

CSVParser.ParseSummary        // final parser metadata
  headers, detectedTypes, columnCount, delimiter, encoding
  usesHeaderRow, raggedRowCount, warnings, parseDuration
```

`FileTab` (per open document) holds:

| Field | Meaning |
| --- | --- |
| `source` | `.file(URL)`, `.sample`, or `.clipboard` (unsaved pasted text) |
| `rawText: String?` | decoded text retained for sample/clipboard tabs and re-parsing after format changes |
| `rawData: Data?`, `rawDataEncoding: CSVParser.SourceEncoding` | memory-mapped source bytes retained for file-tab re-parses; the encoding enum skips the BOM during direct byte scanning |
| `sourceEncoding: String` | encoding label from detection, reused on re-parse |
| `table: ParsedCSV?` | current snapshot; grows batch by batch while `isLoading` and is final once loading completes |
| `streamedRows: [[String]]` | latest cumulative row snapshot published by the loader; the producer task does the accumulation off the main actor |
| `streamedHeaders: [String]`, `streamedColumnCount: Int` | current header/width while a headerless file may still be growing columns |
| `didApplyStreamingBatch: Bool` | whether at least one partial batch has been rendered (controls the initial scroll reset) |
| `detectedColumnTypes: [ColumnType]` | parser output, never mutated by the user |
| `typeOverrides: [Int: ColumnType]` | user overrides keyed by column index |
| `columnTypes: [ColumnType]` | resolved = detected ⊕ overrides (what the UI reads) |
| `filters: [Int: ColumnFilter]` | sparse map; absent column = unfiltered |
| `transforms: [Int: ColumnTransform]` | sparse map of per-column display rewrites; absent column = raw |
| `transformCache: [Int: [String]]` | per-generation cache of rewritten values for active transform columns only; column → value by source row |
| `columnLayout: ColumnLayout` | per-tab `order` (full permutation of source indices), `hidden` set, and `widths` keyed `col-<n>` / `row`; hidden columns still participate in search/filters; persisted per file |
| `frozenColumnCount: Int` | number of leading *visible* columns in display order pinned in the leading grid; clamped so one visible column can still scroll |
| `searchText: String` | global row search query |
| `sortColumn: Int?`, `sortAscending: Bool` | active sort, cleared on reparse |
| `viewRows: [Int]` | **display → source row index** projection after filter+sort |
| `selection: Set<Int>` | **source** row indices, stable across sort/filter |
| `distinctValuesColumn`, `distinctValues`, `isLoadingDistinctValues` | the one column whose value checklist is expanded in the Filters panel, its distinct-value scan result, and scan-in-progress state; recomputed after every view/type change and guarded by `distinctValuesGeneration` |
| `columnFitRequest: Int`, `columnFitColumn: Int?` | token the grid observes to apply "Fit to Content" (all columns when the column is `nil`) |
| `revision: Int` | bumped whenever content/selection needs a full table reload |
| `appendedRowRevision: Int` | bumped for append-only streaming updates so the grid can update its row count without reloading visible cells |
| `viewResetToken: Int` | bumped when the scroll position should reset |
| `selectionRevealToken: Int` | bumped when ⌘G / ⇧⌘G or Go to Row should scroll the selected row into view |
| `isLoading`, `isReparsing`, `isUpdatingView`, `loadFailure` | UI state flags |

```swift
ColumnFilter                   // in-memory per tab; its Codable form is persisted per file
  column: Int
  type: ColumnType
  op: FilterOperator           // .any means "inactive"
  value: String
  value2: String               // only for .between
  values: Set<String>?         // only for .isOneOf; optional for backward-compatible decoding

CompiledFilter                 // Sendable, pre-parsed for off-main row tests
  column, type, op, needle (lowercased)
  number/number2, date/date2, boolean   // parsed operands
  values: Set<String>                   // checked values for .isOneOf
```

```swift
ColumnTransform                // in-memory per tab; Codable form persisted per file
  pattern: String              // ICU regular expression; empty = identity
  replacement: String          // ICU replacement template ($0 whole match, $1 group)
  isEnabled: Bool
  isActive: Bool               // enabled && !pattern.isEmpty

CompiledTransform              // Sendable; NSRegularExpression is immutable/thread-safe
  column: Int
  regex: NSRegularExpression
  template: String
  apply(_:) -> String          // global replace; empty input returns unchanged
```

```swift
ColumnLayout                   // per-tab column presentation
  order: [Int]                 // full permutation of source column indices (hidden included)
  hidden: Set<Int>
  widths: [String: CGFloat]    // keyed col-<n> / row; persisted per file

ColumnDistinctValues           // Sendable distinct-value scan for one column
  column, values: [DistinctValue]
  uniqueCount, sampledRowCount, totalRowCount
  DistinctValue { value, count }   // value is trimmed; "" displays as "(Empty)"
```

```swift
RecentFile: Codable            // JSON blob in UserDefaults key "recentFiles"
  path: String                 // absolute
  name: String                 // last path component
  lastOpened: Date

SessionFileIdentity            // key = path + size + modification date
  path, size, modified

PersistedFileViewState: Codable // JSON dictionary in UserDefaults key "session.fileStates"
  path, lastUsed
  hasHeaderRow, delimiterMode
  typeOverrides, filters, columnLayout
  transforms                   // decodeIfPresent: old payloads default to [:]
  sortColumn, sortAscending, frozenColumnCount
```

`CSVExportData { headers, rows, includesHeaderRow }` is the export/copy payload;
`CSVExporter` emits comma-delimited, `"`-quoted lines joined with `\n` plus a trailing newline.
Column copies use newline-separated values; rectangular range copies use tab-separated rows.

### 4.2 Persisted keys (`UserDefaults`, all declared in `PreferenceKey`)

| Key | Type | Default | Purpose |
| --- | --- | --- | --- |
| `table.rowHeight` | Double | 28.0 | Compact 24 / Standard 28 / Comfortable 32 |
| `table.showRowNumbers` | Bool | true | Show the `#` column |
| `table.alternateRows` | Bool | true | Alternating row background |
| `table.highlightMatches` | Bool | true | Highlight search matches in cells |
| `opening.defaultHeader` | Bool | true | Header row for newly opened files |
| `window.showInspector` | Bool | true | Legacy; migrated into `window.sidePanel` |
| `window.sidePanel` | String | `inspector` | `none` / `inspector` / `filters` |
| `appearance.theme` | String | `system` | `system` / `light` / `dark` |
| `recentFiles` | Data (JSON) | `[]` | `[RecentFile]`, capped at 10, stale paths pruned on load |
| `session.openTabs` | [String] | `[]` | Absolute paths of open file tabs, restored on launch and pruned when missing |
| `session.activeTab` | String | `""` | Path of the active tab at last save |
| `session.fileStates` | Data (JSON) | `{}` | `[SessionFileIdentity.key: PersistedFileViewState]`, capped at 100 entries |

### 4.3 Bundle metadata

`CFBundleIdentifier` = `com.goodappsstore.CSVViewer`, `LSMinimumSystemVersion` = 14.0,
`CFBundleTypeRole` = `Viewer` with `LSHandlerRank` `Alternate` for
`public.comma-separated-values-text`, `public.tab-separated-values-text`, and
`public.delimited-values-text` (extensions `csv`, `tsv`/`tab`, `psv`/`txt`).

## 5. Notes for developers and LLMs

**Architecture invariants**

- Build with `swift build` to type-check and `./scripts/build-app.sh [debug]` to produce the
  bundle. There is no Xcode project and no test suite; verification is compile + manual run.
- `AppModel` and `FileTab` are `@MainActor` singletons-of-state; `ParsedCSV`, `CSVParseOptions`,
  `CSVParser.ParseBatch`, `CSVParser.ParseSummary`, `CSVParser.SourceEncoding`,
  `CSVParser.DecodedData`, `ColumnFilter`, `CompiledFilter`, `ColumnTransform`, and
  `CompiledTransform` are `Sendable` and cross to `Task.detached` work.
  Keep anything crossing that boundary free of UI/actor state. Raw `ParsedCSV.rows` is
  immutable: display transforms live only in the per-generation `transformCache` and never
  rewrite the parsed table.
- `FileTab` is the single source of truth for a document. Mutate it only through its methods
  (`setSort`, `setFilter`, `setTransform`, `setType`, `setDelimiterMode`, …) so
  `revision`/`viewResetToken` bump; `DataGridView` only re-reads the table when those tokens change.
- Async work is guarded by monotonically increasing generation counters
  (`loadGeneration`, `reparseGeneration`, `viewGeneration`). Any new async pipeline should
  follow the same pattern or stale results will overwrite fresh state.
- `filterAndSort`, `rowMatches`, `rowMatchesFilters`, `cellValue`, `makeSortKey`,
  `compareSortKeys`, and `filteredRowIndices` are `nonisolated static`: keep them pure and
  free of `FileTab`/`self` access. They receive the `[Int: [String]]` transform cache as a
  parameter so search, filters, sort, and distinct-value scans all see rewritten text.
  Preserve the periodic `Task.isCancelled` check while scanning rows.
- Sorting resolves a `RowSortKey` once per row, then compares those keys. Numbers, dates,
  and booleans are parsed once instead of once per comparison; text uses a folded,
  numeric-aware sort key. Keep it that way for large files.
- The transform pipeline compiles active `ColumnTransform`s, builds the cache (inline for
  ≤4,000 rows, on the detached view task above that), then projects/filters/sorts. The cache is
  stored only when its `viewGeneration` matches, and `transformedValue` falls back to raw text
  otherwise. Distinct values accept the same cache snapshot. Invalid patterns compile to
  identity and are reported by the Filters panel, never thrown.
- Heavy table work has deliberate thresholds. Filtering/sorting inlinely for ≤4,000 rows
  (avoids a spinner flash) and detaching above that; debounce is ~180 ms for search and
  filters. Change these only with a measurement.
- File loading retains the memory-mapped `Data`, detects its encoding from a bounded prefix,
  then streams through `CSVParser.parseIncrementally(data:)` on a detached task. UTF-8 is
  scanned in place; other encodings are converted in chunks before the same byte-level
  record scanner sees them. Batches are applied only while `loadGeneration` still matches.
- The producer task accumulates parsed rows and sends **cumulative** row snapshots through
  the `AsyncStream`. The first header batch and first data snapshot publish immediately;
  after that snapshots are coalesced to roughly every 250 ms or 250,000 rows. This keeps
  full row-list accumulation and copy-on-write growth off the main actor. The final pending
  rows are published before `ParseSummary`.
- `refreshView` may run while `isLoading` whenever `table` already exists, so the UI becomes
  interactive as soon as the first batch publishes headers/rows. With no active search,
  filters, sort, or transforms, streamed snapshots only append to `viewRows` and bump
  `appendedRowRevision`; the grid calls `noteNumberOfRowsChanged()` instead of reloading
  visible cells. Once any view constraint exists, snapshots are reprojected through the
  normal view pipeline. Format changes during a load restart the streaming load with the
  new options; after the load they re-parse from retained source bytes. Only the initial
  pre-header state is non-interactive.

**Indices — the most common source of bugs**

- `viewRows[i]` is a *display* index → *source* row index. `selection` and `sortColumn`
  are *source*-space (row index / column index). Never mix the two; use
  `displayRow(forSourceRow:)` / `selectedDisplayRow` to convert.
- Columns are identified by **index**, not header text. Duplicate and empty headers are
  legal, so `col-<n>` identifiers, `typeOverrides`, `filters`, `transforms`, `columnLayout`, and
  `columnTypes` are all positional. A delimiter change that reflows columns therefore keeps overrides by position
  — intentional, but worth remembering when adding features. `frozenColumnCount` also counts
  *visible* columns in display order, so hiding or reordering a column shifts which leading columns
  are pinned.
- `columnLayout.order` always contains every source column (hidden ones included). Drag reordering
  updates the visible slots in place, so revealing a hidden column restores it to the same relative
  position; copy, export, frozen-column selection, and the status bar all follow the display order.

**Parsing**

- All parser work happens on UTF-8 bytes, so delimiters and quotes must be ASCII. Supporting
  non-ASCII delimiters would need a different scanner. The text entry point borrows the
  string's contiguous UTF-8 storage when available; the file entry point scans mapped
  source bytes in place for UTF-8 and feeds converted chunks for every other encoding.
- File loads parse incrementally and yield growing `ParseBatch` values. The first batch is
  emitted as soon as the header is known; later batches grow geometrically up to 100,000
  rows. `ParseSummary` carries the final headers, detected types, warnings, and duration.
  `FileTab` pads previously streamed rows if a headerless file grows more columns later.
  Encoding detection samples only a prefix, so a malformed sequence late in an otherwise
  valid file decodes with replacement characters rather than forcing a full-file rescan.
- Rows are padded to rectangular shape at parse time; UI code can assume equal widths, but
  `DataGridView` and `InspectorView` still bounds-check defensively — keep doing that.
- Header normalisation flattens embedded newlines/tabs and substitutes `Column N` for blanks.
- Type detection samples the first 4,000 data rows and caps each column at 400 non-empty
  values. Keep those caps unless a measurement justifies changing them.
- `ColumnValue.date` is intentionally conservative (needs both a digit and a separator) and
  uses `en_US_POSIX` formatters behind an `NSLock`; adding date formats affects both type
  detection and date filters, so re-check both.

**UI/AppKit**

- `DataGridView.Coordinator` compares `ColumnSignature`, `GridConfig`, `lastRevision`,
  `lastAppendRevision`, `lastResetToken`, and the fit-request token to decide what to reload.
  **Any new observable input to the grid must be added to one of those structs or checks**,
  otherwise the table silently ignores it. `ColumnSignature` includes `columnOrder`,
  `hiddenColumns`, `frozenColumnCount`, `filters`, and `transforms`; filter and transform
  changes also rebuild columns because header tooltips reflect active filters/transforms.
  Its `types` come from final `columnTypes` only, not sampled-so-far parser types, so a
  streaming file does not rebuild every column as detection refines. `GridConfig` similarly
  carries `transforms` so a rewrite always reloads cells. Append-only revisions use
  `noteNumberOfRowsChanged()` and never `reloadData()`, preserving scroll smoothness.
- Cell text is resolved through `FileTab.transformedValue(sourceRow:column:raw:)`; the grid
  keeps its 400-character truncation and match highlighting on the transformed value.
  Transform edits redraw immediately, while the cache is replaced only for the current
  `viewGeneration` so a slow large-file update cannot leak stale text.
- `ContentView` keys the active `TabWorkspaceView` with `.id(tab.id)`. This forces a clean
  observation and AppKit grid binding when tabs switch; loading completion in another tab
  must never be able to re-render or steal the current workspace.
- The grid header is a custom 32-point `GridHeaderView` that supplies the header context
  menu; column titles are drawn by padded `NSTableHeaderCell`s. Do not add a second
  summary line back without revisiting header height and cell padding.
- `ContentView` overlays an animated `ActivityLine` and a centered `ActivityPill` on the
  table whenever `FileTab.activityDescription` is non-nil. Keep the busy state driven by
  the tab's `isLoading` / `isReparsing` / `isUpdatingView` flags so long sorts and filters
  are always visible.
- The distinct-value checklist (`FileTab.scheduleDistinctValues`) is guarded by
  `distinctValuesGeneration` and re-runs after `applyViewRows`. It deliberately excludes
  the expanded column's own filter (search and every other filter still apply) so checking
  one value doesn't make the remaining choices vanish. `isOneOf` compares trimmed cell text
  exactly, which keeps it consistent with the values the checklist shows (including
  transformed text); `ColumnDistinctValues` samples at most 50,000 rows evenly and displays
  the 200 most frequent values. Keep these caps unless a measurement justifies changing them.
- The regex-transform editor lives in `FiltersPanelView` (not the Format menu): a per-column
  `Regex transform` row (plus an `fx` badge once active) opens pattern/replacement fields, an
  enable toggle, a clear button, an inline invalid-regex error, and a live preview of the first
  six values in the current view. Help text documents ICU replacement (`$0` whole match,
  `$1` groups) and global replacement.
- Column drags arrive through `tableViewColumnDidMove`. The coordinator rebuilds the visible
  order from the main + pinned table columns and calls `FileTab.setVisibleColumnOrder`, which
  preserves hidden columns' slots. Fit-to-content is a token (`columnFitRequest`) because the
  SwiftUI Format menu cannot reach the AppKit coordinator directly.
- Frozen columns are rendered by a second `NSTableView` overlaid on the left. The main table
  owns selection, copying, sorting, and the context menu; the pinned table forwards row clicks
  and menu actions and keeps its vertical offset in step. Keep that ownership split when
  extending the grid, and keep row/column indexes in source space.
- Copy and export deliberately project rows through the visible-column list, so hidden
  columns never leak into clipboard or exported CSV; they use the transformed values shown
  in the grid rather than the raw parsed fields.
- The coordinator keeps the tab `weak`; don't introduce strong cycles between it and `FileTab`.
- The grid owns AppKit-only concerns (context menu, copy key handling, header padding,
  selection styles). Prefer `NSTableView` there rather than reimplementing in SwiftUI, which
  would lose virtualisation.
- `Theme` colours derive from semantic `NSColor`s so light/dark both work. Avoid hardcoded
  colours in views; add to `Theme` instead. Appearance is applied globally via `NSApp.appearance`
  *and* per-window (see `AppearanceController.apply(to:)`).
- Row and cell copies always emit comma-delimited text regardless of the tab's source delimiter;
  column copies use one value per line and range copies use tabs, all deliberate choices so
  pasted output is spreadsheet-friendly. Do not "fix" them silently.
- Text is truncated for performance: cells 400 chars, tooltips 1,200, inspector 5,000,
  distinct-value checklist labels 80. Keep such caps when adding new large-value surfaces.

**Behavioural contracts**

- The app is strictly read-only for source files: no code path writes to an opened URL except
  the explicit export `NSSavePanel`.
- `⌘W` is intercepted by `AppDelegate` (and re-pointed at the standard Close menu item) so it
  closes a tab before the window. Preserve this if you touch menu construction.
- Activating a tab is user-driven. Opening files may activate the new tab once, but a late
  open request must not pull the user back to a tab that is still loading after they have
  switched away (`AppModel.tabSelectionToken` guards the deferred activation). Loading and
  view-batch completion never change `activeTabID`.
- Progressively loaded tabs become interactive as soon as the first parsed batch publishes
  a non-nil `table`: search, format controls, export, filters, the inspector, and header
  sorting all operate on the rows loaded so far. With active view constraints new snapshots
  are reprojected through the filter/sort/transform pipeline; otherwise they append to
  `table`/`viewRows` and bump `appendedRowRevision`. Exporting during a load deliberately
  exports the currently loaded view.
- Session state only includes tabs with a file URL: sample and clipboard tabs are deliberately
  excluded. Keep that filter when changing `saveSession()`. Regex transforms persist inside
  `session.fileStates` (no new `UserDefaults` key); older payloads without the `transforms`
  field must keep decoding with an empty map.
- Every preference must be declared in `PreferenceKey` and `registerDefaults()`, and surfaced
  in `SettingsView` if user-facing.
- When adding a command, add the shortcut to `CSVViewerApp.commands` **and** to `HelpView`
  (and to `README.md`).

## 6. Keep this document current

This file is part of the codebase, not a one-off summary. Any change that alters the
feature set, the file hierarchy, the data schema, persisted `UserDefaults` keys, or the
invariants described in section 5 **must** be reflected here in the same change. When adding
a new source file, add its one-to-three-line description to section 3; when removing or
renaming one, remove it. If a note here becomes wrong, fix it rather than working around
it — future contributors (human or LLM) rely on it being accurate.
