import SwiftUI

/// The project's cycle settings, as a form inside the cycles sheet.
struct CycleSettingsView: View {
    @Binding var project: Project

    private var settings: Binding<CycleSettings> {
        Binding(get: { project.cycleSettings ?? CycleSettings() }, set: { project.cycleSettings = $0 })
    }

    var body: some View {
        let s = settings
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings for dated cycles").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
            Stepper("Length: \(s.wrappedValue.length) week\(s.wrappedValue.length == 1 ? "" : "s")",
                    value: Binding(get: { s.wrappedValue.length }, set: { s.wrappedValue.weeks = $0 }), in: 1...8)
            Picker("Starts on", selection: Binding(get: { s.wrappedValue.weekday }, set: { s.wrappedValue.startWeekday = $0 })) {
                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }.fixedSize()
            Stepper("Cooldown: \(s.wrappedValue.cooldown) day\(s.wrappedValue.cooldown == 1 ? "" : "s") between cycles",
                    value: Binding(get: { s.wrappedValue.cooldown }, set: { s.wrappedValue.cooldownDays = $0 }), in: 0...28)
            Stepper(s.wrappedValue.upcoming == 0 ? "Create upcoming cycles: off" : "Keep \(s.wrappedValue.upcoming) upcoming cycle\(s.wrappedValue.upcoming == 1 ? "" : "s") created",
                    value: Binding(get: { s.wrappedValue.upcoming }, set: { s.wrappedValue.ahead = $0 }), in: 0...6)
            Toggle("Put newly accepted tasks into the active cycle", isOn: Binding(get: { s.wrappedValue.addsAccepted }, set: { s.wrappedValue.autoAdd = $0 }))
                .toggleStyle(.checkbox)
            Text("A dated cycle ends after its last day: its unfinished tasks move to the next cycle.").font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
        .font(.system(size: 12))
    }
}
