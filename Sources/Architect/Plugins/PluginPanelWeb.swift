import AppKit
import Combine
import SwiftUI
import WebKit

/// The web view of one panel, shut in: it loads only its plugin's files (PluginScheme), keeps nothing on disk,
/// opens no windows, shows no dialogs or file pickers, never leaves its scheme, and reaches the network only when
/// the owner granted `network`. Its page talks to the app only through `architect.*` (PluginBridge).
@MainActor
final class PanelWeb: NSObject, WKNavigationDelegate, WKUIDelegate {
    let view: WKWebView
    let bridge: PluginBridge
    let network: Bool
    private var palette: Palette?
    private var watching: Set<AnyCancellable> = []
    private var seen: [UUID: TaskItem] = [:]
    private var name: String { bridge.panel.name }

    /// Posted with "path" when the Code tab has written a file.
    static let fileSaved = Notification.Name("ArchitectFileSaved")

    init(bridge: PluginBridge, network: Bool, palette: Palette) {
        self.bridge = bridge
        self.network = network
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(PluginScheme(name: bridge.panel.name, folder: bridge.panel.folder, network: network), forURLScheme: PluginScheme.scheme)
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.unregisterDraggedTypes()  // a file dropped on it would be opened, or handed to the page
        config.userContentController.addScriptMessageHandler(Relay(self), contentWorld: .page, name: "architect")
        use(palette)
        follow()
        if network { load(); return }
        // ponytail: a block list that does not compile leaves the panel blank (it never loads) with a line on stderr;
        // the list is fixed text, so that would be a bug in it.
        Self.blockRules { [weak self] list in
            guard let self else { return }
            guard let list else { return FileHandle.standardError.write(Data("[plugins] the panel block list did not compile\n".utf8)) }
            view.configuration.userContentController.add(list)
            load()
        }
    }

    private func load() {
        guard let url = PluginScheme.url(name, bridge.panel.panel.page) else { return }
        view.load(URLRequest(url: url))
    }

    // MARK: the page's scripts

    /// `architect.*`, defined before the page's own scripts and fixed: the page cannot replace it.
    static let api = """
    (function () {
      'use strict';
      var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.architect;
      if (!h) return;
      var post = h.postMessage.bind(h);
      var call = function (name, args) { return post({ call: name, args: args || {} }); };
      var api = {
        project: function () { return call('project'); },
        theme: function () { return call('theme'); },
        permissions: function () { return call('permissions'); },
        tasks: Object.freeze({
          list: function () { return call('tasks.list'); },
          add: function (task) { return call('tasks.add', task); },
          setStatus: function (id, status) { return call('tasks.setStatus', { id: id, status: status }); }
        }),
        files: Object.freeze({ open: function (path, line) { return call('files.open', line ? { path: path, line: line } : { path: path }); } }),
        terminal: Object.freeze({ run: function (line) { return call('terminal.run', { line: line }); } }),
        on: function (event, fn) {
          var l = function (e) { fn(e.detail); };
          window.addEventListener('architect:' + event, l);
          return function () { window.removeEventListener('architect:' + event, l); };
        }
      };
      Object.defineProperty(window, 'architect', { value: Object.freeze(api), writable: false, configurable: false });
    })();
    """

    /// Takes WebRTC away in every frame, also the blank ones a page makes: a peer connection reaches the network
    /// around both the block list and the page's policy.
    static let noPeers = """
    (function () {
      ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCIceCandidate', 'RTCSessionDescription'].forEach(function (k) {
        try { Object.defineProperty(window, k, { value: undefined, writable: false, configurable: false }); } catch (e) {}
      });
    })();
    """

    /// Sets the theme's colours as CSS variables (--arch-bg, --arch-text, …) and the color-scheme on <html>.
    static let applyTheme = """
    var s = document.documentElement && document.documentElement.style;
    if (s) { for (var k in t.colors) s.setProperty('--arch-' + k, t.colors[k]); s.colorScheme = t.dark ? 'dark' : 'light'; }
    window.dispatchEvent(new CustomEvent('architect:theme', { detail: t }));
    """

    /// The theme from the first paint on, also after a reload; a change after that is sent to the page.
    func use(_ p: Palette) {
        guard p != palette, let json = try? JSONSerialization.data(withJSONObject: PluginBridge.theme(p)) else { return }
        let first = palette == nil
        palette = p
        view.underPageBackgroundColor = NSColor(Color(hex: p[.bg]))
        let scripts = view.configuration.userContentController
        scripts.removeAllUserScripts()
        scripts.addUserScript(WKUserScript(source: Self.noPeers, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        scripts.addUserScript(WKUserScript(source: Self.api, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // Only slot names and hex values go into the script.
        let start = "(function (t) { var go = function () { \(Self.applyTheme) }; if (document.documentElement) go(); else { var o = new MutationObserver(function () { if (document.documentElement) { o.disconnect(); go(); } }); o.observe(document, { childList: true }); } })(\(String(decoding: json, as: UTF8.self)));"
        scripts.addUserScript(WKUserScript(source: start, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if !first { view.callAsyncJavaScript(Self.applyTheme, arguments: ["t": PluginBridge.theme(p)], in: nil, in: .page, completionHandler: nil) }
    }

    // MARK: events

    func send(_ event: String, _ detail: Any) {
        guard bridge.may(event: event) else { return }
        view.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('architect:' + name, { detail: detail }))",
                                 arguments: ["name": event, "detail": detail], in: nil, in: .page, completionHandler: nil)
    }

    private func follow() {
        let store = bridge.store, id = bridge.projectID
        seen = Dictionary(uniqueKeysWithValues: (store.projects.first { $0.id == id }?.tasks ?? []).map { ($0.id, $0) })
        // After the store has numbered a new task, which is a second change right after the first.
        store.$projects.debounce(for: .milliseconds(50), scheduler: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.tasksChanged() }
        }.store(in: &watching)
        NotificationCenter.default.publisher(for: HookServer.received).sink { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, n.userInfo?["hook_event_name"] as? String == "Stop", let cwd = n.userInfo?["cwd"] as? String,
                      let i = store.project(forCwd: cwd), store.projects[i].id == id else { return }
                self.send("agentStopped", [String: Any]())
            }
        }.store(in: &watching)
        NotificationCenter.default.publisher(for: Self.fileSaved).sink { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, let path = n.userInfo?["path"] as? String, let p = store.projects.first(where: { $0.id == id }) else { return }
                for root in [p.activePath, p.path] where path.hasPrefix(root + "/") { return self.send("fileSaved", ["path": String(path.dropFirst(root.count + 1))]) }
            }
        }.store(in: &watching)
    }

    private func tasksChanged() {
        guard let p = bridge.store.projects.first(where: { $0.id == bridge.projectID }) else { return }
        let now = Dictionary(uniqueKeysWithValues: p.tasks.map { ($0.id, $0) })
        defer { seen = now }
        for t in p.tasks where seen[t.id] != t { send("taskChanged", PluginBridge.json(t, in: p)) }
        for (id, t) in seen where now[id] == nil { send("taskChanged", ["id": p.ref(t), "removed": true]) }
    }

    // MARK: calls from the page

    fileprivate func received(_ message: WKScriptMessage, _ reply: @escaping (Any?, String?) -> Void) {
        // The page's own frame only: not a frame inside it, and not a page from anywhere else.
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == PluginScheme.scheme, origin.host == name,
              let body = message.body as? [String: Any], let call = body["call"] as? String else { return reply(nil, "Refused.") }
        let args = body["args"] as? [String: Any] ?? [:]
        // After this callback, so asking the owner does not happen inside WebKit's delivery of the message.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return reply(nil, "The panel was closed.") }
                switch self.bridge.call(call, args) {
                case .success(let value): reply(value, nil)
                case .failure(let refused): reply(nil, refused.text)
                }
            }
        }
    }

    // MARK: where the page may go

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url, own = u?.scheme == PluginScheme.scheme && u?.host == name
        let blankFrame = a.targetFrame.map { !$0.isMainFrame } == true && ["about:blank", "about:srcdoc"].contains(u?.absoluteString ?? "")
        decisionHandler((own || blankFrame) && a.targetFrame != nil && !a.shouldPerformDownload ? .allow : .cancel)
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(r.canShowMIMEType ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor () -> Void) { done() }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor (Bool) -> Void) { done(false) }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor (String?) -> Void) { done(nil) }
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping @MainActor ([URL]?) -> Void) { done(nil) }
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

    // MARK: the block list

    /// Blocks every load that is not the panel's own scheme, data: or blob:. Compiled once, into the data folder.
    static let blockList = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^architect-plugin:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}}]"#
    private static var rules: WKContentRuleList?
    private static var waiting: [(WKContentRuleList?) -> Void]?

    static func blockRules(_ done: @escaping (WKContentRuleList?) -> Void) {
        if let rules { return done(rules) }
        if waiting != nil { waiting?.append(done); return }
        waiting = [done]
        let dir = supportDir.appendingPathComponent("plugin-rules", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let store = WKContentRuleListStore(url: dir) else { return finish(nil) }
        store.compileContentRuleList(forIdentifier: "panel-no-network", encodedContentRuleList: blockList) { list, _ in
            MainActor.assumeIsolated { finish(list) }
        }
        func finish(_ list: WKContentRuleList?) {
            rules = list
            let all = waiting ?? []
            waiting = nil
            all.forEach { $0(list) }
        }
    }
}

/// Holds the panel weakly: the content controller keeps its handlers for as long as the web view lives.
private final class Relay: NSObject, WKScriptMessageHandlerWithReply {
    weak var web: PanelWeb?
    init(_ web: PanelWeb) { self.web = web }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            guard let web else { return replyHandler(nil, "The panel was closed.") }
            web.received(message, replyHandler)
        }
    }
}
