import SwiftUI

/// Briefs and results between the main session and its subagents, oldest first.
struct RunMessagesView: View {
    let run: Run
    let selected: String?
    @State private var expanded: Set<String> = []

    private struct Msg: Identifiable { var id: String; var route: String; var text: String; var at: Date?; var kind: String }

    private var messages: [Msg] {
        var m: [Msg] = []
        let main = run.main
        if selected == nil || selected == main.id {
            if !main.brief.isEmpty { m.append(Msg(id: "mb", route: "You → Main", text: main.brief, at: main.started, kind: "brief")) }
            if !main.result.isEmpty { m.append(Msg(id: "mr", route: "Main → You", text: main.result, at: main.ended, kind: main.finished ? "result" : "running")) }
        }
        for a in run.agents where selected == nil || selected == a.id {
            if !a.brief.isEmpty { m.append(Msg(id: a.id + "b", route: "Main → \(a.name)", text: a.brief, at: a.started, kind: "brief")) }
            if !a.result.isEmpty { m.append(Msg(id: a.id + "r", route: "\(a.name) → Main", text: a.result, at: a.ended, kind: a.finished ? "result" : "running")) }
        }
        return m.sorted { ($0.at ?? .distantFuture) < ($1.at ?? .distantFuture) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Messages").font(.ui(.large, .semibold)).foregroundStyle(Theme.primary)
            if let a = ([run.main] + run.agents).first(where: { $0.id == selected }) {
                Text("\(a.name): input \(RunsScan.tokens(a.input)) · output \(RunsScan.tokens(a.output)) · cache write \(RunsScan.tokens(a.cacheWrite)) · cache read \(RunsScan.tokens(a.cacheRead))")
                    .font(.ui(.caption)).foregroundStyle(Theme.secondary)
            }
            ScrollView {
                LazyVStack(spacing: Space.m) {
                    ForEach(messages) { item in
                        let open = expanded.contains(item.id)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(item.route).font(.ui(.body)).foregroundStyle(Theme.accent)
                            Text(item.text).font(.ui(.body)).foregroundStyle(Theme.terminalText)
                                .lineLimit(open ? nil : 6).textSelection(.enabled)
                            Text("\(item.at.map { $0.formatted(date: .omitted, time: .shortened) } ?? "") · \(item.kind)")
                                .font(.mono(.caption)).foregroundStyle(Theme.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: Radius.m))
                        .keyRow { if open { expanded.remove(item.id) } else { expanded.insert(item.id) } }
                        .accessibilityHint(open ? "Shows less" : "Shows all of it")
                    }
                }
            }
        }
        .padding(Space.l).frame(width: 320).background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
    }
}
