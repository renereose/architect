import AppKit
import SwiftUI

/// The ring around the control that has keyboard focus.
struct FocusRing: View {
    var radius: CGFloat = Radius.m
    var on: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: radius + 2).strokeBorder(Theme.accent.opacity(on ? 0.75 : 0), lineWidth: 2)
            .padding(-2).allowsHitTesting(false)
    }
}

extension EnvironmentValues {
    /// Whether the button this is read in has keyboard focus. Buttons only take focus when the owner turns on keyboard
    /// navigation in System Settings; without it `isFocused` speaks of the nearest focusable view around the button (a
    /// board, a list), which must not ring every button in it.
    var buttonFocused: Bool { isFocused && NSApp.isFullKeyboardAccessEnabled }
}

/// A borderless icon button that lights up under the pointer.
struct IconButton: View {
    let icon: String
    let help: String
    var on = false
    let action: () -> Void

    init(_ icon: String, _ help: String, on: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.help = help; self.on = on; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(.large)).frame(width: Height.small, height: Height.small)
        }
        .buttonStyle(IconStyle(on: on))
        .help(help).accessibilityLabel(help)
    }
}

/// The look of `IconButton`, for buttons whose label is an icon or a mark that sit in bars and rows.
struct IconStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, on: on)
    }

    private struct Look: View {
        let configuration: Configuration
        let on: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.buttonFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(on || (hover && enabled) ? Theme.primary : Theme.secondary)
                .background(RoundedRectangle(cornerRadius: Radius.m).fill(
                    configuration.isPressed ? Theme.pressed : on ? Theme.selected : hover && enabled ? Theme.hover : .clear))
                .overlay(FocusRing(on: focused))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.35)
                .onHover { hover = $0 }
                .animation(Motion.fast, value: hover)
        }
    }
}

/// The app's text buttons: quiet by default, filled with the accent when `primary`.
struct ArchButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, primary: primary)
    }

    private struct Look: View {
        let configuration: Configuration
        let primary: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.buttonFocused) private var focused

        var body: some View {
            configuration.label
                .font(.ui(.body, primary ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(primary ? Theme.onAccent : configuration.role == .destructive ? Theme.error : Theme.primary)
                .padding(.horizontal, Space.l).frame(minHeight: Height.control)
                .background(primary ? Theme.accent : Theme.selected, in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).fill(configuration.isPressed ? Theme.pressed : hover && enabled ? Theme.hover : .clear))
                .overlay(FocusRing(on: focused))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .animation(Motion.fast, value: hover)
        }
    }
}

/// A button that is only words, like a link: quiet until the pointer is on it. `tint` colors it, the secondary text
/// color by default.
struct LinkStyle: ButtonStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, tint: tint)
    }

    private struct Look: View {
        let configuration: Configuration
        let tint: Color?
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.buttonFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(tint ?? (hover && enabled ? Theme.primary : Theme.secondary))
                .brightness(tint != nil && hover && enabled ? 0.08 : 0)
                .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
                .overlay(FocusRing(radius: Radius.s, on: focused))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// A tile, card or segment that draws its own background: dimmed while pressed, ringed when it has focus.
struct TileStyle: ButtonStyle {
    var radius = Radius.m

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, radius: radius)
    }

    private struct Look: View {
        let configuration: Configuration
        let radius: CGFloat
        @Environment(\.isEnabled) private var enabled
        @Environment(\.buttonFocused) private var focused

        var body: some View {
            configuration.label
                .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
                .overlay(FocusRing(radius: radius, on: focused))
                .contentShape(Rectangle())
        }
    }
}

/// A row that is a button: lit under the pointer, darker while pressed, ringed when it has focus.
struct RowStyle: ButtonStyle {
    var selected = false
    var radius = Radius.m

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, selected: selected, radius: radius)
    }

    private struct Look: View {
        let configuration: Configuration
        let selected: Bool
        let radius: CGFloat
        @Environment(\.buttonFocused) private var focused

        var body: some View {
            configuration.label.modifier(HoverRow(selected: selected, pressed: configuration.isPressed, focused: focused, radius: radius))
        }
    }
}

private struct HoverRow: ViewModifier {
    let selected: Bool
    var pressed = false
    var focused = false
    let radius: CGFloat
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(
                pressed ? Theme.pressed : selected ? Theme.selected : hover && enabled ? Theme.hover : .clear))
            .overlay(FocusRing(radius: radius, on: focused))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

/// A row that is not a Button, because it must stay draggable or take a double-click: a click runs `action`, and so
/// do Space and Return once it has keyboard focus (Tab reaches it when keyboard navigation is on, as for buttons).
/// A ring shows the focus.
private struct KeyRow: ViewModifier {
    let radius: CGFloat
    let action: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .onTapGesture(perform: action)
            .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
            .overlay(FocusRing(radius: radius, on: focused))
            .onKeyPress(keys: [.return, .space]) { _ in action(); return .handled }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private struct ArchField: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.ui(.large)).focused($focused)
            .padding(.horizontal, Space.m).frame(height: Height.control)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: 1).allowsHitTesting(false))
            .animation(Motion.fast, value: focused)
    }
}

extension View {
    /// A click, or Space and Return from the keyboard, runs `action`; see `KeyRow`.
    func keyRow(radius: CGFloat = Radius.m, _ action: @escaping () -> Void) -> some View {
        modifier(KeyRow(radius: radius, action: action))
    }

    /// Row background: selected, or lit under the pointer; `focused` rings it, for a row that takes keyboard focus itself.
    func hoverRow(selected: Bool = false, focused: Bool = false, radius: CGFloat = Radius.m) -> some View {
        modifier(HoverRow(selected: selected, focused: focused, radius: radius))
    }

    /// The rounded, bordered surface that terminals, the editor and the browser sit in.
    func panel(focused: Bool = false) -> some View {
        background(Theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: Radius.l))
            .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(focused ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
    }

    /// A plain text field in the app's style; its border takes the accent while it has the keyboard.
    func archField() -> some View { modifier(ArchField()) }
}
