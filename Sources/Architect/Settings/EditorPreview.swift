import SwiftUI
import AppKit

/// A short piece of code in the chosen editor font, size, line height, tab size and line numbers, in the theme's code
/// colors. It changes as the values do.
struct EditorPreview: View {
    @Environment(\.settingsProject) private var project

    var body: some View {
        let prefs = Preferences.shared, p = Theme.palette
        let size = prefs[.editorFontSize, project: project]
        // The setting is a CSS list for the web editor; the first font of it that this Mac has is shown.
        let names = prefs[.editorFontFamily, project: project].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"'"))) }
        let ns = names.lazy.compactMap { NSFont(name: $0, size: size) }.first ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let line = (size * prefs[.editorLineHeight, project: project]).rounded()
        let tab = String(repeating: " ", count: prefs[.editorTabSize, project: project])
        let numbers = prefs[.editorLineNumbers, project: project]
        func c(_ slot: Palette.Slot) -> Color { Color(hex: p[slot]) }
        func t(_ s: String, _ slot: Palette.Slot = .text) -> Text { Text(s).foregroundColor(c(slot)) }
        let code: [Text] = [
            t("// Totals in cents, so rounding never drifts.", .comment),
            t("struct ", .keyword) + t("Invoice", .type) + t(" {"),
            t(tab) + t("let ", .keyword) + t("currency = ") + t("\"EUR\"", .string),
            t(tab) + t("var ", .keyword) + t("cents: ") + t("Int", .type) + t(" = ") + t("0", .number),
            t("}"),
        ]
        let cursorLine = 2
        return HStack(alignment: .top, spacing: Space.l) {
            if numbers != "off" {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(code.indices, id: \.self) { i in
                        let n = numbers == "relative" && i != cursorLine ? abs(i - cursorLine) : i + 1
                        Text("\(n)").foregroundColor(i == cursorLine ? c(.text) : c(.comment)).frame(height: line)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(code.indices, id: \.self) { code[$0].frame(height: line) }
            }
            Spacer(minLength: 0)
            if prefs[.editorMinimap, project: project] {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach([30, 18, 26, 34, 6, 0, 22, 14] as [CGFloat], id: \.self) { w in
                        Capsule().fill(c(.comment).opacity(0.45)).frame(width: w, height: 2)
                    }
                }
                .padding(.top, Space.xs)
            }
        }
        .font(Font(ns)).lineLimit(1).fixedSize(horizontal: false, vertical: true)
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: 190, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)  // as tall as its lines, up to the cap
        .background(c(.bg))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement().accessibilityLabel("Editor preview")
    }
}
