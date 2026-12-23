import Foundation

/// A folder or file of a paired computer, as this Mac writes it: "/pc:<computer>/C:/code/app". So what works with
/// paths keeps working, and what reads a disk or runs git asks `Far.at` first whether the path is here at all.
/// A share is "/pc:<computer>/\\server/share/app", and a PC that is not Windows has "/pc:<computer>/home/me/app".
enum FarPath {
    /// The computer, and the path as it takes it, with forward slashes. Nil for a path of this Mac.
    static func split(_ path: String) -> (computer: String, there: String)? {
        guard path.hasPrefix("/pc:") else { return nil }
        let rest = path.dropFirst(4), slash = rest.firstIndex(of: "/") ?? rest.endIndex
        let there = String(rest[slash...].dropFirst())
        if isDrive(there) { return (String(rest[..<slash]), there.count == 2 ? there + "/" : there) }
        return (String(rest[..<slash]), there.hasPrefix(#"\\"#) ? "//" + there.dropFirst(2) : "/" + there)
    }

    /// A path as the computer writes it, whichever way its slashes go, as one here.
    static func here(_ there: String, on computer: String) -> String {
        let windows = isDrive(there) || there.hasPrefix(#"\\"#) || there.hasPrefix("//")
        guard windows else { return "/pc:\(computer)" + there }
        var p = there.replacingOccurrences(of: #"\"#, with: "/")
        while p.count > 2, p.hasSuffix("/") { p.removeLast() }
        // Git and Windows do not always agree on the case of the drive.
        return "/pc:\(computer)/" + (p.hasPrefix("//") ? #"\\"# + p.dropFirst(2) : p.prefix(1).uppercased() + p.dropFirst())
    }

    /// As the computer itself shows it, C:\code\app.
    static func native(_ path: String) -> String {
        guard let (_, there) = split(path) else { return path }
        return isDrive(there) || there.hasPrefix("//") ? there.replacingOccurrences(of: "/", with: #"\"#) : there
    }

    private static func isDrive(_ p: String) -> Bool {
        let u = Array(p.utf8.prefix(3))
        return u.count >= 2 && u[1] == UInt8(ascii: ":") && (u[0] | 0x20) >= UInt8(ascii: "a") && (u[0] | 0x20) <= UInt8(ascii: "z")
            && (u.count == 2 || u[2] == UInt8(ascii: "/") || u[2] == UInt8(ascii: "\\"))
    }
}
