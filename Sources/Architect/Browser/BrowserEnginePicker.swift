import SwiftUI

/// Chooses what shows the Browser tab's pages: the built-in web view, or a Chromium browser the owner has installed.
/// `project` is a project's folder to set that project's own choice (with a way back to the app's), nil for the app's.
/// Settings mounts it in place of the plain text row of `browser.engine`.
struct BrowserEnginePicker: View {
    var project: String?
    @State private var found = ChromiumEngine.detect()

    private var prefs: Preferences { .shared }
    private var current: String { project.map { prefs[.browserEngine, project: $0] } ?? prefs[.browserEngine] }

    var body: some View {
        let id = current
        let shown = id == "builtin" ? "Built-in" : (ChromiumEngine.browser(bundleID: id)?.name ?? "\(id) (not installed)")
        VStack(alignment: .leading, spacing: Space.xs) {
            Menu {
                if project != nil { Button("Same as the app") { prefs.set(.browserEngine, nil, project: project) }; Divider() }
                Button("Built-in") { choose("builtin") }
                ForEach(found, id: \.bundleID) { b in Button(b.name) { choose(b.bundleID) } }
                Divider()
                Button("Other…", action: other)
            } label: {
                Text(project != nil && !prefs.isSet("browser.engine", project: project) ? "Same as the app (\(shown))" : shown)
            }
            .fixedSize()
            Text(id == "builtin" ? "Pages show inside Architect." : "Pages open in that browser's own window, on a profile of its own. Sign-in popups and extensions work.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary)
        }
        .onAppear { found = ChromiumEngine.detect() }
    }

    private func choose(_ id: String) { prefs.set(.browserEngine, id, project: project) }

    /// Any other Chromium-based browser: pick its app.
    private func other() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose a Chromium-based browser"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        choose(id)
    }
}
