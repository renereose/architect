//! The Disk tab and the storage manager, as in Sources/Architect/Disk. Nothing is removed that the last scan did not
//! list, and everything goes to the Recycle Bin except what a tool's own command takes away.

use crate::system;
use serde_json::{Value, json};
use std::collections::HashSet;
use std::fs::{self, Metadata};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::UNIX_EPOCH;
use tauri::State;

const MIN: u64 = 1_000_000;
const DOWNLOADS: &str = "Downloads again";
const REBUILDS: &str = "Rebuilds";
const REINSTALL: &str = "Has to be installed again";

/// A line of a view. `how` says what removing it does: "none", "trash", "contents" (the folder stays), "worktree" or "go".
#[derive(Clone, Default)]
struct Row {
    section: &'static str,
    name: String,
    detail: String,
    bytes: u64,
    path: Option<PathBuf>,
    how: &'static str,
    cost: &'static str,
    changed: Option<u64>,
    /// The project folder a worktree belongs to.
    owner: Option<PathBuf>,
    merged: bool,
}

/// What the scans listed, by scope: the only things `storage_remove` will touch.
static LISTED: Mutex<Vec<(String, String, Row)>> = Mutex::new(Vec::new());
/// Ids are never used twice, so a row of an older scan is refused and can't name another one.
static NEXT: AtomicU64 = AtomicU64::new(0);

/// Remembers the rows of a scan in place of the scope's last ones, and gives them to the window.
fn list_rows(scope: &str, mut rows: Vec<Row>) -> Vec<Value> {
    rows.sort_by(|a, b| b.bytes.cmp(&a.bytes));
    let mut listed = LISTED.lock().unwrap();
    listed.retain(|(s, ..)| s != scope);
    rows.into_iter()
        .map(|r| {
            let id = NEXT.fetch_add(1, Ordering::Relaxed).to_string();
            let value = json!({
                "id": id, "section": r.section, "name": r.name, "detail": r.detail, "bytes": r.bytes,
                "path": r.path.as_ref().map(|p| p.display().to_string()), "removal": if r.how.is_empty() { "none" } else { r.how },
                "cost": r.cost, "changed": r.changed, "owner": r.owner.as_ref().map(|p| p.display().to_string()), "merged": r.merged,
            });
            listed.push((scope.into(), id, r));
            value
        })
        .collect()
}

// MARK: sizes

/// A symbolic link, or on Windows a junction or any other reparse point: never followed, never removed.
fn is_link(m: &Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if m.file_attributes() & 0x400 != 0 {
            return true;
        }
    }
    m.file_type().is_symlink()
}

fn real_dir(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| m.is_dir() && !is_link(&m))
}

/// Bytes under `path`, walked on several threads. Unreadable folders count nothing.
fn size(path: &Path) -> u64 {
    let Ok(first) = fs::symlink_metadata(path) else { return 0 };
    if is_link(&first) {
        return 0;
    }
    let total = AtomicU64::new(0);
    let seen = Mutex::new(HashSet::<(u64, u64)>::new());
    let count = |m: &Metadata| {
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;
            if m.nlink() > 1 && !m.is_dir() && !seen.lock().unwrap().insert((m.dev(), m.ino())) {
                return;
            }
            total.fetch_add(m.blocks() * 512, Ordering::Relaxed);
        }
        #[cfg(not(unix))]
        {
            let _ = &seen;
            if !m.is_dir() {
                total.fetch_add(m.len(), Ordering::Relaxed);
            }
        }
    };
    if !first.is_dir() {
        count(&first);
        return total.into_inner();
    }
    ignore::WalkBuilder::new(path)
        .standard_filters(false)
        .threads(std::thread::available_parallelism().map_or(4, |n| n.get().min(8)))
        .filter_entry(|e| e.metadata().is_ok_and(|m| !is_link(&m)))
        .build_parallel()
        .run(|| {
            Box::new(|entry| {
                if let Ok(m) = entry.map_err(drop).and_then(|e| e.metadata().map_err(drop)) {
                    count(&m);
                }
                ignore::WalkState::Continue
            })
        });
    total.into_inner()
}

/// The folders (not links) directly in `path`, by name.
fn folders_in(path: &Path) -> Vec<(String, PathBuf)> {
    let mut all: Vec<_> = fs::read_dir(path)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| (e.file_name().to_string_lossy().into_owned(), e.path()))
        .filter(|(_, p)| real_dir(p))
        .collect();
    all.sort();
    all
}

fn modified(path: &Path) -> Option<u64> {
    fs::metadata(path).ok()?.modified().ok()?.duration_since(UNIX_EPOCH).ok().map(|d| d.as_secs())
}

/// Both as they are on disk, so links, `..` and the case of a Windows path don't matter.
fn real(path: &Path) -> PathBuf {
    path.canonicalize().unwrap_or_else(|_| path.into())
}

fn within(path: &Path, folders: &[PathBuf]) -> bool {
    let path = real(path);
    folders.iter().any(|f| path.starts_with(real(f)))
}

fn home_dir() -> PathBuf {
    std::env::home_dir().unwrap_or_default()
}

fn var(name: &str) -> Option<PathBuf> {
    std::env::var_os(name).map(PathBuf::from).filter(|p| p.is_absolute())
}

/// "~/x" for a path in the home folder.
fn short(path: &Path, home: &Path) -> String {
    path.strip_prefix(home).map_or_else(|_| path.display().to_string(), |r| format!("~{}{}", std::path::MAIN_SEPARATOR, r.display()))
}

// MARK: caches

/// Known developer caches as (name, ecosystem, folder, cost), where this system and the tools' variables put them.
fn catalog(home: &Path) -> Vec<(&'static str, &'static str, PathBuf, &'static str)> {
    let win = cfg!(windows);
    let local = var("LOCALAPPDATA").unwrap_or(home.join("AppData/Local"));
    let roaming = var("APPDATA").unwrap_or(home.join("AppData/Roaming"));
    let caches = home.join("Library/Caches");
    let support = home.join("Library/Application Support");
    // The variable's folder, else the one under %LocalAppData% or ~/Library/Caches.
    let cache = |env: &str, on_windows: &str, on_mac: &str| var(env).unwrap_or_else(|| if win { local.join(on_windows) } else { caches.join(on_mac) });
    let at = |env: &str, rel: &str| var(env).unwrap_or_else(|| home.join(rel));
    let cargo = at("CARGO_HOME", ".cargo");
    let rustup = at("RUSTUP_HOME", ".rustup");
    let mut all = vec![
        ("npm cache", "Node.js", var("npm_config_cache").unwrap_or_else(|| if win { local.join("npm-cache") } else { home.join(".npm") }).join("_cacache"), DOWNLOADS),
        ("pnpm store", "Node.js", var("npm_config_store_dir").unwrap_or_else(|| if win { local.join("pnpm/store") } else { home.join("Library/pnpm/store") }), DOWNLOADS),
        ("pnpm metadata cache", "Node.js", if win { local.join("pnpm-cache") } else { caches.join("pnpm") }, DOWNLOADS),
        ("Yarn cache", "Node.js", cache("YARN_CACHE_FOLDER", "Yarn/Cache", "Yarn"), DOWNLOADS),
        ("Yarn Berry cache", "Node.js", if win { local.join("Yarn/Berry/cache") } else { home.join(".yarn/berry/cache") }, DOWNLOADS),
        ("Bun cache", "Node.js", at("BUN_INSTALL_CACHE_DIR", ".bun/install/cache"), DOWNLOADS),
        ("Deno cache", "Node.js", cache("DENO_DIR", "deno", "deno"), DOWNLOADS),
        ("Playwright browsers", "Node.js", cache("PLAYWRIGHT_BROWSERS_PATH", "ms-playwright", "ms-playwright"), DOWNLOADS),
        ("Puppeteer browsers", "Node.js", at("PUPPETEER_CACHE_DIR", ".cache/puppeteer"), DOWNLOADS),
        ("Cypress binaries", "Node.js", cache("CYPRESS_CACHE_FOLDER", "Cypress/Cache", "Cypress"), DOWNLOADS),
        ("Electron downloads", "Node.js", cache("ELECTRON_CACHE", "electron/Cache", "electron"), DOWNLOADS),
        ("Corepack", "Node.js", var("COREPACK_HOME").unwrap_or_else(|| if win { local.join("node/corepack") } else { home.join(".cache/node") }), DOWNLOADS),
        ("Prisma engines", "Node.js", home.join(".cache/prisma"), DOWNLOADS),
        ("Cargo registry", "Rust", cargo.join("registry"), DOWNLOADS),
        ("Cargo git checkouts", "Rust", cargo.join("git"), DOWNLOADS),
        ("rustup downloads", "Rust", rustup.join("downloads"), DOWNLOADS),
        ("rustup temp files", "Rust", rustup.join("tmp"), DOWNLOADS),
        ("sccache", "Rust", cache("SCCACHE_DIR", "Mozilla/sccache", "Mozilla.sccache"), REBUILDS),
        ("pip cache", "Python", cache("PIP_CACHE_DIR", "pip/Cache", "pip"), DOWNLOADS),
        ("uv cache", "Python", var("UV_CACHE_DIR").unwrap_or_else(|| if win { local.join("uv/cache") } else { home.join(".cache/uv") }), DOWNLOADS),
        ("Poetry cache", "Python", cache("POETRY_CACHE_DIR", "pypoetry/Cache", "pypoetry"), DOWNLOADS),
        ("Hugging Face cache", "Python", at("HF_HOME", ".cache/huggingface").join("hub"), DOWNLOADS),
        ("Go build cache", "Go", cache("GOCACHE", "go-build", "go-build"), REBUILDS),
        ("Gradle caches", "JVM", at("GRADLE_USER_HOME", ".gradle").join("caches"), DOWNLOADS),
        ("Maven repository", "JVM", home.join(".m2/repository"), DOWNLOADS),
        ("NuGet packages", ".NET", at("NUGET_PACKAGES", ".nuget/packages"), DOWNLOADS),
        ("NuGet HTTP cache", ".NET", var("NUGET_HTTP_CACHE_PATH").unwrap_or_else(|| if win { local.join("NuGet/v3-cache") } else { home.join(".local/share/NuGet/v3-cache") }), DOWNLOADS),
        ("Godot cache", "Godot", cache("", "Godot", "Godot"), DOWNLOADS),
        ("Godot shader cache", "Godot", if win { roaming.join("Godot/shader_cache") } else { support.join("Godot/shader_cache") }, DOWNLOADS),
    ];
    let code = if win { roaming.join("Code") } else { support.join("Code") };
    for (name, sub, cost) in [
        ("VS Code cache", "Cache", REBUILDS), ("VS Code compiled cache", "CachedData", REBUILDS),
        ("VS Code extension downloads", "CachedExtensionVSIXs", DOWNLOADS), ("VS Code logs", "logs", ""),
    ] {
        all.push((name, "VS Code", code.join(sub), cost));
    }
    let jetbrains = if win { local.join("JetBrains") } else { caches.join("JetBrains") };
    for (product, path) in folders_in(&jetbrains) {
        // On Windows the product's folder also holds settings: only its caches go. The names live as long as the app.
        let path = if win { path.join("caches") } else { path };
        all.push((String::leak(format!("{product} caches")), "JetBrains", path, REBUILDS));
    }
    if win {
        all.push(("Crash dumps", "Windows", local.join("CrashDumps"), ""));
        all.push(("Temporary files", "Windows", std::env::temp_dir(), ""));
    } else {
        for (name, eco, rel, cost) in [
            ("Xcode DerivedData", "Xcode", "Library/Developer/Xcode/DerivedData", REBUILDS),
            ("Xcode Archives", "Xcode", "Library/Developer/Xcode/Archives", REINSTALL),
            ("iOS DeviceSupport", "Xcode", "Library/Developer/Xcode/iOS DeviceSupport", REINSTALL),
            ("Simulator caches", "Xcode", "Library/Developer/CoreSimulator/Caches", DOWNLOADS),
            ("CocoaPods cache", "Xcode", "Library/Caches/CocoaPods", DOWNLOADS),
            ("Homebrew cache", "Homebrew", "Library/Caches/Homebrew", DOWNLOADS),
        ] {
            all.push((name, eco, home.join(rel), cost));
        }
    }
    all
}

/// The known caches that are there and big enough, Go's module cache, then big cache folders nobody listed.
fn cache_rows(home: &Path) -> Vec<Row> {
    let mut rows = vec![];
    let mut known = vec![];
    for (name, eco, path, cost) in catalog(home) {
        known.push(path.clone());
        let bytes = if real_dir(&path) { size(&path) } else { 0 };
        if bytes < MIN {
            continue;
        }
        let temp = name == "Temporary files";
        let detail = if temp { "Windows · files in use stay".into() } else { eco.into() };
        rows.push(Row { section: "caches", name: name.into(), detail, bytes, path: Some(path), how: if temp { "contents" } else { "trash" }, cost, ..Row::default() });
    }
    // Go makes its module cache read-only, so only Go empties it.
    let go = system::output("go", &["env", "GOMODCACHE"], home).ok().map(|s| PathBuf::from(s.trim())).filter(|p| p.is_absolute());
    let installed = go.is_some();
    let modules = go.or_else(|| var("GOMODCACHE")).unwrap_or_else(|| var("GOPATH").unwrap_or(home.join("go")).join("pkg/mod"));
    known.push(modules.clone());
    let bytes = if real_dir(&modules) { size(&modules) } else { 0 };
    if bytes >= MIN {
        let detail = if installed { "Go · emptied with go clean -modcache" } else { "Go · to empty it, run: go clean -modcache" };
        rows.push(Row { section: "caches", name: "Go module cache".into(), detail: detail.into(), bytes, path: Some(modules), how: if installed { "go" } else { "none" }, cost: DOWNLOADS, ..Row::default() });
    }
    let mut unknown = vec![("other", home.join(".cache"))];
    if !cfg!(windows) {
        unknown.push(("apps", home.join("Library/Caches")));
    }
    for (section, parent) in unknown {
        for (_, path) in folders_in(&parent) {
            if known.iter().any(|k| k.starts_with(&path) || path.starts_with(k)) {
                continue;
            }
            let bytes = size(&path);
            if bytes >= 100 * MIN {
                rows.push(Row { section, name: short(&path, home), detail: "Unknown cache folder".into(), bytes, path: Some(path), how: "trash", ..Row::default() });
            }
        }
    }
    rows
}

// MARK: build folders

/// A marker file next to a folder says what the folder is for. "*.ext" means any file of that kind.
const MARKERS: [(&[&str], &[&str], &str); 8] = [
    (&["package.json"], &["node_modules", ".next", ".nuxt", ".turbo", "dist"], "Node.js"),
    (&["Cargo.toml"], &["target"], "Rust"),
    (&["*.csproj", "*.fsproj", "*.vbproj"], &["bin", "obj"], ".NET"),
    (&["pyproject.toml", "requirements.txt"], &[".venv", "venv"], "Python"),
    (&["build.gradle", "build.gradle.kts"], &["build", ".gradle"], "JVM"),
    (&["project.godot"], &[".godot", ".import"], "Godot"),
    (&["Package.swift"], &[".build"], "Swift"),
    (&["Podfile"], &["Pods"], "CocoaPods"),
];

fn marker_file(folder: &Path, pattern: &str) -> Option<PathBuf> {
    match pattern.strip_prefix('*') {
        None => Some(folder.join(pattern)).filter(|p| p.is_file()),
        Some(end) => fs::read_dir(folder).ok()?.flatten().find(|e| e.file_name().to_string_lossy().ends_with(end)).map(|e| e.path()),
    }
}

/// The marker that makes `path` a build folder, if it is next to it right now.
fn marker(path: &Path) -> Option<(PathBuf, &'static str)> {
    let (name, parent) = (path.file_name()?.to_str()?, path.parent()?);
    MARKERS.iter().filter(|m| m.1.contains(&name)).find_map(|m| m.0.iter().find_map(|f| marker_file(parent, f)).map(|f| (f, m.2)))
}

/// "Rust build output", "Node.js packages" ...
fn label(path: &Path) -> Option<String> {
    let ecosystem = marker(path)?.1;
    let kind = match path.file_name()?.to_str()? {
        "node_modules" => "Node.js packages",
        ".godot" | ".import" => "Godot import cache",
        ".venv" | "venv" => "Python environment",
        "Pods" => "CocoaPods packages",
        _ => return Some(format!("{ecosystem} · build output")),
    };
    Some(format!("{ecosystem} · {kind}"))
}

/// The row of a build folder. In a repository that does not ignore it, it may be source and is left alone.
fn build_row(path: PathBuf, home: &Path) -> Option<Row> {
    let (file, _) = marker(&path)?;
    let bytes = size(&path);
    if bytes < MIN {
        return None;
    }
    let (parent, name) = (path.parent()?, path.file_name()?.to_str()?);
    let kept = system::output("git", &["rev-parse", "--git-dir"], parent).is_ok() && system::output("git", &["check-ignore", "-q", name], parent).is_err();
    let changed = [file, parent.join(".git/HEAD"), parent.join(".git/index")].iter().filter_map(|p| modified(p)).max();
    let again = ["node_modules", "Pods", ".venv", "venv"].contains(&name);
    let detail = label(&path)? + if kept { " · not ignored by git" } else { "" };
    Some(Row { section: "build", name: short(&path, home), detail, bytes, how: if kept { "none" } else { "trash" }, cost: if again { DOWNLOADS } else { REBUILDS }, changed, path: Some(path), ..Row::default() })
}

/// Build folders under `dir`, to depth 6, without the folders in `skip`.
fn find_builds(dir: &Path, depth: u8, skip: &[PathBuf], found: &mut Vec<PathBuf>) {
    for (name, path) in folders_in(dir) {
        if skip.contains(&real(&path)) {
            continue;
        }
        if MARKERS.iter().any(|m| m.1.contains(&name.as_str())) && marker(&path).is_some() {
            found.push(path);
        } else if !name.starts_with('.') && !["Library", "AppData", "node_modules"].contains(&name.as_str()) && depth < 6 {
            find_builds(&path, depth + 1, skip, found);
        }
    }
}

/// The chosen folders, the projects and the folders they sit in (other repositories usually live next to them). Never
/// the home folder or a drive; a folder inside another one is searched with it.
fn search_folders(chosen: &[PathBuf], projects: &[PathBuf], home: &Path) -> Vec<PathBuf> {
    let home = real(home);
    let mut all: Vec<PathBuf> = chosen
        .iter()
        .map(PathBuf::as_path)
        .chain(projects.iter().flat_map(|p| [Some(p.as_path()), p.parent()].into_iter().flatten()))
        .map(real)
        .filter(|f| f.parent().is_some() && !home.starts_with(f) && f.is_dir())
        .collect();
    all.sort();
    all.dedup_by(|inner, outer| inner.starts_with(outer));
    all
}

fn chosen_folders() -> Vec<PathBuf> {
    let settings = crate::settings::settings().unwrap_or_default();
    settings.get("storage.scanFolders").and_then(Value::as_array).into_iter().flatten().filter_map(|v| v.as_str().map(PathBuf::from)).collect()
}

/// A path without the `\\?\` that canonicalizing adds on Windows, which the Recycle Bin and people don't take.
fn plain(path: PathBuf) -> PathBuf {
    match path.to_str().and_then(|s| s.strip_prefix(r"\\?\")) {
        Some(s) if !s.starts_with("UNC") => s.into(),
        _ => path,
    }
}

fn build_rows(projects: &[PathBuf], home: &Path) -> Vec<Row> {
    // Other worktrees are in the Worktrees view with their full size.
    let skip: Vec<PathBuf> = projects.iter().flat_map(|p| worktrees(p)).map(|t| real(&t)).collect();
    let mut found = vec![];
    for folder in search_folders(&chosen_folders(), projects, home) {
        find_builds(&plain(folder), 1, &skip, &mut found);
    }
    found.sort();
    found.dedup();
    found.into_iter().filter_map(|p| build_row(p, home)).collect()
}

// MARK: versions

fn read(path: PathBuf) -> String {
    fs::read_to_string(path).unwrap_or_default().trim().to_string()
}

/// The name of what a "current version" link points at.
fn link_name(link: PathBuf) -> Option<String> {
    let mut target = fs::read_link(link).ok()?;
    if target.ends_with("installation") {
        target.pop();
    }
    target.file_name().map(|n| n.to_string_lossy().into_owned())
}

/// Installed language versions. The one a tool uses by default is not offered for removal.
fn version_rows(home: &Path) -> Vec<Row> {
    let win = cfg!(windows);
    let local = var("LOCALAPPDATA").unwrap_or(home.join("AppData/Local"));
    let roaming = var("APPDATA").unwrap_or(home.join("AppData/Roaming"));
    let support = home.join("Library/Application Support");
    let nvm = if win { var("NVM_HOME").unwrap_or(roaming.join("nvm")) } else { var("NVM_DIR").unwrap_or(home.join(".nvm")).join("versions/node") };
    let fnm = var("FNM_DIR").unwrap_or(if win { roaming.join("fnm") } else { support.join("fnm") });
    let volta = var("VOLTA_HOME").unwrap_or(if win { local.join("Volta") } else { home.join(".volta") });
    let rustup = var("RUSTUP_HOME").unwrap_or(home.join(".rustup"));
    let pyenv = if win { var("PYENV").unwrap_or(home.join(".pyenv/pyenv-win")) } else { var("PYENV_ROOT").unwrap_or(home.join(".pyenv")) };
    let uv = var("UV_PYTHON_INSTALL_DIR").unwrap_or(if win { roaming.join("uv/python") } else { home.join(".local/share/uv/python") });

    let mut active: Vec<(&str, String)> = vec![];
    let toolchain = read(rustup.join("settings.toml")).lines().find(|l| l.starts_with("default_toolchain")).and_then(|l| l.split('"').nth(1)).map(String::from);
    active.extend(toolchain.map(|v| ("Rust toolchain", v)));
    active.extend(read(pyenv.join("version")).lines().map(|v| ("Python · pyenv", v.trim().to_string())));
    if win {
        active.extend(var("NVM_SYMLINK").and_then(link_name).map(|v| ("Node.js · nvm", v)));
    } else {
        let aliases = var("NVM_DIR").unwrap_or(home.join(".nvm")).join("alias");
        let mut default = read(aliases.join("default"));
        if !default.is_empty() {
            let next = read(aliases.join(&default));
            if !next.is_empty() { default = next }
            active.push(("Node.js · nvm", format!("v{}", default.trim_start_matches('v'))));
        }
    }
    active.extend(link_name(fnm.join("aliases/default")).map(|v| ("Node.js · fnm", v)));
    if let Ok(platform) = serde_json::from_str::<Value>(&read(volta.join("tools/user/platform.json"))) {
        active.extend(platform["node"]["runtime"].as_str().map(|v| ("Node.js · Volta", v.to_string())));
    }

    let dotnet = if win { var("ProgramFiles").unwrap_or("C:\\Program Files".into()).join("dotnet/sdk") } else { "/usr/local/share/dotnet/sdk".into() };
    let mut rows = vec![];
    for (label, dir) in [
        ("Node.js · nvm", nvm), ("Node.js · fnm", fnm.join("node-versions")), ("Node.js · Volta", volta.join("tools/image/node")),
        ("Rust toolchain", rustup.join("toolchains")), ("Python · pyenv", pyenv.join("versions")), ("Python · uv", uv), (".NET SDK", dotnet),
    ] {
        for (name, path) in folders_in(&dir) {
            // nvm-windows keeps other things beside its versions.
            if label == "Node.js · nvm" && !name.starts_with('v') {
                continue;
            }
            // "stable" is in use when "stable-x86_64-pc-windows-msvc" is the default.
            let used = active.iter().any(|(l, v)| *l == label && !v.is_empty() && (name == *v || name.starts_with(&format!("{v}-")) || name.starts_with(&format!("{v}."))));
            let listed_only = label == ".NET SDK";
            let detail = format!("{label}{}", if used { " · in use" } else if listed_only { " · uninstall in Windows Settings, Apps" } else { "" });
            let bytes = size(&path);
            rows.push(Row { section: "versions", name, detail, bytes, path: Some(path), how: if used || listed_only { "none" } else { "trash" }, cost: REINSTALL, ..Row::default() });
        }
    }
    rows
}

// MARK: Claude

fn claude_dir(home: &Path) -> PathBuf {
    var("CLAUDE_CONFIG_DIR").unwrap_or(home.join(".claude"))
}

/// Claude Code's scratch folder, one folder per project in it.
fn claude_tmp(home: &Path) -> PathBuf {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        format!("/private/tmp/claude-{}", fs::metadata(home).map_or(0, |m| m.uid())).into()
    }
    #[cfg(not(unix))]
    {
        let _ = home;
        std::env::temp_dir().join("claude")
    }
}

/// Claude Code's folder name for a project path.
fn encode(path: &Path) -> String {
    path.to_string_lossy().encode_utf16().map(|c| char::from_u32(c.into()).filter(char::is_ascii_alphanumeric).unwrap_or('-')).collect()
}

/// The folder a transcript folder stands for: the first "cwd" in its newest transcript.
fn cwd_of(dir: &Path) -> Option<PathBuf> {
    use std::io::{BufRead, BufReader, Read};
    let newest = fs::read_dir(dir).ok()?.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "jsonl")).max_by_key(|p| modified(p))?;
    BufReader::new(fs::File::open(newest).ok()?.take(1_000_000))
        .lines()
        .take(50)
        .map_while(Result::ok)
        .find_map(|l| serde_json::from_str::<Value>(&l).ok()?["cwd"].as_str().map(PathBuf::from))
}

/// Transcripts of folders that are not projects.
fn claude_rows(claude: &Path, projects: &[PathBuf], home: &Path) -> Vec<Row> {
    let mut rows = vec![];
    for (name, path) in folders_in(&claude.join("projects")) {
        let folder = cwd_of(&path);
        if folder.as_ref().is_some_and(|f| within(f, projects)) {
            continue;
        }
        let bytes = size(&path);
        if bytes < MIN {
            continue;
        }
        let gone = folder.as_ref().is_some_and(|f| !f.exists());
        let detail = if gone { "Transcripts · folder no longer exists" } else { "Transcripts" };
        rows.push(Row { section: "claude", name: folder.map_or(name, |f| short(&f, home)), detail: detail.into(), bytes, path: Some(path), how: "trash", ..Row::default() });
    }
    rows
}

// MARK: git worktrees

fn git(folder: &Path, args: &[&str]) -> Option<String> {
    system::output("git", args, folder).ok().map(|s| s.trim().to_string())
}

/// The repository's other worktrees.
fn worktrees(root: &Path) -> Vec<PathBuf> {
    let list = git(root, &["worktree", "list", "--porcelain"]).unwrap_or_default();
    // Git writes forward slashes on Windows too; collecting the parts puts the system's own back.
    let all = list.lines().filter_map(|l| l.strip_prefix("worktree ")).map(|p| Path::new(p).components().collect::<PathBuf>());
    all.filter(|p| real(p) != real(root)).collect()
}

/// One row per worktree, with whether main already has all of its commits and nothing in it is uncommitted.
fn worktree_rows(projects: &[PathBuf], home: &Path) -> Vec<Row> {
    let mut rows: Vec<Row> = vec![];
    for repo in projects {
        let trees = worktrees(repo);
        if trees.is_empty() {
            continue;
        }
        let main = git(repo, &["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])
            .filter(|s| !s.is_empty())
            .or_else(|| ["main", "master"].into_iter().find(|b| git(repo, &["rev-parse", "--verify", "--quiet", &format!("refs/heads/{b}")]).is_some()).map(String::from));
        for path in trees {
            if !path.exists() || rows.iter().any(|r| r.path.as_ref() == Some(&path)) {
                continue;
            }
            let dirty = git(&path, &["status", "--porcelain"]).is_none_or(|s| !s.is_empty());
            let in_main = main.iter().any(|m| [m.as_str(), m.trim_start_matches("origin/")].iter().any(|t| git(&path, &["merge-base", "--is-ancestor", "HEAD", t]).is_some()));
            let state = match &main {
                _ if dirty => "has uncommitted changes".into(),
                Some(m) if in_main => format!("already in {m}"),
                Some(m) => {
                    let ahead = git(&path, &["rev-list", "--count", &format!("{m}..HEAD")]).unwrap_or_default();
                    format!("{ahead} commit{} not in {m}", if ahead == "1" { "" } else { "s" })
                }
                None => "no main branch found".into(),
            };
            let branch = git(&path, &["rev-parse", "--abbrev-ref", "HEAD"]).unwrap_or("unknown".into());
            let changed = git(&path, &["log", "-1", "--format=%ct"]).and_then(|s| s.parse().ok());
            let bytes = size(&path);
            rows.push(Row { section: "worktrees", name: short(&path, home), detail: format!("{branch} · {state}"), bytes, path: Some(path), how: "worktree", changed, owner: Some(repo.clone()), merged: in_main && !dirty, ..Row::default() });
        }
    }
    rows
}

// MARK: Docker

/// Docker's totals by type, from `docker system df`.
fn docker_rows(said: &str) -> Vec<Row> {
    said.lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .map(|v| {
            let text = |k: &str| v[k].as_str().unwrap_or_default().to_string();
            let detail = format!("{} in total · {} can be freed", text("TotalCount"), text("Reclaimable"));
            Row { section: "docker", name: text("Type"), detail, bytes: docker_bytes(&text("Size")), ..Row::default() }
        })
        .collect()
}

/// "385MB", "12.3kB", "0B" in Docker's decimal units; anything else is 0.
fn docker_bytes(s: &str) -> u64 {
    let s = s.trim().to_lowercase();
    let at = s.find(|c: char| c.is_alphabetic()).unwrap_or(s.len());
    let unit = match &s[at..] { "b" => 1.0, "kb" => 1e3, "mb" => 1e6, "gb" => 1e9, "tb" => 1e12, _ => 0.0 };
    (s[..at].parse::<f64>().unwrap_or(0.0) * unit) as u64
}

// MARK: a project's folder

const CULPRITS: [&str; 22] = ["node_modules", ".build", "build", "dist", "target", "bin", "obj", ".next", ".nuxt", ".turbo", ".cache", ".venv",
    "venv", "__pycache__", ".gradle", "Pods", "coverage", "logs", "tmp", "vendor", ".godot", ".import"];

fn culprits(dir: &Path, found: &mut Vec<PathBuf>) {
    for (name, path) in folders_in(dir) {
        // `bin` and `obj` are only culprits beside a .NET project; a script folder is often called bin.
        if CULPRITS.contains(&name.as_str()) && (!["bin", "obj"].contains(&name.as_str()) || marker(&path).is_some()) {
            found.push(path);
        } else if name != ".git" {
            culprits(&path, found);
        }
    }
}

/// What a project costs outside Docker: its folder by the usual culprits, worktrees, and Claude's transcripts and temp files.
fn project_rows(root: &Path, home: &Path, claude: &Path, tmp: &Path) -> Vec<Row> {
    let repo = git(root, &["rev-parse", "--git-dir"]).is_some();
    let mut found = vec![];
    culprits(root, &mut found);
    let relative = |p: &Path| p.strip_prefix(root).unwrap_or(p).to_string_lossy().replace('\\', "/");
    let mut rows = vec![];
    let mut counted = 0;
    let dot_git = root.join(".git");
    if real_dir(&dot_git) {
        let bytes = size(&dot_git);
        counted += bytes;
        rows.push(Row { section: "git", name: ".git".into(), detail: "Git history".into(), bytes, path: Some(dot_git), ..Row::default() });
    }
    for path in found {
        let bytes = size(&path);
        counted += bytes;
        let name = relative(&path);
        // Only what git ignores goes: a `vendor` or `build` folder it does not ignore may be source.
        let kept = repo && git(root, &["check-ignore", "-q", &name]).is_none();
        let detail = if kept { "Folder · not ignored by git".into() } else { label(&path).unwrap_or("Folder".into()) };
        rows.push(Row { section: "build", name, detail, bytes, path: Some(path), how: if kept { "none" } else { "trash" }, ..Row::default() });
    }
    rows.retain(|r| r.bytes >= MIN);
    let other = size(root).saturating_sub(counted);
    rows.push(Row { section: "other", name: "Other files".into(), detail: "Everything else in the folder".into(), bytes: other, path: Some(root.into()), ..Row::default() });

    let trees = worktrees(root);
    for tree in &trees {
        rows.push(Row { section: "worktree", name: short(tree, home), detail: "Git worktree".into(), bytes: size(tree), path: Some(tree.clone()), ..Row::default() });
    }
    for folder in std::iter::once(root).chain(trees.iter().map(PathBuf::as_path)) {
        let of = if folder == root { String::new() } else { format!(" · {}", short(folder, home)) };
        for (name, detail, path) in [
            ("Claude transcripts", "Agent session history", claude.join("projects").join(encode(folder))),
            ("Claude temp files", "Agent scratch files", tmp.join(encode(folder))),
        ] {
            let bytes = if real_dir(&path) { size(&path) } else { 0 };
            if bytes >= MIN {
                rows.push(Row { section: "claude", name: name.into(), detail: format!("{detail}{of}"), bytes, path: Some(path), how: "trash", ..Row::default() });
            }
        }
    }
    rows
}

/// What is directly in a folder of the project, for drilling down.
fn folder_rows(root: &Path, dir: &Path) -> Vec<Row> {
    let in_git = dir.strip_prefix(root).is_ok_and(|r| r.components().any(|c| c.as_os_str() == ".git"));
    let repo = git(root, &["rev-parse", "--git-dir"]).is_some();
    let entries = fs::read_dir(dir).into_iter().flatten().flatten();
    entries
        .filter_map(|e| {
            let (path, m) = (e.path(), fs::symlink_metadata(e.path()).ok()?);
            let name = e.file_name().to_string_lossy().into_owned();
            let ignored = repo && system::output("git", &["check-ignore", "-q", "--", &path.to_string_lossy()], root).is_ok();
            let detail = match () {
                _ if is_link(&m) => "Link, not followed",
                _ if name == ".git" || in_git => "Git history",
                _ if ignored => "Ignored by git",
                _ if m.is_dir() => "Folder",
                _ => "File",
            };
            let kept = is_link(&m) || name == ".git" || in_git;
            // "dir" lets the window open it; a kept folder can still be looked into.
            let section = if m.is_dir() && !is_link(&m) { "dir" } else { "file" };
            Some(Row { section, name, detail: detail.into(), bytes: size(&path), path: Some(path), how: if kept { "none" } else { "trash" }, ..Row::default() })
        })
        .collect()
}

// MARK: removing

/// The last check before anything goes: still there, not a link, and not a drive, the home folder, a project's folder
/// or anything holding one of them.
fn may_remove(path: &Path, protected: &[PathBuf]) -> Result<(), String> {
    let refused = |why: &str| Err(format!("{} {why}", path.display()));
    let Ok(m) = fs::symlink_metadata(path) else { return refused("is not there any more.") };
    if is_link(&m) {
        return refused("is a link, so it is left alone.");
    }
    let there = path.canonicalize().map_err(|e| format!("{}: {e}", path.display()))?;
    if !path.is_absolute() || there.parent().is_none() || protected.iter().any(|p| real(p).starts_with(&there)) {
        return refused("is a drive, the home folder, a project or holds one, so it is left alone.");
    }
    Ok(())
}

fn listed(id: &str) -> Result<(String, Row), String> {
    let found = LISTED.lock().unwrap().iter().find(|(_, i, _)| i == id).map(|(scope, _, row)| (scope.clone(), row.clone()));
    found.ok_or("That is not in the last scan. Rescan and try again.".into())
}

fn remove(id: &str, projects: &[PathBuf], home: &Path) -> Result<(), String> {
    let (scope, row) = listed(id)?;
    let path = row.path.ok_or("There is nothing to remove.")?;
    let mut protected = projects.to_vec();
    protected.push(home.into());
    match row.how {
        "trash" => {
            may_remove(&path, &protected)?;
            if scope == "build" && marker(&path).is_none() {
                return Err(format!("{} has no marker file beside it any more.", path.display()));
            }
            system::trash(&path)
        }
        "contents" => {
            may_remove(&path, &protected)?;
            let mut left = vec![];
            for entry in fs::read_dir(&path).map_err(|e| e.to_string())?.flatten() {
                // Claude's running sessions keep their scratch files here.
                if entry.file_name() == "claude" || may_remove(&entry.path(), &protected).is_err() {
                    continue;
                }
                if let Err(e) = system::trash(&entry.path()) {
                    left.push(e);
                }
            }
            match left.first() {
                Some(first) => Err(format!("{} item(s) could not be moved, the rest was. The first: {first}", left.len())),
                None => Ok(()),
            }
        }
        "worktree" => {
            may_remove(&path, &protected)?;
            let repo = row.owner.ok_or("Its project is gone.")?;
            if !projects.contains(&repo) || !worktrees(&repo).contains(&path) {
                return Err(format!("Git no longer lists {} as a worktree of a project.", path.display()));
            }
            // Never --force: git refuses a worktree with changes or a lock.
            system::output("git", &["worktree", "remove", &path.to_string_lossy()], &repo).map(drop)
        }
        "go" => system::output("go", &["clean", "-modcache"], home).map(drop),
        _ => Err("There is nothing to remove.".into()),
    }
}

// MARK: drives

#[cfg(windows)]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetDiskFreeSpaceExW(folder: *const u16, available: *mut u64, total: *mut u64, free: *mut u64) -> i32;
}

/// (the drive or volume, free bytes, all bytes) of the one `path` is on.
#[cfg(windows)]
fn space(path: &Path) -> Option<(String, u64, u64)> {
    use std::os::windows::ffi::OsStrExt;
    let drive: PathBuf = path.components().take(2).collect(); // "C:" and "\"
    let wide: Vec<u16> = drive.as_os_str().encode_wide().chain([0]).collect();
    let (mut free, mut total, mut all) = (0, 0, 0);
    let ok = unsafe { GetDiskFreeSpaceExW(wide.as_ptr(), &mut free, &mut total, &mut all) };
    (ok != 0).then(|| (drive.display().to_string(), free, total))
}

#[cfg(not(windows))]
fn space(path: &Path) -> Option<(String, u64, u64)> {
    let said = system::output("df", &["-kP", &path.to_string_lossy()], Path::new("/")).ok()?;
    let f: Vec<&str> = said.lines().nth(1)?.split_whitespace().collect();
    Some((f.get(5..)?.join(" "), f.get(3)?.parse::<u64>().ok()? * 1024, f.get(1)?.parse::<u64>().ok()? * 1024))
}

// MARK: commands

/// The projects' own folders, which the scans look at, as in the Mac app.
fn project_paths(store: &crate::Shared) -> Result<Vec<PathBuf>, String> {
    crate::with(store, |s| Ok(s.projects().iter().filter_map(|p| p["path"].as_str().map(PathBuf::from)).collect()))
}

fn project_path(store: &crate::Shared, id: &str) -> Result<PathBuf, String> {
    crate::with(store, |s| s.project(id).map(|p| p["path"].as_str().unwrap_or_default().into()))
}

/// What is never removed: every project's folder, and its worktree when it works in one.
fn project_folders(store: &crate::Shared) -> Result<Vec<PathBuf>, String> {
    crate::with(store, |s| Ok(s.projects().iter().flat_map(|p| [p["path"].as_str(), p["worktree"].as_str()]).flatten().map(PathBuf::from).collect()))
}

/// The home folder's drive first, then any other drive a project or a searched folder is on.
#[tauri::command(async)]
pub fn storage_space(store: State<crate::Shared>) -> Result<Vec<Value>, String> {
    let mut drives: Vec<(String, u64, u64)> = vec![];
    for path in [home_dir()].into_iter().chain(project_paths(&store)?).chain(chosen_folders()) {
        if let Some(d) = space(&path).filter(|d| !drives.iter().any(|x| x.0 == d.0)) {
            drives.push(d);
        }
    }
    Ok(drives.into_iter().map(|(name, free, total)| json!({ "name": name, "free": free, "total": total })).collect())
}

/// The rows of one machine-wide group.
#[tauri::command(async)]
pub fn storage_group(store: State<crate::Shared>, group: String) -> Result<Vec<Value>, String> {
    let (projects, home) = (project_paths(&store)?, home_dir());
    let rows = match group.as_str() {
        "caches" => cache_rows(&home),
        "build" => build_rows(&projects, &home),
        "versions" => version_rows(&home),
        "claude" => claude_rows(&claude_dir(&home), &projects, &home),
        "worktrees" => worktree_rows(&projects, &home),
        "docker" => docker_rows(&system::output("docker", &["system", "df", "--format", "{{json .}}"], &home)?),
        _ => return Err(format!("{group} is not a group.")),
    };
    Ok(list_rows(&group, rows))
}

#[tauri::command(async)]
pub fn storage_project(store: State<crate::Shared>, project: String) -> Result<Vec<Value>, String> {
    let (root, home) = (project_path(&store, &project)?, home_dir());
    if !root.is_dir() {
        return Err(format!("{} is not there.", root.display()));
    }
    Ok(list_rows(&format!("project:{project}"), project_rows(&root, &home, &claude_dir(&home), &claude_tmp(&home))))
}

#[tauri::command(async)]
pub fn storage_folder(store: State<crate::Shared>, project: String, path: String) -> Result<Vec<Value>, String> {
    let root = project_path(&store, &project)?;
    let dir = system::inside(&root, &path)?;
    Ok(list_rows(&format!("folder:{project}:{path}"), folder_rows(&root, &dir)))
}

#[tauri::command(async)]
pub fn storage_remove(store: State<crate::Shared>, id: String, path: Option<String>) -> Result<(), String> {
    // A paired Mac may hold rows from before this app started again, when the ids did too.
    if let Some(path) = path {
        let slashes = |p: &str| p.replace('\\', "/");
        if listed(&id)?.1.path.is_none_or(|p| !slashes(&p.to_string_lossy()).eq_ignore_ascii_case(&slashes(&path))) { return Err("That list is out of date. Scan again.".into()) }
    }
    remove(&id, &project_folders(&store)?, &home_dir())
}

/// Stopped containers, dangling images and the build cache, never volumes.
#[tauri::command(async)]
pub fn storage_docker_prune() -> Result<(), String> {
    for what in ["container", "image", "builder"] {
        system::output("docker", &[what, "prune", "-f"], &home_dir())?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file(path: PathBuf, bytes: usize) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, vec![1u8; bytes]).unwrap();
    }

    #[test]
    fn sizes_follow_no_links() {
        let root = crate::store::tests::home();
        file(root.join("a/one"), 100_000);
        file(root.join("outside/big"), 900_000);
        assert!((100_000..200_000).contains(&size(&root.join("a"))));
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(root.join("outside"), root.join("a/link")).unwrap();
            fs::hard_link(root.join("a/one"), root.join("a/two")).unwrap();
            assert!((100_000..200_000).contains(&size(&root.join("a"))));
            assert_eq!(size(&root.join("a/link")), 0);
            assert!(folders_in(&root.join("a")).is_empty());
        }
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn a_marker_makes_a_build_folder() {
        let root = crate::store::tests::home();
        for f in ["web/package.json", "web/node_modules/x", "net/App.csproj", "net/bin/x", "net/obj/x", "plain/bin/x", "plain/target/x", "plain/dist/x"] {
            file(root.join(f), 10);
        }
        let mut found = vec![];
        find_builds(&root, 1, &[], &mut found);
        let names: Vec<String> = found.iter().map(|p| p.strip_prefix(&root).unwrap().to_string_lossy().replace('\\', "/")).collect();
        assert_eq!(names, ["net/bin", "net/obj", "web/node_modules"]);
        assert_eq!(label(&root.join("web/node_modules")).unwrap(), "Node.js · Node.js packages");
        // Neither the home folder nor anything above it is searched.
        assert_eq!(search_folders(std::slice::from_ref(&root), &[root.join("web")], &root), [real(&root.join("web"))]);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn removes_only_what_was_listed_and_is_safe() {
        let root = real(&crate::store::tests::home());
        let (home, project) = (root.join("home"), root.join("home/code/app"));
        file(project.join("package.json"), 10);
        file(project.join("node_modules/x"), 10);
        let protected = vec![home.clone(), project.clone()];
        for bad in [&home, &project, &root, &root.join("home/code"), &root.join("nowhere"), &PathBuf::from(if cfg!(windows) { "C:\\" } else { "/" })] {
            assert!(may_remove(bad, &protected).is_err(), "{}", bad.display());
        }
        assert!(may_remove(&project.join("node_modules"), &protected).is_ok());
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(project.join("node_modules"), root.join("link")).unwrap();
            assert!(may_remove(&root.join("link"), &protected).is_err());
        }
        // Refusals only: nothing here reaches the Recycle Bin.
        assert!(remove("999999", &[], &home).is_err() && remove(&project.display().to_string(), &[], &home).is_err());
        let rows = [&project, &home].map(|p| Row { path: Some(p.clone()), how: "trash", ..Row::default() });
        let ids: Vec<String> = list_rows("test-protected", rows.to_vec()).iter().map(|v| v["id"].as_str().unwrap().into()).collect();
        for id in &ids {
            assert!(remove(id, std::slice::from_ref(&project), &home).unwrap_err().contains("left alone"));
        }
        list_rows("test-protected", rows.to_vec());
        assert!(remove(&ids[0], &[], &home).unwrap_err().contains("last scan"));
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn reads_claude_and_docker() {
        let root = crate::store::tests::home();
        let projects = root.join("claude/projects");
        file(projects.join("gone/big"), 2_000_000);
        fs::write(projects.join("gone/a.jsonl"), "{}\r\n{\"cwd\":\"/no/such/folder\"}\r\n").unwrap();
        let rows = claude_rows(&root.join("claude"), &[], &root);
        assert!(rows.len() == 1 && rows[0].detail.ends_with("no longer exists"));
        assert_eq!(encode(Path::new(r"C:\a b\é.x")), "C--a-b---x");
        let docker = docker_rows("{\"Type\":\"Images\",\"Size\":\"1.5GB\",\"TotalCount\":\"3\",\"Reclaimable\":\"1GB (66%)\"}\n");
        assert_eq!((docker[0].bytes, docker_bytes("12.3kB"), docker_bytes("N/A")), (1_500_000_000, 12_300, 0));
        let _ = fs::remove_dir_all(root);
    }
}
