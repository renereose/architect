import AppKit
import SwiftUI

/// The current theme's colors, by what they are for.
enum Theme {
    static var palette: Palette { Preferences.shared.current }
    private static func color(_ slot: Palette.Slot) -> Color { Color(hex: palette[slot]) }

    static var bg: Color { color(.bg) }
    static var card: Color { color(.card) }
    static var line: Color { color(.line) }          // borders and selected rows
    static var secondary: Color { color(.secondary) }
    static var primary: Color { color(.primary) }
    static var terminalText: Color { color(.text) }
    static var accent: Color { color(.accent) }
    static var onAccent: Color { on(.accent) }
    /// Text or a mark drawn on a fill of this slot's color: dark on a light fill, white on a dark one.
    static func on(_ slot: Palette.Slot) -> Color { Palette.luminance(palette[slot]) > 0.3 ? Color(hex: 0x1A1305) : .white }
    static var green: Color { color(.green) }
    static var blue: Color { color(.blue) }
    static var error: Color { color(.error) }
    static var purple: Color { color(.purple) }
    static var yellow: Color { color(.yellow) }
    static var teal: Color { color(.teal) }
    static var orange: Color { color(.orange) }
    static var window: Color { color(.window) }      // behind the panels: sidebar, header, gaps
    static var inset: Color { color(.inset) }        // text fields and logs
    static var selected: Color { color(.selected) }
    static var focus: Color { color(.focus) }        // border of the focused panel or field
    static var hover: Color { (palette.dark ? Color.white : .black).opacity(0.05) }
    static var pressed: Color { (palette.dark ? Color.white : .black).opacity(0.1) }
    static var scrim: Color { Color.black.opacity(palette.dark ? 0.4 : 0.2) }   // behind a floating panel
    static let barHeight: CGFloat = 34           // top row, centered on the window buttons
    static let trafficLights: CGFloat = 68       // room for the window buttons when the sidebar is hidden
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// Nil for a color that has no sRGB form.
    var hex: UInt32? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}
