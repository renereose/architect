import SwiftUI

/// The Tab names setting as a menu of its choices: in the View menu and the tab bar's right-click menu.
struct TabNamesPicker: View {
    var body: some View {
        let prefs = Preferences.shared
        Picker("Tab Names", selection: Binding(get: { prefs[.appearanceTabLabels] }, set: { prefs.set(.appearanceTabLabels, $0) })) {
            ForEach(Array(zip(Setting.appearanceTabLabels.options, Setting.appearanceTabLabels.optionTitles)), id: \.0) { Text($1).tag($0) }
        }
    }
}
