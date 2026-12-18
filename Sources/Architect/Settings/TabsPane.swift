import SwiftUI

/// Settings › General › Tabs: every tab, plugin tabs too, in the bar's order, each with a switch to show it and arrows
/// to move it. Edits `general.tabOrder` and `general.hiddenTabs`, as the tab bar's own menus do.
struct TabsPane: View {
    private var prefs: Preferences { .shared }

    var body: some View {
        let entries = TabEntry.registry.all
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = TabBar.ordered(entries.map(\.id), order: prefs[.generalTabOrder])
        let hidden = Set(prefs[.generalHiddenTabs])
        VStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.element) { i, id in
                if let t = byID[id] {
                    if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, Space.l) }
                    HStack(spacing: Space.m) {
                        Image(systemName: t.icon).font(.ui(.body)).foregroundStyle(Theme.secondary).frame(width: 20)
                        Text(t.title).font(.ui(.large)).foregroundStyle(hidden.contains(id) ? Theme.secondary : Theme.primary)
                        Spacer(minLength: Space.m)
                        IconButton("chevron.up", "Move \(t.title) up") { prefs.set(.generalTabOrder, TabBar.move(id, by: -1, shown: all, all: all)) }
                            .disabled(i == 0)
                        IconButton("chevron.down", "Move \(t.title) down") { prefs.set(.generalTabOrder, TabBar.move(id, by: 1, shown: all, all: all)) }
                            .disabled(i == all.count - 1)
                        Toggle("Show \(t.title)", isOn: Binding(get: { !hidden.contains(id) }, set: { show in
                            prefs.set(.generalHiddenTabs, show ? prefs[.generalHiddenTabs].filter { $0 != id } : prefs[.generalHiddenTabs] + [id])
                        }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        .disabled(!hidden.contains(id) && all.count - hidden.count < 2)
                    }
                    .padding(.horizontal, Space.l).frame(height: Height.row)
                }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
    }
}
