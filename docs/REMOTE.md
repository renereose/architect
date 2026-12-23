# Working on another computer

Architect on a Mac can show and use the projects of Architect on a Windows PC: the PC does the work, the Mac is where
you sit.

## Pairing

1. On the PC: Settings › Remote access › Start pairing. It shows six digits for two minutes.
2. On the Mac: Settings › Remote access › Pair Another Computer…, or the + over the sidebar. Type the digits.

Both have to be on the same network for that. From elsewhere, copy the long code on the PC and paste it on the Mac.
Pairing is done once; from then on the Mac connects by itself, at home and away, as long as the PC is on and you are
signed in to Windows there. While a Mac is paired, Architect on the PC starts when you sign in, stays next to the clock
when you close its window, and keeps the PC from going to sleep. The last two can be turned off in the same place.

The first time, Windows may ask whether Architect may use the network, and macOS whether it may find devices on your
local network. Allow both, at least for private networks.

## Choose what a Mac may use

Start pairing says what the next Mac may use, with Change… beside it. Every paired Mac has Access… for the same choice
later; a change applies at once.

- **Everything**: all projects, terminals and Claude, web servers, and every file your Windows account can open. For
  your own Mac. Macs paired before Architect for Windows 0.4.0 have this.
- **Only some folders**: the projects in the folders you tick, also ones added to them later. That Mac works on their
  tasks, decisions, cycles and files, sees and commits changes, and switches branches. It gets no terminals, Claude, web
  servers, agent runs, disk view, push or pull, because those reach the whole PC or use your sign-ins.

So several people can each pair a Mac and see different projects. They all work as your Windows account: commits get the
PC's git name, and the board does not say who changed a task.

## See a website you build on the PC

1. Select the PC's project in the Mac's sidebar and start its server there, in a terminal or by asking Claude.
2. Open the Browser tab and type the address the server prints, such as `localhost:5173`, or pick the server from the
   list in the address bar. Clicking the address in the terminal, or Open in Runtime, does the same.

The page is served by the PC and comes over the encrypted connection, live reload included. While one of the PC's
projects is selected, the same address works in Safari and Chrome on the Mac too.

![A site served on the PC, in the Mac's Browser tab](images/pc-browser.png)

## What you get

- The PC's projects in the Mac's sidebar, in the same tabs as the Mac's own: tasks, terminals, code, changes, branches,
  runs, runtime and disk. Everything in them happens on the PC. Tasks changed on both computers at once keep both changes.
- One terminal shows in one place. Opening a project on the Mac takes its terminals over; the PC then offers Show here.
- The Browser tab is the Mac's own, for the PC's web servers. They are not open to the internet or to your network: a
  port of the PC appears as the same port on this Mac, or one 10000 higher when the Mac uses that one itself, while one
  of the PC's projects is selected. Other programs on the Mac can use it for that time too.
- If the connection is lost, what is open stays, changed tasks are sent when the PC is back, and its terminals go on.
- The computer's right-click menu adds a project folder of the PC, reconnects, or removes the pairing. The PC lists the
  Macs that may connect, and can remove them.

Not there for a PC's project: plugins, which work on the Mac's own projects; Project Settings; and dropping a file of the
Mac on a terminal of the PC. Windows does not tell which folder a server works in, so Runtime and Browser list all of the
PC's servers. Both computers need a version of Architect that knows this: the Mac says so when the PC's is too old.

## Continue a Mac project on the PC

Right-click a project in the Mac's sidebar › Continue on <PC>… The PC clones the current branch from the project's
remote `origin` with its own git login, or brings the copy it already has up to date, and gets the tasks, decisions,
cycles and milestones from the Mac. It is refused while files are not committed; a branch that was not pushed is
pushed first. The sheet lists what stays behind: other branches that were not pushed, and files git ignores, such as
`.env`, data and models. Then the project can be removed from the Mac's list; its folder stays. This is a move, not a
sync, and only goes from the Mac to the PC.

## Security

A paired Mac that may use everything can do what your Windows account can, because it has terminals. Give that only to
your own.

- A Mac with only some folders is held to them by the PC, which checks every request; the Mac's app only hides what it
  can't use. Links that lead out of a folder are refused, git's own files are closed, and git there runs no hooks.
  The PC refuses to share a folder that holds your home folder or Architect's data.
- What such a Mac changes in a file is a real change. A script, a build file or a Claude instruction it edits runs as you
  when you start it. Share folders only with people whose changes you would run.

- Each computer has a key of its own, in `link.json` in Architect's data folder. A connection is encrypted between the
  two (TLS 1.3) and is accepted only from a key that was paired. There is no password and no account.
- The six digits never cross the network. They go into a key exchange (SPAKE2) in which someone listening learns
  nothing, and someone guessing gets three tries, each against a new number.
- When the two can't reach each other directly, the encrypted data passes through a relay, which can't read it.
  **The relays used now are the public ones of [iroh](https://iroh.computer), meant for development.** They also see the
  addresses of both computers. The status next to the PC's name says "Direct" or "Through a relay".
- The Rust implementation of SPAKE2 used here has not been audited.

## How it fits together

`link/` is the connection and pairing (its header comments are the protocol). The Windows app has it built in and
answers in `windows/src-tauri/src/remote.rs`. The Mac app runs it as the helper `architect-link` (`LinkHelper`,
`LinkClient`). `RemoteComputer` has the connection to one PC, and a `Store` and `Terminals` of its own, so the same views show both
kinds of project. A path on the PC is written `/pc:<computer>/C:/code/app` (`FarPath`); what reads files, runs git or
scans asks `Far.at` or `Far.project` first, and calls the PC's commands for such a path. Projects go over as edits, only
what changed (`FarProjects`, and `far.rs` in the Windows app). Up to Architect 0.7 the Mac showed the PC's own interface in a
web view; `windows/src/remote.ts` and the `asset` stream are still there for a Mac that was not updated.

Check both ends on a Mac: build the Windows app with `npx tauri build --debug --no-bundle` in `windows` and the helper
with `cargo build` in `link`, then

```
ARCHITECT_LINK_LOCAL=1 ARCHITECT_CHECK_PC=$PWD/windows/src-tauri/target/debug/architect swift run Architect --check
```
