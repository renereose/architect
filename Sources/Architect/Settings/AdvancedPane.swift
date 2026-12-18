import SwiftUI
import AppKit

/// Where Architect keeps its data, settings.json to edit by hand, starting over, and what in the file could not be used.
struct AdvancedPane: View {
    @State private var confirming = false

    var body: some View {
        let prefs = Preferences.shared, file = supportDir.appendingPathComponent("settings.json")
        let exists = FileManager.default.fileExists(atPath: file.path)
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                line("Data folder", supportDir.path.abbreviatingHome) {
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([exists ? file : supportDir]) }
                }
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                line("settings.json", exists ? "Every setting as text. A change saved there applies at once." : "Not written yet: every setting has its default.") {
                    Button("Open settings.json") { NSWorkspace.shared.open(file) }.disabled(!exists)
                }
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                line("Reset all settings", "Every setting goes back to its default. Themes, projects and the Claude Code choice stay.") {
                    Button("Reset All…", role: .destructive) { confirming = true }
                        .disabled(!prefs.declarations.contains { prefs.isSet($0.key) })
                        .confirmationDialog("Reset all settings?", isPresented: $confirming) {
                            Button("Reset All Settings", role: .destructive) { Self.resetAll(prefs) }
                        } message: { Text("Every setting and every shortcut goes back to its default. Your themes and projects are kept.") }
                }
            }
            .buttonStyle(ArchButton())
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
            if !prefs.problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Problems in settings.json").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.error)
                    ForEach(prefs.problems, id: \.self) { p in
                        Text("\(p.key) \(p.reason).").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.error)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Each of these keeps its default until the file is fixed.").font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    /// Every declared setting back to its default; theme, custom themes and the Claude Code choice are not settings.
    static func resetAll(_ prefs: Preferences) {
        for s in prefs.declarations where prefs.isSet(s.key) { prefs.set(s.key, nil) }
    }

    private func line<C: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).textSelection(.enabled)
                    .lineLimit(2).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}
