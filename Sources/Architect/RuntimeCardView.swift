import SwiftUI

struct RuntimeCardView: View {
    let card: RuntimeCard
    let open: (RuntimeCard) -> Void       // terminal card: show its session
    let done: () -> Void                  // refresh after an action
    @State private var confirm = false
    @State private var logs = false
    @State private var error: String?

    private var border: Color { card.origin == .docker ? Color(hex: 0x2F5A94) : card.origin == .terminal ? Color(hex: 0x7A5A22) : Theme.line }
    private var tint: Color { card.origin == .docker ? Color(hex: 0x6AA9FF) : card.origin == .terminal ? Theme.accent : Theme.secondary }
    private var isDocker: Bool { card.container != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(card.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer()
                Text(card.origin.rawValue).font(.system(size: 12)).foregroundStyle(tint)
            }
            Text(card.command).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.terminalText).lineLimit(2)
            HStack(spacing: 6) {
                ForEach(card.ports, id: \.self) { p in
                    Button(":" + String(p)) { NSWorkspace.shared.open(URL(string: "http://localhost:\(p)")!) }
                        .buttonStyle(.plain).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.accent).fixedSize()
                }
                Text(card.meta).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 8) {
                if isDocker {
                    if card.origin == .docker { button("Restart") { confirm = true } } else { button("Start") { docker("start") } }
                    button("Logs") { logs = true }
                } else {
                    button("Stop") { confirm = true }
                    if card.session != nil { button("Open") { open(card) } }
                    else { button("Reveal") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: card.meta.expandingHome) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(border, lineWidth: 1))
        .confirmationDialog(isDocker ? "Restart \(card.name)?" : "Stop \(card.name) (pid \(card.pid ?? 0))?", isPresented: $confirm) {
            if isDocker { Button("Restart") { docker("restart") } }
            else { Button("Stop", role: .destructive) { if let p = card.pid { kill(p, SIGTERM) }; done() } }
        }
        .sheet(isPresented: $logs) { LogsSheet(container: card.container ?? "", title: card.command) }
        .alert("Docker failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
    }

    private func button(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).frame(maxWidth: .infinity) }
    }

    private func docker(_ verb: String) {
        guard let id = card.container, let bin = DiskScan.dockerBinary() else { return }
        Task {
            let r = await Task.detached { DiskScan.run(bin, [verb, "--", id]) }.value
            if !r.ok { error = r.err.isEmpty ? "docker \(verb) failed" : r.err }
            done()
        }
    }
}

private extension String {
    var expandingHome: String { hasPrefix("~") ? NSHomeDirectory() + dropFirst() : self }
}
