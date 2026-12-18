import AppKit

/// An installed Chromium browser Architect can drive.
struct ChromiumBrowser: Hashable {
    let name: String
    let bundleID: String
    let appURL: URL
    var executable: URL? { Bundle(url: appURL)?.executableURL }
}

/// The pure parts of using a Chromium browser instead of the built-in web view: which browsers there are, where its
/// profile lives, how it is started. Chromium is not embedded; Architect starts the owner's own browser with a profile
/// of its own and a debugging port, and drives it over the DevTools protocol (`ChromiumHost`).
enum ChromiumEngine {
    static let known: [(name: String, bundleID: String)] = [
        ("Google Chrome", "com.google.Chrome"), ("Chromium", "org.chromium.Chromium"), ("Brave", "com.brave.Browser"),
        ("Microsoft Edge", "com.microsoft.edgemac"), ("Arc", "company.thebrowser.Browser"), ("Vivaldi", "com.vivaldi.Vivaldi"),
        ("Opera", "com.operasoftware.Opera"),
    ]

    static let workspaceLookup: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }

    /// The known browsers that are installed. `lookup` finds an app by bundle id (injectable for the check).
    static func detect(lookup: (String) -> URL? = workspaceLookup) -> [ChromiumBrowser] {
        known.compactMap { k in lookup(k.bundleID).map { ChromiumBrowser(name: k.name, bundleID: k.bundleID, appURL: $0) } }
    }

    /// The browser the setting names: a known one, or any app picked with "Other…". Nil for "builtin" or an app that is gone.
    static func browser(bundleID: String, lookup: (String) -> URL? = workspaceLookup) -> ChromiumBrowser? {
        guard bundleID != "builtin", let url = lookup(bundleID) else { return nil }
        let name = known.first { $0.bundleID == bundleID }?.name ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return ChromiumBrowser(name: name, bundleID: bundleID, appURL: url)
    }

    /// `DevToolsActivePort`: the port on the first line, the browser's socket path on the second. Nil while the file is
    /// missing its second line, as it is for a moment while the browser writes it.
    static func parseActivePort(_ text: String?) -> (port: Int, path: String)? {
        guard let text else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.count >= 2, let port = Int(lines[0]), (1...65535).contains(port), !lines[1].isEmpty else { return nil }
        return (port, lines[1])
    }

    /// A folder per project, in the app's data folder: never the owner's own browser profile.
    static func profileDir(project: UUID, in data: URL = supportDir) -> URL {
        data.appendingPathComponent("browser-profiles", isDirectory: true).appendingPathComponent(project.uuidString, isDirectory: true)
    }

    /// Port 0 lets the system pick a free one, which the browser reports in `DevToolsActivePort`.
    static func arguments(profile: URL, address: String) -> [String] {
        ["--user-data-dir=\(profile.path)", "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check", address]
    }
}
