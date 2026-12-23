import SwiftUI

/// The computer's name with how it is connected.
struct RemoteStatus: View {
    let computer: RemoteComputer

    private var words: String {
        switch computer.state {
        case .connecting: "Connecting…"
        case .offline: "Can't be reached"
        case .outdated: "Needs an update"
        case .online: (computer.limited ? "Some folders · " : "") + (computer.route.map { "\($0.direct ? "Direct" : "Through a relay"), \($0.milliseconds) ms" } ?? "Connected")
        }
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "desktopcomputer").font(.ui(.caption)).foregroundStyle(computer.state == .online ? Theme.green : Theme.secondary)
            Text(computer.name).font(.ui(.body, .semibold)).foregroundStyle(Theme.primary)
            Text(words).font(.ui(.caption)).foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .help("The connection is encrypted from this Mac to \(computer.name)" + (computer.route?.direct == false ? ", also where it passes through a relay" : ""))
        .accessibilityElement(children: .combine)
    }
}
