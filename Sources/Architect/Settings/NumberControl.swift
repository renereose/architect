import SwiftUI

/// A number: a field to type it and a stepper beside it. Typed values are kept within the setting's range; text that
/// is not a number goes back to the value.
struct NumberControl: View {
    let setting: Setting
    let value: SettingValue
    let set: (SettingValue) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var isInt: Bool { setting.kind == .int }
    private var number: Double {
        switch value {
        case .int(let i): Double(i)
        case .double(let d): d
        default: 0
        }
    }
    /// Whole steps for whole numbers and wide ranges; tenths for a line height.
    private var step: Double {
        if isInt { return 1 }
        let span = setting.range.map { $0.upperBound - $0.lowerBound } ?? 100
        return span <= 5 ? 0.1 : 0.5
    }

    var body: some View {
        HStack(spacing: Space.xxs) {
            TextField(setting.title, text: $text)
                .textFieldStyle(.plain).font(.ui(.body).monospacedDigit()).multilineTextAlignment(.trailing)
                .padding(.horizontal, Space.s).frame(width: 68, height: Height.small)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(focused ? Theme.focus : Theme.line, lineWidth: 1).allowsHitTesting(false))
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { if !focused { commit() } }
                .accessibilityLabel(setting.title)
            Stepper(setting.title, onIncrement: { put(number + step) }, onDecrement: { put(number - step) })
                .labelsHidden().accessibilityLabel(setting.title)
        }
        .help(setting.range.map { "From \(format($0.lowerBound)) to \(format($0.upperBound))" } ?? "")
        .onAppear { text = format(number) }
        .onChange(of: number) { text = format(number) }
    }

    private func format(_ d: Double) -> String {
        isInt ? String(Int(d)) : d.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let d = Double(typed), d.isFinite else { text = format(number); return }
        put(d)
    }

    private func put(_ new: Double) {
        var d = (new * 100).rounded() / 100  // no 1.2000000000000002 from adding tenths
        if let r = setting.range { d = min(max(d, r.lowerBound), r.upperBound) }
        set(isInt ? .int(Int(d.rounded())) : .double(d))
        text = format(isInt ? d.rounded() : d)
    }
}
