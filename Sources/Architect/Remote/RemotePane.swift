import SwiftUI

/// Settings › Remote access: the paired computers, and pairing another one.
struct RemotePane: View {
    @State private var pairing = false

    var body: some View {
        let remote = Remote.shared
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Work on the projects of your Windows PC from this Mac. They show in the sidebar, below the projects of this Mac. The connection is encrypted and needs no account.")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if !remote.computers.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(remote.computers.enumerated()), id: \.element.id) { i, computer in
                        if i > 0 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, Space.l) }
                        RemotePaneRow(computer: computer)
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.l))
                .overlay(RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
            }
            if let problem = remote.problem { Text(problem).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
            Button("Pair Another Computer…") { pairing = true }.buttonStyle(ArchButton(primary: remote.computers.isEmpty))
            Text("The PC needs Architect for Windows 0.3.0 or newer. Choose Settings › Remote access › Start pairing there, then Pair Another Computer… here, and type the number the PC shows.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.ui(.body))
        .sheet(isPresented: $pairing) { PairView() }  // its own: the main window may be closed
    }
}
