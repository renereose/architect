//! What a paired device may do that the owner gave only some folders of this PC. Everything is refused but what is
//! listed here, and what is listed is held to those folders: the projects in them with their boards, their files, and
//! git without the network.
//!
//! No terminals, no Claude, no web servers and no scans: a terminal can do whatever the owner's account can, whichever
//! folder it opens in. For the same reason nothing here may write into a `.git`: git runs programs its config names.

use crate::board::text;
use crate::{Shared, far, with};
use serde_json::{Value, json};
use std::path::{Component, Path, PathBuf};

const REFUSED: &str = "The owner of this PC shares only some folders with this device, and that is not part of it.";

/// A folder as it is written, and as it really is.
struct Root(PathBuf, PathBuf);

fn root(p: PathBuf) -> Option<Root> {
    p.canonicalize().ok().map(|real| Root(p, real))
}

/// Whether a project is in one of the folders. One that can't be found is not.
pub fn sees(folders: &[String], project: &Value) -> bool {
    let Ok(p) = Path::new(text(project, "path")).canonicalize() else { return false };
    folders.iter().any(|f| Path::new(f).canonicalize().is_ok_and(|f| p.starts_with(f)))
}

/// The folders, and the projects in them with the worktree each one has chosen: only the owner can choose that.
fn roots(store: &Shared, folders: &[String]) -> Result<Vec<Root>, String> {
    let mut all: Vec<Root> = folders.iter().filter_map(|f| root(f.into())).collect();
    with(store, |s| {
        for p in s.projects().iter().filter(|p| sees(folders, p)) {
            all.extend([Path::new(text(p, "path")).into(), crate::folder(p)].into_iter().filter_map(root));
        }
        Ok(())
    })?;
    Ok(all)
}

/// Whether a path has a `.git` in it, also in the other ways Windows lets one write it.
fn in_git(p: &Path) -> bool {
    p.components().any(|c| c.as_os_str().to_string_lossy().trim_end_matches(['.', ' ']).eq_ignore_ascii_case(".git"))
}

/// Compared as text first, so that a path elsewhere, such as one of a server on the network, is not even looked at.
fn starts_with(p: &Path, root: &Path) -> bool {
    let mut parts = p.components();
    root.components().all(|r| {
        let (r, p) = (r.as_os_str().to_string_lossy(), parts.next().map(|p| p.as_os_str().to_string_lossy()));
        p.is_some_and(|p| if cfg!(windows) { p.to_lowercase() == r.to_lowercase() } else { p == r })
    })
}

/// Whether a whole path is in one of the folders, also after following links.
fn within(roots: &[Root], p: &Path) -> bool {
    let plain = p.is_absolute() && p.components().all(|c| match c {
        Component::Normal(name) => !name.to_string_lossy().contains(':') || cfg!(unix), // "file:stream" is another file
        c => matches!(c, Component::Prefix(_) | Component::RootDir),
    });
    if !plain || !roots.iter().any(|r| starts_with(p, &r.0)) {
        return false;
    }
    // One that is not there yet: the nearest folder that is decides. A link that leads nowhere is refused.
    let Some(real) = p.ancestors().find(|a| a.symlink_metadata().is_ok()).and_then(|a| a.canonicalize().ok()) else { return false };
    roots.iter().any(|r| real.starts_with(&r.1))
}

/// A path in one of the folders that is not in a `.git`.
fn is_file(roots: &[Root], p: &Path) -> bool {
    within(roots, p) && !in_git(p) && !p.ancestors().find_map(|a| a.canonicalize().ok()).is_some_and(|real| in_git(&real))
}

/// `name` in `folder`, both from the device.
fn is_file_in(roots: &[Root], folder: &Path, name: &str) -> bool {
    let name = Path::new(name);
    !name.as_os_str().is_empty() && name.components().all(|c| matches!(c, Component::Normal(_))) && is_file(roots, &folder.join(name))
}

/// The repository a folder belongs to has to be shared as a whole: its history holds all of its files.
fn repository(roots: &[Root], folder: &Path) -> Result<(), String> {
    for a in folder.ancestors() {
        if a.join(".git").symlink_metadata().is_ok() {
            return if within(roots, a) { Ok(()) } else { Err("The project is part of a larger repository, which is not shared with this device.".into()) };
        }
        // A folder that looks like a repository without being named .git, which a device could have made.
        if a.join("HEAD").exists() && a.join("objects").exists() {
            return Err(REFUSED.into());
        }
    }
    Ok(()) // git says itself that there is none
}

/// A branch or a commit: no option, and nothing git reads as more than a name.
fn is_name(s: &str) -> bool {
    !s.is_empty() && !s.starts_with('-') && !s.contains("..") && !s.contains(|c: char| c.is_whitespace() || c.is_control() || "~^:?*[\\{".contains(c))
}

/// git's arguments made safe, or None for what a device with some folders may not ask. These are the calls of the Mac's
/// Git.swift, CodeFiles.swift and CodeChanges.swift.
fn git(roots: &[Root], folder: &Path, args: &[&str]) -> Option<Vec<String>> {
    let cut = args.iter().position(|a| *a == "--");
    let (head, paths) = cut.map_or((args, &[][..]), |i| (&args[..i], &args[i + 1..]));
    // Also for `diff`, which compares any two files when they are not in the repository.
    let is_path = |p: &&str| if Path::new(p).is_absolute() || p.contains(':') && cfg!(windows) { is_file(roots, &far::path(p)) } else { is_file_in(roots, folder, p) };
    if !paths.iter().all(is_path) {
        return None;
    }
    let only = |rest: &[&str], known: &[&str]| rest.iter().all(|a| known.contains(a));
    let mut safe = vec![];
    let ok = match head {
        ["rev-parse", rest @ ..] => only(rest, &["--git-dir", "--show-prefix", "--verify", "-q", "--short", "HEAD", "--path-format=absolute", "--git-common-dir"]),
        ["log", n, "--format=%h%x1f%an%x1f%cr%x1f%s"] => n.strip_prefix('-').is_some_and(|n| n.parse::<u16>().is_ok()),
        ["rev-list", "--left-right", "--count", "@{upstream}...HEAD"] => true,
        ["diff", rest @ ..] => {
            safe = vec!["--no-ext-diff", "--no-textconv"];
            let known = ["-U0", "-U3", "--no-color", "--no-ext-diff", "--relative", "-z", "-M", "--name-status", "--numstat", "--cached"];
            rest.iter().all(|a| known.contains(a) || is_name(a) && (*a == "HEAD" || a.len() >= 7 && a.chars().all(|c| c.is_ascii_hexdigit())))
        }
        ["show", object] => {
            safe = vec!["--no-ext-diff", "--no-textconv"];
            object.split_once(':').is_some_and(|(rev, _)| rev.is_empty() || is_name(rev))
        }
        ["status", rest @ ..] => only(rest, &["--porcelain", "-z", "-uall", "--untracked-files=no"]),
        ["branch", "--show-current" | "--format=%(refname:short)"] | ["worktree", "list", "--porcelain"] => true,
        ["merge-base", "HEAD", name] | ["switch", name] => is_name(name),
        ["show-ref", "--verify", "--quiet", name] => is_name(name),
        ["checkout"] | ["checkout", "HEAD"] | ["reset", "-q", "HEAD"] | ["add", "-A"] | ["rm", "--cached", "-r", "-q", "--ignore-unmatch"] => cut.is_some() && !paths.is_empty(),
        ["apply", rest @ ..] => only(rest, &["--cached", "-R"]),
        ["commit", "-q", "-F", "-"] => true,
        _ => false,
    };
    if !ok {
        return None;
    }
    // Hooks are programs, and may be files of the project.
    let mut all = vec!["-c", "core.hooksPath=/dev/null", "-c", "safe.bareRepository=explicit", "--literal-pathspecs", head[0]];
    all.extend(safe);
    all.extend(&head[1..]);
    if cut.is_some() {
        all.push("--");
        all.extend(paths);
    }
    Some(all.into_iter().map(String::from).collect())
}

/// Whether a device that has `folders` may run a command with these arguments; changes them to what is safe.
pub fn allow(store: &Shared, folders: &[String], cmd: &str, args: &mut Value) -> Result<(), String> {
    let refused = || Err(REFUSED.to_string());
    let word = |key: &str| args[key].as_str().unwrap_or_default().to_string();
    match cmd {
        "plugin:app|version" => Ok(()),
        "far_projects" => {
            args["only"] = json!(folders);
            Ok(())
        }
        "architecture" => {
            let id = word("id");
            if with(store, |s| s.project(&id).map(|p| sees(folders, p)))? { Ok(()) } else { refused() }
        }
        "far_stat" => {
            let roots = roots(store, folders)?;
            for p in args["paths"].as_array_mut().into_iter().flatten() {
                if !p.as_str().is_some_and(|p| within(&roots, &far::path(p))) {
                    *p = json!(""); // as one that is not there
                }
            }
            Ok(())
        }
        "far_git" => {
            let (roots, folder) = (roots(store, folders)?, far::path(&word("folder")));
            let asked: Option<Vec<&str>> = args["args"].as_array().and_then(|a| a.iter().map(Value::as_str).collect());
            if !is_file(&roots, &folder) {
                return refused();
            }
            repository(&roots, &folder)?;
            // A patch that makes a link, which could lead out of the folder between a look at it and its use.
            let input = args["input"].as_str().unwrap_or_default();
            if asked.as_ref().is_some_and(|a| a.first() == Some(&"apply")) && input.lines().any(|l| !l.starts_with(['+', '-', ' ']) && l.trim_end().ends_with(" 120000")) {
                return refused();
            }
            let Some(safe) = asked.and_then(|a| git(&roots, &folder, &a)) else { return refused() };
            args["args"] = json!(safe);
            Ok(())
        }
        "code_list" | "code_files" | "code_search" | "code_read" | "code_save" | "code_create" | "code_rename" | "code_delete" => {
            let (roots, project) = (roots(store, folders)?, word("project"));
            let Some(folder) = project.strip_prefix("folder:").map(far::path).filter(|f| is_file(&roots, f)) else { return refused() };
            let good = match cmd {
                "code_list" => word("dir").is_empty(),
                "code_files" | "code_search" => true,
                "code_rename" => is_file_in(&roots, &folder, &word("path")) && is_file_in(&roots, &folder, &word("name")),
                // Not the shared folder itself.
                "code_delete" => is_file_in(&roots, &folder, &word("path")) && !roots.iter().any(|r| folder.join(word("path")).canonicalize().is_ok_and(|p| r.1.starts_with(p))),
                _ => is_file_in(&roots, &folder, &word("path")),
            };
            if good { Ok(()) } else { refused() }
        }
        _ => refused(),
    }
}

/// What of a project a device with some folders may change: its board. Not where it is, what starts Claude in it, or
/// which sessions can be resumed.
pub fn may_edit(edit: &Value) -> bool {
    let board = ["tasks", "decisions", "key", "lastNumber", "cycles", "milestones", "cycleSettings", "taskViews", "taskBoard"];
    edit["{"].as_object().is_some_and(|keys| edit.as_object().is_some_and(|e| e.len() == 1) && keys.keys().all(|k| board.contains(&k.as_str())))
}

/// The folders the owner picked, unless one would give everything away after all: who can write into the account's own
/// folder can have programs started at sign-in, and Architect's folder has the key of this PC.
pub fn checked(folders: Option<Vec<String>>, user: &Path, data: &Path) -> Result<Option<Vec<String>>, String> {
    let Some(folders) = folders else { return Ok(None) };
    if folders.is_empty() {
        return Err("Choose at least one folder, or everything.".into());
    }
    let real = |p: &Path| p.canonicalize().unwrap_or(p.into());
    for f in &folders {
        let p = Path::new(f).canonicalize().map_err(|e| format!("{f}: {e}"))?;
        if !p.is_dir() {
            return Err(format!("{f} is not a folder."));
        }
        if real(user).starts_with(&p) || real(data).starts_with(&p) || p.starts_with(real(data)) || in_git(&p) {
            return Err(format!("{f} holds settings of your whole account, so sharing it would share everything. Choose a folder inside it."));
        }
    }
    Ok(Some(folders))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    /// `shared` with the project `app` in it, a repository; `other` beside it with a project and a secret.
    fn pc() -> (PathBuf, Shared, Vec<String>) {
        let top = crate::store::tests::home();
        for d in ["shared/app/src", "shared/app/.git/hooks", "other/.git", "shared-too"] { fs::create_dir_all(top.join(d)).unwrap() }
        for f in ["shared/app/src/a.txt", "shared/app/.git/config", "other/secret", "shared-too/x"] { fs::write(top.join(f), "x").unwrap() }
        let at = |p: &str| top.join(p).to_string_lossy().into_owned();
        let project = |id: &str, path: &str| json!({ "id": id, "name": id, "path": at(path), "tasks": [], "decisions": [] });
        fs::create_dir_all(top.join("home")).unwrap();
        fs::write(top.join("home/projects.json"), json!([project("P", "shared/app"), project("Q", "other")]).to_string()).unwrap();
        let store = crate::store::Store::open(&top.join("home"));
        let folders = vec![at("shared")];
        (top, std::sync::Arc::new(std::sync::Mutex::new(store)), folders)
    }

    #[test]
    fn holds_a_device_to_its_folders() {
        let (top, store, folders) = pc();
        let at = |p: &str| top.join(p).to_string_lossy().replace('\\', "/");
        let ask = |cmd: &str, mut args: Value| allow(&store, &folders, cmd, &mut args).map(|_| args);
        let file = |cmd: &str, folder: &str, path: &str| ask(cmd, json!({ "project": format!("folder:{}", at(folder)), "path": path, "name": path, "dir": "" })).is_ok();

        for cmd in ["code_read", "code_save", "code_create", "code_rename", "code_delete"] {
            assert!(file(cmd, "shared/app/src", "a.txt"), "{cmd}");
            for (folder, path) in [
                ("other", "secret"), ("shared-too", "x"), ("shared/app", "../../other/secret"), ("shared/../other", "secret"), ("shared/app/.git", "config"),
                ("shared/app", ".git/config"), ("shared/app", ".GIT/config"), ("shared/app", ".git./config"), ("shared/app", ".git"), ("shared/app", "/etc/passwd"), ("shared/app", ""),
            ] {
                assert!(!file(cmd, folder, path), "{cmd} {folder} {path}");
            }
        }
        assert!(file("code_create", "shared/app", "new/b.txt") && !file("code_delete", "shared", "app") && file("code_list", "shared", "") && !file("code_list", "", ""));
        assert!(ask("code_read", json!({ "project": "Q", "path": "secret" })).is_err() && ask("code_read", json!({ "project": "P", "path": "src/a.txt" })).is_err());
        assert!(ask("code_list", json!({ "project": format!("folder:{}", at("shared")), "dir": "../other" })).is_err());
        let stat = ask("far_stat", json!({ "paths": [at("shared/app"), at("other/secret"), at("shared/../other"), "//server/share", at("shared/app/.git/config")] })).unwrap();
        assert_eq!(stat["paths"], json!([at("shared/app"), "", "", "", at("shared/app/.git/config")]));
        #[cfg(unix)]
        {
            // Links a repository may bring along, or a patch may make.
            use std::os::unix::fs::symlink;
            symlink(top.join("other"), top.join("shared/app/out")).unwrap();
            symlink(top.join("shared/app/.git"), top.join("shared/app/inner")).unwrap();
            symlink(top.join("shared/app/.git/hooks/new"), top.join("shared/app/hook")).unwrap();
            for path in ["out/secret", "inner/config", "inner/new", "hook"] { assert!(!file("code_save", "shared/app", path), "{path}") }
        }

        for cmd in ["far_terminal", "open_terminal", "write_terminal", "list_terminals", "projects", "add_project", "remove_project", "folders", "agent_runs", "claude_items",
            "runtime", "runtime_logs", "storage_space", "set_connected", "settings", "set_setting", "continue_project", "git_commit", "code_revert", "code_open", "no_such"] {
            assert!(ask(cmd, json!({ "id": "P", "project": "P" })).is_err(), "{cmd}");
        }
        assert!(ask("architecture", json!({ "id": "P" })).is_ok() && ask("architecture", json!({ "id": "Q" })).is_err());
        assert_eq!(ask("far_projects", json!({ "only": null })).unwrap()["only"], json!(folders));
        let _ = fs::remove_dir_all(top);
    }

    #[test]
    fn git_only_as_the_mac_asks() {
        let (top, store, folders) = pc();
        let at = |p: &str| top.join(p).to_string_lossy().replace('\\', "/");
        let ask = |folder: &str, args: &[&str]| allow(&store, &folders, "far_git", &mut json!({ "folder": at(folder), "args": args })).is_ok();
        let file = at("shared/app/src/a.txt");
        for good in [
            &["rev-parse", "--git-dir"][..], &["log", "-5", "--format=%h%x1f%an%x1f%cr%x1f%s"], &["diff", "-U0", "--no-color", "--no-ext-diff", "HEAD", "--", &file],
            &["diff", "--no-ext-diff", "--relative", "-z", "-M", "--numstat", "0123456789abcdef0123456789abcdef01234567"], &["show", "HEAD:./src/a.txt"], &["show", ":./src/a.txt"],
            &["status", "--porcelain", "-z", "-uall"], &["switch", "feature/x"], &["add", "-A", "--", "src/a.txt", "gone.txt"], &["checkout", "HEAD", "--", &file],
            &["apply", "--cached", "-R"], &["commit", "-q", "-F", "-"], &["show-ref", "--verify", "--quiet", "refs/heads/main"],
        ] {
            assert!(ask("shared/app", good) && !ask("other", good), "{good:?}");
        }
        let secret = at("other/secret");
        for bad in [
            &["-c", "alias.x=!calc", "x"][..], &["config", "core.pager", "calc"], &["push"], &["pull"], &["fetch"], &["clone", "x"], &["status", "--porcelain", "--git-dir=/x"],
            &["diff", "--no-index", "--", &file, &secret], &["diff", "--", &file, &secret], &["diff", &secret, &file], &["diff", "--output=x"], &["diff", "--ext-diff"],
            &["show", "--output=x"], &["show", "--ext-diff:x"], &["switch", "--orphan"], &["switch", "-c"], &["checkout", "main"], &["checkout", "--", "../../other/secret"],
            &["add", "-A", "--", ".git/config"], &["add", "-A"], &["add", "-A", "--"], &["apply", "--unsafe-paths"], &["apply", "--directory=../other"], &["commit", "--amend"],
            &["worktree", "add", "x"], &["branch", "-D", "main"], &["log", "-5", "--format=%h", "--output=x"], &["rev-parse", "--sq-quote", "x"], &[], &["--"],
        ] {
            assert!(!ask("shared/app", bad), "{bad:?}");
        }
        let apply = |patch: &str| allow(&store, &folders, "far_git", &mut json!({ "folder": at("shared/app"), "args": ["apply"], "input": patch })).is_ok();
        assert!(apply("diff --git a/x b/x\nindex 1..2 100644\n+ 120000\n") && !apply("diff --git a/x b/x\nnew file mode 120000\n") && !apply("index 1..2 120000\r\n"));
        // A project that is only part of a repository, and a folder dressed up as one.
        fs::create_dir_all(top.join("shared/fake/objects")).unwrap();
        fs::write(top.join("shared/fake/HEAD"), "ref: refs/heads/main").unwrap();
        assert!(!ask("shared/fake", &["status", "--porcelain"]) && !ask("shared/app/.git", &["status", "--porcelain"]));
        fs::create_dir_all(top.join("shared/part")).unwrap();
        fs::create_dir_all(top.join(".git")).unwrap();
        assert!(!ask("shared/part", &["status", "--porcelain"]) && ask("shared/app", &["status", "--porcelain"]));
        let _ = fs::remove_dir_all(top);
    }

    #[test]
    fn what_can_be_shared_and_edited() {
        let (top, _, folders) = pc();
        let (user, data) = (top.join("home"), top.join("home/data"));
        fs::create_dir_all(&data).unwrap();
        let check = |p: &Path| checked(Some(vec![p.to_string_lossy().into()]), &user, &data);
        assert_eq!(checked(None, &user, &data), Ok(None));
        assert_eq!(checked(Some(folders.clone()), &user, &data), Ok(Some(folders)));
        assert!(checked(Some(vec![]), &user, &data).is_err());
        for bad in [&user, &data, &top, &top.join("none"), &top.join("other/secret")] { assert!(check(bad).is_err(), "{bad:?}") }
        assert!(may_edit(&json!({ "{": { "tasks": { "[": {} }, "taskBoard": { "=": {} } } })));
        for bad in [json!({ "{": { "worktree": { "=": "/" } } }), json!({ "=": {} }), json!({ "{": { "tasks": {}, "claudeCommand": { "=": "calc" } } }), json!({ "{": {}, "=": {} }), json!({ "{": { "claudeSessions": {} } })] {
            assert!(!may_edit(&bad), "{bad}");
        }
        let _ = fs::remove_dir_all(top);
    }
}
