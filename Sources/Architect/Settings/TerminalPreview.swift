import SwiftUI
import AppKit

/// A few prompt lines drawn as the terminals would with the chosen font, size, line height, cursor and padding, in the
/// theme's colors. Plain drawing, not a terminal; it changes as the values do.
struct TerminalPreview: View {
    @Environment(\.settingsProject) private var project

    var body: some View {
        let prefs = Preferences.shared, p = Theme.palette
        let size = prefs[.terminalFontSize, project: project]
        let ns = NSFont(name: prefs[.terminalFontFamily, project: project], size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let line = (NSLayoutManager().defaultLineHeight(for: ns) * prefs[.terminalLineHeight, project: project]).rounded()
        let cell = ("M" as NSString).size(withAttributes: [.font: ns]).width
        func c(_ slot: Palette.Slot) -> Color { Color(hex: p[slot]) }
        func prompt(_ command: String) -> Text {
            Text("~/acme-shop ").foregroundColor(c(.blue)) + Text("main ").foregroundColor(c(.purple))
                + Text("❯ ").foregroundColor(c(.green)) + Text(command).foregroundColor(c(.text))
        }
        let lines: [Text] = [
            prompt("git status"),
            Text("On branch main").foregroundColor(c(.text)),
            Text(" M ").foregroundColor(c(.error)) + Text("Sources/Checkout.swift").foregroundColor(c(.text)),
            Text("?? ").foregroundColor(c(.green)) + Text("notes.md").foregroundColor(c(.text)),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { lines[$0].frame(height: line) }
            HStack(spacing: 0) {
                prompt("").frame(height: line)
                Cursor(shape: prefs[.terminalCursorShape, project: project], blink: prefs[.terminalCursorBlink, project: project],
                       color: c(.text), width: cell, height: line)
            }
        }
        .font(Font(ns)).lineLimit(1).fixedSize()
        .padding(CGFloat(prefs[.terminalPadding, project: project]))
        .frame(maxWidth: .infinity, maxHeight: 190, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)  // as tall as its lines, up to the cap
        .background(c(.bg))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement().accessibilityLabel("Terminal preview")
    }

    /// Block, bar or underline, blinking when asked.
    private struct Cursor: View {
        let shape: String
        let blink: Bool
        let color: Color
        let width: CGFloat
        let height: CGFloat

        var body: some View {
            if blink {  // redrawn only while it blinks
                TimelineView(.periodic(from: .now, by: 0.55)) { t in
                    mark.opacity(Int(t.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0 ? 1 : 0)
                }
            } else {
                mark
            }
        }

        private var mark: some View {
            ZStack(alignment: shape == "underline" ? .bottomLeading : .leading) {
                Color.clear.frame(width: width, height: height)
                Rectangle().fill(color)
                    .frame(width: shape == "bar" ? 2 : width, height: shape == "underline" ? 2 : height * 0.82)
                    .padding(.bottom, shape == "underline" ? height * 0.1 : 0)
            }
        }
    }
}
