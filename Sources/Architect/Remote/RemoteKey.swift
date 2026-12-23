import CryptoKit
import Foundation

/// What `selectedProject` holds for a project of another computer: "pc:<computer>/<project>". It is no UUID: its
/// id on this Mac is `uuid`.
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

    /// Its `Project.id` here, which also the browser's tabs and cookies are kept by: always the same, and never that of one
    /// on this Mac, which may have the same id after a copied projects.json.
    var uuid: UUID {
        SHA256.hash(data: Data(text.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
