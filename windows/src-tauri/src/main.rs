// No console window next to the app on Windows.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod store;

use serde_json::Value;
use std::path::PathBuf;
use std::sync::Mutex;
use store::Store;
use tauri::{Manager, State};

/// The store, or why it could not be opened: the window then shows only that.
type Shared<'a> = State<'a, Mutex<Result<Store, String>>>;

fn with<T>(state: Shared, f: impl FnOnce(&mut Store) -> Result<T, String>) -> Result<T, String> {
    f(state.lock().unwrap().as_mut().map_err(|e| e.clone())?)
}

#[tauri::command]
fn projects(state: Shared) -> Result<Vec<Value>, String> {
    with(state, |s| Ok(s.projects().to_vec()))
}

/// Where a damaged projects.json was put at launch, if it was.
#[tauri::command]
fn set_aside(state: Shared) -> Result<Option<PathBuf>, String> {
    with(state, |s| Ok(s.set_aside.clone()))
}

/// Returns the project's id; a folder that is already a project is not added again.
#[tauri::command]
fn add_project(state: Shared, path: String) -> Result<String, String> {
    with(state, |s| s.add_project(&path))
}

#[tauri::command]
fn rename_project(state: Shared, id: String, name: String) -> Result<(), String> {
    with(state, |s| s.rename_project(&id, &name))
}

#[tauri::command]
fn move_project(state: Shared, id: String, step: isize) -> Result<(), String> {
    with(state, |s| s.move_project(&id, step))
}

#[tauri::command]
fn remove_project(state: Shared, id: String) -> Result<(), String> {
    with(state, |s| s.remove_project(&id))
}

/// %APPDATA%\Architect, or ARCHITECT_HOME for a test instance. On a Mac, where this app only runs while it is being
/// developed, its own folder: ~/Library/Application Support/Architect holds the Mac app's real data.
fn home(app: &tauri::App) -> tauri::Result<PathBuf> {
    if let Some(home) = std::env::var_os("ARCHITECT_HOME") {
        return Ok(home.into());
    }
    if cfg!(windows) { Ok(app.path().data_dir()?.join("Architect")) } else { app.path().app_data_dir() }
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            app.manage(Mutex::new(Store::open(&home(app)?)));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            projects, set_aside, add_project, rename_project, move_project, remove_project
        ])
        .run(tauri::generate_context!())
        .expect("could not start Architect");
}
