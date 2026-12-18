import SwiftUI

/// The output of a plugin command run in the background, while it runs and after.
struct PluginRunSheet: View {
    let run: PluginRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary)
                    Text(run.line).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let status = run.status {
                    Text(status == 0 ? "Done" : "Ended with status \(status)").font(.system(size: 12)).foregroundStyle(status == 0 ? Theme.green : Theme.error)
                } else {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: run.stop).buttonStyle(ArchButton())
                }
                Button("Close", action: run.close).buttonStyle(ArchButton(primary: true)).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            ScrollView {
                Text(run.output.isEmpty ? (run.status == nil ? "Running…" : "(no output)") : run.output)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.terminalText)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .defaultScrollAnchor(.bottom)
            .background(Theme.inset)
        }
        .frame(width: 640, height: 400)
        .background(Theme.bg)
    }
}
