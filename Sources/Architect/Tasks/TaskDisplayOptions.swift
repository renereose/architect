import SwiftUI

/// How the board shows its tasks: grouping and its second level, order, which closed tasks, empty groups, and what
/// a card or row shows.
struct TaskDisplayOptions: View {
    @Binding var options: TaskViewOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Grouping") {
                Picker("Grouping", selection: $options.group) { ForEach(TaskField.groupings) { Text($0.title).tag($0) } }
            }
            row(options.layout == .board ? "Swimlanes" : "Sub-grouping") {
                Picker("Sub-grouping", selection: $options.subgroup) {
                    Text("None").tag(TaskField?.none)
                    ForEach(TaskField.groupings.filter { $0 != options.group }) { Text($0.title).tag(TaskField?.some($0)) }
                }
            }
            row("Ordering") {
                Picker("Ordering", selection: $options.order) { ForEach(TaskOrder.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            row("Completed tasks") {
                Picker("Completed tasks", selection: $options.completed) { ForEach(TaskCompleted.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            Toggle("Show empty groups", isOn: $options.showEmptyGroups).toggleStyle(.checkbox)
            Toggle("Show canceled tasks", isOn: $options.showCanceled).toggleStyle(.checkbox)
            Rectangle().fill(Theme.line).frame(height: 1)
            Text("Properties").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(TaskProperty.allCases, id: \.self) { p in
                    let on = options.shown.contains(p)
                    Button { options.toggle(p) } label: {
                        Text(p.title).font(.system(size: 11.5)).foregroundStyle(on ? Theme.primary : Theme.secondary)
                            .padding(.horizontal, 8).frame(height: 22).frame(maxWidth: .infinity)
                            .background(on ? Theme.selected : .clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: on ? 0 : 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .font(.system(size: 12))
        .padding(14).frame(width: 300)
    }

    private func row(_ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack {
            Text(name).foregroundStyle(Theme.secondary)
            Spacer()
            control().labelsHidden().fixedSize()
        }
    }
}
