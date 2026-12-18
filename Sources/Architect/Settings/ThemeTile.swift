import SwiftUI

/// A theme in small: the window with its sidebar and a panel of code, and the theme's name under it. Picked themes get
/// an accent ring. Used by the theme gallery in Settings and by the welcome wizard.
struct ThemeTile: View {
    let palette: Palette
    let selected: Bool

    var body: some View {
        VStack(spacing: 7) {
            sample.overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
            Text(palette.name.isEmpty ? "Untitled" : palette.name).font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.primary : Theme.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private var sample: some View {
        let p = palette
        func bar(_ slot: Palette.Slot, _ width: CGFloat) -> some View { Capsule().fill(Color(hex: p[slot])).frame(width: width, height: 5) }
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) { bar(.accent, 24); bar(.secondary, 30); bar(.secondary, 20) }.padding(.top, 9)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) { bar(.keyword, 18); bar(.text, 34) }
                HStack(spacing: 5) { bar(.type, 26); bar(.string, 30) }
                HStack(spacing: 5) { bar(.number, 12); bar(.comment, 48) }
            }
            .padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: p[.bg]), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(8).frame(height: 88)
        .background(Color(hex: p[.window]), in: RoundedRectangle(cornerRadius: 9))
    }
}
