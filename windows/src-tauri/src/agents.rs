//! What agents can do with the board: the MCP tools (the Mac app's Agents/AgentTools.swift), the tasks and plans
//! their hooks report (Agents/AgentCapture.swift), and what a starting session is told. Answers are short: agents pay
//! for every word.

use crate::board::{self, list, list_mut, set, text};
use crate::store::Store;
use chrono::{DateTime, Local, NaiveDate, NaiveTime, SecondsFormat, Utc};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

pub const BOARD_RULE: &str = "Before you plan or make the first change of any piece of work, call list_tasks. If a task covers the work, \
    call update_task with status \"dev\" first; if none does and the work is more than a trivial fix, add it with \
    add_task and move it to dev. Set it to \"review\" when the work is ready.";

/// A hook's payload or a tool call from this app's own executable (see link.rs), and what to answer it.
pub fn handle(store: &mut Store, message: &Value) -> Option<String> {
    if message["architect_mcp"].is_string() {
        let (text, error) = match call(store, message) {
            Ok(text) => (text, false),
            Err(text) => (text, true),
        };
        return Some(json!({ "text": text, "error": error }).to_string());
    }
    let hook = &message["architect_hook"];
    let id = project_for(store, text(hook, "cwd"))?;
    match text(hook, "hook_event_name") {
        "SessionStart" => Some(session_start(store.project(&id).ok()?)),
        "PostToolUse" => {
            capture(store, &id, hook);
            None
        }
        _ => None,
    }
}

/// The project whose folder holds `cwd`, the deepest one. A git worktree elsewhere belongs to its main checkout.
pub fn project_for(store: &Store, cwd: &str) -> Option<String> {
    let find = |dir: &Path| {
        let dir = dir.canonicalize().ok()?;
        store.projects().iter()
            .filter_map(|p| Some((Path::new(text(p, "path")).canonicalize().ok()?, text(p, "id"))))
            .filter(|(path, _)| dir.starts_with(path))
            .max_by_key(|(path, _)| path.components().count())
            .map(|(_, id)| id.to_string())
    };
    if cwd.is_empty() {
        return None;
    }
    find(Path::new(cwd)).or_else(|| {
        let out = crate::connect::quiet("git").args(["rev-parse", "--path-format=absolute", "--git-common-dir"]).current_dir(cwd).output().ok()?;
        find(PathBuf::from(String::from_utf8(out.stdout).ok()?.trim()).parent()?)
    })
}

// MARK: tools

fn call(store: &mut Store, message: &Value) -> Result<String, String> {
    let id = project_for(store, text(message, "cwd")).ok_or("This folder is not a project in Architect, so nothing was recorded.")?;
    let client = Some(text(message, "client")).filter(|c| !c.is_empty()).unwrap_or("an agent");
    let a = &message["args"];
    match text(message, "architect_mcp") {
        "add_task" => add_task(store, &id, client, a),
        "list_tasks" => list_tasks(store.project(&id)?, &arg(a, "status")),
        "get_task" => {
            let p = store.project(&id)?;
            Ok(detail(p, &list(p, "tasks")[lookup(p, &arg(a, "id"))?]))
        }
        "update_task" => update_task(store, &id, client, text(message, "terminal"), a),
        "comment_task" => {
            let said = arg(a, "text");
            if said.is_empty() {
                return Err("A comment needs text.".into());
            }
            store.edit(&id, client, |p| {
                let i = lookup(p, &arg(a, "id"))?;
                board::comment(&mut p["tasks"][i], client, &said);
                Ok(format!("Commented on {}.", board::reference(p, &p["tasks"][i])))
            })
        }
        "add_cycle" => store.edit(&id, client, |p| add_cycle(p, a)),
        "add_milestone" => store.edit(&id, client, |p| add_milestone(p, a)),
        "propose_decision" => store.edit(&id, client, |p| propose_decision(p, client, a)),
        tool => Err(format!("Unknown tool {tool}.")),
    }
}

/// An argument as trimmed text; a number is taken as its text.
fn arg(args: &Value, key: &str) -> String {
    match &args[key] {
        Value::String(s) => s.trim().into(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

fn given(text: &str) -> Option<Value> {
    Some(text).filter(|t| !t.is_empty()).map(Into::into)
}

/// The task an agent names: by its id ("ARC-12", any case) or by the start of its uuid.
fn lookup(project: &Value, id: &str) -> Result<usize, String> {
    let wanted = id.trim().to_lowercase();
    if wanted.is_empty() {
        return Err("Give a task id.".into());
    }
    let missing = || format!("No task {id}. Call list_tasks for the ids.");
    let tasks = list(project, "tasks");
    if let Some(i) = tasks.iter().position(|t| board::reference(project, t).to_lowercase() == wanted) {
        return Ok(i);
    }
    let mut hits = (0..tasks.len()).filter(|i| text(&tasks[*i], "id").to_lowercase().starts_with(&wanted));
    match (hits.next(), hits.next()) {
        (Some(i), None) => Ok(i),
        (Some(_), _) => Err(format!("Id {id} matches several tasks; use its {}- id.", text(project, "key"))),
        _ => Err(missing()),
    }
}

fn named(project: &Value, key: &str, name: &str) -> Option<Value> {
    list(project, key).iter().find(|c| text(c, "name").to_lowercase() == name.to_lowercase()).map(|c| c["id"].clone())
}

/// "YYYY-MM-DD" as the start of that day here, in the form of projects.json.
fn date(day: &str) -> Option<String> {
    let start = NaiveDate::parse_from_str(day, "%Y-%m-%d").ok()?.and_time(NaiveTime::MIN);
    Some(start.and_local_timezone(Local).earliest()?.with_timezone(&Utc).to_rfc3339_opts(SecondsFormat::Secs, true))
}

fn day(date: &str) -> String {
    date.parse::<DateTime<Local>>().map_or(date.into(), |d| d.format("%Y-%m-%d").to_string())
}

fn add_task(store: &mut Store, project: &str, client: &str, a: &Value) -> Result<String, String> {
    let title = arg(a, "title");
    if title.is_empty() {
        return Err("A task needs a title.".into());
    }
    let p = store.project(project)?;
    if let Some(same) = list(p, "tasks").iter().find(|t| t["title"] == title.as_str() && !board::closed(t)) {
        return Ok(format!("Already on the board as {} ({}); nothing added.", board::reference(p, same), text(same, "status")));
    }
    store.edit(project, client, |p| {
        let task = board::new_task(&title, "inbox", &format!("From {client}"), &arg(a, "detail"));
        let id = text(&task, "id").to_string();
        list_mut(p, "tasks").push(task);
        fields(p, &id, a).map(drop)
    })?;
    let p = store.project(project)?;
    Ok(format!("Filed as {} in From agents.", board::reference(p, list(p, "tasks").last().unwrap())))
}

fn update_task(store: &mut Store, project: &str, client: &str, terminal: &str, a: &Value) -> Result<String, String> {
    store.edit(project, client, |p| {
        let i = lookup(p, &arg(a, "id"))?;
        let id = text(&p["tasks"][i], "id").to_string();
        let (status, comment) = (arg(a, "status"), arg(a, "comment"));
        if !status.is_empty() && (status == "inbox" || !board::STATUSES.iter().any(|s| s.0 == status)) {
            return Err("Status must be backlog, ready, dev, review, done, canceled.".into());
        }
        if !fields(p, &id, a)? && status.is_empty() && comment.is_empty() {
            return Err("Nothing to change: give status, a field or a comment.".into());
        }
        let task = &mut p["tasks"][i];
        if !status.is_empty() {
            task["status"] = status.as_str().into();
            if status == "dev" && !terminal.is_empty() {
                task["session"] = json!({ "id": terminal, "name": client });
            }
        }
        if !comment.is_empty() {
            board::comment(task, client, &comment);
        }
        let task = &p["tasks"][i];
        let mut said = format!("{} is now in {}.", board::reference(p, task), board::status_title(text(task, "status")));
        let blockers = board::open_blockers(list(p, "tasks"), &id);
        if status == "dev" && !blockers.is_empty() {
            let refs: Vec<_> = blockers.iter().map(|b| board::reference(p, b)).collect();
            said += &format!(" Note: blocked by {}.", refs.join(", "));
        }
        Ok(said)
    })
}

/// Sets priority, labels, estimate, parent, blocked_by, assignee, cycle and milestone where given; false when none was.
fn fields(p: &mut Value, id: &str, a: &Value) -> Result<bool, String> {
    let mut any = false;
    for key in ["priority", "labels", "estimate", "parent", "blocked_by", "assignee", "cycle", "milestone"] {
        let value = arg(a, key);
        if a[key].is_null() || (value.is_empty() && key != "labels") {
            continue;
        }
        any = true;
        let low = value.to_lowercase();
        let none = low == "none";
        let new: Option<Value> = match key {
            "priority" if board::PRIORITIES.contains(&low.as_str()) => Some(low.into()),
            "priority" => return Err("Priority must be none, low, medium, high or urgent.".into()),
            "labels" => Some(board::labels(&value).into()),
            _ if none && key == "blocked_by" => {
                board::unblock(list_mut(p, "tasks"), id);
                continue;
            }
            _ if none => None,
            "estimate" => match low.parse::<u64>() {
                Ok(e) if [1, 2, 3, 5, 8].contains(&e) => Some(e.into()),
                _ => return Err("Estimate must be 1, 2, 3, 5, 8 or none.".into()),
            },
            "parent" => {
                let parent = &list(p, "tasks")[lookup(p, &value)?];
                if !board::can_set_parent(list(p, "tasks"), text(parent, "id"), id) {
                    return Err(format!("{} cannot be its parent: that would make a loop.", board::reference(p, parent)));
                }
                Some(parent["id"].clone())
            }
            "blocked_by" => {
                for blocker in value.split(',') {
                    let by = text(&list(p, "tasks")[lookup(p, blocker)?], "id").to_string();
                    board::block(list_mut(p, "tasks"), id, &by)?;
                }
                continue;
            }
            "assignee" => Some(match low.as_str() {
                "owner" | "me" => board::ME.into(),
                "claude" => "".into(),
                _ if is_name(&value) => value.into(),
                _ => return Err("Assignee must be owner, claude, a /command, an agent name or none.".into()),
            }),
            _ => Some(named(p, &format!("{key}s"), &value).ok_or(format!("No {key} {value}. add_{key} creates it."))?),
        };
        set(board::task_mut(p, id)?, key, new);
    }
    Ok(any)
}

/// A name Claude Code could give a command ("/work") or an agent.
fn is_name(name: &str) -> bool {
    let name = name.strip_prefix('/').unwrap_or(name);
    name.starts_with(|c: char| c.is_ascii_alphanumeric() || c == '_') && name.chars().all(|c| c.is_ascii_alphanumeric() || "_.:-".contains(c))
}

fn short(name: &str) -> String {
    name.chars().take(100).collect()
}

fn add_cycle(p: &mut Value, a: &Value) -> Result<String, String> {
    let name = arg(a, "name");
    if name.is_empty() {
        return Err("A cycle needs a name.".into());
    }
    if named(p, "cycles", &name).is_some() {
        return Ok(format!("Cycle {name} exists; nothing added."));
    }
    let mut cycle = json!({ "id": board::new_id(), "name": short(&name) });
    set(&mut cycle, "goal", given(&arg(a, "goal")));
    if !(arg(a, "start") + &arg(a, "end")).is_empty() {
        let (Some(start), Some(end)) = (date(&arg(a, "start")), date(&arg(a, "end"))) else {
            return Err("Give start and end as YYYY-MM-DD with start not after end, or neither.".into());
        };
        if start > end {
            return Err("Give start and end as YYYY-MM-DD with start not after end, or neither.".into());
        }
        cycle["start"] = start.into();
        cycle["end"] = end.into();
    }
    list_mut(p, "cycles").push(cycle);
    Ok(format!("Added cycle {name} as number {}. Give tasks to it with add_task's cycle.", list(p, "cycles").len()))
}

fn add_milestone(p: &mut Value, a: &Value) -> Result<String, String> {
    let name = arg(a, "name");
    if name.is_empty() {
        return Err("A milestone needs a name.".into());
    }
    if named(p, "milestones", &name).is_some() {
        return Ok(format!("Milestone {name} exists; nothing added."));
    }
    let mut milestone = json!({ "id": board::new_id(), "name": short(&name) });
    set(&mut milestone, "detail", given(&arg(a, "description")));
    if !arg(a, "target").is_empty() {
        milestone["target"] = date(&arg(a, "target")).ok_or("Give target as YYYY-MM-DD.")?.into();
    }
    list_mut(p, "milestones").push(milestone);
    Ok(format!("Added milestone {name}."))
}

fn propose_decision(p: &mut Value, client: &str, a: &Value) -> Result<String, String> {
    let title: String = arg(a, "title").chars().take(300).collect();
    if title.is_empty() {
        return Err("A decision needs a title.".into());
    }
    if let Some(same) = list(p, "decisions").iter().find(|d| d["title"] == title.as_str()) {
        return Ok(format!("Already recorded as {}; nothing added.", text(same, "status")));
    }
    list_mut(p, "decisions").push(json!({
        "id": board::new_id(), "title": title, "rationale": arg(a, "rationale"), "status": "proposed",
        "source": format!("From {client}"), "createdAt": board::now(),
    }));
    Ok("Recorded as proposed. The owner accepts or rejects it in Architect.".into())
}

// MARK: a task as agents read it

fn list_tasks(p: &Value, status: &str) -> Result<String, String> {
    if !status.is_empty() && !board::STATUSES.iter().any(|s| s.0 == status) {
        return Err(format!("Unknown status \"{status}\". Use {}.", board::STATUSES.map(|s| s.0).join(", ")));
    }
    let lines: Vec<_> = list(p, "tasks").iter().filter(|t| status.is_empty() || t["status"] == status).map(|t| line(p, t)).collect();
    Ok(if lines.is_empty() { "No tasks.".into() } else { lines.join("\n") })
}

fn name_of<'a>(p: &'a Value, key: &str, id: &Value) -> Option<&'a str> {
    list(p, key).iter().find(|c| c["id"] == *id && id.is_string()).map(|c| text(c, "name"))
}

/// Id, column with priority, a blocked mark and the cycle, title.
fn line(p: &Value, t: &Value) -> String {
    let mut marks = vec![text(t, "status").to_string()];
    marks.extend(Some(text(t, "priority")).filter(|p| !["", "none"].contains(p)).map(Into::into));
    if !board::open_blockers(list(p, "tasks"), text(t, "id")).is_empty() {
        marks.push("blocked".into());
    }
    marks.extend(name_of(p, "cycles", &t["cycle"]).map(|c| format!("cycle {c}")));
    format!("{} [{}] {}", board::reference(p, t), marks.join(" "), text(t, "title"))
}

fn detail(p: &Value, t: &Value) -> String {
    let mut head = vec![text(t, "status").to_string()];
    head.extend(Some(text(t, "priority")).filter(|p| !["", "none"].contains(p)).map(Into::into));
    head.extend(t["estimate"].as_u64().map(|e| format!("{e}pt")));
    head.extend(t["dueDate"].as_str().map(|d| format!("due {}", day(d))));
    head.extend(t["assignee"].as_str().map(|a| format!("assignee {}", if a == board::ME { "owner".into() } else { board::assignee_title(a) })));
    let mut out = vec![format!("{} [{}] {}", board::reference(p, t), head.join(", "), text(t, "title"))];
    out.extend(name_of(p, "cycles", &t["cycle"]).map(|c| format!("Cycle: {c}")));
    out.extend(name_of(p, "milestones", &t["milestone"]).map(|m| format!("Milestone: {m}")));
    let labels: Vec<_> = list(t, "labels").iter().filter_map(Value::as_str).collect();
    if !labels.is_empty() {
        out.push(format!("Labels: {}", labels.join(", ")));
    }
    let tasks = list(p, "tasks");
    out.extend(board::find(tasks, text(t, "parent")).map(|parent| format!("Parent: {}", line(p, parent))));
    out.extend(board::links(tasks, text(t, "id")).iter().map(|(kind, other)| format!("{kind}: {}", line(p, other))));
    let subs: Vec<_> = tasks.iter().filter(|s| s["parent"] == t["id"]).collect();
    if !subs.is_empty() {
        let counted = subs.iter().filter(|s| s["status"] != "canceled").count();
        out.push(format!("Sub-tasks {}/{counted}:", subs.iter().filter(|s| s["status"] == "done").count()));
        out.extend(subs.iter().map(|s| format!("  {}", line(p, s))));
    }
    out.extend(t["detail"].as_str().map(|d| format!("\n{d}")));
    let activity = list(t, "activity");
    if !activity.is_empty() {
        out.push("\nActivity:".into());
        out.extend(activity[activity.len().saturating_sub(5)..].iter().map(|a| {
            let what = a["comment"].as_str().map_or(text(a, "what").into(), |c| format!("\u{201C}{c}\u{201D}"));
            format!("- {} {}: {what}", day(text(a, "date")), text(a, "who"))
        }));
    }
    out.join("\n")
}

/// The open tasks, at most 20 with work in progress first, and the board rule: a hook prints it into the context of
/// a session that starts.
fn session_start(p: &Value) -> String {
    let rank = |t: &Value| ["dev", "ready", "review", "inbox", "backlog"].iter().position(|s| t["status"] == *s);
    let mut open: Vec<_> = list(p, "tasks").iter().filter(|t| !board::closed(t)).collect();
    open.sort_by_key(|t| rank(t).unwrap_or(9)); // stable, so the order of the board stays within a column
    let mut out = if open.is_empty() {
        "No open tasks on this project's Architect board.".to_string()
    } else {
        let lines: Vec<_> = open.iter().take(20).map(|t| line(p, t)).collect();
        format!("Open tasks on this project's Architect board (id [column] title):\n{}", lines.join("\n"))
    };
    if open.len() > 20 {
        out += &format!("\n… and {} more: list_tasks shows them all.", open.len() - 20);
    }
    out + "\n" + BOARD_RULE + "\n"
}

// MARK: tasks and plans from hooks

struct Item {
    /// Identifies the item within its session.
    key: String,
    title: String,
    detail: String,
    completed: bool,
}

fn items(hook: &Value) -> Vec<Item> {
    let input = &hook["tool_input"];
    let id = |v: &Value| match v {
        Value::String(s) => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    };
    match text(hook, "tool_name") {
        "TaskCreate" => id(&hook["tool_response"]["task"]["id"])
            .map(|id| Item { key: format!("task:{id}"), title: text(input, "subject").into(), detail: text(input, "description").into(), completed: false })
            .into_iter().collect(),
        "TaskUpdate" if input["status"] == "completed" => id(&input["taskId"])
            .map(|id| Item { key: format!("task:{id}"), title: String::new(), detail: String::new(), completed: true })
            .into_iter().collect(),
        "TodoWrite" => list(input, "todos").iter().map(|t| {
            let title = text(t, "content");
            Item { key: format!("todo:{title}"), title: title.into(), detail: String::new(), completed: t["status"] == "completed" }
        }).collect(),
        "ExitPlanMode" => plan_steps(text(input, "plan")).into_iter()
            .map(|title| Item { key: format!("plan:{title}"), title, detail: text(input, "plan").into(), completed: false }).collect(),
        _ => vec![],
    }
}

/// The top-level "1. step" lines of a plan, at most 20; a plan without any is one task named after its first heading.
fn plan_steps(plan: &str) -> Vec<String> {
    let step = |line: &str| {
        let rest = line.trim_start_matches(|c: char| c.is_ascii_digit());
        let text = rest.strip_prefix(['.', ')'])?;
        (rest.len() < line.len() && text.starts_with(char::is_whitespace) && !text.trim().is_empty()).then(|| text.trim().replace("**", ""))
    };
    let steps: Vec<_> = plan.lines().filter_map(step).take(20).collect();
    if !steps.is_empty() {
        return steps;
    }
    let first = plan.lines().find(|l| l.starts_with('#')).or(plan.lines().find(|l| !l.trim().is_empty()));
    first.map(|l| l.trim_start_matches('#').trim().to_string()).filter(|t| !t.is_empty()).into_iter().collect()
}

fn capture(store: &mut Store, project: &str, hook: &Value) {
    let session = text(hook, "session_id");
    let who = format!("claude · {}", session.chars().take(8).collect::<String>());
    let saved = store.edit(project, &who, |p| {
        let tasks = list_mut(p, "tasks");
        for item in items(hook) {
            let key = format!("{session}:{}", item.key);
            if let Some(t) = tasks.iter_mut().find(|t| t["agentKey"] == key.as_str()) {
                if item.completed {
                    t["status"] = "done".into(); // never moves one the owner placed otherwise
                }
            } else if !item.completed && !item.title.is_empty() {
                let mut task = board::new_task(&item.title, "inbox", &format!("From {who}"), &item.detail);
                task["agentKey"] = key.into();
                tasks.push(task);
            }
        }
        Ok(())
    });
    if let Err(e) = saved {
        eprintln!("architect: {e}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::tests::home;

    fn ask(store: &mut Store, cwd: &Path, tool: &str, args: Value) -> (String, bool) {
        let answer = handle(store, &json!({ "architect_mcp": tool, "args": args, "client": "claude-code", "cwd": cwd, "terminal": "T1" })).unwrap();
        let answer: Value = serde_json::from_str(&answer).unwrap();
        (text(&answer, "text").into(), answer["error"].as_bool().unwrap())
    }

    #[test]
    fn every_tool_answers_as_the_mac_app_does() {
        let home = home();
        let dir = home.join("Architect");
        std::fs::create_dir_all(dir.join("deep")).unwrap();
        let mut s = Store::open(&home).unwrap();
        let id = s.add_project(dir.to_str().unwrap()).unwrap();
        let ok = |s: &mut Store, tool, args| {
            let (text, error) = ask(s, &dir.join("deep"), tool, args);
            assert!(!error, "{tool}: {text}");
            text
        };
        assert_eq!(ok(&mut s, "list_tasks", json!({})), "No tasks.");
        assert_eq!(ok(&mut s, "add_cycle", json!({ "name": "Wave 1", "start": "2026-01-05", "end": "2026-01-09" })), "Added cycle Wave 1 as number 1. Give tasks to it with add_task's cycle.");
        assert_eq!(ok(&mut s, "add_milestone", json!({ "name": "First" })), "Added milestone First.");
        assert_eq!(ok(&mut s, "add_task", json!({ "title": "One", "detail": "Why" })), "Filed as ARC-1 in From agents.");
        assert_eq!(ok(&mut s, "add_task", json!({ "title": "One" })), "Already on the board as ARC-1 (inbox); nothing added.");
        assert_eq!(ok(&mut s, "add_task", json!({ "title": "Two", "blocked_by": "arc-1", "priority": "High", "cycle": "wave 1", "milestone": "First", "estimate": 3, "parent": "ARC-1", "labels": "a, b", "assignee": "owner" })), "Filed as ARC-2 in From agents.");
        assert_eq!(ok(&mut s, "list_tasks", json!({})), "ARC-1 [inbox] One\nARC-2 [inbox high blocked cycle Wave 1] Two");
        assert_eq!(ok(&mut s, "update_task", json!({ "id": "ARC-2", "status": "dev", "comment": "On it" })), "ARC-2 is now in In dev. Note: blocked by ARC-1.");
        assert_eq!(s.project(&id).unwrap()["tasks"][1]["session"]["id"], "T1");
        assert_eq!(ok(&mut s, "comment_task", json!({ "id": "ARC-1", "text": "Hm" })), "Commented on ARC-1.");
        let two = ok(&mut s, "get_task", json!({ "id": "ARC-2" }));
        assert!(two.starts_with("ARC-2 [dev, high, 3pt, assignee owner] Two\nCycle: Wave 1\nMilestone: First\nLabels: a, b\nParent: ARC-1 [inbox] One\nBlocked by: ARC-1 [inbox] One\n\nActivity:"), "{two}");
        assert!(two.contains("claude-code: \u{201C}On it\u{201D}"), "{two}");
        assert!(ok(&mut s, "get_task", json!({ "id": "ARC-1" })).contains("Sub-tasks 0/1:\n  ARC-2"));
        ok(&mut s, "update_task", json!({ "id": "ARC-2", "blocked_by": "none", "priority": "none" }));
        assert_eq!(ok(&mut s, "list_tasks", json!({ "status": "dev" })), "ARC-2 [dev cycle Wave 1] Two");
        ok(&mut s, "propose_decision", json!({ "title": "Use Rust", "rationale": "x" }));
        assert_eq!(ok(&mut s, "propose_decision", json!({ "title": "Use Rust" })), "Already recorded as proposed; nothing added.");

        let saved = s.projects().to_vec();
        for (tool, args) in [
            ("add_task", json!({})), ("add_task", json!({ "title": "X", "priority": "huge" })), ("add_task", json!({ "title": "X", "cycle": "No" })),
            ("update_task", json!({ "id": "ARC-1" })), ("update_task", json!({ "id": "ARC-9", "status": "dev" })), ("update_task", json!({ "id": "ARC-1", "status": "inbox" })),
            ("update_task", json!({ "id": "ARC-1", "parent": "ARC-2" })), ("update_task", json!({ "id": "ARC-1", "blocked_by": "ARC-1" })),
            ("update_task", json!({ "id": "ARC-1", "assignee": "a; rm" })), ("add_cycle", json!({ "name": "C", "start": "2026-01-09", "end": "2026-01-05" })),
            ("get_task", json!({})), ("comment_task", json!({ "id": "ARC-1" })), ("nope", json!({})),
        ] {
            assert!(ask(&mut s, &dir, tool, args.clone()).1, "{tool} {args}");
        }
        assert!(ask(&mut s, &home, "list_tasks", json!({})).1, "a folder that is no project");
        assert_eq!(s.projects(), saved, "a refused call changes nothing");
        drop(s);
        std::fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn hooks_file_tasks_and_hand_over_the_board() {
        let home = home();
        let dir = home.join("web");
        std::fs::create_dir_all(&dir).unwrap();
        let mut s = Store::open(&home).unwrap();
        let id = s.add_project(dir.to_str().unwrap()).unwrap();
        let hook = |s: &mut Store, tool: &str, input: Value| {
            handle(s, &json!({ "architect_hook": { "hook_event_name": "PostToolUse", "cwd": dir, "session_id": "12345678-9", "tool_name": tool, "tool_input": input, "tool_response": { "task": { "id": 4 } } } }))
        };
        assert!(hook(&mut s, "TaskCreate", json!({ "subject": "From a hook" })).is_none());
        hook(&mut s, "TaskUpdate", json!({ "taskId": "4", "status": "completed" }));
        for _ in 0..2 {
            hook(&mut s, "ExitPlanMode", json!({ "plan": "# Plan\n1. **First**\n   2. nested\n2) Second\n3.no" }));
        }
        let p = s.project(&id).unwrap();
        let tasks: Vec<_> = list(p, "tasks").iter().map(|t| (text(t, "title"), text(t, "status"))).collect();
        assert_eq!(tasks, [("From a hook", "done"), ("First", "inbox"), ("Second", "inbox")]);
        assert_eq!(plan_steps("\n## Only a heading\ntext"), ["Only a heading"]);

        let start = handle(&mut s, &json!({ "architect_hook": { "hook_event_name": "SessionStart", "cwd": dir } })).unwrap();
        assert!(start.starts_with("Open tasks on this project's Architect board (id [column] title):\nWEB-2 [inbox] First\nWEB-3 [inbox] Second\nBefore you plan"), "{start}");
        assert!(handle(&mut s, &json!({ "architect_hook": { "hook_event_name": "SessionStart", "cwd": home } })).is_none());
        drop(s);
        std::fs::remove_dir_all(home).unwrap();
    }
}
