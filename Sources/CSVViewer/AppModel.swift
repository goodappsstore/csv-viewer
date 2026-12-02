import AppKit
import Foundation
import UniformTypeIdentifiers

struct RecentFile: Codable, Identifiable, Hashable {
    var path: String
    var name: String
    var lastOpened: Date

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    var directory: String {
        let path = url.deletingLastPathComponent().path
        return (path as NSString).abbreviatingWithTildeInPath
    }
}

enum SidePanel: String, Sendable {
    case none
    case inspector
    case filters
}

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var tabs: [FileTab] = [] {
        didSet { scheduleSessionSave() }
    }
    @Published var activeTabID: UUID? {
        didSet { scheduleSessionSave() }
    }
    @Published private(set) var recentFiles: [RecentFile] = []
    @Published var findRequest = 0
    @Published var isShowingGoToRow = false
    @Published var isShowingHelp = false
    @Published var sidePanel: SidePanel {
        didSet {
            UserDefaults.standard.set(sidePanel.rawValue, forKey: PreferenceKey.sidePanel)
        }
    }

    var isShowingInspector: Bool { sidePanel == .inspector }
    var isShowingFilters: Bool { sidePanel == .filters }
    @Published var alert: AppAlert?

    private let recentFilesKey = "recentFiles"
    private let maximumRecentFiles = 10
    private weak var mainWindow: NSWindow?
    private var sessionSaveTask: Task<Void, Never>?
    private var isRestoringSession = false
    /// Bumped whenever the user picks a different tab. Deferred open requests
    /// check it so an open that finishes after a tab switch cannot steal focus.
    private var tabSelectionToken = 0

    private init() {
        PreferenceKey.registerDefaults()
        if let stored = UserDefaults.standard.string(forKey: PreferenceKey.sidePanel),
           let panel = SidePanel(rawValue: stored) {
            sidePanel = panel
        } else if UserDefaults.standard.object(forKey: PreferenceKey.showInspector) != nil {
            // Migrate the old boolean preference.
            sidePanel = UserDefaults.standard.bool(forKey: PreferenceKey.showInspector) ? .inspector : .none
        } else {
            sidePanel = .inspector
        }
        loadRecentFiles()
        restoreSession()
    }

    var activeTab: FileTab? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    // MARK: - Opening

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open CSV Files"
        panel.message = "Choose one or more CSV, TSV, or delimited text files."
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true

        var types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText, .text]
        if let psv = UTType(filenameExtension: "psv") {
            types.append(psv)
        }
        if let tab = UTType(filenameExtension: "tab") {
            types.append(tab)
        }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK else { return }
        open(urls: panel.urls)
    }

    func open(urls: [URL]) {
        guard !urls.isEmpty else { return }

        var newTabs: [FileTab] = []
        var firstNewID: UUID?
        var failures: [String] = []
        var visitedPaths = Set<String>()

        for url in urls {
            guard url.isFileURL else {
                failures.append("“\(url.lastPathComponent)” is not a local file.")
                continue
            }

            let path = url.standardizedFileURL.path
            guard visitedPaths.insert(path).inserted else { continue }

            if let existing = tabs.first(where: { $0.fileURL?.standardizedFileURL.path == path }) {
                // A late duplicate open (for example a second Launch Services
                // event) must not pull the user back to a tab that is still
                // loading after they have moved on.
                if !(existing.isLoading && activeTabID != nil && activeTabID != existing.id) {
                    tabSelectionToken += 1
                    activeTabID = existing.id
                }
                touchRecent(path: existing.fileURL?.path ?? path, name: existing.displayName)
                continue
            }

            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                failures.append("“\(url.lastPathComponent)” couldn't be found or is a folder.")
                removeRecent(path: path)
                continue
            }

            let tab = FileTab(url: url)
            configureSessionTracking(for: tab)
            newTabs.append(tab)
            if firstNewID == nil { firstNewID = tab.id }
            touchRecent(path: url.path, name: tab.displayName)
        }

        if !newTabs.isEmpty {
            tabs.append(contentsOf: newTabs)
            if activeTabID == nil {
                activeTabID = firstNewID
            } else {
                let selectionToken = tabSelectionToken
                Task { [weak self] in
                    // If the user switched tabs before this activation landed,
                    // leave their choice alone: the new file keeps loading in
                    // the background and stays available in the tab strip.
                    guard let self,
                          self.tabSelectionToken == selectionToken,
                          let firstNewID else { return }
                    self.activeTabID = firstNewID
                }
            }
            for tab in newTabs {
                tab.load()
            }
        }

        if !failures.isEmpty {
            let title = failures.count == 1 ? "Couldn't Open File" : "Couldn't Open Some Files"
            alert = AppAlert(title: title, message: failures.joined(separator: "\n\n"))
        }
    }

    func openRecent(_ recent: RecentFile) {
        guard FileManager.default.fileExists(atPath: recent.path) else {
            removeRecent(path: recent.path)
            alert = AppAlert(
                title: "File Not Found",
                message: "“\(recent.name)” is no longer at this location:\n\(recent.path)"
            )
            return
        }
        open(urls: [recent.url])
    }

    func openSample() {
        if let existing = tabs.first(where: { $0.isSample }) {
            tabSelectionToken += 1
            activeTabID = existing.id
            return
        }
        let tab = FileTab(sample: ())
        tabs.append(tab)
        tabSelectionToken += 1
        activeTabID = tab.id
        tab.load()
    }

    /// Opens the pasteboard's text as a new unsaved tab.
    func newTabFromClipboard() {
        let pasteboard = NSPasteboard.general
        // Spreadsheet apps advertise a tab-separated type alongside plain text.
        let tabularType = NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text")
        guard let text = pasteboard.string(forType: .string)
            ?? pasteboard.string(forType: tabularType),
              !text.isEmpty else {
            alert = AppAlert(
                title: "Nothing to Paste",
                message: "Copy a table or delimited text first, then choose New Tab from Clipboard."
            )
            return
        }

        let isTabSeparated = pasteboard.availableType(from: [tabularType]) != nil
        let tab = FileTab(clipboardText: text, tabSeparated: isTabSeparated)
        tabs.append(tab)
        tabSelectionToken += 1
        activeTabID = tab.id
        tab.load()
    }

    func clearRecentFiles() {
        recentFiles = []
        persistRecentFiles()
    }

    // MARK: - Tabs

    func activateTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        tabSelectionToken += 1
        activeTabID = id
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = activeTabID == id
        saveSession()
        tabs.remove(at: index)
        tabSelectionToken += 1

        if tabs.isEmpty {
            activeTabID = nil
        } else if wasActive {
            let nextIndex = min(index, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
        }
    }

    func closeActiveTab() {
        guard let activeTabID else { return }
        closeTab(activeTabID)
    }

    func closeTabOrWindow() {
        guard let keyWindow = NSApp.keyWindow else { return }
        if keyWindow === mainWindow {
            if tabs.isEmpty {
                keyWindow.performClose(nil)
            } else {
                closeActiveTab()
            }
        } else {
            keyWindow.performClose(nil)
        }
    }

    func registerMainWindow(_ window: NSWindow?) {
        guard let window else { return }
        if mainWindow !== window {
            mainWindow = window
        }
        AppearanceController.shared.apply(to: window)
    }

    func selectNextTab(forward: Bool) {
        guard tabs.count > 1,
              let activeIndex = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        let offset = forward ? 1 : -1
        let nextIndex = (activeIndex + offset + tabs.count) % tabs.count
        tabSelectionToken += 1
        activeTabID = tabs[nextIndex].id
    }

    // MARK: - Commands

    func requestFind() {
        guard activeTab != nil else { return }
        findRequest += 1
    }

    func requestGoToRow() {
        guard activeTab?.viewRows.isEmpty == false else { return }
        isShowingGoToRow = true
    }

    func findNextMatch(forward: Bool) {
        guard let tab = activeTab, tab.hasActiveSearch else { return }
        tab.findMatch(forward: forward)
    }

    func toggleInspector() {
        sidePanel = isShowingInspector ? .none : .inspector
    }

    func toggleFilters() {
        sidePanel = isShowingFilters ? .none : .filters
    }

    func showFilters() {
        sidePanel = .filters
    }

    func hideSidePanel() {
        sidePanel = .none
    }

    func reloadActiveTab() {
        activeTab?.reload()
    }

    func revealActiveTabInFinder() {
        guard let url = activeTab?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func exportActiveTab() {
        guard let tab = activeTab, tab.table != nil, let data = tab.exportData() else { return }
        let panel = NSSavePanel()
        panel.title = "Export Current View"
        panel.message = "Export the rows currently shown in this tab as a CSV file."
        panel.prompt = "Export"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        let baseName = tab.displayedNameWithoutExtension
        panel.nameFieldStringValue = "\(baseName.isEmpty ? "CSV" : baseName)-export.csv"

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        Task { [weak self] in
            let text = await Task.detached(priority: .userInitiated) {
                CSVExporter.text(from: data)
            }.value
            do {
                try text.write(to: destination, atomically: true, encoding: .utf8)
            } catch {
                self?.alert = AppAlert(
                    title: "Export Failed",
                    message: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Recents

    private func touchRecent(path: String, name: String) {
        let recent = RecentFile(path: path, name: name, lastOpened: Date())
        recentFiles.removeAll { $0.path == path }
        recentFiles.insert(recent, at: 0)
        if recentFiles.count > maximumRecentFiles {
            recentFiles.removeLast(recentFiles.count - maximumRecentFiles)
        }
        persistRecentFiles()
    }

    private func removeRecent(path: String) {
        let count = recentFiles.count
        recentFiles.removeAll { $0.path == path }
        if recentFiles.count != count {
            persistRecentFiles()
        }
    }

    private func loadRecentFiles() {
        guard let data = UserDefaults.standard.data(forKey: recentFilesKey),
              let decoded = try? JSONDecoder().decode([RecentFile].self, from: data) else {
            recentFiles = []
            return
        }
        recentFiles = decoded.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func persistRecentFiles() {
        guard let data = try? JSONEncoder().encode(recentFiles) else { return }
        UserDefaults.standard.set(data, forKey: recentFilesKey)
    }

    // MARK: - Session restore

    private func configureSessionTracking(for tab: FileTab) {
        tab.onPersistentStateChange = { [weak self] in
            self?.scheduleSessionSave()
        }
    }

    private func scheduleSessionSave() {
        guard !isRestoringSession else { return }
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.saveSession()
        }
    }

    /// Persists the tab list, active tab, and per-file view state.
    func saveSession() {
        sessionSaveTask?.cancel()
        sessionSaveTask = nil
        guard !isRestoringSession else { return }

        let fileTabs = tabs.filter { $0.fileURL != nil }
        let paths = fileTabs.compactMap { $0.fileURL?.standardizedFileURL.path }
        UserDefaults.standard.set(paths, forKey: PreferenceKey.sessionTabs)
        UserDefaults.standard.set(
            activeTab?.fileURL?.standardizedFileURL.path ?? "",
            forKey: PreferenceKey.sessionActiveTab
        )

        var states = SessionStore.loadStates()
        let now = Date()
        for tab in fileTabs {
            guard let url = tab.fileURL,
                  let identity = SessionFileIdentity.make(for: url) else { continue }
            states[identity.key] = tab.persistedViewState(lastUsed: now)
        }
        SessionStore.persist(states)
    }

    private func restoreSession() {
        let defaults = UserDefaults.standard
        let storedPaths = defaults.stringArray(forKey: PreferenceKey.sessionTabs) ?? []
        guard !storedPaths.isEmpty else { return }

        isRestoringSession = true
        var restored: [FileTab] = []
        var seen = Set<String>()
        for storedPath in storedPaths {
            let path = URL(fileURLWithPath: storedPath).standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }
            let tab = FileTab(url: URL(fileURLWithPath: path))
            configureSessionTracking(for: tab)
            restored.append(tab)
        }

        if !restored.isEmpty {
            tabs = restored
            let activePath = defaults.string(forKey: PreferenceKey.sessionActiveTab) ?? ""
            activeTabID = restored.first {
                $0.fileURL?.standardizedFileURL.path == activePath
            }?.id ?? restored.first?.id
            for tab in restored {
                tab.load()
            }
        }
        isRestoringSession = false

        // Drop stale tabs from the saved session, mirroring recent-file pruning.
        if restored.count != storedPaths.count || restored.isEmpty {
            saveSession()
        }
    }
}
