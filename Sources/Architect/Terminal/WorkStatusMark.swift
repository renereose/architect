import SwiftUI

/// The mark for what Claude is doing in a terminal (see WorkMark). Each status has its own shape as well as its own
/// colour: a turning arc while it works, a filled "!" when it waits for an answer, a dot when it finished unseen,
/// a ring once seen, a cross when it exited; a small triangle for another program running.
struct WorkStatusMark: View {
    let mark: WorkMark
    /// The status in words next to it, for the pane header.
    var label = false
    /// For a folded project: how many of its terminals wait for an answer.
    var count = 0

    var body: some View {
        HStack(spacing: Space.xs) {
            glyph.frame(width: 12, height: 12)
            if label { Text(mark.label).font(.ui(.caption, .medium)).lineLimit(1).fixedSize() }
            if count > 0 { Text("\(count)").font(.ui(.caption, .semibold)).monospacedDigit() }
        }
        .foregroundStyle(Self.color(mark))
        .help(count > 1 ? "\(count) Claude sessions are waiting for your answer" : mark.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 1 ? "\(count) Claude sessions are waiting for your answer" : mark.help)
    }

    static func color(_ mark: WorkMark) -> Color {
        switch mark {
        case .working: Theme.blue
        case .needsInput: Theme.orange
        case .done, .idle: Theme.green
        case .exited, .running: Theme.secondary
        }
    }

    @ViewBuilder private var glyph: some View {
        switch mark {
        case .working:
            // ponytail: redraws 12 times a second while Claude works, also while the window is covered
            TimelineView(.animation(minimumInterval: 1.0 / 12)) { t in
                Circle().trim(from: 0, to: 0.7)
                    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
            }
            .frame(width: 9, height: 9)
        case .needsInput: Image(systemName: "exclamationmark.circle.fill").font(.ui(.body, .semibold))
        case .done: Circle().frame(width: 7, height: 7)
        case .idle: Circle().strokeBorder(lineWidth: 1.5).frame(width: 7, height: 7)
        case .exited: Image(systemName: "xmark").font(.ui(.glyph, .bold))
        case .running: Image(systemName: "play.fill").font(.ui(.glyph))
        }
    }
}
