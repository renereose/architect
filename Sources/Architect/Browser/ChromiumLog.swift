import Foundation

/// Turns DevTools protocol events into the console lines the built-in engine's page script writes, so the console
/// panel and "Send last error to Tasks" cannot tell the engines apart: kind "log", "warn", "error" or "net", and a
/// text of the same shape ("GET /api/x 404 12ms", "message at file:line"). Pure; one value per page.
struct ChromiumLog {
    typealias Line = (kind: String, text: String)
    /// Requests seen and not yet answered: method, address, and when it started (protocol seconds).
    private var requests: [String: (method: String, url: String, at: Double)] = [:]

    mutating func handle(_ method: String, _ p: [String: Any]) -> [Line] {
        switch method {
        case "Runtime.consoleAPICalled":
            let args = (p["args"] as? [[String: Any]] ?? []).map(Self.text).joined(separator: " ")
            let kind = ["warning": "warn", "error": "error", "assert": "error"][p["type"] as? String ?? ""] ?? "log"
            return [(kind, args)]
        case "Runtime.exceptionThrown":
            return [(("error"), Self.exception(p["exceptionDetails"] as? [String: Any] ?? [:]))]
        case "Log.entryAdded":
            // A failed or refused request is told by the Network events; the log would say it twice.
            guard let e = p["entry"] as? [String: Any], e["source"] as? String != "network" else { return [] }
            let kind = ["error": "error", "warning": "warn"][e["level"] as? String ?? ""] ?? "log"
            var text = e["text"] as? String ?? ""
            if let u = e["url"] as? String, !u.isEmpty { text += " at \(u):\((e["lineNumber"] as? Int ?? 0) + 1)" }
            return [(kind, text)]
        case "Network.requestWillBeSent":
            if let id = p["requestId"] as? String, let r = p["request"] as? [String: Any] {
                requests[id] = (r["method"] as? String ?? "GET", r["url"] as? String ?? "", p["timestamp"] as? Double ?? 0)
            }
            return []
        case "Network.responseReceived":
            guard let id = p["requestId"] as? String, let r = requests.removeValue(forKey: id),
                  let status = (p["response"] as? [String: Any])?["status"] as? Int else { return [] }
            // The built-in engine only sees fetch and XHR; of the rest (images, scripts) only the broken ones are worth a line.
            guard status >= 400 || ["XHR", "Fetch"].contains(p["type"] as? String ?? "") else { return [] }
            let ms = max(0, Int((((p["timestamp"] as? Double ?? r.at) - r.at) * 1000).rounded()))
            return [(status >= 400 ? "error" : "net", "\(r.method) \(Self.path(r.url)) \(status) \(ms)ms")]
        case "Network.loadingFailed":
            guard let id = p["requestId"] as? String else { return [] }
            let r = requests.removeValue(forKey: id)
            if p["canceled"] as? Bool == true || r == nil { return [] }  // navigating away cancels what was in flight
            return [("error", "\(r!.method) \(Self.path(r!.url)) failed")]
        default: return []
        }
    }

    /// Path and query, as the page script shows an address.
    static func path(_ address: String) -> String {
        guard let u = URL(string: address), u.host != nil || u.scheme == "http" || u.scheme == "https" else { return address }
        let path = u.path.isEmpty ? "/" : u.path
        return path + (u.query.map { "?" + $0 } ?? "")
    }

    /// One argument of a console call: strings as they are, the rest as the page script's JSON.stringify would roughly show them.
    static func text(_ o: [String: Any]) -> String {
        if let u = o["unserializableValue"] as? String { return u }
        switch o["type"] as? String {
        case "string": return o["value"] as? String ?? ""
        case "undefined": return "undefined"
        case "number", "boolean": return value(o["value"])
        case "object":
            if o["subtype"] as? String == "null" { return "null" }
            if let preview = o["preview"] as? [String: Any], let props = preview["properties"] as? [[String: Any]] {
                let isArray = o["subtype"] as? String == "array"
                // As JSON.stringify of the page script would show it (a preview holds the first few properties only).
                let parts = props.map { p -> String in
                    let v = p["type"] as? String == "string" ? "\"\(p["value"] as? String ?? "")\"" : (p["value"] as? String ?? "")
                    return isArray ? v : "\"\(p["name"] as? String ?? "")\":\(v)"
                }
                return isArray ? "[" + parts.joined(separator: ",") + "]" : "{" + parts.joined(separator: ",") + "}"
            }
            return o["description"] as? String ?? "Object"
        default: return o["description"] as? String ?? (o["value"].map(value) ?? "")
        }
    }

    private static func value(_ v: Any?) -> String {
        guard let v else { return "" }
        if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        if let d = v as? Double, d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
        return "\(v)"
    }

    /// "message at file:line", then the stack's frames when the message does not already carry them.
    static func exception(_ d: [String: Any]) -> String {
        let ex = d["exception"] as? [String: Any]
        let described = ex?["description"] as? String
        var message = described ?? d["text"] as? String ?? "Error"
        if (d["text"] as? String)?.hasPrefix("Uncaught (in promise)") == true {
            let reason = (ex?["description"] as? String)?.split(whereSeparator: \.isNewline).first.map(String.init) ?? (ex.map(text) ?? "")
            return "Unhandled rejection: " + reason
        }
        if described == nil, let t = d["text"] as? String, t.hasPrefix("Uncaught") { message = t }
        var text = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? message
        if let url = d["url"] as? String, !url.isEmpty { text += " at \(url):\((d["lineNumber"] as? Int ?? 0) + 1)" }
        let carried = message.contains("\n    at ")
        let frames = (d["stackTrace"] as? [String: Any])?["callFrames"] as? [[String: Any]] ?? []
        if !carried {
            for f in frames {
                let name = f["functionName"] as? String ?? ""
                let place = "\(f["url"] as? String ?? ""):\((f["lineNumber"] as? Int ?? 0) + 1):\((f["columnNumber"] as? Int ?? 0) + 1)"
                text += "\n    at " + (name.isEmpty ? place : "\(name) (\(place))")
            }
        } else {
            text += "\n" + message.split(whereSeparator: \.isNewline).dropFirst().joined(separator: "\n")
        }
        return text
    }
}
