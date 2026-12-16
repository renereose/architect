import Foundation

/// Pure helpers of the Browser tab.
enum BrowserScan {
    static func normalize(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if ["http://", "https://", "file://"].contains(where: { t.lowercased().hasPrefix($0) }) { return URL(string: t) }
        let local = ["localhost", "127.", "0.0.0.0", "[::1]"].contains { t.hasPrefix($0) } || t.allSatisfy(\.isNumber)
        if t.allSatisfy(\.isNumber) { return URL(string: "http://localhost:" + t) }
        return URL(string: (local ? "http://" : "https://") + t)
    }

    static func port(of url: URL?) -> Int? { url?.port }

    static func tabName(title: String, url: URL?) -> String {
        if !title.isEmpty { return title }
        guard let url else { return "New Tab" }
        guard let host = url.host(), !host.isEmpty else { return url.isFileURL ? url.lastPathComponent : url.absoluteString }
        return host + (url.port.map { ":" + String($0) } ?? "")
    }

    static func taskTitle(_ error: String) -> String {
        let first = error.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let one = first.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "Fix: " + String(one.prefix(80))
    }
}
