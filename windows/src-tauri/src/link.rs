//! How agents reach the running app: Claude Code starts this executable with --hook or --mcp, which sends one JSON
//! message on one line to hooks.sock in the data folder and prints the answer. The messages are those of the Mac app
//! (Agents/HookServer.swift and McpServer.swift). Windows has Unix sockets too; only the owner's account can get into
//! the folder.

use crate::agents::BOARD_RULE;
use serde_json::{Value, json};
use std::io::{self, BufRead, BufReader, Read, Write};
#[cfg(unix)]
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;
#[cfg(windows)]
use uds_windows::{UnixListener, UnixStream};

const SOCKET: &str = "hooks.sock";
const MAX_BYTES: u64 = 4_000_000;

/// Answers every message with what `handle` returns, on threads of its own.
pub fn serve(home: &Path, handle: impl Fn(Value) -> Option<String> + Send + Sync + 'static) -> io::Result<()> {
    let path = home.join(SOCKET);
    let _ = std::fs::remove_file(&path); // left by an earlier run: the store's lock says that no other one is running
    let listener = UnixListener::bind(path)?;
    let handle = Arc::new(handle);
    std::thread::spawn(move || {
        loop {
            let Ok((mut stream, _)) = listener.accept() else {
                std::thread::sleep(Duration::from_millis(100)); // do not spin when out of handles
                continue;
            };
            let handle = handle.clone();
            std::thread::spawn(move || {
                let _ = stream.set_read_timeout(Some(Duration::from_secs(5))); // a caller that stalls is dropped
                let mut data = vec![];
                if BufReader::new((&mut stream).take(MAX_BYTES)).read_until(b'\n', &mut data).is_err() {
                    return;
                }
                if let Some(answer) = serde_json::from_slice(&data).ok().and_then(|m| handle(m)) {
                    let _ = stream.write_all(answer.as_bytes());
                }
            });
        }
    });
    Ok(())
}

fn ask(home: &Path, message: &Value) -> io::Result<String> {
    let mut stream = UnixStream::connect(home.join(SOCKET))?;
    stream.set_read_timeout(Some(Duration::from_secs(10)))?;
    stream.write_all(format!("{message}\n").as_bytes())?;
    let mut answer = String::new();
    stream.read_to_string(&mut answer)?;
    Ok(answer)
}

/// Asks an app that runs already to show its window. False when none does.
pub fn show(home: &Path) -> bool {
    ask(home, &json!({ "architect_show": true })).is_ok_and(|a| a == "{}")
}

fn terminal() -> String {
    std::env::var("ARCHITECT_TERMINAL_ID").unwrap_or_default()
}

/// `--hook`: passes a hook's payload on and prints the answer. Says nothing when the app is not running, so that
/// Claude Code never sees an error from it.
pub fn hook(home: &Path) {
    let mut data = vec![];
    let _ = io::stdin().take(MAX_BYTES).read_to_end(&mut data);
    let Ok(payload) = serde_json::from_slice::<Value>(&data) else { return };
    if let Ok(answer) = ask(home, &json!({ "architect_terminal": terminal(), "architect_hook": payload })) {
        let _ = io::stdout().write_all(answer.as_bytes());
    }
}

/// `--mcp`: a Model Context Protocol server over stdio, one JSON message per line.
pub fn mcp(home: &Path) {
    let mut client = "an agent".to_string();
    for line in io::stdin().lock().lines() {
        let Ok(line) = line else { return };
        let Ok(message) = serde_json::from_str::<Value>(&line) else { continue };
        if let Some(name) = message["params"]["clientInfo"]["name"].as_str() {
            client = name.into();
        }
        let reply = respond(&message, |tool, args| forward(home, &client, tool, args));
        if let Some(reply) = reply
            && writeln!(io::stdout(), "{reply}").is_err()
        {
            return;
        }
    }
}

fn forward(home: &Path, client: &str, tool: &str, args: &Value) -> (String, bool) {
    let message = json!({
        "architect_mcp": tool, "args": args, "client": client, "terminal": terminal(),
        "cwd": std::env::current_dir().unwrap_or_default(),
    });
    let Ok(answer) = ask(home, &message) else {
        return ("Architect is not running, so nothing was recorded. Ask the owner to open it.".into(), true);
    };
    match serde_json::from_str::<Value>(&answer) {
        Ok(a) if a["text"].is_string() => (a["text"].as_str().unwrap().into(), a["error"] == true),
        _ => ("Architect did not answer.".into(), true),
    }
}

/// The JSON-RPC reply to one message, None for a notification.
fn respond(message: &Value, call: impl FnOnce(&str, &Value) -> (String, bool)) -> Option<Value> {
    let (id, method) = (message.get("id")?, message["method"].as_str()?);
    let params = &message["params"];
    let result = match method {
        "initialize" => json!({
            "protocolVersion": params["protocolVersion"].as_str().unwrap_or("2025-06-18"),
            "capabilities": { "tools": {} },
            "serverInfo": { "name": "architect", "version": env!("CARGO_PKG_VERSION") },
            "instructions": instructions(),
        }),
        "ping" => json!({}),
        "tools/list" => json!({ "tools": tools() }),
        "tools/call" => {
            let (text, error) = call(params["name"].as_str().unwrap_or_default(), &params["arguments"]);
            json!({ "content": [{ "type": "text", "text": text }], "isError": error })
        }
        _ => return Some(json!({ "jsonrpc": "2.0", "id": id, "error": { "code": -32601, "message": format!("Method not found: {method}") } })),
    };
    Some(json!({ "jsonrpc": "2.0", "id": id, "result": result }))
}

fn instructions() -> String {
    format!(
        "This project is tracked in Architect, its owner's project board. Use these tools without being asked:
- {BOARD_RULE}
- Read a task with get_task before starting it. When you hand it to review, comment what was done and what was not.
- When you write a plan or find follow-up work, file every step or item with add_task, one call each, with enough detail that a fresh session could do it. Do not file steps you are about to do yourself right now.
- When steps of a plan depend on each other, file the plan as cycles: add_cycle for each wave, in order, then add_task with its cycle and blocked_by; a milestone (add_milestone) groups tasks across cycles.
- When you make a design or architecture choice the owner should confirm, record it with propose_decision."
    )
}

fn tools() -> Value {
    let id = ("id", "Task id, as ARC-12 from list_tasks or add_task.");
    let fields = [
        ("priority", "none, low, medium, high or urgent."),
        ("labels", "Comma-separated; replaces the labels."),
        ("estimate", "Points: 1, 2, 3, 5, 8 or none."),
        ("parent", "Id of the task this is a sub-task of, or none."),
        ("blocked_by", "Comma-separated ids of tasks that must be done first, or none."),
        ("assignee", "owner, claude, a /command, an agent name, or none."),
        ("cycle", "Name of a cycle from add_cycle, or none."),
        ("milestone", "Name of a milestone from add_milestone, or none."),
    ];
    let tool = |name: &str, description: &str, properties: &[(&str, &str)], required: &[&str]| {
        let properties: serde_json::Map<_, _> =
            properties.iter().map(|(k, d)| (k.to_string(), json!({ "type": "string", "description": d }))).collect();
        json!({ "name": name, "description": description, "inputSchema": { "type": "object", "properties": properties, "required": required } })
    };
    json!([
        tool("add_task", "File a task on the project's board, in the \"From agents\" column, for the owner to pick up or send to an agent.",
            &[&fields[..], &[("title", "Short imperative title."), ("detail", "Everything a fresh session needs to do the task: context, files, acceptance.")]].concat(), &["title"]),
        tool("list_tasks", "List the tasks on the project's board: id [status priority blocked cycle] title.",
            &[("status", "Only this column: inbox, backlog, ready, dev, review, done, canceled.")], &[]),
        tool("get_task", "One task in full: fields, relations, sub-tasks, description, recent activity.", &[id], &["id"]),
        tool("update_task", "Change a task: its column and any field, with an optional comment.",
            &[&fields[..], &[id, ("status", "backlog, ready, dev, review, done or canceled."), ("comment", "Left on the task, e.g. what was done.")]].concat(), &["id"]),
        tool("comment_task", "Leave a comment on a task.", &[id, ("text", "The comment.")], &["id", "text"]),
        tool("add_cycle", "Add a cycle: a wave (ordered group that ends when its tasks are closed), or a sprint when given both dates.",
            &[("name", "Short name, e.g. Wave 1."), ("goal", "What the cycle is for."), ("start", "YYYY-MM-DD, with end."), ("end", "YYYY-MM-DD, with start.")], &["name"]),
        tool("add_milestone", "Add a milestone: a named goal that tasks of any cycle work towards.",
            &[("name", "Short name."), ("description", "What reaching it means."), ("target", "YYYY-MM-DD.")], &["name"]),
        tool("propose_decision", "Record a design or architecture decision for the owner to accept or reject.",
            &[("title", "The decision, as one statement."), ("rationale", "Why, and what was ruled out.")], &["title", "rationale"]),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn carries_messages_over_the_socket() {
        let home = crate::store::tests::home();
        assert!(ask(&home, &json!({})).is_err(), "nobody listens yet");
        serve(&home, |m| m["silent"].is_null().then(|| m["n"].to_string())).unwrap();
        let big = "x".repeat(300_000);
        let calls: Vec<_> = (0..8).map(|n| {
            let (home, big) = (home.clone(), big.clone());
            std::thread::spawn(move || ask(&home, &json!({ "n": n, "big": big })).unwrap() == n.to_string())
        }).collect();
        assert!(calls.into_iter().all(|c| c.join().unwrap()));
        assert_eq!(ask(&home, &json!({ "silent": true })).unwrap(), "");
        assert_eq!(forward(&home, "c", "t", &json!({})), ("Architect did not answer.".into(), true));
        std::fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn speaks_mcp() {
        let reply = |m: Value| respond(&m, |tool, args| (format!("{tool} {args}"), false));
        assert_eq!(reply(json!({ "id": 1, "method": "initialize", "params": { "protocolVersion": "v" } })).unwrap()["result"]["protocolVersion"], "v");
        assert_eq!(reply(json!({ "id": 2, "method": "tools/list" })).unwrap()["result"]["tools"].as_array().unwrap().len(), 8);
        let call = reply(json!({ "id": "a", "method": "tools/call", "params": { "name": "t", "arguments": { "x": 1 } } })).unwrap();
        assert_eq!((&call["id"], &call["result"]["content"][0]["text"]), (&json!("a"), &json!("t {\"x\":1}")));
        assert_eq!(reply(json!({ "id": 3, "method": "nope" })).unwrap()["error"]["code"], -32601);
        assert!(reply(json!({ "method": "notifications/initialized" })).is_none());
    }
}
