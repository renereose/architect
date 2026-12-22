//! Sets a project folder up for Claude Code: our hooks and tool permission in .claude/settings.local.json, and our
//! MCP server through `claude mcp add` in the local scope. Every other key and hook is left alone, and a file that is
//! not the JSON we expect is not touched.

use crate::board::{list, text};
use serde_json::{Map, Value, json};
use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::process::Command;

const PERMISSION: &str = "mcp__architect";
/// Event and matcher. All but the first two are for a terminal's work status (work.rs); SessionEnd also so that a
/// session ended on purpose is not offered for resuming.
const EVENTS: [(&str, Option<&str>); 9] = [
    ("PostToolUse", Some("TodoWrite|TaskCreate|TaskUpdate|ExitPlanMode")), ("SessionStart", None),
    ("SubagentStop", None), ("UserPromptSubmit", None), ("Stop", None), ("StopFailure", None), ("Interrupt", None),
    ("Notification", Some("permission_prompt|elicitation_dialog|agent_needs_input")), ("SessionEnd", None),
];

/// A command that opens no console window of its own, as the app has none to share.
pub fn quiet(program: impl AsRef<std::ffi::OsStr>) -> Command {
    #[allow(unused_mut)]
    let mut c = Command::new(program);
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut c, 0x0800_0000); // CREATE_NO_WINDOW
    c
}

/// Whether a variable comes from a Claude Code session that started the app. Above all its CLAUDE_CONFIG_DIR must
/// not decide which account a project uses.
pub fn is_claudes_own(variable: &str) -> bool {
    matches!(variable, "CLAUDECODE" | "CLAUDE_CONFIG_DIR" | "CLAUDE_PID") || variable.starts_with("CLAUDE_CODE_")
}

/// A program on the PATH, the first of `names` that is found.
pub fn find_program(names: &[&str]) -> Option<PathBuf> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    names.iter().find_map(|n| std::env::split_paths(&path).map(|d| d.join(n)).find(|f| f.is_file()))
}

/// Claude Code: on the PATH, or where its own installer puts it.
pub fn find_claude() -> Result<PathBuf, String> {
    let names: &[&str] = if cfg!(windows) { &["claude.exe", "claude.cmd"] } else { &["claude"] };
    find_program(names)
        .or_else(|| std::env::home_dir().map(|h| h.join(".local/bin").join(names[0])).filter(|f| f.is_file()))
        .ok_or("Claude Code was not found. Install it, then start Architect again.".into())
}

fn settings(folder: &Path) -> PathBuf {
    folder.join(".claude").join("settings.local.json")
}

pub fn is_connected(folder: &Path, exe: &Path) -> bool {
    read(&settings(folder)).is_ok_and(|root| {
        let command = exe.to_string_lossy();
        list(&root["hooks"], "SessionStart").iter().flat_map(|g| list(g, "hooks")).any(|h| is_ours(h) && h["command"] == *command)
    })
}

/// Writes this version's hooks into a connected project that has other ones.
pub fn update(folder: &Path, exe: &Path) -> Result<(), String> {
    if !is_connected(folder, exe) {
        return Ok(());
    }
    let file = settings(folder);
    let before = read(&file)?;
    let after = install(before.clone(), exe).ok_or_else(|| odd(&file))?;
    if after == before { Ok(()) } else { write(&file, after) }
}

pub fn connect(folder: &Path, exe: &Path) -> Result<(), String> {
    let claude = find_claude()?;
    let file = settings(folder);
    write(&file, install(read(&file)?, exe).ok_or_else(|| odd(&file))?)?;
    let _ = register(&claude, folder, &["remove", "--scope", "local", "architect"]); // fails when it was not there
    let exe = exe.to_string_lossy();
    let mut add = vec!["add", "--scope", "local", "architect"];
    let home = std::env::var("ARCHITECT_HOME").map(|h| format!("ARCHITECT_HOME={h}")).unwrap_or_default();
    if !home.is_empty() {
        add.extend(["-e", &home]);
    }
    add.extend(["--", &exe, "--mcp"]);
    register(&claude, folder, &add).inspect_err(|_| {
        let _ = disconnect(folder); // so that it does not look connected
    })
}

pub fn disconnect(folder: &Path) -> Result<(), String> {
    let file = settings(folder);
    if file.exists() {
        let root = uninstall(read(&file)?);
        if root.as_object().is_some_and(Map::is_empty) {
            fs::remove_file(&file).map_err(|e| e.to_string())?;
        } else {
            write(&file, root)?;
        }
    }
    if let Ok(claude) = find_claude() {
        let _ = register(&claude, folder, &["remove", "--scope", "local", "architect"]);
    }
    Ok(())
}

fn register(claude: &Path, folder: &Path, args: &[&str]) -> Result<(), String> {
    let mut c = quiet(claude);
    std::env::vars_os().filter(|(k, _)| is_claudes_own(&k.to_string_lossy())).for_each(|(k, _)| {
        c.env_remove(k);
    });
    let out = c.arg("mcp").args(args).current_dir(folder).output().map_err(|e| format!("Could not start Claude Code: {e}"))?;
    if out.status.success() {
        return Ok(());
    }
    Err(format!("Claude Code did not take Architect's MCP server: {}", String::from_utf8_lossy(&out.stderr).trim()))
}

fn odd(file: &Path) -> String {
    format!("{} is not the JSON Architect expects, so it was left alone.", file.display())
}

/// A missing file is an empty object.
fn read(file: &Path) -> Result<Value, String> {
    match fs::read(file) {
        Ok(data) => serde_json::from_slice(&data).ok().filter(Value::is_object).ok_or_else(|| odd(file)),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(json!({})),
        Err(e) => Err(format!("Could not read {}: {e}", file.display())),
    }
}

fn write(file: &Path, root: Value) -> Result<(), String> {
    let save = || {
        fs::create_dir_all(file.parent().unwrap())?;
        crate::store::write(file, &serde_json::to_vec_pretty(&root)?)
    };
    save().map_err(|e: std::io::Error| format!("Could not save {}: {e}", file.display()))
}

fn is_ours(hook: &Value) -> bool {
    text(hook, "command").to_lowercase().contains("architect") && list(hook, "args").iter().any(|a| a == "--hook")
}

/// None when the file has something else where hooks or permissions go.
fn install(root: Value, exe: &Path) -> Option<Value> {
    let ok = |v: &Value, key: &str, is: fn(&Value) -> bool| v[key].is_null() || is(&v[key]);
    if !ok(&root, "hooks", Value::is_object) || !ok(&root, "permissions", Value::is_object) || !ok(&root["permissions"], "allow", Value::is_array)
        || !EVENTS.iter().all(|(event, _)| ok(&root["hooks"], event, Value::is_array))
    {
        return None;
    }
    let mut root = uninstall(root);
    for (event, matcher) in EVENTS {
        // With "args" Claude Code starts it without a shell, so it does not matter which one Windows has.
        let mut group = json!({ "hooks": [{ "type": "command", "command": exe.to_string_lossy(), "args": ["--hook"] }] });
        if let Some(matcher) = matcher {
            group["matcher"] = matcher.into();
        }
        crate::board::list_mut(&mut root["hooks"], event).push(group);
    }
    crate::board::list_mut(&mut root["permissions"], "allow").push(PERMISSION.into());
    Some(root)
}

fn uninstall(mut root: Value) -> Value {
    if let Some(hooks) = root["hooks"].as_object_mut() {
        for groups in hooks.values_mut().filter_map(Value::as_array_mut) {
            groups.retain_mut(|g| {
                let Some(list) = g["hooks"].as_array_mut() else { return true };
                let before = list.len();
                list.retain(|h| !is_ours(h));
                !list.is_empty() || before == 0
            });
        }
        hooks.retain(|event, groups| !EVENTS.iter().any(|e| e.0 == event) || groups != &json!([]));
    }
    if let Some(allow) = root["permissions"]["allow"].as_array_mut() {
        allow.retain(|a| a != PERMISSION);
    }
    if root["permissions"]["allow"] == json!([]) {
        crate::board::set(&mut root["permissions"], "allow", None);
    }
    for key in ["hooks", "permissions"] {
        if root[key].is_null() || root[key] == json!({}) {
            crate::board::set(&mut root, key, None);
        }
    }
    root
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn leaves_everything_else_alone() {
        let exe = Path::new(r"C:\Users\Ann O'Neil\AppData\Local\Architect\architect.exe");
        let theirs = json!({
            "model": "x", "permissions": { "allow": ["Bash(ls)"], "deny": ["y"] },
            "hooks": { "PreCompact": [], "SessionStart": [{ "hooks": [{ "type": "command", "command": "architect-notes" }] }] },
        });
        for before in [json!({}), theirs] {
            let once = install(before.clone(), exe).unwrap();
            assert_eq!(install(once.clone(), exe).unwrap(), once, "connecting twice changes nothing");
            assert_eq!(uninstall(once), before);
        }
        for odd in [json!({ "hooks": [] }), json!({ "hooks": { "SessionStart": {} } }), json!({ "permissions": { "allow": "all" } })] {
            assert!(install(odd, exe).is_none());
        }

        let home = crate::store::tests::home();
        assert!(!is_connected(&home, exe));
        write(&settings(&home), install(json!({}), exe).unwrap()).unwrap();
        assert!(is_connected(&home, exe));
        assert!(!is_connected(&home, Path::new("/moved/architect.exe")));
        // one connected before there was a work status
        let mut old = install(json!({}), exe).unwrap();
        old["hooks"].as_object_mut().unwrap().retain(|event, _| event == "SessionStart" || event == "PostToolUse");
        write(&settings(&home), old).unwrap();
        update(&home, exe).unwrap();
        assert_eq!(read(&settings(&home)).unwrap(), install(json!({}), exe).unwrap());
        fs::write(settings(&home), "// notes").unwrap();
        assert!(read(&settings(&home)).is_err());
        fs::remove_dir_all(home).unwrap();
    }

    /// Changes the user's own Claude Code settings, so only CI runs it.
    #[test]
    #[ignore]
    fn connects_the_real_claude_code() {
        let folder = crate::store::tests::home();
        let exe = std::env::current_exe().unwrap();
        let known = || {
            let out = quiet(find_claude().unwrap()).args(["mcp", "get", "architect"]).current_dir(&folder).output().unwrap();
            String::from_utf8_lossy(&out.stdout).contains("--mcp")
        };
        connect(&folder, &exe).unwrap();
        connect(&folder, &exe).unwrap();
        assert!(is_connected(&folder, &exe) && known());
        disconnect(&folder).unwrap();
        assert!(!settings(&folder).exists() && !known());
    }
}
