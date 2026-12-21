import Foundation

/// Build folders (node_modules, target, .godot ...) found under the folders the owner chose.
enum StorageBuildFolders {
    /// A marker file next to the folder says what the folder is for.
    static let markers: [(files: [String], folders: [String], label: String)] = [
        (["package.json"], ["node_modules", ".next", ".nuxt", ".turbo", "dist"], "Node.js"),
        (["Cargo.toml"], ["target"], "Rust"),
        (["project.godot"], [".godot", ".import"], "Godot"),
        (["Package.swift"], [".build"], "Swift"),
        (["pyproject.toml", "requirements.txt"], [".venv", "venv"], "Python"),
        (["build.gradle", "build.gradle.kts"], ["build", ".gradle"], "JVM"),
        (["Podfile"], ["Pods"], "CocoaPods"),
    ]
    private static let wording = ["node_modules": "Node.js packages", ".godot": "Godot import cache", ".import": "Godot import cache",
                                  ".venv": "Python environment", "venv": "Python environment", "Pods": "CocoaPods packages"]
    private static let again: Set<String> = ["node_modules", "Pods", ".venv", "venv"]

    /// The marker file that makes `path`'s folder a build folder, if it is next to it right now.
    private static func marker(forFolderAt path: String) -> (file: String, label: String)? {
        let url = URL(fileURLWithPath: path), name = url.lastPathComponent, parent = url.deletingLastPathComponent().path
        for m in markers where m.folders.contains(name) {
            if let f = m.files.first(where: { FileManager.default.fileExists(atPath: parent + "/" + $0) }) { return (parent + "/" + f, m.label) }
        }
        return nil
    }

    static func hasMarker(forFolderAt path: String) -> Bool { marker(forFolderAt: path) != nil }

    /// "Rust build output", "Node.js packages" ...; nil when no marker file is next to the folder.
    static func label(forFolderAt path: String) -> String? {
        guard let m = marker(forFolderAt: path) else { return nil }
        return wording[URL(fileURLWithPath: path).lastPathComponent] ?? m.label + " build output"
    }

    /// Blocking. Walks each folder to depth 6, skipping projects (the Disk tab shows those).
    static func scan(folders: [String], projects: [String]) -> [DiskItem] {
        let fm = FileManager.default
        let skip = projects.map { URL(fileURLWithPath: $0).standardized.path }
        let names = Set(markers.flatMap(\.folders))
        var items: [DiskItem] = []
        func walk(_ dir: String, _ depth: Int) {
            if skip.contains(where: { dir == $0 || dir.hasPrefix($0 + "/") }) { return }
            for name in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() {
                let path = dir + "/" + name
                guard let a = try? fm.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeDirectory else { continue }
                if names.contains(name), let m = marker(forFolderAt: path) {
                    let bytes = DiskScan.du(path)
                    guard bytes >= DiskScan.minBytes else { continue }
                    let ignored = Git.run(["check-ignore", "-q", name], in: dir).ok
                    let repo = Git.run(["rev-parse", "--git-dir"], in: dir).ok
                    let dates = [m.file, dir + "/.git/HEAD", dir + "/.git/index"].compactMap { (try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
                    items.append(DiskItem(id: "build:" + path, kind: .folder, name: path.abbreviatingHome, detail: label(forFolderAt: path) ?? "Folder",
                                          bytes: bytes, path: path, removal: repo && !ignored ? .none : .trash, section: StorageSection.build,
                                          cost: again.contains(name) ? .downloadsAgain : .rebuilds, changed: dates.max()))
                    continue
                }
                if (name.hasPrefix(".") || name == "Library") || depth >= 6 { continue }
                walk(path, depth + 1)
            }
        }
        for f in folders { walk(URL(fileURLWithPath: f).standardized.path, 1) }
        return items
    }
}
