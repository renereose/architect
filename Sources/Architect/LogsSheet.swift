import SwiftUI

/// The last 200 lines of a container's output (stdout and stderr merged).
struct LogsSheet: View {
    let container: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var text = "Loading…"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            ScrollView {
                Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.terminalText)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.background(Theme.bg)
        }
        .frame(width: 720, height: 480)
        .task {
            let id = container
            text = await Task.detached { Self.logs(id) }.value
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
