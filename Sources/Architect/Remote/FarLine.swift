import Foundation

/// What a terminal's view talks to: the daemon of this Mac (`Attached`), or a paired computer (`FarLine`).
@MainActor
protocol TerminalLine: AnyObject {
    func send(_ bytes: ArraySlice<UInt8>)
    func resize(cols: Int, rows: Int)
    func close()
}

extension Attached: TerminalLine {}

/// A terminal of a paired computer, shown here. What is typed before it is there waits, in its order.
@MainActor
final class FarLine: TerminalLine {
    private let far: Far, id: String
    private var channel: UInt32 = 0
    private var there = false, closed = false
    private var waiting: [() -> Void] = []

    enum End { case taken, failed(String) }

    /// Shows the terminal `id`; one that does not run yet is opened in `folder`, with `claude` started on these arguments.
    init(far: Far, id: String, project: String, name: String, folder: String, claude: [String]?, cols: Int, rows: Int,
         onData: @escaping ([UInt8]) -> Void, onEnd: @escaping (End) -> Void) {
        self.far = far
        self.id = id
        let (channel, argument) = far.channel { [weak self] data in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                if data.isEmpty { self.close(); return onEnd(.taken) }
                onData([UInt8](data))
                far.send("drew_terminal", ["output": Int(self.channel), "bytes": data.count])  // or the program there is held up
            }
        }
        self.channel = channel
        var ask: [String: Any] = ["id": id, "project": project, "name": name, "folder": folder, "cols": cols, "rows": rows, "output": argument, "connect": Preferences.shared.connectClaude]
        ask["claude"] = claude
        far.send("far_terminal", ask) { [weak self] answer in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                if case .failure(let e) = answer {
                    self.close()
                    if !(e is LinkError) { onEnd(.failed(e.localizedDescription)) }  // a lost connection ends every line, see Terminals.lost
                    return
                }
                self.there = true
                self.waiting.forEach { $0() }
                self.waiting = []
            }
        }
    }

    private func tell(_ command: String, _ args: [String: Any]) {
        guard !closed else { return }  // another window has it, and this one's size and keys are not its own any more
        let work = { [far] in far.send(command, args) }
        if there { work() } else { waiting.append(work) }
    }

    func send(_ bytes: ArraySlice<UInt8>) { tell("write_terminal", ["id": id, "data": String(decoding: bytes, as: UTF8.self)]) }
    func resize(cols: Int, rows: Int) { tell("resize_terminal", ["id": id, "cols": min(cols, 1000), "rows": min(rows, 1000)]) }

    /// Shows it no more. It goes on there.
    func close() {
        closed = true
        waiting = []
        far.close(channel: channel)
    }
}
