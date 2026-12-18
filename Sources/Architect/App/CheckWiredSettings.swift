import Foundation

/// Settings that are only read in one place each: the tab a project opens on, and which notices are wanted.
extension Check {
    static func wiredSettings() -> String? {
        guard ProjectTab.startup("last") == nil, ProjectTab.startup("code") == .code, ProjectTab.startup("nonsense") == nil else { return "startup tab" }
        // every choice the setting offers but "last" names a tab
        guard Setting.generalStartupTab.options.dropFirst().allSatisfy({ ProjectTab.startup($0) != nil }) else { return "startup tab options" }
        let stop: [String: Any] = ["hook_event_name": "Stop"], ask: [String: Any] = ["hook_event_name": "Notification"]
        guard Notices.wanted(stop, finished: true, needsInput: false), !Notices.wanted(stop, finished: false, needsInput: true),
              Notices.wanted(ask, finished: false, needsInput: true), !Notices.wanted(ask, finished: true, needsInput: false),
              !Notices.wanted(["hook_event_name": "PostToolUse"], finished: true, needsInput: true) else { return "wanted notices" }
        return nil
    }
}
