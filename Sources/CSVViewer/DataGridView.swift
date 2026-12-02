import AppKit
import SwiftUI

private struct GridCellRange: Equatable {
    var rowRange: ClosedRange<Int>
    var columns: [Int]

    func contains(row: Int, sourceColumn: Int) -> Bool {
        rowRange.contains(row) && columns.contains(sourceColumn)
    }
}

struct DataGridView: NSViewRepresentable {
    @ObservedObject var tab: FileTab
    var rowHeight: CGFloat
    var showRowNumbers: Bool
    var alternateRows: Bool
    var highlightMatches: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let container = GridContainerView(frame: .zero)

        let tableView = makeTableView(rowHeight: rowHeight)
        let pinnedTableView = makeTableView(rowHeight: rowHeight)

        let scrollView = makeScrollView(documentView: tableView, hasHorizontalScroller: true)
        let pinnedScrollView = makeScrollView(documentView: pinnedTableView, hasHorizontalScroller: false)
        pinnedScrollView.hasVerticalScroller = false
        pinnedScrollView.drawsBackground = true

        let separator = NSView(frame: .zero)
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor

        container.addSubview(scrollView)
        container.addSubview(pinnedScrollView)
        container.addSubview(separator)
        container.mainScrollView = scrollView
        container.pinnedScrollView = pinnedScrollView
        container.separatorView = separator

        context.coordinator.attach(
            tableView: tableView,
            pinnedTableView: pinnedTableView,
            scrollView: scrollView,
            pinnedScrollView: pinnedScrollView,
            container: container
        )
        container.coordinator = context.coordinator
        context.coordinator.sync(
            tab: tab,
            rowHeight: rowHeight,
            showRowNumbers: showRowNumbers,
            alternateRows: alternateRows,
            highlightMatches: highlightMatches
        )
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.sync(
            tab: tab,
            rowHeight: rowHeight,
            showRowNumbers: showRowNumbers,
            alternateRows: alternateRows,
            highlightMatches: highlightMatches
        )
    }

    private func makeTableView(rowHeight: CGFloat) -> DataTableView {
        let tableView = DataTableView(frame: .zero)
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.allowsColumnSelection = false
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.gridStyleMask = .solidHorizontalGridLineMask
        tableView.gridColor = NSColor.separatorColor.withAlphaComponent(0.28)
        tableView.backgroundColor = .controlBackgroundColor
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.rowHeight = rowHeight
        tableView.floatsGroupRows = false
        tableView.usesAutomaticRowHeights = false
        let headerView = GridHeaderView()
        headerView.frame.size.height = Coordinator.headerHeight
        headerView.owner = tableView
        tableView.headerView = headerView
        return tableView
    }

    private func makeScrollView(documentView: NSView, hasHorizontalScroller: Bool) -> NSScrollView {
        let scrollView = NSScrollView(frame: .zero)
        scrollView.documentView = documentView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = hasHorizontalScroller
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .controlBackgroundColor
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        return scrollView
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private struct ColumnSignature: Equatable {
            var tabID: UUID
            var headers: [String]
            var types: [ColumnType]
            var columnOrder: [Int]
            var hiddenColumns: Set<Int>
            var frozenColumnCount: Int
            var filters: [Int: ColumnFilter]
            var transforms: [Int: ColumnTransform]
        }

        private struct GridConfig: Equatable {
            var rowHeight: CGFloat
            var showRowNumbers: Bool
            var alternateRows: Bool
            var highlightMatches: Bool
            var query: String
            var transforms: [Int: ColumnTransform]
        }

        private weak var tableView: DataTableView?
        private weak var pinnedTableView: DataTableView?
        private weak var scrollView: NSScrollView?
        private weak var pinnedScrollView: NSScrollView?
        private weak var container: GridContainerView?
        private weak var tab: FileTab?

        private var lastSyncedTabID: UUID?
        private var scrollObserver: NSObjectProtocol?

        var pinnedWidth: CGFloat { currentPinnedWidth() }

        static let headerHeight: CGFloat = 32

        private var columnSignature: ColumnSignature?
        private var lastRevision = -1
        private var lastAppendRevision = -1
        private var lastResetToken = -1
        private var lastRevealToken = -1
        private var lastColumnFitRequest = 0
        private var lastConfig = GridConfig(
            rowHeight: 0,
            showRowNumbers: true,
            alternateRows: true,
            highlightMatches: true,
            query: "",
            transforms: [:]
        )
        private var isSyncingSelection = false
        private var isSyncingSortDescriptors = false
        private var isRebuildingColumns = false

        private let dataCellIdentifier = NSUserInterfaceItemIdentifier("DataCell")
        private let rowNumberCellIdentifier = NSUserInterfaceItemIdentifier("RowNumberCell")
        private let rowNumberColumnIdentifier = NSUserInterfaceItemIdentifier("row")

        private let dataFont = NSFont.systemFont(ofSize: 12.5)
        private let numericFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        private let rowNumberFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        private let headerFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

        fileprivate func attach(
            tableView: DataTableView,
            pinnedTableView: DataTableView,
            scrollView: NSScrollView,
            pinnedScrollView: NSScrollView,
            container: GridContainerView
        ) {            self.tableView = tableView
            self.pinnedTableView = pinnedTableView
            self.scrollView = scrollView
            self.pinnedScrollView = pinnedScrollView
            self.container = container
            tableView.dataSource = self
            tableView.delegate = self
            pinnedTableView.dataSource = self
            pinnedTableView.delegate = self
            // The pinned table is decoration: the main table owns selection,
            // copy, sorting, and the context menu.
            pinnedTableView.mainTable = tableView

            tableView.onCopyRows = { [weak self] indexes in
                self?.copyRows(at: indexes, includeHeaders: false)
            }
            tableView.onCopyRowsWithHeaders = { [weak self] indexes in
                self?.copyRows(at: indexes, includeHeaders: true)
            }
            tableView.onCopyCell = { [weak self] row, column in
                self?.copyCell(viewRow: row, sourceColumn: column)
            }
            tableView.onFilterByValue = { [weak self] row, column in
                self?.tab?.filterByValue(displayRow: row, column: column)
            }
            for target in [tableView, pinnedTableView] {
                target.onCopyColumn = { [weak self] column, includeHeader in
                    self?.tab?.copyColumn(sourceColumn: column, includeHeader: includeHeader)
                }
            }
            tableView.onCopyRange = { [weak self] range in
                self?.tab?.copyRange(displayRows: range.rowRange, sourceColumns: range.columns)
            }

            // Keep both tables locked to the same vertical scroll position so
            // pinned cells stay aligned with their row in the main grid.
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.container?.layoutPinned()
                }
            }
        }

        deinit {
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
            }
        }

        func sync(tab: FileTab, rowHeight: CGFloat, showRowNumbers: Bool, alternateRows: Bool, highlightMatches: Bool) {
            guard let tableView else { return }
            self.tab = tab
            tableView.offersCopyWithHeaders = tab.table?.usesHeaderRow ?? false
            pinnedTableView?.offersCopyWithHeaders = tab.table?.usesHeaderRow ?? false

            let query = tab.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let config = GridConfig(
                rowHeight: rowHeight,
                showRowNumbers: showRowNumbers,
                alternateRows: alternateRows,
                highlightMatches: highlightMatches,
                query: query,
                transforms: tab.transforms
            )
            let configChanged = config != lastConfig
            // Make the new query visible to cells before any reload below.
            lastConfig = config

            let signature = ColumnSignature(
                tabID: tab.id,
                headers: tab.table?.headers ?? [],
                // Keep the signature stable while a file streams. Partial
                // detected types change during sampling and rebuilding every
                // column for each change makes scrolling stutter. Final types
                // arrive with the summary and rebuild once.
                types: tab.columnTypes,
                columnOrder: tab.columnOrder,
                hiddenColumns: tab.hiddenColumns,
                frozenColumnCount: tab.frozenColumnCount,
                filters: tab.filters,
                transforms: tab.transforms
            )

            let tabChanged = lastSyncedTabID != tab.id
            let shouldRebuild = tabChanged || columnSignature != signature
            if shouldRebuild {
                rebuildColumns(for: tab)
            }

            for target in [tableView, pinnedTableView].compactMap({ $0 }) {
                if let header = target.headerView, header.frame.height != Self.headerHeight {
                    header.frame.size.height = Self.headerHeight
                }
            }

            if tabColumnFitNeedsApplying(tab: tab, tabChanged: tabChanged) {
                let requestedColumn = tab.columnFitColumn
                // Defer the width writes so we never publish layout changes
                // while SwiftUI is inside updateNSView.
                Task { @MainActor [weak self, weak tab] in
                    guard let self, let tab, self.tab === tab else { return }
                    self.fitColumnsToContent(requestedColumn, for: tab)
                }
            }

            if configChanged {
                for target in [tableView, pinnedTableView].compactMap({ $0 }) {
                    target.rowHeight = config.rowHeight
                    target.usesAlternatingRowBackgroundColors = config.alternateRows
                    if let rowColumn = target.tableColumn(withIdentifier: rowNumberColumnIdentifier) {
                        rowColumn.isHidden = !config.showRowNumbers
                    }
                }
            }

            let dataChanged = tabChanged || tab.revision != lastRevision
            let appendedRows = !tabChanged && tab.appendedRowRevision != lastAppendRevision
            if dataChanged || configChanged {
                if tabChanged || dataChanged {
                    tableView.clearCellRange()
                }
                isSyncingSelection = true
                tableView.reloadData()
                pinnedTableView?.reloadData()
                isSyncingSelection = false
            } else if appendedRows {
                // Streaming only appends rows; existing cells are unchanged.
                // Updating the count avoids reloading visible rows and keeps
                // scrolling smooth while the file is still being scanned.
                tableView.noteNumberOfRowsChanged()
                pinnedTableView?.noteNumberOfRowsChanged()
            }

            syncSortDescriptors(for: tab)
            syncSelection(for: tab)

            if tabChanged {
                lastRevealToken = tab.selectionRevealToken
            } else if tab.selectionRevealToken != lastRevealToken {
                lastRevealToken = tab.selectionRevealToken
                revealSelection(for: tab)
            }

            if tabChanged || tab.viewResetToken != lastResetToken {
                scrollToTop(resetHorizontal: tabChanged)
            }

            container?.layoutPinned()

            lastRevision = tab.revision
            lastAppendRevision = tab.appendedRowRevision
            lastResetToken = tab.viewResetToken
            lastSyncedTabID = tab.id
            columnSignature = signature
        }

        // MARK: - Columns

        private func rebuildColumns(for tab: FileTab) {
            guard let tableView, let pinnedTableView, let container else { return }
            tableView.clearCellRange()
            isRebuildingColumns = true
            isSyncingSortDescriptors = true
            for column in tableView.tableColumns {
                tableView.removeTableColumn(column)
            }
            for column in pinnedTableView.tableColumns {
                pinnedTableView.removeTableColumn(column)
            }

            // The row-number column belongs to the leading strip when columns
            // are pinned so numbering stays visible while scrolling right.
            let leadingRowNumbers = tab.frozenColumnCount > 0
            if leadingRowNumbers {
                pinnedTableView.addTableColumn(makeRowNumberColumn())
            } else {
                tableView.addTableColumn(makeRowNumberColumn())
            }

            guard let table = tab.table else {
                tableView.sortDescriptors = []
                isSyncingSortDescriptors = false
                isRebuildingColumns = false
                tableView.reloadData()
                pinnedTableView.reloadData()
                return
            }

            let pinnedColumns = Set(tab.visibleColumnIndices.prefix(tab.frozenColumnCount))

            for index in tab.visibleColumnIndices {
                let header = table.headers[index]
                let identifier = NSUserInterfaceItemIdentifier("col-\(index)")
                let type = tab.type(forColumn: index)
                let numeric = type == .number

                let column = NSTableColumn(identifier: identifier)
                column.headerCell = makeHeaderCell(
                    title: header,
                    alignment: numeric ? .right : .left,
                    font: headerFont,
                    lineBreakMode: .byTruncatingTail
                )
                column.title = header
                let filterNote = tab.filter(forColumn: index)?.isActive == true ? "\nFiltered" : ""
                let transformNote = tab.isTransformActive(column: index) ? "\nTransformed" : ""
                column.headerToolTip = "\(header)\nColumn \(index + 1) · \(type.displayName)\(filterNote)\(transformNote)"

                let savedWidth = tab.savedColumnWidths[identifier.rawValue]
                let width = savedWidth ?? suggestedWidth(
                    header: header,
                    column: index,
                    table: table,
                    numeric: numeric,
                    tab: tab
                )
                column.width = width
                column.minWidth = numeric ? 72 : 64
                column.maxWidth = 1_200
                column.resizingMask = .userResizingMask
                column.sortDescriptorPrototype = NSSortDescriptor(key: identifier.rawValue, ascending: true)

                if pinnedColumns.contains(index) {
                    // Pinned columns live only in the leading table.
                    pinnedTableView.addTableColumn(column)
                } else {
                    tableView.addTableColumn(column)
                }
            }

            tableView.sortDescriptors = []
            pinnedTableView.sortDescriptors = []
            isSyncingSortDescriptors = false
            isRebuildingColumns = false

            for target in [tableView, pinnedTableView] {
                target.onSetColumnHidden = { [weak self] column, hidden in
                    self?.tab?.setColumn(column, hidden: hidden)
                }
                target.onShowAllColumns = { [weak self] in
                    self?.tab?.showAllColumns()
                }
                target.onSetColumnFrozen = { [weak self] column, frozen in
                    guard let tab = self?.tab else { return }
                    if frozen {
                        tab.freezeThroughColumn(column)
                    } else {
                        tab.unfreezeColumns()
                    }
                }
                target.onUnfreezeAllColumns = { [weak self] in
                    self?.tab?.unfreezeColumns()
                }
                target.onFitColumnToContent = { [weak self] column in
                    self?.tab?.fitColumnsToContent(column: column)
                }
                target.hiddenFieldNames = table.headers.indices
                    .filter { tab.hiddenColumns.contains($0) }
                    .map { table.headers[$0] }
                target.frozenColumns = pinnedColumns
                target.totalVisibleColumnCount = tab.visibleColumnIndices.count
                target.lastVisibleColumn = tab.visibleColumnIndices.last
                target.frozenFieldNames = pinnedColumns
                    .sorted()
                    .map { table.headers[$0] }
                target.headerTitles = Dictionary(
                    uniqueKeysWithValues: table.headers.enumerated().map { ($0.offset, $0.element) }
                )
                target.reloadData()
            }
            container.layoutPinned()
        }

        private func tabColumnFitNeedsApplying(tab: FileTab, tabChanged: Bool) -> Bool {
            if tabChanged {
                lastColumnFitRequest = tab.columnFitRequest
                return false
            }
            guard tab.columnFitRequest != lastColumnFitRequest else { return false }
            lastColumnFitRequest = tab.columnFitRequest
            return true
        }

        /// Resizes one column (or every visible column when `sourceColumn` is
        /// nil) to the width suggested by its sampled content.
        private func fitColumnsToContent(_ sourceColumn: Int?, for tab: FileTab) {
            guard let table = tab.table else { return }
            let requested = sourceColumn.map { Set([$0]) } ?? Set(tab.visibleColumnIndices)
            var widths = tab.savedColumnWidths

            for target in [tableView, pinnedTableView].compactMap({ $0 }) {
                for column in target.tableColumns {
                    guard let source = columnIndex(from: column.identifier),
                          requested.contains(source),
                          table.headers.indices.contains(source) else { continue }
                    let numeric = tab.type(forColumn: source) == .number
                    let width = suggestedWidth(
                        header: table.headers[source],
                        column: source,
                        table: table,
                        numeric: numeric,
                        tab: tab
                    )
                    column.width = width
                    widths[column.identifier.rawValue] = width
                }
            }

            tab.savedColumnWidths = widths
            container?.layoutPinned()
        }

        /// Width of the leading strip, or 0 when nothing is pinned.
        private func currentPinnedWidth() -> CGFloat {
            guard let pinnedTableView else { return 0 }
            let visible = pinnedTableView.tableColumns.filter { !$0.isHidden }
            guard visible.contains(where: { $0.identifier.rawValue.hasPrefix("col-") }) else { return 0 }
            return visible.reduce(0) { $0 + $1.width }
        }

        private func makeRowNumberColumn() -> NSTableColumn {
            let rowColumn = NSTableColumn(identifier: rowNumberColumnIdentifier)
            rowColumn.title = "#"
            rowColumn.width = 58
            rowColumn.minWidth = 48
            rowColumn.maxWidth = 90
            rowColumn.resizingMask = []
            rowColumn.headerCell = makeHeaderCell(
                title: "#",
                alignment: .right,
                font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            )
            rowColumn.headerToolTip = "Row number in the current view"
            return rowColumn
        }

        private func makeHeaderCell(
            title: String,
            alignment: NSTextAlignment,
            font: NSFont,
            lineBreakMode: NSLineBreakMode = .byTruncatingTail
        ) -> NSTableHeaderCell {
            let cell = PaddedTableHeaderCell(textCell: title)
            cell.alignment = alignment
            cell.font = font
            cell.lineBreakMode = lineBreakMode
            cell.horizontalPadding = 8
            return cell
        }

        private func suggestedWidth(
            header: String,
            column: Int,
            table: ParsedCSV,
            numeric: Bool,
            tab: FileTab
        ) -> CGFloat {
            let headerWidth = textWidth(String(header.prefix(100)), font: headerFont)
            var sampleWidth: CGFloat = 0
            let step = max(1, table.rows.count / 80)
            var index = 0
            while index < table.rows.count {
                let row = table.rows[index]
                if column < row.count {
                    let value = tab.transformedValue(sourceRow: index, column: column, raw: row[column])
                    if !value.isEmpty {
                        sampleWidth = max(sampleWidth, textWidth(String(value.prefix(90)), font: numeric ? numericFont : dataFont))
                    }
                }
                index += step
            }
            let contentWidth = max(headerWidth + 28, sampleWidth + 22)
            let minimum: CGFloat = numeric ? 88 : 96
            return min(max(contentWidth, minimum), 360)
        }

        private func textWidth(_ text: String, font: NSFont) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }

        private func scrollToTop(resetHorizontal: Bool) {
            for target in [scrollView, pinnedScrollView].compactMap({ $0 }) {
                let currentX = target.contentView.bounds.origin.x
                let point = NSPoint(x: resetHorizontal ? 0 : currentX, y: 0)
                target.contentView.scroll(to: point)
                target.reflectScrolledClipView(target.contentView)
            }
        }

        private func revealSelection(for tab: FileTab) {
            guard let row = tab.selectedDisplayRow else { return }
            tableView?.scrollRowToVisible(row)
            pinnedTableView?.scrollRowToVisible(row)
        }

        // MARK: - Sorting

        private func syncSortDescriptors(for tab: FileTab) {
            guard let tableView, !isRebuildingColumns else { return }

            var desired: [NSSortDescriptor] = []
            if let column = tab.sortColumn, column >= 0, column < tab.columnCount {
                desired = [NSSortDescriptor(key: "col-\(column)", ascending: tab.sortAscending)]
            }

            func matches(_ descriptors: [NSSortDescriptor]) -> Bool {
                if descriptors.count != desired.count { return false }
                guard let live = descriptors.first, let wanted = desired.first else { return true }
                return live.key == wanted.key && live.ascending == wanted.ascending
            }

            let mainMatches = matches(tableView.sortDescriptors)
            let pinnedMatches = matches(pinnedTableView?.sortDescriptors ?? [])
            guard !(mainMatches && pinnedMatches) else { return }
            isSyncingSortDescriptors = true
            if !mainMatches {
                tableView.sortDescriptors = desired
            }
            if !pinnedMatches {
                pinnedTableView?.sortDescriptors = desired
            }
            isSyncingSortDescriptors = false
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isSyncingSortDescriptors, !isRebuildingColumns, let tab else { return }
            guard let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key,
                  key.hasPrefix("col-"),
                  let column = Int(key.dropFirst(4)) else {
                tab.clearSort()
                return
            }
            tab.setSort(column: column, ascending: descriptor.ascending)
        }

        // MARK: - Data source

        func numberOfRows(in tableView: NSTableView) -> Int {
            tab?.viewRows.count ?? 0
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let tab, let table = tab.table,
                  tab.viewRows.indices.contains(row) else { return nil }

            let isRowNumber = tableColumn.identifier == rowNumberColumnIdentifier
            let rowSelected = (self.tableView?.selectedRowIndexes.contains(row) ?? false)
            let reuseIdentifier = isRowNumber ? rowNumberCellIdentifier : dataCellIdentifier
            let cell = (tableView.makeView(withIdentifier: reuseIdentifier, owner: self) as? GridCellView)
                ?? GridCellView(reuseIdentifier: reuseIdentifier)

            if isRowNumber {
                cell.configure(
                    text: String(row + 1),
                    font: rowNumberFont,
                    alignment: .right,
                    isRowNumber: true,
                    selected: rowSelected,
                    query: "",
                    highlight: false,
                    toolTipText: nil
                )
                cell.setRangeSelected(false)
                return cell
            }

            guard let column = columnIndex(from: tableColumn.identifier),
                  column < table.headers.count else { return nil }
            let sourceRow = tab.viewRows[row]
            guard table.rows.indices.contains(sourceRow), column < table.rows[sourceRow].count else { return nil }
            let raw = table.rows[sourceRow][column]
            let value = tab.transformedValue(sourceRow: sourceRow, column: column, raw: raw)
            let type = tab.type(forColumn: column)
            let numeric = type == .number
            let display = GridCellView.flattened(value)
            let toolTip = value.isEmpty ? nil : String(value.prefix(1_200))

            cell.configure(
                text: display,
                font: numeric ? numericFont : dataFont,
                alignment: numeric ? .right : .left,
                isRowNumber: false,
                selected: rowSelected,
                query: lastConfig.query,
                highlight: lastConfig.highlightMatches,
                toolTipText: toolTip
            )
            cell.setRangeSelected(
                (tableView as? DataTableView)?.isInCellRange(row: row, sourceColumn: column) == true
            )
            return cell
        }

        private func columnIndex(from identifier: NSUserInterfaceItemIdentifier) -> Int? {
            let raw = identifier.rawValue
            guard raw.hasPrefix("col-") else { return nil }
            return Int(raw.dropFirst(4))
        }

        // MARK: - Selection

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tab, let tableView else { return }
            if let changed = notification.object as? DataTableView, changed !== tableView {
                isSyncingSelection = true
                tableView.selectRowIndexes(changed.selectedRowIndexes, byExtendingSelection: false)
                isSyncingSelection = false
            }
            var selection = Set<Int>()
            for viewRow in tableView.selectedRowIndexes where tab.viewRows.indices.contains(viewRow) {
                selection.insert(tab.viewRows[viewRow])
            }
            if selection != tab.selection {
                tab.selection = selection
            }
            updateVisibleSelectionStyles()
        }

        private func syncSelection(for tab: FileTab) {
            guard let tableView else { return }
            var indexes = IndexSet()
            if !tab.selection.isEmpty {
                var remaining = tab.selection.count
                for (viewRow, sourceRow) in tab.viewRows.enumerated() where tab.selection.contains(sourceRow) {
                    indexes.insert(viewRow)
                    remaining -= 1
                    if remaining == 0 { break }
                }
            }
            guard indexes != tableView.selectedRowIndexes else { return }
            tableView.clearCellRange()
            isSyncingSelection = true
            tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            pinnedTableView?.selectRowIndexes(indexes, byExtendingSelection: false)
            isSyncingSelection = false
            updateVisibleSelectionStyles()
        }

        /// Repaints the visible cells of both tables so selection styling and
        /// highlighting stay in step.
        private func updateVisibleSelectionStyles() {
            guard let tableView else { return }
            for target in [tableView, pinnedTableView].compactMap({ $0 }) {
                let rows = target.rows(in: target.visibleRect)
                guard rows.location != NSNotFound, rows.length > 0 else { continue }
                for row in rows.location..<(rows.location + rows.length) {
                    let isSelected = tableView.selectedRowIndexes.contains(row)
                    for column in 0..<target.numberOfColumns {
                        (target.view(atColumn: column, row: row, makeIfNecessary: false) as? GridCellView)?
                            .setSelected(isSelected)
                    }
                }
            }
        }

        // MARK: - Copying

        private func copyRows(at displayIndexes: IndexSet, includeHeaders: Bool) {
            tab?.copyRows(displayIndexes: displayIndexes, includeHeaders: includeHeaders)
        }

        private func copyCell(viewRow: Int, sourceColumn: Int) {
            guard let tab, tab.viewRows.indices.contains(viewRow) else { return }
            tab.copyCell(sourceRow: tab.viewRows[viewRow], column: sourceColumn)
        }

        // MARK: - Column ordering and resizing

        func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
            guard tableView.tableColumns.indices.contains(columnIndex),
                  tableView.tableColumns.indices.contains(newColumnIndex) else { return false }
            // The row-number column is structural; leave it pinned to the left.
            return tableView.tableColumns[columnIndex].identifier.rawValue.hasPrefix("col-")
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            guard !isRebuildingColumns, let tab,
                  let tableView, let pinnedTableView else { return }
            let pinnedSources = pinnedTableView.tableColumns.compactMap {
                columnIndex(from: $0.identifier)
            }
            let mainSources = tableView.tableColumns.compactMap {
                columnIndex(from: $0.identifier)
            }
            tab.setVisibleColumnOrder(pinnedSources + mainSources)
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard let tab, let tableView else { return }
            var widths = tab.savedColumnWidths
            for column in tableView.tableColumns {
                widths[column.identifier.rawValue] = column.width
            }
            for column in pinnedTableView?.tableColumns ?? [] {
                widths[column.identifier.rawValue] = column.width
            }
            tab.savedColumnWidths = widths
            container?.needsLayout = true
            container?.layoutPinned()
        }
    }
}

@MainActor
private final class PaddedTableHeaderCell: NSTableHeaderCell {
    var horizontalPadding: CGFloat = 8

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame.insetBy(dx: horizontalPadding, dy: 0), in: controlView)
    }
}

@MainActor
private final class GridCellView: NSTableCellView {
    private let valueLabel = NSTextField(labelWithString: "")
    private var displayText = ""
    private var baseFont = NSFont.systemFont(ofSize: 12.5)
    private var isRowNumberCell = false
    private var isSelectedRow = false
    private var isRangeSelected = false
    private var searchQuery = ""
    private var highlightsMatches = false

    init(reuseIdentifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = reuseIdentifier
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        valueLabel.cell?.truncatesLastVisibleLine = true
        valueLabel.cell?.wraps = false
        valueLabel.cell?.isScrollable = false
        valueLabel.refusesFirstResponder = true
        addSubview(valueLabel)
        textField = valueLabel

        NSLayoutConstraint.activate([
            valueLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            updateAppearance()
        }
    }

    func configure(
        text: String,
        font: NSFont,
        alignment: NSTextAlignment,
        isRowNumber: Bool,
        selected: Bool,
        query: String,
        highlight: Bool,
        toolTipText: String?
    ) {
        displayText = text
        baseFont = font
        isRowNumberCell = isRowNumber
        isSelectedRow = selected
        searchQuery = query
        highlightsMatches = highlight
        valueLabel.alignment = alignment
        toolTip = toolTipText
        updateAppearance()
    }

    func setSelected(_ selected: Bool) {
        guard isSelectedRow != selected else { return }
        isSelectedRow = selected
        updateAppearance()
    }

    func setRangeSelected(_ selected: Bool) {
        guard isRangeSelected != selected else { return }
        isRangeSelected = selected
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isRangeSelected {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.22).setFill()
            dirtyRect.fill()
        }
        super.draw(dirtyRect)
    }

    private func updateAppearance() {
        let emphasized = isSelectedRow || backgroundStyle == .emphasized
        let textColor: NSColor
        if emphasized {
            textColor = .alternateSelectedControlTextColor
        } else {
            textColor = isRowNumberCell ? .secondaryLabelColor : .labelColor
        }

        let attributed = NSMutableAttributedString(
            string: displayText,
            attributes: [
                .font: baseFont,
                .foregroundColor: textColor
            ]
        )

        if highlightsMatches, !searchQuery.isEmpty, !displayText.isEmpty {
            let highlightColor = emphasized
                ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.22)
                : NSColor.systemYellow.withAlphaComponent(0.35)
            var searchStart = displayText.startIndex
            while searchStart < displayText.endIndex,
                  let range = displayText.range(
                    of: searchQuery,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchStart..<displayText.endIndex
                  ) {
                attributed.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(range, in: displayText))
                if range.isEmpty { break }
                searchStart = range.upperBound
            }
        }

        valueLabel.attributedStringValue = attributed
    }

    static func flattened(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        var result = value
        if result.contains("\r\n") {
            result = result.replacingOccurrences(of: "\r\n", with: " ⏎ ")
        }
        if result.contains("\n") {
            result = result.replacingOccurrences(of: "\n", with: " ⏎ ")
        }
        if result.contains("\r") {
            result = result.replacingOccurrences(of: "\r", with: " ⏎ ")
        }
        if result.contains("\t") {
            result = result.replacingOccurrences(of: "\t", with: "  ")
        }
        if result.count > 400 {
            result = String(result.prefix(400)) + "…"
        }
        return result
    }
}

@MainActor
private final class GridHeaderView: NSTableHeaderView {
    weak var owner: DataTableView?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let owner else { return nil }
        return owner.headerMenu(forColumn: column(at: point))
    }
}

@MainActor
private final class GridContainerView: NSView {
    weak var mainScrollView: NSScrollView?
    weak var pinnedScrollView: NSScrollView?
    weak var separatorView: NSView?
    weak var coordinator: DataGridView.Coordinator?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        layoutPinned()
    }

    /// Sizes and positions the leading strip over the main scroll view and
    /// keeps both tables vertically in step.
    func layoutPinned() {
        guard let mainScrollView, let pinnedScrollView, let separatorView else { return }
        let bounds = self.bounds
        let pinnedWidth = coordinator?.pinnedWidth ?? 0

        pinnedScrollView.isHidden = pinnedWidth <= 0
        separatorView.isHidden = pinnedWidth <= 0
        guard pinnedWidth > 0 else {
            mainScrollView.frame = bounds
            return
        }

        // The pinned strip sits to the left; the main table keeps the rest of
        // the width, so its horizontal scrolling never reaches under it.
        let strip = min(pinnedWidth, max(0, bounds.width - 160))
        pinnedScrollView.frame = NSRect(x: 0, y: 0, width: strip, height: bounds.height)
        separatorView.frame = NSRect(x: strip, y: 0, width: 1, height: bounds.height)
        mainScrollView.frame = NSRect(x: strip + 1, y: 0, width: max(0, bounds.width - strip - 1), height: bounds.height)

        // Match vertical offset so pinned rows line up with scrolled rows.
        let targetY = mainScrollView.contentView.bounds.origin.y
        let currentY = pinnedScrollView.contentView.bounds.origin.y
        if abs(targetY - currentY) > 0.25 {
            pinnedScrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            pinnedScrollView.reflectScrolledClipView(pinnedScrollView.contentView)
        }
    }
}

@MainActor
private final class DataTableView: NSTableView {
    var onCopyRows: ((IndexSet) -> Void)?
    var onCopyRowsWithHeaders: ((IndexSet) -> Void)?
    var onCopyCell: ((Int, Int) -> Void)?
    var onFilterByValue: ((Int, Int) -> Void)?
    var onCopyColumn: ((Int, Bool) -> Void)?
    var onCopyRange: ((GridCellRange) -> Void)?
    var onSetColumnHidden: ((Int, Bool) -> Void)?
    var onShowAllColumns: (() -> Void)?
    var onSetColumnFrozen: ((Int, Bool) -> Void)?
    var onUnfreezeAllColumns: (() -> Void)?
    var onFitColumnToContent: ((Int) -> Void)?
    var hiddenFieldNames: [String] = []
    var frozenFieldNames: [String] = []
    var frozenColumns: Set<Int> = []
    var headerTitles: [Int: String] = [:]
    var totalVisibleColumnCount = 0
    var lastVisibleColumn: Int?
    var offersCopyWithHeaders = false

    private var contextRow = -1
    private var contextSourceColumn = -1
    private var rangeAnchor: (row: Int, sourceColumn: Int)?
    private var cellRange: GridCellRange?

    /// Sorting, selection, copying, and the context menu belong to the main
    /// table; the pinned table forwards them so both feel like one grid.
    weak var mainTable: DataTableView?

    // MARK: Pinned strip forwarding

    override func mouseDown(with event: NSEvent) {
        guard let mainTable, mainTable !== self else {
            handleCellMouseDown(event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        // Header clicks stay local so the pinned table can sort its own columns.
        if row(at: point) < 0 {
            super.mouseDown(with: event)
            return
        }
        mainTable.forwardClick(event)
    }

    /// Shift-click extends a rectangular cell range from the previous anchor.
    private func handleCellMouseDown(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let clickedColumn = column(at: point)
        guard clickedRow >= 0,
              tableColumns.indices.contains(clickedColumn),
              let sourceColumn = columnIndex(of: tableColumns[clickedColumn]) else {
            clearCellRange()
            super.mouseDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .shift, let anchor = rangeAnchor {
            let visibleSources = tableColumns.compactMap { columnIndex(of: $0) }
            guard let anchorPosition = visibleSources.firstIndex(of: anchor.sourceColumn),
                  let clickedPosition = visibleSources.firstIndex(of: sourceColumn) else {
                super.mouseDown(with: event)
                return
            }
            let rowRange = min(anchor.row, clickedRow)...max(anchor.row, clickedRow)
            let columnRange = min(anchorPosition, clickedPosition)...max(anchorPosition, clickedPosition)
            setCellRange(GridCellRange(rowRange: rowRange, columns: Array(visibleSources[columnRange])))
            selectRowIndexes(IndexSet(integersIn: rowRange), byExtendingSelection: false)
            window?.makeFirstResponder(self)
            return
        }

        clearCellRange()
        rangeAnchor = (clickedRow, sourceColumn)
        super.mouseDown(with: event)
    }

    func clearCellRange() {
        rangeAnchor = nil
        setCellRange(nil)
    }

    private func setCellRange(_ range: GridCellRange?) {
        guard cellRange != range else { return }
        cellRange = range
        updateRangeHighlights()
    }

    func isInCellRange(row: Int, sourceColumn: Int) -> Bool {
        mainTable == nil && cellRange?.contains(row: row, sourceColumn: sourceColumn) == true
    }

    private func updateRangeHighlights() {
        let rows = rows(in: visibleRect)
        guard rows.location != NSNotFound, rows.length > 0 else { return }
        for row in rows.location..<(rows.location + rows.length) {
            for viewColumn in 0..<numberOfColumns {
                guard let sourceColumn = columnIndex(of: tableColumns[viewColumn]) else { continue }
                let selected = cellRange?.contains(row: row, sourceColumn: sourceColumn) == true
                (view(atColumn: viewColumn, row: row, makeIfNecessary: false) as? GridCellView)?
                    .setRangeSelected(selected)
            }
        }
    }

    fileprivate func pinnedMenu(for event: NSEvent) -> NSMenu? {
        guard let mainTable, mainTable !== self else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let clickedColumn = column(at: point)
        let sourceColumn = tableColumns.indices.contains(clickedColumn)
            ? columnIndex(of: tableColumns[clickedColumn])
            : nil
        return mainTable.rowMenu(clickedRow: clickedRow, point: nil, sourceColumn: sourceColumn)
    }

    /// Replays a click from the pinned strip on the main table, so row
    /// selection, drag-selection, and keyboard focus behave as one grid.
    fileprivate func forwardClick(_ event: NSEvent) {
        let clickedRow = row(at: convert(event.locationInWindow, from: nil))
        guard clickedRow >= 0 else { return }
        clearCellRange()
        if !selectedRowIndexes.contains(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if cellRange != nil {
            switch event.keyCode {
            case 123, 124, 125, 126, 115, 119, 116, 121:
                clearCellRange()
            default:
                break
            }
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            if let cellRange {
                onCopyRange?(cellRange)
            } else if !selectedRowIndexes.isEmpty {
                onCopyRows?(selectedRowIndexes)
            }
            return
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "c" {
            if !selectedRowIndexes.isEmpty {
                onCopyRowsWithHeaders?(selectedRowIndexes)
            }
            return
        }
        super.keyDown(with: event)
    }

    @objc func copy(_ sender: Any?) {
        if let cellRange {
            onCopyRange?(cellRange)
        } else if !selectedRowIndexes.isEmpty {
            onCopyRows?(selectedRowIndexes)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard mainTable == nil else { return pinnedMenu(for: event) }
        let point = convert(event.locationInWindow, from: nil)
        return rowMenu(clickedRow: row(at: point), point: point)
    }

    fileprivate func rowMenu(atRow clickedRow: Int) -> NSMenu? {
        rowMenu(clickedRow: clickedRow, point: nil)
    }

    private func rowMenu(clickedRow: Int, point: NSPoint?, sourceColumn explicitSourceColumn: Int? = nil) -> NSMenu? {
        guard clickedRow >= 0 else { return nil }

        let clickedColumn = point.map { column(at: $0) }
            ?? explicitSourceColumn.flatMap { source in
                tableColumns.firstIndex { columnIndex(of: $0) == source }
            }
            ?? column(atRow: clickedRow)
        let sourceColumn = explicitSourceColumn
            ?? (tableColumns.indices.contains(clickedColumn) ? columnIndex(of: tableColumns[clickedColumn]) : nil)
        if let cellRange {
            let insideRange = sourceColumn.map {
                cellRange.contains(row: clickedRow, sourceColumn: $0)
            } ?? false
            if !insideRange {
                clearCellRange()
            }
        }
        if !selectedRowIndexes.contains(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }
        contextRow = clickedRow
        contextSourceColumn = sourceColumn ?? -1

        let selectedCount = selectedRowIndexes.count
        let menu = NSMenu()
        menu.autoenablesItems = false

        let copyTitle = selectedCount > 1 ? "Copy \(selectedCount) Rows" : "Copy Row"
        let copyItem = NSMenuItem(title: copyTitle, action: #selector(copyRowsFromMenu(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selectedCount > 0
        menu.addItem(copyItem)

        let withHeadersTitle = selectedCount > 1 ? "Copy Rows with Headers" : "Copy Row with Headers"
        if offersCopyWithHeaders {
            let withHeadersItem = NSMenuItem(title: withHeadersTitle, action: #selector(copyRowsWithHeadersFromMenu(_:)), keyEquivalent: "")
            withHeadersItem.target = self
            withHeadersItem.isEnabled = selectedCount > 0
            menu.addItem(withHeadersItem)
        }

        if let sourceColumn {
            menu.addItem(.separator())

            if let cellRange,
               cellRange.rowRange.contains(clickedRow),
               cellRange.columns.contains(sourceColumn) {
                let rangeItem = NSMenuItem(
                    title: "Copy Range (\(cellRange.rowRange.count) × \(cellRange.columns.count))",
                    action: #selector(copyRangeFromMenu(_:)),
                    keyEquivalent: ""
                )
                rangeItem.target = self
                rangeItem.isEnabled = true
                menu.addItem(rangeItem)
            }

            let cellItem = NSMenuItem(title: "Copy Cell", action: #selector(copyCellFromMenu(_:)), keyEquivalent: "")
            cellItem.target = self
            cellItem.isEnabled = true
            menu.addItem(cellItem)

            let filterItem = NSMenuItem(
                title: "Filter by This Value",
                action: #selector(filterByValueFromMenu(_:)),
                keyEquivalent: ""
            )
            filterItem.target = self
            filterItem.isEnabled = true
            menu.addItem(filterItem)

            let columnItem = NSMenuItem(
                title: "Copy \"\(title(forSourceColumn: sourceColumn))\" Column",
                action: #selector(copyColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            columnItem.target = self
            columnItem.representedObject = sourceColumn
            columnItem.isEnabled = true
            menu.addItem(columnItem)

            if offersCopyWithHeaders {
                let columnWithHeaderItem = NSMenuItem(
                    title: "Copy \"\(title(forSourceColumn: sourceColumn))\" Column with Header",
                    action: #selector(copyColumnWithHeaderFromMenu(_:)),
                    keyEquivalent: ""
                )
                columnWithHeaderItem.target = self
                columnWithHeaderItem.representedObject = sourceColumn
                columnWithHeaderItem.isEnabled = true
                menu.addItem(columnWithHeaderItem)
            }

            let fitItem = NSMenuItem(
                title: "Fit \"\(title(forSourceColumn: sourceColumn))\" to Content",
                action: #selector(fitColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            fitItem.target = self
            fitItem.representedObject = sourceColumn
            fitItem.isEnabled = true
            menu.addItem(fitItem)

            let hideItem = NSMenuItem(
                title: "Hide \"\(title(forSourceColumn: sourceColumn))\" Column",
                action: #selector(hideColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            hideItem.target = self
            hideItem.representedObject = sourceColumn
            hideItem.isEnabled = totalVisibleColumnCount > 1
            menu.addItem(hideItem)
        }

        if let columnMenu = freezeMenu(forColumn: clickedColumn, sourceColumn: sourceColumn) {
            if sourceColumn == nil {
                menu.addItem(.separator())
            }
            menu.addItem(columnMenu)
        }

        if !hiddenFieldNames.isEmpty {
            if clickedColumn < 0 || !isDataColumn(clickedColumn) {
                menu.addItem(.separator())
            }
            let showAllItem = NSMenuItem(
                title: hiddenFieldNames.count == 1
                    ? "Show \"\(hiddenFieldNames[0])\" Column"
                    : "Show All Hidden Columns (\(hiddenFieldNames.count))",
                action: #selector(showAllColumnsFromMenu(_:)),
                keyEquivalent: ""
            )
            showAllItem.target = self
            showAllItem.isEnabled = true
            menu.addItem(showAllItem)
        }

        return menu
    }

    /// Menu shown when right-clicking a column header.
    fileprivate func headerMenu(forColumn index: Int) -> NSMenu? {
        guard tableColumns.indices.contains(index), isDataColumn(index) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let sourceColumn = columnIndex(of: tableColumns[index]) {
            let columnItem = NSMenuItem(
                title: "Copy \"\(tableColumns[index].title)\" Column",
                action: #selector(copyColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            columnItem.target = self
            columnItem.representedObject = sourceColumn
            columnItem.isEnabled = true
            menu.addItem(columnItem)

            if offersCopyWithHeaders {
                let columnWithHeaderItem = NSMenuItem(
                    title: "Copy \"\(tableColumns[index].title)\" Column with Header",
                    action: #selector(copyColumnWithHeaderFromMenu(_:)),
                    keyEquivalent: ""
                )
                columnWithHeaderItem.target = self
                columnWithHeaderItem.representedObject = sourceColumn
                columnWithHeaderItem.isEnabled = true
                menu.addItem(columnWithHeaderItem)
            }

            menu.addItem(.separator())

            let fitItem = NSMenuItem(
                title: "Fit \"\(tableColumns[index].title)\" to Content",
                action: #selector(fitColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            fitItem.target = self
            fitItem.representedObject = sourceColumn
            fitItem.isEnabled = true
            menu.addItem(fitItem)
            menu.addItem(.separator())
        }

        let hideItem = NSMenuItem(
            title: "Hide \"\(tableColumns[index].title)\" Column",
            action: #selector(hideColumnFromMenu(_:)),
            keyEquivalent: ""
        )
        hideItem.target = self
        hideItem.representedObject = columnIndex(of: tableColumns[index])
        hideItem.tag = index
        hideItem.isEnabled = totalVisibleColumnCount > 1
        menu.addItem(hideItem)

        if let freezeMenu = freezeMenu(forColumn: index) {
            menu.addItem(freezeMenu)
        }
        return menu
    }

    /// Builds the "Freeze" submenu shared by header and row context menus.
    fileprivate func freezeMenu(forColumn clickedColumn: Int, sourceColumn explicitSourceColumn: Int? = nil) -> NSMenuItem? {
        let sourceColumn = explicitSourceColumn
            ?? (tableColumns.indices.contains(clickedColumn) ? columnIndex(of: tableColumns[clickedColumn]) : nil)
        let isFrozen = sourceColumn.map { frozenColumns.contains($0) } ?? false

        let item = NSMenuItem(title: "Freeze Columns", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        if isFrozen {
            let unfreeze = NSMenuItem(
                title: "Unfreeze All Columns",
                action: #selector(unfreezeColumnsFromMenu(_:)),
                keyEquivalent: ""
            )
            unfreeze.target = self
            unfreeze.isEnabled = true
            submenu.addItem(unfreeze)
        } else if let sourceColumn {
            let freeze = NSMenuItem(
                title: "Freeze Through \"\(title(forSourceColumn: sourceColumn))\"",
                action: #selector(freezeColumnFromMenu(_:)),
                keyEquivalent: ""
            )
            freeze.target = self
            freeze.representedObject = sourceColumn
            // Freezing the last scrollable column would leave nothing to scroll.
            freeze.isEnabled = totalVisibleColumnCount > 1 && sourceColumn != lastVisibleColumn
            submenu.addItem(freeze)
        } else {
            let placeholder = NSMenuItem(title: "Click a column to freeze it", action: nil, keyEquivalent: "")
            placeholder.isEnabled = false
            submenu.addItem(placeholder)
        }

        if frozenFieldNames.isEmpty {
            let none = NSMenuItem(title: "No Columns Frozen", action: nil, keyEquivalent: "")
            none.isEnabled = false
            submenu.addItem(none)
        }

        item.submenu = submenu
        item.isEnabled = true
        return item
    }

    private func title(forSourceColumn column: Int) -> String {
        if let index = tableColumns.firstIndex(where: { columnIndex(of: $0) == column }) {
            return tableColumns[index].title
        }
        return headerTitles[column] ?? "Column \(column + 1)"
    }

    /// Leftmost data column in the row, used when the click came from the
    /// pinned strip (whose horizontal position maps to a different column).
    private func column(atRow row: Int) -> Int {
        tableColumns.firstIndex { $0.identifier.rawValue.hasPrefix("col-") } ?? 0
    }

    private func isDataColumn(_ index: Int) -> Bool {
        guard tableColumns.indices.contains(index) else { return false }
        return tableColumns[index].identifier.rawValue.hasPrefix("col-")
    }

    @objc private func hideColumnFromMenu(_ sender: Any?) {
        var raw: Int?
        if let item = sender as? NSMenuItem,
           let represented = item.representedObject as? Int {
            raw = represented
        } else if contextSourceColumn >= 0 {
            raw = contextSourceColumn
        }
        guard let column = raw else { return }
        onSetColumnHidden?(column, true)
    }

    @objc private func showAllColumnsFromMenu(_ sender: Any?) {
        onShowAllColumns?()
    }

    @objc private func fitColumnFromMenu(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? Int else { return }
        onFitColumnToContent?(column)
    }

    @objc private func freezeColumnFromMenu(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? Int else { return }
        onSetColumnFrozen?(column, true)
    }

    @objc private func unfreezeColumnsFromMenu(_ sender: Any?) {
        onUnfreezeAllColumns?()
    }

    private func columnIndex(of column: NSTableColumn) -> Int? {
        let raw = column.identifier.rawValue
        guard raw.hasPrefix("col-") else { return nil }
        return Int(raw.dropFirst(4))
    }

    @objc private func copyRowsFromMenu(_ sender: Any?) {
        onCopyRows?(selectedRowIndexes)
    }

    @objc private func copyRowsWithHeadersFromMenu(_ sender: Any?) {
        onCopyRowsWithHeaders?(selectedRowIndexes)
    }

    @objc private func copyCellFromMenu(_ sender: Any?) {
        guard contextRow >= 0, contextSourceColumn >= 0 else { return }
        onCopyCell?(contextRow, contextSourceColumn)
    }

    @objc private func filterByValueFromMenu(_ sender: Any?) {
        guard contextRow >= 0, contextSourceColumn >= 0 else { return }
        onFilterByValue?(contextRow, contextSourceColumn)
    }

    @objc private func copyColumnFromMenu(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? Int else { return }
        onCopyColumn?(column, false)
    }

    @objc private func copyColumnWithHeaderFromMenu(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? Int else { return }
        onCopyColumn?(column, true)
    }

    @objc private func copyRangeFromMenu(_ sender: Any?) {
        guard let cellRange else { return }
        onCopyRange?(cellRange)
    }
}
