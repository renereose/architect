import SwiftUI

/// One file of the Changes list: status letter, name and folder, the line counts, and the buttons for the file
/// (shown while the pointer is on the row or it is the highlighted one).
struct CodeChangeRow: View {
    let change: Change
    let selected: Bool
    let open: () -> Void
    let stage: () -> Void
    let unstage: () -> Void
    let revert: () -> Void
    @State private var hover = false

    var body: some View {
        let name = (change.path as NSString).lastPathComponent, dir = (change.path as NSString).deletingLastPathComponent
        HStack(spacing: Space.s) {
            Text(change.letter).font(.mono(.tiny, .bold)).foregroundStyle(color).frame(width: 12)
            Text(name).foregroundStyle(Theme.primary).lineLimit(1)
            if !dir.isEmpty { Text(dir).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.head) }
            Spacer(minLength: 2)
            if hover || selected {
                switch change.group {
                case .staged: small("minus.circle", "Unstage", unstage)
                case .unstaged: small("plus.circle", "Stage", stage); small("arrow.uturn.backward", "Revert\u{2026}", revert)
                case .untracked: small("plus.circle", "Stage", stage); small("trash", "Move to the Trash\u{2026}", revert)
                case .branch: EmptyView()
                }
            }
            counts
        }
        .font(.ui(.caption)).padding(.horizontal, Space.s).frame(height: Height.small)
        .hoverRow(selected: selected, radius: Radius.s)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .keyRow(radius: Radius.s, open)
        .help(change.oldPath.map { "\($0) \u{2192} \(change.path)" } ?? change.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(change.path), \(change.letter)")
    }

    @ViewBuilder private var counts: some View {
        if change.binary {
            Text("binary").foregroundStyle(Theme.secondary)
        } else if let a = change.added, let r = change.removed {
            HStack(spacing: Space.xs) {
                if a > 0 { Text("+\(a)").foregroundStyle(Theme.green) }
                if r > 0 { Text("\u{2212}\(r)").foregroundStyle(Theme.error) }
            }.font(.mono(.tiny))
        }
    }

    private func small(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.ui(.caption)).frame(width: 18, height: 18).contentShape(Rectangle()) }
            .buttonStyle(IconStyle()).help(help).accessibilityLabel(help)
    }

    private var color: Color {
        switch change.letter {
        case "A", "U": Theme.green
        case "D", "!": Theme.error
        case "R": Theme.blue
        default: Theme.accent
        }
    }
}
