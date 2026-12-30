import Foundation

/// Settings that are only read in one place each: the tab a project opens on, and which notices are wanted, with what they say.
extension Check {
    static func wiredSettings() -> String? {
        guard ProjectTab.startup("last") == nil, ProjectTab.startup("code") == .code, ProjectTab.startup("nonsense") == nil else { return "startup tab" }
        // every choice the setting offers but "last" names a tab
        guard Setting.generalStartupTab.options.dropFirst().allSatisfy({ ProjectTab.startup($0) != nil }) else { return "startup tab options" }
        let stop: [String: Any] = ["hook_event_name": "Stop"], ask: [String: Any] = ["hook_event_name": "Notification"]
        guard Notices.wanted(stop, finished: true, needsInput: false), !Notices.wanted(stop, finished: false, needsInput: true),
              Notices.wanted(ask, finished: false, needsInput: true), !Notices.wanted(ask, finished: true, needsInput: false),
              !Notices.wanted(["hook_event_name": "PostToolUse"], finished: true, needsInput: true) else { return "wanted notices" }
        let said = Notices.text(stop.merging(["last_assistant_message": "## Done\n\n- **Fixed** the `Store`\n"]) { $1 })
        guard said == "Claude finished: Done Fixed the Store", Notices.text(stop.merging(["last_assistant_message": " \n"]) { $1 }) == "Claude finished.",
              Notices.excerpt(String(repeating: "a", count: 200))?.count == 161 else { return "notice text: \(said ?? "nil")" }
        // questions first, then the longest waiting; again goes on to the one after, and round
        func w(_ id: String, _ mark: WorkMark, _ at: Double) -> Notices.Waiting { .init(project: "p", terminal: id, mark: mark, since: Date(timeIntervalSince1970: at)) }
        let all = [w("new", .done, 9), w("old", .done, 1), w("ask", .needsInput, 5)]
        guard Notices.next(all, after: nil)?.terminal == "ask", Notices.next(all, after: "ask")?.terminal == "old",
              Notices.next(all, after: "old")?.terminal == "new", Notices.next(all, after: "new")?.terminal == "ask",
              Notices.next([all[0]], after: "new") == nil, Notices.next([], after: nil) == nil else { return "next waiting terminal" }
        return nil
    }
}
