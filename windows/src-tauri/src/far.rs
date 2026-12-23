//! What a paired Mac asks for its own tabs, beside the commands the window uses (remote.rs calls both the same way). The
//! Mac shows this PC's projects as it shows its own, so it wants them whole, git's words as they are, and terminals by
//! ids it picks. A folder is given as "folder:C:/code/app" where the window gives a project's id (`crate::folder_of`).
//!
//! The Mac changes a project on its own copy and sends what is different, an edit:
//! - `{"=": value}` puts a value, `{"-": true}` takes the key away;
//! - `{"{": {key: edit}}` changes keys of an object;
//! - `{"[": {"remove": [id], "set": {id: edit}, "add": [item], "order": [id]}}` changes a list of things with ids; what
//!   is not in "order" comes last;
//! - `{"+": [item]}` adds to the end of a list.
//!
//! So what an agent changes here at the same time stays, unless it is the very same field.

use crate::board::{self, list, text};
use crate::{Shared, git, terminals, with};
use serde_json::{Map, Value, json};
use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::SystemTime;
use tauri::ipc::{Channel, InvokeResponseBody};
use tauri::{AppHandle, Emitter, State};

/// The Mac writes paths with forward slashes.
pub fn path(from_mac: &str) -> PathBuf {
    if cfg!(windows) { from_mac.replace('/', "\\").into() } else { from_mac.into() }
}

/// Changes a value by an edit; None takes it away.
fn edited(old: Option<Value>, edit: &Value) -> Result<Option<Value>, String> {
    let (kind, with) = edit.as_object().filter(|o| o.len() == 1).and_then(|o| o.iter().next()).ok_or("The Mac sent a change this version can't read.")?;
    match (kind.as_str(), with) {
        ("=", v) => Ok(Some(v.clone())),
        ("-", _) => Ok(None),
        ("{", Value::Object(keys)) => {
            let mut o = match old { Some(Value::Object(o)) => o, _ => Map::new() };
            for (key, edit) in keys {
                let old = o.remove(key);
                if let Some(new) = edited(old, edit)? { o.insert(key.clone(), new); }
            }
            Ok(Some(o.into()))
        }
        ("+", Value::Array(more)) => {
            let mut all = match old { Some(Value::Array(a)) => a, _ => vec![] };
            all.extend(more.iter().cloned());
            Ok(Some(all.into()))
        }
        ("[", by) => {
            let mut all = match old { Some(Value::Array(a)) => a, _ => vec![] };
            all.retain(|v| !list(by, "remove").contains(&v["id"]));
            for (id, edit) in by["set"].as_object().into_iter().flatten() {
                // One that was deleted here meanwhile stays deleted.
                if let Some(v) = all.iter_mut().find(|v| v["id"] == id.as_str()) {
                    *v = edited(Some(v.take()), edit)?.unwrap_or_default();
                }
            }
            for new in list(by, "add") {
                if !all.iter().any(|v| v["id"] == new["id"]) { all.push(new.clone()) }
            }
            let order = list(by, "order");
            if !order.is_empty() { all.sort_by_key(|v| order.iter().position(|id| *id == v["id"]).unwrap_or(usize::MAX)) }
            Ok(Some(all.into()))
        }
        _ => Err("The Mac sent a change this version can't read.".into()),
    }
}

/// An agent here and the owner on the Mac may have given two new tasks the same number: the Mac's gets the next one.
fn renumber(project: &mut Value, edit: &Value) {
    for new in list(&edit["{"]["tasks"]["["], "add") {
        let same = list(project, "tasks").iter().filter(|t| t["number"] == new["number"]).count();
        if same > 1 && let Some(t) = board::list_mut(project, "tasks").iter_mut().find(|t| t["id"] == new["id"]) {
            board::set(t, "number", None);
        }
    }
}

fn change(project: &Value, edit: &Value) -> Result<Value, String> {
    let mut new = edited(Some(project.clone()), edit)?.unwrap_or_default();
    let whole = new["id"] == project["id"] && new["path"] == project["path"] && !text(&new, "name").is_empty()
        && ["tasks", "decisions"].iter().all(|k| new[k].as_array().is_some_and(|a| a.iter().all(|t| t["id"].is_string() && t["title"].is_string())));
    if !whole {
        return Err("The Mac sent a change that would damage the project.".into());
    }
    renumber(&mut new, edit);
    board::normalize(&mut new);
    Ok(new)
}

fn hash(v: &Value) -> String {
    let mut h = DefaultHasher::new();
    v.to_string().hash(&mut h);
    format!("{:x}", h.finish())
}

/// Takes the Mac's edits, by project id, and answers with the projects that are not as it `have`s them (their hashes by
/// id). `order` puts the projects in a new order. `roll`: ends cycles whose last day has passed, first. `only` comes from
/// access.rs, for a device that has some folders: it gets the projects in them, and changes only their boards.
#[tauri::command(async)]
pub fn far_projects(store: State<Shared>, have: Map<String, Value>, edits: Map<String, Value>, order: Option<Vec<String>>, roll: bool, only: Option<Vec<String>>) -> Result<Value, String> {
    let shown = |p: &Value| only.as_ref().is_none_or(|folders| crate::access::sees(folders, p));
    with(&store, |s| {
        if roll {
            for id in s.projects().iter().filter(|p| shown(p)).map(|p| text(p, "id").to_string()).collect::<Vec<_>>() {
                s.edit(&id, "cycles", |p| Ok(board::apply_cycles(p, chrono::Utc::now(), &chrono::Local)))?;
            }
        }
        for (id, edit) in &edits {
            if let Ok(p) = s.project(id) {
                if only.is_some() && !(shown(p) && crate::access::may_edit(edit)) {
                    return Err("The owner of this PC lets this device change only the board of this project.".into());
                }
                let new = change(p, edit)?;
                s.put(new)?;
            }
        }
        if let Some(order) = order.filter(|_| only.is_none()) { s.order(&order)? }
        let all: Vec<&Value> = s.projects().iter().filter(|p| shown(p)).collect();
        let hashes: Map<String, Value> = all.iter().map(|p| (text(p, "id").into(), hash(p).into())).collect();
        let new: Vec<&&Value> = all.iter().filter(|p| have.get(text(p, "id")) != hashes.get(text(p, "id"))).collect();
        let order: Vec<&Value> = all.iter().map(|p| &p["id"]).collect();
        Ok(json!({ "order": order, "projects": new, "hashes": hashes, "limited": only.is_some() }))
    })
}

/// git as the Mac asks for it. `out` is not text when it holds what is not UTF-8, which only a file's contents can.
#[tauri::command(async)]
pub fn far_git(folder: String, args: Vec<String>, input: Option<String>) -> Result<Value, String> {
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let o = git::run(&path(&folder), &args, input.as_deref().map(str::as_bytes))?;
    let binary = std::str::from_utf8(&o.stdout).is_err();
    Ok(json!({ "code": o.status.code().unwrap_or(-1), "out": String::from_utf8_lossy(&o.stdout), "err": String::from_utf8_lossy(&o.stderr), "binary": binary }))
}

/// For each path whether it is a folder, its size and when it changed (milliseconds); null when it is not there.
#[tauri::command(async)]
pub fn far_stat(paths: Vec<String>) -> Vec<Value> {
    let one = |p: &String| {
        let m = std::fs::metadata(path(p)).ok()?;
        let at = m.modified().ok()?.duration_since(SystemTime::UNIX_EPOCH).ok()?.as_millis() as u64;
        Some(json!({ "dir": m.is_dir(), "size": m.len(), "at": at }))
    };
    paths.iter().map(|p| one(p).unwrap_or_default()).collect()
}

/// Shows the terminal with this id; one that does not run is opened in `folder`, with `claude` started on these
/// arguments if they are given. Without a folder it is not. `connect`: Claude is to know the project's board, so a
/// project that is not connected to Claude Code is first.
#[tauri::command(async)]
#[allow(clippy::too_many_arguments)]
pub fn far_terminal(
    app: AppHandle, store: State<Shared>, all: State<terminals::Terminals>, id: String, project: String, name: String, folder: Option<String>,
    claude: Option<Vec<String>>, connect: bool, cols: u16, rows: u16, output: Channel<InvokeResponseBody>,
) -> Result<(), String> {
    uuid::Uuid::try_parse(&id).map_err(|_| "That is not the id of a terminal.")?;
    let (channel, print, ended) = crate::to_window(&app, &id, output);
    if list(&json!({ "all": all.list()? }), "all").iter().any(|t| t["id"] == id.as_str()) {
        return all.attach(&id, (cols, rows), channel, print, ended);
    }
    let folder = folder.map(|f| path(&f)).ok_or("That terminal has ended.")?;
    let own = with(&store, |s| s.project(&project).map(crate::folder))?;
    let folder = if folder.is_dir() { folder } else { own };
    if claude.is_some() && connect {
        static ONE: Mutex<()> = Mutex::new(()); // several may start at once
        let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
        if !crate::connect::is_connected(&folder, &crate::exe()?) { crate::connect::connect(&folder, &crate::exe()?)? }
    }
    let run = claude.map(|args| crate::connect::find_claude().map(|c| (c, args))).transpose()?;
    let new = terminals::New {
        id: &id, project: &project, name: &name, task: None, folder: &folder,
        run: run.as_ref().map(|(claude, args)| (claude.as_path(), args.as_slice())), size: (cols, rows),
    };
    all.open(new, channel, print, ended)?;
    let _ = app.emit("terminals", ());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edits_keep_what_an_agent_did() {
        let project = json!({
            "id": "P", "name": "One", "path": "/one", "key": "ONE", "lastNumber": 3, "newer": 1, "decisions": [],
            "tasks": [
                { "id": "A", "title": "a", "status": "ready", "createdAt": "x", "number": 1, "newer": true, "activity": [1] },
                { "id": "B", "title": "b", "status": "ready", "createdAt": "x", "number": 2 },
                { "id": "C", "title": "an agent's", "status": "inbox", "createdAt": "x", "number": 3 },
            ],
        });
        // The Mac knew A and B, renamed A with a comment, deleted B, and added D, which it also called number 3.
        let edit = json!({ "{": { "worktree": { "=": "/w" }, "tasks": { "[": {
            "remove": ["B"], "set": { "A": { "{": { "title": { "=": "aa" }, "activity": { "+": [2] } } }, "gone": { "{": {} } },
            "add": [{ "id": "D", "title": "d", "status": "ready", "createdAt": "x", "number": 3 }], "order": ["D", "A"],
        } } } });
        let new = change(&project, &edit).unwrap();
        let tasks: Vec<_> = list(&new, "tasks").iter().map(|t| (text(t, "id"), t["number"].as_u64().unwrap())).collect();
        assert_eq!(tasks, [("D", 4), ("A", 1), ("C", 3)]);
        assert_eq!(new["tasks"][1], json!({ "id": "A", "title": "aa", "status": "ready", "createdAt": "x", "number": 1, "newer": true, "activity": [1, 2] }));
        assert_eq!((&new["worktree"], &new["newer"], &new["lastNumber"]), (&json!("/w"), &json!(1), &json!(4)));
        assert_eq!(edited(Some(json!({ "a": 1, "b": 2 })), &json!({ "{": { "a": { "-": true } } })).unwrap(), Some(json!({ "b": 2 })));

        for bad in [json!({ "{": { "path": { "=": "/x" } } }), json!({ "=": {} }), json!({ "{": { "tasks": { "-": true } } }), json!({ "?": 1 }), json!([]), json!({ "{": { "tasks": { "+": [{ "id": "E" }] } } })] {
            assert!(change(&project, &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn stats() {
        let home = crate::store::tests::home();
        std::fs::write(home.join("a"), "abc").unwrap();
        let said = far_stat(vec![home.to_string_lossy().into(), home.join("a").to_string_lossy().into(), home.join("b").to_string_lossy().into()]);
        assert!(said[0]["dir"] == true && said[1]["size"] == 3 && said[2].is_null());
        std::fs::remove_dir_all(home).unwrap();
    }
}
