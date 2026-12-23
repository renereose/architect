import SwiftUI

struct RuntimeCardView: View {
    let card: RuntimeCard
    /// The project's folder.
    let root: String
    let open: (RuntimeCard) -> Void       // terminal card: show its session
    let done: () -> Void                  // refresh after an action
    @State private var confirm = false
    @State private var logs = false
    @State private var error: String?

    private var border: Color { card.origin == .docker ? Theme.blue.opacity(0.5) : card.origin == .terminal ? Theme.accent.opacity(0.5) : Theme.line }
    private var tint: Color { card.origin == .docker ? Theme.blue : card.origin == .terminal ? Theme.accent : Theme.secondary }
    private var isDocker: Bool { card.container != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text(card.name).font(.ui(.large, .semibold)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer()
                Text(card.origin.rawValue).font(.ui(.body)).foregroundStyle(tint)
            }
            Text(card.command).font(.mono(.body)).foregroundStyle(Theme.terminalText).lineLimit(2)
            HStack(spacing: Space.s) {
                ForEach(card.ports, id: \.self) { p in
                    Button(":" + String(p)) { visit(URL(string: "http://localhost:\(p)")!) }
                        .buttonStyle(LinkStyle(tint: Theme.accent)).font(.mono(.body)).fixedSize()
                }
                Text(card.meta).font(.ui(.body)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: Space.m) {
                if isDocker {
                    if card.origin == .docker { button("Restart") { confirm = true } } else { button("Start") { docker("start") } }
                    button("Logs") { logs = true }
                } else {
                    button("Stop") { confirm = true }
                    if card.session != nil { button("Open") { open(card) } }
                    else if Far.at(root) == nil { button("Reveal") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: card.meta.expandingHome) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.l)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay(RoundedRectangle(cornerRadius: Radius.l).stroke(border, lineWidth: 1))
        .confirmationDialog(isDocker ? "Restart \(card.name)?" : "Stop \(card.name) (pid \(card.pid ?? 0))?", isPresented: $confirm) {
            if isDocker { Button("Restart") { docker("restart") } }
            else { Button("Stop", role: .destructive) { stop() } }
        }
        .sheet(isPresented: $logs) { LogsSheet(container: card.container ?? "", title: card.command, root: root) }
        .alert(isDocker ? "Docker failed" : "Could not stop \(card.name)", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
    }

    private func button(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).frame(maxWidth: .infinity) }
    }

    private func visit(_ url: URL) {
        if let far = Far.at(root)?.far { Remote.shared.computer(far)?.browse(url) } else { NSWorkspace.shared.open(url) }
    }

    private func stop() {
        guard let p = card.pid else { return }
        guard let (far, project) = Far.project(root) else { kill(p, SIGTERM); return done() }
        far.send("runtime_stop", ["id": project, "pid": Int(p), "name": card.name], then: told)
    }

    /// What a paired computer answered.
    private func told(_ answer: Far.Answer) {
        DispatchQueue.main.async {
            if case .failure(let e) = answer { error = e.localizedDescription }
            done()
        }
    }

    private func docker(_ verb: String) {
        if let id = card.container, let (far, project) = Far.project(root) {
            return far.send("runtime_container", ["id": project, "container": id, "verb": verb], then: told)
        }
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
