import AppKit
import Observation

/// One entry of `panels` in plugin.json: an HTML page of the plugin shown as a project tab, an Overview card or a
/// terminal pane's button.
struct PluginPanel: Equatable {
    enum Place: String { case tab, overview, terminal }
    let id: String
    let place: Place
    let title: String
    /// An SF Symbol.
    let icon: String
    /// The page, relative to the plugin's folder.
    let page: String
    /// Points: the card's height, or the height of the popover a pane's button opens.
    var height: Double = 180

    /// Path segments of letters, digits, dot, dash and underscore, none starting with a dot; ends in .html.
    static func validPage(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        return s.hasSuffix(".html") && parts.count <= 8 && parts.allSatisfy {
            $0.range(of: "^[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil
        }
    }
}

extension Plugin {
    /// `panels` of plugin.json. A panel that cannot be used throws for the whole list, as the other files do.
    static func parsePanels(_ v: Any) throws -> [PluginPanel] {
        guard let list = v as? [[String: Any]] else { throw PluginError("must be a list of objects.") }
        var out: [PluginPanel] = []
        for (i, d) in list.enumerated() {
            let id = d["id"] as? String ?? ""
            guard PluginManifest.validName(id) else { throw PluginError("panel \(i + 1) needs an \"id\" of lowercase letters, digits and dashes.") }
            guard let place = PluginPanel.Place(rawValue: d["where"] as? String ?? "") else { throw PluginError("\(id): \"where\" must be \"tab\", \"overview\" or \"terminal\".") }
            guard let title = d["title"] as? String, !title.trimmingCharacters(in: .whitespaces).isEmpty, title.count <= 40,
                  title.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { throw PluginError("\(id) needs a \"title\" of 1 to 40 characters.") }
            guard let icon = d["icon"] as? String, NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else { throw PluginError("\(id): \"icon\" must be an SF Symbol.") }
            guard let page = d["page"] as? String, PluginPanel.validPage(page) else { throw PluginError("\(id): \"page\" must be an .html file inside the plugin, like \"panels/list.html\".") }
            var panel = PluginPanel(id: id, place: place, title: title, icon: icon, page: page)
            if let h = d["height"] {
                guard let h = h as? Double, (60...800).contains(h) else { throw PluginError("\(id): \"height\" must be a number from 60 to 800.") }
                panel.height = h
            }
            guard !out.contains(where: { $0.id == id }) else { throw PluginError("two panels are called \(id).") }
            out.append(panel)
        }
        return out
    }
}

/// A panel of a plugin that is on, as the app mounts it.
struct MountedPanel: Identifiable {
    /// The plugin's id (its folder path), for what the owner granted it.
    let plugin: String
    /// The plugin's name: its scheme's host, and who its changes to tasks are put down to.
    let name: String
    let title: String
    let folder: URL
    let panel: PluginPanel
    /// Set for a project's plugin: it shows in that project only.
    let project: UUID?
    var id: String { name + "/" + panel.id }
    var tab: ProjectTab { .plugin(name, panel.id) }
}

/// A list that the app's own entries start and plugins' entries join and leave while the app runs, by source
/// ("plugin:<name>"): the built-in entries first, in their order, then each source's in the order it joined.
@MainActor @Observable
final class Mounted<Entry> {
    @ObservationIgnored private let builtIn: [Entry]
    @ObservationIgnored private var joined: [(source: String, entries: [Entry])] = []
    private(set) var all: [Entry]

    init(_ builtIn: [Entry] = []) {
        self.builtIn = builtIn
        all = builtIn
    }

    /// Replaces what `source` added; an empty list takes it out.
    func replace(source: String, with entries: [Entry]) {
        let had = joined.contains { $0.source == source }
        guard had || !entries.isEmpty else { return }
        if let i = joined.firstIndex(where: { $0.source == source }) {
            if entries.isEmpty { joined.remove(at: i) } else { joined[i].entries = entries }
        } else {
            joined.append((source, entries))
        }
        all = builtIn + joined.flatMap(\.entries)
    }

    /// Without what plugins added in a paired computer's project: they work with this Mac's projects.
    func shown(in project: UUID) -> [Entry] { Remote.shared.computer(of: project) == nil ? all : builtIn }

    var sources: [String] { joined.map(\.source) }
}

extension MountedPanel {
    /// The terminal panes' buttons of the plugins that are on.
    @MainActor static let paneButtons = Mounted<MountedPanel>()
}
