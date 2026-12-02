import SwiftUI

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Item {
        var label: String
        var value: String
        var isShortcut: Bool

        init(_ label: String, key: String) {
            self.label = label
            self.value = key
            self.isShortcut = true
        }

        init(_ label: String, text: String) {
            self.label = label
            self.value = text
            self.isShortcut = false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(title: "Opening Files", items: [
                        Item("Open one or more files", key: "⌘O"),
                        Item("New tab from clipboard", key: "⇧⌘V"),
                        Item("Open a file", text: "Drag and drop it anywhere in the window"),
                        Item("Open a recent file", text: "File › Open Recent")
                    ])

                    section(title: "Finding and Copying", items: [
                        Item("Filter every column", key: "⌘F"),
                        Item("Find next match", key: "⌘G"),
                        Item("Find previous match", key: "⇧⌘G"),
                        Item("Go to row", key: "⌘L"),
                        Item("Show the filters panel", key: "⌘⌥L"),
                        Item("Clear all filters", key: "⇧⌘L"),
                        Item("Rewrite a column's display values", text: "Filters panel › Regex transform"),
                        Item("Copy selected rows", key: "⌘C"),
                        Item("Copy rows with headers", key: "⇧⌘C"),
                        Item("Copy a single cell", text: "Right-click the cell"),
                        Item("Copy a column", text: "Right-click the cell or header"),
                        Item("Copy a cell range", text: "Shift-click to extend, then ⌘C")
                    ])

                    section(title: "Exploring the Table", items: [
                        Item("Sort a column", text: "Click its header, click again to reverse"),
                        Item("Resize a column", text: "Drag the divider in the header"),
                        Item("Reorder columns", text: "Drag a column header left or right"),
                        Item("Fit columns to content", text: "Right-click a header, or use Format › Fit Columns to Content"),
                        Item("Hide or freeze columns", text: "Right-click a header or row, or use Format"),
                        Item("Show or hide the inspector", key: "⌘⌥I"),
                        Item("Next or previous tab", text: "⌃⇥  /  ⌃⇧⇥")
                    ])

                    section(title: "Appearance", items: [
                        Item("Switch light or dark", key: "⌘⌥D"),
                        Item("Match the system theme", text: "Appearance › System")
                    ])

                    section(title: "Files and Tabs", items: [
                        Item("Close the current tab", key: "⌘W"),
                        Item("Reload from disk", key: "⌘R"),
                        Item("Export the current view", key: "⇧⌘E"),
                        Item("Change delimiter or header", text: "Use the Format menu above the table")
                    ])
                }
                .padding(20)
            }

            Hairline()

            HStack {
                Text("CSV, TSV, and other delimited text · UTF-8, UTF-16, and common legacy encodings")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiaryText)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 580, height: 640)
        .background(Theme.window)
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.brand, Theme.brandDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 42, height: 42)
                .overlay(
                    Image(systemName: "tablecells")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("CSV Viewer Help")
                    .font(.system(size: 15, weight: .semibold))
                Text("A quick guide to the keyboard and the table.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Theme.chrome)
    }

    private func section(title: String, items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: title)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .center, spacing: 12) {
                        Text(item.label)
                            .font(.system(size: 11.5))
                        Spacer(minLength: 12)
                        if item.isShortcut {
                            KeyHint(text: item.value)
                        } else {
                            Text(item.value)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.secondaryText)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)

                    if index < items.count - 1 {
                        Hairline()
                            .padding(.leading, 11)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.subtleBorder, lineWidth: 0.75)
            )
        }
    }
}
