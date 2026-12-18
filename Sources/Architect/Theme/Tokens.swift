import AppKit
import SwiftUI

/// A step of the app's type scale, named by what it is for. The raw value is its size in points at the default text
/// size; `appearance.fontSizeOffset` adds points to body text, and every step grows and shrinks in proportion.
enum TextSize: Double {
    case glyph = 8      // marks inside small controls: chevrons, close crosses, dots
    case tiny = 10      // badges, counts, keys, small marks
    case caption = 11   // what goes beside or under a line
    case body = 12      // most text
    case large = 13     // row titles, fields, buttons in a dialog
    case title = 15     // titles of sheets and sections
    case display = 20   // the title of a page
    case hero = 26      // the icon of an empty page, one big number
}

extension Font {
    /// The app's text, at a step of the type scale.
    static func ui(_ size: TextSize = .body, _ weight: Font.Weight = .regular) -> Font {
        .system(size: Theme.points(size), weight: weight)
    }

    /// The same in the monospaced face: paths, hashes, numbers that line up, keys.
    static func mono(_ size: TextSize = .body, _ weight: Font.Weight = .regular) -> Font {
        .system(size: Theme.points(size), weight: weight, design: .monospaced)
    }
}

/// The spacing scale for padding and gaps, in points at regular density; compact and roomy scale it.
enum Space {
    static var xxs: CGFloat { Theme.dense(2) }
    static var xs: CGFloat { Theme.dense(4) }
    static var s: CGFloat { Theme.dense(6) }
    static var m: CGFloat { Theme.dense(8) }
    static var l: CGFloat { Theme.dense(12) }
    static var xl: CGFloat { Theme.dense(16) }
    static var xxl: CGFloat { Theme.dense(24) }
    static var xxxl: CGFloat { Theme.dense(48) }
}

/// Corner radii. They do not change with density.
enum Radius {
    static let s: CGFloat = 4     // marks, keys, chips, small buttons inside a row
    static let m: CGFloat = 6     // controls, rows, fields
    static let l: CGFloat = 10    // panels, cards, sheets
}

/// Heights of controls and bars, by density. The window's top row is fixed: see `Theme.barHeight`.
enum Height {
    static var small: CGFloat { Theme.step(24) }     // chips, tree rows, icon buttons, small tabs
    static var control: CGFloat { Theme.step(28) }   // text buttons, fields, tabs, menu rows
    static var row: CGFloat { Theme.step(32) }       // list rows with a second mark or line
    static var bar: CGFloat { Theme.step(34) }       // headers of panes and tool rows
    static var status: CGFloat { Theme.step(24) }    // the status bar under the editor
}

/// The two speeds of motion. Nil, so nothing animates, when Reduce Motion is on in the app or in the system.
enum Motion {
    static let fastSeconds = 0.12   // hover, press, a button showing up
    static let slowSeconds = 0.22   // panes, tabs, sheets, cards moving

    static var fast: Animation? { reduced ? nil : .easeOut(duration: fastSeconds) }
    static var slow: Animation? { reduced ? nil : .snappy(duration: slowSeconds) }
    static var reduced: Bool {
        Preferences.shared[.appearanceReduceMotion] || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

extension Theme {
    /// Points for a step of the type scale, at the owner's text size, to the half point.
    static func points(_ size: TextSize) -> CGFloat {
        let base = 12 + Double(Preferences.shared[.appearanceFontSizeOffset])
        return CGFloat((size.rawValue * base / 12 * 2).rounded() / 2)
    }

    /// -1 compact, 0 regular, 1 roomy.
    static var density: Int {
        switch Preferences.shared[.appearanceDensity] { case "compact": -1; case "roomy": 1; default: 0 }
    }

    /// A spacing at the current density, to the whole point.
    static func dense(_ v: CGFloat) -> CGFloat { (v * [0.75, 1, 1.25][density + 1]).rounded() }

    /// A height at the current density: 4 points less when compact, 4 more when roomy.
    static func step(_ v: CGFloat) -> CGFloat { v + CGFloat(density * 4) }
}
