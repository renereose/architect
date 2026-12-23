import SwiftUI

/// A paired computer in Settings › Remote access.
struct RemotePaneRow: View {
    let computer: RemoteComputer
    @State private var removing = false

    var body: some View {
        HStack(spacing: Space.m) {
            RemoteStatus(computer: computer)
            Spacer(minLength: Space.m)
            if case .offline = computer.state { Button("Reconnect") { computer.connect() } }
            Button("Remove…") { removing = true }.accessibilityLabel("Remove \(computer.name)")
        }
        .buttonStyle(ArchButton())
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .confirmRemoval(of: computer, isPresented: $removing)
    }
}
