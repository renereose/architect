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

## What you get

- The PC's projects in the Mac's sidebar, with the marks of its Claude sessions. Everything in them happens on the PC.
- One terminal shows in one place. Opening a project on the Mac takes its terminals over; the PC then offers Show here.
- The Browser tab is the Mac's own, for the PC's web servers. They are not open to the internet or to your network: a
  port of the PC appears as the same port on this Mac, or one 10000 higher when the Mac uses that one itself, while one
  of the PC's projects is selected. Other programs on the Mac can use it for that time too.
- If the connection is lost, what you typed stays on the page, and it goes on when the PC is back.
- The computer's right-click menu adds a project folder of the PC, reconnects, or removes the pairing. The PC lists the
  Macs that may connect, and can remove them.

Plugin panels, and settings that belong to the PC's screen, work only on the PC.

## Continue a Mac project on the PC

Right-click a project in the Mac's sidebar › Continue on <PC>… The PC clones the current branch from the project's
remote `origin` with its own git login, or brings the copy it already has up to date, and gets the tasks, decisions,
cycles and milestones from the Mac. It is refused while files are not committed; a branch that was not pushed is
pushed first. The sheet lists what stays behind: other branches that were not pushed, and files git ignores, such as
`.env`, data and models. Then the project can be removed from the Mac's list; its folder stays. This is a move, not a
sync, and only goes from the Mac to the PC.

## Security

A paired Mac can do what your Windows account can, because it has terminals. Pair only your own.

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
`LinkClient`). The PC serves its own interface; the Mac shows it in a web view (`RemotePage`) that can load from nowhere
else, and `windows/src/remote.ts` there does the part of Tauri.

Check both ends on a Mac: build the Windows app with `npx tauri build --debug --no-bundle` in `windows` and the helper
with `cargo build` in `link`, then

```
ARCHITECT_LINK_LOCAL=1 ARCHITECT_CHECK_PC=$PWD/windows/src-tauri/target/debug/architect swift run Architect --check
```
