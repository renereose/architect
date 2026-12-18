import SwiftUI

/// ⇧⌘P: type to filter the commands, arrows to move, Return to run, Escape to close. Looks like Go to File.
struct CommandPalette: View {
    let registry: CommandRegistry
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var focused: Bool

    var body: some View {
        let list = CommandRegistry.filter(query, in: registry.commands, recent: registry.recent)
        VStack(spacing: 0) {
            TextField("Run a command…", text: $query)
                .textFieldStyle(.plain).font(.system(size: 14)).padding(14)
                .focused($focused)
                .onSubmit { if list.indices.contains(picked) { choose(list[picked]) } }
                .onKeyPress(.downArrow) { picked = min(picked + 1, max(list.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { picked = max(picked - 1, 0); return .handled }
                .onKeyPress(.escape) { registry.paletteOpen = false; return .handled }
                .onChange(of: query) { picked = 0 }
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                            HStack(spacing: 8) {
                                Text(c.title()).foregroundStyle(Theme.primary)
                                if let g = c.group { Text(g).foregroundStyle(Theme.secondary) }
                                Spacer(minLength: 0)
                                if let s = registry.shortcut(for: c) { Text(s.display).foregroundStyle(Theme.secondary) }
                            }
                            .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 8).frame(height: 28)
                            .hoverRow(selected: i == picked).onTapGesture { choose(c) }
                            .id(c.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: picked) { if list.indices.contains(picked) { proxy.scrollTo(list[picked].id) } }
            }
            .frame(maxHeight: 340)
        }
        .frame(width: 560)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.focus.opacity(0.6)))
        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
        .onAppear { focused = true }
    }

    private func choose(_ c: Command) {
        registry.paletteOpen = false
        registry.run(c)
    }
}
