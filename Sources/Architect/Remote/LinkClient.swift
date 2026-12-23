import Darwin
import Foundation

/// One connection to the helper `architect-link`, closed when nobody holds it any more. Reading and writing block.
final class LinkStream: @unchecked Sendable {
    let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    /// Ends it: whoever reads from it gets nothing more.
    func end() { shutdown(fd, SHUT_RDWR) }

    /// What came in, up to `most` bytes; empty at the end.
    func read(_ most: Int = 65536) -> Data {
        var buffer = [UInt8](repeating: 0, count: most)
        while true {
            let n = Darwin.read(fd, &buffer, most)
            if n > 0 { return Data(buffer[..<n]) }
            if n == 0 || errno != EINTR { return Data() }
        }
    }

    /// Exactly this many bytes; nil when it ends before.
    func exactly(_ count: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: count), have = 0
        while have < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + have, count - have) }
            if n > 0 { have += n } else if n == 0 || errno != EINTR { return nil }
        }
        return data
    }

    func write(_ data: Data) -> Bool { Daemon.writeAll(fd, [UInt8](data)) }

    /// A line of JSON. Read a byte at a time: what follows the line belongs to whoever reads next.
    func line() -> [String: Any]? {
        var line = Data()
        while line.count < 1_000_000 {
            let byte = read(1)
            if byte.isEmpty || byte[0] == 10 { break }
            line.append(byte)
        }
        return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    }

    /// How long reading may wait; 0: for ever.
    func waits(_ seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }
}

struct LinkError: LocalizedError {
    let text: String
    /// The Mac uses the port itself (op `forward`).
    var taken = false
    var errorDescription: String? { text }
}

/// Asks the helper things. The protocol is the doc comment of `link/src/main.rs`.
enum LinkClient {
    static let socketPath = supportDir.appendingPathComponent("link.sock").path

    /// Connects and asks; the answer, and the connection for what follows it. `seconds`: how long the answer may take.
    static func open(_ ask: [String: Any], seconds: Int = 45) async throws -> (answer: [String: Any], stream: LinkStream) {
        guard let line = try? JSONSerialization.data(withJSONObject: ask) else { throw LinkError(text: "That can't be sent.") }
        // Not on Swift's own threads: a computer that is off keeps this waiting.
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Result {
                    guard let fd = DaemonClient.connect(path: socketPath) else { throw LinkError(text: "The connection helper is not running.") }
                    let stream = LinkStream(fd)
                    stream.waits(seconds)
                    guard stream.write(line + [10]), let answer = stream.line() else { throw LinkError(text: "The computer did not answer.") }
                    if let error = answer["error"] as? String { throw LinkError(text: error, taken: answer["taken"] as? Bool == true) }
                    stream.waits(0)
                    var tv = timeval(tv_sec: 30, tv_usec: 0)  // a large file over a slow line; DaemonClient's 2 s are for this Mac
                    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                    return (answer, stream)
                })
            }
        }
    }

    @discardableResult
    static func ask(_ ask: [String: Any], seconds: Int = 45) async throws -> [String: Any] { try await open(ask, seconds: seconds).answer }
}
