import Foundation

struct DiskItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case folder, git, other, worktree, transcripts, temp, derivedData, image, volume, container, buildCache, cache }
    enum Cost: String, Codable { case downloadsAgain, rebuilds, reinstall }
    enum Removal: Codable, Equatable { case none, trash, image(String), volume(String), container(String), buildCache, simRuntime(String), simUnavailable, worktree(repo: String, path: String) }
    var id: String
    var kind: Kind
    var name: String
    var detail: String
    var bytes: Int64
    var path: String?
    var removal: Removal
    var section: String? = nil
    var cost: Cost? = nil
    /// When the repository a build folder belongs to was last changed.
    var changed: Date? = nil
    /// The project folder a worktree belongs to.
    var owner: String? = nil
    /// For a worktree: whether the main branch already has all of its commits and nothing is uncommitted.
    var merged: Bool? = nil
}

struct DiskReport: Codable {
    var items: [DiskItem]
    var scanned: Date
    var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// What `docker system df -v` reports, trimmed to what claiming needs.
struct DockerData {
    struct Image { var id, repo, tag: String; var size, unique, shared: Int64 }
    struct Container { var id, names, image, state: String; var labels: [String: String]; var mounts: [String]; var bytes: Int64 }
    struct Volume { var name: String; var labels: [String: String]; var bytes: Int64 }
    var images: [Image] = [], containers: [Container] = [], volumes: [Volume] = []
    var cacheBytes: Int64 = 0, cacheCount = 0
}

/// Blocking disk measuring and Docker parsing. Call off the main actor.
enum DiskScan {
    static let culprits: Set<String> = ["node_modules", ".build", "build", "dist", "target", ".next", ".nuxt", ".turbo", ".cache", ".venv",
        "venv", "__pycache__", ".gradle", "Pods", "DerivedData", "coverage", "logs", "tmp", ".pytest_cache", ".mypy_cache", "vendor", ".godot", ".import"]
    static let minBytes: Int64 = 1_000_000
    static let home = NSHomeDirectory()

    // MARK: sizes and parsing

    /// "385MB", "12.3kB", "0B" in Docker's decimal units; "N/A" or garbage is 0.
    static func bytes(_ s: String) -> Int64 {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        guard let i = t.firstIndex(where: { $0.isLetter }), let n = Double(t[..<i]) else { return 0 }
        let unit: [String: Double] = ["b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9, "tb": 1e12]
        return Int64(n * (unit[String(t[i...])] ?? 0))
    }

    /// "k=v,k=v" to a dictionary.
    static func labels(_ s: String) -> [String: String] {
        var d: [String: String] = [:]
        for pair in s.split(separator: ",") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            d[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
        }
        return d
    }

    /// Claude Code's folder name for a project path.
    static func enc(_ path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Kilobytes of a path via du; 0 when it cannot be read.
    static func du(_ path: String) -> Int64 {
        let r = run("/usr/bin/du", ["-sk", path])
        return (Int64(r.out.split(whereSeparator: { $0 == "\t" || $0 == " " }).first ?? "") ?? 0) * 1024
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) -> (ok: Bool, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, "", "could not start \(exe)") }
        // ponytail: stdout is read to the end before stderr; a command with more than 64 KB of stderr would stall.
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: project folder

    /// The folder broken down by the usual culprits, plus one "Other files" row.
    static func folder(_ root: String) -> [DiskItem] {
        var items: [DiskItem] = []
        var other: Int64 = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey]
        let repo = Git.run(["rev-parse", "--git-dir"], in: root).ok
        if let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys) {
            for case let url as URL in e {
                let v = try? url.resourceValues(forKeys: Set(keys))
                if v?.isSymbolicLink == true { continue }
                guard v?.isDirectory == true else { other += Int64(v?.totalFileAllocatedSize ?? 0); continue }
                let isGit = e.level == 1 && url.lastPathComponent == ".git"
                guard isGit || culprits.contains(url.lastPathComponent) else { continue }
                e.skipDescendants()
                let rel = url.pathComponents.suffix(e.level).joined(separator: "/")  // the enumerator may report /private/tmp for /tmp
                // The Trash is only offered for what git ignores (build output, dependencies): a `vendor` or `build`
                // folder that git does not ignore may be source.
                let kept = !isGit && repo && !Git.run(["check-ignore", "-q", rel], in: root).ok
                items.append(DiskItem(id: "folder:" + url.path, kind: isGit ? .git : .folder, name: rel,
                                      detail: isGit ? "Git history" : kept ? "Folder · not ignored by git" : StorageBuildFolders.label(forFolderAt: url.path) ?? "Folder", bytes: du(url.path),
                                      path: url.path, removal: isGit || kept ? .none : .trash))
            }
        }
        items = items.filter { $0.bytes >= minBytes }
        items.append(DiskItem(id: "other:" + root, kind: .other, name: "Other files", detail: "Everything else in the folder",
                              bytes: other, path: root, removal: .none))
        return items
    }

    /// Paths of the repository's other worktrees.
    static func worktrees(_ root: String) -> [String] {
        let r = Git.run(["worktree", "list", "--porcelain"], in: root)
        guard r.ok else { return [] }
        return r.out.split(separator: "\n").filter { $0.hasPrefix("worktree ") }.map { String($0.dropFirst(9)) }
            .filter { $0.realPath != root.realPath }
    }

    /// Everything a project costs outside Docker: folder, worktrees, agent transcripts and temp files, Xcode builds.
    static func project(_ root: String) -> (items: [DiskItem], roots: [String]) {
        var items = folder(root)
        let trees = worktrees(root)
        for w in trees {
            items.append(DiskItem(id: "worktree:" + w, kind: .worktree, name: w.abbreviatingHome, detail: "Git worktree",
                                  bytes: du(w), path: w, removal: .none))
        }
        func add(_ kind: DiskItem.Kind, _ name: String, _ path: String, _ detail: String) {
            guard FileManager.default.fileExists(atPath: path) else { return }
            items.append(DiskItem(id: "\(kind.rawValue):" + path, kind: kind, name: name, detail: detail, bytes: du(path), path: path, removal: .trash))
        }
        for p in [root] + trees {
            add(.transcripts, "Claude transcripts", "\(home)/.claude/projects/\(enc(p))", p == root ? "Agent session history" : "Agent session history · " + p.abbreviatingHome)
            add(.temp, "Claude temp files", "/private/tmp/claude-\(getuid())/\(enc(p))", p == root ? "Agent scratch files" : "Agent scratch files · " + p.abbreviatingHome)
        }
        let derived = home + "/Library/Developer/Xcode/DerivedData"
        for d in (try? FileManager.default.contentsOfDirectory(atPath: derived)) ?? [] {
            let plist = NSDictionary(contentsOfFile: "\(derived)/\(d)/info.plist")
            if let ws = plist?["WorkspacePath"] as? String, ws == root || ws.hasPrefix(root + "/") {
                add(.derivedData, d, "\(derived)/\(d)", "Xcode build data")
            }
        }
        return (items.filter { $0.kind == .other || $0.bytes >= minBytes }, [root] + trees)
    }

    // MARK: Docker

    static func dockerBinary() -> String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home + "/.docker/bin/docker", home + "/.orbstack/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The whole machine's Docker data, or a note saying why there is none.
    static func docker() -> (data: DockerData?, note: String?) {
        guard let bin = dockerBinary() else { return (nil, "Docker not found") }
        let r = run(bin, ["system", "df", "-v", "--format", "{{json .}}"])
        guard r.ok else { return (nil, "Docker is not running") }
        guard let d = parse(Data(r.out.utf8)) else { return (nil, "Docker output not understood") }
        return (d, nil)
    }

    static func parse(_ json: Data) -> DockerData? {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        func list(_ k: String) -> [[String: String]] { (o[k] as? [[String: Any]] ?? []).map { $0.compactMapValues { $0 as? String } } }
        var d = DockerData()
        d.images = list("Images").map {
            DockerData.Image(id: $0["ID"] ?? "", repo: $0["Repository"] ?? "", tag: $0["Tag"] ?? "", size: bytes($0["Size"] ?? ""),
                             unique: bytes($0["UniqueSize"] ?? ""), shared: bytes($0["SharedSize"] ?? ""))
        }
        d.containers = list("Containers").map {
            DockerData.Container(id: $0["ID"] ?? "", names: $0["Names"] ?? "", image: $0["Image"] ?? "", state: $0["State"] ?? "",
                                 labels: labels($0["Labels"] ?? ""), mounts: ($0["Mounts"] ?? "").split(separator: ",").map(String.init),
                                 bytes: bytes($0["Size"] ?? ""))
        }
        d.volumes = list("Volumes").map { DockerData.Volume(name: $0["Name"] ?? "", labels: labels($0["Labels"] ?? ""), bytes: bytes($0["Size"] ?? "")) }
        let cache = list("BuildCache")
        d.cacheCount = cache.count
        d.cacheBytes = cache.reduce(0) { $0 + bytes($1["Size"] ?? "") }
        return d
    }

    /// Splits off what the project (its folder and worktrees, `roots`) owns: containers started from it by
    /// compose, the volumes and images those use, and compose's default-named volumes and images.
    static func claim(docker: DockerData, roots: [String]) -> (claimed: [DiskItem], rest: DockerData) {
        func inside(_ p: String) -> Bool { roots.contains { p == $0 || p.hasPrefix($0 + "/") } }
        let mine = docker.containers.filter { inside($0.labels["com.docker.compose.project.working_dir"] ?? "") }
        var names = Set(mine.compactMap { $0.labels["com.docker.compose.project"] })
        for r in roots where ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml"]
            .contains(where: { FileManager.default.fileExists(atPath: r + "/" + $0) }) {
            // ponytail: ignores a `name:` key and COMPOSE_PROJECT_NAME; a project named that way is not matched by folder name.
            names.insert(String(URL(fileURLWithPath: r).lastPathComponent.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }))
        }
        let mounts = mine.flatMap { $0.mounts }
        let volumes = docker.volumes.filter { v in
            names.contains(v.labels["com.docker.compose.project"] ?? "\0") || mounts.contains { $0 == v.name || ($0.count >= 12 && v.name.hasPrefix($0)) }
        }
        let used = Set(mine.map { $0.image })
        let images = docker.images.filter { i in
            let hex = i.id.replacingOccurrences(of: "sha256:", with: "")
            return used.contains { $0 == i.repo || $0 == i.repo + ":" + i.tag || ($0.count >= 12 && hex.hasPrefix($0)) }
                || names.contains { i.repo.hasPrefix($0 + "-") || i.repo.hasPrefix($0 + "_") }
        }
        var rest = docker
        rest.containers.removeAll { c in mine.contains { $0.id == c.id } }
        rest.volumes.removeAll { v in volumes.contains { $0.name == v.name } }
        rest.images.removeAll { i in images.contains { $0.id == i.id && $0.tag == i.tag && $0.repo == i.repo } }
        var d = docker
        d.containers = mine; d.volumes = volumes; d.images = images
        d.cacheBytes = 0; d.cacheCount = 0
        return (rows(d), rest)
    }

    /// Rows for Docker data (build cache only when there is any), zero-byte ones dropped.
    static func rows(_ d: DockerData) -> [DiskItem] {
        var items: [DiskItem] = []
        let f = ByteCountFormatter()
        f.countStyle = .file
        for i in d.images {
            // Removed by name when it has one, so only this tag goes and an image with other tags survives.
            let tagged = ![i.repo, i.tag].contains { $0.isEmpty || $0 == "<none>" }
            items.append(DiskItem(id: "image:\(i.id):\(i.repo):\(i.tag)", kind: .image, name: i.tag.isEmpty || i.tag == "<none>" ? i.repo : i.repo + ":" + i.tag,
                                  detail: i.shared > 0 ? "Docker image · \(f.string(fromByteCount: i.size)) with shared layers" : "Docker image",
                                  bytes: i.unique, path: nil, removal: .image(tagged ? i.repo + ":" + i.tag : i.id)))
        }
        for v in d.volumes {
            items.append(DiskItem(id: "volume:" + v.name, kind: .volume, name: v.name, detail: "Docker volume", bytes: v.bytes, path: nil, removal: .volume(v.name)))
        }
        for c in d.containers {
            items.append(DiskItem(id: "container:" + c.id, kind: .container, name: c.names, detail: "Docker container · " + c.state, bytes: c.bytes, path: nil, removal: .container(c.id)))
        }
        if d.cacheBytes > 0 {
            items.append(DiskItem(id: "buildCache", kind: .buildCache, name: "Build cache", detail: "\(d.cacheCount) entries", bytes: d.cacheBytes, path: nil, removal: .buildCache))
        }
        return items.filter { $0.bytes > 0 }
    }

    /// Runs a docker command that removes something; returns docker's error, or nil.
    static func dockerRemove(_ item: DiskItem.Removal) -> String? {
        guard let bin = dockerBinary() else { return "Docker not found" }
        let args: [String]
        switch item {
        case .image(let id): args = ["image", "rm", "--", id]
        case .volume(let n): args = ["volume", "rm", "--", n]
        case .container(let id): args = ["rm", "--", id]
        case .buildCache: args = ["builder", "prune", "-f"]
        default: return "Nothing to remove"
        }
        let r = run(bin, args)
        return r.ok ? nil : (r.err.isEmpty ? "Docker failed" : r.err)
    }

    // MARK: trash safety

    /// True only for a path strictly inside a project folder or one of the agent and Xcode data folders.
    static func mayTrash(_ path: String, roots: [String]) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let p = URL(fileURLWithPath: path).standardized.path
        let allowed = roots.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).standardized.path }
            + ["\(home)/.claude/projects", "/private/tmp/claude-\(getuid())", "\(home)/Library/Developer/Xcode/DerivedData"]
        return allowed.contains { $0 != "/" && p.hasPrefix($0 + "/") }
    }
}
