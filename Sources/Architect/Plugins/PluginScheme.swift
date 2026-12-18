import Foundation
import WebKit

/// Serves one plugin's files to its panel as `architect-plugin://<plugin name>/<path>`, and nothing else: another
/// host, a hidden file, `..`, or a path that leads out of the plugin's folder once links are followed is refused.
/// Every answer carries the panel's Content-Security-Policy, so the page cannot load from anywhere else either.
final class PluginScheme: NSObject, WKURLSchemeHandler {
    static let scheme = "architect-plugin"
    let name: String
    let root: URL
    let network: Bool

    init(name: String, folder: URL, network: Bool) {
        self.name = name
        root = folder.resolvingSymlinksInPath().standardizedFileURL
        self.network = network
    }

    /// The page's address.
    static func url(_ name: String, _ page: String) -> URL? { URL(string: "\(scheme)://\(name)/\(page)") }

    /// What the panel may load besides its own files: nothing, or with `network` any http(s) and ws(s) address.
    /// Inline scripts and styles are allowed (a panel is one page); frames, forms and `<base>` are not.
    static func policy(network: Bool) -> String {
        let net = network ? " http: https:" : "", sockets = network ? " http: https: ws: wss:" : ""
        return "default-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:\(net); connect-src 'self' data: blob:\(sockets); "
            + "frame-src 'self'; child-src 'self' blob:; worker-src 'self' blob:; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"
    }

    enum Refusal: Error, Equatable { case notFound, refused }

    /// The file for `url`, or why not. Reads nothing.
    static func file(for url: URL, name: String, root: URL) -> Result<URL, Refusal> {
        guard url.scheme == scheme, url.host == name, url.user == nil, url.port == nil else { return .failure(.refused) }
        let path = url.path  // percent escapes decoded: %2F is a slash and %2E%2E is .. here, and refused below
        guard path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return .failure(.refused) }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return .failure(.refused) }
        let real = root.appendingPathComponent(parts.joined(separator: "/")).resolvingSymlinksInPath().standardizedFileURL
        guard real.path.hasPrefix(root.path + "/") else { return .failure(.refused) }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDir), !isDir.boolValue else { return .failure(.notFound) }
        return .success(real)
    }

    static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "json", "map": "application/json; charset=utf-8"
        case "txt", "md": "text/plain; charset=utf-8"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "ico": "image/x-icon"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        case "wasm": "application/wasm"
        default: "application/octet-stream"
        }
    }

    // ponytail: the file is checked, then read by its resolved path; a link swapped in between those two steps is
    // read. Only something already able to write into the plugin's folder could do that.
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        let headers = ["Content-Security-Policy": Self.policy(network: network), "X-Content-Type-Options": "nosniff",
                       "Cache-Control": "no-store", "X-DNS-Prefetch-Control": "off", "Referrer-Policy": "no-referrer"]
        func answer(_ status: Int, _ type: String, _ data: Data) {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                          headerFields: headers.merging(["Content-Type": type, "Content-Length": "\(data.count)"]) { $1 })!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }
        switch Self.file(for: url, name: name, root: root) {
        case .failure(let why): answer(why == .notFound ? 404 : 403, "text/plain; charset=utf-8", Data((why == .notFound ? "Not found" : "Refused").utf8))
        case .success(let file):
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            guard size <= 20_000_000, let data = FileManager.default.contents(atPath: file.path) else {
                return answer(403, "text/plain; charset=utf-8", Data("Refused".utf8))
            }
            answer(200, Self.mime(file.pathExtension), data)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
