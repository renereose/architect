import SwiftUI

/// What a terminal is doing, as far as the owner cares. Ordered by how much it wants them.
enum TerminalStatus: Int, Comparable {
    case idle, done, running, working, review, waiting

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .idle: "Idle"
        case .done: "Claude finished, reviewed"
        case .running: "Running"
        case .working: "Claude is working"
        case .review: "Claude finished, ready for review"
        case .waiting: "Claude is waiting for your answer"
        }
    }
}

/// The mark for a terminal's status in the sidebar. Each status has its own shape, not only its own color.
/// Only Claude working moves: a mark that animates for any running program would redraw the sidebar for as long
/// as a server runs.
struct StatusDot: View {
    let status: TerminalStatus

    var body: some View {
        Group {
            switch status {
            case .idle: Circle().strokeBorder(Theme.secondary.opacity(0.6), lineWidth: 1).frame(width: 7, height: 7)
            case .running: Circle().fill(Theme.blue).frame(width: 7, height: 7)
            case .working: Spinner()
            case .review:
                Circle().fill(Theme.green).frame(width: 6, height: 6)
                    .background(Circle().strokeBorder(Theme.green, lineWidth: 1.5).frame(width: 12, height: 12))
            case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.green)
            case .waiting:
                Image(systemName: "questionmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 12, height: 12).background(Circle().fill(Theme.orange))
            }
        }
        .frame(width: 14, height: 14)
        .help(status.label)
        .accessibilityLabel(status.label)
    }
}

/// A turning arc, for Claude at work.
private struct Spinner: View {
    @State private var turned = false

    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.blue.opacity(0.25), lineWidth: 1.5)
            Circle().trim(from: 0, to: 0.3).stroke(Theme.blue, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .padding(0.75)
                .rotationEffect(.degrees(turned ? 360 : 0))
                .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turned)
        }
        .frame(width: 11, height: 11)
        .onAppear { turned = true }
    }
}
