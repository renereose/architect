import AppKit
import UniformTypeIdentifiers

/// Turns things dropped on a terminal into file paths the program in it can read. Claude Code attaches an image
/// whose path is pasted into its prompt, so for a Claude session a pasted path is all an image needs.
enum DropFiles {
    static let types: [UTType] = [.fileURL, .image]
    private static let claudeReads: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]

    static func paths(_ providers: [NSItemProvider], claude: Bool) async -> [String] {
        var found: [String] = []
        for p in providers { if let path = await path(p, claude: claude) { found.append(path) } }
        return found
    }

    private static func path(_ p: NSItemProvider, claude: Bool) async -> String? {
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let url: URL? = await withCheckedContinuation { c in
                _ = p.loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url) }
            }
            if let url, url.isFileURL { return usable(url, claude: claude) }
        }
        // An image without a file: dragged out of a web page or an editor.
        guard let id = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else { return nil }
        let data: Data? = await withCheckedContinuation { c in
            _ = p.loadDataRepresentation(forTypeIdentifier: id) { data, _ in c.resume(returning: data) }
        }
        return data.flatMap { save($0, ext: UTType(id)?.preferredFilenameExtension ?? "png", claude: claude) }
    }

    /// The file's own path, or that of a copy when the original may vanish (the floating screenshot thumbnail is a
    /// temporary file), has control characters in its name, or is an image format Claude does not read.
    static func usable(_ url: URL, claude: Bool) -> String? {
        let path = url.resolvingSymlinksInPath().path, ext = url.pathExtension.lowercased()
        let image = UTType(filenameExtension: ext)?.conforms(to: .image) == true
        let temporary = image && path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path)
        let odd = path.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        guard temporary || odd || (claude && image && !claudeReads.contains(ext)) else { return path }
        guard let data = try? Data(contentsOf: url) else { return odd ? nil : path }
        return save(data, ext: ext, claude: claude) ?? (odd ? nil : path)
    }

    /// Writes into the system's temporary folder, which macOS empties by itself.
    private static func save(_ data: Data, ext: String, claude: Bool) -> String? {
        var data = data, ext = ext.filter(\.isLetter)
        if claude, !claudeReads.contains(ext), let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            data = png; ext = "png"
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("architect-drops", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(UUID().uuidString + (ext.isEmpty ? "" : "." + ext))
        guard (try? data.write(to: file)) != nil else { return nil }
        return file.path
    }

    /// Backslash-escaped for the shell, the way Terminal types a dropped file.
    static func escape(_ path: String) -> String {
        path.reduce(into: "") { out, c in
            if !(c.isLetter || c.isNumber || "/._-+:@%,~".contains(c)) { out.append("\\") }
            out.append(c)
        }
    }
}
