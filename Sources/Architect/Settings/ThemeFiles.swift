import Foundation

/// Themes as files: Architect's own JSON both ways, and iTerm2 `.itermcolors` and Ghostty theme files in. A terminal
/// theme has 16 colors, a background, a foreground, a cursor and a selection; the slots it has no color for are mixed
/// from its background and foreground.
enum ThemeFiles {
    struct Unreadable: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// The theme as Architect writes it in settings.json: id, name, dark, and every color by slot.
    static func export(_ palette: Palette) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(palette)) ?? Data()
    }

    /// A theme read from a file, with a new id. `name` is used when the file names none: its file name, usually.
    static func read(_ data: Data, name: String) throws -> Palette {
        let text = String(data: data.prefix(256), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var palette: Palette
        if text.hasPrefix("{") {
            palette = try architect(data)
        } else if data.starts(with: Data("bplist".utf8)) || text.hasPrefix("<?xml") || text.contains("<plist") {
            palette = try iTerm(data, name: name)
        } else if let all = String(data: data, encoding: .utf8) {
            palette = try ghostty(all, name: name)
        } else {
            throw Unreadable(reason: notATheme)
        }
        palette.id = UUID().uuidString
        return palette
    }

    static let notATheme = "This is not a theme file Architect can read. It takes a theme exported from Architect (JSON), an iTerm2 .itermcolors file or a Ghostty theme."

    private static func architect(_ data: Data) throws -> Palette {
        guard let palette = try? JSONDecoder().decode(Palette.self, from: data) else {
            throw Unreadable(reason: "This JSON file is not an Architect theme: it needs an id, a name, dark (true or false) and colors.")
        }
        return palette
    }

    /// A property list of "Ansi 0 Color" … "Ansi 15 Color", "Background Color" and so on, each with red, green and
    /// blue components from 0 to 1.
    private static func iTerm(_ data: Data, name: String) throws -> Palette {
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            throw Unreadable(reason: "The file looks like an iTerm2 colors file, but it is not a property list that can be read.")
        }
        func color(_ key: String) -> UInt32? {
            guard let c = plist[key] as? [String: Any] else { return nil }
            func byte(_ k: String) -> UInt32 { UInt32((min(max((c[k] as? NSNumber)?.doubleValue ?? 0, 0), 1) * 255).rounded()) }
            return byte("Red Component") << 16 | byte("Green Component") << 8 | byte("Blue Component")
        }
        guard let bg = color("Background Color") else { throw Unreadable(reason: "The iTerm2 file has no Background Color.") }
        guard let fg = color("Foreground Color") else { throw Unreadable(reason: "The iTerm2 file has no Foreground Color.") }
        let ansi = (0..<16).map { color("Ansi \($0) Color") }
        return terminal(name: name, background: bg, foreground: fg, cursor: color("Cursor Color"), selection: color("Selection Color"), ansi: ansi)
    }

    /// Lines of `key = value`: `palette = 0=#1d1f21`, `background = 282a36`, `cursor-color`, `selection-background`.
    /// Other keys are left alone; `#` starts a comment line.
    private static func ghostty(_ text: String, name: String) throws -> Palette {
        var values: [String: UInt32] = [:]
        var ansi = [UInt32?](repeating: nil, count: 16)
        for (n, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces), value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key == "palette" {
                let parts = value.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, let i = Int(parts[0]), (0..<256).contains(i) else { throw Unreadable(reason: "Line \(n + 1): “\(value)” is not a palette entry like 0=#1d1f21.") }
                guard let c = hex(parts[1]) else { throw Unreadable(reason: "Line \(n + 1): “\(parts[1])” is not a color.") }
                if i < 16 { ansi[i] = c }
            } else if ["background", "foreground", "cursor-color", "selection-background"].contains(key) {
                guard let c = hex(value) else { throw Unreadable(reason: "Line \(n + 1): “\(value)” is not a color.") }
                values[key] = c
            }
        }
        if values.isEmpty && ansi.allSatisfy({ $0 == nil }) { throw Unreadable(reason: notATheme) }
        guard let bg = values["background"] else { throw Unreadable(reason: "The Ghostty theme sets no background.") }
        guard let fg = values["foreground"] else { throw Unreadable(reason: "The Ghostty theme sets no foreground.") }
        return terminal(name: name, background: bg, foreground: fg, cursor: values["cursor-color"], selection: values["selection-background"], ansi: ansi)
    }

    /// "#1d1f21", "1d1f21" or "#abc".
    static func hex(_ text: String) -> UInt32? {
        var s = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(s, radix: 16)
    }

    /// The palette slots from a terminal theme. Its 16 colors: red, green, yellow, blue, magenta and cyan are the status
    /// colors; black (light themes) or bright white (dark ones) is the title text; white (dark) or bright black (light)
    /// the small text; bright black the comments; bright red, green, yellow, blue, magenta and cyan the code colors.
    /// A missing color is Architect's own for that place.
    static func terminal(name: String, background bg: UInt32, foreground fg: UInt32, cursor: UInt32?, selection: UInt32?, ansi given: [UInt32?]) -> Palette {
        let dark = Palette.luminance(bg) < Palette.luminance(fg)
        let base = dark ? Palette.architectDark : .architectLight
        let ansi = (0..<16).map { i in given.indices.contains(i) ? given[i] ?? base.ansi[i] : base.ansi[i] }
        func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
            [16, 8, 0].reduce(UInt32(0)) { sum, shift in
                let x = Double(a >> shift & 0xFF), y = Double(b >> shift & 0xFF)
                return sum | UInt32((x + (y - x) * t).rounded()) << shift
            }
        }
        let colors: [Palette.Slot: UInt32] = [
            .window: mix(bg, 0x000000, dark ? 0.3 : 0.07), .bg: bg, .card: mix(bg, fg, 0.06),
            .inset: dark ? mix(bg, 0x000000, 0.2) : mix(bg, 0xFFFFFF, 0.6), .line: mix(bg, fg, 0.15),
            .selected: mix(bg, fg, 0.2), .focus: mix(bg, fg, 0.4),
            .primary: dark ? ansi[15] : ansi[0], .text: fg, .secondary: dark ? ansi[7] : ansi[8],
            .accent: cursor ?? ansi[3], .error: ansi[1], .green: ansi[2], .yellow: ansi[3], .blue: ansi[4], .purple: ansi[5], .teal: ansi[6],
            .orange: mix(ansi[1], ansi[3], 0.5), .selection: selection ?? mix(bg, ansi[4], 0.3), .comment: ansi[8],
            .tag: ansi[9], .string: ansi[10], .number: ansi[11], .attribute: ansi[12], .keyword: ansi[13], .type: ansi[14],
        ]
        return Palette(id: UUID().uuidString, name: name, dark: dark, colors: colors)
    }
}
