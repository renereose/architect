import Foundation

struct ClaudeItem: Identifiable, Equatable {
    enum Kind: String { case command, agent, skill }
    var id: String
    var kind: Kind
    var name: String, description: String, model: String, file: String
    var uses: [String] = [], usedBy: [String] = []
}

/// Reads commands, agents and skills from a project's .claude folder.
enum ClaudeScan {
    // ponytail: hand-rolled YAML subset (key: value, inline and block lists, folded text); no nested maps.
    static func frontmatter(_ text: String) -> (fields: [String: String], lists: [String: [String]], body: String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return ([:], [:], text) }
        var fields: [String: String] = [:], lists: [String: [String]] = [:]
        func unquote(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.count >= 2, let f = t.first, f == t.last, f == "\"" || f == "'" { return String(t.dropFirst().dropLast()) }
            return t
        }
        var i = 1
        while i < end {
            let line = lines[i]; i += 1
            guard let c = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("-") else { continue }
            let key = String(line[..<c]).trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            var cont: [String] = []
            while i < end, lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") || lines[i].hasPrefix("-") {
                cont.append(lines[i].trimmingCharacters(in: .whitespaces)); i += 1
            }
            if !cont.isEmpty, cont.allSatisfy({ $0.hasPrefix("-") || $0.isEmpty }) {
                lists[key] = cont.filter { !$0.isEmpty }.map { unquote(String($0.dropFirst())) }
                fields[key] = lists[key]!.joined(separator: ", ")
            } else {
                let head = [">", "|", ">-", "|-", ""].contains(v) ? [] : [v]
                let text = (head + cont).joined(separator: " ")
                fields[key] = unquote(text)
                let inner = v.hasPrefix("[") && v.hasSuffix("]") ? String(v.dropFirst().dropLast()) : v
                lists[key] = inner.split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty }
            }
        }
        return (fields, lists, lines[(end + 1)...].joined(separator: "\n"))
    }

    static func mentions(_ name: String, in text: String) -> Bool {
        guard name.count >= 3 else { return false }
        func word(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) || c == "_" || c == "-" }
        var from = text.startIndex
        while let r = text.range(of: name, range: from..<text.endIndex) {
            let before = r.lowerBound > text.startIndex ? text[text.index(before: r.lowerBound)] : nil
            let after = r.upperBound < text.endIndex ? text[r.upperBound] : nil
            if !(before.map(word) ?? false), !(after.map(word) ?? false) { return true }
            from = r.upperBound
        }
        return false
    }

    static func scan(_ root: String) -> [ClaudeItem] {
        if let (far, id) = Far.project(root) { return far.claudeItems(id) }
        return scan(base: root + "/.claude")
    }

    /// `base` holds the commands, agents and skills folders: a .claude folder, or a plugin's.
    static func scan(base: String) -> [ClaudeItem] {
        let fm = FileManager.default
        func files(_ sub: String, _ match: (String) -> Bool) -> [String] {
            let e = fm.enumerator(atPath: base + "/" + sub)
            return (e?.allObjects as? [String] ?? []).filter(match).sorted()
        }
        var items: [(ClaudeItem, [String], String)] = []  // item, skills list, body
        func add(_ kind: ClaudeItem.Kind, _ path: String, _ fallback: String) {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
            let f = frontmatter(text)
            let name = kind == .command ? fallback : (f.fields["name"].flatMap { $0.isEmpty ? nil : $0 } ?? fallback)
            let item = ClaudeItem(id: kind.rawValue + ":" + name, kind: kind, name: name,
                                  description: f.fields["description"] ?? "", model: f.fields["model"] ?? "", file: path)
            items.append((item, f.lists["skills"] ?? [], f.body))
        }
        for p in files("commands", { $0.hasSuffix(".md") }) {
            add(.command, base + "/commands/" + p, "/" + p.dropLast(3).replacingOccurrences(of: "/", with: ":"))
        }
        for p in files("agents", { $0.hasSuffix(".md") }) {
            add(.agent, base + "/agents/" + p, ((p as NSString).lastPathComponent as NSString).deletingPathExtension)
        }
        for d in ((try? fm.contentsOfDirectory(atPath: base + "/skills")) ?? []).sorted() {
            add(.skill, base + "/skills/" + d + "/SKILL.md", d)
        }
        var out = items.map(\.0)
        for (n, (x, listed, body)) in items.enumerated() {
            var uses: [String] = []
            for y in out where y.id != x.id && x.kind != .skill {
                if y.kind == .command && x.kind != .command { continue }
                if (y.kind == .skill && listed.contains(y.name)) || mentions(y.name, in: body) { uses.append(y.id) }
            }
            out[n].uses = uses
        }
        for x in out { for u in x.uses { if let j = out.firstIndex(where: { $0.id == u }) { out[j].usedBy.append(x.id) } } }
        return out
    }
}
