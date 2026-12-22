import SwiftUI

/// "Pair Another Computer": type the six digits the other one shows.
struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    private struct Found: Identifiable, Equatable { let id: String, name: String }
    @State private var found: [Found] = []
    @State private var picked: String?
    @State private var typed = ""
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    /// The number may be typed as it is shown, "123 456"; anything longer is the long code.
    private var code: String { typed.filter { !$0.isWhitespace } }
    private var isNumber: Bool { code.count <= 6 && code.allSatisfy { $0.isASCII && $0.isNumber } }
    private var target: String? { picked ?? (found.count == 1 ? found[0].id : nil) }
    private var ready: Bool { !busy && (isNumber ? code.count == 6 && target != nil : code.count > 20) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Pair Another Computer").font(.ui(.display, .semibold)).foregroundStyle(Theme.primary)
            Text("On the PC, open Architect, then Settings › Remote access › Start pairing. It shows a number for two minutes.")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if found.isEmpty {
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Looking for computers that are pairing on this network…").foregroundStyle(Theme.secondary)
                }
                .frame(minHeight: Height.control)
            } else {
                VStack(spacing: Space.xxs) {
                    ForEach(found) { c in
                        HStack(spacing: Space.m) {
                            Image(systemName: "desktopcomputer").foregroundStyle(Theme.secondary)
                            Text(c.name).foregroundStyle(Theme.primary)
                            Spacer()
                            if c.id == target { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                        .padding(.horizontal, Space.m).frame(height: Height.row)
                        .hoverRow(selected: c.id == target)
                        .keyRow { picked = c.id; focused = true }
                        .accessibilityAddTraits(c.id == target ? .isSelected : [])
                    }
                }
            }
            TextField("6-digit number", text: $typed).font(.mono(.large)).archField().focused($focused).onSubmit(pair)
                .accessibilityLabel("The number the PC shows")
            Text("Not in the list? Choose “Copy a long code instead” on the PC and paste it here. That also works from another network.")
                .font(.ui(.caption)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Text("This Mac can then do everything there that your Windows account can.").font(.ui(.caption)).foregroundStyle(Theme.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pair", action: pair).buttonStyle(ArchButton(primary: true)).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .font(.ui(.body)).padding(Space.xxl).frame(width: 520).background(Theme.window)
        .buttonStyle(ArchButton())
        .onAppear { focused = true }
        .onChange(of: typed) { if isNumber, ready { pair() } }  // the sixth digit is enough
        .task { await look() }
    }

    /// Follows who is pairing nearby until the sheet closes.
    private func look() async {
        do {
            try await Remote.shared.helper.start()
            let (first, stream) = try await LinkClient.open(["op": "look"])
            take(first)
            await withTaskCancellationHandler {
                while let next = await Task.detached(operation: { stream.line() }).value { take(next) }
            } onCancel: { stream.end() }
        } catch { problem = error.localizedDescription }
    }

    private func take(_ answer: [String: Any]) {
        found = (answer["found"] as? [[String: Any]] ?? []).compactMap { c in (c["id"] as? String).map { Found(id: $0, name: c["name"] as? String ?? "PC") } }
        if let picked, !found.contains(where: { $0.id == picked }) { self.picked = nil }
    }

    private func pair() {
        guard ready else { return }
        busy = true
        problem = nil
        var ask: [String: Any] = ["op": "pair", "typed": code]
        if isNumber { ask["id"] = target }
        Task {
            defer { busy = false }
            do {
                ask["name"] = await Task.detached { Host.current().localizedName ?? "Mac" }.value
                let new = try await LinkClient.ask(ask)
                await Remote.shared.refresh()
                Toast.shared.show("Paired with \(new["name"] as? String ?? "the PC")")
                dismiss()
            } catch {
                problem = error.localizedDescription
                if isNumber { typed = "" }  // each try makes a new number there
                focused = true
            }
        }
    }
}
