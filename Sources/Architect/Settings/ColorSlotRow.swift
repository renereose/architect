import SwiftUI

/// One color of a theme: its name, its hex value and a color well. Both can be changed for a custom theme; a built-in
/// one shows them only. A hex value that is not a color goes back to the one in use.
struct ColorSlotRow: View {
    let slot: Palette.Slot
    let label: String
    let editable: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let themes = Preferences.shared, hex = String(format: "#%06X", themes.current[slot])
        HStack(spacing: 8) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.terminalText).lineLimit(1)
            Spacer(minLength: 4)
            if editable {
                TextField("Hex", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 6).frame(width: 74, height: 22)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { if !focused { commit() } }
                    .onAppear { text = hex }
                    .onChange(of: hex) { text = hex }
                    .accessibilityLabel("\(label), hex value")
                ColorPicker(label, selection: Binding(get: { Color(hex: themes.current[slot]) }, set: { new in
                    if let v = new.hex { themes.edit { $0[slot] = v } }
                }), supportsOpacity: false).labelsHidden().accessibilityLabel(label)
            } else {  // a disabled picker would show the color faded
                Text(hex).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled)
                RoundedRectangle(cornerRadius: 5).fill(Color(hex: themes.current[slot])).frame(width: 38, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.focus, lineWidth: 1))
                    .accessibilityLabel("\(label), \(hex)")
            }
        }
    }

    private func commit() {
        let themes = Preferences.shared
        guard let v = ThemeFiles.hex(text.trimmingCharacters(in: .whitespaces)) else { text = String(format: "#%06X", themes.current[slot]); return }
        if v != themes.current[slot] { themes.edit { $0[slot] = v } }
        text = String(format: "#%06X", v)
    }
}
