import Combine
import WebKit

@MainActor
final class BrowserPage: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    struct Entry: Identifiable { let id = UUID(); let kind: String; let text: String; let at: Date }

    let id = UUID()
    /// Nil once closed. SwiftUI can hold on to a closed tab's page until the next click, but not to its browser.
    private(set) var view: WKWebView?
    /// Opens a link that wants a window of its own.
    var openTab: (URLRequest) -> Void = { _ in }
    /// For a project of another computer: an address of that computer becomes the one that leads there.
    var resolve: ((URL) async -> URL)?
    private var watching: Set<AnyCancellable> = []
    @Published var address = ""
    @Published var url: URL?
    @Published var title = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false
    @Published var progress = 0.0
    @Published var log: [Entry] = []
    /// Set for a page that lives in a Chromium browser: it is shown in that browser's window, not here.
    let chromium: ChromiumTab?
    /// Why a Chromium page is not connected (the browser quit, or would not start); nil while it is.
    @Published var disconnected: String?

    // Fixed script: page values only travel as message bodies.
    private static let script = """
    (function () {
      var post = function (kind, text) { window.webkit.messageHandlers.arch.postMessage({ kind: kind, text: String(text) }); };
      var str = function (x) { if (typeof x === 'string') return x; try { var s = JSON.stringify(x); if (s !== undefined) return s; } catch (e) {} return String(x); };
      ['log', 'info', 'warn', 'error'].forEach(function (k) {
        var orig = console[k];
        console[k] = function () {
          post(k === 'info' ? 'log' : k, Array.prototype.map.call(arguments, str).join(' '));
          return orig.apply(console, arguments);
        };
      });
      window.addEventListener('error', function (e) { post('error', e.message + ' at ' + e.filename + ':' + e.lineno); });
      window.addEventListener('unhandledrejection', function (e) { post('error', 'Unhandled rejection: ' + str(e.reason && e.reason.message || e.reason)); });
      var net = function (method, u, status, ms) {
        var p; try { var a = new URL(u, location.href); p = a.pathname + a.search; } catch (e) { p = String(u); }
        var line = method + ' ' + p + ' ' + (status === 'failed' ? 'failed' : status + ' ' + ms + 'ms');
        post(status === 'failed' || status >= 400 ? 'error' : 'net', line);
      };
      var f = window.fetch;
      window.fetch = function (input, init) {
        var t = Date.now(), m = ((init && init.method) || (input && input.method) || 'GET').toUpperCase();
        var u = (input && input.url) || String(input);
        return f.apply(this, arguments).then(function (r) { net(m, u, r.status, Date.now() - t); return r; },
                                             function (e) { net(m, u, 'failed', 0); throw e; });
      };
      var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this._a = [String(m).toUpperCase(), u]; return open.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function () {
        var x = this, t = Date.now();
        x.addEventListener('loadend', function () { if (x._a) net(x._a[0], x._a[1], x.status || 'failed', Date.now() - t); });
        return send.apply(this, arguments);
      };
    })();
    """

    init(chromium tab: ChromiumTab) {
        chromium = tab
        super.init()
        tab.page = self
    }

    init(_ store: WKWebsiteDataStore) {
        chromium = nil
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = false  // new tabs only from a click
        let view = WKWebView(frame: .zero, configuration: config)
        self.view = view
        super.init()
        config.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "arch")  // retains self until close()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        // Observed rather than read after a load, so pages that change their address themselves show it too.
        view.publisher(for: \.url).sink { [weak self] u in
            guard let self, let u else { return }
            self.url = u
            self.address = u.absoluteString
        }.store(in: &watching)
        view.publisher(for: \.title).sink { [weak self] in self?.title = $0 ?? "" }.store(in: &watching)
        view.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watching)
        view.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watching)
        view.publisher(for: \.isLoading).sink { [weak self] in self?.loading = $0 }.store(in: &watching)
        view.publisher(for: \.estimatedProgress).sink { [weak self] in self?.progress = $0 }.store(in: &watching)
    }

    /// Ends the page and lets go of the web view, which ends its process.
    func close() {
        chromium?.close()
        view?.navigationDelegate = nil
        view?.uiDelegate = nil
        view?.configuration.userContentController.removeAllScriptMessageHandlers()
        view?.loadHTMLString("", baseURL: nil)  // ends scripts, sockets and sound at once, whoever still holds the view
        watching = []
        view = nil
    }

    func go(_ text: String) {
        guard let u = BrowserScan.normalize(text) else { return }
        guard let resolve else { return load(u) }
        Task { load(await resolve(u)) }
    }
    private func load(_ u: URL) { if let chromium { chromium.go(u) } else { view?.load(URLRequest(url: u)) } }
    func back() { if let chromium { chromium.back() } else { view?.goBack() } }
    func forward() { if let chromium { chromium.forward() } else { view?.goForward() } }
    func reload() { if let chromium { chromium.reload() } else { view?.reload() } }
    func stop() { if let chromium { chromium.stop() } else { view?.stopLoading() } }
    func clear() { log = [] }

    func add(_ kind: String, _ text: String) {
        log.append(Entry(kind: kind, text: text, at: Date()))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    nonisolated func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let k = b["kind"] as? String, let t = b["text"] as? String else { return }
        Task { @MainActor in add(k, t) }
    }

    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failed(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed(e) }
    private func failed(_ e: Error) {
        if (e as NSError).code != NSURLErrorCancelled { add("error", e.localizedDescription) }
    }

    // MARK: what a page may ask of its browser

    /// Links that want a new window open in a new tab.
    /// ponytail: returns no window, so the opener cannot talk to it (sign-in popups); hand the new tab `c` if that is needed.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if a.targetFrame == nil { openTab(a.request) }
        return nil
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor () -> Void) {
        ask(m, cancel: false) { _ in done() }
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor (Bool) -> Void) {
        ask(m, cancel: true, done)
    }

    private func ask(_ message: String, cancel: Bool, _ done: @escaping @MainActor (Bool) -> Void) {
        guard let window = view?.window else { return done(false) }  // the tab is not showing
        let alert = NSAlert()
        alert.messageText = url?.host() ?? "This page"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        alert.beginSheetModal(for: window) { r in MainActor.assumeIsolated { done(r == .alertFirstButtonReturn) } }
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor ([URL]?) -> Void) {
        guard let window = view?.window else { return done(nil) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        panel.beginSheetModal(for: window) { r in MainActor.assumeIsolated { done(r == .OK ? panel.urls : nil) } }
    }
}
