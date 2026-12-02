import AppKit
import SwiftUI

/// How the app should pick between light and dark colors.
enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Applies the user's appearance choice to the app's windows and keeps it in sync
/// with the stored preference.
@MainActor
final class AppearanceController: ObservableObject {
    static let shared = AppearanceController()

    @Published private(set) var appearance: AppAppearance

    private init() {
        let stored = UserDefaults.standard.string(forKey: PreferenceKey.appearance)
        appearance = AppAppearance(rawValue: stored ?? "") ?? .system
        apply()
    }

    func set(_ newValue: AppAppearance) {
        guard newValue != appearance else { return }
        appearance = newValue
        UserDefaults.standard.set(newValue.rawValue, forKey: PreferenceKey.appearance)
        apply()
    }

    func toggleLightDark() {
        switch appearance {
        case .system:
            // Follow the system until the user explicitly picks a side.
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            set(isDark ? .light : .dark)
        case .light:
            set(.dark)
        case .dark:
            set(.light)
        }
    }

    /// Applies the appearance app-wide, which also covers panels, sheets, and
    /// the Settings window.
    func apply() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Called when a new window appears so it picks up the current choice.
    func apply(to window: NSWindow) {
        window.appearance = appearance.nsAppearance
    }
}
