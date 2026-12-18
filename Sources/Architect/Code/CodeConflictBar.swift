import SwiftUI

/// Shown over the editor when the open file changed on disk while it had unsaved edits: the owner picks a version.
struct CodeConflictBar: View {
    @EnvironmentObject private var code: CodeModel
    let path: String
    let disk: Loaded

    var body: some View {
        let name = (path as NSString).lastPathComponent
        HStack(spacing: Space.m) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
            Text(disk == .missing ? "\(name) was deleted while you were editing it." : "\(name) was changed by someone else while you were editing it.")
                .foregroundStyle(Theme.primary).lineLimit(2)
            Spacer(minLength: 8)
            Button(disk == .missing ? "Discard my edits" : "Use the new version") { Task { await code.takeDisk(path) } }
                .help(disk == .missing ? "" : "⌘Z brings your edits back")
            Button("Keep mine") { Task { await code.save(path, overwrite: true) } }.buttonStyle(ArchButton(primary: true))
                .help(disk == .missing ? "Writes the file again" : "Saves your text over the new version")
        }
        .font(.ui(.body))
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .background(Theme.accent.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
