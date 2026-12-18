import Charts
import SwiftUI

/// Scope and completed over the days of a cycle: two lines.
struct CycleChart: View {
    let points: [CyclePoint]

    var body: some View {
        if points.count < 2 {
            Text("The chart appears once the cycle has run for a day.").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(points, id: \.day) { p in
                    LineMark(x: .value("Day", p.day), y: .value("Tasks", p.scope), series: .value("Line", "Scope")).foregroundStyle(by: .value("Line", "Scope"))
                    LineMark(x: .value("Day", p.day), y: .value("Tasks", p.completed), series: .value("Line", "Completed")).foregroundStyle(by: .value("Line", "Completed"))
                }
            }
            .chartForegroundStyleScale(["Scope": Theme.secondary, "Completed": Theme.green])
            .accessibilityLabel("Scope and completed tasks by day")
        }
    }
}
