import SwiftUI

struct SettingsView: View {
    @ObservedObject private var appearance = AppearanceController.shared
    @AppStorage(PreferenceKey.rowHeight) private var rowHeight = 28.0
    @AppStorage(PreferenceKey.showRowNumbers) private var showRowNumbers = true
    @AppStorage(PreferenceKey.alternateRows) private var alternateRows = true
    @AppStorage(PreferenceKey.highlightMatches) private var highlightMatches = true
    @AppStorage(PreferenceKey.defaultHeader) private var defaultHeader = true

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: Binding(
                    get: { appearance.appearance },
                    set: { appearance.set($0) }
                )) {
                    ForEach(AppAppearance.allCases) { option in
                        Label(option.displayName, systemImage: option.symbol).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                Text("System follows the macOS light or dark appearance.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } header: {
                Text("Appearance")
            }

            Section {
                Picker("Row height", selection: $rowHeight) {
                    Text("Compact").tag(24.0)
                    Text("Standard").tag(28.0)
                    Text("Comfortable").tag(32.0)
                }
                .pickerStyle(.segmented)

                Toggle("Show row numbers", isOn: $showRowNumbers)
                Toggle("Alternate row colors", isOn: $alternateRows)
                Toggle("Highlight search matches", isOn: $highlightMatches)
            } header: {
                Text("Table")
            }

            Section {
                Toggle("Treat the first row as a header", isOn: $defaultHeader)
                Text("This applies to newly opened files. Use the Format menu above the table to change an open file.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } header: {
                Text("Opening Files")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 500)
    }
}
