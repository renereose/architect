import WebKit

/// Shows Architect's interface from a paired computer. The page gets its files and everything else through the
/// connection and can load from nowhere else; its other side is `windows/src/remote.ts`. This is only a pipe:
/// - `architect-pc://<computer>/<path>` is a file of the interface there, `/frames` all that comes back: answers, events
///   and terminal output, for as long as the connection lasts;
/// - the message handler `call` takes a call as JSON text, which goes out with its length before it, in order;
/// - the message handler `architect` takes what the page tells this app (`RemoteComputer.heard`).
@MainActor
final class RemotePage: NSObject, WKNavigationDelegate {
    static let scheme = "architect-pc"
    /// As strict as the one the page has in its own window.
    static let policy = "default-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"

    let view: WKWebView
    private weak var computer: RemoteComputer?
    private let id: String
    private var stream: LinkStream?
    /// Whether the page got as far as asking for its frames, so it can go on with a new connection.
    private(set) var loaded = false
    private var frames: WKURLSchemeTask?
    /// The files being fetched. One that WebKit gave up on must not be answered.
    private var assets: Set<ObjectIdentifier> = []
    /// Waiting until the page is there.
    private var waiting: [String] = []
    private let writes = DispatchQueue(label: "remote.writes")

    init(_ computer: RemoteComputer) {
        self.computer = computer
        id = computer.id
        let config = WKWebViewConfiguration()
        config.preferences.inactiveSchedulingPolicy = .none  // the sidebar follows it while it is hidden
        // By key, so two computers never share what a page keeps, such as the layout of the panes.
        config.websiteDataStore = Remote.store(RemoteKey(computer.id).uuid)
        let pipe = Pipe()
        config.setURLSchemeHandler(pipe, forURLScheme: Self.scheme)
        config.userContentController.add(pipe, name: "call")
        config.userContentController.add(pipe, name: "architect")
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: config)
        super.init()
        pipe.page = self
        view.navigationDelegate = self
        view.isInspectable = true
    }

    /// WebKit keeps its handlers for as long as the view, and this object has the view.
    private final class Pipe: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
        weak var page: RemotePage?
        func webView(_ w: WKWebView, start task: WKURLSchemeTask) { page?.start(task) ?? task.didFailWithError(URLError(.cancelled)) }
        func webView(_ w: WKWebView, stop task: WKURLSchemeTask) { page?.stop(task) }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { page?.hear(m) }
    }

    static func quoted(_ text: String) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    // MARK: the connection

    /// A new connection: the page is loaded, or goes on with it.
    func use(_ new: LinkStream) {
        stream?.end()
        stream = new
        frames = nil
        if loaded { return evaluate("again(\(Remote.isActive()))") }
        view.load(URLRequest(url: URL(string: "\(Self.scheme)://\(id)/index.html")!))
        // Not every way a page can fail to start is told.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if let self, self.stream === new, !self.loaded { self.reload() }
        }
    }

    /// Loads the page anew, with a new connection.
    func reload() {
        let read = loaded
        loaded = false
        stream?.end()  // its reader tells the computer, which connects again
        if !read, stream != nil { stream = nil; computer?.lost() }  // nobody reads it yet
    }

    func close() {
        stream?.end()
        stream = nil
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.loadHTMLString("", baseURL: nil)
    }

    /// Calls something of `window.architect`, now or once the page is there.
    func call(_ js: String) {
        if loaded { evaluate(js) } else { waiting.append(js) }
    }

    /// The page may still be starting: `window.architect` is there a moment after its frames are.
    private func evaluate(_ js: String) {
        let ready = "for (let i = 0; !window.architect && i < 200; i++) await new Promise((r) => setTimeout(r, 50)); await window.architect?.\(js);"
        view.callAsyncJavaScript(ready, in: nil, in: .page) { result in
            if case .failure(let e) = result { NSLog("architect: the page of the other computer: %@", "\(e)") }
        }
    }

    func value(_ js: String) async -> Any? {
        guard loaded else { return nil }
        // A page that hangs must not hold up whoever asks, such as quitting.
        return await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            var open = true
            func answer(_ value: Any?) { if open { open = false; done.resume(returning: value) } }
            view.evaluateJavaScript("window.architect?.\(js)") { value, _ in answer(value) }
            Task { try? await Task.sleep(for: .seconds(2)); answer(nil) }
        }
    }

    /// Reads on a thread of its own, and hands on to the page in order.
    private func read(_ stream: LinkStream, into task: WKURLSchemeTask) {
        Thread.detachNewThread { [weak self] in
            while true {
                let data = stream.read()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let mine = self.frames === task
                        if !data.isEmpty { if mine { task.didReceive(data) }; return }
                        if mine { task.didFinish(); self.frames = nil }
                        if self.stream === stream { self.stream = nil; self.computer?.lost() }
                    }
                }
                if data.isEmpty { return }
            }
        }
    }

    // MARK: files

    private func start(_ task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == id else { return task.didFailWithError(URLError(.badURL)) }
        let path = url.path
        if path == "/frames" {
            guard let stream else { return task.didFailWithError(URLError(.networkConnectionLost)) }
            frames = task
            task.didReceive(Self.response(url, "application/octet-stream"))
            loaded = true
            computer?.arrived()
            read(stream, into: task)
            waiting.forEach(evaluate)
            waiting = []
            return
        }
        let key = ObjectIdentifier(task)
        assets.insert(key)
        Task {
            let file: Result<Data, Error>
            do {
                let stream = try await LinkClient.open(["op": "open", "id": id, "ask": ["op": "asset", "path": path]]).stream
                file = .success(await Task.detached {
                    var all = Data()
                    while true { let more = stream.read(); if more.isEmpty { return all }; all += more }
                }.value)
            } catch { file = .failure(error) }
            guard assets.remove(key) != nil else { return }
            switch file {
            case .success(let data):
                task.didReceive(Self.response(url, PluginScheme.mime(url.pathExtension), data.count))
                task.didReceive(data)
                task.didFinish()
            case .failure(let e): task.didFailWithError(e)
            }
        }
    }

    private func stop(_ task: WKURLSchemeTask) {
        assets.remove(ObjectIdentifier(task))
        if frames === task { frames = nil }
    }

    private static func response(_ url: URL, _ type: String, _ length: Int? = nil) -> URLResponse {
        var headers = ["Content-Type": type, "Content-Security-Policy": policy, "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store", "Referrer-Policy": "no-referrer"]
        if let length { headers["Content-Length"] = "\(length)" }
        return HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    // MARK: what the page says

    private func hear(_ m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.protocol == Self.scheme else { return }
        if m.name == "architect" { return computer?.heard(m.body as? [String: Any] ?? [:]) ?? () }
        guard let text = m.body as? String, let stream else { return }
        let data = Data(text.utf8)
        writes.async { if !stream.write(withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data) { stream.end() } }
    }

    // MARK: nothing else shows here

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        a.request.url?.scheme == Self.scheme && a.request.url?.host == id || a.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    /// Its process ended, for want of memory say.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { reload() }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        if (e as NSError).code != NSURLErrorCancelled { reload() }
    }
}
