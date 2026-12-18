import SwiftUI

/// Generated rows on one card, with a hairline between them. Used by the Settings window and the welcome wizard.
struct SettingsGroup: View {
    let settings: [Setting]
    let project: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(settings.enumerated()), id: \.element.key) { i, setting in
                if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) }
                SettingRow(setting: setting, project: project)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
    }
}
