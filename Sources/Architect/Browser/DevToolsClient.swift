import Foundation

/// One Chrome DevTools Protocol connection: a WebSocket to the browser itself or to one page. Commands are awaited by
/// id; everything without an id is an event, handed to `onEvent`. No dependency, just URLSessionWebSocketTask.
@MainActor
final class DevToolsConnection {
    struct Failure: Error, LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private let task: URLSessionWebSocketTask
    private var next = 0
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private(set) var open = true
    var onEvent: (String, [String: Any]) -> Void = { _, _ in }
    var onClose: () -> Void = {}

    init(_ url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 64 << 20
        task.resume()
        Task { await listen() }
    }

    /// Sends a command and returns its `result`. Throws the browser's error message, or when the connection ends.
    @discardableResult
    func call(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        guard open else { throw Failure("The browser is not connected.") }
        next += 1
        let id = next
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            task.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.pending.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
    }

    func close() {
        guard open else { return }
        task.cancel(with: .goingAway, reason: nil)
        ended()
    }

    private func listen() async {
        while open {
            guard let message = try? await task.receive() else { break }
            let data: Data
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            handle(json)
        }
        ended()
    }

    func handle(_ json: [String: Any]) {
        if let id = json["id"] as? Int {
            guard let c = pending.removeValue(forKey: id) else { return }
            if let e = json["error"] as? [String: Any] { c.resume(throwing: Failure(e["message"] as? String ?? "The browser refused the command.")) }
            else { c.resume(returning: json["result"] as? [String: Any] ?? [:]) }
        } else if let method = json["method"] as? String {
            onEvent(method, json["params"] as? [String: Any] ?? [:])
        }
    }

    private func ended() {
        guard open else { return }
        open = false
        for c in pending.values { c.resume(throwing: Failure("The browser closed.")) }
        pending = [:]
        onClose()
    }
}

/// The browser's plain HTTP side, next to the WebSocket.
enum DevToolsHTTP {
    /// Parsed JSON of `http://127.0.0.1:<port><path>`, or nil if nothing answers in a second and a half.
    static func get(port: Int, _ path: String) async -> Any? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// The browser's own WebSocket address, from `/json/version`. Nil when nothing answers there.
    static func browserSocket(port: Int) async -> URL? {
        guard let v = await get(port: port, "/json/version") as? [String: Any], let s = v["webSocketDebuggerUrl"] as? String else { return nil }
        return URL(string: s)
    }

    /// Page targets from `/json/list`: id, title and address.
    static func pages(port: Int) async -> [(id: String, title: String, url: String)] {
        (await get(port: port, "/json/list") as? [[String: Any]] ?? []).compactMap {
            guard $0["type"] as? String == "page", let id = $0["id"] as? String else { return nil }
            return (id, $0["title"] as? String ?? "", $0["url"] as? String ?? "")
        }
    }
}
