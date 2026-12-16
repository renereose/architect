import SwiftUI

/// The Themes part of Settings: pick a theme, or copy one and change its colors. Every change shows in the whole app at once.
struct ThemeSettingsView: View {
    private let themes = Preferences.shared
    @State private var deleting = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        heading("Built in")
                        ForEach(Palette.builtIn) { row($0) }
                        if !themes.custom.isEmpty {
                            heading("Yours").padding(.top, 10)
                            ForEach(themes.custom) { row($0) }
                        }
                    }
                }
                Button("New theme", action: themes.duplicate).buttonStyle(ArchButton()).help("Starts as a copy of the selected theme")
            }
            .padding(12).frame(width: 230)
            .background(Theme.window)
            ScrollView { colors.padding(20) }
                .id(themes.current.id)  // a color well must not carry over to another theme
        }
        .frame(width: 720, height: 660)
        .background(Theme.bg)
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary).padding(.leading, 8).padding(.bottom, 2)
    }

    private func row(_ p: Palette) -> some View {
        Button { themes.select(p) } label: {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach([Palette.Slot.accent, .keyword, .string, .type], id: \.self) { Circle().fill(Color(hex: p[$0])).frame(width: 6, height: 6) }
                }
                .frame(width: 44, height: 20)
                .background(Color(hex: p[.bg]), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(hex: p[.focus]), lineWidth: 1))
                Text(p.name.isEmpty ? "Untitled" : p.name).font(.system(size: 13)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 32)
            .hoverRow(selected: p.id == themes.current.id)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(p.id == themes.current.id ? .isSelected : [])
    }

    private var colors: some View {
        let current = themes.current, custom = themes.isCustom(current.id)
        return VStack(alignment: .leading, spacing: 18) {
            if custom {
                HStack(spacing: 10) {
                    TextField("Name", text: Binding(get: { current.name }, set: { new in themes.edit { $0.name = new } })).archField()
                    Picker("Appearance", selection: Binding(get: { current.dark }, set: { new in themes.edit { $0.dark = new } })) {
                        Text("Dark").tag(true)
                        Text("Light").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("How menus, system controls and web pages look")
                    Button("Delete", role: .destructive) { deleting = true }.buttonStyle(ArchButton())
                        .confirmationDialog("Delete the theme \"\(current.name)\"?", isPresented: $deleting) {
                            Button("Delete", role: .destructive, action: themes.deleteCurrent)
                        } message: { Text("This can't be undone.") }
                }
            } else {
                HStack {
                    Text(current.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
                    Spacer()
                    Text("Built in. Make a new theme from it to change colors.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                .frame(height: 30)
            }
            ForEach(Self.groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], spacing: 6) {
                        ForEach(group.slots, id: \.slot) { slot, label in
                            HStack {
                                Text(label).font(.system(size: 13)).foregroundStyle(Theme.terminalText)
                                Spacer()
                                if custom {
                                    ColorPicker(label, selection: color(slot), supportsOpacity: false).labelsHidden()
                                } else {  // a disabled picker would show the color faded
                                    RoundedRectangle(cornerRadius: 5).fill(Color(hex: current[slot])).frame(width: 38, height: 18)
                                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.focus, lineWidth: 1))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func color(_ slot: Palette.Slot) -> Binding<Color> {
        Binding(get: { Color(hex: themes.current[slot]) }, set: { new in if let hex = new.hex { themes.edit { $0[slot] = hex } } })
    }

    static let groups: [(title: String, slots: [(slot: Palette.Slot, label: String)])] = [
        ("Surfaces", [(.window, "Window"), (.bg, "Panels, terminal, code"), (.card, "Cards"), (.inset, "Text fields"),
                      (.line, "Borders"), (.selected, "Selected rows"), (.focus, "Focused border")]),
        ("Text", [(.primary, "Titles"), (.text, "Body, terminal, code"), (.secondary, "Small text")]),
        ("Accent and status, also in the terminal", [(.accent, "Accent"), (.error, "Red"), (.orange, "Orange"), (.yellow, "Yellow"),
                                                    (.green, "Green"), (.teal, "Teal"), (.blue, "Blue"), (.purple, "Purple")]),
        ("Code", [(.keyword, "Keywords"), (.string, "Strings"), (.number, "Numbers"), (.type, "Types"), (.tag, "Tags and JSON keys"),
                  (.attribute, "Attributes"), (.comment, "Comments, line numbers"), (.selection, "Selection")]),
    ]
}
