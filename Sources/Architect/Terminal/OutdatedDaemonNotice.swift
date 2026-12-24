import SwiftUI

/// A card at the top of the main window while the terminals still run in an older copy of the app (see
/// `DaemonClient.replaceOutdated`). Only the owner can decide to end what runs in them.
struct OutdatedDaemonNotice: View {
    @EnvironmentObject private var terminals: Terminals

    var body: some View {
        if let name = terminals.outdated {
            HStack(spacing: Space.m) {
                Text("Your terminals still run in an older copy of Architect, so macOS may ask for permissions as “\(name)”. To switch, stop them and open Architect again.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Quit and Stop…") { let all = CommandRegistry.shared; all.command("app.quitAll").map(all.run) }
                Button("Later") { terminals.outdated = nil }
            }
            .font(.ui(.body)).foregroundStyle(Theme.primary).buttonStyle(ArchButton())
            .padding(Space.m).background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).stroke(Theme.line))
            .padding(Space.m)
        }
    }
}
