import CryptoKit
import Foundation

/// A project on a paired computer, as its sidebar row needs it. The projects themselves stay on that computer.
struct RemoteProject: Equatable, Identifiable {
    let id: String, name: String, path: String
    let open: Int
    let work: WorkMark?

    init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String, let name = json["name"] as? String else { return nil }
        self.id = id
        self.name = name
        path = json["path"] as? String ?? ""
        open = json["open"] as? Int ?? 0
        let marks: [String: WorkMark] = ["idle": .idle, "working": .working, "exited": .exited, "done": .done, "needsInput": .needsInput]
        work = (json["work"] as? String).flatMap { marks[$0] }
    }
}

/// What `selectedProject` holds for a project of another computer: "pc:<computer>/<project>". It is no UUID, so
/// everything that works on this Mac's projects sees none selected.
struct RemoteKey: Hashable {
    let computer: String
    /// Empty: the computer itself, with no project shown.
    let project: String

    init(_ computer: String, _ project: String = "") { self.computer = computer; self.project = project }

    init?(text: String) {
        guard text.hasPrefix("pc:"), let slash = text.firstIndex(of: "/") else { return nil }
        self.init(String(text[text.index(text.startIndex, offsetBy: 3)..<slash]), String(text[text.index(after: slash)...]))
        if computer.isEmpty { return nil }
    }

    var text: String { "pc:\(computer)/\(project)" }

    /// For what is kept by UUID, the browser's tabs and cookies: always the same for a project, and never that of one
    /// on this Mac, which may have the same id after a copied projects.json.
    var uuid: UUID {
        SHA256.hash(data: Data(text.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
