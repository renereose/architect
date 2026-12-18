import SwiftUI

/// A line of text, saved on Return or when the field loses focus, so a font name is not tried letter by letter.
struct TextControl: View {
    let setting: Setting
    let value: String
    let set: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let placeholder = { if case .string(let d) = setting.defaultValue, !d.isEmpty { d } else { "Default" } }()
        TextField(setting.title, text: $text, prompt: Text(placeholder).foregroundColor(Theme.secondary))
            .textFieldStyle(.plain).font(.system(size: 12.5))
            .padding(.horizontal, 8).frame(width: 230, height: 26)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
            .focused($focused)
            .onSubmit { if text != value { set(text) } }
            .onChange(of: focused) { if !focused, text != value { set(text) } }
            .onAppear { text = value }
            .onChange(of: value) { text = value }
            .accessibilityLabel(setting.title)
    }
}
