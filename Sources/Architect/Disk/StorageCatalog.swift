import Foundation

/// A known developer storage location; `paths` are relative to the home folder.
struct StorageEntry {
    let id, name, ecosystem: String
    let paths: [String]
    let cost: DiskItem.Cost
}

enum StorageCatalog {
    private static func e(_ id: String, _ name: String, _ eco: String, _ paths: [String], _ cost: DiskItem.Cost = .downloadsAgain) -> StorageEntry {
        StorageEntry(id: id, name: name, ecosystem: eco, paths: paths, cost: cost)
    }

    // ponytail: default paths only; honour npm_config_cache, CARGO_HOME, GOMODCACHE when someone reports a miss
    static let entries: [StorageEntry] = [
        e("npm", "npm cache", "Node.js", [".npm/_cacache"]),
        e("pnpm", "pnpm store", "Node.js", ["Library/pnpm/store"]),
        e("pnpm-meta", "pnpm metadata cache", "Node.js", ["Library/Caches/pnpm"]),
        e("yarn", "Yarn cache", "Node.js", ["Library/Caches/Yarn", ".yarn/berry/cache"]),
        e("bun", "Bun cache", "Node.js", [".bun/install/cache"]),
        e("playwright", "Playwright browsers", "Node.js", ["Library/Caches/ms-playwright"]),
        e("puppeteer", "Puppeteer browsers", "Node.js", [".cache/puppeteer"]),
        e("cypress", "Cypress binaries", "Node.js", ["Library/Caches/Cypress"]),
        e("electron", "Electron downloads", "Node.js", ["Library/Caches/electron"]),
        e("corepack", "Corepack", "Node.js", [".cache/node"]),
        e("prisma", "Prisma engines", "Node.js", [".cache/prisma"]),
        e("cargo-registry", "Cargo registry", "Rust", [".cargo/registry"]),
        e("sccache", "sccache", "Rust", ["Library/Caches/Mozilla.sccache"], .rebuilds),
        e("rustup-downloads", "rustup downloads", "Rust", [".rustup/downloads", ".rustup/tmp"]),
        e("cargo-git", "Cargo git checkouts", "Rust", [".cargo/git"]),
        e("godot-shader", "Godot shader cache", "Godot", ["Library/Application Support/Godot/shader_cache"]),
        e("godot-cache", "Godot cache", "Godot", ["Library/Caches/Godot"]),
        e("pip", "pip cache", "Python", ["Library/Caches/pip"]),
        e("uv", "uv cache", "Python", [".cache/uv"]),
        e("poetry", "Poetry cache", "Python", ["Library/Caches/pypoetry"]),
        e("go-mod", "Go module cache", "Go", ["go/pkg/mod"]),
        e("go-build", "Go build cache", "Go", ["Library/Caches/go-build"]),
        e("gradle", "Gradle caches", "JVM", [".gradle/caches"]),
        e("maven", "Maven repository", "JVM", [".m2/repository"]),
        e("derived-data", "Xcode DerivedData", "Xcode", ["Library/Developer/Xcode/DerivedData"], .rebuilds),
        e("archives", "Xcode Archives", "Xcode", ["Library/Developer/Xcode/Archives"], .reinstall),
        e("device-support", "iOS DeviceSupport", "Xcode", ["Library/Developer/Xcode/iOS DeviceSupport"], .reinstall),
        e("simulator-caches", "Simulator caches", "Xcode", ["Library/Developer/CoreSimulator/Caches"]),
        e("cocoapods", "CocoaPods cache", "Xcode", ["Library/Caches/CocoaPods"]),
        e("homebrew", "Homebrew cache", "Homebrew", ["Library/Caches/Homebrew"]),
    ]

    /// Blocking. The known locations that exist and are big enough, then big cache folders nobody listed. Reads only inside `home`.
    static func scan(home: String = DiskScan.home, otherMin: Int64 = 100_000_000) -> [DiskItem] {
        let fm = FileManager.default
        var items: [DiskItem] = []
        var known: [String] = []
        for entry in entries {
            for rel in entry.paths {
                let path = home + "/" + rel
                known.append(path)
                guard fm.fileExists(atPath: path) else { continue }
                let bytes = DiskScan.du(path)
                guard bytes >= DiskScan.minBytes else { continue }
                items.append(DiskItem(id: "cache:" + path, kind: .cache, name: entry.name, detail: entry.ecosystem, bytes: bytes, path: path,
                                      removal: .trash, section: StorageSection.caches, cost: entry.cost))
            }
        }
        for (parent, section) in [(home + "/.cache", StorageSection.other), (home + "/Library/Caches", StorageSection.apps)] {
            for name in ((try? fm.contentsOfDirectory(atPath: parent)) ?? []).sorted() {
                let path = parent + "/" + name
                guard (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeDirectory else { continue }
                if known.contains(where: { $0 == path || $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }) { continue }
                let bytes = DiskScan.du(path)
                guard bytes >= otherMin else { continue }
                items.append(DiskItem(id: "other-cache:" + path, kind: .cache, name: "~" + path.dropFirst(home.count), detail: "Unknown cache folder",
                                      bytes: bytes, path: path, removal: .trash, section: section, cost: nil))
            }
        }
        return items
    }
}
