import Foundation

/// One theme: the colors of the app, the terminals and the code editor. Built-in and custom themes are the same thing.
struct Palette: Identifiable, Equatable {
    enum Slot: String, CaseIterable {
        case window, bg, card, inset, line, selected, focus
        case primary, text, secondary
        case accent, green, blue, error, purple, yellow, teal, orange
        case selection, comment, keyword, string, number, type, tag, attribute
    }

    var id: String
    var name: String
    /// Decides the look of system controls, menus and web pages, and what a color missing from a file falls back to.
    var dark: Bool
    var colors: [Slot: UInt32]
    /// The title of the plugin a theme comes from; nil for built-in and custom themes. A plugin's theme cannot be
    /// edited, only duplicated. Not saved.
    var source: String? = nil

    subscript(_ slot: Slot) -> UInt32 {
        get { colors[slot] ?? (dark ? Self.architectDark : Self.architectLight).colors[slot] ?? 0 }
        set { colors[slot] = newValue }
    }

    /// The terminal's 16 colors, in ANSI order: black, red, green, yellow, blue, magenta, cyan, white, then the bright ones.
    var ansi: [UInt32] {
        let hues: [Slot] = [.error, .green, .yellow, .blue, .purple, .teal]
        // "White" and "black" text has to stay readable, so on a light background they swap ends.
        let slots: [Slot] = [dark ? .window : .primary] + hues + [dark ? .text : .secondary]
            + [.secondary] + hues + [dark ? .primary : .secondary]
        return slots.map { self[$0] }
    }

    /// Relative luminance as WCAG defines it, 0 to 1.
    static func luminance(_ hex: UInt32) -> Double {
        func lin(_ shift: UInt32) -> Double {
            let c = Double(hex >> shift & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(16) + 0.7152 * lin(8) + 0.0722 * lin(0)
    }
}

/// In settings.json a color is "#RRGGBB" under its slot's name. Unknown names and bad values are skipped.
extension Palette: Codable {
    private enum Key: String, CodingKey { case id, name, dark, colors }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        dark = try c.decode(Bool.self, forKey: .dark)
        colors = [:]
        for (key, value) in try c.decode([String: String].self, forKey: .colors) {
            guard let slot = Slot(rawValue: key), value.count == 7, value.hasPrefix("#"), let hex = UInt32(value.dropFirst(), radix: 16) else { continue }
            colors[slot] = hex
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(dark, forKey: .dark)
        try c.encode(css, forKey: .colors)
    }

    /// Every color as "#RRGGBB" by slot name, for the file and for the code editor.
    var css: [String: String] {
        Dictionary(uniqueKeysWithValues: Slot.allCases.map { ($0.rawValue, String(format: "#%06X", self[$0])) })
    }
}

extension Palette {
    static let builtIn = [architectDark, architectLight, monokaiPro, dracula, nord, solarizedLight]

    static let architectDark = Palette(id: "architect-dark", name: "Architect Dark", dark: true, colors: [
        .window: 0x090C11, .bg: 0x0D1117, .card: 0x161B22, .inset: 0x0A0D12, .line: 0x21262D, .selected: 0x262C36, .focus: 0x4A5360,
        .primary: 0xE6E8EC, .text: 0xC9CED8, .secondary: 0x8B949E,
        .accent: 0xF0A53A, .green: 0x5FD08A, .blue: 0x6AA9FF, .error: 0xFF9A8A, .purple: 0xC792EA, .yellow: 0xE5C76B, .teal: 0x56B6C2, .orange: 0xF27A4B,
        .selection: 0x264F78, .comment: 0x7D8590, .keyword: 0xFF7B72, .string: 0xA5D6FF, .number: 0x79C0FF, .type: 0xFFA657, .tag: 0x7EE787, .attribute: 0x79C0FF,
    ])

    static let architectLight = Palette(id: "architect-light", name: "Architect Light", dark: false, colors: [
        .window: 0xEBEEF2, .bg: 0xFFFFFF, .card: 0xF6F8FA, .inset: 0xFFFFFF, .line: 0xD0D7DE, .selected: 0xDAE0E7, .focus: 0x8C959F,
        .primary: 0x1F2328, .text: 0x32383F, .secondary: 0x59636E,
        .accent: 0xB35900, .green: 0x1A7F37, .blue: 0x0969DA, .error: 0xCF222E, .purple: 0x8250DF, .yellow: 0x8A6100, .teal: 0x1B7C83, .orange: 0xBC4C00,
        .selection: 0xB6D7FF, .comment: 0x59636E, .keyword: 0xCF222E, .string: 0x0A3069, .number: 0x0550AE, .type: 0x953800, .tag: 0x116329, .attribute: 0x0550AE,
    ])

    /// After Monokai Pro by Wimer Hazenberg. The gray for small text is lighter than the original's, to stay readable on cards.
    static let monokaiPro = Palette(id: "monokai-pro", name: "Monokai Pro", dark: true, colors: [
        .window: 0x221F22, .bg: 0x2D2A2E, .card: 0x363337, .inset: 0x221F22, .line: 0x403E41, .selected: 0x4A474B, .focus: 0x727072,
        .primary: 0xFCFCFA, .text: 0xFCFCFA, .secondary: 0xA9A8A9,
        .accent: 0xFFD866, .green: 0xA9DC76, .blue: 0x78DCE8, .error: 0xFF6188, .purple: 0xAB9DF2, .yellow: 0xFFD866, .teal: 0x78DCE8, .orange: 0xFC9867,
        .selection: 0x5B595C, .comment: 0x727072, .keyword: 0xFF6188, .string: 0xFFD866, .number: 0xAB9DF2, .type: 0x78DCE8, .tag: 0xFF6188, .attribute: 0x78DCE8,
    ])

    static let dracula = Palette(id: "dracula", name: "Dracula", dark: true, colors: [
        .window: 0x1E1F29, .bg: 0x282A36, .card: 0x313442, .inset: 0x21222C, .line: 0x44475A, .selected: 0x44475A, .focus: 0x6272A4,
        .primary: 0xF8F8F2, .text: 0xF8F8F2, .secondary: 0xA6ADC8,
        .accent: 0xBD93F9, .green: 0x50FA7B, .blue: 0x8BE9FD, .error: 0xFF6E6E, .purple: 0xFF79C6, .yellow: 0xF1FA8C, .teal: 0x8BE9FD, .orange: 0xFFB86C,
        .selection: 0x44475A, .comment: 0x6272A4, .keyword: 0xFF79C6, .string: 0xF1FA8C, .number: 0xBD93F9, .type: 0x8BE9FD, .tag: 0xFF79C6, .attribute: 0x50FA7B,
    ])

    static let nord = Palette(id: "nord", name: "Nord", dark: true, colors: [
        .window: 0x272C36, .bg: 0x2E3440, .card: 0x3B4252, .inset: 0x292E39, .line: 0x434C5E, .selected: 0x4C566A, .focus: 0x6A7894,
        .primary: 0xECEFF4, .text: 0xD8DEE9, .secondary: 0xB0BACB,
        .accent: 0xEBCB8B, .green: 0xA3BE8C, .blue: 0x88C0D0, .error: 0xE08F97, .purple: 0xC6A0BF, .yellow: 0xEBCB8B, .teal: 0x8FBCBB, .orange: 0xDB9A85,
        .selection: 0x4C566A, .comment: 0x7C89A3, .keyword: 0x81A1C1, .string: 0xA3BE8C, .number: 0xC6A0BF, .type: 0x8FBCBB, .tag: 0x81A1C1, .attribute: 0x8FBCBB,
    ])

    /// Solarized's own accents are too pale for small text, so they are darker here.
    static let solarizedLight = Palette(id: "solarized-light", name: "Solarized Light", dark: false, colors: [
        .window: 0xEEE8D5, .bg: 0xFDF6E3, .card: 0xF7F0DC, .inset: 0xFFFBF0, .line: 0xDDD6C1, .selected: 0xE2DBC6, .focus: 0x93A1A1,
        .primary: 0x073642, .text: 0x3B525A, .secondary: 0x52676E,
        .accent: 0xB5400F, .green: 0x5F6E00, .blue: 0x1F6FA8, .error: 0xC62A27, .purple: 0x5F64B8, .yellow: 0x8A6800, .teal: 0x1E7F78, .orange: 0xBF4613,
        .selection: 0xD3DFDD, .comment: 0x7A8A8B, .keyword: 0x5F6E00, .string: 0x1E7F78, .number: 0xC72C77, .type: 0x8A6800, .tag: 0x1F6FA8, .attribute: 0x8A6800,
    ])
}
