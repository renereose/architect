//! The Changes view, branches and worktrees, through the git program.

use crate::{Shared, board, connect, system, text, with};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Output, Stdio};
use tauri::State;

/// A diff of more than this is not shown: the Code editor's own limit.
fn limit_mb() -> u64 {
    crate::settings::settings().ok().and_then(|s| s.get("editor.maxFileSizeMB")?.as_u64()).unwrap_or(2).clamp(1, 200)
}

/// Runs git in `dir`. A repository's fsmonitor is a program its config names, so it never runs from here.
pub fn run(dir: &Path, args: &[&str], input: Option<&[u8]>) -> Result<Output, String> {
    let name = if cfg!(windows) { "git.exe" } else { "git" };
    let mut c = connect::quiet(connect::find_program(&[name]).ok_or("git is not installed.")?);
    c.args(["-c", "core.fsmonitor=false"]).args(args).current_dir(dir);
    // No prompt there is nowhere to answer, and no lock on the index just for looking.
    c.env("GIT_TERMINAL_PROMPT", "0").env("GIT_OPTIONAL_LOCKS", "0").env("LANGUAGE", "C");
    c.stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() }).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut child = c.spawn().map_err(|e| format!("git: {e}"))?;
    if let (Some(input), Some(mut stdin)) = (input, child.stdin.take()) {
        let _ = stdin.write_all(input); // git says itself why it stopped reading
    }
    child.wait_with_output().map_err(|e| format!("git: {e}"))
}

/// Runs git in `dir` and gives what it printed, or everything it said when it failed.
pub fn git(dir: &Path, args: &[&str], input: Option<&[u8]>) -> Result<Vec<u8>, String> {
    let out = run(dir, args, input)?;
    if out.status.success() {
        return Ok(out.stdout);
    }
    let said = [&out.stderr, &out.stdout].map(|s| String::from_utf8_lossy(s).trim().to_string()).join("\n").trim().to_string();
    Err(if said.is_empty() { format!("git ended with {}", out.status) } else { said })
}

/// `git` for one line of text.
pub fn line(dir: &Path, args: &[&str]) -> Result<String, String> {
    git(dir, args, None).map(|o| String::from_utf8_lossy(&o).trim().to_string())
}

/// Runs a command on paths, handed over stdin so any number of them fits, each taken by its letters.
fn on_paths(dir: &Path, command: &[&str], paths: &[String]) -> Result<(), String> {
    for p in paths {
        checked(dir, p)?;
    }
    let mut args = vec!["--literal-pathspecs"];
    args.extend(command);
    args.extend(["--pathspec-from-file=-", "--pathspec-file-nul"]);
    git(dir, &args, Some(paths.join("\0").as_bytes())).map(drop)
}

/// Where a path from the window is. Its folder has to be in the project; the file itself may be a link, which git keeps
/// as one and which is not followed here.
fn checked(root: &Path, path: &str) -> Result<PathBuf, String> {
    let p = Path::new(path);
    let refused = || format!("{path} is not in the project's folder.");
    let name = p.file_name().ok_or_else(refused)?;
    let parent = p.parent().and_then(Path::to_str).ok_or_else(refused)?;
    Ok(system::inside(root, parent)?.join(name))
}

// MARK: changes

/// The entries of `git status --porcelain=v2 -z`, grouped as Staged, Changes and Untracked. Git names paths from the
/// top of the repository: `prefix` is the project folder in it, and what is outside is left out.
fn parse(status: &str, prefix: &str) -> Value {
    let (mut changes, mut upstream, mut ahead, mut behind) = (vec![], false, 0, 0);
    let mut parts = status.split('\0');
    while let Some(entry) = parts.next() {
        if let Some(ab) = entry.strip_prefix("# branch.ab ") {
            let mut n = ab.split(' ').map(|n| n[1..].parse::<u32>().unwrap_or(0));
            (upstream, ahead, behind) = (true, n.next().unwrap_or(0), n.next().unwrap_or(0));
            continue;
        }
        // How many fields come before the path.
        let fields = match entry.as_bytes().first() { Some(b'1') => 8, Some(b'2') => 9, Some(b'u') => 10, Some(b'?') => 1, _ => continue };
        let f: Vec<&str> = entry.splitn(fields + 1, ' ').collect();
        let old = if fields == 9 { parts.next() } else { None };
        let Some(path) = f.get(fields).and_then(|p| p.strip_prefix(prefix)) else { continue };
        let mut add = |group: &str, letter: char, old: Option<&str>| {
            changes.push(json!({ "group": group, "path": path, "letter": letter.to_string(), "old": old.and_then(|o| o.strip_prefix(prefix)) }))
        };
        match fields {
            1 => add("untracked", 'U', None),
            10 => add("unstaged", '!', None),
            _ => {
                for (group, letter) in ["staged", "unstaged"].into_iter().zip(f[1].chars()) {
                    if letter != '.' {
                        let renamed = matches!(letter, 'R' | 'C');
                        add(group, if renamed { 'R' } else { letter }, old.filter(|_| renamed));
                    }
                }
            }
        }
    }
    json!({ "changes": changes, "upstream": upstream, "ahead": ahead, "behind": behind })
}

/// `git diff --numstat -z`: "added TAB removed TAB path", and for a rename an empty path followed by the old and the
/// new one. A binary file has "-" for both counts. Keyed by the path as it is now.
fn numstat(dir: &Path, args: &[&str]) -> Result<HashMap<String, Value>, String> {
    let out = git(dir, &[&["diff", "--no-ext-diff", "--no-textconv", "--relative", "-M", "--numstat", "-z"], args].concat(), None)?;
    let out = String::from_utf8_lossy(&out);
    let (mut found, mut parts) = (HashMap::new(), out.split('\0'));
    while let Some(row) = parts.next() {
        let f: Vec<&str> = row.splitn(3, '\t').collect();
        let [added, removed, mut path] = f[..] else { continue };
        if path.is_empty() {
            parts.next();
            path = parts.next().unwrap_or_default();
        }
        let n = |s: &str| s.parse::<u64>().unwrap_or(0);
        found.insert(path.into(), if added == "-" { json!({ "binary": true }) } else { json!({ "added": n(added), "removed": n(removed) }) });
    }
    Ok(found)
}

fn count(change: &mut Value, counts: Option<&Value>) {
    for (k, v) in counts.and_then(Value::as_object).into_iter().flatten() {
        change[k] = v.clone();
    }
}

/// The default branch (main, else master) and the commit this branch left it at.
fn branch_point(dir: &Path) -> Option<(String, &'static str)> {
    let name = ["main", "master"].into_iter().find(|n| git(dir, &["show-ref", "--verify", "--quiet", &format!("refs/heads/{n}")], None).is_ok())?;
    line(dir, &["merge-base", "HEAD", name]).ok().map(|base| (base, name))
}

/// Everything on this branch since it left the default one, uncommitted changes included.
fn since_branch_point(dir: &Path) -> Result<Value, String> {
    let Some((base, name)) = branch_point(dir) else { return Ok(json!({ "note": "There is no main or master branch to compare with." })) };
    let out = git(dir, &["diff", "--no-ext-diff", "--no-textconv", "--relative", "-M", "--name-status", "-z", &base], None)?;
    let out = String::from_utf8_lossy(&out);
    let counts = numstat(dir, &[&base])?;
    let (mut changes, mut parts) = (vec![], out.split('\0'));
    while let (Some(code), Some(first)) = (parts.next().and_then(|c| c.chars().next()), parts.next()) {
        let (path, old) = if matches!(code, 'R' | 'C') { (parts.next().unwrap_or_default(), Some(first)) } else { (first, None) };
        let mut change = json!({ "group": "branch", "path": path, "letter": if old.is_some() { 'R' } else { code }.to_string(), "old": old });
        count(&mut change, counts.get(path));
        changes.push(change);
    }
    Ok(json!({ "changes": changes, "base": name }))
}

/// Where a branch without an upstream is pushed to: the only remote, or origin.
fn publish_to(dir: &Path) -> Option<String> {
    if line(dir, &["rev-parse", "--abbrev-ref", "@{upstream}"]).is_ok() || line(dir, &["symbolic-ref", "-q", "HEAD"]).is_err() {
        return None;
    }
    let remotes = line(dir, &["remote"]).ok()?;
    let remotes: Vec<&str> = remotes.lines().filter(|r| !r.starts_with('-')).collect();
    let one = if remotes.len() == 1 { Some(remotes[0]) } else { remotes.into_iter().find(|r| *r == "origin") };
    one.map(Into::into)
}

fn sync(dir: &Path, what: &str) -> Result<(), String> {
    let remote = if what == "push" { publish_to(dir) } else { None };
    let args: Vec<&str> = match (what, &remote) {
        ("fetch", _) => vec!["fetch"],
        ("pull", _) => vec!["pull", "--ff-only"],
        ("push", None) => vec!["push"],
        ("push", Some(remote)) => vec!["push", "-u", remote, "HEAD"],
        _ => return Err(format!("{what} is not something git does here.")),
    };
    git(dir, &args, None).map(drop)
}

fn changes(dir: &Path, branch: bool) -> Result<Value, String> {
    let prefix = match git(dir, &["rev-parse", "--show-prefix"], None) {
        Ok(out) => String::from_utf8_lossy(&out).trim_end_matches(['\r', '\n']).to_string(),
        Err(e) if e.contains("not a git repository") => return Ok(json!({ "note": "Not a git repository." })),
        Err(e) => return Err(e),
    };
    if branch {
        return since_branch_point(dir);
    }
    let status = git(dir, &["status", "--porcelain=v2", "--branch", "-z", "-uall"], None)?;
    let mut all = parse(&String::from_utf8_lossy(&status), &prefix);
    let (staged, unstaged) = (numstat(dir, &["--cached"])?, numstat(dir, &[])?);
    let mut untracked = 0;
    for change in all["changes"].as_array_mut().into_iter().flatten() {
        let path = text(change, "path").to_string();
        match text(change, "group") {
            "staged" => count(change, staged.get(&path)),
            "unstaged" => count(change, unstaged.get(&path)),
            // Git has no count for what it does not track: count the lines of the first 100, up to 256 KB each.
            _ => {
                untracked += 1;
                let file = dir.join(&path);
                if untracked <= 100 && file.symlink_metadata().is_ok_and(|m| m.is_file() && m.len() <= 256_000) {
                    match fs::read(file).ok().map(text_of) {
                        Some(Ok(t)) => count(change, Some(&json!({ "added": t.lines().count(), "removed": 0 }))),
                        Some(Err(_)) => change["binary"] = true.into(),
                        None => {}
                    }
                }
            }
        }
    }
    if let Some(remote) = publish_to(dir) {
        all["publish"] = remote.into();
    }
    Ok(all)
}

/// One side of a diff: its text, or why there is none to show.
fn text_of(data: Vec<u8>) -> Result<String, String> {
    match String::from_utf8(data) {
        Ok(t) if !t.contains('\0') => Ok(t.replace("\r\n", "\n")), // git may keep LF where the file has CRLF
        _ => Err("Binary file: there is no diff to show.".into()),
    }
}

fn check_size(size: u64) -> Result<(), String> {
    let mb = limit_mb();
    if size > mb * 1_000_000 { Err(format!("Too large to show (over {mb} MB).")) } else { Ok(()) }
}

/// The file as git has it: `rev` is a commit, or "" for the index. Empty when git has none.
fn blob(dir: &Path, rev: &str, path: &str) -> Result<String, String> {
    let spec = format!("{rev}:./{path}");
    let Ok(size) = line(dir, &["cat-file", "-s", &spec]) else { return Ok(String::new()) };
    check_size(size.parse().unwrap_or(0))?;
    git(dir, &["cat-file", "blob", &spec], None).map_or(Ok(String::new()), text_of)
}

fn on_disk(file: &Path) -> Result<String, String> {
    let Ok(meta) = file.symlink_metadata() else { return Ok(String::new()) };
    if meta.is_symlink() {
        return Ok(fs::read_link(file).map_or(String::new(), |to| to.to_string_lossy().into_owned()));
    }
    if meta.is_dir() {
        return Err("A folder with a repository of its own: there is no diff to show.".into());
    }
    check_size(meta.len())?;
    fs::read(file).map_or(Err("The file could not be read.".into()), text_of)
}

/// Both sides of a change's diff, or a notice.
fn diff(dir: &Path, group: &str, path: &str, old: Option<&str>) -> Result<Value, String> {
    let file = checked(dir, path)?;
    let sides = || -> Result<(String, String), String> {
        Ok(match group {
            "branch" => {
                let base = branch_point(dir).ok_or("There is no main or master branch to compare with.")?.0;
                (blob(dir, &base, old.unwrap_or(path))?, on_disk(&file)?)
            }
            "staged" => (blob(dir, "HEAD", old.unwrap_or(path))?, blob(dir, "", path)?),
            "untracked" => (String::new(), on_disk(&file)?),
            _ => {
                // A conflicted file has no single version in the index: compare it with ours.
                let unmerged = git(dir, &["--literal-pathspecs", "ls-files", "-u", "--", path], None).is_ok_and(|o| !o.is_empty());
                (blob(dir, if unmerged { "HEAD" } else { "" }, path)?, on_disk(&file)?)
            }
        })
    };
    Ok(match sides() {
        Ok((old, new)) => {
            // Where each hunk is in the new text, for the buttons that stage or revert one.
            let hunks: Vec<Value> = if matches!(group, "staged" | "unstaged") {
                hunks(dir, group == "staged", path)?.1.iter().filter_map(|h| new_span(h)).collect()
            } else {
                vec![]
            };
            json!({ "old": old, "new": new, "hunks": hunks })
        }
        Err(notice) => json!({ "notice": notice }),
    })
}

// MARK: hunks

/// The diff of one file as git applies it: the lines before the first `@@`, and each hunk with its own lines, byte for
/// byte, so that CRLF endings and a missing last newline stay as they are.
fn hunks(dir: &Path, staged: bool, path: &str) -> Result<(Vec<u8>, Vec<Vec<u8>>), String> {
    let mut args = vec!["--literal-pathspecs", "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-relative", "--src-prefix=a/", "--dst-prefix=b/", "-U3"];
    if staged {
        args.push("--cached");
    }
    args.extend(["--", path]);
    let (mut header, mut found) = (vec![], Vec::<Vec<u8>>::new());
    for row in git(dir, &args, None)?.split_inclusive(|b| *b == b'\n') {
        if row.starts_with(b"@@ ") {
            found.push(row.to_vec());
        } else {
            found.last_mut().unwrap_or(&mut header).extend_from_slice(row);
        }
    }
    Ok((header, found))
}

/// [start, count] of the new side, from "@@ -a,b +c,d @@"; no count means 1.
fn new_span(hunk: &[u8]) -> Option<Value> {
    let head = String::from_utf8_lossy(hunk.split(|b| *b == b'\n').next()?);
    let span = head.split(' ').nth(2)?.strip_prefix('+')?;
    let (start, count) = span.split_once(',').unwrap_or((span, "1"));
    Some(json!([start.parse::<u32>().ok()?, count.parse::<u32>().ok()?]))
}

/// Stages hunk `i` of an unstaged file, unstages one of a staged file, or with `revert` takes it out of the file itself.
/// `seen` is the diff the window drew: nothing happens when it is no longer the file's.
fn apply_hunk(dir: &Path, group: &str, path: &str, i: usize, revert: bool, seen: (&str, &str)) -> Result<(), String> {
    let staged = match group {
        "staged" if !revert => true,
        "unstaged" => false,
        _ => return Err("That can't be done with this change.".into()),
    };
    let now = diff(dir, group, path, None)?;
    let changed = format!("{path} has changed since the diff was drawn. Nothing was done.");
    if (text(&now, "old"), text(&now, "new")) != seen {
        return Err(changed);
    }
    let (mut patch, found) = hunks(dir, staged, path)?;
    patch.extend_from_slice(found.get(i).ok_or(changed)?);
    let mut args = vec!["apply", "--whitespace=nowarn"];
    if !revert {
        args.push("--cached");
    }
    if staged || revert {
        args.push("--reverse");
    }
    // The paths in a patch are from the top of the repository.
    git(&own_top(dir)?, &args, Some(&patch)).map(drop)
}

fn stage(dir: &Path, paths: &[String], on: bool) -> Result<(), String> {
    if paths.is_empty() {
        Ok(())
    } else if on {
        on_paths(dir, &["add", "-A"], paths)
    } else if line(dir, &["rev-parse", "--verify", "-q", "HEAD"]).is_ok() {
        on_paths(dir, &["reset", "-q"], paths)
    } else {
        on_paths(dir, &["rm", "--cached", "-r", "-q", "--ignore-unmatch"], paths) // before the first commit
    }
}

/// An untracked file goes to the Recycle Bin, a changed one back to what the index has. What git says now decides which,
/// not what the window showed.
fn discard(dir: &Path, path: &str, untracked: bool, bin: impl Fn(&Path) -> Result<(), String>) -> Result<(), String> {
    let file = checked(dir, path)?;
    let changed = || Err(format!("{path} has changed since. Nothing was discarded."));
    if untracked {
        let known = git(dir, &["--literal-pathspecs", "ls-files", "-z", "--", path], None)?;
        if !known.is_empty() { changed() } else { bin(&file) }
    } else {
        // Only these: putting back a file that was only marked to be added would empty it.
        let status = git(dir, &["--literal-pathspecs", "diff", "--no-ext-diff", "--no-textconv", "--name-status", "--relative", "-z", "--", path], None)?;
        if !matches!(status.first(), Some(b'M' | b'D' | b'T')) {
            return changed();
        }
        git(dir, &["--literal-pathspecs", "checkout", "-q", "--", path], None).map(drop)
    }
}

/// Commits what is staged, with the message as it is.
fn commit(dir: &Path, message: &str) -> Result<(), String> {
    git(dir, &["commit", "-q", "-F", "-"], Some(message.as_bytes())).map(drop)
}

// MARK: branches and worktrees

struct Worktree {
    path: String,
    branch: String,
}

/// The first one is the main checkout. Those whose folder is gone are left out.
fn worktrees(dir: &Path) -> Result<Vec<Worktree>, String> {
    let out = git(dir, &["worktree", "list", "--porcelain", "-z"], None)?;
    let mut found: Vec<Worktree> = vec![];
    for field in String::from_utf8_lossy(&out).split('\0') {
        if let Some(path) = field.strip_prefix("worktree ") {
            let path = if cfg!(windows) { path.replace('/', "\\") } else { path.into() };
            found.push(Worktree { path, branch: "detached".into() });
        } else if let (Some(branch), Some(last)) = (field.strip_prefix("branch refs/heads/"), found.last_mut()) {
            last.branch = branch.into();
        }
    }
    found.retain(|w| Path::new(&w.path).is_dir());
    Ok(found)
}

/// Paths from git and stored ones differ in links, separators and case.
fn same(a: &Path, b: &Path) -> bool {
    a.canonicalize().ok().zip(b.canonicalize().ok()).is_some_and(|(a, b)| a == b)
}

/// The top of the checkout the project's own folder is in.
fn own_top(path: &Path) -> Result<PathBuf, String> {
    line(path, &["rev-parse", "--show-toplevel"]).map(Into::into)
}

/// Branch, local branches and worktrees of `dir`; `own` is the project's own folder. Null outside a repository.
fn state(dir: &Path, own: &Path) -> Value {
    let Ok(mut branch) = line(dir, &["branch", "--show-current"]) else { return Value::Null };
    if branch.is_empty() {
        branch = format!("detached @ {}", line(dir, &["rev-parse", "--short", "HEAD"]).unwrap_or_default());
    }
    let branches = line(dir, &["branch", "--format=%(refname:short)"]).unwrap_or_default();
    let branches: Vec<&str> = branches.lines().filter(|b| !b.starts_with('(')).collect(); // "(HEAD detached at …)"
    let top = own_top(own).unwrap_or_else(|_| own.into());
    let worktrees: Vec<Value> = worktrees(dir)
        .unwrap_or_default()
        .iter()
        .enumerate()
        .map(|(i, w)| {
            let p = Path::new(&w.path);
            let current = own_top(dir).is_ok_and(|t| same(&t, p));
            json!({ "path": w.path, "branch": w.branch, "current": current, "main": i == 0, "own": same(p, &top) })
        })
        .collect();
    json!({ "branch": branch, "branches": branches, "worktrees": worktrees })
}

/// A branch name typed or picked, which must not be read as an option.
fn branch_name<'a>(dir: &Path, name: &'a str) -> Result<&'a str, String> {
    let name = name.trim();
    if name.starts_with('-') || git(dir, &["check-ref-format", "--branch", name], None).is_err() {
        return Err("Not a valid branch name.".into());
    }
    Ok(name)
}

/// Switching refuses while tracked files have uncommitted changes, instead of carrying or stashing them. A new branch
/// starts where this one is, so it takes them along.
fn switch(dir: &Path, name: &str, create: bool) -> Result<(), String> {
    let name = branch_name(dir, name)?;
    if !create && !git(dir, &["status", "--porcelain", "--untracked-files=no"], None)?.is_empty() {
        return Err(format!("There are uncommitted changes in {}. Commit or stash them first.", dir.display()));
    }
    git(dir, &["switch", if create { "-c" } else { "--no-guess" }, name], None).map(drop)
}

/// Checks the branch out (creating it if needed) in `<repo>.worktrees/<branch>` next to the repository.
fn add_worktree(repo: &Path, name: &str) -> Result<String, String> {
    let main = PathBuf::from(&worktrees(repo)?.first().ok_or("There is no main checkout.")?.path);
    let name = branch_name(repo, name)?;
    let mut folder = main.file_name().ok_or("The repository has no folder name.")?.to_os_string();
    folder.push(".worktrees");
    let path = main.with_file_name(folder).join(name.replace('/', "-"));
    let path = path.to_str().ok_or("That folder's name can't be written down.")?;
    let exists = git(repo, &["show-ref", "--verify", "--quiet", &format!("refs/heads/{name}")], None).is_ok();
    let args: &[&str] = if exists { &["worktree", "add", path, name] } else { &["worktree", "add", "-b", name, path] };
    git(repo, args, None)?;
    Ok(path.into())
}

/// Without --force: git refuses while it has changes or untracked files.
fn remove_worktree(repo: &Path, path: &str) -> Result<(), String> {
    let all = worktrees(repo)?;
    let top = own_top(repo)?;
    let found = all.iter().skip(1).find(|w| w.path == path && !same(Path::new(path), &top));
    let found = found.ok_or("That worktree can't be removed here.")?;
    git(Path::new(&all[0].path), &["worktree", "remove", &found.path], None).map(drop)
}

// MARK: commands

/// The project's own folder, whichever worktree is the active one.
fn own_folder(store: &Shared, id: &str) -> Result<PathBuf, String> {
    with(store, |s| s.project(id).map(|p| text(p, "path").into()))
}

/// Makes a worktree the project's working folder; None for the project's own. A connected project stays connected: the
/// new folder has its own .claude\settings.local.json.
fn use_folder(store: &Shared, id: &str, to: Option<&str>) -> Result<(), String> {
    let old = crate::folder_of(store, id)?;
    with(store, |s| s.edit(id, "you", |p| Ok(board::set(p, "worktree", to.map(Value::from)))))?;
    let (new, exe) = (crate::folder_of(store, id)?, crate::exe()?);
    if new != old && new.is_dir() && connect::is_connected(&old, &exe) { connect::connect(&new, &exe) } else { Ok(()) }
}

/// `moved` says that the active worktree was gone and the project is back in its own folder.
#[tauri::command(async)]
pub fn git_state(store: State<Shared>, id: String) -> Result<Value, String> {
    let gone = with(&store, |s| s.project(&id).map(|p| p["worktree"].as_str().is_some_and(|w| !Path::new(w).exists())))?;
    if gone {
        use_folder(&store, &id, None)?;
    }
    let mut state = state(&crate::folder_of(&store, &id)?, &own_folder(&store, &id)?);
    if gone && !state.is_null() {
        state["moved"] = true.into();
    }
    Ok(state)
}

#[tauri::command(async)]
pub fn git_changes(store: State<Shared>, id: String, branch: bool) -> Result<Value, String> {
    changes(&crate::folder_of(&store, &id)?, branch)
}

#[tauri::command(async)]
pub fn git_hunk(store: State<Shared>, id: String, group: String, path: String, index: usize, revert: bool, old: String, new: String) -> Result<(), String> {
    apply_hunk(&crate::folder_of(&store, &id)?, &group, &path, index, revert, (&old, &new))
}

#[tauri::command(async)]
pub fn git_diff(store: State<Shared>, id: String, group: String, path: String, old: Option<String>) -> Result<Value, String> {
    if let Some(old) = &old {
        checked(&crate::folder_of(&store, &id)?, old)?;
    }
    diff(&crate::folder_of(&store, &id)?, &group, &path, old.as_deref())
}

#[tauri::command(async)]
pub fn git_stage(store: State<Shared>, id: String, paths: Vec<String>, on: bool) -> Result<(), String> {
    stage(&crate::folder_of(&store, &id)?, &paths, on)
}

#[tauri::command(async)]
pub fn git_discard(store: State<Shared>, id: String, path: String, untracked: bool) -> Result<(), String> {
    discard(&crate::folder_of(&store, &id)?, &path, untracked, system::trash)
}

#[tauri::command(async)]
pub fn git_commit(store: State<Shared>, id: String, message: String) -> Result<(), String> {
    commit(&crate::folder_of(&store, &id)?, &message)
}

#[tauri::command(async)]
pub fn git_sync(store: State<Shared>, id: String, what: String) -> Result<(), String> {
    sync(&crate::folder_of(&store, &id)?, &what)
}

#[tauri::command(async)]
pub fn git_switch(store: State<Shared>, id: String, branch: String, create: bool) -> Result<(), String> {
    switch(&crate::folder_of(&store, &id)?, &branch, create)
}

#[tauri::command(async)]
pub fn git_use_worktree(store: State<Shared>, id: String, path: String) -> Result<(), String> {
    let own = own_folder(&store, &id)?;
    if !worktrees(&own)?.iter().any(|w| w.path == path) {
        return Err(format!("{path} is not a worktree of this repository."));
    }
    let is_own = same(Path::new(&path), &own_top(&own)?);
    use_folder(&store, &id, (!is_own).then_some(path.as_str()))
}

#[tauri::command(async)]
pub fn git_add_worktree(store: State<Shared>, id: String, branch: String) -> Result<(), String> {
    let path = add_worktree(&own_folder(&store, &id)?, &branch)?;
    use_folder(&store, &id, Some(&path))
}

#[tauri::command(async)]
pub fn git_remove_worktree(store: State<Shared>, id: String, path: String) -> Result<(), String> {
    let active = same(&crate::folder_of(&store, &id)?, Path::new(&path));
    remove_worktree(&own_folder(&store, &id)?, &path)?;
    if active { use_folder(&store, &id, None) } else { Ok(()) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A scratch repository with one commit of `a.txt`, in its own folder under a test home.
    fn repo() -> (PathBuf, PathBuf) {
        let home = crate::store::tests::home();
        let dir = home.join("repo");
        fs::create_dir_all(&dir).unwrap();
        run(&dir, &["init", "-q", "-b", "main"]);
        for (k, v) in [("user.name", "T"), ("user.email", "t@example.com"), ("commit.gpgsign", "false"), ("core.autocrlf", "false"), ("core.hooksPath", "no-hooks")] {
            run(&dir, &["config", k, v]);
        }
        fs::write(dir.join("a.txt"), "one\n").unwrap();
        run(&dir, &["add", "-A"]);
        run(&dir, &["commit", "-qm", "first"]);
        (home, dir)
    }

    fn run(dir: &Path, args: &[&str]) {
        git(dir, args, None).unwrap();
    }

    fn list(dir: &Path) -> Vec<String> {
        let all = changes(dir, false).unwrap();
        let mut rows: Vec<String> = all["changes"].as_array().unwrap().iter()
            .map(|c| format!("{} {} {}{}", text(c, "group"), text(c, "letter"), c["old"].as_str().map(|o| format!("{o} > ")).unwrap_or_default(), text(c, "path")))
            .collect();
        rows.sort();
        rows
    }

    #[test]
    fn reads_every_kind_of_status() {
        let h = "0".repeat(40);
        let status = [
            "# branch.ab +2 -1".into(),
            format!("1 MM N... 100644 100644 100644 {h} {h} sub/a b.txt"),
            format!("2 R. N... 100644 100644 100644 {h} {h} R100 sub/new"),
            "sub/old".into(),
            format!("u UU N... 100644 100644 100644 100644 {h} {h} {h} sub/c"),
            "? sub/-ü \"x\"".into(),
            "? outside".into(),
        ]
        .join("\0");
        let all = parse(&status, "sub/");
        assert_eq!((&all["upstream"], &all["ahead"], &all["behind"]), (&json!(true), &json!(2), &json!(1)));
        let rows: Vec<_> = all["changes"].as_array().unwrap().iter().map(|c| (text(c, "group"), text(c, "letter"), text(c, "path"), text(c, "old"))).collect();
        assert_eq!(rows, [("staged", "M", "a b.txt", ""), ("unstaged", "M", "a b.txt", ""), ("staged", "R", "new", "old"), ("unstaged", "!", "c", ""), ("untracked", "U", "-ü \"x\"", "")]);
    }

    #[test]
    fn stages_unstages_and_commits_odd_names() {
        let (home, dir) = repo();
        let odd: Vec<String> = ["-n", "a b", "ü.txt", "[a].txt", ":(glob)x", "it's"].iter().filter(|n| !cfg!(windows) || !n.contains(':')).map(|n| n.to_string()).collect();
        for name in &odd {
            fs::write(dir.join(name), "x\n").unwrap();
        }
        assert_eq!(list(&dir).len(), odd.len());
        stage(&dir, &odd, true).unwrap();
        assert!(list(&dir).iter().all(|r| r.starts_with("staged A")), "{:?}", list(&dir));
        stage(&dir, &odd, false).unwrap();
        assert!(list(&dir).iter().all(|r| r.starts_with("untracked U")));
        for name in &odd {
            assert_eq!(diff(&dir, "untracked", name, None).unwrap()["new"], "x\n", "{name}");
        }

        // `[a].txt` is a name, not a pattern for a.txt.
        fs::write(dir.join("a.txt"), "two\r\n").unwrap();
        stage(&dir, &["[a].txt".into()], true).unwrap();
        assert_eq!(list(&dir).iter().filter(|r| r.starts_with("staged")).count(), 1);
        let shown = diff(&dir, "unstaged", "a.txt", None).unwrap();
        assert_eq!((&shown["old"], &shown["new"]), (&json!("one\n"), &json!("two\n")));
        assert_eq!(diff(&dir, "staged", "[a].txt", None).unwrap()["new"], "x\n");
        commit(&dir, "-title\n\n\"body\"").unwrap();
        assert_eq!(line(&dir, &["log", "-1", "--format=%B"]).unwrap(), "-title\n\n\"body\"");
        assert!(list(&dir).contains(&"unstaged M a.txt".to_string()), "only what was staged is committed");
        assert!(commit(&dir, "nothing").is_err());

        run(&dir, &["mv", "[a].txt", "new name"]);
        assert!(list(&dir).contains(&"staged R [a].txt > new name".to_string()));
        stage(&dir, &["new name".into(), "[a].txt".into()], false).unwrap();
        assert!(!list(&dir).iter().any(|r| r.starts_with("staged")));
        assert!(stage(&dir, &["../x".into()], true).is_err());
        fs::write(dir.join("bin"), [0, 1]).unwrap();
        assert!(diff(&dir, "untracked", "bin", None).unwrap()["notice"].is_string());
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn discards_only_what_it_says() {
        let (home, dir) = repo();
        let binned = std::cell::RefCell::new(vec![]);
        let bin = |p: &Path| Ok(binned.borrow_mut().push(p.to_path_buf()));
        fs::write(dir.join("a.txt"), "two\n").unwrap();
        fs::write(dir.join("new"), "x").unwrap();
        assert!(discard(&dir, "a.txt", true, bin).is_err(), "a tracked file is never binned");
        assert!(discard(&dir, "new", false, bin).is_err());
        discard(&dir, "new", true, bin).unwrap();
        assert_eq!(*binned.borrow(), [dir.join("new")]);
        discard(&dir, "a.txt", false, bin).unwrap();
        assert_eq!(fs::read_to_string(dir.join("a.txt")).unwrap(), "one\n");
        run(&dir, &["add", "-N", "new"]);
        assert!(discard(&dir, "new", false, bin).is_err(), "it would be emptied");
        assert_eq!(fs::read_to_string(dir.join("new")).unwrap(), "x");
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn lists_adds_and_removes_worktrees() {
        let (home, dir) = repo();
        assert!(state(&home, &home).is_null());
        assert_eq!(changes(&home, false).unwrap()["note"], "Not a git repository.");
        assert!(add_worktree(&dir, "-x").is_err());
        let path = add_worktree(&dir, "feat/one").unwrap();
        assert!(Path::new(&path).ends_with(Path::new("repo.worktrees").join("feat-one")));
        let s = state(Path::new(&path), &dir);
        assert_eq!(s["branch"], "feat/one");
        assert_eq!(s["branches"], json!(["feat/one", "main"]));
        let w = s["worktrees"].as_array().unwrap();
        assert_eq!((&w[0]["branch"], &w[0]["own"], &w[1]["current"], &w[1]["own"]), (&json!("main"), &json!(true), &json!(true), &json!(false)));
        let listed = text(&w[1], "path").to_string();
        fs::write(Path::new(&listed).join("left"), "x").unwrap();
        assert!(remove_worktree(&dir, &listed).is_err(), "git refuses untracked files");
        fs::remove_file(Path::new(&listed).join("left")).unwrap();
        assert!(remove_worktree(&dir, text(&w[0], "path")).is_err());
        remove_worktree(&dir, &listed).unwrap();
        assert_eq!(state(&dir, &dir)["worktrees"].as_array().unwrap().len(), 1);

        switch(&dir, "other", true).unwrap();
        fs::write(dir.join("a.txt"), "two\n").unwrap();
        assert!(switch(&dir, "main", false).unwrap_err().contains("uncommitted"));
        fs::remove_dir_all(home).unwrap();
    }

    fn hunk(dir: &Path, group: &str, path: &str, i: usize, revert: bool) -> Result<(), String> {
        let seen = diff(dir, group, path, None).unwrap();
        apply_hunk(dir, group, path, i, revert, (text(&seen, "old"), text(&seen, "new")))
    }

    #[test]
    fn stages_unstages_and_reverts_one_hunk() {
        // LF, CRLF kept by git, CRLF that git converts, and no newline at the end; from a folder inside the repository.
        for (eol, autocrlf, last) in [("\n", "false", "\n"), ("\r\n", "false", "\r\n"), ("\r\n", "true", "\r\n"), ("\n", "false", "")] {
            let (home, top) = repo();
            run(&top, &["config", "core.autocrlf", autocrlf]);
            run(&top, &["config", "diff.noprefix", "true"]);
            let dir = top.join("sub");
            fs::create_dir(&dir).unwrap();
            let file = |first: &str, end: &str| {
                let mut rows: Vec<String> = (1..=20).map(|i| i.to_string()).collect();
                (rows[0], rows[19]) = (first.into(), end.into());
                rows.join(eol) + last
            };
            fs::write(dir.join("f"), file("1", "20")).unwrap();
            run(&top, &["add", "-A"]);
            run(&top, &["commit", "-qm", "f"]);
            fs::write(dir.join("f"), file("first", "end")).unwrap();
            let staged = |want: &str| assert_eq!(diff(&dir, "staged", "f", None).unwrap()["new"], want.replace("\r\n", "\n"), "{eol:?} {autocrlf} {last:?}");
            assert_eq!(diff(&dir, "unstaged", "f", None).unwrap()["hunks"].as_array().unwrap().len(), 2);
            hunk(&dir, "unstaged", "f", 1, false).unwrap();
            staged(&file("1", "end"));
            hunk(&dir, "staged", "f", 0, false).unwrap();
            staged(&file("1", "20"));
            assert!(apply_hunk(&dir, "unstaged", "f", 0, true, ("", "")).is_err(), "not the diff that was drawn");
            hunk(&dir, "unstaged", "f", 0, true).unwrap();
            assert_eq!(fs::read(dir.join("f")).unwrap(), file("1", "end").into_bytes(), "{eol:?} {autocrlf} {last:?}");
            fs::remove_dir_all(home).unwrap();
        }
    }

    #[test]
    fn compares_with_the_branch_point_and_publishes() {
        let (home, dir) = repo();
        let bare = home.join("bare.git");
        fs::create_dir(&bare).unwrap();
        run(&bare, &["init", "-q", "--bare"]);
        run(&dir, &["remote", "add", "elsewhere", bare.to_str().unwrap()]);
        switch(&dir, "work", true).unwrap();
        fs::write(dir.join("a.txt"), "one\ntwo\n").unwrap();
        run(&dir, &["commit", "-qam", "two"]);
        fs::write(dir.join("new"), "x\ny").unwrap();

        let since = changes(&dir, true).unwrap();
        assert_eq!(since["base"], "main");
        assert_eq!(since["changes"], json!([{ "group": "branch", "path": "a.txt", "letter": "M", "old": null, "added": 1, "removed": 0 }]));
        assert_eq!(diff(&dir, "branch", "a.txt", None).unwrap()["old"], "one\n");

        let all = changes(&dir, false).unwrap();
        assert_eq!((&all["publish"], &all["changes"][0]["added"]), (&json!("elsewhere"), &json!(2)));
        sync(&dir, "push").unwrap();
        assert_eq!(line(&bare, &["log", "-1", "--format=%s", "work"]).unwrap(), "two");
        let all = changes(&dir, false).unwrap();
        assert!(all["publish"].is_null() && all["upstream"] == true);
        sync(&dir, "push").unwrap();
        fs::remove_dir_all(home).unwrap();
    }
}
