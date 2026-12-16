import SwiftUI

/// A borderless icon button that lights up under the pointer.
struct IconButton: View {
    let icon: String
    let help: String
    var on = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    init(_ icon: String, _ help: String, on: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.help = help; self.on = on; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13))
                .foregroundStyle(on || (hover && enabled) ? Theme.primary : Theme.secondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Theme.selected : hover && enabled ? Theme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.35)
        .onHover { hover = $0 }
        .help(help).accessibilityLabel(help)
    }
}

/// The app's text buttons: quiet by default, filled with the accent when `primary`.
struct ArchButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: primary ? .semibold : .medium)).lineLimit(1)
            .foregroundStyle(primary ? Color(hex: 0x1A1305) : configuration.role == .destructive ? Theme.error : Theme.primary)
            .padding(.horizontal, 12).frame(minHeight: 26)
            .background(primary ? Theme.accent : Theme.selected, in: RoundedRectangle(cornerRadius: 6))
            .brightness(configuration.isPressed ? 0.12 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

private struct HoverRow: ViewModifier {
    let selected: Bool
    let radius: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(selected ? Theme.selected : hover ? Theme.hover : .clear))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

extension View {
    /// Row background: selected, or lit under the pointer.
    func hoverRow(selected: Bool = false, radius: CGFloat = 6) -> some View {
        modifier(HoverRow(selected: selected, radius: radius))
    }

    /// The rounded, bordered surface that terminals, the editor and the browser sit in.
    func panel(focused: Bool = false) -> some View {
        background(Theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
    }

    /// A plain text field in the app's style.
    func archField() -> some View {
        textFieldStyle(.plain).font(.system(size: 13))
            .padding(.horizontal, 10).frame(height: 30)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
    }
}
