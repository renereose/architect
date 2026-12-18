import SwiftUI

/// The control for a setting's kind: a switch, a number with a stepper, a text field, a menu of choices, an editable
/// list or a two-column editor for a map. Each is labelled with the setting's title for VoiceOver.
struct SettingControl: View {
    let model: SettingRowModel
    let set: (SettingValue) -> Void

    var body: some View {
        let s = model.setting
        if let custom = SettingsPanes.shared.controls[s.key] {
            custom(model.project)
        } else { generated }
    }

    @ViewBuilder private var generated: some View {
        let s = model.setting
        switch model.control {
        case .toggle:
            Toggle(s.title, isOn: Binding(get: { model.value == .bool(true) }, set: { set(.bool($0)) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Theme.accent)
                .accessibilityLabel(s.title)
        case .stepper:
            NumberControl(setting: s, value: model.value, set: set)
        case .field:
            TextControl(setting: s, value: string, set: { set(.string($0)) })
        case .menu:
            Picker(s.title, selection: Binding(get: { string }, set: { set(.string($0)) })) {
                ForEach(Array(zip(s.options, s.optionTitles)), id: \.0) { option, title in Text(title).tag(option) }
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel(s.title)
        case .list:
            ListEditor(title: s.title, items: { if case .list(let l) = model.value { l } else { [] } }(), set: { set(.list($0)) })
        case .map:
            MapEditor(title: s.title, pairs: { if case .map(let m) = model.value { m } else { [:] } }(), set: { set(.map($0)) })
        }
    }

    private var string: String { if case .string(let v) = model.value { v } else { "" } }
}
