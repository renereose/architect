import SwiftUI

/// A worktree row: folder name, branch, when it last changed, a pill saying where it stands against main, size and the usual menu.
struct StorageWorktreeRow: View {
    let item: DiskItem
    let largest: Int64
    let roots: [String]

    /// The branch and the state, split from the model's "branch · state".
    private var parts: (branch: String, state: String) {
        let p = item.detail.components(separatedBy: " · ")
        return (p.first ?? "", p.dropFirst().joined(separator: " · "))
    }

    private var pill: (text: String, color: Color) {
        if item.merged == true { return ("In main", Theme.green) }
        if parts.state.contains("uncommitted") { return ("Uncommitted changes", Theme.error) }
        return (parts.state.isEmpty ? "Not in main" : parts.state, Theme.yellow)
    }

    var body: some View {
        var shown = item
        shown.name = URL(fileURLWithPath: item.path ?? item.name).lastPathComponent
        shown.detail = parts.branch
        return DiskRow(item: shown, largest: largest, roots: roots, inset: 0, bar: false, badge: pill)
    }
}
