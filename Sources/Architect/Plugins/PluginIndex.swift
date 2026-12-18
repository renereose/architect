import Foundation

/// The public list of plugins, `plugins/index.json` in Architect's repository. Fetched only when the owner opens
/// Browse, and untrusted: every field of every entry is checked, an entry that fails is left out, and installing
/// one goes through the same download and review as any Git URL.
struct PluginIndex: Equatable {
    struct Entry: Identifiable, Equatable {
        let name: String
        /// An https:// Git address.
        let repository: String
        /// The plugin's folder inside the repository, when it is not at the top.
        let path: String?
        let description: String
        /// A short lowercase label, like "example" or "theme".
        let tag: String
        var id: String { name }
    }

    var entries: [Entry]
    /// Entries left out because a field was missing or not usable.
    var skipped: Int

    static let url = URL(string: "https://raw.githubusercontent.com/renereose/architect/main/plugins/index.json")!
    static let maxBytes = 512_000, maxEntries = 500

    /// Segments of letters, digits, dot, dash and underscore, none starting with a dot.
    static func validPath(_ s: String) -> Bool {
        s.count <= 200 && s.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            $0.range(of: "^[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}$", options: .regularExpression) != nil
        }
    }

    /// No control or format characters (line breaks, bidi overrides, zero-width marks), so a line reads as it is.
    static func plain(_ s: String) -> Bool { s.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } }

    static func parse(_ data: Data) -> Result<PluginIndex, PluginError> {
        guard data.count <= maxBytes else { return .failure(PluginError("The list is larger than \(maxBytes / 1000) KB.")) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = root["plugins"] as? [Any] else {
            return .failure(PluginError("The list is not in the expected form: an object with \"plugins\"."))
        }
        guard list.count <= maxEntries else { return .failure(PluginError("The list has more than \(maxEntries) entries.")) }
        var out = PluginIndex(entries: [], skipped: 0)
        for item in list {
            guard let e = entry(item), !out.entries.contains(where: { $0.name == e.name }) else { out.skipped += 1; continue }
            out.entries.append(e)
        }
        return .success(out)
    }

    private static func entry(_ item: Any) -> Entry? {
        guard let d = item as? [String: Any],
              let name = d["name"] as? String, PluginManifest.validName(name),
              let repository = d["repository"] as? String, repository.count <= 300, repository.hasPrefix("https://"),
              PluginInstaller.check(url: repository) == nil,
              let description = (d["description"] as? String)?.trimmingCharacters(in: .whitespaces), (1...300).contains(description.count), plain(description),
              let tag = d["tag"] as? String, tag.range(of: "^[a-z0-9][a-z0-9-]{0,23}$", options: .regularExpression) != nil
        else { return nil }
        let path = d["path"]
        guard path == nil || (path as? String).map(validPath) == true else { return nil }
        return Entry(name: name, repository: repository, path: path as? String, description: description, tag: tag)
    }

    /// Downloads and checks the list: no cookies or cache, at most `maxBytes`.
    static func fetch() async -> Result<PluginIndex, PluginError> {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return .failure(PluginError("The list could not be loaded (status \((response as? HTTPURLResponse)?.statusCode ?? 0))."))
            }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { return .failure(PluginError("The list is larger than \(maxBytes / 1000) KB.")) }
            }
            return parse(data)
        } catch {
            return .failure(PluginError("The list could not be loaded: \(error.localizedDescription)"))
        }
    }
}
