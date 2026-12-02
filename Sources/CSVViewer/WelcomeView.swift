import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                Spacer(minLength: 22)

                header

                Spacer(minLength: 22)

                HStack(alignment: .top, spacing: 18) {
                    dropZone
                    recentFiles
                }
                .frame(maxWidth: 980)
                .frame(height: 300)

                Spacer(minLength: 18)

                featureStrip

                Spacer(minLength: 22)
            }
            .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var background: some View {
        ZStack {
            Theme.window
            LinearGradient(
                colors: [Theme.brand.opacity(0.085), Theme.window.opacity(0)],
                startPoint: .topLeading,
                endPoint: .center
            )
            RadialGradient(
                colors: [Theme.aqua.opacity(0.055), Color.clear],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 540
            )
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Theme.brand, Theme.brandDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 78, height: 78)
                    .shadow(color: Theme.brand.opacity(0.28), radius: 18, x: 0, y: 8)

                Image(systemName: "tablecells")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 4) {
                Text("CSV Viewer")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.7)

                Text("Open, explore, and understand your delimited data.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 18)

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Theme.brand.opacity(0.09))
                        .frame(width: 54, height: 54)
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.brand)
                }

                VStack(spacing: 3) {
                    Text("Drop CSV files here")
                        .font(.system(size: 15.5, weight: .semibold))
                    Text("CSV, TSV, and other delimited text files")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }

                HStack(spacing: 7) {
                    Button("Choose Files…") {
                        app.presentOpenPanel()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    KeyHint(text: "⌘O")
                }

                Divider()
                    .frame(width: 210)
                    .padding(.vertical, 2)

                Button {
                    app.openSample()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Explore Sample Data")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.brand)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 18)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    Theme.brand.opacity(0.28),
                    style: StrokeStyle(lineWidth: 1.4, dash: [7, 5])
                )
        )
    }

    private var recentFiles: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(text: "Recent Files")
                Spacer()
                if !app.recentFiles.isEmpty {
                    Button("Clear") {
                        app.clearRecentFiles()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .help("Clear recent files")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Hairline()

            if app.recentFiles.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(Theme.tertiaryText)
                    Text("No recent files")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                    Text("Files you open will appear here.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(app.recentFiles) { recent in
                            RecentFileRow(recent: recent)
                        }
                    }
                    .padding(6)
                }
            }
        }
        .frame(width: 366)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.subtleBorder, lineWidth: 1)
        )
    }

    private var featureStrip: some View {
        HStack(spacing: 18) {
            feature(icon: "bolt.fill", text: "Fast on large files")
            dot
            feature(icon: "line.3.horizontal.decrease", text: "Responsive filtering")
            dot
            feature(icon: "arrow.up.arrow.down", text: "Type-aware sorting")
            dot
            feature(icon: "sidebar.right", text: "Row inspector")
        }
        .font(.system(size: 10.5))
        .foregroundStyle(Theme.secondaryText)
    }

    private var dot: some View {
        Circle()
            .fill(Theme.tertiaryText.opacity(0.55))
            .frame(width: 2.5, height: 2.5)
    }

    private func feature(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
            Text(text)
        }
    }
}

private struct RecentFileRow: View {
    @EnvironmentObject private var app: AppModel
    let recent: RecentFile
    @StateObject private var hover = HoverState()

    var body: some View {
        Button {
            app.openRecent(recent)
        } label: {
            HStack(spacing: 9) {
                FileTypeIcon(color: Theme.fileColor(forURL: recent.url), size: 25)

                VStack(alignment: .leading, spacing: 1) {
                    Text(recent.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(recent.directory)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .opacity(hover.isHovering ? 1 : 0.55)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hover.isHovering ? Color.primary.opacity(0.05) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hover.isHovering = hovering
        }
        .help(recent.path)
    }
}
