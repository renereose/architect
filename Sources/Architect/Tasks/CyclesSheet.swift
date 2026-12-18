import SwiftUI

/// Add, rename, reorder, describe, date and delete cycles, and the project's cycle settings.
struct CyclesSheet: View {
    @Binding var project: Project
    /// Opens a cycle's page (the strip swaps the sheet).
    let onOpen: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: UUID?

    private var cycles: Binding<[Cycle]> {
        Binding(get: { project.cycleList }, set: { project.cycles = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack {
                Text("Cycles").font(.ui(.title, .semibold))
                Spacer()
                Button("Add cycle") { add() }.buttonStyle(ArchButton())
                Button("Done") { dismiss() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            Text("Without dates a cycle is a wave: it ends when all its tasks are closed. With dates it is a sprint and ends on its last day.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary)
            ScrollView {
                VStack(spacing: Space.m) {
                    ForEach(cycles) { $c in row($c) }
                    if project.cycleList.isEmpty { Text("No cycles yet.").font(.ui(.body)).foregroundStyle(Theme.secondary).padding(Space.m) }
                }
            }
            Divider()
            CycleSettingsView(project: $project)
        }
        .padding(Space.xl).frame(width: 560, height: 620)
        .confirmationDialog("Delete this cycle?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let d = deleting { project.deleteCycle(d) } }
        } message: { Text("Its tasks stay on the board and lose the cycle.") }
    }

    private func row(_ c: Binding<Cycle>) -> some View {
        let i = project.cycleList.firstIndex { $0.id == c.wrappedValue.id } ?? 0
        let last = project.cycleList.count - 1
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                TextField("Name", text: c.name).archField()
                IconButton("chevron.up", "Move up") { project.cycles?.swapAt(i, i - 1) }.disabled(i == 0)
                IconButton("chevron.down", "Move down") { project.cycles?.swapAt(i, i + 1) }.disabled(i == last)
                IconButton("doc.text.magnifyingglass", "Open the cycle page") { onOpen(c.wrappedValue.id) }
                IconButton("trash", "Delete the cycle") { deleting = c.wrappedValue.id }
            }
            TextField("Goal", text: Binding(get: { c.wrappedValue.goal ?? "" }, set: { c.wrappedValue.goal = $0.isEmpty ? nil : $0 })).archField()
            HStack(spacing: Space.m) {
                Toggle("Dates", isOn: Binding(get: { c.wrappedValue.isDated }, set: { on in
                    if on {
                        let start = Calendar.current.startOfDay(for: Date())
                        c.wrappedValue.start = start
                        c.wrappedValue.end = Calendar.current.date(byAdding: .day, value: (project.cycleSettings ?? CycleSettings()).length * 7 - 1, to: start)
                    } else { c.wrappedValue.start = nil; c.wrappedValue.end = nil }
                })).toggleStyle(.checkbox)
                if let s = c.wrappedValue.start, let e = c.wrappedValue.end {
                    DatePicker("Start", selection: Binding(get: { s }, set: { c.wrappedValue.start = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date).labelsHidden().fixedSize()
                    Text("to").foregroundStyle(Theme.secondary)
                    DatePicker("End", selection: Binding(get: { e }, set: { c.wrappedValue.end = Calendar.current.startOfDay(for: $0) }), in: s..., displayedComponents: .date).labelsHidden().fixedSize()
                }
                if c.wrappedValue.record != nil { Text("ended").font(.ui(.caption)).foregroundStyle(Theme.secondary) }
                Spacer()
                Text("\(project.tasks(inCycle: c.wrappedValue.id).count) tasks").font(.ui(.caption)).foregroundStyle(Theme.secondary)
            }
            .font(.ui(.body))
        }
        .padding(Space.m).background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func add() {
        var n = project.cycleList.count + 1
        while project.cycleList.contains(where: { $0.name == "Cycle \(n)" }) { n += 1 }
        project.cycles = project.cycleList + [Cycle(name: "Cycle \(n)")]
    }
}
