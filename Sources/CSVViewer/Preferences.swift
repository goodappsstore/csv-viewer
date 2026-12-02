import Foundation

enum PreferenceKey {
    static let rowHeight = "table.rowHeight"
    static let showRowNumbers = "table.showRowNumbers"
    static let alternateRows = "table.alternateRows"
    static let highlightMatches = "table.highlightMatches"
    static let defaultHeader = "opening.defaultHeader"
    static let showInspector = "window.showInspector"
    static let sidePanel = "window.sidePanel"
    static let appearance = "appearance.theme"
    static let sessionTabs = "session.openTabs"
    static let sessionActiveTab = "session.activeTab"
    static let sessionFileStates = "session.fileStates"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            rowHeight: 28.0,
            showRowNumbers: true,
            alternateRows: true,
            highlightMatches: true,
            defaultHeader: true,
            showInspector: true,
            appearance: AppAppearance.system.rawValue,
            sessionTabs: [String](),
            sessionActiveTab: "",
            sessionFileStates: Data()
        ])
    }
}
