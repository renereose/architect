# Roadmap and limitations

## Released

0.2.0 is the current release. [CHANGELOG.md](../CHANGELOG.md) lists what each version added.

## Planned

- Git worktree per task
- Review and diff tab
- Cross-project "needs you" inbox
- Cost per task
- Saved workflows
- Ports and env panel
- Session search
- CLAUDE.md editor
- Notarized builds, so macOS no longer blocks the first open
- An Intel build
- Update checks
- Terminal search

Nothing here has a date.

## Limitations

- **Not notarized.** macOS blocks the first open; allow it under System Settings → Privacy & Security → Open Anyway. It can ask for folder permissions again after an update.
- **Apple silicon only.** Builds are for the Mac's own architecture.
- **No update check.** Download new releases by hand, and choose "Quit and Stop All Terminals" first.
- **Claude Code only.** The board, hooks and MCP server are built for it.
- **Terminals have no search.**
- **Browser sign-in popups don't work.** The Browser tab uses WebKit, not Chromium.
- **Much of the UI is tested headlessly, not by hand.** [PLAN.md](PLAN.md) lists per milestone what has not been clicked through.
- **Placeholder icon.**
- **0.1.0 cannot read a `projects.json` that holds a rejected decision** and starts empty. Do not go back to it with the same data.
