//! The rules of the task board, as the Mac app has them (Tasks/TaskRules.swift and Tasks/TaskHistory.swift), on a
//! project's JSON, and of cycles and milestones (Tasks/CycleRules.swift).

use chrono::{DateTime, Datelike, Days, NaiveDate, NaiveTime, SecondsFormat, TimeZone, Utc};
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
pub fn normalize(project: &mut Value) {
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

// MARK: fields set in the window

/// The value the window sends for "no one" as assignee: "" is plain Claude.
const NONE: &str = "(none)";

/// The start of a day in a time zone, as projects.json writes dates.
pub fn day_start<Z: TimeZone>(day: NaiveDate, tz: &Z) -> String {
    // A zone that skips midnight starts its day an hour later.
    let at = [0, 1].iter().find_map(|h| tz.from_local_datetime(&day.and_time(NaiveTime::from_hms_opt(*h, 0, 0).unwrap())).earliest());
    let utc = at.map_or_else(|| day.and_time(NaiveTime::MIN).and_utc(), |a| a.with_timezone(&Utc));
    utc.to_rfc3339_opts(SecondsFormat::Secs, true)
}

/// "YYYY-MM-DD" as the start of that day here; "" for no date.
fn typed_date(day: &str) -> Result<Option<Value>, String> {
    if day.is_empty() {
        return Ok(None);
    }
    let day = NaiveDate::parse_from_str(day, "%Y-%m-%d").map_err(|_| format!("{day} is not a date."))?;
    Ok(Some(day_start(day, &chrono::Local).into()))
}

/// How an assignee is typed in the window: a /command or an agent's name, never anything a shell would read.
fn is_name(name: &str) -> bool {
    let name = name.strip_prefix('/').unwrap_or(name);
    name.starts_with(|c: char| c.is_ascii_alphanumeric() || c == '_') && name.chars().all(|c| c.is_ascii_alphanumeric() || "_.:-".contains(c))
}

/// Changes fields of several tasks at once, as the window names them: those of `edit`, and assignee, estimate,
/// dueDate, parent, cycle, milestone, addLabel, removeLabel and reason (a comment, for a declined task).
pub fn set_fields(project: &mut Value, ids: &[String], fields: &Map<String, Value>) -> Result<(), String> {
    for id in ids {
        task_mut(project, id)?;
    }
    for (key, value) in fields {
        let value = value.as_str().ok_or("Not text.")?.trim();
        let cleared = value.is_empty() || value == NONE;
        for id in ids {
            match key.as_str() {
                "status" => {
                    if find(list(project, "tasks"), id).is_some_and(|t| t["status"] != value) {
                        place(project, id, value, None)?;
                    }
                }
                "assignee" => {
                    if value != NONE && !value.is_empty() && value != ME && !is_name(value) {
                        return Err("An assignee is you, Claude, a /command or an agent name.".into());
                    }
                    set(task_mut(project, id)?, "assignee", (value != NONE).then(|| value.into()));
                }
                "estimate" => {
                    let points = match value.parse::<u64>() {
                        _ if cleared => None,
                        Ok(e) if [1, 2, 3, 5, 8].contains(&e) => Some(e.into()),
                        _ => return Err("Estimate must be 1, 2, 3, 5 or 8.".into()),
                    };
                    set(task_mut(project, id)?, "estimate", points);
                }
                "dueDate" => {
                    let date = typed_date(if cleared { "" } else { value })?;
                    set(task_mut(project, id)?, "dueDate", date);
                }
                "parent" => {
                    if !cleared && (find(list(project, "tasks"), value).is_none() || !can_set_parent(list(project, "tasks"), value, id)) {
                        return Err("That task can't be its parent: that would make a loop.".into());
                    }
                    set(task_mut(project, id)?, "parent", (!cleared).then(|| value.into()));
                }
                "cycle" | "milestone" => {
                    if !cleared && find(list(project, &format!("{key}s")), value).is_none() {
                        return Err(format!("That {key} is gone."));
                    }
                    set(task_mut(project, id)?, key, (!cleared).then(|| value.into()));
                }
                "addLabel" => {
                    let task = task_mut(project, id)?;
                    for l in labels(value) {
                        if !list(task, "labels").iter().any(|o| o.as_str().is_some_and(|o| o.to_lowercase() == l.to_lowercase())) {
                            list_mut(task, "labels").push(l.into());
                        }
                    }
                }
                "removeLabel" => list_mut(task_mut(project, id)?, "labels").retain(|l| l != value),
                "reason" if value.is_empty() => {}
                "reason" => comment(task_mut(project, id)?, "you", value),
                _ => edit(task_mut(project, id)?, &Map::from_iter([(key.clone(), value.into())]))?,
            }
        }
    }
    Ok(())
}

/// Links two tasks, stored once on the side the relation starts from; any earlier link between the two goes. "" only
/// removes it, and "Duplicate of" also cancels the duplicate.
pub fn link(project: &mut Value, id: &str, other: &str, kind: &str) -> Result<(), String> {
    if id == other {
        return Err("A task cannot be linked to itself.".into());
    }
    task_mut(project, id)?;
    task_mut(project, other)?;
    let (from, to, stored) = match kind {
        "" => (id, other, ""),
        "blocks" => (id, other, "blocks"),
        "blockedBy" => (other, id, "blocks"),
        "related" => (id, other, "related"),
        "duplicateOf" => (id, other, "duplicate"),
        "duplicatedBy" => (other, id, "duplicate"),
        _ => return Err(format!("There is no relation {kind}.")),
    };
    unrelate(list_mut(project, "tasks"), id, other);
    if stored.is_empty() {
        return Ok(());
    }
    let task = task_mut(project, from)?;
    list_mut(task, "relations").push(json!({ "kind": stored, "task": to }));
    if stored == "duplicate" {
        task["status"] = "canceled".into();
    }
    Ok(())
}

// MARK: undo

/// The tasks a change touched, as they were (with their place) and as it left them.
pub struct Undo(Vec<(String, Option<(usize, Value)>, Option<Value>)>);

/// A task without what every change rewrites.
fn content(t: &Value) -> Value {
    let mut t = t.clone();
    set(&mut t, "updatedAt", None);
    set(&mut t, "activity", None);
    t
}

impl Undo {
    pub fn between(old: &Value, new: &Value) -> Undo {
        let (old, new) = (list(old, "tasks"), list(new, "tasks"));
        Undo(old
            .iter()
            .enumerate()
            .filter_map(|(i, t)| {
                let after = find(new, text(t, "id"));
                (after != Some(t)).then(|| (text(t, "id").to_string(), Some((i, t.clone())), after.cloned()))
            })
            .collect())
    }

    /// Writes the old tasks back; refused when one of them changed since.
    pub fn apply(&self, project: &mut Value) -> Result<(), String> {
        for (id, _, after) in &self.0 {
            if find(list(project, "tasks"), id).map(content) != after.as_ref().map(content) {
                return Err("These tasks changed meanwhile, so there is nothing safe to undo.".into());
            }
        }
        let tasks = list_mut(project, "tasks");
        for (id, before, _) in &self.0 {
            let Some((at, before)) = before else { continue };
            let mut old = before.clone();
            if let Some(now) = tasks.iter().position(|t| t["id"] == id.as_str()) {
                // The history stays: the undo is written into it too.
                old["activity"] = tasks.remove(now)["activity"].clone();
            }
            tasks.insert((*at).min(tasks.len()), old);
        }
        Ok(())
    }
}

// MARK: cycles and milestones

/// Adds a cycle or milestone (no id), or changes the given fields: name, goal or detail, start, end, target.
pub fn edit_group(project: &mut Value, kind: &str, id: Option<&str>, fields: &Map<String, Value>) -> Result<(), String> {
    let (key, word) = if kind == "cycle" { ("cycles", "Cycle") } else { ("milestones", "Milestone") };
    let items = list_mut(project, key);
    let at = match id {
        Some(id) => items.iter().position(|i| i["id"] == id).ok_or(format!("That {kind} is gone."))?,
        None => {
            let mut n = items.len() + 1;
            while items.iter().any(|i| i["name"] == format!("{word} {n}").as_str()) {
                n += 1;
            }
            items.push(json!({ "id": new_id(), "name": format!("{word} {n}") }));
            items.len() - 1
        }
    };
    let mut item = items[at].clone();
    for (field, value) in fields {
        let value = value.as_str().ok_or("Not text.")?.trim();
        match field.as_str() {
            "name" if value.is_empty() => return Err(format!("A {kind} needs a name.")),
            "name" => item["name"] = value.chars().take(100).collect::<String>().into(),
            "goal" | "detail" => set(&mut item, field, Some(value).filter(|v| !v.is_empty()).map(Into::into)),
            "start" | "end" | "target" => set(&mut item, field, typed_date(value)?),
            _ => return Err(format!("Can't set {field}.")),
        }
    }
    if item["start"].is_string() != item["end"].is_string() {
        return Err("A dated cycle needs a start and an end.".into());
    }
    // Both are written the same way, so they compare as text.
    if item["start"].is_string() && text(&item, "start") > text(&item, "end") {
        return Err("A cycle cannot end before it starts.".into());
    }
    list_mut(project, key)[at] = item;
    Ok(())
}

/// Up (-1) or down (1) in the order; nothing happens at either end.
pub fn move_cycle(project: &mut Value, id: &str, step: isize) {
    let cycles = list_mut(project, "cycles");
    if let Some(i) = cycles.iter().position(|c| c["id"] == id)
        && let Some(to) = i.checked_add_signed(step).filter(|to| *to < cycles.len())
    {
        cycles.swap(i, to);
    }
}

/// Its tasks stay on the board and lose it.
pub fn delete_group(project: &mut Value, kind: &str, id: &str) {
    list_mut(project, &format!("{kind}s")).retain(|i| i["id"] != id);
    for t in list_mut(project, "tasks") {
        if t[kind] == id {
            set(t, kind, None);
        }
    }
}

/// weeks, startWeekday, cooldownDays, ahead, autoAdd.
pub fn set_cycle_settings(project: &mut Value, fields: &Map<String, Value>) -> Result<(), String> {
    for (key, value) in fields {
        let ok = match key.as_str() {
            "weeks" | "startWeekday" | "cooldownDays" | "ahead" => value.is_u64(),
            "autoAdd" => value.is_boolean(),
            _ => false,
        };
        if !ok {
            return Err(format!("Can't set {key}."));
        }
        if !project["cycleSettings"].is_object() {
            project["cycleSettings"] = json!({});
        }
        project["cycleSettings"][key.as_str()] = value.clone();
    }
    Ok(())
}

fn number(project: &Value, key: &str, default: u64, min: u64, max: u64) -> u64 {
    project["cycleSettings"][key].as_u64().unwrap_or(default).clamp(min, max)
}

fn day_of<Z: TimeZone>(date: &Value, tz: &Z) -> Option<NaiveDate> {
    Some(date.as_str()?.parse::<DateTime<Utc>>().ok()?.with_timezone(tz).date_naive())
}

/// A dated cycle is finished once its end day has passed; an undated one when it has tasks and all are closed.
fn finished<Z: TimeZone>(project: &Value, cycle: &Value, today: NaiveDate, tz: &Z) -> bool {
    if !cycle["record"].is_null() {
        return true;
    }
    if let (Some(_), Some(end)) = (day_of(&cycle["start"], tz), day_of(&cycle["end"], tz)) {
        return today > end;
    }
    let mut tasks = list(project, "tasks").iter().filter(|t| t["cycle"] == cycle["id"]).peekable();
    tasks.peek().is_some() && tasks.all(closed)
}

fn dated(cycle: &Value) -> bool {
    cycle["start"].is_string() && cycle["end"].is_string()
}

/// Appends the next dated cycle: right after the last dated one plus the cooldown, or, with none or when that is long
/// past, from the latest start weekday on or before today.
fn make_cycle<Z: TimeZone>(project: &mut Value, today: NaiveDate, tz: &Z) -> String {
    let (weeks, weekday) = (number(project, "weeks", 2, 1, 8), number(project, "startWeekday", 2, 1, 7));
    let cooldown = number(project, "cooldownDays", 0, 0, 28);
    let after = list(project, "cycles").iter().rfind(|c| dated(c)).and_then(|c| day_of(&c["end"], tz)).map(|end| end + Days::new(1 + cooldown));
    let start = after.filter(|next| *next + Days::new(weeks * 7) > today).unwrap_or_else(|| {
        // 1 is Sunday, as Apple's Calendar counts.
        today - Days::new((u64::from(today.weekday().num_days_from_sunday()) + 8 - weekday) % 7)
    });
    let mut n = list(project, "cycles").len() + 1;
    while list(project, "cycles").iter().any(|c| c["name"] == format!("Cycle {n}").as_str()) {
        n += 1;
    }
    let id = new_id();
    let cycle = json!({ "id": id, "name": format!("Cycle {n}"), "start": day_start(start, tz), "end": day_start(start + Days::new(weeks * 7 - 1), tz) });
    list_mut(project, "cycles").push(cycle);
    id
}

/// Keeps `ahead` cycles that have not started, and one that is running or about to.
fn add_upcoming<Z: TimeZone>(project: &mut Value, today: NaiveDate, tz: &Z) {
    let ahead = number(project, "ahead", 0, 0, 6);
    if ahead == 0 {
        return;
    }
    for _ in 0..12 {
        let live: Vec<_> = list(project, "cycles").iter().filter(|c| dated(c) && !finished(project, c, today, tz)).collect();
        let upcoming = live.iter().filter(|c| day_of(&c["start"], tz).is_some_and(|s| s > today)).count() as u64;
        if !live.is_empty() && upcoming >= ahead {
            return;
        }
        make_cycle(project, today, tz);
    }
}

/// At the end of each dated cycle its unfinished tasks move to the next one (made if there is none) and it keeps its
/// record. Also takes the start snapshot of cycles that have started. In order, so a cycle missed while the app was
/// closed hands its tasks on through the ones after it.
fn end_cycles<Z: TimeZone>(project: &mut Value, today: NaiveDate, tz: &Z) {
    let mut i = 0;
    while i < list(project, "cycles").len() {
        let at = i;
        i += 1;
        let c = list(project, "cycles")[at].clone();
        let (Some(start), Some(end)) = (day_of(&c["start"], tz), day_of(&c["end"], tz)) else { continue };
        if !c["record"].is_null() || start > today {
            continue;
        }
        let members: Vec<Value> = list(project, "tasks").iter().filter(|t| t["cycle"] == c["id"]).cloned().collect();
        let ids: Vec<Value> = members.iter().map(|t| t["id"].clone()).collect();
        if c["startIDs"].is_null() {
            list_mut(project, "cycles")[at]["startIDs"] = ids.into();
        }
        if today <= end {
            continue;
        }
        let open: Vec<&Value> = members.iter().filter(|t| !closed(t)).collect();
        let planned = list(&list(project, "cycles")[at], "startIDs").to_vec();
        let mut next = list(project, "cycles")[at + 1..]
            .iter()
            .find(|n| n["record"].is_null() && (dated(n) || !finished(project, n, today, tz)))
            .map(|n| text(n, "id").to_string());
        if next.is_none() && !open.is_empty() {
            next = Some(make_cycle(project, today, tz));
        }
        if let Some(next) = &next {
            for t in list_mut(project, "tasks") {
                if open.iter().any(|o| o["id"] == t["id"]) {
                    t["cycle"] = next.as_str().into();
                }
            }
        }
        list_mut(project, "cycles")[at]["record"] = json!({
            "ended": day_start(end + Days::new(1), tz), "planned": planned.len(),
            "added": if c["startIDs"].is_null() { 0 } else { members.iter().filter(|t| !planned.contains(&t["id"])).count() },
            "completed": members.iter().filter(|t| t["status"] == "done").count(),
            "rolledOver": if next.is_some() { open.len() } else { 0 },
        });
    }
}

/// Rollover, then creation: what the Mac app runs at launch and when the day changes.
pub fn apply_cycles<Z: TimeZone>(project: &mut Value, now: DateTime<Utc>, tz: &Z) {
    let today = now.with_timezone(tz).date_naive();
    add_upcoming(project, today, tz);
    end_cycles(project, today, tz);
    add_upcoming(project, today, tz);
}

/// With the setting on, a task taken out of "From agents" with no cycle goes into the active one.
fn add_accepted<Z: TimeZone>(project: &mut Value, old: &Value, today: NaiveDate, tz: &Z) {
    if project["cycleSettings"]["autoAdd"] != true {
        return;
    }
    let Some(active) = list(project, "cycles").iter().find(|c| !finished(project, c, today, tz)).map(|c| c["id"].clone()) else { return };
    for t in list_mut(project, "tasks") {
        let was_inbox = find(list(old, "tasks"), text(t, "id")).is_some_and(|o| o["status"] == "inbox");
        if was_inbox && t["status"] != "inbox" && !closed(t) && t["cycle"].is_null() {
            t["cycle"] = active.clone();
        }
    }
}

// MARK: the board's views

/// Keeps only what the Mac app can read back: a value of the wrong type in here would make it set the whole file aside.
fn clean_filters(filters: &Value) -> Value {
    let values: Map<String, Value> = filters["values"].as_object().map_or_else(Map::new, |o| {
        o.iter()
            .filter(|(_, v)| v.as_array().is_some_and(|a| !a.is_empty() && a.iter().all(Value::is_string)))
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect()
    });
    json!({ "values": values })
}

fn clean_options(options: &Value) -> Value {
    let mut out = if options.is_object() { options.clone() } else { json!({}) };
    for (key, default) in [("layout", "board"), ("group", "status"), ("order", "manual"), ("completed", "all")] {
        if !out[key].is_string() {
            out[key] = default.into();
        }
    }
    for (key, default) in [("showEmptyGroups", true), ("showCanceled", false)] {
        if !out[key].is_boolean() {
            out[key] = default.into();
        }
    }
    if !out["subgroup"].is_string() {
        set(&mut out, "subgroup", None);
    }
    if !out["shown"].as_array().is_some_and(|a| a.iter().all(Value::is_string)) {
        out["shown"] = json!(["id", "priority", "description", "labels", "assignee", "estimate", "dueDate", "subtasks"]);
    }
    out
}

fn is_uuid(v: &Value) -> bool {
    v.as_str().is_some_and(|s| s.len() == 36 && uuid::Uuid::parse_str(s).is_ok())
}

/// What the board of a project shows now; `board` is merged into what is stored, so unknown keys stay.
pub fn set_board(project: &mut Value, board: &Value) {
    let mut out = if project["taskBoard"].is_object() { project["taskBoard"].clone() } else { json!({}) };
    set(&mut out, "view", Some(board["view"].clone()).filter(is_uuid));
    out["filters"] = clean_filters(&board["filters"]);
    out["options"] = clean_options(&board["options"]);
    project["taskBoard"] = out;
}

/// The project's own saved views.
pub fn set_views(project: &mut Value, views: &[Value]) -> Result<(), String> {
    let mut out = vec![];
    for v in views {
        if !is_uuid(&v["id"]) || text(v, "name").trim().is_empty() {
            return Err("A view needs a name.".into());
        }
        let mut v = v.clone();
        v["filters"] = clean_filters(&v["filters"]);
        v["options"] = clean_options(&v["options"]);
        out.push(v);
    }
    set(project, "taskViews", Some(out).filter(|o| !o.is_empty()).map(Into::into));
    Ok(())
}

// MARK: activity

/// Numbers new tasks and writes what changed into their activity, by comparing the project with how it was. `old` is
/// None for a project that was not there before, as on loading.
pub fn record(project: &mut Value, old: Option<&Value>, who: &str) {
    normalize(project);
    if let Some(old) = old {
        add_accepted(project, old, Utc::now().with_timezone(&chrono::Local).date_naive(), &chrono::Local);
    }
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

    fn at(day: &str) -> Value {
        day_start(day.parse().unwrap(), &Utc).into()
    }

    fn now_at(day: &str) -> DateTime<Utc> {
        format!("{day}T08:00:00Z").parse().unwrap()
    }

    fn names(p: &Value, cycle: usize) -> Vec<&str> {
        let id = &p["cycles"][cycle]["id"];
        list(p, "tasks").iter().filter(|t| &t["cycle"] == id).map(|t| text(t, "title")).collect()
    }

    /// The cases of Sources/Architect/App/CheckCycles.swift.
    #[test]
    fn rolls_unfinished_tasks_over() {
        let task = |n: &str, status: &str| json!({ "id": n, "title": n, "status": status, "cycle": "A" });
        let mut p = json!({ "tasks": [task("t1", "done"), task("t2", "dev"), task("t3", "ready"), task("t4", "backlog"), task("t5", "canceled")], "cycles": [
            { "id": "A", "name": "A", "start": at("2025-06-02"), "end": at("2025-06-15"), "startIDs": ["t1", "t2", "t4", "t5"] },
            { "id": "B", "name": "B", "start": at("2025-06-16"), "end": at("2025-06-29") },
        ] });
        apply_cycles(&mut p, now_at("2025-06-15"), &Utc);
        assert!(p["cycles"][0]["record"].is_null(), "not before the end");
        apply_cycles(&mut p, now_at("2025-06-16"), &Utc);
        assert_eq!(p["cycles"][0]["record"], json!({ "ended": at("2025-06-16"), "planned": 4, "added": 1, "completed": 1, "rolledOver": 3 }));
        assert_eq!((names(&p, 0), names(&p, 1)), (vec!["t1", "t5"], vec!["t2", "t3", "t4"]));
        assert_eq!(list(&p["cycles"][1], "startIDs").len(), 3);
        let before = p.clone();
        apply_cycles(&mut p, now_at("2025-06-16"), &Utc);
        assert_eq!(p, before, "a second run changes nothing");
        apply_cycles(&mut p, now_at("2025-07-01"), &Utc);
        assert_eq!((list(&p, "cycles").len(), names(&p, 2).len()), (3, 3), "a cycle is made to roll into");
        assert_eq!(p["cycles"][2]["start"], at("2025-06-30"));
    }

    #[test]
    fn keeps_cycles_ahead() {
        let mut p = json!({ "tasks": [], "cycleSettings": { "weeks": 1, "startWeekday": 2, "cooldownDays": 2, "ahead": 0 } });
        apply_cycles(&mut p, now_at("2025-06-11"), &Utc);
        assert!(p["cycles"].is_null());
        p["cycleSettings"]["ahead"] = 2.into();
        apply_cycles(&mut p, now_at("2025-06-11"), &Utc);
        let starts = |p: &Value| list(p, "cycles").iter().map(|c| c["start"].clone()).collect::<Vec<_>>();
        assert_eq!(starts(&p), [at("2025-06-09"), at("2025-06-18"), at("2025-06-27")]);
        assert_eq!(p["cycles"][0]["end"], at("2025-06-15"));
        apply_cycles(&mut p, now_at("2025-06-16"), &Utc);
        assert_eq!((list(&p, "cycles").len(), &p["cycles"][0]["record"]["planned"]), (3, &json!(0)));
        apply_cycles(&mut p, now_at("2025-06-26"), &Utc);
        assert_eq!(starts(&p)[3], at("2025-07-06"));
    }

    #[test]
    fn accepted_tasks_join_the_active_cycle_when_asked() {
        let old = json!({ "tasks": [{ "id": "n", "status": "inbox" }], "cycles": [{ "id": "W", "name": "W" }] });
        let mut p = old.clone();
        p["tasks"][0]["status"] = "backlog".into();
        let today = "2025-06-03".parse().unwrap();
        add_accepted(&mut p, &old, today, &Utc);
        assert!(p["tasks"][0]["cycle"].is_null());
        p["cycleSettings"] = json!({ "autoAdd": true });
        add_accepted(&mut p, &old, today, &Utc);
        assert_eq!(p["tasks"][0]["cycle"], "W");
    }

    #[test]
    fn sets_fields_of_several_tasks_and_links_them() {
        let mut p = project();
        let ids: Vec<String> = ["A".to_string(), "B".to_string()].into();
        let fields = |v: Value| v.as_object().unwrap().clone();
        set_fields(&mut p, &ids, &fields(json!({ "assignee": "", "estimate": "5", "dueDate": "2026-12-24", "addLabel": "x, X", "status": "dev" }))).unwrap();
        let a = |p: &Value| find(list(p, "tasks"), "A").unwrap().clone();
        let t = &a(&p);
        assert_eq!((&t["assignee"], &t["estimate"], &t["labels"], &t["status"]), (&json!(""), &json!(5), &json!(["x"]), &json!("dev")));
        assert!(text(t, "dueDate").len() == 20 && text(t, "dueDate").ends_with('Z'), "as the Mac app writes dates");
        set_fields(&mut p, &ids, &fields(json!({ "assignee": "(none)", "estimate": "", "dueDate": "", "removeLabel": "x" }))).unwrap();
        assert!(["assignee", "estimate", "dueDate"].iter().all(|k| a(&p)[*k].is_null()));
        for bad in [json!({ "assignee": "a; rm" }), json!({ "estimate": "4" }), json!({ "cycle": "nope" }), json!({ "parent": "A" })] {
            assert!(set_fields(&mut p, &ids, &fields(bad.clone())).is_err(), "{bad}");
        }
        link(&mut p, "A", "B", "blockedBy").unwrap();
        assert_eq!(open_blockers(list(&p, "tasks"), "A").len(), 1);
        link(&mut p, "A", "B", "duplicateOf").unwrap();
        assert_eq!((&a(&p)["status"], links(list(&p, "tasks"), "B")[0].0), (&json!("canceled"), "Duplicated by"));
        assert!(open_blockers(list(&p, "tasks"), "A").is_empty(), "the earlier link went");
        link(&mut p, "A", "B", "").unwrap();
        assert!(links(list(&p, "tasks"), "B").is_empty() && link(&mut p, "A", "A", "related").is_err());
    }

    #[test]
    fn undoes_unless_something_changed_meanwhile() {
        let mut p = project();
        change(&mut p, "you", |p| block(list_mut(p, "tasks"), "B", "A").unwrap());
        let old = p.clone();
        change(&mut p, "you", |p| delete(p, "A"));
        let undo = Undo::between(&old, &p);
        let mut bulk = old.clone();
        change(&mut bulk, "you", |p| place(p, "A", "dev", None).unwrap());
        let moved = Undo::between(&old, &bulk);
        change(&mut bulk, "claude", |p| task_mut(p, "A").unwrap()["status"] = "review".into());
        assert!(moved.apply(&mut bulk).is_err(), "an agent moved it on");
        change(&mut p, "you", |p| undo.apply(p).unwrap());
        assert_eq!(list(&p, "tasks").iter().map(|t| &t["title"]).collect::<Vec<_>>(), ["One", "Two", "Three"]);
        assert_eq!(open_blockers(list(&p, "tasks"), "B").len(), 1);
    }

    #[test]
    fn writes_views_the_mac_app_can_read() {
        let mut p = json!({ "tasks": [], "taskBoard": { "newer": 1 } });
        set_board(&mut p, &json!({ "view": "7A5C0000-0000-4000-8000-000000000002", "filters": { "values": { "status": ["ready"], "label": [], "x": [1] } }, "options": { "layout": "list", "subgroup": null } }));
        let b = &p["taskBoard"];
        assert_eq!((&b["newer"], &b["filters"]), (&json!(1), &json!({ "values": { "status": ["ready"] } })));
        assert_eq!((&b["options"]["layout"], &b["options"]["group"], b["options"].get("subgroup")), (&json!("list"), &json!("status"), None));
        set_views(&mut p, &[json!({ "id": new_id(), "name": "Mine" })]).unwrap();
        assert_eq!(p["taskViews"][0]["filters"], json!({ "values": {} }));
        set_views(&mut p, &[]).unwrap();
        assert!(p.get("taskViews").is_none() && set_views(&mut p, &[json!({ "id": "1", "name": "x" })]).is_err());
    }
}
