import Foundation

/// A setting's value as settings.json holds it.
enum SettingValue: Equatable {
    case bool(Bool), int(Int), double(Double), string(String), list([String]), map([String: String])

    /// For JSONSerialization.
    var json: Any {
        switch self {
        case .bool(let v): v
        case .int(let v): v
        case .double(let v): v
        case .string(let v): v
        case .list(let v): v
        case .map(let v): v
        }
    }
}

/// A value in a settings file that could not be used. That setting keeps its default; the rest of the file still applies.
struct SettingProblem: Error, Hashable {
    let key: String
    let reason: String
}

/// One thing the owner can set, declared once: below for the app's own, or by a plugin at run time through
/// `Preferences.declare`. The Settings window builds its rows and its search from these, a value read from a file is
/// checked against one, and a value equal to the default is not written. Made only by the factories (`bool`, `int`, …),
/// which return a `SettingKey` so Swift reads it with its own type.
class Setting: Identifiable, Hashable {
    enum Kind { case bool, int, double, string, choice, list, map }

    /// Dotted, section first: "terminal.fontSize". Also its key in settings.json.
    let key: String
    let kind: Kind
    let defaultValue: SettingValue
    let title: String
    /// One line, shown under the title.
    let detail: String
    /// The part of the key before the first dot, unless declared otherwise.
    let section: String
    /// Numbers only. Ints use it too; their bounds are whole.
    let range: ClosedRange<Double>?
    /// Choices only: the values as stored, and the names shown for them, in the same order.
    let options: [String]
    let optionTitles: [String]
    /// Asked in the welcome wizard when set, lowest first; a section's flagged settings share one step. Set with `askedOnFirstRun`.
    private(set) var firstRun: Int?
    var id: String { key }

    fileprivate init(_ key: String, _ kind: Kind, _ value: SettingValue, _ title: String, _ detail: String, section: String?,
                     range: ClosedRange<Double>? = nil, options: [String] = [], titles: [String]? = nil) {
        self.key = key; self.kind = kind; defaultValue = value; self.title = title; self.detail = detail
        self.section = section ?? String(key.prefix { $0 != "." })
        self.range = range; self.options = options
        optionTitles = titles ?? options.map(Setting.words)
    }

    /// Asks this setting in the welcome wizard, at `order` among the others: `static let x = bool(...).askedOnFirstRun(40)`.
    @discardableResult
    func askedOnFirstRun(_ order: Int) -> Self {
        firstRun = order
        return self
    }

    static func == (a: Setting, b: Setting) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }

    /// The value as this setting takes it, from parsed JSON or from `SettingValue.json`, or why it does not.
    func check(_ json: Any) -> Result<SettingValue, SettingProblem> {
        func no(_ why: String) -> Result<SettingValue, SettingProblem> { .failure(SettingProblem(key: key, reason: why)) }
        // JSON true and 1 are both an NSNumber; only the first is a CFBoolean.
        let n = json as? NSNumber, isBool = n.map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        let number = isBool ? nil : n?.doubleValue
        func inRange(_ d: Double) -> Bool { range?.contains(d) ?? true }
        let bounds = range.map { kind == .int ? "\(Int($0.lowerBound)) to \(Int($0.upperBound))" : "\($0.lowerBound.formatted()) to \($0.upperBound.formatted())" } ?? ""
        switch kind {
        case .bool:
            return isBool ? .success(.bool(n!.boolValue)) : no("must be true or false")
        case .int:
            guard let d = number, let i = Int(exactly: d) else { return no("must be a whole number") }
            return inRange(d) ? .success(.int(i)) : no("must be from \(bounds)")
        case .double:
            guard let d = number, d.isFinite else { return no("must be a number") }
            return inRange(d) ? .success(.double(d)) : no("must be from \(bounds)")
        case .string:
            return (json as? String).map { .success(.string($0)) } ?? no("must be text")
        case .choice:
            guard let s = json as? String, options.contains(s) else { return no("must be one of " + options.map { "\"\($0)\"" }.joined(separator: ", ")) }
            return .success(.string(s))
        case .list:
            return (json as? [String]).map { .success(.list($0)) } ?? no("must be a list of text")
        case .map:
            return (json as? [String: String]).map { .success(.map($0)) } ?? no("must be an object of text values")
        }
    }

    /// "afterDelay" as "After delay".
    static func words(_ id: String) -> String {
        let spaced = id.reduce(into: "") { s, c in s += c.isUppercase ? " " + c.lowercased() : String(c) }
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    // MARK: Factories, for the declarations below and for plugins

    static func bool(_ key: String, _ value: Bool, _ title: String, _ detail: String, section: String? = nil) -> SettingKey<Bool> {
        SettingKey(key, .bool, value, title, detail, section: section, wrap: SettingValue.bool) { if case .bool(let v) = $0 { v } else { nil } }
    }

    static func int(_ key: String, _ value: Int, _ title: String, _ detail: String, in range: ClosedRange<Int>, section: String? = nil) -> SettingKey<Int> {
        SettingKey(key, .int, value, title, detail, section: section, range: Double(range.lowerBound)...Double(range.upperBound),
                   wrap: SettingValue.int) { if case .int(let v) = $0 { v } else { nil } }
    }

    static func double(_ key: String, _ value: Double, _ title: String, _ detail: String, in range: ClosedRange<Double>, section: String? = nil) -> SettingKey<Double> {
        SettingKey(key, .double, value, title, detail, section: section, range: range, wrap: SettingValue.double) { if case .double(let v) = $0 { v } else { nil } }
    }

    static func string(_ key: String, _ value: String, _ title: String, _ detail: String, section: String? = nil) -> SettingKey<String> {
        SettingKey(key, .string, value, title, detail, section: section, wrap: SettingValue.string) { if case .string(let v) = $0 { v } else { nil } }
    }

    /// One of `options`. `titles`, in the same order, name them in the window; left out, "afterDelay" shows as "After delay".
    static func choice(_ key: String, _ value: String, _ title: String, _ detail: String, options: [String], titles: [String]? = nil, section: String? = nil) -> SettingKey<String> {
        SettingKey(key, .choice, value, title, detail, section: section, options: options, titles: titles,
                   wrap: SettingValue.string) { if case .string(let v) = $0 { v } else { nil } }
    }

    static func list(_ key: String, _ value: [String], _ title: String, _ detail: String, section: String? = nil) -> SettingKey<[String]> {
        SettingKey(key, .list, value, title, detail, section: section, wrap: SettingValue.list) { if case .list(let v) = $0 { v } else { nil } }
    }

    static func map(_ key: String, _ value: [String: String], _ title: String, _ detail: String, section: String? = nil) -> SettingKey<[String: String]> {
        SettingKey(key, .map, value, title, detail, section: section, wrap: SettingValue.map) { if case .map(let v) = $0 { v } else { nil } }
    }
}

/// A setting that Swift reads with its own type: `Preferences.shared[.terminalFontSize]` is a Double.
/// A subclass, so the declarations can be static members of `Setting` and still be written `.terminalFontSize`.
final class SettingKey<Value>: Setting {
    let fallback: Value
    let wrap: (Value) -> SettingValue
    let read: (SettingValue) -> Value?

    fileprivate init(_ key: String, _ kind: Kind, _ value: Value, _ title: String, _ detail: String, section: String?, range: ClosedRange<Double>? = nil,
                     options: [String] = [], titles: [String]? = nil, wrap: @escaping (Value) -> SettingValue, read: @escaping (SettingValue) -> Value?) {
        fallback = value; self.wrap = wrap; self.read = read
        super.init(key, kind, wrap(value), title, detail, section: section, range: range, options: options, titles: titles)
    }
}
