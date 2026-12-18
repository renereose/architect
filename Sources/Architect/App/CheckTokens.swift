import Foundation

extension Check {
    /// The design tokens follow the text size and density settings, the tab bar follows Tab names, Reduce motion stops
    /// the animations; all go back afterwards.
    static func tokens() -> String? {
        let prefs = Preferences.shared
        defer { prefs.set(.appearanceFontSizeOffset, nil); prefs.set(.appearanceDensity, nil) }
        guard Theme.points(.body) == 12, Theme.points(.caption) == 11, Theme.points(.title) == 15,
              Space.m == 8, Height.control == 28, Radius.m == 6 else { return "defaults: body \(Theme.points(.body)), m \(Space.m), control \(Height.control)" }
        let order: [TextSize] = [.glyph, .tiny, .caption, .body, .large, .title, .display, .hero]
        prefs.set(.appearanceFontSizeOffset, 2)
        let sizes = order.map(Theme.points)
        guard Theme.points(.body) == 14, sizes == sizes.sorted(), Set(sizes).count == sizes.count else { return "text size +2: \(sizes)" }
        prefs.set(.appearanceDensity, "compact")
        let compact = (Space.m, Height.control, Height.bar)
        prefs.set(.appearanceDensity, "roomy")
        let roomy = (Space.m, Height.control, Height.bar)
        guard compact == (6, 24, 30), roomy == (10, 32, 38) else { return "density: compact \(compact), roomy \(roomy)" }
        guard prefs.set("appearance.density", .string("huge")) != nil else { return "a density that is not a choice was taken" }
        // Tab names: what the bar shows for each value of appearance.tabLabels, and what does not fit.
        defer { prefs.set(.appearanceTabLabels, nil) }
        let ids = ["a", "b", "c", "d"]
        func fit(_ width: CGFloat) -> TabBar.Fit {
            TabBar.fit(ids, current: "c", width: width, mode: prefs[.appearanceTabLabels], menuWidth: 10) { _ in (20, 60) }
        }
        guard prefs[.appearanceTabLabels] == "always", fit(240) == TabBar.Fit(shown: ids, labeled: Set(ids)),
              fit(200) == TabBar.Fit(shown: ids, labeled: ["c"]) else { return "tab names where there is room: \(fit(240)) \(fit(200))" }
        prefs.set(.appearanceTabLabels, "active")
        guard fit(240) == TabBar.Fit(shown: ids, labeled: ["c"]) else { return "tab names, current only: \(fit(240))" }
        prefs.set(.appearanceTabLabels, "never")
        guard fit(80) == TabBar.Fit(shown: ids, labeled: []),
              fit(60) == TabBar.Fit(shown: ["a", "c"], labeled: [], overflow: ["b", "d"]) else { return "no tab names, overflow: \(fit(80)) \(fit(60))" }
        guard TabBar.ordered(ids, order: ["d", "x", "b"]) == ["d", "b", "a", "c"],
              TabBar.move("c", by: -1, shown: ["a", "c", "d"], all: ids) == ["c", "b", "a", "d"],
              TabBar.move("a", by: -1, shown: ids, all: ids) == ids else { return "tab order" }
        prefs.set(.appearanceReduceMotion, true)
        defer { prefs.set(.appearanceReduceMotion, nil) }
        guard Motion.fast == nil, Motion.slow == nil else { return "Reduce motion still animates" }
        return nil
    }
}
