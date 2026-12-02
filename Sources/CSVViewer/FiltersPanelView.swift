import SwiftUI

/// A side panel listing every column with its type and an optional filter.
struct FiltersPanelView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var tab: FileTab

    var body: some View {
        VStack(spacing: 0) {
            header

            if let table = tab.table {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if tab.activeFilterCount > 0 {
                            activeSummary
                        }

                        ForEach(Array(table.headers.enumerated()), id: \.offset) { column, header in
                            FilterColumnRow(tab: tab, column: column, header: header)
                        }
                    }
                    .padding(12)
                }

                Hairline()
                footer(table: table)
            } else {
                Spacer()
            }
        }
        .background(Theme.sidebar)
    }

    private var header: some View {
        HStack(spacing: 6) {
            SectionLabel(text: "Filters")
            Spacer()

            if tab.activeFilterCount > 0 {
                Button("Clear All") {
                    tab.clearAllFilters()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.brand)
                .help("Remove every filter")
            }

            IconButton(systemName: "xmark", help: "Hide Filters") {
                app.hideSidePanel()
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

    private var activeSummary: some View {
        HStack(spacing: 5) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.brand)
            Text(tab.activeFilterCount == 1 ? "1 filter applied" : "\(tab.activeFilterCount) filters applied")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.brand.opacity(0.08))
        )
    }

    private func footer(table: ParsedCSV) -> some View {
        HStack {
            Text(Formatting.count(tab.viewRows.count) + " of " + Formatting.count(table.rows.count) + " rows")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            if tab.isUpdatingView {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.chrome)
    }
}

// MARK: - One column

private final class TransformEditorState: ObservableObject {
    @Published var isExpanded = false
}

private struct FilterColumnRow: View {
    @ObservedObject var tab: FileTab
    let column: Int
    let header: String

    @StateObject private var editorState = TransformEditorState()

    private var type: ColumnType { tab.type(forColumn: column) }
    private var filter: ColumnFilter { tab.filter(forColumn: column) ?? ColumnFilter(column: column, type: type) }
    private var isActive: Bool { tab.filter(forColumn: column)?.isActive == true }
    private var transform: ColumnTransform { tab.transform(forColumn: column) ?? ColumnTransform() }
    private var hasActiveTransform: Bool { transform.isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(header)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(header)

                Spacer(minLength: 4)

                typeMenu

                transformBadge

                if isActive {
                    Button {
                        tab.clearFilter(column: column)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear this filter")
                }
            }

            HStack(spacing: 6) {
                Picker("", selection: operatorBinding) {
                    ForEach(FilterOperator.operators(for: type)) { op in
                        Text(op.displayName).tag(op)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 108)

                if filter.op.needsValue {
                    valueField
                }
            }

            if filter.op.needsSecondValue {
                valueField2
                    .padding(.leading, 114)
            }

            distinctValuesToggle

            if showsDistinctValues {
                distinctValuesSection
            }

            transformToggle

            if editorState.isExpanded {
                transformEditor
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isActive ? Theme.brand.opacity(0.06) : Theme.card.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isActive ? Theme.brand.opacity(0.35) : Theme.subtleBorder, lineWidth: 0.75)
        )
    }

    private var showsDistinctValues: Bool {
        tab.distinctValuesColumn == column
    }

    private var selectedValues: Set<String> {
        filter.op == .isOneOf ? (filter.values ?? []) : []
    }

    private var distinctValuesToggle: some View {
        Button {
            tab.toggleDistinctValues(forColumn: column)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showsDistinctValues ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(showsDistinctValues ? "Hide values" : "Show values with counts")
                    .font(.system(size: 10, weight: .medium))
                Spacer(minLength: 0)
                if filter.op == .isOneOf {
                    Text(selectedValues.isEmpty
                         ? "none selected"
                         : "\(selectedValues.count) selected")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .foregroundStyle(Theme.brand)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var distinctValuesSection: some View {
        if let values = tab.distinctValues, values.column == column {
            VStack(alignment: .leading, spacing: 4) {
                if values.values.isEmpty {
                    Text("No values")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiaryText)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(values.values) { item in
                                Toggle(isOn: valueToggleBinding(item.value)) {
                                    HStack(spacing: 6) {
                                        Text(item.displayText)
                                            .font(.system(size: 10.5))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(item.displayText)
                                        Spacer(minLength: 4)
                                        Text(Formatting.count(item.count))
                                            .font(.system(size: 9.5, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(Theme.tertiaryText)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(height: min(CGFloat(values.values.count) * 21 + 4, 170))
                }

                Text(distinctValuesNote(values))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
        } else if tab.isLoadingDistinctValues {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Loading values…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func distinctValuesNote(_ values: ColumnDistinctValues) -> String {
        var parts: [String] = []
        if values.isSampled {
            parts.append("sampled \(Formatting.count(values.sampledRowCount)) of \(Formatting.count(values.totalRowCount)) rows")
        }
        if values.isTruncated {
            let label = values.isSampled ? "sampled values" : "values"
            parts.append("top \(Formatting.count(values.values.count)) of \(Formatting.count(values.uniqueCount)) \(label)")
        } else {
            parts.append("\(Formatting.count(values.uniqueCount)) values")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Regex transform

    @ViewBuilder
    private var transformBadge: some View {
        if hasActiveTransform {
            Button {
                editorState.isExpanded.toggle()
            } label: {
                Text("fx")
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.3)
                    .foregroundStyle(Theme.brand)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Theme.brand.opacity(0.14))
                    )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Regex transform active — click to edit")
        }
    }

    private var transformToggle: some View {
        Button {
            editorState.isExpanded.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: editorState.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(editorState.isExpanded ? "Hide regex transform" : "Regex transform")
                    .font(.system(size: 10, weight: .medium))
                Spacer(minLength: 0)
                if hasActiveTransform {
                    Text("active")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .foregroundStyle(Theme.brand)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var transformEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: transformEnabledBinding) {
                Text("Enable transform")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .toggleStyle(.checkbox)
            .controlSize(.mini)

            transformField(title: "Pattern", text: patternBinding, placeholder: "^(.+),.*")
            transformField(title: "Replacement", text: replacementBinding, placeholder: "$1")

            if let error = transform.validationError {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Invalid regex — showing raw values. \(error)")
                        .font(.system(size: 9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.orange)
            }

            transformPreview

            HStack(alignment: .top, spacing: 6) {
                Text("ICU replacement: $0 whole match, $1 groups. Replaces every match.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button("Clear") {
                    tab.clearTransform(column: column)
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.brand)
                .disabled(tab.transform(forColumn: column) == nil)
                .help("Remove this column's transform")
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private func transformField(
        title: String,
        text: Binding<String>,
        placeholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            FilterTextField(text: text, placeholder: placeholder, onSubmit: {})
        }
    }

    private var transformPreview: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Preview")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)

            if previewValues.isEmpty {
                Text("No rows in the current view")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                ForEach(previewValues.indices, id: \.self) { index in
                    Text(previewLabel(previewValues[index]))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.content)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.subtleBorder, lineWidth: 0.75)
        )
    }

    private var previewValues: [String] {
        guard let table = tab.table else { return [] }
        let limit = 6
        var values: [String] = []
        values.reserveCapacity(limit)
        for sourceRow in tab.viewRows.prefix(limit) {
            guard table.rows.indices.contains(sourceRow),
                  table.rows[sourceRow].indices.contains(column) else { continue }
            values.append(
                tab.transformedValue(
                    sourceRow: sourceRow,
                    column: column,
                    raw: table.rows[sourceRow][column]
                )
            )
        }
        return values
    }

    private func previewLabel(_ value: String) -> String {
        guard !value.isEmpty else { return "(Empty)" }
        var text = value
        if text.contains("\r\n") {
            text = text.replacingOccurrences(of: "\r\n", with: " ⏎ ")
        }
        if text.contains("\n") {
            text = text.replacingOccurrences(of: "\n", with: " ⏎ ")
        }
        if text.contains("\r") {
            text = text.replacingOccurrences(of: "\r", with: " ⏎ ")
        }
        if text.contains("\t") {
            text = text.replacingOccurrences(of: "\t", with: "  ")
        }
        if text.count > 80 {
            text = String(text.prefix(80)) + "…"
        }
        return text
    }

    private func valueToggleBinding(_ value: String) -> Binding<Bool> {
        Binding(
            get: { selectedValues.contains(value) },
            set: { isOn in
                var updated = filter
                updated.type = type
                updated.op = .isOneOf
                updated.value = ""
                updated.value2 = ""
                var values = updated.values ?? []
                if isOn {
                    values.insert(value)
                } else {
                    values.remove(value)
                }
                updated.values = values
                if values.isEmpty {
                    tab.clearFilter(column: column)
                } else {
                    tab.setFilter(updated)
                }
            }
        )
    }

    private var typeMenu: some View {
        Menu {
            ForEach(ColumnType.allCases) { candidate in
                Button {
                    tab.setType(candidate, forColumn: column)
                } label: {
                    if candidate == type {
                        Label(candidate.displayName, systemImage: "checkmark")
                    } else {
                        Text(candidate.displayName)
                    }
                }
            }

            if tab.isTypeOverridden(column: column) {
                Divider()
                Button("Reset to Detected") {
                    tab.resetType(forColumn: column)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: type.symbol)
                    .font(.system(size: 8.5, weight: .semibold))
                Text(type.shortLabel)
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(0.3)
            }
            .foregroundStyle(tab.isTypeOverridden(column: column) ? Theme.brand : Theme.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tab.isTypeOverridden(column: column) ? Theme.brand.opacity(0.14) : Color.primary.opacity(0.055))
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(typeHelp)
    }

    private var typeHelp: String {
        if tab.isTypeOverridden(column: column) {
            return "Type overridden as \(type.displayName)"
        }
        return "Detected type: \(type.displayName). Click to override."
    }

    private var valueField: some View {
        FilterTextField(
            text: valueBinding,
            placeholder: filter.op.placeholder(for: type),
            onSubmit: {}
        )
    }

    private var valueField2: some View {
        FilterTextField(
            text: value2Binding,
            placeholder: "and",
            onSubmit: {}
        )
    }

    // MARK: - Bindings

    private var operatorBinding: Binding<FilterOperator> {
        Binding(
            get: { filter.op },
            set: { newValue in
                var updated = filter
                updated.type = type
                updated.op = newValue
                if !newValue.needsValue {
                    updated.value = ""
                    updated.value2 = ""
                }
                if !newValue.needsSecondValue {
                    updated.value2 = ""
                }
                if newValue != .isOneOf {
                    updated.values = nil
                }
                tab.setFilter(updated)
                if newValue == .isOneOf {
                    tab.showDistinctValues(forColumn: column)
                }
            }
        )
    }

    private var valueBinding: Binding<String> {
        Binding(
            get: { filter.value },
            set: { newValue in
                var updated = filter
                updated.type = type
                updated.value = newValue
                tab.setFilter(updated)
            }
        )
    }

    private var value2Binding: Binding<String> {
        Binding(
            get: { filter.value2 },
            set: { newValue in
                var updated = filter
                updated.type = type
                updated.value2 = newValue
                tab.setFilter(updated)
            }
        )
    }

    private var transformEnabledBinding: Binding<Bool> {
        Binding(
            get: { transform.isEnabled },
            set: { isEnabled in
                var updated = transform
                updated.isEnabled = isEnabled
                tab.setTransform(updated, forColumn: column)
            }
        )
    }

    private var patternBinding: Binding<String> {
        Binding(
            get: { transform.pattern },
            set: { pattern in
                var updated = transform
                updated.pattern = pattern
                tab.setTransform(updated, forColumn: column)
            }
        )
    }

    private var replacementBinding: Binding<String> {
        Binding(
            get: { transform.replacement },
            set: { replacement in
                var updated = transform
                updated.replacement = replacement
                tab.setTransform(updated, forColumn: column)
            }
        )
    }
}

/// A compact plain text field styled like the toolbar search field.
private struct FilterTextField: View {
    @Binding var text: String
    var placeholder: String
    var onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .focused($isFocused)
            .onSubmit(onSubmit)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Theme.field)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        isFocused ? Theme.brand.opacity(0.6) : Theme.border.opacity(0.7),
                        lineWidth: isFocused ? 1.2 : 0.75
                    )
            )
    }
}
