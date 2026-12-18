import SwiftUI

/// A theme in small: the window with its sidebar and a panel of code, and the theme's name under it. Picked themes get
/// an accent ring. Used by the theme gallery in Settings and by the welcome wizard.
struct ThemeTile: View {
    let palette: Palette
    let selected: Bool

    var body: some View {
        VStack(spacing: Space.s) {
            sample.overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
            Text(palette.name.isEmpty ? "Untitled" : palette.name).font(.ui(.body, selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.primary : Theme.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private var sample: some View {
        let p = palette
        func bar(_ slot: Palette.Slot, _ width: CGFloat) -> some View { Capsule().fill(Color(hex: p[slot])).frame(width: width, height: 5) }
        return HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.s) { bar(.accent, 24); bar(.secondary, 30); bar(.secondary, 20) }.padding(.top, Space.m)
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.xs) { bar(.keyword, 18); bar(.text, 34) }
                HStack(spacing: Space.xs) { bar(.type, 26); bar(.string, 30) }
                HStack(spacing: Space.xs) { bar(.number, 12); bar(.comment, 48) }
            }
            .padding(Space.m).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: p[.bg]), in: RoundedRectangle(cornerRadius: Radius.m))
        }
        .padding(Space.m).frame(height: 88)
        .background(Color(hex: p[.window]), in: RoundedRectangle(cornerRadius: Radius.l))
    }
}
