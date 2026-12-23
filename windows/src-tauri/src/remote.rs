//! Lets paired Macs in: Architect on the Mac shows this PC's projects in its own tabs, and works through the commands of
//! this app (far.rs has those only a Mac calls). The connection and the pairing are the crate `link/`; this file answers
//! a paired Mac's streams and keeps the PC reachable (tray, start at sign-in, staying awake).
//!
//! A stream that asks `{"op": "asset", "path"}` is answered with `{"ok": true, "mime"}` and that file of the interface,
//! which Architect 0.7 on the Mac showed instead.
//!
//! `{"op": "ui"}` is one Mac at work. After `{"ok": true, "version": …}` the Mac sends calls, each a length
//! (4 bytes, big-endian) and that much JSON: `{"id", "cmd", "args"}`, a command of main.rs. They run in their order.
//! Back come frames of a kind (1 byte), a length (4 bytes) and:
//! - kind 0: JSON. `{"id", "ok": …}` or `{"id", "error": …}` answers a call; `{"event", "payload"}` is an event;
//!   `{"channel", "index", "message"}` is what a command said on a channel.
//! - kind 1: a channel's id and index (4 bytes each), then bytes, such as what a terminal printed.
//!
//! A paired Mac can do what the owner's Windows account can: it has terminals. What is refused is what would show on
//! the PC's screen, where nobody looks, and the pairing itself. One that the owner gave only some folders is held to
//! them by access.rs, call by call.

use architect_link::{Handler, Link, Offer, Peer, Stream, paired_in};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{RecvTimeoutError, Sender, channel as queue};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::ipc::{CallbackFn, InvokeResponse, InvokeResponseBody};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, TrayIconBuilder, TrayIconEvent};
use tauri::webview::InvokeRequest;
use tauri::{AppHandle, Emitter, Listener, Manager, State, Webview};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::mpsc::{UnboundedSender, unbounded_channel};

const TRAY: &str = "remote";
/// The most one call may hold: a file being saved.
const MAX: usize = 64 * 1024 * 1024;
/// What a window on a Mac hears of. Not the questions of plugin panels: their windows are on the PC.
const EVENTS: [&str; 5] = ["changed", "terminals", "terminal-ended", "terminals-free", "work-status"];

#[derive(Default)]
pub struct Remote {
    link: tokio::sync::Mutex<Option<Arc<Link>>>,
    /// The same link, for those who can't wait.
    now: Mutex<Option<Arc<Link>>>,
    error: Mutex<Option<String>>,
    clients: Mutex<HashMap<u32, Client>>,
    /// Wakes the thread that keeps the PC reachable.
    kick: Mutex<Option<Sender<()>>>,
}

struct Client {
    /// The Mac's key.
    peer: String,
    frames: UnboundedSender<Vec<u8>>,
    /// The channels it made, by their ids. The Mac picks them at random, as Tauri's own page does.
    channels: Vec<u32>,
}

// MARK: what a Mac's window gets

fn frame(kind: u8, head: &[u32], data: &[u8]) -> Vec<u8> {
    let mut f = Vec::with_capacity(5 + head.len() * 4 + data.len());
    f.push(kind);
    f.extend(((head.len() * 4 + data.len()) as u32).to_be_bytes());
    head.iter().for_each(|n| f.extend(n.to_be_bytes()));
    f.extend(data);
    f
}

fn said(value: Value) -> Vec<u8> {
    frame(0, &[], value.to_string().as_bytes())
}

/// Text that is JSON already, as commands give it.
fn json_of(text: &str) -> Value {
    serde_json::from_str(text).unwrap_or(Value::Null)
}

/// What a command sends on a channel goes to the Mac that made the channel. False when it was the app's own window.
pub fn channel(webview: &Webview, id: CallbackFn, index: usize, body: &InvokeResponseBody) -> bool {
    let Some(remote) = webview.try_state::<Remote>() else { return false };
    let clients = remote.clients.lock().unwrap();
    let Some(client) = clients.values().find(|c| c.channels.contains(&id.0)) else { return false };
    let _ = client.frames.send(match body {
        InvokeResponseBody::Raw(data) => frame(1, &[id.0, index as u32], data),
        InvokeResponseBody::Json(text) => said(json!({ "channel": id.0, "index": index, "message": json_of(text) })),
    });
    true
}

/// The windows show what another one changed. Without a Mac there is only one, which knows.
pub fn projects_changed(app: &AppHandle) {
    if !app.state::<Remote>().clients.lock().unwrap().is_empty() {
        let _ = app.emit("changed", ());
    }
}

/// None when a Mac may call it, else why not.
fn refused(cmd: &str) -> Option<&'static str> {
    if cmd == "plugin:app|version" {
        return None;
    }
    let own_screen = ["plugin:", "browser_", "remote_"].iter().any(|p| cmd.starts_with(p))
        || ["plugin_panel", "plugin_answer", "plugin_theme", "code_open", "reveal", "open_url", "notify", "drive_say"].contains(&cmd);
    own_screen.then_some("That works only on the PC itself.")
}

/// What a Mac may do at this moment, not when it connected. Changes the arguments where only a part of them is allowed.
fn allowed(webview: &Webview, peer: &str, cmd: &str, args: &mut Value) -> Result<(), String> {
    if let Some(why) = refused(cmd) {
        return Err(why.into());
    }
    let link = webview.state::<Remote>().now.lock().unwrap().clone();
    let now = link.and_then(|l| l.peers().into_iter().find(|p| p.id == peer)).ok_or("This Mac is not paired any more.")?;
    now.folders.map_or(Ok(()), |folders| crate::access::allow(&webview.state::<crate::Shared>(), &folders, cmd, args))
}

/// Runs a command as the app's own window would, and sends the answer.
fn call(webview: &Webview, key: &str, peer: &str, frames: &UnboundedSender<Vec<u8>>, mut ask: Value) {
    let (id, cmd) = (ask["id"].clone(), ask["cmd"].as_str().unwrap_or_default().to_string());
    if let Err(why) = allowed(webview, peer, &cmd, &mut ask["args"]) {
        let _ = frames.send(said(json!({ "id": id, "error": why })));
        return;
    }
    let Ok(url) = webview.url() else { return };
    let request = InvokeRequest {
        cmd, callback: CallbackFn(0), error: CallbackFn(1), url, body: ask["args"].clone().into(), headers: Default::default(), invoke_key: key.into(),
    };
    let frames = frames.clone();
    webview.clone().on_message(
        request,
        Box::new(move |_, _, response, _, _| {
            let _ = frames.send(said(match response {
                InvokeResponse::Ok(InvokeResponseBody::Json(text)) => json!({ "id": id, "ok": json_of(&text) }),
                InvokeResponse::Ok(InvokeResponseBody::Raw(_)) => json!({ "id": id, "error": "That answer can't be sent to a Mac." }), // no command gives one
                InvokeResponse::Err(e) => json!({ "id": id, "error": e.0 }),
            }));
        }),
    );
}

/// The channels in a command's arguments: Tauri's page writes them as "__CHANNEL__:<id>".
fn channels(ask: &Value) -> Vec<u32> {
    let all = ask["args"].as_object().into_iter().flatten();
    all.filter_map(|(_, v)| v.as_str()?.strip_prefix("__CHANNEL__:")?.parse().ok()).collect()
}

async fn window(app: AppHandle, peer: Peer, mut stream: Stream) {
    let Some(webview) = app.get_webview_window("main").map(|w| AsRef::<Webview>::as_ref(&w).clone()) else { return };
    let hello = json!({ "ok": true, "version": env!("CARGO_PKG_VERSION") });
    if stream.write_all(format!("{hello}\n").as_bytes()).await.is_err() || stream.flush().await.is_err() {
        return;
    }
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let me = NEXT.fetch_add(1, Ordering::Relaxed);
    let (frames, mut waiting) = unbounded_channel::<Vec<u8>>();
    let remote = app.state::<Remote>();
    // One with some folders hears nothing of terminals, and has no channel, which could be another Mac's.
    let limited = peer.folders.is_some();
    remote.clients.lock().unwrap().insert(me, Client { peer: peer.id.clone(), frames: frames.clone(), channels: vec![] });
    let events = if limited { &EVENTS[..1] } else { &EVENTS[..] };
    let listening: Vec<_> = events.iter().map(|&name| {
        let frames = frames.clone();
        app.listen_any(name, move |e| drop(frames.send(said(json!({ "event": name, "payload": json_of(e.payload()) })))))
    }).collect();
    // A thread of its own: a command that is not async runs right in the call, and in the order of the calls.
    let (calls, asked) = queue::<Value>();
    {
        let (app, webview, frames) = (app.clone(), webview, frames.clone());
        std::thread::spawn(move || {
            let key = app.invoke_key().to_string();
            for ask in asked {
                call(&webview, &key, &peer.id, &frames, ask);
            }
        });
    }
    drop(frames);
    let (mut from, mut to) = tokio::io::split(stream);
    let write = async {
        while let Some(frame) = waiting.recv().await {
            if to.write_all(&frame).await.is_err() || (waiting.is_empty() && to.flush().await.is_err()) {
                return;
            }
        }
    };
    let read = async {
        while let Ok(length) = from.read_u32().await {
            let mut data = vec![0; (length as usize).min(MAX)];
            if length as usize > MAX || from.read_exact(&mut data).await.is_err() {
                return;
            }
            let Ok(ask) = serde_json::from_slice::<Value>(&data) else { return };
            if !limited && let Some(client) = remote.clients.lock().unwrap().get_mut(&me) {
                client.channels.extend(channels(&ask));
            }
            if calls.send(ask).is_err() {
                return;
            }
        }
    };
    tokio::select! { _ = write => {}, _ = read => {} }

    listening.into_iter().for_each(|id| app.unlisten(id));
    let gone = remote.clients.lock().unwrap().remove(&me);
    // Its terminals go on here, or would wait for a Mac that draws no more.
    let free = app.state::<crate::Terminals>().release(&gone.map(|c| c.channels).unwrap_or_default());
    if !free.is_empty() {
        let _ = app.emit("terminals-free", free);
    }
}

async fn asset(app: AppHandle, ask: Value, mut stream: Stream) {
    let path = ask["path"].as_str().unwrap_or_default().trim_start_matches('/');
    let path = if path.is_empty() { "index.html" } else { path };
    // Built in, this can only be a file of the interface; a debug build reads them from its folder.
    let found = Some(path).filter(|p| !p.split(['/', '\\']).any(|part| part == "..")).and_then(|p| app.asset_resolver().get(p.into()));
    let (head, bytes) = match found {
        Some(asset) => (json!({ "ok": true, "mime": asset.mime_type }), asset.bytes),
        None => (json!({ "error": format!("There is no {path}.") }), vec![]),
    };
    let _ = stream.write_all(format!("{head}\n").as_bytes()).await;
    let _ = stream.write_all(&bytes).await;
    let _ = stream.shutdown().await;
}

fn handler(app: &AppHandle) -> Handler {
    let app = app.clone();
    Arc::new(move |peer, ask, mut stream| {
        let app = app.clone();
        Box::pin(async move {
            match ask["op"].as_str().unwrap_or_default() {
                "ui" => window(app, peer, stream).await,
                "asset" => asset(app, ask, stream).await,
                other => {
                    let error = json!({ "error": format!("Architect on this PC does not know \"{other}\". Update it.") });
                    let _ = stream.write_all(format!("{error}\n").as_bytes()).await;
                    let _ = stream.shutdown().await;
                }
            }
        })
    })
}

// MARK: keeping it reachable

async fn go_online(app: &AppHandle) -> Result<Arc<Link>, String> {
    let remote = app.state::<Remote>();
    let mut link = remote.link.lock().await;
    if let Some(link) = &*link {
        return Ok(link.clone());
    }
    let started = Link::start(&crate::home(), std::env::var_os("ARCHITECT_LINK_LOCAL").is_some()).await;
    *remote.error.lock().unwrap() = started.as_ref().err().cloned();
    let new = started?;
    tauri::async_runtime::spawn(new.clone().serve(handler(app)));
    (*link, *remote.now.lock().unwrap()) = (Some(new.clone()), Some(new.clone()));
    Ok(new)
}

fn is_paired(remote: &Remote) -> bool {
    remote.now.lock().unwrap().as_ref().map_or_else(|| !paired_in(&crate::home()).is_empty(), |l| !l.peers().is_empty())
}

fn wanted(key: &str) -> bool {
    crate::settings::settings().ok().and_then(|s| s.get(key)?.as_bool()).unwrap_or(true)
}

/// Goes online when a Mac is paired, and follows the settings about it, on a thread that stays.
pub fn start(app: &AppHandle) {
    // A second copy that could not open the store must not answer in place of the first.
    if app.state::<crate::Shared>().lock().unwrap().is_err() {
        return;
    }
    let (kick, kicked) = queue();
    *app.state::<Remote>().kick.lock().unwrap() = Some(kick);
    let app = app.clone();
    std::thread::spawn(move || {
        let (mut tray, mut sign_in, mut awake) = (false, None, false);
        loop {
            let paired = is_paired(&app.state::<Remote>());
            if paired {
                let _ = tauri::async_runtime::block_on(go_online(&app)); // tried again when it fails
            }
            if paired != tray {
                tray = paired;
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || show_tray(&handle, paired));
            }
            let starts = paired && wanted("remote.startAtSignIn");
            if sign_in != Some(starts) {
                sign_in = Some(starts);
                start_at_sign_in(starts);
            }
            let stays = paired && wanted("remote.keepAwake");
            if stays != awake {
                awake = stays;
                keep_awake(awake); // holds for as long as this thread lives
            }
            if kicked.recv_timeout(Duration::from_secs(15)) == Err(RecvTimeoutError::Disconnected) {
                return;
            }
        }
    });
}

/// The app quits: the Macs hear it at once.
pub fn stop(app: &AppHandle) {
    if let Some(link) = app.state::<Remote>().now.lock().unwrap().take() {
        tauri::async_runtime::block_on(async { drop(tokio::time::timeout(Duration::from_secs(1), link.close()).await) });
    }
}

pub fn show_window(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show().and_then(|_| window.unminimize()).and_then(|_| window.set_focus());
    }
}

/// Whether the app was started at sign-in, for paired Macs: then only the tray shows it.
pub fn starts_hidden() -> bool {
    std::env::args().any(|a| a == "--hidden") && !paired_in(&crate::home()).is_empty()
}

fn show_tray(app: &AppHandle, on: bool) {
    if !on {
        app.remove_tray_by_id(TRAY);
        return show_window(app); // else nothing would lead to it
    }
    let build = || -> tauri::Result<()> {
        let open = MenuItem::with_id(app, "open", "Open Architect", true, None::<&str>)?;
        let quit = MenuItem::with_id(app, "quit", "Quit Architect", true, None::<&str>)?;
        let mut tray = TrayIconBuilder::with_id(TRAY)
            .menu(&Menu::with_items(app, &[&open, &quit])?)
            .tooltip("Architect: paired Macs can connect")
            .show_menu_on_left_click(false)
            .on_menu_event(|app, e| match e.id().as_ref() {
                "quit" => drop(app.emit_to("main", "quit", ())), // the window asks about unsaved files first
                _ => show_window(app),
            })
            .on_tray_icon_event(|tray, e| {
                if matches!(e, TrayIconEvent::Click { button: MouseButton::Left, .. }) {
                    show_window(tray.app_handle());
                }
            });
        if let Some(icon) = app.default_window_icon() {
            tray = tray.icon(icon.clone());
        }
        tray.build(app).map(drop)
    };
    if let Err(e) = build() {
        eprintln!("architect: no tray icon: {e}");
    }
}

/// Windows starts what is in this key of the registry when the owner signs in.
fn start_at_sign_in(on: bool) {
    if !cfg!(windows) || std::env::var_os("ARCHITECT_HOME").is_some() {
        return; // never for a test instance
    }
    let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
    let mut c = crate::system::quiet("reg.exe");
    match (on, crate::exe()) {
        (true, Ok(exe)) => c.args(["add", key, "/v", "Architect", "/t", "REG_SZ", "/f", "/d", &format!("\"{}\" --hidden", exe.display())]),
        _ => c.args(["delete", key, "/v", "Architect", "/f"]),
    };
    let _ = c.output(); // deleting one that is not there fails
}

/// The screen may still turn off, and closing a laptop's lid still puts it to sleep.
fn keep_awake(on: bool) {
    #[cfg(windows)]
    {
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn SetThreadExecutionState(flags: u32) -> u32;
        }
        unsafe { SetThreadExecutionState(0x8000_0000 | if on { 1 } else { 0 }) }; // ES_CONTINUOUS, ES_SYSTEM_REQUIRED
    }
    let _ = on;
}

// MARK: the settings page

fn computer() -> String {
    let named = std::env::var("COMPUTERNAME").ok().filter(|n| !n.is_empty());
    named.or_else(|| crate::system::output("hostname", &[], &crate::home()).ok()).map_or("PC".into(), |n| n.trim().into())
}

#[tauri::command]
pub fn remote_state(remote: State<Remote>) -> Value {
    let link = remote.now.lock().unwrap().clone();
    let clients = remote.clients.lock().unwrap();
    let peers = link.as_ref().map_or_else(|| paired_in(&crate::home()), |l| l.peers());
    let paired: Vec<Value> = peers.iter().map(|p| json!({ "id": p.id, "name": p.name, "folders": p.folders, "connected": clients.values().any(|c| c.peer == p.id) })).collect();
    let offer = match link.map_or(Offer::None, |l| l.offer()) {
        Offer::None => Value::Null,
        Offer::Open { number, code, seconds, tries_left } => json!({ "state": "open", "number": number, "code": code, "seconds": seconds, "tries": tries_left }),
        Offer::Paired(peer) => json!({ "state": "paired", "name": peer.name }),
        Offer::TooManyTries => json!({ "state": "tries" }),
        Offer::TooLate => json!({ "state": "late" }),
    };
    json!({ "paired": paired, "offer": offer, "error": *remote.error.lock().unwrap() })
}

fn checked(folders: Option<Vec<String>>) -> Result<Option<Vec<String>>, String> {
    crate::access::checked(folders, &std::env::home_dir().unwrap_or_default(), &crate::home())
}

/// Why these folders can't be shared, before a Mac is paired with them.
#[tauri::command(async)]
pub fn remote_check_access(folders: Option<Vec<String>>) -> Result<(), String> {
    checked(folders).map(drop)
}

/// `folders`: all the Mac that pairs may use; without them it may use everything.
#[tauri::command]
pub async fn remote_pair(app: AppHandle, folders: Option<Vec<String>>) -> Result<(), String> {
    let folders = checked(folders)?;
    go_online(&app).await?.start_pairing(&computer(), folders);
    Ok(())
}

/// Changes what a paired Mac may use. It is cut off, and connects again with that.
#[tauri::command]
pub async fn remote_access(app: AppHandle, id: String, folders: Option<Vec<String>>) -> Result<(), String> {
    let folders = checked(folders)?;
    go_online(&app).await?.set_folders(&id, folders)
}

#[tauri::command(async)]
pub fn remote_stop_pairing(remote: State<Remote>) {
    if let Some(link) = &*remote.now.lock().unwrap() {
        link.stop_pairing();
    }
    kick(&remote);
}

#[tauri::command]
pub async fn remote_remove(app: AppHandle, id: String) -> Result<(), String> {
    go_online(&app).await?.remove(&id)?;
    kick(&app.state::<Remote>());
    Ok(())
}

/// The settings about it changed, or a Mac was paired.
#[tauri::command]
pub fn remote_apply(remote: State<Remote>) {
    kick(&remote);
}

fn kick(remote: &Remote) {
    if let Some(kick) = &*remote.kick.lock().unwrap() {
        let _ = kick.send(());
    }
}

/// Closing the window only hides it while Macs are paired. False when there are none, and it should close.
#[tauri::command]
pub fn remote_hide(app: AppHandle, remote: State<Remote>) -> bool {
    let hide = is_paired(&remote) && app.tray_by_id(TRAY).is_some();
    hide && app.get_webview_window("main").is_some_and(|w| w.hide().is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_a_mac_may_call() {
        for good in ["projects", "open_terminal", "code_save", "plugin:app|version", "plugins", "folders"] {
            assert!(refused(good).is_none(), "{good}");
        }
        for bad in ["plugin:dialog|open", "plugin:window|close", "plugin:event|emit", "browser_go", "code_open", "remote_pair", "remote_remove", "reveal", "notify", "drive_say"] {
            assert!(refused(bad).is_some(), "{bad}");
        }
    }

    #[test]
    fn frames_and_channels() {
        assert_eq!(frame(1, &[7, 258], b"ab"), [1, 0, 0, 0, 10, 0, 0, 0, 7, 0, 0, 1, 2, b'a', b'b']);
        assert_eq!(said(json!(1)), [0, 0, 0, 0, 1, b'1']);
        assert_eq!(channels(&json!({ "args": { "output": "__CHANNEL__:4000000000", "x": "__CHANNEL__:no", "n": 3 } })), [4_000_000_000]);
        assert!(channels(&json!({})).is_empty());
    }
}
