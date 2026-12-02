import Foundation
import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab

    var body: some View {
        VStack(spacing: 0) {
            header

            if let table = tab.table {
                if tab.selection.count > 1 {
                    MultipleSelectionView(tab: tab)
                } else if let sourceRow = tab.singleSelectedSourceRow,
                          let displayRow = tab.displayRow(forSourceRow: sourceRow),
                          table.rows.indices.contains(sourceRow) {
                    RowDetailView(
                        tab: tab,
                        table: table,
                        sourceRow: sourceRow,
                        displayRow: displayRow
                    )
                } else {
                    FileSummaryView(tab: tab, table: table)
                }
            } else {
                Spacer()
            }
        }
        .background(Theme.sidebar)
    }

    private var header: some View {
        HStack {
            SectionLabel(text: "Inspector")
            Spacer()
            IconButton(
                systemName: "xmark",
                help: "Hide Inspector"
            ) {
                app.toggleInspector()
            }
            .frame(width: 24, height: 24)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.chrome)
        .overlay(alignment: .bottom) {
            Hairline()
        }
    }
}

// MARK: - Row detail

private struct RowDetailView: View {
    @ObservedObject var tab: FileTab
    let table: ParsedCSV
    let sourceRow: Int
    let displayRow: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Row \(Formatting.count(displayRow + 1))")
                        .font(.system(size: 17, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondaryText)
                }

                Spacer()

                Button {
                    tab.copyRow(sourceRow: sourceRow, includeHeaders: false)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy this row (⌘C in the table)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Hairline()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { column, header in
                        FieldView(
                            tab: tab,
                            header: header,
                            value: value(column: column),
                            numeric: tab.type(forColumn: column) == .number
                        )
                    }
                }
                .padding(14)
            }
        }
    }

    private var subtitle: String {
        if sourceRow != displayRow {
            return "Source row \(Formatting.count(sourceRow + 1)) · \(Formatting.count(tab.viewRows.count)) shown"
        }
        return "\(Formatting.count(table.columnCount)) fields"
    }

    private func value(column: Int) -> String {
        guard table.rows.indices.contains(sourceRow),
              table.rows[sourceRow].indices.contains(column) else { return "" }
        return tab.transformedValue(
            sourceRow: sourceRow,
            column: column,
            raw: table.rows[sourceRow][column]
        )
    }
}

private struct FieldView: View {
    @ObservedObject var tab: FileTab
    let header: String
    let value: String
    let numeric: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(header)

            HStack(alignment: .top, spacing: 6) {
                Text(displayValue)
                    .font(.system(size: 11.5, design: numeric ? .monospaced : .default))
                    .foregroundStyle(value.isEmpty ? Theme.tertiaryText : Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)

                Button {
                    tab.copyValue(value)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy value")
                .accessibilityLabel(Text("Copy \(header)"))
                .disabled(value.isEmpty)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.content)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Theme.subtleBorder, lineWidth: 0.75)
            )
            .help(value.isEmpty ? "Empty value" : String(value.prefix(1_000)))
        }
    }

    private var displayValue: String {
        guard !value.isEmpty else { return "Empty" }
        if value.count > 5_000 {
            return String(value.prefix(5_000)) + "\n…"
        }
        return value
    }
}

// MARK: - Multiple selection

private struct MultipleSelectionView: View {
    @ObservedObject var tab: FileTab

    var body: some View {
        VStack(spacing: 12) {
            Spacer()

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.brand.opacity(0.1))
                .frame(width: 52, height: 52)
                .overlay(
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Theme.brand)
                )

            VStack(spacing: 3) {
                Text("\(Formatting.count(tab.selection.count)) rows selected")
                    .font(.system(size: 14, weight: .semibold))
                Text("Copy them together, or select one row to inspect its fields.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 220)
            }

            Button {
                tab.copySelectedRows(includeHeaders: false)
            } label: {
                Label("Copy Rows", systemImage: "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }
}

// MARK: - File summary

private struct FileSummaryView: View {
    @ObservedObject var tab: FileTab
    let table: ParsedCSV

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("No row selected")
                        .font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 4) {
                        Image(systemName: "cursorarrow")
                            .font(.system(size: 9.5, weight: .medium))
                        Text("Select a row in the table to inspect its fields.")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(Theme.secondaryText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "File")
                    SummaryRow(label: "Format", value: "\(table.delimiter.displayName) separated")
                    SummaryRow(label: "Encoding", value: table.encoding)
                    SummaryRow(
                        label: "Rows",
                        value: tab.isFiltered
                            ? "\(Formatting.count(tab.viewRows.count)) of \(Formatting.count(table.rows.count))"
                            : Formatting.count(table.rows.count)
                    )
                    SummaryRow(label: "Columns", value: Formatting.count(table.columnCount))
                    SummaryRow(
                        label: "Size",
                        value: tab.isSample
                            ? "Built-in sample"
                            : tab.isClipboard
                                ? "\(Formatting.bytes(tab.fileSize)) pasted"
                                : Formatting.bytes(tab.fileSize)
                    )
                    SummaryRow(label: "Parsed", value: Self.parseDuration(table.parseDuration))
                }

                if !table.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(table.warnings.count == 1 ? "Warning" : "Warnings")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.orange)

                        ForEach(table.warnings, id: \.self) { warning in
                            Text(warning)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.orange.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.16), lineWidth: 0.75)
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Source")
                    Text(tab.displayPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }
    }

    private static func parseDuration(_ seconds: TimeInterval) -> String {
        if seconds < 0.001 { return "< 1 ms" }
        if seconds < 1 {
            return "\(Int((seconds * 1_000).rounded())) ms"
        }
        return String(format: "%.2f s", seconds)
    }
}

private struct SummaryRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 68, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, weight: .medium))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2)
        }
    }
}
