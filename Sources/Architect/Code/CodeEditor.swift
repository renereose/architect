import SwiftUI
import WebKit

/// The one long-lived web view that runs Monaco, and the calls into it (`window.arch` in index.html). Calls made
/// before Monaco has loaded wait, and go out in order once it says it is ready.
@MainActor
final class EditorWeb: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    let view: WKWebView
    @Published private(set) var cursor = ""    // "Ln 3, Col 14"
    @Published private(set) var language = ""
    @Published private(set) var indent = ""    // "Spaces: 2" or "Tabs"
    @Published private(set) var languages: [(id: String, name: String)] = []  // from Monaco, by name
    var onDirty: (_ path: String, _ dirty: Bool) -> Void = { _, _ in }
    var onDraft: (_ path: String, _ text: String) -> Void = { _, _ in }
    /// The web process died and is loading again, with every file gone from it.
    var onRestart: () -> Void = {}
    /// The editor lost the focus.
    var onBlur: () -> Void = {}
    /// The changes panel's diff moved to another change: "index|count|origStart|origEnd|modStart|modEnd".
    var onCompare: (_ report: String) -> Void = { _ in }
    private var ready = false
    private var palette: Palette?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    override init() {
        let config = WKWebViewConfiguration()
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(self, name: "arch")  // ponytail: retains self for the app's life, which is the point
        view.navigationDelegate = self
        use(Theme.palette)
        load()
        NotificationCenter.default.addObserver(forName: PluginManager.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendPlugins() }
        }
    }

    /// Plugins' languages and snippets (Plugins/), the whole list each time. Sent before any waiting call once the page
    /// is ready, so a file opened at launch already gets its plugin's language.
    private func sendPlugins() {
        guard ready else { return }
        view.callAsyncJavaScript("archPlugins(list)", arguments: ["list": PluginManager.shared.editorData], in: nil, in: .page, completionHandler: nil)
    }

    private func load() {
        // Packaged app first (Contents/Resources): Bundle.module only looks beside the app or in this Mac's build folder.
        guard let dir = Bundle.main.url(forResource: "monaco", withExtension: nil)
            ?? Bundle.module.url(forResource: "monaco", withExtension: nil) else { return }
        view.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
    }

    func use(_ p: Palette) {
        guard p != palette, let json = try? JSONSerialization.data(withJSONObject: ["dark": p.dark, "colors": p.css]) else { return }
        palette = p
        view.underPageBackgroundColor = NSColor(Color(hex: p[.bg]))
        // The page starts with this theme, also when it is loaded again after a crash. Only slot names and hex
        // values go into the script, never the theme's name.
        let scripts = view.configuration.userContentController
        scripts.removeAllUserScripts()
        scripts.addUserScript(WKUserScript(source: "window.theme = " + String(decoding: json, as: UTF8.self), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if ready { Task { await call("arch.theme(t)", ["t": ["dark": p.dark, "colors": p.css] as [String: Any]]) } }
    }

    /// False when the file has unsaved edits, which it then keeps.
    func load(_ path: String, _ text: String) async -> Bool {
        await call("return arch.load(path, text)", ["path": path, "text": text]) as? Bool ?? true
    }
    func show(_ path: String) async { await call("arch.show(path)", ["path": path]) }
    func close(_ path: String) async { await call("arch.close(path)", ["path": path]) }
    func text(_ path: String) async -> (text: String, version: Int)? {
        guard let r = await call("return arch.text(path)", ["path": path]) as? [String: Any],
              let text = r["text"] as? String, let version = r["version"] as? Int else { return nil }
        return (text, version)
    }
    func saved(_ path: String, _ version: Int) async { await call("arch.saved(path, version)", ["path": path, "version": version]) }
    func revert(_ path: String, _ text: String) async { await call("arch.revert(path, text)", ["path": path, "text": text]) }
    func edit(_ path: String, _ text: String) async { await call("arch.edit(path, text)", ["path": path, "text": text]) }
    func rename(_ path: String, to: String) async { await call("arch.rename(path, to)", ["path": path, "to": to]) }
    /// Selects `length` characters from `column` (1-based, UTF-16) of `line`, once the file is shown.
    func reveal(_ path: String, line: Int, column: Int = 1, length: Int = 0) async {
        await call("arch.reveal(path, line, col, len)", ["path": path, "line": line, "col": column, "len": length])
    }
    /// The file's changes against HEAD, drawn in the gutter.
    func gutter(_ path: String, _ hunks: [Git.Hunk]) async {
        let marks = hunks.map { [$0.kind.rawValue, $0.line, $0.count, $0.top] as [Any] }
        await call("arch.gutter(path, marks)", ["path": path, "marks": marks])
    }
    /// Shows the file next to the text of HEAD. False when the file is not the one shown.
    func diff(_ path: String, head: String) async -> Bool {
        await call("return arch.diff(path, head)", ["path": path, "head": head]) as? Bool ?? false
    }
    /// Two texts, read-only, for the changes panel; `at` is the change to start on. No tab and no model of the editor is made.
    func compare(name: String, left: String, right: String, inline: Bool, at: Int) async {
        await call("arch.compare(name, left, right, inline, at)", ["name": name, "left": left, "right": right, "inline": inline, "at": at])
    }
    func setInline(_ on: Bool) async { await call("arch.setInline(on)", ["on": on]) }
    /// Moves to the next (1) or previous (-1) change of the changes panel's diff.
    func step(_ by: Int) async { await call("arch.step(by)", ["by": by]) }
    func endDiff() async { await call("arch.endDiff()", [:]) }
    /// The settings as Monaco takes them (`EditorSettings.monaco`), for the editor and any diff.
    func options(_ o: [String: Any]) async { await call("arch.options(o)", ["o": o]) }
    /// Trailing space and final newline of a save, as one undoable edit.
    func tidy(_ path: String, _ edits: [Tidy.Edit]) async {
        await call("arch.tidy(path, edits)", ["path": path, "edits": edits.map { [$0.line, $0.from, $0.to, $0.text] as [Any] }])
    }
    func setLanguage(_ path: String, _ id: String) async { await call("arch.setLanguage(path, id)", ["path": path, "id": id]) }
    func setIndent(_ path: String, spaces: Bool, size: Int) async { await call("arch.setIndent(path, spaces, size)", ["path": path, "spaces": spaces, "size": size]) }
    /// "typescript" as "TypeScript".
    func languageName(_ id: String) -> String { languages.first { $0.id == id }?.name ?? id }
    func focus() {
        view.window?.makeFirstResponder(view)
        Task { await call("arch.focus()", [:]) }
    }

    // Fixed scripts, values as arguments: nothing is ever spliced into JavaScript.
    @discardableResult
    private func call(_ body: String, _ args: [String: Any]) async -> Any? {
        if !ready { await withCheckedContinuation { waiting.append($0) } }
        // Swift takes both ways to write an accented letter as equal, the page does not. The same file can arrive as either.
        var args = args
        for key in ["path", "to"] { if let p = args[key] as? String { args[key] = p.decomposedStringWithCanonicalMapping } }
        return try? await view.callAsyncJavaScript(body, arguments: args, in: nil, contentWorld: .page)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: String], let kind = m["kind"], let text = m["text"], let path = m["path"] else { return }
        switch kind {
        case "ready":
            ready = true
            if let p = palette { palette = nil; use(p) }  // it may have changed while the page was loading
            sendPlugins()
            waiting.forEach { $0.resume() }
            waiting = []
            Task { if let l = await call("return arch.languages()", [:]) as? [[String]] { languages = l.map { ($0[0], $0[1]) } } }
        case "cursor": cursor = text
        case "language": language = text
        case "indent": indent = text
        case "blur": onBlur()
        case "change": onCompare(text)
        case "dirty": onDirty(path, !text.isEmpty)
        case "draft": onDraft(path, text)
        default: FileHandle.standardError.write(Data("[monaco] \(text)\n".utf8))
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        load()
        onRestart()
    }
}

struct CodeEditor: NSViewRepresentable {
    let web: EditorWeb
    let palette: Palette
    func makeNSView(context: Context) -> WKWebView { web.view }
    func updateNSView(_ view: WKWebView, context: Context) { web.use(palette) }
}
