import SwiftUI

/// The last 200 lines of a container's output (stdout and stderr merged).
struct LogsSheet: View {
    let container: String
    let title: String
    /// The project's folder.
    let root: String
    @Environment(\.dismiss) private var dismiss
    @State private var text = "Loading…"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(Space.l)
            ScrollView {
                Text(text).font(.mono(.caption)).foregroundStyle(Theme.terminalText)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Space.l)
            }.background(Theme.bg)
        }
        .frame(width: 720, height: 480)
        .task {
            let id = container, root = root
            text = await Task.detached { Far.project(root).map { $0.far.logs($0.id, id) } ?? Self.logs(id) }.value
        }
    }

    nonisolated static func logs(_ id: String) -> String {
        guard let bin = DiskScan.dockerBinary() else { return "Docker not found" }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["logs", "--tail", "200", id]
        p.standardOutput = pipe
        p.standardError = pipe  // one pipe keeps the two streams in order
        guard (try? p.run()) != nil else { return "Could not start docker" }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: d, as: UTF8.self)
        return s.isEmpty ? "(no output)" : s
    }
}
