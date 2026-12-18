import AppKit

/// What the tab bar shows: the tabs in the owner's order without the hidden ones (`general.tabOrder`,
/// `general.hiddenTabs`), names where there is room (`appearance.tabLabels`), and what does not fit in a menu.
/// Plugin tabs are tabs like the rest. Pure, so the self-test can run it.
enum TabBar {
    /// `ids` in the saved order: the saved ones first, as saved, then the rest as they came.
    static func ordered(_ ids: [String], order: [String]) -> [String] {
        order.filter(ids.contains) + ids.filter { !order.contains($0) }
    }

    /// The order after moving `id` one place left (-1) or right (1) among `shown`; hidden tabs keep their places.
    static func move(_ id: String, by step: Int, shown: [String], all: [String]) -> [String] {
        guard let i = shown.firstIndex(of: id), shown.indices.contains(i + step) else { return all }
        let other = shown[i + step]
        var list = all
        guard let a = list.firstIndex(of: id), let b = list.firstIndex(of: other) else { return all }
        list.swapAt(a, b)
        return list
    }

    struct Fit: Equatable {
        var shown: [String] = []
        var labeled: Set<String> = []
        var overflow: [String] = []
    }

    /// Which tabs fit in `width`, and which of them show their name. `widths` gives a tab's width with only its icon
    /// and with its name. "always" names every tab when all fit named, else only the current one; "active" names the
    /// current one; "never" none. What does not fit goes into the overflow menu, which takes `menuWidth`; the current
    /// tab always stays in the bar. A width of 0 (not measured yet) fits everything.
    static func fit(_ ids: [String], current: String, width: CGFloat, mode: String, menuWidth: CGFloat,
                    widths: (String) -> (icon: CGFloat, named: CGFloat)) -> Fit {
        func total(_ labeled: Set<String>) -> CGFloat { ids.reduce(0) { $0 + (labeled.contains($1) ? widths($1).named : widths($1).icon) } }
        if mode == "always", width == 0 || total(Set(ids)) <= width { return Fit(shown: ids, labeled: Set(ids)) }
        let labeled: Set<String> = mode == "never" || !ids.contains(current) ? [] : [current]
        if width == 0 || total(labeled) <= width { return Fit(shown: ids, labeled: labeled) }
        var room = width - menuWidth - (ids.contains(current) ? (labeled.isEmpty ? widths(current).icon : widths(current).named) : 0)
        var shown: [String] = []
        for id in ids where id != current {
            let w = widths(id).icon
            if w > room { break }
            room -= w
            shown.append(id)
        }
        if ids.contains(current) { shown.insert(current, at: ids.filter { $0 == current || shown.contains($0) }.firstIndex(of: current) ?? 0) }
        return Fit(shown: shown, labeled: labeled, overflow: ids.filter { !shown.contains($0) })
    }
}
