import SwiftUI

/// The three things the side panel of the Code tab can be: the files, the search, the changes (with their number).
/// Words without icons, each segment as wide as its words need, so "Changes" and its count fit the narrowest panel.
struct CodeSideSwitch: View {
    @EnvironmentObject private var code: CodeModel
    @ObservedObject var changes: CodeChangesModel
    let count: Int

    var body: some View {
        HStack(spacing: Space.xxs) {
            segment("Files", on: !code.searching && !changes.open) { code.searching = false; changes.open = false }
            segment("Search", on: code.searching) { code.showSearch() }
            segment("Changes", on: changes.open, badge: count) { changes.showPanel() }
        }
        .padding(Space.xxs).background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
        .padding(.horizontal, Space.xxs).padding(.bottom, Space.s)
    }

    private func segment(_ title: String, on: Bool, badge: Int = 0, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Text(title).lineLimit(1).fixedSize()
                if badge > 0 {
                    Text("\(badge)").font(.ui(.tiny, .semibold)).padding(.horizontal, Space.xs).frame(minWidth: 16, minHeight: 15)
                        .background(Theme.accent, in: Capsule()).foregroundStyle(Theme.bg)
                }
            }
            .font(.ui(.caption, on ? .semibold : .regular))
            .foregroundStyle(on ? Theme.primary : Theme.secondary)
            .padding(.horizontal, Space.s).frame(maxWidth: .infinity, minHeight: Height.small)
            .background(RoundedRectangle(cornerRadius: Radius.s).fill(on ? Theme.selected : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle(radius: Radius.s))
        .help(badge > 0 ? "\(title), \(badge) changed" : title)
        .accessibilityLabel(badge > 0 ? "\(title), \(badge) changed files" : title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
