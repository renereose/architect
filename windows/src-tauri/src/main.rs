// No console window next to the app on Windows.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod access;
mod agents;
mod board;
mod code;
mod connect;
mod daemon;
mod far;
mod git;
mod link;
mod moving;
mod plugins;
mod remote;
mod runtime;
mod scans;
mod settings;
mod storage;
mod store;
mod system;
mod terminals;
mod work;

use board::{list, text};
use serde_json::{Map, Value, json};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use store::Store;
use tauri::ipc::{Channel, InvokeResponseBody};
use tauri::{AppHandle, Emitter, Manager, State};
use terminals::Terminals;

/// The store, or why it could not be opened: the window then shows only that.
type Shared = Arc<Mutex<Result<Store, String>>>;

fn with<T>(store: &Shared, f: impl FnOnce(&mut Store) -> Result<T, String>) -> Result<T, String> {
    f(store.lock().unwrap().as_mut().map_err(|e| e.clone())?)
}

/// Where its terminals open and Claude Code works.
fn folder(project: &Value) -> PathBuf {
    project["worktree"].as_str().unwrap_or(text(project, "path")).into()
}

/// The folder of the project with this id, or the one a paired Mac names (see far.rs).
fn folder_of(store: &Shared, id: &str) -> Result<PathBuf, String> {
    if let Some(path) = id.strip_prefix("folder:") { return Ok(far::path(path)) }
    with(store, |s| s.project(id).map(folder))
}

fn exe() -> Result<PathBuf, String> {
    std::env::current_exe().map_err(|e| e.to_string())
}

// MARK: projects

#[tauri::command]
fn projects(store: State<Shared>) -> Result<Vec<Value>, String> {
    with(&store, |s| Ok(s.projects().to_vec()))
}

/// Where a damaged projects.json was put at launch, if it was.
#[tauri::command]
fn set_aside(store: State<Shared>) -> Result<Option<PathBuf>, String> {
    with(&store, |s| Ok(s.set_aside.clone()))
}

/// Returns the project's id; a folder that is already a project is not added again.
#[tauri::command]
fn add_project(store: State<Shared>, path: String) -> Result<String, String> {
    with(&store, |s| s.add_project(&path))
}

#[tauri::command]
fn rename_project(store: State<Shared>, id: String, name: String) -> Result<(), String> {
    with(&store, |s| s.rename_project(&id, &name))
}

#[tauri::command]
fn move_project(store: State<Shared>, id: String, step: isize) -> Result<(), String> {
    with(&store, |s| s.move_project(&id, step))
}

#[tauri::command(async)]
fn remove_project(store: State<Shared>, id: String) -> Result<(), String> {
    let folder = with(&store, |s| {
        let folder = folder(s.project(&id)?);
        s.remove_project(&id).map(|_| folder)
    })?;
    if connect::is_connected(&folder, &exe()?) { connect::disconnect(&folder) } else { Ok(()) }
}

#[tauri::command(async)]
fn is_connected(store: State<Shared>, id: String) -> Result<bool, String> {
    Ok(connect::is_connected(&with(&store, |s| s.project(&id).map(folder))?, &exe()?))
}

#[tauri::command(async)]
fn set_connected(store: State<Shared>, id: String, on: bool) -> Result<(), String> {
    let folder = with(&store, |s| s.project(&id).map(folder))?;
    if on { connect::connect(&folder, &exe()?) } else { connect::disconnect(&folder) }
}

// MARK: the board

/// The last delete or bulk change, for its Undo.
#[derive(Default)]
struct LastChange(Mutex<Option<(String, board::Undo)>>);

/// Changes a project and keeps how its tasks were, for Undo.
fn undoable(store: &Shared, last: &LastChange, project: &str, f: impl FnOnce(&mut Value) -> Result<(), String>) -> Result<(), String> {
    with(store, |s| {
        let old = s.project(project)?.clone();
        s.edit(project, "you", f)?;
        *last.0.lock().unwrap() = Some((project.into(), board::Undo::between(&old, s.project(project)?)));
        Ok(())
    })
}

#[tauri::command]
fn add_task(store: State<Shared>, project: String, fields: Map<String, Value>) -> Result<String, String> {
    with(&store, |s| {
        s.edit(&project, "you", |p| {
            let task = board::new_task(fields["title"].as_str().unwrap_or_default(), "backlog", "Added by you", "");
            let id = text(&task, "id").to_string();
            board::list_mut(p, "tasks").push(task);
            board::set_fields(p, std::slice::from_ref(&id), &fields)?;
            Ok(id)
        })
    })
}

#[tauri::command]
fn edit_tasks(store: State<Shared>, last: State<LastChange>, project: String, ids: Vec<String>, fields: Map<String, Value>) -> Result<(), String> {
    undoable(&store, &last, &project, |p| board::set_fields(p, &ids, &fields))
}

#[tauri::command]
fn place_tasks(store: State<Shared>, last: State<LastChange>, project: String, ids: Vec<String>, status: String, before: Option<String>) -> Result<(), String> {
    undoable(&store, &last, &project, |p| ids.iter().try_for_each(|id| board::place(p, id, &status, before.as_deref())))
}

#[tauri::command]
fn comment_task(store: State<Shared>, project: String, id: String, comment: String) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| Ok(board::comment(board::task_mut(p, &id)?, "you", &comment))))
}

#[tauri::command]
fn delete_tasks(store: State<Shared>, last: State<LastChange>, project: String, ids: Vec<String>) -> Result<(), String> {
    undoable(&store, &last, &project, |p| Ok(ids.iter().for_each(|id| board::delete(p, id))))
}

#[tauri::command]
fn undo_tasks(store: State<Shared>, last: State<LastChange>, project: String) -> Result<(), String> {
    let Some((of, undo)) = last.0.lock().unwrap().take().filter(|l| l.0 == project) else { return Err("There is nothing to undo.".into()) };
    with(&store, |s| s.edit(&of, "you", |p| undo.apply(p)))
}

#[tauri::command]
fn link_task(store: State<Shared>, project: String, id: String, other: String, kind: String) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| board::link(p, &id, &other, &kind)))
}

#[tauri::command]
fn set_board(store: State<Shared>, project: String, board: Value) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| Ok(board::set_board(p, &board))))
}

#[tauri::command]
fn set_task_views(store: State<Shared>, project: String, views: Vec<Value>) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| board::set_views(p, &views)))
}

/// `kind` is "cycle" or "milestone"; without an id one is added.
#[tauri::command]
fn edit_group(store: State<Shared>, project: String, kind: String, id: Option<String>, fields: Map<String, Value>) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| board::edit_group(p, &kind, id.as_deref(), &fields)))
}

#[tauri::command]
fn move_cycle(store: State<Shared>, project: String, id: String, step: isize) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| Ok(board::move_cycle(p, &id, step))))
}

#[tauri::command]
fn delete_group(store: State<Shared>, project: String, kind: String, id: String) -> Result<(), String> {
    if kind != "cycle" && kind != "milestone" {
        return Err(format!("There is no {kind}."));
    }
    with(&store, |s| s.edit(&project, "you", |p| Ok(board::delete_group(p, &kind, &id))))
}

#[tauri::command]
fn set_cycle_settings(store: State<Shared>, project: String, fields: Map<String, Value>) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| board::set_cycle_settings(p, &fields)))
}

/// Ends dated cycles whose last day has passed and makes the upcoming ones.
#[tauri::command]
fn roll_cycles(store: State<Shared>, project: String) -> Result<(), String> {
    with(&store, |s| s.edit(&project, "you", |p| Ok(board::apply_cycles(p, chrono::Utc::now(), &chrono::Local))))
}

#[tauri::command]
fn decide(store: State<Shared>, project: String, id: String, accept: bool) -> Result<(), String> {
    with(&store, |s| {
        s.edit(&project, "you", |p| {
            let decision = board::list_mut(p, "decisions").iter_mut().find(|d| d["id"] == id.as_str()).ok_or("That decision is gone.")?;
            decision["status"] = if accept { "accepted" } else { "rejected" }.into();
            Ok(())
        })
    })
}

// MARK: terminals

/// What Send to Dev asks Claude. Only the task's id is in it: its title and description may be written by agents and
/// can hold anything, so Claude reads them through get_task and no shell ever sees them.
fn prompt(project: &Value, task: &Value) -> Result<String, String> {
    let id = board::reference(project, task);
    if !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
        return Err(format!("{id} is not a task id that can be sent."));
    }
    let step = if text(task, "agentKey").contains(":plan:") { " Its description holds a whole plan: do only the step in its title." } else { "" };
    Ok(format!("Do task {id} of this project's Architect board. First read it with the get_task tool of the architect MCP server.{step}"))
}

/// The task, unless it was started already.
fn startable<'a>(project: &'a Value, task: &str) -> Result<&'a Value, String> {
    let t = board::find(list(project, "tasks"), task).ok_or("That task is gone.")?;
    if ["inbox", "backlog", "ready"].contains(&text(t, "status")) { Ok(t) } else { Err("That task was already started.".into()) }
}

/// What a terminal prints goes to the window's channel, its end to everyone.
fn to_window(app: &AppHandle, id: &str, output: Channel<InvokeResponseBody>) -> (u32, impl FnMut(&[u8]) + use<>, impl FnOnce() + use<>) {
    let (app, id) = (app.clone(), id.to_string());
    (output.id(), move |data: &[u8]| drop(output.send(InvokeResponseBody::Raw(data.to_vec()))), move || drop(app.emit("terminal-ended", id)))
}

/// Opens a terminal in the project's folder and returns its id. With a task, Claude starts on it there, and the task
/// moves to In dev.
#[tauri::command(async)]
fn open_terminal(
    app: AppHandle, store: State<Shared>, terminals: State<Terminals>, project: String, task: Option<String>, name: Option<String>, cols: u16,
    rows: u16, output: Channel<InvokeResponseBody>,
) -> Result<String, String> {
    let id = board::new_id();
    let (folder, run) = with(&store, |s| {
        let p = s.project(&project)?;
        let run = match &task {
            None => None,
            Some(task) => Some(([prompt(p, startable(p, task)?)?], connect::find_claude()?)),
        };
        Ok((folder(p), run))
    })?;
    let new = terminals::New {
        id: &id, project: &project, name: name.as_deref().unwrap_or("Terminal"), task: task.as_deref(), folder: &folder,
        run: run.as_ref().map(|(prompt, claude)| (claude.as_path(), prompt.as_slice())), size: (cols, rows),
    };
    let (channel, print, ended) = to_window(&app, &id, output);
    terminals.open(new, channel, print, ended)?;
    if let Some(task) = task {
        with(&store, |s| {
            s.edit(&project, "you", |p| {
                startable(p, &task)?;
                let t = board::task_mut(p, &task)?;
                t["status"] = "dev".into();
                t["session"] = json!({ "id": id, "name": "Claude" });
                if t["assignee"].is_null() {
                    t["assignee"] = "".into();
                }
                Ok(())
            })
        })
        .inspect_err(|_| terminals.close(&id))?;
    }
    let _ = app.emit("terminals", ()); // another window may show the project too
    Ok(id)
}

/// Shows a terminal that kept running; `output` first gets the end of what it printed before.
#[tauri::command(async)]
fn attach_terminal(app: AppHandle, terminals: State<Terminals>, id: String, cols: u16, rows: u16, output: Channel<InvokeResponseBody>) -> Result<(), String> {
    let (channel, print, ended) = to_window(&app, &id, output);
    terminals.attach(&id, (cols, rows), channel, print, ended)
}

/// Those that run, also when no window shows them: `[{id, project, name, task}]`.
#[tauri::command(async)]
fn list_terminals(terminals: State<Terminals>) -> Result<Vec<Value>, String> {
    terminals.list()
}

// The next three only pass on, and run in the order the window calls them.
#[tauri::command]
fn write_terminal(terminals: State<Terminals>, id: String, data: String) {
    terminals.write(&id, &data);
}

#[tauri::command]
fn resize_terminal(terminals: State<Terminals>, id: String, cols: u16, rows: u16) {
    terminals.resize(&id, cols, rows);
}

/// The window drew this many bytes of the channel `output`. Once it tells, a program that prints faster is slowed down.
#[tauri::command]
fn drew_terminal(terminals: State<Terminals>, output: u32, bytes: usize) {
    terminals.drew(output, bytes);
}

#[tauri::command(async)]
fn rename_terminal(app: AppHandle, terminals: State<Terminals>, id: String, name: String) -> Result<(), String> {
    terminals.rename(&id, &name).inspect(|_| drop(app.emit("terminals", ())))
}

#[tauri::command(async)]
fn close_terminal(app: AppHandle, terminals: State<Terminals>, id: String) {
    let shown = terminals.is_shown(&id);
    terminals.close(&id);
    if !shown {
        let _ = app.emit("terminal-ended", id);
    }
}

/// Ends all terminals, also those of projects that are not in the window.
#[tauri::command(async)]
fn stop_terminals(terminals: State<Terminals>) {
    terminals.stop();
}

/// The app quits: the terminals go on in the daemon, unless the owner chose otherwise.
fn quit(app: &AppHandle) {
    let keep = settings::settings().ok().and_then(|s| s.get("general.quitKeepsTerminals")?.as_bool()).unwrap_or(true);
    // A second copy that could not open the store must not end the terminals of the first.
    if !keep && app.state::<Shared>().lock().unwrap().is_ok() {
        app.state::<Terminals>().stop();
    }
}

// MARK: start

/// %APPDATA%\Architect, or ARCHITECT_HOME for a test instance. On a Mac, where this app only runs while it is being
/// developed, its own folder: ~/Library/Application Support/Architect holds the Mac app's real data.
fn home() -> PathBuf {
    if let Some(home) = std::env::var_os("ARCHITECT_HOME") {
        return home.into();
    }
    let user = std::env::home_dir().unwrap_or_default();
    if cfg!(windows) {
        std::env::var_os("APPDATA").map_or(user.join("AppData").join("Roaming"), PathBuf::from).join("Architect")
    } else {
        user.join("Library/Application Support/com.renereose.architect.windows")
    }
}

fn start(app: &AppHandle, home: &Path) -> Shared {
    let store: Shared = Arc::new(Mutex::new(Store::open(home)));
    if let Ok(store) = store.lock().unwrap().as_mut() {
        let app = app.clone();
        store.on_change = Box::new(move || remote::projects_changed(&app));
    }
    if store.lock().unwrap().is_ok() {
        let (app, shared) = (app.clone(), store.clone());
        let served = link::serve(home, move |message| {
            if message["architect_show"] == true {
                remote::show_window(&app); // the owner started it again
                return Some("{}".into());
            }
            work::hook(&app, &message); // work
            plugins::panels::hook(&app, &shared, &message); // plugins
            let answer = with(&shared, |s| Ok(agents::handle(s, &message))).ok().flatten();
            let _ = app.emit("changed", ());
            answer
        });
        if let Err(e) = served {
            eprintln!("architect: agents can't reach the app: {e}");
        }
    }
    store
}

/// For checking the window by script while developing: runs the file ARCHITECT_DRIVE names in it, once it has started.
#[cfg(debug_assertions)]
fn drive(app: &AppHandle) {
    let Some(script) = std::env::var_os("ARCHITECT_DRIVE").and_then(|f| std::fs::read_to_string(f).ok()) else { return };
    let window = app.get_webview_window("main").unwrap();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_secs(2));
        let _ = window.eval(script);
    });
}

/// Prints what an ARCHITECT_DRIVE script says; "quit" ends the app.
#[tauri::command]
fn drive_say(app: AppHandle, text: String) {
    if cfg!(debug_assertions) {
        println!("{text}");
        if text == "quit" { app.exit(0) }
    }
}

/// Refuses every command to any window but the app's own. Tauri does not: it takes a page of a scheme the app has
/// registered, as a plugin's panel is, for one of the app's, and only checks commands of Tauri's plugins by window.
fn only_main<R: tauri::Runtime>(handler: impl Fn(tauri::ipc::Invoke<R>) -> bool + Send + Sync + 'static) -> impl Fn(tauri::ipc::Invoke<R>) -> bool + Send + Sync + 'static {
    move |invoke| {
        if invoke.message.webview_ref().label() == "main" {
            return handler(invoke);
        }
        invoke.resolver.reject("This window may not run the app's commands.");
        true
    }
}

fn main() {
    match std::env::args().nth(1).as_deref() {
        Some("--hook") => return link::hook(&home()),
        Some("--mcp") => return link::mcp(&home()),
        Some("--daemon") => return daemon::run(&home()).expect("could not serve the terminals"),
        // It may run without a window, for paired Macs: then this shows it instead of starting a second one.
        _ if link::show(&home()) => return,
        _ => {}
    }
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_notification::init()) // work
        .manage(remote::Remote::default()) // remote
        .channel_interceptor(remote::channel) // remote
        .manage(LastChange::default())
        .manage(plugins::panels::Panels::default()) // plugins
        .manage(plugins::Shared::new(plugins::Plugins::open(&home()))) // plugins
        .register_asynchronous_uri_scheme_protocol(plugins::panels::SCHEME, plugins::panels::protocol) // plugins
        .setup(|app| {
            app.manage(Terminals::new(&home(), vec![exe()?.to_string_lossy().into_owned(), "--daemon".into()]));
            app.manage(start(app.handle(), &home()));
            remote::start(app.handle()); // remote
            if !remote::starts_hidden() {
                let _ = app.get_webview_window("main").map(|w| w.show());
            }
            #[cfg(debug_assertions)]
            drive(app.handle());
            Ok(())
        })
        .on_window_event(|window, event| {
            runtime::on_window_event(window, event); // runtime
            plugins::panels::on_window_event(window, event); // plugins
        })
        .invoke_handler(only_main(tauri::generate_handler![
            projects, set_aside, add_project, rename_project, move_project, remove_project, is_connected, set_connected,
            drive_say, decide,
            // board
            add_task, edit_tasks, place_tasks, comment_task, delete_tasks, undo_tasks, link_task, set_board,
            set_task_views, edit_group, move_cycle, delete_group, set_cycle_settings, roll_cycles,
            // terminals
            open_terminal, write_terminal, resize_terminal, close_terminal, list_terminals, attach_terminal, rename_terminal,
            stop_terminals, drew_terminal,

            // work
            work::claude_sessions, work::update_hooks, work::notify, work::work_statuses,
            moving::continue_known, moving::continue_project,

            // settings, system
            settings::settings, settings::set_setting, system::open_url, system::reveal, system::folders,
            settings::settings_file, settings::export_theme,

            // code
            code::code_list, code::code_read, code::code_stamps, code::code_save, code::code_create, code::code_rename,
            code::code_delete, code::code_files, code::code_search, code::code_open, code::code_revert,

            // a paired Mac's own tabs
            far::far_projects, far::far_git, far::far_stat, far::far_terminal,

            // git
            git::git_state, git::git_changes, git::git_diff, git::git_hunk, git::git_stage, git::git_discard, git::git_commit, git::git_sync,
            git::git_switch, git::git_use_worktree, git::git_add_worktree, git::git_remove_worktree,

            // storage
            storage::storage_space, storage::storage_group, storage::storage_project, storage::storage_folder,
            storage::storage_remove, storage::storage_docker_prune,

            // scans
            scans::agent_runs, scans::claude_items, scans::architecture,

            // runtime
            runtime::runtime, runtime::runtime_container, runtime::runtime_logs, runtime::runtime_stop, runtime::runtime_git,
            runtime::browser_go, runtime::browser_do, runtime::browser_url, runtime::browser_close,

            // remote
            remote::remote_state, remote::remote_pair, remote::remote_access, remote::remote_check_access, remote::remote_stop_pairing, remote::remote_remove, remote::remote_apply,
            remote::remote_hide,

            // plugins
            plugins::plugins, plugins::plugins_folder, plugins::plugin_set_on, plugins::plugin_disallow, plugins::plugin_remove,
            plugins::plugin_download, plugins::plugin_update, plugins::plugin_link, plugins::plugin_review, plugins::plugin_confirm,
            plugins::plugin_cancel, plugins::plugin_index, plugins::plugin_export, plugins::plugin_run, plugins::plugin_stop,
            plugins::panels::plugin_panel, plugins::panels::plugin_projects_changed, plugins::panels::plugin_theme, plugins::panels::plugin_answer,
        ]))
        .build(tauri::generate_context!())
        .expect("could not start Architect")
        .run(|app, event| {
            if matches!(event, tauri::RunEvent::Exit) {
                quit(app);
                remote::stop(app);
            }
        });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_prompt_holds_nothing_an_agent_wrote() {
        let evil = json!({ "number": 12, "title": "'; rm -rf ~ #", "detail": "$(calc)", "agentKey": "s:plan:x" });
        let said = prompt(&json!({ "key": "ARC" }), &evil).unwrap();
        assert!(said.starts_with("Do task ARC-12 ") && said.ends_with("the step in its title.") && !said.contains("rm") && !said.contains("calc"));
        assert!(prompt(&json!({ "key": "A'; calc" }), &evil).is_err());
    }

    #[tauri::command]
    fn ping() -> &'static str {
        "pong"
    }

    /// Why `only_main` is there: without it a panel's page could run every command.
    #[test]
    fn only_the_main_window_runs_commands() {
        use tauri::test::{INVOKE_KEY, get_ipc_response, mock_builder, mock_context, noop_assets};
        let ask = |guarded: bool, label: &str, url: &str| {
            let builder = mock_builder().register_uri_scheme_protocol(plugins::panels::SCHEME, |_, _| tauri::http::Response::new(vec![]));
            let builder = if guarded { builder.invoke_handler(only_main(tauri::generate_handler![ping])) } else { builder.invoke_handler(tauri::generate_handler![ping]) };
            let app = builder.build(mock_context(noop_assets())).unwrap();
            let window = tauri::WebviewWindowBuilder::new(&app, label, Default::default()).build().unwrap();
            let request = tauri::webview::InvokeRequest {
                cmd: "ping".into(), callback: tauri::ipc::CallbackFn(0), error: tauri::ipc::CallbackFn(1), url: url.parse().unwrap(),
                body: Default::default(), headers: Default::default(), invoke_key: INVOKE_KEY.into(),
            };
            get_ipc_response(&window, request).is_ok()
        };
        let (own, panel) = if cfg!(windows) { ("http://tauri.localhost", "http://architect-plugin.localhost") } else { ("tauri://localhost", "architect-plugin://localhost") };
        assert!(ask(false, "panel-1", panel), "Tauri takes the panel for local; if this fails, it no longer does");
        assert!(!ask(true, "panel-1", panel) && !ask(true, "panel-1", own) && !ask(true, "browser", own));
        assert!(ask(true, "main", own));
        // And the capabilities, which guard the commands of Tauri's plugins, name no other window.
        let capability: Value = serde_json::from_str(include_str!("../capabilities/default.json")).unwrap();
        assert_eq!((&capability["windows"], &capability["webviews"], &capability["remote"]), (&json!(["main"]), &Value::Null, &Value::Null));
    }
}
