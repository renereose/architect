import Foundation

/// What one generated row shows for a setting, in the owner's scope or a project's. Kept apart from the view so the
/// self-test can check it.
struct SettingRowModel {
    enum Control: Equatable { case toggle, stepper, field, menu, list, map }

    let setting: Setting
    /// Nil: the owner's own settings. Otherwise the project's folder.
    let project: String?
    /// What the setting is now in this scope: in a project, its override or else the owner's value.
    let value: SettingValue
    /// Set in this scope, so it can be reset: by the owner, or by the project as an override.
    let changed: Bool
    /// Why the value in the file is not used.
    let problem: String?

    init(_ setting: Setting, prefs: Preferences, project: String? = nil) {
        self.setting = setting
        self.project = project
        value = prefs.value(setting, project: project)
        changed = prefs.isSet(setting.key, project: project)
        let problems = project.map { prefs.problems(project: $0) } ?? prefs.problems
        problem = problems.first { $0.key == setting.key }?.reason
    }

    /// In a project, set there and so winning over the owner's value.
    var overrides: Bool { project != nil && changed }

    var control: Control { Self.control(for: setting.kind) }

    static func control(for kind: Setting.Kind) -> Control {
        switch kind {
        case .bool: .toggle
        case .int, .double: .stepper
        case .string: .field
        case .choice: .menu
        case .list: .list
        case .map: .map
        }
    }

    /// Back to the default, or in a project to the owner's value. Returns why not.
    @discardableResult
    func reset(_ prefs: Preferences) -> String? { prefs.set(setting.key, nil, project: project) }

    @discardableResult
    func set(_ new: SettingValue, _ prefs: Preferences) -> String? { prefs.set(setting.key, new, project: project) }
}
