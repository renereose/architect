import SwiftUI

/// The output of a plugin command run in the background, while it runs and after.
struct PluginRunSheet: View {
    let run: PluginRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(run.title).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
                    Text(run.line).font(.mono(.caption)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let status = run.status {
                    Text(status == 0 ? "Done" : "Ended with status \(status)").font(.ui(.body)).foregroundStyle(status == 0 ? Theme.green : Theme.error)
                } else {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: run.stop).buttonStyle(ArchButton())
                }
                Button("Close", action: run.close).buttonStyle(ArchButton(primary: true)).keyboardShortcut(.cancelAction)
            }
            .padding(Space.l)
            ScrollView {
                Text(run.output.isEmpty ? (run.status == nil ? "Running…" : "(no output)") : run.output)
                    .font(.mono(.caption)).foregroundStyle(Theme.terminalText)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Space.l)
            }
            .defaultScrollAnchor(.bottom)
            .background(Theme.inset)
        }
        .frame(width: 640, height: 400)
        .background(Theme.bg)
    }
}
