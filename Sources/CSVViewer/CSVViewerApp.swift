import AppKit
import SwiftUI

@main
struct CSVViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppModel.shared

    var body: some Scene {
        Window("CSV Viewer", id: "main") {
            ContentView()
                .environmentObject(app)
        }
        .defaultSize(width: 1240, height: 800)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    app.presentOpenPanel()
                }
                .keyboardShortcut("o")

                Menu("Open Recent") {
                    ForEach(app.recentFiles) { recent in
                        Button(recent.name) {
                            app.openRecent(recent)
                        }
                    }
                    if !app.recentFiles.isEmpty {
                        Divider()
                        Button("Clear Menu") {
                            app.clearRecentFiles()
                        }
                    }
                }
                .disabled(app.recentFiles.isEmpty)

                Button("New Tab from Clipboard") {
                    app.newTabFromClipboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("Open Sample Dataset") {
                    app.openSample()
                }

                Divider()

                Button("Export Current View…") {
                    app.exportActiveTab()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(app.activeTab == nil)

                Divider()

                Button("Reload") {
                    app.reloadActiveTab()
                }
                .keyboardShortcut("r")
                .disabled(app.activeTab == nil)

                Button("Reveal in Finder") {
                    app.revealActiveTabInFinder()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(app.activeTab?.fileURL == nil)
            }

            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Find in Rows…") {
                    app.requestFind()
                }
                .keyboardShortcut("f")
                .disabled(app.activeTab == nil)

                Button("Find Next Match") {
                    app.findNextMatch(forward: true)
                }
                .keyboardShortcut("g")
                .disabled(app.activeTab?.hasActiveSearch != true)

                Button("Find Previous Match") {
                    app.findNextMatch(forward: false)
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(app.activeTab?.hasActiveSearch != true)

                Button("Go to Row…") {
                    app.requestGoToRow()
                }
                .keyboardShortcut("l")
                .disabled(app.activeTab?.viewRows.isEmpty ?? true)
            }

            CommandGroup(after: .sidebar) {
                Divider()
                Button("Toggle Inspector") {
                    app.toggleInspector()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(app.activeTab == nil)

                Button("Toggle Filters") {
                    app.toggleFilters()
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(app.activeTab == nil)

                Button("Clear All Filters") {
                    app.activeTab?.clearAllFilters()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(app.activeTab?.activeFilterCount ?? 0 == 0)

                Divider()

                Button("Next Tab") {
                    app.selectNextTab(forward: true)
                }
                .keyboardShortcut(.tab, modifiers: [.control])
                .disabled(app.tabs.count < 2)

                Button("Previous Tab") {
                    app.selectNextTab(forward: false)
                }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(app.tabs.count < 2)
            }

            CommandGroup(after: .toolbar) {
                AppearanceMenu()

                Divider()
            }

            CommandGroup(replacing: .help) {
                Button("CSV Viewer Help") {
                    app.isShowingHelp = true
                }
                .keyboardShortcut("?", modifiers: [.command])
            }
        }

        Settings {
            SettingsView()
        }
    }
}

private struct AppearanceMenu: View {
    @ObservedObject private var appearance = AppearanceController.shared

    var body: some View {
        Menu("Appearance") {
            ForEach(AppAppearance.allCases) { option in
                Button {
                    appearance.set(option)
                } label: {
                    if option == appearance.appearance {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }

            Divider()

            Button("Toggle Light / Dark") {
                appearance.toggleLightDark()
            }
            .keyboardShortcut("d", modifiers: [.command, .option])
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isClose = flags == .command
                && event.charactersIgnoringModifiers?.lowercased() == "w"
                && NSApp.modalWindow == nil
                && NSApp.keyWindow?.attachedSheet == nil
            guard isClose else { return event }
            if !event.isARepeat {
                Task { @MainActor in
                    AppModel.shared.closeTabOrWindow()
                }
            }
            return nil
        }

        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--sample") {
            Task { @MainActor in
                AppModel.shared.openSample()
            }
        } else {
            let filePaths = arguments.filter { !$0.hasPrefix("-") }
            if !filePaths.isEmpty {
                let urls = filePaths.map { URL(fileURLWithPath: $0) }
                Task { @MainActor in
                    AppModel.shared.open(urls: urls)
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.configureCloseMenuItem()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            AppModel.shared.open(urls: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveSession()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    private func configureCloseMenuItem() {
        // SwiftUI's standard Close item remains the only Cmd-W menu entry.
        // Point it at tab closing so mouse and keyboard behave consistently.
        guard let mainMenu = NSApp.mainMenu else { return }
        for topLevelItem in mainMenu.items {
            guard let submenu = topLevelItem.submenu else { continue }
            if let closeItem = submenu.items.first(where: {
                $0.keyEquivalent.lowercased() == "w"
                    && $0.keyEquivalentModifierMask == .command
            }) {
                closeItem.target = self
                closeItem.action = #selector(closeTabOrWindowAction(_:))
                return
            }
        }
    }

    @objc private func closeTabOrWindowAction(_ sender: Any?) {
        AppModel.shared.closeTabOrWindow()
    }
}
