//! What Claude does in each terminal, told by its hooks (the Mac app's Agents/WorkStatus.swift), the notices about it,
//! the earlier Claude sessions of a project that can be resumed, and the settings of a terminal's shell.

use crate::board::text;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::Mutex;
use std::time::SystemTime;
use tauri::{AppHandle, Emitter, State};
use tauri_plugin_notification::NotificationExt;

/// The status of each terminal that sent an event.
static STATUS: Mutex<BTreeMap<String, &'static str>> = Mutex::new(BTreeMap::new());

/// The status after one hook event. Claude Code has no event for "the owner answered", so leaving needsInput takes
/// the next event of any kind, or a key typed into the terminal.
fn after(event: &str, source: &str, old: Option<&str>) -> &'static str {
    match event {
        "UserPromptSubmit" => "working",
        "Notification" => "needsInput", // the hook's matcher lets only questions through
        "Stop" | "StopFailure" | "Interrupt" => "ready",
        "SessionEnd" => "exited",
        // A compaction starts a session in the middle of a turn; any other start waits for its first prompt.
        "SessionStart" if source != "compact" => "ready",
        // A tool or subagent finished: the turn goes on, unless it had already ended.
        _ => match old {
            Some("ready") => "ready",
            Some("exited") => "exited",
            _ => "working",
        },
    }
}

/// What the window is told about a message of link.rs, when it is a hook from one of our terminals.
fn status(all: &mut BTreeMap<String, &'static str>, message: &Value) -> Option<Value> {
    let (terminal, hook) = (text(message, "architect_terminal"), &message["architect_hook"]);
    let event = text(hook, "hook_event_name");
    if terminal.is_empty() || event.is_empty() {
        return None;
    }
    let old = all.get(terminal).copied();
    let new = after(event, text(hook, "source"), old);
    all.insert(terminal.to_string(), new);
    Some(json!({ "terminal": terminal, "status": new, "event": event, "session": text(hook, "session_id"), "reason": text(hook, "reason") }))
}

pub fn hook(app: &AppHandle, message: &Value) {
    if let Some(told) = status(&mut STATUS.lock().unwrap(), message) {
        let _ = app.emit("work-status", told);
    }
}

/// The last status of each terminal, for a window that opens later than the events.
#[tauri::command]
pub fn work_statuses() -> BTreeMap<String, &'static str> {
    STATUS.lock().unwrap().clone()
}

#[tauri::command(async)]
pub fn notify(app: AppHandle, title: String, body: String, sound: bool) -> Result<(), String> {
    let mut notice = app.notification().builder().title(title).body(body);
    if sound {
        notice = notice.sound("Default");
    }
    notice.show().map_err(|e| e.to_string())
}

/// Gives a project that an earlier version connected the hooks of this one.
#[tauri::command(async)]
pub fn update_hooks(store: State<crate::Shared>, id: String) -> Result<(), String> {
    crate::connect::update(&crate::folder_of(&store, &id)?, &crate::exe()?)
}

// MARK: earlier sessions

/// How much of each end of a transcript is read: they grow to many megabytes.
const END: u64 = 64 * 1024;

/// The first and the last lines of a file.
fn ends(file: &Path) -> std::io::Result<(String, String)> {
    let mut f = std::fs::File::open(file)?;
    let length = f.metadata()?.len();
    let mut head = vec![];
    (&mut f).take(END).read_to_end(&mut head)?;
    let mut tail = vec![];
    f.seek(SeekFrom::Start(length.saturating_sub(END)))?;
    f.take(END).read_to_end(&mut tail)?;
    Ok((String::from_utf8_lossy(&head).into_owned(), String::from_utf8_lossy(&tail).into_owned()))
}

/// The newest title Claude or the owner gave it, else what was first asked. None for a session nobody asked anything.
fn title(head: &str, tail: &str) -> Option<String> {
    let lines = |s: &'_ str| s.lines().filter_map(|l| serde_json::from_str::<Value>(l).ok()).collect::<Vec<_>>();
    let (head, tail) = (lines(head), lines(tail));
    let asked = head.iter().filter(|l| l["type"] == "user" && l["isMeta"] != true && l["isSidechain"] != true).find_map(|l| {
        let content = &l["message"]["content"];
        let said = content.as_str().or_else(|| content.as_array()?.iter().find_map(|b| b["text"].as_str()))?.trim();
        (!said.is_empty() && !said.starts_with('<')).then(|| said.to_string())
    });
    let named = |kind: &str, key: &str| {
        tail.iter().rev().chain(head.iter().rev()).find(|l| l["type"] == kind).and_then(|l| l[key].as_str()).map(String::from)
    };
    let title = named("custom-title", "customTitle").or_else(|| named("ai-title", "aiTitle")).or_else(|| named("summary", "summary"));
    Some(title.or(asked)?.lines().next().unwrap_or_default().chars().take(100).collect())
}

/// The name Claude Code gives a folder's transcripts: every character that is not a letter or digit as "-".
fn folder_name(folder: &str) -> String {
    folder.encode_utf16().map(|c| char::from_u32(c.into()).filter(char::is_ascii_alphanumeric).unwrap_or('-')).collect()
}

/// The 30 newest sessions in a folder of transcripts.
fn sessions(folder: &Path) -> Vec<Value> {
    let mut files: Vec<(SystemTime, std::path::PathBuf)> = std::fs::read_dir(folder)
        .into_iter()
        .flatten()
        .filter_map(|e| Some(e.ok()?.path()))
        .filter(|p| p.extension().is_some_and(|x| x == "jsonl") && p.file_stem().and_then(|s| s.to_str()).is_some_and(|s| uuid::Uuid::try_parse(s).is_ok()))
        .filter_map(|p| Some((p.metadata().ok()?.modified().ok()?, p)))
        .collect();
    files.sort_by(|a, b| b.0.cmp(&a.0));
    files
        .into_iter()
        .filter_map(|(date, file)| {
            let (head, tail) = ends(&file).ok()?;
            let date = chrono::DateTime::<chrono::Utc>::from(date).to_rfc3339_opts(chrono::SecondsFormat::Secs, true);
            Some(json!({ "id": file.file_stem()?.to_str()?, "title": title(&head, &tail)?, "date": date }))
        })
        .take(30)
        .collect()
}

#[tauri::command(async)]
pub fn claude_sessions(store: State<crate::Shared>, id: String) -> Result<Vec<Value>, String> {
    let folder = crate::folder_of(&store, &id)?;
    // ponytail: Claude Code shortens the name of a very long path and adds a hash; those are not found
    Ok(sessions(&crate::scans::claude_dir().join("projects").join(folder_name(&folder.to_string_lossy()))))
}

// MARK: the shell

/// What the settings say a new terminal starts; None keeps the app's own choice.
pub struct ShellSettings {
    pub shell: Option<String>,
    pub args: Option<Vec<String>>,
    pub env: Vec<(String, String)>,
}

pub fn shell_settings() -> ShellSettings {
    read_shell(&crate::settings::settings().unwrap_or_default())
}

fn read_shell(all: &serde_json::Map<String, Value>) -> ShellSettings {
    let get = |key: &str| all.get(key).unwrap_or(&Value::Null);
    let strings = |v: &Value| v.as_array().map(|a| a.iter().filter_map(|s| s.as_str().map(String::from)).collect());
    ShellSettings {
        shell: get("terminal.shell").as_str().map(str::trim).filter(|s| !s.is_empty()).map(String::from),
        args: strings(get("terminal.shellArgs")),
        env: get("terminal.env")
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string())))
            .filter(|(k, _)| !k.is_empty() && !k.contains(['=', '\0']))
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The sequence of the Mac app's CheckWorkStatus.swift.
    #[test]
    fn follows_the_hooks() {
        let mut all = BTreeMap::new();
        let mut at = |terminal: &str, name: &str, source: &str| {
            let hook = json!({ "hook_event_name": name, "source": source, "session_id": "s" });
            status(&mut all, &json!({ "architect_terminal": terminal, "architect_hook": hook })).map(|v| text(&v, "status").to_string())
        };
        for (name, source, wanted) in [
            ("SessionStart", "startup", "ready"), ("UserPromptSubmit", "", "working"), ("Notification", "", "needsInput"),
            ("PostToolUse", "", "working"), ("Notification", "", "needsInput"), ("SessionStart", "compact", "working"),
            ("Stop", "", "ready"), ("SubagentStop", "", "ready"), ("UserPromptSubmit", "", "working"), ("Interrupt", "", "ready"),
            ("UserPromptSubmit", "", "working"), ("StopFailure", "", "ready"), ("SessionEnd", "", "exited"),
        ] {
            assert_eq!(at("A", name, source).as_deref(), Some(wanted), "{name}");
        }
        assert_eq!(at("B", "SubagentStop", "").as_deref(), Some("working"));
        assert_eq!(at("", "Stop", ""), None, "a Claude outside our terminals");
    }

    #[test]
    fn lists_sessions_from_transcripts() {
        let home = crate::store::tests::home();
        let file = |n: u8, lines: &[Value]| {
            let text: String = lines.iter().map(|l| format!("{l}\r\n")).collect();
            std::fs::write(home.join(format!("00000000-0000-4000-8000-00000000000{n}.jsonl")), text).unwrap();
        };
        let user = |said: Value| json!({ "type": "user", "message": { "content": said } });
        let filler = json!({ "type": "attachment", "x": "y".repeat(3 * END as usize) });
        file(1, &[json!({ "type": "mode" }), user("<command-name>/clear</command-name>".into()), user(json!([{ "type": "text", "text": "Fix the bug\nplease" }]))]);
        file(2, &[user("hello".into()), filler, json!({ "type": "ai-title", "aiTitle": "A long one" })]);
        file(3, &[json!({ "type": "mode" })]);
        std::fs::write(home.join("notes.jsonl"), format!("{}\n", user("no".into()))).unwrap();
        let mut titles: Vec<_> = sessions(&home).iter().map(|s| text(s, "title").to_string()).collect();
        titles.sort();
        assert_eq!(titles, ["A long one", "Fix the bug"]);
        assert_eq!(folder_name(r"C:\Users\Ann\my.app 🎉"), "C--Users-Ann-my-app---");
        assert!(sessions(&home.join("none")).is_empty());
        std::fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn reads_the_shell_settings() {
        let all = json!({ "terminal.shell": " ", "terminal.env": { "A": "1", "B=": "2", "C": 3 } });
        let s = read_shell(all.as_object().unwrap());
        assert!(s.shell.is_none() && s.args.is_none());
        assert_eq!(s.env, [("A".to_string(), "1".to_string())]);
    }
}
