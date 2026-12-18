import SwiftUI
import AppKit

/// One setting: title and description on the left, the control for its kind on the right. A changed value has a dot
/// and Reset; in a project, a row the project sets is marked as overriding yours. A value in the file that could not
/// be used, or one just refused, shows why in the error color.
struct SettingRow: View {
    let setting: Setting
    let project: String?
    @State private var refused: String?

    var body: some View {
        let prefs = Preferences.shared
        let model = SettingRowModel(setting, prefs: prefs, project: project)
        let wide = model.control == .list || model.control == .map
        HStack(alignment: wide ? .top : .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(setting.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.primary)
                    if model.changed {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6)
                            .help(model.overrides ? "Set for this project" : "Changed from the default")
                            .accessibilityLabel(model.overrides ? "Set for this project" : "Changed")
                    }
                    if model.overrides {
                        Text("This project").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1))
                            .help("Overrides your setting in this project")
                    }
                }
                Text(setting.detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let why = refused ?? model.problem.map({ "The value in \(project == nil ? "settings.json" : ".architect/settings.json") is not used: it \($0)." }) {
                    Label(why, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(Theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingControl(model: model) { refused = model.set($0, prefs) }
            Group {
                if model.changed {
                    Button("Reset") { refused = model.reset(prefs) }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.secondary)
                        .help(project == nil ? "Back to the default" : "Remove this project's value; yours applies")
                        .accessibilityLabel("Reset \(setting.title)")
                } else {
                    Color.clear.frame(height: 1)  // keeps the column, without growing the row
                }
            }
            .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .help(setting.key)
        .contextMenu {
            Button(project == nil ? "Reset to Default" : "Remove Project Value") { refused = model.reset(prefs) }.disabled(!model.changed)
            Button("Copy Setting ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(setting.key, forType: .string)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
