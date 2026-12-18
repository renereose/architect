import AppKit
import SwiftTerm

/// The terminal settings a view takes, read together so a pane that reads them is drawn again when one changes
/// (Preferences is observable) and hands them to its terminal (see LiveTerminal.apply).
struct TerminalLook: Equatable {
    var fontFamily: String, fontSize: Double, lineHeight: Double
    var cursorShape: String, cursorBlink: Bool, scrollback: Int
    var bell: String, copyOnSelect: Bool, optionAsMeta: Bool, gpu: Bool

    static var current: TerminalLook {
        let p = Preferences.shared
        return TerminalLook(fontFamily: p[.terminalFontFamily], fontSize: p[.terminalFontSize], lineHeight: p[.terminalLineHeight],
                            cursorShape: p[.terminalCursorShape], cursorBlink: p[.terminalCursorBlink], scrollback: p[.terminalScrollback],
                            bell: p[.terminalBell], copyOnSelect: p[.terminalCopyOnSelect], optionAsMeta: p[.terminalOptionAsMeta],
                            gpu: p[.terminalGPU] && ProcessInfo.processInfo.environment["ARCHITECT_TERMINAL_CPU"] == nil)
    }

    /// The named font, or the system's monospaced one when there is no name or no such font.
    var font: NSFont {
        let size = CGFloat(fontSize)
        return (fontFamily.isEmpty ? nil : NSFont(name: fontFamily, size: size)) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var cursor: CursorStyle {
        switch cursorShape {
        case "bar": cursorBlink ? .blinkBar : .steadyBar
        case "underline": cursorBlink ? .blinkUnderline : .steadyUnderline
        default: cursorBlink ? .blinkBlock : .steadyBlock
        }
    }

    var bellStyle: BellStyle {
        switch bell {
        case "off": .none
        case "visual": .visual  // SwiftTerm flashes the terminal itself
        default: .sound
        }
    }
}
