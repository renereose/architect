import SwiftUI

/// The General part of Settings: how the app looks and behaves, apart from its colors.
struct GeneralSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("UI").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(get: { Preferences.shared.tabNames }, set: { Preferences.shared.tabNames = $0 })) {
                    Text("Show tab names in the top bar").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                }
                .toggleStyle(.switch).tint(Theme.accent)
                Text("Off, only the current tab is named and the others are icons. On, every tab is named while the window is wide enough. Also in the View menu.")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        .padding(24).frame(width: 720, alignment: .topLeading)
        .background(Theme.bg)
    }
}
