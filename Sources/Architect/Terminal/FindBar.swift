import AppKit
import SwiftUI
import SwiftTerm

/// ⌘F in a terminal: SwiftTerm searches its scrollback and pins this bar to the top right corner of the terminal.
/// Return finds the next match, Shift-Return the one before, Escape closes. Shows "3 of 14" as SwiftTerm counts.
final class FindBar: NSView, TerminalFindBar, NSSearchFieldDelegate {
    weak var findBarDelegate: TerminalFindBarDelegate?
    private let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let matchCase = NSButton(title: "Aa", target: nil, action: nil)

    var searchText: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }
    var options: SearchOptions { SearchOptions(caseSensitive: matchCase.state == .on) }
    var showsMatchCount: Bool { true }

    init() {
        super.init(frame: .zero)
        let p = Theme.palette
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor(Color(hex: p[.card])).cgColor
        layer?.borderColor = NSColor(Color(hex: p[.line])).cgColor
        layer?.borderWidth = 1
        appearance = NSAppearance(named: p.dark ? .darkAqua : .aqua)

        field.placeholderString = "Find"
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.controlSize = .small
        field.widthAnchor.constraint(equalToConstant: 190).isActive = true
        count.font = .systemFont(ofSize: 11)
        count.textColor = NSColor(Color(hex: p[.secondary]))
        count.alignment = .right
        count.widthAnchor.constraint(greaterThanOrEqualToConstant: 54).isActive = true
        matchCase.setButtonType(.pushOnPushOff)
        matchCase.bezelStyle = .recessed
        matchCase.controlSize = .small
        matchCase.toolTip = "Match case"
        matchCase.target = self
        matchCase.action = #selector(optionChanged)
        let stack = NSStackView(views: [field, count, matchCase,
                                        button("chevron.up", "Previous match (⇧↩)", #selector(previous)),
                                        button("chevron.down", "Next match (↩)", #selector(next)),
                                        button("xmark", "Close (Esc)", #selector(closeBar))])
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
        b.bezelStyle = .recessed
        b.isBordered = false
        b.controlSize = .small
        b.toolTip = tip
        return b
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }  // not the terminal's I-beam

    func focusSearchField() { window?.makeFirstResponder(field) }

    func setFindStatus(_ status: TerminalFindStatus) {
        switch status {
        case .none, .found: count.stringValue = ""
        case .matches(let current, let total, let capped):
            count.stringValue = current > 0 ? "\(current) of \(total)\(capped ? "+" : "")" : "\(total)\(capped ? "+" : "") found"
        case .notFound: count.stringValue = "No results"
        case .message(let text): count.stringValue = text
        }
    }

    @objc private func optionChanged() { findBarDelegate?.findBarOptionsChanged(self) }
    @objc private func previous() { findBarDelegate?.findBar(self, findNext: false) }
    @objc private func next() { findBarDelegate?.findBar(self, findNext: true) }
    @objc private func closeBar() { findBarDelegate?.findBarClose(self) }

    func controlTextDidChange(_ obj: Notification) { findBarDelegate?.findBarSearchTextChanged(self) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): closeBar()
        case #selector(NSResponder.insertNewline(_:)):
            findBarDelegate?.findBar(self, findNext: NSApp.currentEvent?.modifierFlags.contains(.shift) != true)
        default: return false
        }
        return true
    }
}
