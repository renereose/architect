import SwiftUI

/// The three things the side panel of the Code tab can be: the files, the search, the changes (with their number).
struct CodeSideSwitch: View {
    @EnvironmentObject private var code: CodeModel
    @ObservedObject var changes: CodeChangesModel
    let count: Int

    var body: some View {
        HStack(spacing: 2) {
            segment("Files", "folder", on: !code.searching && !changes.open) { code.searching = false; changes.open = false }
            segment("Search", "magnifyingglass", on: code.searching) { code.showSearch() }
            segment("Changes", "plusminus", on: changes.open, badge: count) { changes.showPanel() }
        }
        .padding(2).background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 2).padding(.bottom, 6)
    }

    private func segment(_ title: String, _ icon: String, on: Bool, badge: Int = 0, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).lineLimit(1)
                if badge > 0 {
                    Text("\(badge)").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15)
                        .background(Theme.accent, in: Capsule()).foregroundStyle(Theme.bg)
                }
            }
            .font(.system(size: 11.5, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Theme.primary : Theme.secondary)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.selected : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(badge > 0 ? "\(title), \(badge) changed" : title)
        .accessibilityLabel(badge > 0 ? "\(title), \(badge) changed files" : title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
