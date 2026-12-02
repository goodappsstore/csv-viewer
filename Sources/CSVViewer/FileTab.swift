import AppKit
import Foundation

/// Per-tab column presentation: display order, hidden columns, and session
/// widths. `order` is a full permutation of source column indices, including
/// hidden columns, so hiding a column never loses its place in the order.
struct ColumnLayout: Equatable, Codable, Sendable {
    var order: [Int] = []
    var hidden: Set<Int> = []
    var widths: [String: CGFloat] = [:]
}

/// A row's sort value resolved once per sort instead of once per comparison.
private struct RowSortKey {
    var isEmpty: Bool
    var number: Double?
    var date: Date?
    var boolean: Bool?
    var text: String
    var textKey: String
}

@MainActor
final class FileTab: ObservableObject, Identifiable {
    enum Source {
        case file(URL)
        case sample
        case clipboard
    }

    struct LoadFailure: Sendable {
        var message: String
        var suggestion: String?
    }

    let id = UUID()
    let source: Source
    let displayName: String

    @Published private(set) var table: ParsedCSV?
    @Published private(set) var isLoading = true
    @Published private(set) var isReparsing = false
    @Published private(set) var isUpdatingView = false
    @Published private(set) var loadFailure: LoadFailure?
    @Published private(set) var fileSize = 0
    @Published private(set) var viewRows: [Int] = []
    @Published private(set) var revision = 0
    /// Bumped for append-only streaming updates so the grid can adjust its row
    /// count without reloading already visible cells.
    @Published private(set) var appendedRowRevision = 0
    @Published private(set) var viewResetToken = 0
    @Published private(set) var hasHeaderRow: Bool {
        didSet { notifyPersistentStateChange() }
    }
    @Published private(set) var delimiterMode: DelimiterMode = .automatic {
        didSet { notifyPersistentStateChange() }
    }
    @Published private(set) var sortColumn: Int? {
        didSet { notifyPersistentStateChange() }
    }
    @Published private(set) var sortAscending = true {
        didSet { notifyPersistentStateChange() }
    }

    /// Called when state that should survive relaunch changes.
    var onPersistentStateChange: (() -> Void)?

    /// Column types detected after parsing; the user can override any of them.
    @Published private(set) var columnTypes: [ColumnType] = []
    private var detectedColumnTypes: [ColumnType] = []
    private var typeOverrides: [Int: ColumnType] = [:]

    /// Per-column filters, keyed by column index. Columns absent here are unfiltered.
    @Published private(set) var filters: [Int: ColumnFilter] = [:] {
        didSet { notifyPersistentStateChange() }
    }

    /// Per-column display transforms, keyed by column index. Raw table rows are
    /// never changed; transformed text feeds display and every derived feature.
    @Published private(set) var transforms: [Int: ColumnTransform] = [:] {
        didSet { notifyPersistentStateChange() }
    }

    /// Per-generation transformed values for active columns only:
    /// column index → values indexed by source row. Rebuilt with `viewRows` so
    /// display, copy, filtering, and export all read the same generation.
    private var transformCache: [Int: [String]] = [:]
    private var transformCacheGeneration = -1

    /// Per-tab column order, visibility, and widths. Filtering and search still
    /// see hidden columns.
    @Published private var columnLayout = ColumnLayout() {
        didSet { notifyPersistentStateChange() }
    }

    var hiddenColumns: Set<Int> { columnLayout.hidden }
    var columnOrder: [Int] { columnLayout.order }

    /// Column widths are kept per tab so switching tabs doesn't reset the user's layout.
    var savedColumnWidths: [String: CGFloat] {
        get { columnLayout.widths }
        set {
            guard newValue != columnLayout.widths else { return }
            columnLayout.widths = newValue
        }
    }

    /// Distinct values for the column whose value checklist is open in the
    /// Filters panel. Only one column is expanded at a time.
    @Published private(set) var distinctValuesColumn: Int?
    @Published private(set) var distinctValues: ColumnDistinctValues?
    @Published private(set) var isLoadingDistinctValues = false

    /// Incremented when a "Fit to Content" command should be applied by the grid.
    @Published private(set) var columnFitRequest = 0
    private(set) var columnFitColumn: Int?

    /// Number of leading *visible* columns pinned to the left of the grid.
    @Published private(set) var frozenColumnCount = 0 {
        didSet { notifyPersistentStateChange() }
    }

    /// Incremented when the grid should scroll the current selection into view.
    @Published private(set) var selectionRevealToken = 0

    @Published var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            scheduleSearch()
        }
    }

    /// Source row indices. Remains stable while the view is sorted or filtered.
    @Published var selection: Set<Int> = []

    private var rawText: String?
    private var rawData: Data?
    private var rawDataEncoding: CSVParser.SourceEncoding = .utf8
    private var sourceEncoding = "UTF-8"
    private let clipboardDelimiter: CSVDelimiter?
    private var pendingRestoredSort: (column: Int, ascending: Bool)?
    private var loadTask: Task<Void, Never>?
    private var loadWorkTask: Task<Void, Never>?
    private var reparseTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var viewUpdateTask: Task<Void, Never>?
    private var distinctValuesTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var reparseGeneration = 0
    private var viewGeneration = 0
    private var distinctValuesGeneration = 0
    private var pendingStreamingViewRefresh = false

    private var streamedRows: [[String]] = []
    private var streamedHeaders: [String] = []
    private var streamedColumnCount = 0
    private var didApplyStreamingBatch = false

    private enum LoadEvent: Sendable {
        case startedFile(CSVParser.DecodedData)
        case startedText(text: String, encoding: String, fileSize: Int)
        /// Cumulative rows parsed so far, accumulated on the producer task.
        case batch(CSVParser.ParseBatch)
        case finished(CSVParser.ParseSummary)
        case failed(LoadFailure)
    }

    // MARK: - Init

    init(url: URL) {
        source = .file(url)
        displayName = url.lastPathComponent
        fileSize = 0
        clipboardDelimiter = nil

        let restored = SessionStore.viewState(for: url)
        hasHeaderRow = restored?.hasHeaderRow ?? Self.defaultHeaderSetting()
        if let restored {
            delimiterMode = restored.delimiterMode
            typeOverrides = restored.typeOverrides
            filters = restored.filters
            transforms = restored.transforms
            columnLayout = restored.columnLayout
            frozenColumnCount = restored.frozenColumnCount
            if let column = restored.sortColumn {
                pendingRestoredSort = (column, restored.sortAscending)
            }
        }
    }

    init(sample: Void) {
        source = .sample
        displayName = SampleData.fileName
        fileSize = SampleData.csv.utf8.count
        clipboardDelimiter = nil
        hasHeaderRow = true
        rawText = SampleData.csv
    }

    /// Creates an unsaved tab from pasted text. Spreadsheet pastes advertise a
    /// tab-separated pasteboard type, which seeds delimiter detection.
    init(clipboardText: String, tabSeparated: Bool) {
        source = .clipboard
        displayName = "Pasted Table"
        fileSize = clipboardText.utf8.count
        clipboardDelimiter = tabSeparated ? .tab : nil
        hasHeaderRow = Self.defaultHeaderSetting()
        rawText = clipboardText
    }

    deinit {
        loadTask?.cancel()
        loadWorkTask?.cancel()
        reparseTask?.cancel()
        searchTask?.cancel()
        filterTask?.cancel()
        viewUpdateTask?.cancel()
        distinctValuesTask?.cancel()
    }

    // MARK: - Public state

    var fileURL: URL? {
        if case .file(let url) = source { return url }
        return nil
    }

    var isSample: Bool {
        if case .sample = source { return true }
        return false
    }

    var isClipboard: Bool {
        if case .clipboard = source { return true }
        return false
    }

    var displayPath: String {
        switch source {
        case .file(let url):
            return (url.path as NSString).abbreviatingWithTildeInPath
        case .sample:
            return "Built-in sample dataset"
        case .clipboard:
            return "Clipboard contents"
        }
    }

    var rowCount: Int { table?.rows.count ?? 0 }
    var columnCount: Int { table?.headers.count ?? 0 }
    var isFiltered: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !filters.isEmpty
    }

    var hasHiddenColumns: Bool { !hiddenColumns.isEmpty }

    /// Source column indices currently shown, in the tab's display order.
    var visibleColumnIndices: [Int] {
        guard let table else { return [] }
        let order = columnLayout.order.count == table.headers.count
            ? columnLayout.order
            : Array(table.headers.indices)
        return order.filter {
            table.headers.indices.contains($0) && !columnLayout.hidden.contains($0)
        }
    }

    var activeFilterCount: Int {
        filters.values.filter(\.isActive).count + (searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1)
    }

    var filteredRowCount: Int { viewRows.count }

    var isBusy: Bool { isLoading || isReparsing || isUpdatingView }

    /// User-facing description of the current background work, used by the
    /// document bar, status bar, and the activity overlay on the grid.
    var activityDescription: String? {
        if isLoading {
            let rows = Formatting.count(rowCount)
            return rowCount > 0 ? "Opening… \(rows) rows loaded" : "Opening…"
        }
        if isReparsing {
            return "Re-parsing rows…"
        }
        guard isUpdatingView else { return nil }
        let rows = Formatting.count(rowCount)
        if sortColumn != nil { return "Sorting \(rows) rows…" }
        if isFiltered { return "Filtering \(rows) rows…" }
        return "Updating view…"
    }

    func type(forColumn column: Int) -> ColumnType {
        columnTypes.indices.contains(column) ? columnTypes[column] : .text
    }

    func isTypeOverridden(column: Int) -> Bool {
        guard let overridden = typeOverrides[column], detectedColumnTypes.indices.contains(column) else { return false }
        return overridden != detectedColumnTypes[column]
    }

    func filter(forColumn column: Int) -> ColumnFilter? {
        filters[column]
    }

    func transform(forColumn column: Int) -> ColumnTransform? {
        transforms[column]
    }

    func isTransformActive(column: Int) -> Bool {
        transforms[column]?.isActive == true
    }

    func compiledTransforms() -> [CompiledTransform] {
        transforms
            .sorted { $0.key < $1.key }
            .compactMap { column, transform in
                transform.compiled(column: column)
            }
    }

    /// The cached display value for one cell. Columns without an active
    /// transform (and any value before a new generation is ready) fall back to
    /// the raw text.
    func transformedValue(sourceRow: Int, column: Int, raw: String) -> String {
        guard transformCacheGeneration == viewGeneration,
              let values = transformCache[column],
              values.indices.contains(sourceRow) else { return raw }
        return values[sourceRow]
    }

    var singleSelectedSourceRow: Int? {
        selection.count == 1 ? selection.first : nil
    }

    var selectedDisplayRow: Int? {
        guard let sourceRow = singleSelectedSourceRow else { return nil }
        return viewRows.firstIndex(of: sourceRow)
    }

    var hasActiveSearch: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Selects the next or previous row in the current (search-filtered) view
    /// and asks the grid to reveal it.
    @discardableResult
    func findMatch(forward: Bool) -> Bool {
        guard !viewRows.isEmpty else { return false }
        let selected = selection.compactMap { viewRows.firstIndex(of: $0) }
        let index: Int
        if selected.isEmpty {
            index = forward ? 0 : viewRows.count - 1
        } else if forward {
            index = ((selected.max() ?? 0) + 1) % viewRows.count
        } else {
            index = ((selected.min() ?? 0) - 1 + viewRows.count) % viewRows.count
        }
        selection = [viewRows[index]]
        selectionRevealToken += 1
        return true
    }

    /// Selects and reveals a 1-based row number in the current view, matching
    /// the row-number column and the status bar.
    @discardableResult
    func goToRow(number: Int) -> Bool {
        let displayRow = number - 1
        guard viewRows.indices.contains(displayRow) else { return false }
        selection = [viewRows[displayRow]]
        selectionRevealToken += 1
        return true
    }

    var fileExtensionLabel: String {
        if isSample { return "SAMPLE" }
        if isClipboard { return "PASTE" }
        let ext = fileURL?.pathExtension.uppercased() ?? "CSV"
        return ext.isEmpty ? "CSV" : ext
    }

    var displayedNameWithoutExtension: String {
        (displayName as NSString).deletingPathExtension
    }

    private var preferredDelimiter: CSVDelimiter? {
        switch source {
        case .clipboard:
            return clipboardDelimiter
        case .sample:
            return nil
        case .file(let url):
            switch url.pathExtension.lowercased() {
            case "tsv", "tab":
                return .tab
            case "psv", "pipe":
                return .pipe
            default:
                return nil
            }
        }
    }

    func displayRow(forSourceRow sourceRow: Int) -> Int? {
        viewRows.firstIndex(of: sourceRow)
    }

    // MARK: - Loading

    /// File loads map the source bytes, sniff the encoding from a bounded
    /// prefix, publish the retained data, then scan the mapped bytes on a
    /// detached task. `.batch` events render headers/rows as they are parsed;
    /// `.finished` supplies final types, warnings, and parse metadata.
    func load() {
        loadTask?.cancel()
        loadWorkTask?.cancel()
        reparseTask?.cancel()
        reparseGeneration += 1
        isReparsing = false
        cancelViewUpdate()
        loadGeneration += 1
        let generation = loadGeneration

        isLoading = true
        loadFailure = nil
        streamedRows = []
        streamedHeaders = []
        streamedColumnCount = 0
        didApplyStreamingBatch = false

        let options = CSVParseOptions(
            delimiterMode: delimiterMode,
            hasHeaderRow: hasHeaderRow,
            preferredDelimiter: preferredDelimiter
        )

        let (stream, continuation) = AsyncStream.makeStream(
            of: LoadEvent.self,
            bufferingPolicy: .unbounded
        )

        switch source {
        case .file(let url):
            loadWorkTask = Task.detached(priority: .userInitiated) {
                do {
                    let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                    let decoded = try CSVParser.detectEncoding(data)
                    guard !Task.isCancelled else {
                        continuation.finish()
                        return
                    }
                    // Publish the retained source bytes before scanning starts
                    // so the tab can report its size and accept format changes.
                    continuation.yield(.startedFile(decoded))

                    // Accumulate rows here, on the parser task, and publish
                    // occasional cumulative snapshots. The UI never has to
                    // append a growing row array or copy it on the main actor.
                    var allRows: [[String]] = []
                    var pendingRows: [[String]] = []
                    var lastSnapshotBatch: CSVParser.ParseBatch?
                    var lastSnapshotAt = DispatchTime.now().uptimeNanoseconds
                    let snapshotInterval: UInt64 = 250_000_000
                    let snapshotRowThreshold = 250_000

                    let summary = try CSVParser.parseIncrementally(
                        data: decoded.data,
                        options: options,
                        sourceEncoding: decoded.sourceEncoding
                    ) { batch in
                        guard !Task.isCancelled else { return false }
                        lastSnapshotBatch = batch

                        if batch.rows.isEmpty {
                            // Header-only batch: show the columns immediately.
                            var snapshot = batch
                            snapshot.rows = allRows
                            continuation.yield(.batch(snapshot))
                            lastSnapshotAt = DispatchTime.now().uptimeNanoseconds
                            return true
                        }

                        pendingRows.append(contentsOf: batch.rows)
                        let now = DispatchTime.now().uptimeNanoseconds
                        let firstData = allRows.isEmpty
                        if firstData
                            || pendingRows.count >= snapshotRowThreshold
                            || now &- lastSnapshotAt >= snapshotInterval {
                            allRows.append(contentsOf: pendingRows)
                            pendingRows.removeAll(keepingCapacity: true)
                            var snapshot = batch
                            snapshot.rows = allRows
                            continuation.yield(.batch(snapshot))
                            lastSnapshotAt = now
                        }
                        return true
                    }

                    if !Task.isCancelled, !pendingRows.isEmpty, let lastSnapshotBatch {
                        allRows.append(contentsOf: pendingRows)
                        var snapshot = lastSnapshotBatch
                        snapshot.rows = allRows
                        continuation.yield(.batch(snapshot))
                    }

                    guard !Task.isCancelled else {
                        continuation.finish()
                        return
                    }
                    continuation.yield(.finished(summary))
                } catch {
                    if !Task.isCancelled {
                        let nsError = error as NSError
                        let suggestion = (error as? CSVParseError)?.recoverySuggestion
                            ?? nsError.localizedRecoverySuggestion
                        continuation.yield(.failed(LoadFailure(
                            message: nsError.localizedDescription,
                            suggestion: suggestion
                        )))
                    }
                }
                continuation.finish()
            }

        case .sample, .clipboard:
            guard let text = rawText else {
                isLoading = false
                return
            }
            loadWorkTask = Task.detached(priority: .userInitiated) {
                continuation.yield(.startedText(
                    text: text,
                    encoding: "UTF-8",
                    fileSize: text.utf8.count
                ))
                var allRows: [[String]] = []
                let summary = CSVParser.parseIncrementally(
                    text: text,
                    options: options,
                    encoding: "UTF-8"
                ) { batch in
                    guard !Task.isCancelled else { return false }
                    allRows.append(contentsOf: batch.rows)
                    var snapshot = batch
                    snapshot.rows = allRows
                    continuation.yield(.batch(snapshot))
                    return true
                }
                guard !Task.isCancelled else {
                    continuation.finish()
                    return
                }
                continuation.yield(.finished(summary))
                continuation.finish()
            }
        }

        loadTask = Task { [weak self] in
            for await event in stream {
                guard let self, self.loadGeneration == generation else { return }
                self.applyLoadEvent(event)
            }
        }
    }

    func reload() {
        load()
    }

    private func applyLoadEvent(_ event: LoadEvent) {
        switch event {
        case .startedFile(let decoded):
            rawData = decoded.data
            rawDataEncoding = decoded.sourceEncoding
            rawText = nil
            sourceEncoding = decoded.encoding
            fileSize = decoded.data.count
        case .startedText(let text, let encoding, let fileSize):
            rawText = text
            rawData = nil
            sourceEncoding = encoding
            self.fileSize = fileSize
        case .batch(let batch):
            applyStreamingBatch(batch)
        case .finished(let summary):
            finishStreamingLoad(summary)
        case .failed(let failure):
            applyLoadFailure(failure)
        }
    }

    /// Publishes the rows parsed so far so the table can be browsed while the
    /// rest of the file is still being scanned in the background.
    private func applyStreamingBatch(_ batch: CSVParser.ParseBatch) {
        let isFirstBatch = !didApplyStreamingBatch
        if isFirstBatch {
            didApplyStreamingBatch = true
            selection = []
            hideDistinctValues()
            viewRows = []
        }

        let previousRowCount = streamedRows.count
        let columnsGrew = batch.columnCount > streamedColumnCount
        if columnsGrew {
            streamedColumnCount = batch.columnCount
        }

        streamedHeaders = batch.headers
        // The producer sends cumulative snapshots, already accumulated off the
        // main actor. Assigning the shared buffer here avoids copying the row
        // list on the UI thread for every batch.
        streamedRows = batch.rows
        if columnsGrew {
            for index in streamedRows.indices where streamedRows[index].count < batch.columnCount {
                streamedRows[index].append(
                    contentsOf: repeatElement("", count: batch.columnCount - streamedRows[index].count)
                )
            }
        }

        let partialTypes = batch.detectedTypes.count == streamedHeaders.count
            ? batch.detectedTypes
            : streamedHeaders.indices.map { index in
                batch.detectedTypes.indices.contains(index) ? batch.detectedTypes[index] : .text
            }
        table = ParsedCSV(
            headers: streamedHeaders,
            rows: streamedRows,
            detectedTypes: partialTypes,
            delimiter: batch.delimiter,
            encoding: sourceEncoding,
            usesHeaderRow: batch.usesHeaderRow,
            raggedRowCount: 0,
            warnings: [],
            parseDuration: 0
        )

        // Once the user has searched, filtered, sorted, or transformed rows,
        // new batches must go through the same projection instead of being
        // appended blindly to an already processed view. A refresh already
        // running over the previous snapshot absorbs the newest rows when it
        // finishes, so batches never cancel each other indefinitely.
        if hasActiveViewConstraints {
            if isUpdatingView {
                pendingStreamingViewRefresh = true
            } else {
                pendingStreamingViewRefresh = false
                refreshView(resetScroll: isFirstBatch)
            }
            return
        }

        let replacedViewRows: Bool
        if viewRows.count == previousRowCount, streamedRows.count >= previousRowCount {
            viewRows.append(contentsOf: previousRowCount..<streamedRows.count)
            replacedViewRows = false
        } else {
            viewRows = Array(streamedRows.indices)
            replacedViewRows = true
        }

        if isFirstBatch || columnsGrew || replacedViewRows {
            revision += 1
        } else {
            appendedRowRevision += 1
        }
        if isFirstBatch {
            viewResetToken += 1
        }
    }

    private var hasActiveViewConstraints: Bool {
        sortColumn != nil
            || filters.values.contains(where: \.isActive)
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !compiledTransforms().isEmpty
    }

    private func finishStreamingLoad(_ summary: CSVParser.ParseSummary) {
        loadTask = nil
        loadWorkTask = nil
        isLoading = false
        loadFailure = nil
        pendingStreamingViewRefresh = false

        if summary.columnCount > streamedColumnCount {
            streamedColumnCount = summary.columnCount
            for index in streamedRows.indices where streamedRows[index].count < summary.columnCount {
                streamedRows[index].append(
                    contentsOf: repeatElement("", count: summary.columnCount - streamedRows[index].count)
                )
            }
        }

        streamedHeaders = summary.headers
        let parsed = ParsedCSV(
            headers: summary.headers,
            rows: streamedRows,
            detectedTypes: summary.detectedTypes,
            delimiter: summary.delimiter,
            encoding: summary.encoding,
            usesHeaderRow: summary.usesHeaderRow,
            raggedRowCount: summary.raggedRowCount,
            warnings: summary.warnings,
            parseDuration: summary.parseDuration
        )

        sourceEncoding = summary.encoding
        table = parsed
        let firstRender = !didApplyStreamingBatch
        if firstRender {
            selection = []
            hideDistinctValues()
        } else {
            selection.formIntersection(parsed.rows.indices)
        }
        applyDetectedTypes(parsed)
        if let column = sortColumn, !parsed.headers.indices.contains(column) {
            sortColumn = nil
            sortAscending = true
        }

        if let restored = pendingRestoredSort {
            // A sort the user chose while rows were still arriving wins over
            // the sort restored from session state.
            if sortColumn == nil, restored.column >= 0, restored.column < parsed.headers.count {
                sortColumn = restored.column
                sortAscending = restored.ascending
            }
            pendingRestoredSort = nil
        }

        revision += 1
        if firstRender {
            viewResetToken += 1
        }
        refreshView(resetScroll: firstRender)
    }

    private func applyLoadFailure(_ failure: LoadFailure) {
        loadTask = nil
        loadWorkTask = nil
        isLoading = false
        table = nil
        loadFailure = failure
        rawText = nil
        rawData = nil
        viewRows = []
        selection = []
        sortColumn = nil
        hideDistinctValues()
        invalidateTransformCache()
        columnLayout = ColumnLayout()
        streamedRows = []
        streamedHeaders = []
        streamedColumnCount = 0
        didApplyStreamingBatch = false
        revision += 1
        viewResetToken += 1
    }

    // MARK: - Column types

    /// Re-applies stored type overrides on top of a freshly parsed table.
    private func applyDetectedTypes(_ parsed: ParsedCSV) {
        detectedColumnTypes = parsed.detectedTypes
        var resolved = parsed.detectedTypes
        var validOverrides: [Int: ColumnType] = [:]
        for (column, type) in typeOverrides where resolved.indices.contains(column) {
            resolved[column] = type
            validOverrides[column] = type
        }
        typeOverrides = validOverrides
        columnTypes = resolved
        // Drop filters and transforms for columns that no longer exist.
        filters = filters.filter { resolved.indices.contains($0.key) }
        transforms = transforms.filter { resolved.indices.contains($0.key) }

        // Reconcile the stored order with the new column count, keeping any
        // columns that still exist in their previous relative order.
        var seen = Set<Int>()
        var order: [Int] = []
        for column in columnLayout.order
        where resolved.indices.contains(column) && seen.insert(column).inserted {
            order.append(column)
        }
        for column in resolved.indices where !seen.contains(column) {
            order.append(column)
        }

        // Drop hidden columns that no longer exist, and never leave the grid empty.
        var hidden = columnLayout.hidden.filter { resolved.indices.contains($0) }
        if !resolved.isEmpty, hidden.count >= resolved.count {
            hidden = []
        }
        columnLayout.order = order
        columnLayout.hidden = hidden
        frozenColumnCount = min(frozenColumnCount, maxFrozenColumnCount)
    }

    // MARK: - Column visibility

    func setColumn(_ column: Int, hidden: Bool) {
        guard column >= 0, column < columnCount else { return }
        var updated = columnLayout.hidden
        if hidden {
            updated.insert(column)
            // Keep at least one column visible.
            guard updated.count < columnCount else { return }
        } else {
            updated.remove(column)
        }
        guard updated != columnLayout.hidden else { return }
        columnLayout.hidden = updated
        if frozenColumnCount > maxFrozenColumnCount {
            frozenColumnCount = maxFrozenColumnCount
        }
    }

    func toggleColumnVisibility(_ column: Int) {
        setColumn(column, hidden: !hiddenColumns.contains(column))
    }

    func showAllColumns() {
        guard !hiddenColumns.isEmpty else { return }
        columnLayout.hidden = []
    }

    // MARK: - Column order

    /// Applies a new display order for the visible columns. Hidden columns keep
    /// their existing positions, so showing one restores it to the same place.
    func setVisibleColumnOrder(_ newVisibleOrder: [Int]) {
        guard let table else { return }
        let visible = visibleColumnIndices
        guard newVisibleOrder.count == visible.count,
              Set(newVisibleOrder) == Set(visible),
              newVisibleOrder.allSatisfy({ table.headers.indices.contains($0) }) else { return }
        guard newVisibleOrder != visible else { return }

        var updated = columnLayout.order
        var iterator = newVisibleOrder.makeIterator()
        for position in updated.indices where !columnLayout.hidden.contains(updated[position]) {
            guard let next = iterator.next() else { break }
            updated[position] = next
        }
        columnLayout.order = updated
    }

    // MARK: - Fit to content

    /// Asks the grid to size one column (or all visible columns when `nil`) to
    /// the sampled content width it already computes.
    func fitColumnsToContent(column: Int? = nil) {
        columnFitColumn = column
        columnFitRequest += 1
    }

    // MARK: - Frozen columns

    /// At least one column must remain scrollable.
    var maxFrozenColumnCount: Int { max(0, visibleColumnIndices.count - 1) }

    func setFrozenColumnCount(_ count: Int) {
        let clamped = min(max(0, count), maxFrozenColumnCount)
        guard clamped != frozenColumnCount else { return }
        frozenColumnCount = clamped
    }

    /// Pins every visible column up to and including `column`.
    func freezeThroughColumn(_ column: Int) {
        guard let position = visibleColumnIndices.firstIndex(of: column) else { return }
        // Freezing the last visible column would leave nothing to scroll.
        guard position < maxFrozenColumnCount else { return }
        setFrozenColumnCount(position + 1)
    }

    func unfreezeColumns() {
        setFrozenColumnCount(0)
    }

    /// Overrides the detected type for one column, migrating its filter if needed.
    func setType(_ type: ColumnType, forColumn column: Int) {
        guard columnTypes.indices.contains(column) else { return }
        typeOverrides[column] = type
        columnTypes[column] = type

        if var filter = filters[column] {
            filter.type = type
            filter.op = filter.op.migrated(to: type)
            filters[column] = filter
        }

        notifyPersistentStateChange()
        refreshView(resetScroll: true)
    }

    /// Restores the detected type for one column.
    func resetType(forColumn column: Int) {
        guard detectedColumnTypes.indices.contains(column) else { return }
        typeOverrides[column] = nil
        columnTypes[column] = detectedColumnTypes[column]

        if var filter = filters[column] {
            filter.type = detectedColumnTypes[column]
            filter.op = filter.op.migrated(to: detectedColumnTypes[column])
            filters[column] = filter
        }

        notifyPersistentStateChange()
        refreshView(resetScroll: true)
    }

    // MARK: - Column filters

    func setFilter(_ filter: ColumnFilter) {
        guard columnTypes.indices.contains(filter.column) else { return }
        var updated = filter
        updated.type = type(forColumn: filter.column)
        if updated.isActive {
            filters[filter.column] = updated
        } else {
            filters[filter.column] = nil
        }
        scheduleFilterUpdate()
    }

    func clearFilter(column: Int) {
        guard filters[column] != nil else { return }
        filters[column] = nil
        scheduleFilterUpdate()
    }

    /// Stores a display transform for one column. Editing a pattern or
    /// replacement previews in place without moving the scroll position;
    /// enabling or disabling the transform refreshes from the top.
    func setTransform(_ transform: ColumnTransform, forColumn column: Int) {
        guard columnTypes.indices.contains(column) else { return }
        let previous = transforms[column]
        transforms[column] = transform
        let wasEnabled = previous?.isEnabled ?? true
        refreshView(resetScroll: wasEnabled != transform.isEnabled)
    }

    func clearTransform(column: Int) {
        guard column >= 0, column < columnCount, transforms[column] != nil else { return }
        transforms[column] = nil
        refreshView(resetScroll: true)
    }

    func clearAllFilters() {
        guard !filters.isEmpty || !searchText.isEmpty else { return }
        filters = [:]
        if !searchText.isEmpty {
            searchText = ""
        } else {
            refreshView(resetScroll: true)
        }
    }

    /// Applies a one-click value filter from a clicked cell. The raw value is
    /// trimmed so it matches the entries shown by the distinct-values scan.
    func filterByValue(displayRow: Int, column: Int) {
        guard let table,
              viewRows.indices.contains(displayRow),
              table.rows.indices.contains(viewRows[displayRow]),
              table.rows[viewRows[displayRow]].indices.contains(column) else { return }

        let sourceRow = viewRows[displayRow]
        let raw = table.rows[sourceRow][column]
        let value = transformedValue(sourceRow: sourceRow, column: column, raw: raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var filter = ColumnFilter(column: column, type: type(forColumn: column), op: .isOneOf)
        filter.values = [value]
        setFilter(filter)
    }

    private func scheduleFilterUpdate() {
        filterTask?.cancel()
        filterTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            self.refreshView(resetScroll: true)
        }
    }

    // MARK: - Format options

    func setHeaderRow(_ value: Bool) {
        guard hasHeaderRow != value, table != nil || rawText != nil || rawData != nil else { return }
        hasHeaderRow = value
        scheduleReparse()
    }

    func setDelimiterMode(_ mode: DelimiterMode) {
        guard delimiterMode != mode, table != nil || rawText != nil || rawData != nil else { return }
        delimiterMode = mode
        scheduleReparse()
    }

    private func scheduleReparse() {
        guard rawText != nil || rawData != nil else { return }

        // Format changes during an active load restart the streaming scan with
        // the new options instead of racing the old parser to completion.
        if isLoading {
            load()
            return
        }

        reparseTask?.cancel()
        reparseGeneration += 1
        cancelViewUpdate()
        let generation = reparseGeneration
        let options = CSVParseOptions(
            delimiterMode: delimiterMode,
            hasHeaderRow: hasHeaderRow,
            preferredDelimiter: preferredDelimiter
        )
        let encoding = sourceEncoding
        let rawText = self.rawText
        let rawData = self.rawData
        let rawDataEncoding = self.rawDataEncoding

        isReparsing = true
        reparseTask = Task { [weak self] in
            do {
                let parsed = try await Task.detached(priority: .userInitiated) {
                    if let rawData {
                        return try CSVParser.parse(
                            data: rawData,
                            options: options,
                            sourceEncoding: rawDataEncoding
                        )
                    }
                    return CSVParser.parse(text: rawText ?? "", options: options, encoding: encoding)
                }.value

                guard let self, self.reparseGeneration == generation else { return }
                self.reparseTask = nil
                self.isReparsing = false
                self.table = parsed
                self.sortColumn = nil
                self.sortAscending = true
                self.selection = []
                self.hideDistinctValues()
                self.applyDetectedTypes(parsed)
                self.viewRows = Array(parsed.rows.indices)
                self.revision += 1
                self.viewResetToken += 1
                self.refreshView(resetScroll: true)
            } catch {
                guard let self, self.reparseGeneration == generation else { return }
                let nsError = error as NSError
                let suggestion = (error as? CSVParseError)?.recoverySuggestion
                    ?? nsError.localizedRecoverySuggestion
                self.reparseTask = nil
                self.isReparsing = false
                self.applyLoadFailure(LoadFailure(
                    message: nsError.localizedDescription,
                    suggestion: suggestion
                ))
            }
        }
    }

    // MARK: - Filtering and sorting

    private func scheduleSearch() {
        searchTask?.cancel()
        let expected = searchText
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self, self.searchText == expected else { return }
            self.refreshView(resetScroll: true)
        }
    }

    func clearSearch() {
        searchText = ""
    }

    func setSort(column: Int, ascending: Bool) {
        guard let table else { return }
        guard column >= 0, column < table.headers.count else {
            sortColumn = nil
            refreshView(resetScroll: true)
            return
        }
        if sortColumn == column && sortAscending == ascending { return }
        pendingRestoredSort = nil
        sortColumn = column
        sortAscending = ascending
        refreshView(resetScroll: true)
    }

    func clearSort() {
        guard sortColumn != nil else { return }
        pendingRestoredSort = nil
        sortColumn = nil
        sortAscending = true
        refreshView(resetScroll: true)
    }

    private func refreshView(resetScroll: Bool) {
        guard let table else {
            cancelViewUpdate()
            invalidateTransformCache()
            viewRows = []
            revision += 1
            if resetScroll { viewResetToken += 1 }
            return
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sortColumn = self.sortColumn
        let sortAscending = self.sortAscending
        let columnFilters = filters.values
            .sorted { $0.column < $1.column }
            .compactMap { $0.compiled() }
        let compiledTransforms = compiledTransforms()

        viewUpdateTask?.cancel()
        viewGeneration += 1
        let generation = viewGeneration
        // Invalidate transformed values from the previous projection; fresh
        // ones are scheduled once rows are applied.
        invalidateTransformCache()

        // Unfiltered, unsorted, untransformed data is just the original row order.
        if query.isEmpty && columnFilters.isEmpty && sortColumn == nil && compiledTransforms.isEmpty {
            viewUpdateTask = nil
            isUpdatingView = false
            applyViewRows(Array(table.rows.indices), resetScroll: resetScroll)
            return
        }

        let rows = table.rows
        let columnTypes = resolvedColumnTypes(for: table)
        let columnCount = table.headers.count

        // Small files are faster to update inline and avoid a spinner flash.
        if rows.count <= 4_000 {
            viewUpdateTask = nil
            isUpdatingView = false
            let transformCache = Self.buildTransformCache(
                rows: rows,
                transforms: compiledTransforms,
                checkCancellation: false
            )
            let indices = Self.filterAndSort(
                rows: rows,
                columnCount: columnCount,
                columnTypes: columnTypes,
                transformCache: transformCache,
                filters: columnFilters,
                query: query,
                sortColumn: sortColumn,
                ascending: sortAscending
            )
            storeTransformCache(transformCache, generation: generation)
            applyViewRows(indices, resetScroll: resetScroll)
            return
        }

        isUpdatingView = true
        viewUpdateTask = Task.detached(priority: .userInitiated) { [weak self] in
            let transformCache = Self.buildTransformCache(rows: rows, transforms: compiledTransforms)
            guard !Task.isCancelled else { return }
            let indices = Self.filterAndSort(
                rows: rows,
                columnCount: columnCount,
                columnTypes: columnTypes,
                transformCache: transformCache,
                filters: columnFilters,
                query: query,
                sortColumn: sortColumn,
                ascending: sortAscending
            )
            guard !Task.isCancelled else { return }
            await self?.applyViewUpdate(
                indices: indices,
                transformCache: transformCache,
                generation: generation,
                resetScroll: resetScroll
            )
        }
    }

    /// Column types with user overrides applied, padded to the table's width.
    private func resolvedColumnTypes(for table: ParsedCSV) -> [ColumnType] {
        (0..<table.headers.count).map { type(forColumn: $0) }
    }

    private func applyViewUpdate(
        indices: [Int],
        transformCache: [Int: [String]],
        generation: Int,
        resetScroll: Bool
    ) {
        guard generation == viewGeneration else { return }
        viewUpdateTask = nil
        isUpdatingView = false
        storeTransformCache(transformCache, generation: generation)
        applyViewRows(indices, resetScroll: resetScroll)

        if pendingStreamingViewRefresh, isLoading {
            pendingStreamingViewRefresh = false
            refreshView(resetScroll: false)
        }
    }

    private func storeTransformCache(_ cache: [Int: [String]], generation: Int) {
        guard generation == viewGeneration else { return }
        transformCache = cache
        transformCacheGeneration = generation
    }

    private func invalidateTransformCache() {
        transformCache = [:]
        transformCacheGeneration = -1
    }

    /// The cache only ever contains active, valid transforms.
    nonisolated private static func buildTransformCache(
        rows: [[String]],
        transforms: [CompiledTransform],
        checkCancellation: Bool = true
    ) -> [Int: [String]] {
        guard !transforms.isEmpty else { return [:] }
        var cache: [Int: [String]] = [:]
        cache.reserveCapacity(transforms.count)
        for transform in transforms {
            let values = transform.apply(to: rows, checkCancellation: checkCancellation)
            if checkCancellation, Task.isCancelled { return [:] }
            cache[transform.column] = values
        }
        return cache
    }

    private func applyViewRows(_ indices: [Int], resetScroll: Bool) {
        viewRows = indices
        if !selection.isEmpty {
            selection.formIntersection(indices)
        }
        revision += 1
        if resetScroll { viewResetToken += 1 }
        if let column = distinctValuesColumn {
            scheduleDistinctValues(forColumn: column)
        }
    }

    private func cancelViewUpdate() {
        viewUpdateTask?.cancel()
        viewUpdateTask = nil
        viewGeneration += 1
        invalidateTransformCache()
        isUpdatingView = false
        pendingStreamingViewRefresh = false
    }

    // MARK: - Distinct values

    /// Expands the value checklist for a column and scans for its distinct
    /// values. The scan ignores this column's own filter so checking one value
    /// doesn't make every other value disappear from the list.
    func showDistinctValues(forColumn column: Int) {
        guard columnTypes.indices.contains(column) else { return }
        distinctValuesColumn = column
        distinctValues = nil
        scheduleDistinctValues(forColumn: column)
    }

    func toggleDistinctValues(forColumn column: Int) {
        if distinctValuesColumn == column {
            hideDistinctValues()
        } else {
            showDistinctValues(forColumn: column)
        }
    }

    func hideDistinctValues() {
        distinctValuesTask?.cancel()
        distinctValuesTask = nil
        distinctValuesGeneration += 1
        distinctValuesColumn = nil
        distinctValues = nil
        isLoadingDistinctValues = false
    }

    private func scheduleDistinctValues(forColumn column: Int) {
        distinctValuesTask?.cancel()
        distinctValuesGeneration += 1
        let generation = distinctValuesGeneration

        guard let table, table.headers.indices.contains(column) else {
            distinctValues = nil
            isLoadingDistinctValues = false
            return
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let otherFilters = filters.values
            .filter { $0.column != column }
            .sorted { $0.column < $1.column }
            .compactMap { $0.compiled() }
        let rows = table.rows
        let currentTransforms = transformCacheGeneration == viewGeneration ? transformCache : [:]
        let columnValues = currentTransforms[column]

        // The common unfiltered case can reuse the current projection (or all
        // rows when this column's own filter is the only constraint) instead of
        // allocating and rescanning every source index.
        let directIndices: [Int]?
        if query.isEmpty && otherFilters.isEmpty {
            directIndices = filters[column]?.isActive == true ? Array(rows.indices) : viewRows
        } else {
            directIndices = nil
        }

        // Small files are faster to scan inline and avoid a spinner flash.
        if rows.count <= 4_000 {
            distinctValuesTask = nil
            isLoadingDistinctValues = false
            let indices = directIndices
                ?? Self.filteredRowIndices(
                    rows: rows,
                    transformCache: currentTransforms,
                    filters: otherFilters,
                    query: query
                )
            let values = ColumnDistinctValues.compute(
                rows: rows,
                column: column,
                rowIndices: indices,
                transformedColumn: columnValues,
                checkCancellation: false
            )
            applyDistinctValues(values, generation: generation)
            return
        }

        isLoadingDistinctValues = true
        distinctValuesTask = Task.detached(priority: .utility) { [weak self] in
            let indices = directIndices
                ?? Self.filteredRowIndices(
                    rows: rows,
                    transformCache: currentTransforms,
                    filters: otherFilters,
                    query: query
                )
            guard !Task.isCancelled else { return }
            let values = ColumnDistinctValues.compute(
                rows: rows,
                column: column,
                rowIndices: indices,
                transformedColumn: columnValues
            )
            guard !Task.isCancelled else { return }
            await self?.applyDistinctValues(values, generation: generation)
        }
    }

    private func applyDistinctValues(_ values: ColumnDistinctValues, generation: Int) {
        guard generation == distinctValuesGeneration,
              distinctValuesColumn == values.column else { return }
        distinctValuesTask = nil
        isLoadingDistinctValues = false
        distinctValues = values
    }

    nonisolated private static func filteredRowIndices(
        rows: [[String]],
        transformCache: [Int: [String]],
        filters: [CompiledFilter],
        query: String
    ) -> [Int] {
        if query.isEmpty && filters.isEmpty {
            return Array(rows.indices)
        }
        var indices: [Int] = []
        indices.reserveCapacity(rows.count / 2)
        for rowIndex in rows.indices {
            if rowIndex & 0x0FFF == 0, Task.isCancelled {
                return []
            }
            if !query.isEmpty,
               !rowMatches(rowIndex, rows: rows, transformCache: transformCache, query: query) { continue }
            if !rowMatchesFilters(rowIndex, rows: rows, transformCache: transformCache, filters: filters) {
                continue
            }
            indices.append(rowIndex)
        }
        return indices
    }

    nonisolated private static func filterAndSort(
        rows: [[String]],
        columnCount: Int,
        columnTypes: [ColumnType],
        transformCache: [Int: [String]],
        filters: [CompiledFilter],
        query: String,
        sortColumn: Int?,
        ascending: Bool
    ) -> [Int] {
        var indices: [Int]

        if query.isEmpty && filters.isEmpty {
            indices = Array(rows.indices)
        } else {
            indices = []
            indices.reserveCapacity(rows.count / 2)
            for rowIndex in rows.indices {
                if rowIndex & 0x0FFF == 0, Task.isCancelled {
                    return []
                }
                if !query.isEmpty,
                   !rowMatches(rowIndex, rows: rows, transformCache: transformCache, query: query) { continue }
                if !rowMatchesFilters(rowIndex, rows: rows, transformCache: transformCache, filters: filters) {
                    continue
                }
                indices.append(rowIndex)
            }
        }

        if let column = sortColumn, column >= 0, column < columnCount {
            let type = columnTypes.indices.contains(column) ? columnTypes[column] : .text
            // Resolve each row's parsed value once. Comparing numbers, dates,
            // and booleans repeatedly through their text form is what makes
            // large sorts feel stuck.
            var keys: [RowSortKey] = []
            keys.reserveCapacity(indices.count)
            for rowIndex in indices {
                if keys.count & 0x0FFF == 0, Task.isCancelled {
                    return []
                }
                keys.append(makeSortKey(
                    row: rowIndex,
                    rows: rows,
                    transformCache: transformCache,
                    column: column,
                    type: type
                ))
            }

            // Sort positions rather than the large key structs so the sort only
            // swaps integers.
            var order = Array(indices.indices)
            order.sort { lhs, rhs in
                compareSortKeys(
                    keys[lhs],
                    keys[rhs],
                    leftIndex: indices[lhs],
                    rightIndex: indices[rhs],
                    type: type,
                    ascending: ascending
                )
            }
            let sourceIndices = indices
            indices = order.map { sourceIndices[$0] }
        }

        return indices
    }

    /// The one place that resolves a cell for the view pipeline: transformed
    /// text when the column has an active generation cache, raw text otherwise.
    nonisolated private static func cellValue(
        row rowIndex: Int,
        column: Int,
        rows: [[String]],
        transformCache: [Int: [String]]
    ) -> String {
        if let values = transformCache[column], values.indices.contains(rowIndex) {
            return values[rowIndex]
        }
        guard rows.indices.contains(rowIndex) else { return "" }
        let row = rows[rowIndex]
        return row.indices.contains(column) ? row[column] : ""
    }

    nonisolated private static func rowMatchesFilters(
        _ rowIndex: Int,
        rows: [[String]],
        transformCache: [Int: [String]],
        filters: [CompiledFilter]
    ) -> Bool {
        for filter in filters {
            let value = cellValue(
                row: rowIndex,
                column: filter.column,
                rows: rows,
                transformCache: transformCache
            )
            if !filter.matches(value) { return false }
        }
        return true
    }

    nonisolated private static func rowMatches(
        _ rowIndex: Int,
        rows: [[String]],
        transformCache: [Int: [String]],
        query: String
    ) -> Bool {
        guard rows.indices.contains(rowIndex) else { return false }
        for column in rows[rowIndex].indices {
            let value = cellValue(
                row: rowIndex,
                column: column,
                rows: rows,
                transformCache: transformCache
            )
            guard !value.isEmpty else { continue }
            if value.range(
                of: query,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: nil,
                locale: nil
            ) != nil {
                return true
            }
        }
        return false
    }

    nonisolated private static func makeSortKey(
        row rowIndex: Int,
        rows: [[String]],
        transformCache: [Int: [String]],
        column: Int,
        type: ColumnType
    ) -> RowSortKey {
        let value = cellValue(
            row: rowIndex,
            column: column,
            rows: rows,
            transformCache: transformCache
        )
        var key = RowSortKey(
            isEmpty: value.isEmpty,
            number: nil,
            date: nil,
            boolean: nil,
            text: value,
            textKey: ""
        )
        guard !value.isEmpty else { return key }

        switch type {
        case .number:
            key.number = ColumnValue.number(from: value)
        case .date:
            key.date = ColumnValue.date(from: value)
        case .boolean:
            key.boolean = ColumnValue.boolean(from: value)
        case .text:
            key.textKey = textSortKey(value)
        }
        return key
    }

    /// Case- and accent-insensitive text key with zero-padded digit runs, so
    /// comparing two keys once is enough and "item 2" still sorts before
    /// "item 10". Building it once per row avoids locale-aware string
    /// comparisons inside the sort.
    nonisolated private static func textSortKey(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased(with: .current)
        var result = ""
        result.reserveCapacity(folded.count + 8)

        var index = folded.startIndex
        while index < folded.endIndex {
            let character = folded[index]
            if character.isASCII, character.isNumber {
                var end = index
                var digits = ""
                while end < folded.endIndex,
                      folded[end].isASCII,
                      folded[end].isNumber {
                    digits.append(folded[end])
                    end = folded.index(after: end)
                }

                let significant = digits.drop(while: { $0 == "0" })
                if digits.count <= 20 {
                    result.append(String(repeating: "0", count: 20 - significant.count))
                    result.append(contentsOf: significant)
                } else {
                    result.append(digits)
                }
                index = end
            } else {
                result.append(character)
                index = folded.index(after: index)
            }
        }
        return result
    }

    nonisolated private static func compareSortKeys(
        _ left: RowSortKey,
        _ right: RowSortKey,
        leftIndex: Int,
        rightIndex: Int,
        type: ColumnType,
        ascending: Bool
    ) -> Bool {
        if left.isEmpty || right.isEmpty {
            if left.isEmpty && right.isEmpty { return leftIndex < rightIndex }
            return !left.isEmpty
        }

        var result: ComparisonResult
        switch type {
        case .number:
            if let leftNumber = left.number, let rightNumber = right.number {
                if leftNumber == rightNumber { return leftIndex < rightIndex }
                result = leftNumber < rightNumber ? .orderedAscending : .orderedDescending
            } else if left.number != nil {
                return true
            } else if right.number != nil {
                return false
            } else {
                result = left.text.localizedStandardCompare(right.text)
            }
        case .date:
            if let leftDate = left.date, let rightDate = right.date {
                if leftDate == rightDate { return leftIndex < rightIndex }
                result = leftDate < rightDate ? .orderedAscending : .orderedDescending
            } else if left.date != nil {
                return true
            } else if right.date != nil {
                return false
            } else {
                result = left.text.localizedStandardCompare(right.text)
            }
        case .boolean:
            if let leftBool = left.boolean, let rightBool = right.boolean {
                if leftBool == rightBool { return leftIndex < rightIndex }
                result = leftBool == false ? .orderedAscending : .orderedDescending
            } else if left.boolean != nil {
                return true
            } else if right.boolean != nil {
                return false
            } else {
                result = left.text.localizedStandardCompare(right.text)
            }
        case .text:
            if left.textKey == right.textKey { return leftIndex < rightIndex }
            result = left.textKey < right.textKey ? .orderedAscending : .orderedDescending
        }

        if result == .orderedSame { return leftIndex < rightIndex }
        return ascending ? result == .orderedAscending : result == .orderedDescending
    }

    // MARK: - Copying and exporting

    func copySelectedRows(includeHeaders: Bool) {
        copyRows(displayIndexes: IndexSet(viewRows.indices.filter { selection.contains(viewRows[$0]) }), includeHeaders: includeHeaders)
    }

    func copyRows(displayIndexes: IndexSet, includeHeaders: Bool) {
        guard let table else { return }
        let rows = displayIndexes.compactMap { index -> [String]? in
            guard viewRows.indices.contains(index) else { return nil }
            return projected(transformedRow(viewRows[index]))
        }
        guard !rows.isEmpty else { return }
        let text = delimitedText(
            rows: rows,
            headers: includeHeaders && table.usesHeaderRow ? projected(table.headers) : nil,
            delimiter: ","
        )
        Clipboard.copy(text)
    }

    func copyRow(sourceRow: Int, includeHeaders: Bool) {
        guard let table, table.rows.indices.contains(sourceRow) else { return }
        let text = delimitedText(
            rows: [projected(transformedRow(sourceRow))],
            headers: includeHeaders && table.usesHeaderRow ? projected(table.headers) : nil,
            delimiter: ","
        )
        Clipboard.copy(text)
    }

    func copyCell(sourceRow: Int, column: Int) {
        guard let table,
              table.rows.indices.contains(sourceRow),
              table.rows[sourceRow].indices.contains(column) else { return }
        Clipboard.copy(
            transformedValue(
                sourceRow: sourceRow,
                column: column,
                raw: table.rows[sourceRow][column]
            )
        )
    }

    func copyColumn(sourceColumn: Int, includeHeader: Bool) {
        guard let table, table.headers.indices.contains(sourceColumn) else { return }
        let values = viewRows.map { sourceRow in
            guard table.rows.indices.contains(sourceRow),
                  table.rows[sourceRow].indices.contains(sourceColumn) else { return "" }
            return transformedValue(
                sourceRow: sourceRow,
                column: sourceColumn,
                raw: table.rows[sourceRow][sourceColumn]
            )
        }
        let header = includeHeader && table.usesHeaderRow ? table.headers[sourceColumn] : nil
        let text = CSVExporter.columnText(header: header, values: values)
        guard !text.isEmpty else { return }
        Clipboard.copy(text)
    }

    /// Copies the rectangle as tab-separated rows so it pastes cleanly into a
    /// spreadsheet. Rows are display indices and columns are source indices in
    /// the grid's visible order.
    func copyRange(displayRows: ClosedRange<Int>, sourceColumns: [Int]) {
        guard let table, !sourceColumns.isEmpty else { return }
        let rows = displayRows.compactMap { displayRow -> [String]? in
            guard viewRows.indices.contains(displayRow) else { return nil }
            let sourceRow = viewRows[displayRow]
            guard table.rows.indices.contains(sourceRow) else { return nil }
            return sourceColumns.map { column in
                guard table.rows[sourceRow].indices.contains(column) else { return "" }
                return transformedValue(
                    sourceRow: sourceRow,
                    column: column,
                    raw: table.rows[sourceRow][column]
                )
            }
        }
        guard !rows.isEmpty else { return }
        Clipboard.copy(CSVExporter.tabSeparatedText(rows: rows))
    }

    func copyValue(_ value: String) {
        Clipboard.copy(value)
    }

    func persistedViewState(lastUsed: Date) -> PersistedFileViewState {
        PersistedFileViewState(
            path: fileURL?.path ?? "",
            lastUsed: lastUsed,
            hasHeaderRow: hasHeaderRow,
            delimiterMode: delimiterMode,
            typeOverrides: typeOverrides,
            filters: filters,
            transforms: transforms,
            columnLayout: columnLayout,
            sortColumn: sortColumn,
            sortAscending: sortAscending,
            frozenColumnCount: frozenColumnCount
        )
    }

    func exportData() -> CSVExportData? {
        guard let table else { return nil }
        let rows = viewRows.map { projected(transformedRow($0)) }
        return CSVExportData(
            headers: projected(table.headers),
            rows: rows,
            includesHeaderRow: table.usesHeaderRow
        )
    }

    /// A full source row with every active transform applied. The returned
    /// array still includes hidden columns; callers project it for copy/export.
    private func transformedRow(_ sourceRow: Int) -> [String] {
        guard let table, table.rows.indices.contains(sourceRow) else { return [] }
        let row = table.rows[sourceRow]
        guard transformCacheGeneration == viewGeneration, !transformCache.isEmpty else { return row }
        return row.indices.map { column in
            transformedValue(sourceRow: sourceRow, column: column, raw: row[column])
        }
    }

    /// Reduces a full row (or header list) to the columns currently visible.
    /// Copy, export, and the grid all honour column visibility.
    private func projected(_ fields: [String]) -> [String] {
        guard !hiddenColumns.isEmpty else { return fields }
        return visibleColumnIndices.map { fields.indices.contains($0) ? fields[$0] : "" }
    }

    private func delimitedText(rows: [[String]], headers: [String]?, delimiter: Character) -> String {
        var lines: [String] = []
        if let headers {
            lines.append(CSVExporter.line(for: headers, delimiter: delimiter))
        }
        for row in rows {
            lines.append(CSVExporter.line(for: row, delimiter: delimiter))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private func notifyPersistentStateChange() {
        onPersistentStateChange?()
    }

    private static func defaultHeaderSetting() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: PreferenceKey.defaultHeader) == nil {
            return true
        }
        return defaults.bool(forKey: PreferenceKey.defaultHeader)
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
