import SwiftUI
import Observation

/// A view of its own in a section of the Settings window, above the generated rows: the theme gallery, the shortcut
/// editor, a plugin's list. Another part of the app adds one with a single line, at launch or later:
/// `SettingsPanes.shared.add(SettingsPane(id: "plugins.list", section: "plugins", title: "Installed", icon: "shippingbox") { PluginList() })`
struct SettingsPane: Identifiable {
    let id: String
    let section: String
    let title: String
    let icon: String
    /// Extra words the search finds it by, besides its title.
    var keywords = ""
    /// Setting keys it edits itself, so they get no generated row.
    var settings: [String] = []
    /// Stays above the scrolling rows, for a live preview.
    var pinned = false
    let view: () -> AnyView

    init<V: View>(id: String, section: String, title: String, icon: String, keywords: String = "", settings: [String] = [],
                  pinned: Bool = false, @ViewBuilder view: @escaping () -> V) {
        self.id = id; self.section = section; self.title = title; self.icon = icon
        self.keywords = keywords; self.settings = settings; self.pinned = pinned
        self.view = { AnyView(view()) }
    }
}

/// Every custom pane, the app's own first. Observable, so a pane added while the window is open shows at once.
@MainActor @Observable
final class SettingsPanes {
    static let shared = SettingsPanes()

    private(set) var all: [SettingsPane] = [
        SettingsPane(id: "general.tabs", section: "general", title: "Tabs", icon: "rectangle.split.3x1",
                     keywords: "tab tabs order reorder hide hidden bar", settings: [Setting.generalTabOrder.key, Setting.generalHiddenTabs.key]) { TabsPane() },
        SettingsPane(id: "appearance.themes", section: "appearance", title: "Themes", icon: "swatchpalette",
                     keywords: "theme color colour palette import export itermcolors ghostty dark light") { ThemeSettingsView() },
        SettingsPane(id: "terminal.preview", section: "terminal", title: "Preview", icon: "eye", pinned: true) { TerminalPreview() },
        SettingsPane(id: "editor.preview", section: "editor", title: "Preview", icon: "eye", pinned: true) { EditorPreview() },
        SettingsPane(id: "keyboard.shortcuts", section: "keyboard", title: "Shortcuts", icon: "command",
                     keywords: "shortcut keys key binding hotkey command", settings: [Setting.keys.key]) { KeyboardPane() },
        SettingsPane(id: "agents.claude", section: "agents", title: "Claude Code", icon: "asterisk",
                     keywords: "claude hooks mcp connect agent") { ConnectClaudeView() },
        SettingsPane(id: "remote.computers", section: "remote", title: "Paired computers", icon: "desktopcomputer",
                     keywords: "pair pairing another computer pc windows connect number code") { RemotePane() },
        SettingsPane(id: "plugins.list", section: "plugins", title: "Plugins", icon: "puzzlepiece.extension",
                     keywords: "plugin extension install git url theme command share export") { PluginsSettingsView() },
        SettingsPane(id: "advanced.data", section: "advanced", title: "Data", icon: "folder",
                     keywords: "data folder settings.json reset problems file") { AdvancedPane() },
    ]

    /// A control of its own for one setting, in place of the generated one, in the window and in the welcome wizard.
    /// It gets the project's folder, or nil for the owner's own settings.
    private(set) var controls: [String: (String?) -> AnyView] = [
        Setting.browserEngine.key: { AnyView(BrowserEnginePicker(project: $0)) },
    ]

    func setControl<V: View>(for key: String, @ViewBuilder _ view: @escaping (String?) -> V) { controls[key] = { AnyView(view($0)) } }

    /// Adds a pane, or replaces the one with the same id.
    func add(_ pane: SettingsPane) {
        if let i = all.firstIndex(where: { $0.id == pane.id }) { all[i] = pane } else { all.append(pane) }
    }

    func remove(id: String) { all.removeAll { $0.id == id } }

    func panes(in section: String) -> [SettingsPane] { all.filter { $0.section == section } }

    /// Keys that panes edit themselves.
    var handledKeys: Set<String> { Set(all.flatMap(\.settings)) }
}
