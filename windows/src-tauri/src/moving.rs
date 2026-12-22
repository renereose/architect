//! "Continue on PC": a project of a paired Mac goes on here. The code comes through git, from where the Mac pushed it to;
//! the board comes from the Mac. A move, once: a project lives on one computer.

use crate::git::{git, line};
use crate::{Shared, board, text, with};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use tauri::State;

/// What comes along from the Mac's project. Not its folder, nor what only means something there.
const BOARD: [&str; 9] = ["tasks", "decisions", "cycles", "milestones", "cycleSettings", "taskViews", "taskBoard", "key", "lastNumber"];

/// The same repository, whichever way its address is written: "github.com/me/app".
fn repository(remote: &str) -> String {
    let r = remote.trim().trim_end_matches('/').trim_end_matches(".git");
    let r = r.split_once("://").map_or(r.replacen(':', "/", 1), |(_, r)| r.to_string());
    let at = r.split('/').next().and_then(|host| host.rfind('@')).map_or(0, |i| i + 1);
    r[at..].to_lowercase()
}

/// Git runs a program for some addresses, and takes one that starts with a dash for an option.
fn checked<'a>(remote: &'a str, branch: &str) -> Result<&'a str, String> {
    let scheme = remote.split_once("://").map(|(s, _)| s.to_lowercase());
    let fine = match scheme.as_deref() {
        Some(s) => ["https", "ssh", "http", "git"].contains(&s) || (cfg!(test) && s == "file"),
        None => !remote.contains("::") && remote.split_once(':').is_some_and(|(host, _)| host.len() > 1 && !host.contains(['/', '\\'])), // me@host:path
    };
    if !fine || [remote, branch].iter().any(|t| t.starts_with('-') || t.chars().any(char::is_control)) {
        return Err(format!("The PC can't get the project from {remote}."));
    }
    Ok(remote)
}

fn known(projects: &[Value], remote: &str) -> Option<Value> {
    let same = |p: &&Value| line(Path::new(text(p, "path")), &["remote", "get-url", "origin"]).is_ok_and(|r| repository(&r) == repository(remote));
    projects.iter().find(same).cloned()
}

/// The project here with the same repository: its board may have to make room.
#[tauri::command(async)]
pub fn continue_known(store: State<Shared>, remote: String) -> Result<Option<Value>, String> {
    let projects = with(&store, |s| Ok(s.projects().to_vec()))?;
    Ok(known(&projects, &remote).map(|p| json!({ "id": p["id"], "name": p["name"], "tasks": p["tasks"].as_array().map_or(0, Vec::len) })))
}

/// Gets the code, and gives the folder it is in. One that is there already is only brought forward: git refuses what
/// would lose something.
fn fetch(there: Option<&Path>, parent: &str, name: &str, remote: &str, branch: &str) -> Result<PathBuf, String> {
    if let Some(folder) = there {
        git(folder, &["fetch", "--quiet", "origin"], None)?;
        git(folder, &["switch", "--quiet", branch], None)?;
        git(folder, &["merge", "--quiet", "--ff-only", "@{upstream}"], None)?;
        return Ok(folder.to_path_buf());
    }
    let parent = Path::new(parent);
    if !parent.is_absolute() || !parent.is_dir() {
        return Err(format!("{} is not a folder.", parent.display()));
    }
    // A name from the Mac may have what Windows does not take.
    let name: String = name.chars().map(|c| if c.is_control() || "<>:\"/\\|?*".contains(c) { '-' } else { c }).collect();
    let name = name.trim_matches(['.', ' ']);
    let to = parent.join(if name.is_empty() { "project" } else { name });
    if to.exists() {
        return Err(format!("{} is there already.", to.display()));
    }
    git(parent, &["clone", "--quiet", "--branch", branch, "--", remote, &to.to_string_lossy()], None)?;
    Ok(to)
}

/// `board` is the Mac's project, or None to keep the board of the project that is here. Gives the project's id.
#[tauri::command(async)]
pub fn continue_project(store: State<Shared>, parent: String, name: String, remote: String, branch: String, board: Option<Value>) -> Result<String, String> {
    let remote = checked(&remote, &branch)?;
    let projects = with(&store, |s| Ok(s.projects().to_vec()))?;
    let there = known(&projects, remote);
    let folder = fetch(there.as_ref().map(|p| Path::new(text(p, "path"))), &parent, &name, remote, &branch)?;
    with(&store, |s| {
        let id = s.add_project(&folder.to_string_lossy())?;
        if let Some(from) = &board {
            s.edit(&id, "you", |p| take(p, from))?;
        }
        if there.is_none() && !name.trim().is_empty() { s.rename_project(&id, &name)? }
        Ok(id)
    })
}

fn take(p: &mut Value, from: &Value) -> Result<(), String> {
    if !["tasks", "decisions"].iter().all(|k| from[k].as_array().is_some_and(|a| a.iter().all(Value::is_object))) {
        return Err("The Mac sent a board this version can't read.".into());
    }
    for key in BOARD {
        match from.get(key) {
            Some(v) => p[key] = v.clone(),
            None => drop(p.as_object_mut().map(|o| o.remove(key))),
        }
    }
    for task in board::list_mut(p, "tasks") {
        task.as_object_mut().map(|t| t.remove("session")); // a terminal on the Mac
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses() {
        for same in ["https://github.com/Me/App.git", "git@github.com:me/app", "ssh://git@github.com/me/app/", "https://me:token@github.com/me/app"] {
            assert_eq!(repository(same), "github.com/me/app", "{same}");
        }
        for good in ["https://github.com/me/app.git", "git@github.com:me/app.git", "ssh://git@host:22/x"] {
            assert!(checked(good, "main").is_ok(), "{good}");
        }
        for bad in ["ext::sh -c x", "--upload-pack=x", "-x:y", "/home/me/app", "C:\\app", "ext://x", "a\nb:c"] {
            assert!(checked(bad, "main").is_err(), "{bad}");
        }
        assert!(checked("git@github.com:me/app.git", "--orphan").is_err());
    }

    #[test]
    fn code_and_board_come_along() {
        let home = crate::store::tests::home();
        let (origin, parent) = (home.join("origin"), home.join("code"));
        [&origin, &parent].map(|d| std::fs::create_dir_all(d).unwrap());
        let run = |args: &[&str]| git(&origin, args, None).unwrap();
        run(&["init", "-q", "-b", "work"]);
        let commit = |text: &str| {
            std::fs::write(origin.join("a.txt"), text).unwrap();
            run(&["add", "."]);
            run(&["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "-qm", text]);
        };
        commit("one");
        let remote = format!("file://{}", origin.display());
        let folder = fetch(None, parent.to_str().unwrap(), "My: app.", &remote, "work").unwrap();
        assert_eq!(folder, parent.join("My- app"));
        assert!(fetch(None, parent.to_str().unwrap(), "My: app.", &remote, "work").unwrap_err().contains("there already"));
        let here = [json!({ "path": home.to_str() }), json!({ "id": "H", "path": folder.to_str() })];
        assert_eq!(known(&here, &remote).unwrap()["id"], "H");

        commit("two");
        fetch(Some(&folder), "", "", &remote, "work").unwrap();
        assert_eq!(std::fs::read_to_string(folder.join("a.txt")).unwrap(), "two");

        let mut p = json!({ "id": "H", "name": "App", "path": "x", "tasks": [{ "id": "old" }], "decisions": [], "cycles": [1] });
        let from = json!({ "id": "M", "name": "Mac", "path": "/Users/x", "worktree": "/w", "key": "APP", "lastNumber": 7, "decisions": [],
            "tasks": [{ "id": "T", "title": "One", "number": 7, "session": { "terminal": "x" } }] });
        take(&mut p, &from).unwrap();
        assert_eq!(p, json!({ "id": "H", "name": "App", "path": "x", "key": "APP", "lastNumber": 7, "decisions": [], "tasks": [{ "id": "T", "title": "One", "number": 7 }] }));
        assert!(take(&mut p, &json!({ "tasks": 1 })).is_err());
        std::fs::remove_dir_all(home).unwrap();
    }
}
