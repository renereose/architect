import Foundation

/// The Chromium engine's parts that can be tried without starting a browser.
extension Check {
    static func chromium(_ home: String) -> String? {
        // Detection: only what the lookup finds, in the list's order; an unknown id or "builtin" is no browser.
        let apps = ["com.brave.Browser": "/Applications/Brave Browser.app", "com.google.Chrome": "/Applications/Google Chrome.app", "org.example.Odd": "/Apps/Odd.app"]
        let lookup: (String) -> URL? = { apps[$0].map { URL(fileURLWithPath: $0) } }
        let found = ChromiumEngine.detect(lookup: lookup)
        guard found.map(\.bundleID) == ["com.google.Chrome", "com.brave.Browser"], found.map(\.name) == ["Google Chrome", "Brave"],
              found[0].appURL.path == "/Applications/Google Chrome.app" else { return "detect: \(found.map(\.name))" }
        guard ChromiumEngine.detect(lookup: { _ in nil }).isEmpty else { return "detect with nothing installed" }
        guard ChromiumEngine.browser(bundleID: "builtin", lookup: lookup) == nil, ChromiumEngine.browser(bundleID: "gone.app", lookup: lookup) == nil,
              ChromiumEngine.browser(bundleID: "org.example.Odd", lookup: lookup)?.name == "Odd" else { return "browser by id" }

        // DevToolsActivePort
        let ok = ChromiumEngine.parseActivePort("9222\n/devtools/browser/abc-123\n")
        guard ok?.port == 9222, ok?.path == "/devtools/browser/abc-123" else { return "port file" }
        for bad in [nil, "", "9222", "9222\n", "9222\n\n", "abc\n/x", "0\n/x", "70000\n/x"] where ChromiumEngine.parseActivePort(bad) != nil { return "port file accepted \(bad ?? "nil")" }

        // Profile folder and command line
        let id = UUID(), scratch = URL(fileURLWithPath: home, isDirectory: true)
        let profile = ChromiumEngine.profileDir(project: id, in: scratch)
        guard profile.path == scratch.path + "/browser-profiles/" + id.uuidString, !profile.path.contains("Chrome/") else { return "profile folder \(profile.path)" }
        let args = ChromiumEngine.arguments(profile: profile, address: "http://localhost:3000/")
        guard args == ["--user-data-dir=" + profile.path, "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check", "http://localhost:3000/"] else { return "arguments \(args)" }

        // Protocol messages into console lines
        var log = ChromiumLog()
        func s(_ v: String) -> [String: Any] { ["type": "string", "value": v] }
        let call = log.handle("Runtime.consoleAPICalled", ["type": "log", "args": [s("hello"), ["type": "number", "value": 42.0], ["type": "boolean", "value": true],
            ["type": "object", "subtype": "null", "value": NSNull()], ["type": "undefined"],
            ["type": "object", "description": "Object", "preview": ["properties": [["name": "a", "type": "number", "value": "1"], ["name": "b", "type": "string", "value": "x"]]]]]])
        guard call.count == 1, call[0].kind == "log", call[0].text == "hello 42 true null undefined {\"a\":1,\"b\":\"x\"}" else { return "console call: \(call)" }
        guard log.handle("Runtime.consoleAPICalled", ["type": "warning", "args": [s("w")]]).first?.kind == "warn",
              log.handle("Runtime.consoleAPICalled", ["type": "error", "args": [s("e")]]).first?.kind == "error" else { return "console kinds" }
        let ex = log.handle("Runtime.exceptionThrown", ["exceptionDetails": ["text": "Uncaught", "url": "http://localhost:3000/app.js", "lineNumber": 9, "columnNumber": 4,
            "exception": ["type": "object", "description": "TypeError: x is not a function"],
            "stackTrace": ["callFrames": [["functionName": "run", "url": "http://localhost:3000/app.js", "lineNumber": 9, "columnNumber": 4]]]]])
        guard ex.count == 1, ex[0].kind == "error", ex[0].text.hasPrefix("TypeError: x is not a function at http://localhost:3000/app.js:10"),
              ex[0].text.contains("\n    at run (http://localhost:3000/app.js:10:5)") else { return "exception: \(ex)" }
        let rej = log.handle("Runtime.exceptionThrown", ["exceptionDetails": ["text": "Uncaught (in promise)", "exception": ["type": "object", "description": "Error: nope\n    at f (x.js:1:1)"]]])
        guard rej.first?.text == "Unhandled rejection: Error: nope" else { return "rejection: \(rej)" }
        _ = log.handle("Network.requestWillBeSent", ["requestId": "1", "timestamp": 100.0, "request": ["method": "POST", "url": "http://localhost:3000/api/x?y=1"]])
        let ok200 = log.handle("Network.responseReceived", ["requestId": "1", "timestamp": 100.25, "type": "Fetch", "response": ["status": 200]])
        guard ok200.count == 1, ok200[0].kind == "net", ok200[0].text == "POST /api/x?y=1 200 250ms" else { return "200 response: \(ok200)" }
        _ = log.handle("Network.requestWillBeSent", ["requestId": "2", "timestamp": 5.0, "request": ["method": "GET", "url": "http://localhost:3000/missing"]])
        let nf = log.handle("Network.responseReceived", ["requestId": "2", "timestamp": 5.012, "type": "Document", "response": ["status": 404]])
        guard nf.count == 1, nf[0].kind == "error", nf[0].text == "GET /missing 404 12ms" else { return "404 response: \(nf)" }
        _ = log.handle("Network.requestWillBeSent", ["requestId": "3", "timestamp": 1.0, "request": ["method": "GET", "url": "http://localhost:3000/img.png"]])
        guard log.handle("Network.responseReceived", ["requestId": "3", "timestamp": 1.1, "type": "Image", "response": ["status": 200]]).isEmpty else { return "plain image logged" }
        _ = log.handle("Network.requestWillBeSent", ["requestId": "4", "timestamp": 1.0, "request": ["method": "GET", "url": "http://localhost:3000/down"]])
        let failed = log.handle("Network.loadingFailed", ["requestId": "4", "errorText": "net::ERR_CONNECTION_REFUSED", "canceled": false])
        guard failed.count == 1, failed[0].kind == "error", failed[0].text == "GET /down failed" else { return "failed request: \(failed)" }
        _ = log.handle("Network.requestWillBeSent", ["requestId": "5", "timestamp": 1.0, "request": ["method": "GET", "url": "http://localhost:3000/x"]])
        guard log.handle("Network.loadingFailed", ["requestId": "5", "errorText": "net::ERR_ABORTED", "canceled": true]).isEmpty else { return "cancelled request logged" }
        guard log.handle("Log.entryAdded", ["entry": ["source": "network", "level": "error", "text": "Failed to load resource"]]).isEmpty,
              log.handle("Log.entryAdded", ["entry": ["source": "security", "level": "warning", "text": "Mixed content", "url": "http://a/b", "lineNumber": 2]]).first?.text == "Mixed content at http://a/b:3" else { return "log entries" }
        // The console's own filter and task title treat these lines like the built-in engine's.
        guard BrowserScan.taskTitle(ex[0].text) == "Fix: TypeError: x is not a function at http://localhost:3000/app.js:10" else { return "task title from exception" }
        return nil
    }
}
