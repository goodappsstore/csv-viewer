import SwiftUI

final class HoverState: ObservableObject {
    @Published var isHovering = false
}

final class DropTargetState: ObservableObject {
    @Published var isTargeted = false
}

enum Theme {
    static let brand = Color(red: 0.16, green: 0.43, blue: 0.95)
    static let brandDeep = Color(red: 0.09, green: 0.24, blue: 0.72)
    static let aqua = Color(red: 0.04, green: 0.66, blue: 0.60)
    static let violet = Color(red: 0.48, green: 0.34, blue: 0.88)

    static var window: Color { Color(nsColor: .windowBackgroundColor) }
    static var chrome: Color { Color(nsColor: .windowBackgroundColor) }
    static var content: Color { Color(nsColor: .controlBackgroundColor) }
    static var sidebar: Color { Color(nsColor: .windowBackgroundColor) }
    static var card: Color { Color(nsColor: .controlBackgroundColor) }
    static var field: Color { Color(nsColor: .textBackgroundColor) }
    static var border: Color { Color(nsColor: .separatorColor) }
    static var subtleBorder: Color { Color(nsColor: .separatorColor).opacity(0.55) }
    static var secondaryText: Color { Color(nsColor: .secondaryLabelColor) }
    static var tertiaryText: Color { Color(nsColor: .tertiaryLabelColor) }

    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 7

    @MainActor
    static func fileColor(for tab: FileTab) -> Color {
        if tab.isSample { return violet }
        return fileColor(forURL: tab.fileURL)
    }

    static func fileColor(forURL url: URL?) -> Color {
        switch url?.pathExtension.lowercased() {
        case "tsv", "tab":
            return brand
        case "psv", "pipe":
            return Color(red: 0.91, green: 0.45, blue: 0.12)
        default:
            return aqua
        }
    }
}

struct FileTypeIcon: View {
    var color: Color
    var size: CGFloat = 24
    var symbol: String = "tablecells"

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(color.opacity(0.14))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(color.opacity(0.18), lineWidth: 0.5)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(color)
            )
            .frame(width: size, height: size)
    }
}

struct IconButton: View {
    let systemName: String
    var help: String
    var isOn: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOn ? Theme.brand : Color.primary.opacity(disabled ? 0.3 : 0.78))
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(background)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hover.isHovering = $0 }
        .help(help)
        .accessibilityLabel(Text(help))
    }

    private var background: Color {
        if isOn { return Theme.brand.opacity(0.12) }
        if hover.isHovering && !disabled { return Color.primary.opacity(0.06) }
        return .clear
    }
}

struct KeyHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.55)
            .foregroundStyle(Theme.tertiaryText)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Theme.subtleBorder)
            .frame(height: 1)
    }
}

struct StatusChip: View {
    let icon: String?
    let text: String
    var help: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .help(help ?? text)
    }
}
