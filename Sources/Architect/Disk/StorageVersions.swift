import Foundation

/// Installed language versions and simulator runtimes.
enum StorageVersions {
    /// Folders whose direct children are installed versions; relative to the home folder.
    static let roots: [(path: String, label: String)] = [
        (".nvm/versions/node", "Node.js · nvm"), ("Library/Application Support/fnm/node-versions", "Node.js · fnm"),
        (".volta/tools/image/node", "Node.js · Volta"), (".rustup/toolchains", "Rust toolchain"), (".pyenv/versions", "Python · pyenv"),
        ("Library/Application Support/Godot/export_templates", "Godot export templates"),
    ]

    /// Blocking. A name in `active` matches exactly or as a prefix up to "-" or "." ("stable" for "stable-aarch64-apple-darwin").
    static func scan(home: String, active: Set<String> = []) -> [DiskItem] {
        let fm = FileManager.default
        var items: [DiskItem] = []
        for root in roots {
            let dir = home + "/" + root.path
            for name in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() {
                let path = dir + "/" + name
                guard (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeDirectory else { continue }
                let inUse = active.contains { name == $0 || name.hasPrefix($0 + "-") || name.hasPrefix($0 + ".") }
                items.append(DiskItem(id: "version:" + path, kind: .folder, name: name, detail: root.label + (inUse ? " · in use" : ""), bytes: DiskScan.du(path),
                                      path: path, removal: inUse ? .none : .trash, section: StorageSection.versions, cost: .reinstall))
            }
        }
        return items
    }

    /// The versions the tools use by default, from plain files. Best effort.
    static func active(home: String) -> Set<String> {
        func read(_ rel: String) -> String? { try? String(contentsOfFile: home + "/" + rel, encoding: .utf8) }
        var set = Set<String>()
        for line in (read(".rustup/settings.toml") ?? "").split(separator: "\n") where line.hasPrefix("default_toolchain") {
            if let v = line.split(separator: "\"").dropFirst().first { set.insert(String(v)) }
        }
        for line in (read(".pyenv/version") ?? "").split(whereSeparator: \.isNewline) { set.insert(line.trimmingCharacters(in: .whitespaces)) }
        if var a = read(".nvm/alias/default")?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            if let b = read(".nvm/alias/" + a)?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty { a = b }
            set.insert(a.hasPrefix("v") ? a : "v" + a)
        }
        return set
    }

    /// Simulator runtimes from `xcrun simctl runtime list -j`. Empty when Xcode is not there or the output is not understood.
    static func simulators() -> [DiskItem] {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") else { return [] }
        let r = DiskScan.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"])
        guard r.ok, let o = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any] else { return [] }
        var items: [DiskItem] = []
        for (key, v) in o.sorted(by: { $0.key < $1.key }) {
            guard let d = v as? [String: Any], let size = (d["sizeBytes"] as? NSNumber)?.int64Value, size > 0 else { continue }
            let id = (d["runtimeIdentifier"] as? String) ?? (d["platformIdentifier"] as? String) ?? ""
            var platform = id.split(separator: ".").last.map(String.init) ?? "Simulator"
            platform = platform.split(separator: "-").first.map(String.init) ?? platform
            if platform.lowercased().hasSuffix("simulator") { platform = String(platform.dropLast(9)) }
            let name = [platform, d["version"] as? String].compactMap { $0 }.joined(separator: " ") + " Simulator"
            items.append(DiskItem(id: "sim:" + key, kind: .other, name: name, detail: "Simulator runtime", bytes: size, path: nil,
                                  removal: (d["deletable"] as? Bool) == false ? .none : .simRuntime(key), section: StorageSection.versions, cost: .reinstall))
        }
        return items
    }
}
