import SwiftUI

/// One entry of a `TaskQuickMenu`.
struct TaskMenuItem: Identifiable {
    var id: String
    var title: String
    /// Shown on the right: a shortcut, a date, a count.
    var detail: String?
    var checked = false
    /// Stays open after it runs: a label toggled, a filter value, or an entry that opens another menu.
    var keepsOpen = false
    /// Made from what is typed, so it shows whatever the title.
    var always = false
    let run: () -> Void
}

/// The small menu of S, P, L, A, E, ⇧D, ⌘K and F: type to filter, arrows to move, Return to pick, Escape to close.
/// Looks like the command palette.
struct TaskQuickMenu: View {
    let title: String
    /// The entries for what is typed.
    let items: (String) -> [TaskMenuItem]
    let onClose: () -> Void
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var focused: Bool

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = items(query).filter { $0.always || q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) }
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary).padding([.horizontal, .top], 12)
            TextField("Type to filter…", text: $query)
                .textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8)
                .focused($focused)
                .onSubmit { if list.indices.contains(picked) { choose(list[picked]) } }
                .onKeyPress(.downArrow) { picked = min(picked + 1, max(list.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { picked = max(picked - 1, 0); return .handled }
                .onKeyPress(.escape) { onClose(); return .handled }
                .onChange(of: query) { picked = 0 }
                .accessibilityLabel(title)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accent)
                                    .opacity(item.checked ? 1 : 0).frame(width: 12)
                                Text(item.title).foregroundStyle(Theme.primary)
                                Spacer(minLength: 0)
                                if let d = item.detail { Text(d).foregroundStyle(Theme.secondary) }
                            }
                            .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 8).frame(height: 28)
                            .hoverRow(selected: i == picked).onTapGesture { choose(item) }
                            .accessibilityElement(children: .combine).accessibilityAddTraits(item.checked ? [.isButton, .isSelected] : .isButton)
                            .id(item.id)
                        }
                        if list.isEmpty { Text("Nothing matches.").font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(8) }
                    }
                    .padding(6)
                }
                .onChange(of: picked) { if list.indices.contains(picked) { proxy.scrollTo(list[picked].id) } }
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 360)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.focus.opacity(0.6)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .onAppear { focused = true }
    }

    private func choose(_ item: TaskMenuItem) {
        item.run()
        if !item.keepsOpen { onClose() }
    }
}
