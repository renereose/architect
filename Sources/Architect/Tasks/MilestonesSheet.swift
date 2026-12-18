import SwiftUI

/// Add, rename, describe, set a target date for and delete milestones, with progress by count and by estimate.
struct MilestonesSheet: View {
    @Binding var project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: UUID?

    private var milestones: Binding<[Milestone]> {
        Binding(get: { project.milestones ?? [] }, set: { project.milestones = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Milestones").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Add milestone") { project.milestones = (project.milestones ?? []) + [Milestone(name: "Milestone \((project.milestones ?? []).count + 1)")] }
                    .buttonStyle(ArchButton())
                Button("Done") { dismiss() }.buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(milestones) { $m in row($m) }
                    if (project.milestones ?? []).isEmpty { Text("No milestones yet.").font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(8) }
                }
            }
        }
        .padding(18).frame(width: 520, height: 520)
        .confirmationDialog("Delete this milestone?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let d = deleting { project.deleteMilestone(d) } }
        } message: { Text("Its tasks stay on the board and lose the milestone.") }
    }

    private func row(_ m: Binding<Milestone>) -> some View {
        let progress = CycleProgress(of: project.tasks(inMilestone: m.wrappedValue.id))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Name", text: m.name).archField()
                IconButton("trash", "Delete the milestone") { deleting = m.wrappedValue.id }
            }
            TextField("Description", text: Binding(get: { m.wrappedValue.detail ?? "" }, set: { m.wrappedValue.detail = $0.isEmpty ? nil : $0 })).archField()
            HStack(spacing: 8) {
                if let t = m.wrappedValue.target {
                    DatePicker("Target", selection: Binding(get: { t }, set: { m.wrappedValue.target = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date)
                        .labelsHidden().fixedSize()
                    IconButton("xmark", "Remove the target date") { m.wrappedValue.target = nil }
                } else {
                    Button("Set target date") { m.wrappedValue.target = Calendar.current.date(byAdding: .day, value: 30, to: Calendar.current.startOfDay(for: Date())) }
                        .buttonStyle(.plain).foregroundStyle(Theme.secondary)
                }
            }
            .font(.system(size: 12))
            ProgressView(value: progress.fraction) { Text("\(progress.done) of \(progress.total) tasks").font(.system(size: 11)).foregroundStyle(Theme.secondary) }.tint(Theme.green)
            ProgressView(value: progress.pointsFraction) { Text("\(progress.donePoints) of \(progress.totalPoints) points").font(.system(size: 11)).foregroundStyle(Theme.secondary) }.tint(Theme.blue)
        }
        .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
    }
}
