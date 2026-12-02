import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var appearance = AppearanceController.shared
    @AppStorage(PreferenceKey.rowHeight) private var rowHeight = 28.0

    @StateObject private var dropTarget = DropTargetState()

    var body: some View {
        VStack(spacing: 0) {
            if !app.tabs.isEmpty {
                TabStripView()
            }

            Group {
                if let tab = app.activeTab {
                    TabWorkspaceView(tab: tab, rowHeight: CGFloat(rowHeight))
                        .id(tab.id)
                } else {
                    WelcomeView()
                }
            }
        }
        .frame(minWidth: 940, minHeight: 620)
        .background(Theme.window)
        .preferredColorScheme(appearance.appearance.colorScheme)
        .background(WindowReader { window in
            app.registerMainWindow(window)
        }
        .allowsHitTesting(false))
        .navigationTitle(app.activeTab?.displayName ?? "CSV Viewer")
        .navigationSubtitle(app.activeTab?.displayPath ?? "")
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            app.open(urls: files)
            return true
        } isTargeted: { targeted in
            dropTarget.isTargeted = targeted
        }
        .overlay {
            if dropTarget.isTargeted {
                DropOverlay()
                    .transition(.opacity)
            }
        }
        .alert(item: $app.alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .sheet(isPresented: $app.isShowingHelp) {
            HelpView()
        }
    }
}

// MARK: - Workspace

private struct TabWorkspaceView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab
    let rowHeight: CGFloat

    @AppStorage(PreferenceKey.showRowNumbers) private var showRowNumbers = true
    @AppStorage(PreferenceKey.alternateRows) private var alternateRows = true
    @AppStorage(PreferenceKey.highlightMatches) private var highlightMatches = true

    var body: some View {
        VStack(spacing: 0) {
            DocumentBarView(tab: tab)
            Hairline()

            content

            if tab.table != nil, tab.loadFailure == nil {
                StatusBarView(tab: tab)
            }
        }
        .sheet(isPresented: $app.isShowingGoToRow) {
            GoToRowView(tab: tab)
        }
    }

    @ViewBuilder
    private var content: some View {
        if tab.isLoading, tab.table == nil {
            LoadingStateView(tab: tab)
        } else if let failure = tab.loadFailure {
            LoadFailureView(tab: tab, failure: failure)
        } else if tab.table != nil {
            HStack(spacing: 0) {
                DataWorkspaceView(
                    tab: tab,
                    rowHeight: rowHeight,
                    showRowNumbers: showRowNumbers,
                    alternateRows: alternateRows,
                    highlightMatches: highlightMatches
                )

                if app.sidePanel != .none {
                    Rectangle()
                        .fill(Theme.subtleBorder)
                        .frame(width: 1)
                        .transition(.opacity)

                    Group {
                        switch app.sidePanel {
                        case .inspector:
                            InspectorView(tab: tab)
                        case .filters:
                            FiltersPanelView(tab: tab)
                        case .none:
                            EmptyView()
                        }
                    }
                    .frame(width: 304)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: app.sidePanel)
        } else {
            Text("Nothing to display")
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct DataWorkspaceView: View {
    @ObservedObject var tab: FileTab
    let rowHeight: CGFloat
    let showRowNumbers: Bool
    let alternateRows: Bool
    let highlightMatches: Bool

    var body: some View {
        ZStack {
            DataGridView(
                tab: tab,
                rowHeight: rowHeight,
                showRowNumbers: showRowNumbers,
                alternateRows: alternateRows,
                highlightMatches: highlightMatches
            )
            .background(Theme.card)

            if tab.viewRows.isEmpty, !tab.isLoading {
                EmptyTableOverlay(tab: tab)
                    .padding(.top, 26)
            }

            if let activity = tab.activityDescription {
                VStack(spacing: 0) {
                    ActivityLine()
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)

                ActivityPill(text: activity)
                    .padding(.top, 42)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: tab.isBusy)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.subtleBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.035), radius: 3, x: 0, y: 1)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}

// MARK: - Tabs

private struct TabStripView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(app.tabs) { tab in
                            TabStripItem(tab: tab)
                                .id(tab.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .onChange(of: app.activeTabID) { _, newValue in
                    guard let newValue else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Button(action: app.presentOpenPanel) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
            }
            .buttonStyle(.plain)
            .help("Open a file (⌘O)")
            .accessibilityLabel(Text("Open a file"))
            .padding(.trailing, 9)
        }
        .frame(height: 36)
        .background(Theme.chrome)
        .overlay(alignment: .bottom) {
            Hairline()
        }
    }
}

private struct TabStripItem: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab
    @StateObject private var hover = HoverState()

    private var isActive: Bool { app.activeTabID == tab.id }

    var body: some View {
        HStack(spacing: 7) {
            FileTypeIcon(color: Theme.fileColor(for: tab), size: 16)

            Text(tab.displayName)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.72))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 2)

            if tab.isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 14, height: 14)
            }

            if tab.isReparsing || tab.isUpdatingView {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 16, height: 16)
            } else {
                Button {
                    app.closeTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(hover.isHovering ? 0.07 : 0))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .opacity(hover.isHovering || isActive ? 1 : 0)
                .allowsHitTesting(hover.isHovering || isActive)
                .help("Close Tab")
                .accessibilityLabel(Text("Close \(tab.displayName)"))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(width: 184, height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isActive ? Theme.subtleBorder : Color.clear, lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onTapGesture {
            app.activateTab(tab.id)
        }
        .onHover { hovering in
            hover.isHovering = hovering
        }
        .help(tab.displayName)
        .accessibilityLabel(Text(tab.displayName))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction(named: Text("Close Tab")) {
            app.closeTab(tab.id)
        }
        .contextMenu {
            Button("Close Tab") {
                app.closeTab(tab.id)
            }
        }
    }

    private var background: Color {
        if isActive { return Theme.content }
        if hover.isHovering { return Color.primary.opacity(0.045) }
        return .clear
    }
}

// MARK: - Document bar

private struct DocumentBarView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            FileTypeIcon(color: Theme.fileColor(for: tab), size: 30)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(tab.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(tab.fileExtensionLabel)
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.35)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                        )
                }

                Text(tab.displayPath)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tab.displayPath)
            }
            .frame(maxWidth: 380, alignment: .leading)

            Spacer(minLength: 8)

            searchField

            if tab.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .help(tab.activityDescription ?? "Updating the table…")
            }

            Rectangle()
                .fill(Theme.subtleBorder)
                .frame(width: 1, height: 18)
                .padding(.horizontal, 1)

            formatMenu

            IconButton(
                systemName: "square.and.arrow.up",
                help: "Export the current view…",
                disabled: tab.table == nil
            ) {
                app.exportActiveTab()
            }

            IconButton(
                systemName: "line.3.horizontal.decrease.circle",
                help: app.isShowingFilters ? "Hide Filters" : "Show Filters",
                isOn: app.isShowingFilters,
                disabled: tab.table == nil
            ) {
                app.toggleFilters()
            }

            IconButton(
                systemName: "sidebar.right",
                help: app.isShowingInspector ? "Hide Inspector" : "Show Inspector",
                isOn: app.isShowingInspector,
                disabled: tab.table == nil
            ) {
                app.toggleInspector()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .background(Theme.chrome)
        .onChange(of: app.findRequest) { _, _ in
            guard tab.table != nil else { return }
            isSearchFocused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isSearchFocused ? Theme.brand : Theme.secondaryText)

            TextField("Filter rows", text: $tab.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFocused)
                .disabled(tab.table == nil)
                .onExitCommand {
                    if !tab.searchText.isEmpty {
                        tab.clearSearch()
                    } else {
                        isSearchFocused = false
                    }
                }

            if !tab.searchText.isEmpty {
                Button {
                    tab.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 236, height: 27)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .fill(Theme.field)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? Theme.brand.opacity(0.6) : Theme.border.opacity(0.7),
                    lineWidth: isSearchFocused ? 1.25 : 1
                )
        )
        .opacity(tab.table == nil ? 0.55 : 1)
        .help("Filter rows (⌘F)")
    }

    private var formatMenu: some View {
        Menu {
            Toggle("First Row Is Header", isOn: Binding(
                get: { tab.hasHeaderRow },
                set: { tab.setHeaderRow($0) }
            ))

            Picker("Delimiter", selection: Binding(
                get: { tab.delimiterMode },
                set: { tab.setDelimiterMode($0) }
            )) {
                ForEach(DelimiterMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            if let table = tab.table {
                Text("Detected: \(table.delimiter.displayName)")
            }

            Divider()

            Menu("Columns") {
                ForEach(Array((tab.table?.headers ?? []).enumerated()), id: \.offset) { index, header in
                    Button {
                        tab.toggleColumnVisibility(index)
                    } label: {
                        if tab.hiddenColumns.contains(index) {
                            Text(header)
                        } else {
                            Label(header, systemImage: "checkmark")
                        }
                    }
                }

                if tab.hasHiddenColumns {
                    Divider()
                    Button("Show All Columns") {
                        tab.showAllColumns()
                    }
                }
            }

            Menu("Fit Columns to Content") {
                Button("All Columns") {
                    tab.fitColumnsToContent()
                }

                if let table = tab.table {
                    Divider()
                    ForEach(tab.visibleColumnIndices, id: \.self) { column in
                        Button(table.headers[column]) {
                            tab.fitColumnsToContent(column: column)
                        }
                    }
                }
            }

            Picker("Frozen Columns", selection: Binding(
                get: { min(tab.frozenColumnCount, tab.maxFrozenColumnCount) },
                set: { tab.setFrozenColumnCount($0) }
            )) {
                Text("None").tag(0)
                if let table = tab.table {
                    ForEach(
                        Array(tab.visibleColumnIndices.prefix(tab.maxFrozenColumnCount).enumerated()),
                        id: \.element
                    ) { position, column in
                        Text("Through \(table.headers[column])").tag(position + 1)
                    }
                }
            }

            Divider()

            Button(tab.isSample ? "Reload Sample" : tab.isClipboard ? "Reload Pasted Table" : "Reload from Disk") {
                tab.reload()
            }

            if tab.fileURL != nil {
                Button("Reveal in Finder") {
                    app.revealActiveTabInFinder()
                }
                Button("Copy File Path") {
                    if let url = tab.fileURL {
                        Clipboard.copy(url.path)
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.78))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(tab.table == nil)
        .help("Delimiter and header options")
        .accessibilityLabel(Text("Formatting options"))
    }
}

// MARK: - Status bar

private struct StatusBarView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab

    var body: some View {
        HStack(spacing: 9) {
            Text(statusText)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .contentShape(Rectangle())
                .onTapGesture {
                    app.requestGoToRow()
                }
                .help("Go to row (⌘L)")

            if !tab.viewRows.isEmpty {
                Button {
                    app.requestGoToRow()
                } label: {
                    Image(systemName: "arrow.right.to.line")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Go to row (⌘L)")
                .accessibilityLabel(Text("Go to row"))
            }

            if tab.activeFilterCount > 0 {
                StatusChip(
                    icon: "line.3.horizontal.decrease",
                    text: tab.activeFilterCount == 1 ? "Filtered" : "\(tab.activeFilterCount) filters",
                    help: "Clear all filters"
                )
                .onTapGesture {
                    tab.clearAllFilters()
                }
            }

            Spacer()

            if let table = tab.table {
                if !table.warnings.isEmpty {
                    StatusChip(
                        icon: "exclamationmark.triangle",
                        text: table.warnings.count == 1 ? "1 warning" : "\(table.warnings.count) warnings",
                        help: table.warnings.joined(separator: "\n")
                    )
                }

                StatusChip(icon: "character", text: table.delimiter.displayName, help: "Column delimiter")
                StatusChip(icon: "textformat", text: table.encoding, help: "Text encoding")
                StatusChip(
                    icon: "internaldrive",
                    text: tab.isSample ? "Sample data" : tab.isClipboard ? "Pasted text" : Formatting.bytes(tab.fileSize),
                    help: tab.isSample ? "Built-in sample data" : tab.isClipboard ? "Clipboard text size" : "File size"
                )
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(Theme.chrome)
        .overlay(alignment: .top) {
            Hairline()
        }
    }

    private var statusText: String {
        if tab.isLoading {
            return tab.rowCount > 0
                ? "Opening… \(Formatting.count(tab.rowCount)) rows loaded"
                : "Opening…"
        }
        if tab.isReparsing {
            return "Re-parsing rows…"
        }
        if tab.isUpdatingView {
            if tab.sortColumn != nil { return "Sorting rows…" }
            if tab.isFiltered { return "Filtering rows…" }
            return "Rewriting values…"
        }
        if tab.selection.count > 1 {
            return "\(Formatting.count(tab.selection.count)) rows selected"
        }
        if let displayRow = tab.selectedDisplayRow {
            return "Row \(Formatting.count(displayRow + 1)) of \(Formatting.count(tab.viewRows.count))"
        }
        if tab.isFiltered {
            return "\(Formatting.count(tab.viewRows.count)) of \(Formatting.count(tab.rowCount)) rows"
        }
        return "\(Formatting.count(tab.rowCount)) rows × \(Formatting.count(tab.columnCount)) columns"
    }
}

// MARK: - Activity

/// A slim, always-moving line pinned to the top of the table so long sorts or
/// filters are visible even when the small toolbar spinner is missed.
private struct ActivityLine: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            GeometryReader { geometry in
                let width = max(90, geometry.size.width * 0.3)
                let cycle = 1.15
                let progress = context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: cycle) / cycle

                ZStack(alignment: .leading) {
                    Theme.brand.opacity(0.10)

                    LinearGradient(
                        colors: [
                            Theme.brand.opacity(0),
                            Theme.brand,
                            Theme.brand.opacity(0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: width)
                    .offset(x: (geometry.size.width + width) * progress - width)
                }
            }
        }
        .frame(height: 2.5)
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct ActivityPill: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Theme.subtleBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
        .accessibilityLabel(Text(text))
    }
}

// MARK: - States

private final class GoToRowState: ObservableObject {
    @Published var rowNumber = ""
}

private struct GoToRowView: View {
    @ObservedObject var tab: FileTab
    @Environment(\.dismiss) private var dismiss

    @StateObject private var state = GoToRowState()
    @FocusState private var isFocused: Bool

    private var enteredRow: Int? {
        let digits = state.rowNumber.filter { !$0.isWhitespace && $0 != "," }
        guard let value = Int(digits),
              value >= 1,
              value <= tab.viewRows.count else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Go to Row")
                .font(.system(size: 14, weight: .semibold))

            Text("Enter a row number from 1 to \(Formatting.count(tab.viewRows.count)) in the current view.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Row number", text: $state.rowNumber)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(go)

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Go") {
                    go()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(enteredRow == nil)
            }
        }
        .padding(20)
        .frame(width: 320)
        .background(Theme.window)
        .onAppear {
            state.rowNumber = tab.selectedDisplayRow.map { String($0 + 1) } ?? ""
            isFocused = true
        }
    }

    private func go() {
        guard let row = enteredRow, tab.goToRow(number: row) else { return }
        dismiss()
    }
}

private struct LoadingStateView: View {
    @ObservedObject var tab: FileTab

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                FileTypeIcon(color: Theme.fileColor(for: tab), size: 54)
                ProgressView()
                    .controlSize(.small)
                    .offset(x: 23, y: 23)
            }

            VStack(spacing: 4) {
                Text("Opening \(tab.displayName)")
                    .font(.system(size: 14, weight: .semibold))
                Text("Reading and preparing the table…")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}

private struct LoadFailureView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab
    let failure: FileTab.LoadFailure

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(0.13))
                        .frame(width: 42, height: 42)
                        .overlay(
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.orange)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Couldn't open \(tab.displayName)")
                            .font(.system(size: 15, weight: .semibold))
                        Text(failure.message)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let suggestion = failure.suggestion {
                    Text(suggestion)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.035))
                        )
                }

                HStack(spacing: 8) {
                    Button("Try Again") {
                        tab.reload()
                    }
                    .buttonStyle(.borderedProminent)

                    if tab.fileURL != nil {
                        Button("Reveal in Finder") {
                            app.revealActiveTabInFinder()
                        }
                    }

                    Spacer()

                    Button("Close Tab") {
                        app.closeTab(tab.id)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 540)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.subtleBorder, lineWidth: 1)
            )
            .padding(24)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}

private struct EmptyTableOverlay: View {
    @ObservedObject var tab: FileTab

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: tab.isFiltered ? "line.3.horizontal.decrease.circle" : "tablecells")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)

            if tab.isFiltered {
                Text("No rows match your filters")
                    .font(.system(size: 12.5, weight: .semibold))
                if shortQuery.isEmpty {
                    Text("Adjust a column filter to widen your search.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    Text("“\(shortQuery)” didn't match any cell.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }
                Button("Clear All Filters") {
                    tab.clearAllFilters()
                }
                .buttonStyle(.link)
                .padding(.top, 1)
            } else {
                Text("No data rows")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("This file doesn't contain any rows to display.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.card.opacity(0.85))
        )
    }

    private var shortQuery: String {
        let query = tab.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.count > 48 ? String(query.prefix(48)) + "…" : query
    }
}

private struct DropOverlay: View {
    var body: some View {
        ZStack {
            Theme.window.opacity(0.55)

            VStack(spacing: 9) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Theme.brand)
                Text("Drop to open")
                    .font(.system(size: 14, weight: .semibold))
                Text("CSV, TSV, and other delimited text files")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 38)
            .padding(.vertical, 28)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        Theme.brand.opacity(0.75),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                    )
            )
            .shadow(color: Color.black.opacity(0.12), radius: 18, y: 8)
        }
        .allowsHitTesting(false)
    }
}

private struct WindowReader: NSViewRepresentable {
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindowChange = onWindowChange
        return view
    }

    func updateNSView(_ nsView: WindowReaderView, context: Context) {
        nsView.onWindowChange = onWindowChange
        if let window = nsView.window {
            onWindowChange(window)
        }
    }
}

private final class WindowReaderView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}
