# Roadmap and limitations

## Released

0.8.1 is the current release for Mac, 0.4.2 for Windows. [CHANGELOG.md](../CHANGELOG.md) lists what each version added, and what is built but not yet released.

New in 0.8.1, and in 0.4.1 and 0.4.2 for Windows: terminals move between a paired PC and the Mac without getting stuck, taken unasked or garbled.

New in 0.8.0: a paired PC's projects in the Mac's own tabs, and a choice per paired Mac of what it may use there ([REMOTE.md](REMOTE.md)). The Windows app 0.4.0 looks like the Mac app.

New in 0.7.1: a new app icon.

New in 0.7.0: working on a paired Windows PC from the Mac ([REMOTE.md](REMOTE.md)).

New in 0.6.0: Storage, which shows developer storage on the whole Mac and cleans it safely, and task descriptions with headings, lists and code blocks.

New in 0.5.0: terminals and panes come back after Quit and Stop All Terminals, a crash or a restart of the Mac.

New in 0.4.0: "What's new" after an update, and terminal panes arranged as in iTerm2.

New in 0.3.0: the command palette and rebindable shortcuts, [settings](SETTINGS.md) with per-project overrides and a rebuilt Settings window, [tasks](TASKS.md) with ids, triage, relations, cycles and milestones, board views, code search, git marks and a Changes panel with commit, terminal settings, find, links and status marks, a Chromium option for the Browser tab, update notices, Claude session resume and a Claude command per project, and [plugins](PLUGINS.md).

## Planned

- Git worktree per task
- Cross-project "needs you" inbox
- Cost per task
- Saved workflows
- Ports and env panel
- Session search
- CLAUDE.md editor
- Notarized builds, so macOS no longer blocks the first open, and installing an update in place
- An Intel build

Nothing here has a date.

## Limitations

- **Not notarized.** macOS blocks the first open; allow it under System Settings → Privacy & Security → Open Anyway. It can ask for folder permissions again after an update.
- **Apple silicon only** on the Mac. Builds are for the Mac's own architecture.
- **Windows:** x64 only, and the installer is not signed, so SmartScreen warns. What it lacks next to the Mac app is in its [README](../windows/README.md).
- **Remote access** goes from a Mac to a PC, not the other way or between two of the same. All paired Macs work as the PC owner's Windows account.
- **Updates are installed by hand.** Architect tells you when a release is out and downloads the zip, but replacing the running app needs a signed and notarized build. Choose "Quit and Stop All Terminals" first. The notice shows the release notes with bold, links and code only; headings and lists show as plain lines.
- **Claude Code only.** The board, hooks and MCP server are built for it.
- **Browser sign-in popups don't work in the built-in view.** It uses WebKit. The Chromium option runs your installed browser on a profile of Architect's own.
- **Much of the UI is tested headlessly, not by hand.** [PLAN.md](PLAN.md) lists per milestone what has not been clicked through.
- **Shortcuts:** the `+` key itself cannot be bound.
- **Tasks.** A due date is stored as a day in your time zone, so moving to another time zone can shift it by a day. A cycle's chart counts tasks, not points, and only those still in the cycle, so an ended cycle's chart leaves out what rolled over. Dropping a card into a label group adds the label and keeps the one it came from.
- **Agent capture.** A plan written by Claude becomes tasks only from top-level numbered lines (`1. step`, `1) step`); a plan in bullets or prose becomes one task titled with its first heading. The same step text in two plans of one session counts as one task. Agent runs read the 30 newest sessions, and the titles of sessions you have not opened are not shown.
- **Code.** A renamed or copied file is marked as modified, and the old name is not shown as deleted. Search stops at 2,000 hits.
- **Terminals.** Clear Terminal empties the screen, but the daemon's replay still has the old output, so reopening the app brings it back.
- **Architecture graph.** Edge labels keep clear of each other, but not of other edges' lines.
- **Disk.** A Compose project is matched to a folder by the folder's name; a `name:` key or `COMPOSE_PROJECT_NAME` is ignored.
- **Plugins.** Turning a plugin off removes its language colouring and snippets, but the editor keeps the language's name until Architect restarts. See [PLUGINS.md](PLUGINS.md#the-security-model) for the rest.
- **0.1.0 cannot read a `projects.json` that holds a rejected decision** and starts empty. Do not go back to it with the same data.
