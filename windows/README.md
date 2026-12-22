# Architect for Windows

A separate app from the Mac one, made with [Tauri 2](https://tauri.app): Rust in `src-tauri`, TypeScript in `src`.
It shares the format of `projects.json` with the Mac app, not its code.

So far it keeps the list of projects. The task board, terminals and Claude Code come next.

## Build

Needs Node.js 22.12 or newer and Rust 1.93 or newer; on Windows also the Visual Studio C++ build tools.

```
npm ci
npm run tauri dev      # run it; also works on a Mac, for development
npm run tauri build    # on Windows: the installer, in src-tauri/target/release/bundle/nsis
```

Tests: `cargo test` in `src-tauri` (after `npm run build`, whose output the app embeds).

CI builds the installer on every pull request and push to `main`: open the run and download `architect-windows`.
The installer is not signed, so Windows SmartScreen warns before it runs.

## Data

`%APPDATA%\Architect\projects.json`. Set `ARCHITECT_HOME` to a scratch folder to test without touching it.
On a Mac it uses its own folder, never the Mac app's data.
