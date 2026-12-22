//! The rules of the task board, as the Mac app has them (Tasks/TaskRules.swift and Tasks/TaskHistory.swift), on a
//! project's JSON. ponytail: dated cycles are not ended or made here, only the Mac app does that.

use chrono::{DateTime, SecondsFormat, Utc};
use serde_json::{Map, Value, json};
use std::collections::HashMap;

pub const STATUSES: [(&str, &str); 7] = [
    ("inbox", "From agents"),
    ("backlog", "Backlog"),
    ("ready", "Ready"),
    ("dev", "In dev"),
    ("review", "Review"),
    ("done", "Done"),
    ("canceled", "Canceled"),
];
pub const PRIORITIES: [&str; 5] = ["none", "low", "medium", "high", "urgent"];
/// The assignee that is the owner; "" is plain Claude, "/work" a command, any other name an agent.
pub const ME: &str = "@me";
const ACTIVITY_CAP: usize = 200;

pub fn now() -> String {
    Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn new_id() -> String {
    uuid::Uuid::new_v4().to_string().to_uppercase()
}

/// A string field, "" when it is missing.
pub fn text<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap_or_default()
}

pub fn list<'a>(v: &'a Value, key: &str) -> &'a [Value] {
    v[key].as_array().map_or(&[], Vec::as_slice)
}

pub fn list_mut<'a>(v: &'a mut Value, key: &str) -> &'a mut Vec<Value> {
    if !v[key].is_array() {
        v[key] = json!([]);
    }
    v[key].as_array_mut().unwrap()
}

/// Sets a field, or takes it out for None: the Mac app leaves out what has no value.
pub fn set(v: &mut Value, key: &str, to: Option<Value>) {
    match to {
        Some(to) => v[key] = to,
        None => {
            v.as_object_mut().map(|o| o.remove(key));
        }
    }
}

pub fn status_title(status: &str) -> &str {
    STATUSES.iter().find(|s| s.0 == status).map_or(status, |s| s.1)
}

pub fn closed(task: &Value) -> bool {
    matches!(text(task, "status"), "done" | "canceled")
}

pub fn find<'a>(items: &'a [Value], id: &str) -> Option<&'a Value> {
    items.iter().find(|t| t["id"] == id)
}

pub fn task_mut<'a>(project: &'a mut Value, id: &str) -> Result<&'a mut Value, String> {
    list_mut(project, "tasks").iter_mut().find(|t| t["id"] == id).ok_or("That task is gone.".into())
}

/// "ARC-12"
pub fn reference(project: &Value, task: &Value) -> String {
    format!("{}-{}", text(project, "key"), task["number"].as_u64().unwrap_or_default())
}

fn reference_of(project: &Value, id: &str) -> String {
    find(list(project, "tasks"), id).map_or("a deleted task".into(), |t| reference(project, t))
}

/// The first three letters of the name. ponytail: an accented letter is left out, where the Mac app drops the accent.
fn default_key(name: &str) -> String {
    let key: String = name.chars().filter(char::is_ascii_alphabetic).take(3).collect();
    if key.len() < 2 { "TSK".into() } else { key.to_uppercase() }
}

/// Fills in what every task needs here (an old file may only hold titles), and numbers the ones without a number.
/// Numbers count on from the highest ever given, so a deleted task's number never comes back.
fn normalize(project: &mut Value) {
    if text(project, "key").is_empty() {
        project["key"] = default_key(text(project, "name")).into();
    }
    let highest = list(project, "tasks").iter().filter_map(|t| t["number"].as_u64()).max().unwrap_or(0);
    let mut last = highest.max(project["lastNumber"].as_u64().unwrap_or(0));
    for t in list_mut(project, "tasks") {
        if !t["id"].is_string() {
            t["id"] = new_id().into();
        }
        if !t["status"].is_string() {
            t["status"] = "ready".into();
        }
        if !t["createdAt"].is_string() {
            t["createdAt"] = now().into();
        }
        if !t["number"].is_u64() {
            last += 1;
            t["number"] = last.into();
        }
        if text(t, "status") != "dev" {
            set(t, "session", None); // the terminal working on a task is shown only while it is in dev
        }
    }
    project["lastNumber"] = last.into();
}

// MARK: relations and sub-tasks

fn relates(task: &Value, kind: &str, to: &str) -> bool {
    list(task, "relations").iter().any(|r| r["kind"] == kind && r["task"] == to)
}

pub fn blockers<'a>(tasks: &'a [Value], id: &str) -> Vec<&'a Value> {
    tasks.iter().filter(|t| relates(t, "blocks", id)).collect()
}

/// Only direct blockers count, so a loop of them needs no walk.
pub fn open_blockers<'a>(tasks: &'a [Value], id: &str) -> Vec<&'a Value> {
    blockers(tasks, id).into_iter().filter(|t| !closed(t)).collect()
}

/// Every relation of a task from both sides, with how it reads from this one.
pub fn links<'a>(tasks: &'a [Value], id: &str) -> Vec<(&'static str, &'a Value)> {
    let mut out = vec![];
    for r in find(tasks, id).map_or(&[][..], |t| list(t, "relations")) {
        let Some(other) = find(tasks, text(r, "task")) else { continue };
        out.push((match text(r, "kind") { "blocks" => "Blocks", "related" => "Related", _ => "Duplicate of" }, other));
    }
    for other in tasks.iter().filter(|t| t["id"] != id) {
        for r in list(other, "relations").iter().filter(|r| r["task"] == id) {
            out.push((match text(r, "kind") { "blocks" => "Blocked by", "related" => "Related", _ => "Duplicated by" }, other));
        }
    }
    out
}

fn unrelate(tasks: &mut [Value], a: &str, b: &str) {
    for t in tasks {
        let other = if t["id"] == a { b } else if t["id"] == b { a } else { continue };
        list_mut(t, "relations").retain(|r| r["task"] != other);
    }
}

/// Any earlier link between the two goes.
pub fn block(tasks: &mut [Value], id: &str, by: &str) -> Result<(), String> {
    if id == by {
        return Err("A task cannot block itself.".into());
    }
    unrelate(tasks, id, by);
    if let Some(t) = tasks.iter_mut().find(|t| t["id"] == by) {
        list_mut(t, "relations").push(json!({ "kind": "blocks", "task": id }));
    }
    Ok(())
}

pub fn unblock(tasks: &mut [Value], id: &str) {
    let by: Vec<String> = blockers(tasks, id).iter().map(|t| text(t, "id").to_string()).collect();
    by.iter().for_each(|b| unrelate(tasks, id, b));
}

/// A task cannot be its own parent, or a sub-task of one of its own sub-tasks.
pub fn can_set_parent(tasks: &[Value], parent: &str, child: &str) -> bool {
    let mut at = parent;
    for _ in 0..=tasks.len() {
        if at == child {
            return false;
        }
        match find(tasks, at) {
            Some(t) if t["parent"].is_string() => at = text(t, "parent"),
            _ => return true,
        }
    }
    false // a loop that was already in the file
}

// MARK: changes

/// The labels of "a, b, c": trimmed, no empties, no repeats (case aside).
pub fn labels(typed: &str) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for l in typed.split(',').map(str::trim).filter(|l| !l.is_empty()) {
        if !out.iter().any(|o| o.to_lowercase() == l.to_lowercase()) {
            out.push(l.into());
        }
    }
    out
}

pub fn new_task(title: &str, status: &str, source: &str, detail: &str) -> Value {
    let now = now();
    let mut t = json!({
        "id": new_id(), "title": title.trim().chars().take(300).collect::<String>(), "status": status, "source": source,
        "createdAt": now, "updatedAt": now, "priority": "none", "labels": [], "relations": [], "activity": [],
    });
    set(&mut t, "detail", Some(detail.trim()).filter(|d| !d.is_empty()).map(Into::into));
    t
}

/// Changes the given fields of a task: title, detail, status, priority, labels (as typed).
pub fn edit(task: &mut Value, fields: &Map<String, Value>) -> Result<(), String> {
    for (key, value) in fields {
        let value = value.as_str().ok_or("Not text.")?.trim();
        match key.as_str() {
            "title" if value.is_empty() => return Err("A task needs a title.".into()),
            "title" => task["title"] = value.into(),
            "detail" => set(task, "detail", Some(value).filter(|v| !v.is_empty()).map(Into::into)),
            "status" if STATUSES.iter().any(|s| s.0 == value) => task["status"] = value.into(),
            "priority" if PRIORITIES.contains(&value) => task["priority"] = value.into(),
            "labels" => task["labels"] = labels(value).into(),
            _ => return Err(format!("Can't set {key} to \"{value}\".")),
        }
    }
    Ok(())
}

pub fn comment(task: &mut Value, who: &str, comment: &str) {
    let comment: String = comment.trim().chars().take(4000).collect();
    list_mut(task, "activity").push(json!({ "date": now(), "who": who, "what": "commented", "comment": comment }));
}

/// Puts a task in a column, in front of another task or last. The order of `tasks` is the order on the board.
pub fn place(project: &mut Value, id: &str, status: &str, before: Option<&str>) -> Result<(), String> {
    if !STATUSES.iter().any(|s| s.0 == status) {
        return Err(format!("There is no column {status}."));
    }
    task_mut(project, id)?["status"] = status.into();
    if before == Some(id) {
        return Ok(());
    }
    let tasks = list_mut(project, "tasks");
    let from = tasks.iter().position(|t| t["id"] == id).unwrap();
    let task = tasks.remove(from);
    let to = before.and_then(|b| tasks.iter().position(|t| t["id"] == b)).unwrap_or(tasks.len());
    tasks.insert(to, task);
    Ok(())
}

/// Deletes a task and the links to it; its sub-tasks stay, without a parent.
pub fn delete(project: &mut Value, id: &str) {
    let tasks = list_mut(project, "tasks");
    tasks.retain(|t| t["id"] != id);
    for t in tasks {
        if t["parent"] == id {
            set(t, "parent", None);
        }
        if list(t, "relations").iter().any(|r| r["task"] == id) {
            list_mut(t, "relations").retain(|r| r["task"] != id);
        }
    }
}

// MARK: activity

/// Numbers new tasks and writes what changed into their activity, by comparing the project with how it was. `old` is
/// None for a project that was not there before, as on loading.
pub fn record(project: &mut Value, old: Option<&Value>, who: &str) {
    normalize(project);
    let before: HashMap<&str, &Value> = old.map_or(&[][..], |o| list(o, "tasks")).iter().map(|t| (text(t, "id"), t)).collect();
    let mut lines: HashMap<String, Vec<String>> = HashMap::new();
    let mut far: HashMap<String, Vec<String>> = HashMap::new(); // for the other side of a relation
    for t in list(project, "tasks") {
        let id = text(t, "id");
        let Some(o) = before.get(id) else {
            if list(t, "activity").is_empty() {
                lines.insert(id.into(), vec!["created".into()]);
            }
            continue;
        };
        if t == *o {
            continue;
        }
        lines.insert(id.into(), changes(project, o, t));
        let me = reference(project, t);
        for r in added(t, o) {
            far.entry(text(r, "task").into()).or_default().push(match text(r, "kind") {
                "blocks" => format!("marked as blocked by {me}"),
                "related" => format!("related to {me}"),
                _ => format!("marked {me} as a duplicate of this"),
            });
        }
        for r in removed(t, o) {
            far.entry(text(r, "task").into()).or_default().push(format!("removed the link to {me}"));
        }
    }

    let now = now();
    for t in list_mut(project, "tasks") {
        let id = text(t, "id").to_string();
        let (own, other) = (lines.remove(&id), far.remove(&id));
        if own.is_none() && other.is_none() {
            continue;
        }
        let was = before.get(id.as_str());
        if was.is_some() {
            t["updatedAt"] = now.clone().into();
        }
        let source = text(t, "source").to_string();
        let created = text(t, "createdAt").to_string();
        let activity = list_mut(t, "activity");
        // Lines go before entries the change added itself, such as a comment.
        let mut at = was.map_or(0, |o| list(o, "activity").len()).min(activity.len());
        for what in own.into_iter().chain(other).flatten() {
            let new = what == "created";
            let by = if new && who == "you" { source.strip_prefix("From ").unwrap_or("you") } else { who };
            let date = if new { &created } else { &now };
            if at > 0 && at == activity.len() && same_edit(&activity[at - 1], by, &what) {
                activity[at - 1]["date"] = date.clone().into();
                continue;
            }
            activity.insert(at, json!({ "date": date, "who": by, "what": what }));
            at += 1;
        }
        let over = activity.len().saturating_sub(ACTIVITY_CAP);
        activity.drain(..over);
    }
}

/// The same edit by the same one within ten minutes, as when typing in steps.
fn same_edit(last: &Value, who: &str, what: &str) -> bool {
    last["who"] == who && last["what"] == what && last["comment"].is_null()
        && text(last, "date").parse::<DateTime<Utc>>().is_ok_and(|d| (Utc::now() - d).num_seconds() < 600)
}

/// Relations of `t` that `o` did not have.
fn added<'a>(t: &'a Value, o: &'a Value) -> impl Iterator<Item = &'a Value> {
    list(t, "relations").iter().filter(|r| !list(o, "relations").contains(r))
}

/// Relations of `o` to tasks `t` has none to.
fn removed<'a>(t: &'a Value, o: &'a Value) -> impl Iterator<Item = &'a Value> {
    list(o, "relations").iter().filter(|r| !list(t, "relations").iter().any(|n| n["task"] == r["task"]))
}

pub fn assignee_title(assignee: &str) -> String {
    match assignee {
        ME => "You".into(),
        "" => "Claude".into(),
        command if command.starts_with('/') => command.into(),
        agent => format!("{agent} agent"),
    }
}

/// One line per field that differs, in words.
fn changes(project: &Value, o: &Value, t: &Value) -> Vec<String> {
    let mut out = vec![];
    if o["title"] != t["title"] {
        out.push(format!("renamed to \u{201C}{}\u{201D}", text(t, "title")));
    }
    if o["detail"] != t["detail"] {
        out.push(if t["detail"].is_null() { "removed the description" } else if o["detail"].is_null() { "added a description" } else { "edited the description" }.into());
    }
    let (from, to) = (text(o, "status"), text(t, "status"));
    if from != to {
        out.push(match (from, to) {
            ("inbox", "canceled") => "declined".into(),
            ("inbox", _) if !closed(t) => format!("accepted into {}", status_title(to)),
            _ => format!("moved from {} to {}", status_title(from), status_title(to)),
        });
    }
    let priority = |v: &Value| Some(text(v, "priority")).filter(|p| !p.is_empty()).unwrap_or("none").to_string();
    if priority(o) != priority(t) {
        let p = priority(t);
        out.push(if p == "none" { "removed the priority".into() } else { format!("set priority to {}{}", p[..1].to_uppercase(), &p[1..]) });
    }
    let missing = |a: &Value, b: &Value| -> String {
        list(a, "labels").iter().filter(|l| !list(b, "labels").contains(l)).filter_map(Value::as_str).collect::<Vec<_>>().join(", ")
    };
    for (word, l) in [("added", missing(t, o)), ("removed", missing(o, t))] {
        if !l.is_empty() {
            out.push(format!("{word} label {l}"));
        }
    }
    if o["assignee"] != t["assignee"] {
        out.push(t["assignee"].as_str().map_or("unassigned it".into(), |a| format!("assigned it to {}", if a == ME { "you".into() } else { assignee_title(a) })));
    }
    if o["estimate"] != t["estimate"] {
        out.push(t["estimate"].as_u64().map_or("removed the estimate".into(), |e| format!("set estimate to {e} point{}", if e == 1 { "" } else { "s" })));
    }
    if o["parent"] != t["parent"] {
        out.push(match t["parent"].as_str() {
            Some(p) => format!("made it a sub-task of {}", reference_of(project, p)),
            None => format!("removed it from {}", reference_of(project, text(o, "parent"))),
        });
    }
    for r in added(t, o) {
        let words = match text(r, "kind") { "blocks" => "marked as blocking", "related" => "related to", _ => "marked as duplicate of" };
        out.push(format!("{words} {}", reference_of(project, text(r, "task"))));
    }
    for r in removed(t, o) {
        out.push(format!("removed the link to {}", reference_of(project, text(r, "task"))));
    }
    for key in ["milestone", "cycle"] {
        if o[key] != t[key] {
            out.push(format!("{} the {key}", if t[key].is_null() { "removed" } else { "changed" }));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn project() -> Value {
        let mut p = json!({ "id": "P", "name": "Architect", "path": "/a", "decisions": [], "lastNumber": 7, "tasks": [
            { "id": "A", "title": "One", "number": 3 }, { "id": "B", "title": "Two" }, { "title": "Three", "status": "inbox", "source": "From claude" },
        ] });
        record(&mut p, None, "you");
        p
    }

    fn change(p: &mut Value, who: &str, f: impl FnOnce(&mut Value)) {
        let old = p.clone();
        f(p);
        record(p, Some(&old), who);
    }

    fn whats(t: &Value) -> Vec<&str> {
        list(t, "activity").iter().map(|a| text(a, "what")).collect()
    }

    #[test]
    fn numbers_are_never_given_twice() {
        let mut p = project();
        let refs = |p: &Value| list(p, "tasks").iter().map(|t| reference(p, t)).collect::<Vec<_>>();
        assert_eq!(refs(&p), ["ARC-3", "ARC-8", "ARC-9"]);
        let last = text(&p["tasks"][2], "id").to_string();
        change(&mut p, "you", |p| delete(p, &last));
        change(&mut p, "you", |p| list_mut(p, "tasks").push(new_task("Four", "ready", "Added by you", "")));
        assert_eq!(refs(&p), ["ARC-3", "ARC-8", "ARC-10"]);
        assert_eq!(default_key("7 x"), "TSK");
    }

    #[test]
    fn writes_down_what_changed_and_by_whom() {
        let mut p = project();
        assert_eq!(p["tasks"][2]["activity"][0]["who"], "claude", "a task from an agent was made by it");
        change(&mut p, "you", |p| edit(task_mut(p, "A").unwrap(), json!({ "status": "dev", "priority": "high", "labels": "a, b, A" }).as_object().unwrap()).unwrap());
        assert_eq!(whats(&p["tasks"][0]), ["created", "moved from Ready to In dev", "set priority to High", "added label a, b"]);
        change(&mut p, "claude", |p| {
            let t = task_mut(p, "A").unwrap();
            t["status"] = "review".into();
            comment(t, "claude", "Done");
        });
        let a = &p["tasks"][0]["activity"];
        assert_eq!((&a[4]["what"], &a[4]["who"], &a[5]["comment"]), (&json!("moved from In dev to Review"), &json!("claude"), &json!("Done")));

        for i in 0..3 {
            change(&mut p, "you", |p| task_mut(p, "B").unwrap()["detail"] = format!("step {i}").into());
        }
        assert_eq!(whats(&p["tasks"][1]), ["created", "added a description", "edited the description"], "typing in steps is one edit");
        for i in 0..300 {
            change(&mut p, "you", |p| comment(task_mut(p, "B").unwrap(), "you", &i.to_string()));
        }
        assert_eq!(list(&p["tasks"][1], "activity").len(), ACTIVITY_CAP);
        assert!(edit(task_mut(&mut p, "A").unwrap(), json!({ "status": "nope" }).as_object().unwrap()).is_err());
    }

    #[test]
    fn blocks_until_the_blocker_is_closed() {
        let mut p = project();
        change(&mut p, "you", |p| block(list_mut(p, "tasks"), "B", "A").unwrap());
        assert_eq!(whats(&p["tasks"][0]), ["created", "marked as blocking ARC-8"]);
        assert_eq!(whats(&p["tasks"][1]), ["created", "marked as blocked by ARC-3"]);
        assert_eq!(open_blockers(list(&p, "tasks"), "B").len(), 1);
        assert!(block(list_mut(&mut p, "tasks"), "A", "A").is_err());
        change(&mut p, "you", |p| place(p, "A", "canceled", None).unwrap());
        assert!(open_blockers(list(&p, "tasks"), "B").is_empty());
        assert_eq!(links(list(&p, "tasks"), "B")[0].0, "Blocked by");
        change(&mut p, "you", |p| delete(p, "A"));
        assert!(links(list(&p, "tasks"), "B").is_empty());
    }

    #[test]
    fn keeps_order_and_parents_sound() {
        let mut p = project();
        let ids = |p: &Value| list(p, "tasks").iter().map(|t| text(t, "title").to_string()).collect::<Vec<_>>();
        change(&mut p, "you", |p| place(p, "B", "dev", Some("A")).unwrap());
        assert_eq!(ids(&p), ["Two", "One", "Three"]);
        place(&mut p, "B", "dev", None).unwrap();
        assert_eq!(ids(&p), ["One", "Three", "Two"]);
        place(&mut p, "B", "dev", Some("B")).unwrap();
        assert_eq!(ids(&p), ["One", "Three", "Two"]);
        assert!(place(&mut p, "B", "nowhere", None).is_err());

        task_mut(&mut p, "B").unwrap()["parent"] = "A".into();
        assert!(!can_set_parent(list(&p, "tasks"), "B", "A"));
        assert!(!can_set_parent(list(&p, "tasks"), "A", "A"));
        assert!(can_set_parent(list(&p, "tasks"), "A", "B"));
        delete(&mut p, "A");
        assert!(task_mut(&mut p, "B").unwrap()["parent"].is_null());
    }
}
