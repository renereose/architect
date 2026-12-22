//! Panels: web pages of a plugin, which are untrusted code. Each gets a window of its own, never a frame in the main
//! one: Tauri puts its invoke key into frames on Windows. The window's label is in no capability, and `only_main` in
//! main.rs refuses it every command of the app, because Tauri takes a page of a registered scheme for one of its own.
//! It loads its plugin's files and nothing else, and reaches the app only through `architect.*`: requests to its own
//! scheme, answered here. Whose they are is told by the window they come from, not by what they say.

use super::{Shared, plain};
use crate::board::{self, list, text};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Sender, channel};
use std::time::Duration;
use tauri::http::{Method, Request, Response};
use tauri::webview::{NewWindowResponse, PermissionResponse};
use tauri::{AppHandle, Emitter, Manager, State, Url, WebviewUrl, WebviewWindowBuilder, Window, WindowEvent};

pub const SCHEME: &str = "architect-plugin";
/// Where the page's calls go. No file has such a name: ones that start with a dot are refused.
const CALL: &str = "/.architect/call";
const MAX_CALL: usize = 256 * 1024;
const MAX_FILE: u64 = 20_000_000;

/// An open panel, by its window's label.
#[derive(Clone, Default)]
pub struct Opened {
    /// The plugin's id.
    pub plugin: String,
    pub name: String,
    title: String,
    folder: PathBuf,
    panel: Value,
    pub project: String,
    network: bool,
    /// The project's tasks as last told, by id.
    seen: BTreeMap<String, Value>,
}

#[derive(Default)]
pub struct Panels {
    open: Mutex<HashMap<String, Opened>>,
    theme: Mutex<Value>,
    /// Who waits for the owner's answer about a line, by the question's id.
    answers: Mutex<HashMap<String, Sender<String>>>,
    asking: AtomicBool,
}

// MARK: files

/// What the page may load besides its own files: nothing, or with `network` any http(s) and ws(s) address. Inline
/// scripts and styles are allowed (a panel is one page); frames of others, forms, `<base>`, windows, dialogs,
/// downloads and, without `network`, WebRTC are not.
fn policy(network: bool) -> String {
    let (net, sockets, rtc) = if network { (" http: https:", " http: https: ws: wss:", "") } else { ("", "", "; webrtc 'block'") };
    format!(
        "default-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:{net}; connect-src 'self' data: blob:{sockets}; frame-src 'self'; \
         child-src 'self' blob:; worker-src 'self' blob:; object-src 'none'; form-action 'none'; base-uri 'none'; frame-ancestors 'self'; \
         sandbox allow-scripts allow-same-origin allow-forms{rtc}"
    )
}

fn decode(path: &str) -> Option<String> {
    let mut bytes = path.bytes();
    let mut out = vec![];
    while let Some(b) = bytes.next() {
        let hex = |b: Option<u8>| (b? as char).to_digit(16);
        out.push(if b == b'%' { (hex(bytes.next())? * 16 + hex(bytes.next())?) as u8 } else { b });
    }
    String::from_utf8(out).ok()
}

/// The file for a request's path (still percent-encoded), or the status that says why not. Checked by the name and
/// again by the real one: a link, or Windows' short name of a hidden folder (GIT~1), leads elsewhere than it says.
fn file(root: &Path, path: &str) -> Result<PathBuf, u16> {
    let path = decode(path).ok_or(403u16)?;
    let good = |p: &str| !p.is_empty() && !p.starts_with('.') && !p.ends_with(['.', ' ']) && !p.contains(['\\', ':', '\0', '*', '?', '"', '<', '>', '|']);
    let rel = path.strip_prefix('/').filter(|r| r.split('/').all(good)).ok_or(403u16)?;
    let root = root.canonicalize().map_err(|_| 404u16)?;
    let real = root.join(rel).canonicalize().map_err(|_| 404u16)?;
    let inside = real.strip_prefix(&root).map_err(|_| 403u16)?;
    if inside.components().any(|c| c.as_os_str().to_string_lossy().starts_with('.')) {
        return Err(403);
    }
    let m = real.metadata().map_err(|_| 404u16)?;
    if !m.is_file() { Err(404) } else if m.len() > MAX_FILE { Err(403) } else { Ok(real) }
}

fn mime(file: &Path) -> &'static str {
    match file.extension().unwrap_or_default().to_string_lossy().to_lowercase().as_str() {
        "html" | "htm" => "text/html; charset=utf-8",
        "js" | "mjs" => "text/javascript; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "json" | "map" => "application/json; charset=utf-8",
        "txt" | "md" => "text/plain; charset=utf-8",
        "svg" => "image/svg+xml",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "ico" => "image/x-icon",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "wasm" => "application/wasm",
        _ => "application/octet-stream",
    }
}

fn answer(status: u16, kind: &str, body: Vec<u8>, network: bool) -> Response<Vec<u8>> {
    Response::builder()
        .status(status)
        .header("Content-Type", kind)
        .header("Content-Security-Policy", policy(network))
        .header("Permissions-Policy", "camera=(), microphone=(), geolocation=(), display-capture=(), clipboard-read=(), usb=(), serial=(), hid=(), bluetooth=(), midi=()")
        .header("X-Content-Type-Options", "nosniff")
        .header("Cache-Control", "no-store")
        .header("X-DNS-Prefetch-Control", "off")
        .header("Referrer-Policy", "no-referrer")
        .body(body)
        .unwrap()
}

/// One request of a panel's window; `opened` is none for any other window, which gets nothing. `call` answers
/// `architect.*`.
fn serve(opened: Option<&Opened>, request: &Request<Vec<u8>>, call: impl FnOnce(&str, &Map<String, Value>) -> Result<Value, String>) -> Response<Vec<u8>> {
    let refused = |status| answer(status, "text/plain; charset=utf-8", if status == 404 { "Not found" } else { "Refused" }.into(), false);
    let Some(o) = opened.filter(|_| request.uri().authority().is_some_and(|a| a.as_str() == "localhost")) else { return refused(403) };
    let path = request.uri().path();
    if path == CALL {
        // Without the header it is not another page's: a browser puts it on every POST of one.
        let own = request.headers().get("Origin").is_none_or(|h| h.to_str().is_ok_and(is_own_origin));
        if request.method() != Method::POST || !own || request.body().len() > MAX_CALL {
            return refused(403);
        }
        let body: Value = serde_json::from_slice(request.body()).unwrap_or_default();
        let empty = Map::new();
        let said = match call(body["call"].as_str().unwrap_or_default(), body["args"].as_object().unwrap_or(&empty)) {
            Ok(value) => json!({ "value": value }),
            Err(error) => json!({ "error": error }),
        };
        return answer(200, "application/json; charset=utf-8", said.to_string().into_bytes(), o.network);
    }
    if request.method() != Method::GET && request.method() != Method::HEAD {
        return refused(403);
    }
    match file(&o.folder, path).and_then(|f| Ok((mime(&f), std::fs::read(&f).map_err(|_| 404u16)?))) {
        Ok((kind, data)) => answer(200, kind, data, o.network),
        Err(status) => refused(status),
    }
}

/// Windows has no schemes of an app's own: there the pages are at http://architect-plugin.localhost.
fn is_own_origin(origin: &str) -> bool {
    origin == if cfg!(windows) { "http://architect-plugin.localhost" } else { "architect-plugin://localhost" }
}

/// Where a panel's window may go: its plugin's pages.
fn is_own(url: &Url) -> bool {
    is_own_origin(&format!("{}://{}", url.scheme(), url.authority()))
}

/// For `register_asynchronous_uri_scheme_protocol`. On a thread of its own, as a call may wait for the owner.
pub fn protocol(context: tauri::UriSchemeContext<'_, tauri::Wry>, request: Request<Vec<u8>>, responder: tauri::UriSchemeResponder) {
    let (app, label) = (context.app_handle().clone(), context.webview_label().to_string());
    std::thread::spawn(move || {
        let panels = app.state::<Panels>();
        let opened = panels.open.lock().unwrap().get(&label).cloned();
        let said = serve(opened.as_ref(), &request, |name, args| {
            let Some(o) = &opened else { return Err("Refused.".into()) };
            let theme = panels.theme.lock().unwrap().clone();
            call(&app.state::<crate::Shared>(), &app.state::<Shared>(), o, &theme, &App { app: &app, panels: &panels }, name, args)
        });
        responder.respond(said);
    });
}

// MARK: the bridge

/// What a call does outside the store; the tests answer for the owner.
trait Acts {
    /// "once", "always" or "no".
    fn ask(&self, line: &str, o: &Opened) -> Result<String, String>;
    fn tell(&self, event: &str, detail: Value);
}

struct App<'a> {
    app: &'a AppHandle,
    panels: &'a Panels,
}

impl Acts for App<'_> {
    fn tell(&self, event: &str, detail: Value) {
        let _ = self.app.emit_to("main", event, detail);
        if event != "changed" {
            let _ = self.app.get_webview_window("main").map(|w| w.set_focus());
        }
    }

    /// Asked in the main window. One question at a time, across all panels.
    fn ask(&self, line: &str, o: &Opened) -> Result<String, String> {
        if self.panels.asking.swap(true, Ordering::SeqCst) {
            return Err("The owner is answering another request; try again.".into());
        }
        let (id, (send, receive)) = (board::new_id(), channel());
        self.panels.answers.lock().unwrap().insert(id.clone(), send);
        self.tell("plugin-ask", json!({ "id": id, "title": o.title, "line": line }));
        let said = receive.recv_timeout(Duration::from_secs(600)).unwrap_or("no".into());
        self.panels.answers.lock().unwrap().remove(&id);
        self.panels.asking.store(false, Ordering::SeqCst);
        Ok(said)
    }
}

/// The permission a call needs; none for a name there is no call of.
fn needs(call: &str) -> Option<Option<&'static str>> {
    Some(match call {
        "project" | "theme" | "permissions" => None,
        "tasks.list" => Some("tasks:read"),
        "tasks.add" | "tasks.setStatus" => Some("tasks:write"),
        "files.open" => Some("files:read"),
        "terminal.run" => Some("terminal:run"),
        _ => return None,
    })
}

fn task_json(project: &Value, t: &Value) -> Value {
    let priority = t["priority"].as_str().unwrap_or("none");
    json!({ "id": board::reference(project, t), "title": t["title"], "status": t["status"], "priority": priority, "labels": list(t, "labels") })
}

/// One call from a page, checked against what the owner granted the plugin at this moment.
fn call(store: &crate::Shared, plugins: &Shared, o: &Opened, theme: &Value, acts: &impl Acts, name: &str, args: &Map<String, Value>) -> Result<Value, String> {
    let needed = needs(name).ok_or(format!("There is no call {name}."))?;
    let may = || match needed {
        Some(n) if !plugins.lock().unwrap().granted(&o.plugin).contains(n) => Err(format!("Not allowed: {} was not granted {n}.", o.title)),
        _ => Ok(()),
    };
    may()?;
    let p = crate::with(store, |s| s.project(&o.project).cloned()).map_err(|_| "The project is gone.")?;
    let get = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or_default().trim();
    let known = |status: &str| board::STATUSES.iter().any(|s| s.0 == status);
    let who = format!("plugin · {}", o.title);
    let statuses = || board::STATUSES.map(|s| s.0).join(", ");
    match name {
        "project" => Ok(json!({
            "name": p["name"], "folder": p["path"], "activeFolder": crate::folder(&p), "key": p["key"], "panel": o.panel["id"], "where": o.panel["where"],
        })),
        "theme" => Ok(theme.clone()),
        "permissions" => Ok(json!(plugins.lock().unwrap().granted(&o.plugin))),
        "tasks.list" => Ok(list(&p, "tasks").iter().map(|t| task_json(&p, t)).collect()),
        "tasks.add" => {
            let (title, detail, status) = (get("title"), get("detail"), get("status"));
            if !(1..=300).contains(&title.chars().count()) {
                return Err("A task needs a title of 1 to 300 characters.".into());
            }
            if detail.chars().count() > 20_000 {
                return Err("The detail is longer than 20,000 characters.".into());
            }
            if !status.is_empty() && !known(status) {
                return Err(format!("Status must be one of {}.", statuses()));
            }
            let task = board::new_task(title, if status.is_empty() { "inbox" } else { status }, &format!("From plugin {}", o.title), detail);
            let id = text(&task, "id").to_string();
            changed(store, o, &who, &id, acts, |p| Ok(board::list_mut(p, "tasks").push(task)))
        }
        "tasks.setStatus" => {
            let status = get("status");
            if !known(status) || status == "inbox" {
                return Err(format!("Status must be one of {}.", statuses().replace("inbox, ", "")));
            }
            let t = list(&p, "tasks").iter().find(|t| board::reference(&p, t).eq_ignore_ascii_case(get("id"))).ok_or(format!("There is no task {}.", get("id")))?;
            let id = text(t, "id").to_string();
            changed(store, o, &who, &id, acts, |p| Ok(board::task_mut(p, &id)?["status"] = status.into()))
        }
        "files.open" => {
            let root = crate::folder(&p);
            let path = inside(&root, get("path")).ok_or("There is no such file in the project's folder.")?;
            acts.tell("plugin-open", json!({ "project": o.project, "path": path, "line": args.get("line").and_then(Value::as_f64).map(|l| l.max(1.0) as u64) }));
            Ok(true.into())
        }
        "terminal.run" => {
            let line = get("line");
            if line.is_empty() || line.chars().count() > 2000 || !plain(line) {
                return Err("Give one line of shell, up to 2,000 characters, without line breaks or control characters.".into());
            }
            if !plugins.lock().unwrap().line_allowed(&o.plugin, line) {
                let said = acts.ask(line, o)?;
                may()?; // it may have been taken back while the owner was asked
                match said.as_str() {
                    "always" => plugins.lock().unwrap().allow_line(&o.plugin, line)?,
                    "once" => {}
                    _ => return Err("The owner did not run it.".into()),
                }
            }
            acts.tell("plugin-run", json!({ "project": o.project, "title": o.title, "line": line }));
            Ok(true.into())
        }
        _ => Err(format!("There is no call {name}.")),
    }
}

/// Changes the board as the plugin and gives the task as it is then.
fn changed(store: &crate::Shared, o: &Opened, who: &str, id: &str, acts: &impl Acts, f: impl FnOnce(&mut Value) -> Result<(), String>) -> Result<Value, String> {
    let task = crate::with(store, |s| {
        s.edit(&o.project, who, f)?;
        let p = s.project(&o.project)?;
        board::find(list(p, "tasks"), id).map(|t| task_json(p, t)).ok_or("It was not saved.".into())
    })?;
    acts.tell("changed", Value::Null);
    Ok(task)
}

/// `path`, relative to `root` or absolute, when it names a file in it: relative, with forward slashes.
fn inside(root: &Path, path: &str) -> Option<String> {
    if path.is_empty() || path.len() > 4096 || path.contains('\0') {
        return None;
    }
    let path = Path::new(path);
    let rel = if path.is_absolute() { path.strip_prefix(root).ok()? } else { path };
    let rel = rel.to_str()?.replace('\\', if cfg!(windows) { "/" } else { "\\" });
    crate::system::inside(root, &rel).ok()?.is_file().then_some(rel)
}

// MARK: the page's scripts

/// `architect.*`, defined before the page's own scripts and fixed: the page cannot replace it. And the theme, as CSS
/// variables (--arch-bg, --arch-text, …) and the color-scheme on <html>.
const API: &str = r#"
(function () {
  'use strict';
  if (window !== window.top) return;
  var post = window.fetch.bind(window), text = JSON.stringify;
  var call = function (name, args) {
    return post('/.architect/call', { method: 'POST', body: text({ call: name, args: args || {} }) })
      .then(function (r) { return r.json(); })
      .then(function (r) { if (r.error !== undefined) throw new Error(r.error); return r.value; });
  };
  var api = {
    project: function () { return call('project'); },
    theme: function () { return call('theme'); },
    permissions: function () { return call('permissions'); },
    tasks: Object.freeze({
      list: function () { return call('tasks.list'); },
      add: function (task) { return call('tasks.add', task); },
      setStatus: function (id, status) { return call('tasks.setStatus', { id: id, status: status }); }
    }),
    files: Object.freeze({ open: function (path, line) { return call('files.open', line ? { path: path, line: line } : { path: path }); } }),
    terminal: Object.freeze({ run: function (line) { return call('terminal.run', { line: line }); } }),
    on: function (event, fn) {
      var l = function (e) { fn(e.detail); };
      window.addEventListener('architect:' + event, l);
      return function () { window.removeEventListener('architect:' + event, l); };
    }
  };
  Object.defineProperty(window, 'architect', { value: Object.freeze(api), writable: false, configurable: false });
  window.addEventListener('architect:theme', function (e) {
    var t = e.detail, s = document.documentElement && document.documentElement.style;
    if (!t || !t.colors || !s) return;
    for (var k in t.colors) s.setProperty('--arch-' + k, t.colors[k]);
    s.colorScheme = t.dark ? 'dark' : 'light';
  });
  var tell = function () { window.dispatchEvent(new CustomEvent('architect:theme', { detail: THEME })); };
  if (document.documentElement) tell();
  else {
    var o = new MutationObserver(function () { if (document.documentElement) { o.disconnect(); tell(); } });
    o.observe(document, { childList: true });
  }
})();
"#;

/// Takes WebRTC away in every frame, besides what the page's policy says.
const NO_PEERS: &str = r#"
(function () {
  ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCIceCandidate', 'RTCSessionDescription'].forEach(function (k) {
    try { Object.defineProperty(window, k, { value: undefined, writable: false, configurable: false }); } catch (e) {}
  });
})();
"#;

/// wry's own arguments, and without `network` a proxy that is not there, for localhost too: what the page's policy
/// should let through one day still goes nowhere. Its own scheme is answered before any proxy is asked.
fn browser_args(network: bool) -> String {
    let own = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection";
    if network { return own.into() }
    format!("{own} --proxy-server=http://127.0.0.1:9 --proxy-bypass-list=<-loopback> --webrtc-ip-handling-policy=disable_non_proxied_udp")
}

// MARK: windows

/// Opens a panel for a project, or brings its window to the front.
#[tauri::command(async)]
pub fn plugin_panel(app: AppHandle, store: State<crate::Shared>, plugins: State<Shared>, panels: State<Panels>, project: String, id: String, panel: String) -> Result<(), String> {
    let p = crate::with(&store, |s| s.project(&project).cloned())?;
    let opened = {
        let all = plugins.lock().unwrap();
        let plugin = all.active().into_iter().find(|p| p.id == id).ok_or("That plugin is not on.")?;
        if plugin.project.as_ref().is_some_and(|own| *own != project) {
            return Err("That plugin belongs to another project.".into());
        }
        Opened {
            plugin: id.clone(), name: plugin.name(), title: plugin.manifest.as_ref().map(|m| m.title.clone()).unwrap_or_default(), folder: plugin.folder.clone(),
            panel: plugin.panels.iter().find(|x| x["id"] == panel.as_str()).ok_or("That panel is gone.")?.clone(),
            network: all.granted(&id).contains("network"), seen: tasks(&p), project: project.clone(),
        }
    };
    let there = panels.open.lock().unwrap().iter().find(|(_, o)| o.plugin == id && o.project == project && o.panel["id"] == panel.as_str()).map(|(l, _)| l.clone());
    if let Some(window) = there.and_then(|l| app.get_webview_window(&l)) {
        return window.unminimize().and_then(|_| window.show()).and_then(|_| window.set_focus()).map_err(|e| e.to_string());
    }
    let label = format!("panel-{}", board::new_id());
    let url: Url = format!("{SCHEME}://localhost/{}", text(&opened.panel, "page")).parse().map_err(|_| "The panel's page has no address.")?;
    let size = if opened.panel["where"] == "tab" { (900.0, 700.0) } else { (420.0, opened.panel["height"].as_f64().unwrap_or(180.0)) };
    let (name, network) = (opened.name.clone(), opened.network);
    let title = format!("{} · {}", text(&opened.panel, "title"), text(&p, "name"));
    let theme = panels.theme.lock().unwrap().to_string();
    panels.open.lock().unwrap().insert(label.clone(), opened);
    let build = || -> tauri::Result<()> {
        // A folder for each plugin, and another with network: what a page stores is gone when its window closes, but
        // until then one plugin must not find what another left at the same address.
        let data = app.path().app_local_data_dir()?.join("panels").join(if network { "network" } else { "closed" }).join(&name);
        WebviewWindowBuilder::new(&app, &label, WebviewUrl::CustomProtocol(url))
            .title(title)
            .inner_size(size.0, size.1)
            .incognito(true)
            .data_directory(data)
            .additional_browser_args(&browser_args(network))
            .devtools(false)
            .initialization_script_for_all_frames(if network { "" } else { NO_PEERS })
            .initialization_script(API.replace("THEME", &theme))
            .on_navigation(is_own)
            // The script above has the theme of when the window was opened; a page loaded later gets the one of now.
            .on_page_load(|window, _| {
                let theme = window.state::<Panels>().theme.lock().unwrap().clone();
                let _ = window.eval(format!("window.dispatchEvent(new CustomEvent('architect:theme', {{ detail: {theme} }}))"));
            })
            .on_new_window(|_, _| NewWindowResponse::Deny)
            .on_download(|_, _| false)
            .on_permission_request(|_, _| PermissionResponse::Deny)
            .build()
            .map(drop)
    };
    build().map_err(|e| {
        panels.open.lock().unwrap().remove(&label);
        e.to_string()
    })
}

/// Closes the windows of the panels `which` picks.
pub fn close(app: &AppHandle, which: impl Fn(&Opened) -> bool) {
    let labels: Vec<String> = app.state::<Panels>().open.lock().unwrap().iter().filter(|(_, o)| which(o)).map(|(l, _)| l.clone()).collect();
    for label in labels {
        app.state::<Panels>().open.lock().unwrap().remove(&label); // from here on it is refused everything
        if let Some(window) = app.get_webview_window(&label) {
            let _ = window.destroy();
        }
    }
}

/// Closes the panels whose plugin or project is gone or off, and the ones whose right to the network changed.
pub fn settle(app: &AppHandle) {
    let projects: Vec<String> = super::projects(&app.state::<crate::Shared>()).unwrap_or_default().into_iter().map(|p| p.0).collect();
    let on: HashMap<String, bool> = {
        let p = app.state::<Shared>();
        let p = p.lock().unwrap();
        p.active().iter().map(|a| (a.id.clone(), p.granted(&a.id).contains("network"))).collect()
    };
    close(app, |o| on.get(&o.plugin) != Some(&o.network) || !projects.contains(&o.project));
}

/// The panels go with the main window, so they never keep the app running.
pub fn on_window_event(window: &Window, event: &WindowEvent) {
    if !matches!(event, WindowEvent::Destroyed) {
        return;
    }
    if window.label() == "main" { close(window.app_handle(), |_| true) }
    else { drop(window.state::<Panels>().open.lock().unwrap().remove(window.label())) }
}

// MARK: what the pages hear

/// The permission needed to hear an event.
fn hears(event: &str) -> Option<&'static str> {
    match event {
        "taskChanged" => Some("tasks:read"),
        "fileSaved" => Some("files:read"),
        _ => None,
    }
}

fn send(app: &AppHandle, label: &str, plugin: &str, event: &str, detail: &Value) {
    let may = hears(event).is_none_or(|n| app.state::<Shared>().lock().unwrap().granted(plugin).contains(n));
    if let Some(window) = app.get_webview_window(label).filter(|_| may) {
        let _ = window.eval(format!("window.dispatchEvent(new CustomEvent({}, {{ detail: {detail} }}))", json!(format!("architect:{event}"))));
    }
}

/// To every panel of a project, or to all.
fn send_all(app: &AppHandle, project: Option<&str>, event: &str, detail: &Value) {
    let open = app.state::<Panels>().open.lock().unwrap().clone();
    for (label, o) in open.iter().filter(|(_, o)| project.is_none_or(|p| p == o.project)) {
        send(app, label, &o.plugin, event, detail);
    }
}

fn tasks(project: &Value) -> BTreeMap<String, Value> {
    list(project, "tasks").iter().map(|t| (text(t, "id").to_string(), task_json(project, t))).collect()
}

/// What a panel is told after the tasks changed.
fn differences(old: &BTreeMap<String, Value>, new: &BTreeMap<String, Value>) -> Vec<Value> {
    let changed = new.iter().filter(|(id, t)| old.get(*id) != Some(t)).map(|(_, t)| t.clone());
    changed.chain(old.iter().filter(|(id, _)| !new.contains_key(*id)).map(|(_, t)| json!({ "id": t["id"], "removed": true }))).collect()
}

/// The window calls this after each change of the projects.
#[tauri::command(async)]
pub fn plugin_projects_changed(app: AppHandle, store: State<crate::Shared>, panels: State<Panels>) -> Result<(), String> {
    if panels.open.lock().unwrap().is_empty() {
        return Ok(());
    }
    settle(&app);
    let mut told = vec![];
    for (label, o) in panels.open.lock().unwrap().iter_mut() {
        let Ok(now) = crate::with(&store, |s| s.project(&o.project).map(tasks)) else { continue };
        told.extend(differences(&o.seen, &now).into_iter().map(|d| (label.clone(), o.plugin.clone(), d)));
        o.seen = now;
    }
    for (label, plugin, detail) in told { send(&app, &label, &plugin, "taskChanged", &detail) }
    Ok(())
}

/// The window's theme: its colors by name, as #RRGGBB.
#[tauri::command(async)]
pub fn plugin_theme(app: AppHandle, panels: State<Panels>, dark: bool, colors: Map<String, Value>) {
    let good = |(k, v): &(String, Value)| super::is("^[a-z]+$", k) && v.as_str().is_some_and(|c| super::is("^#[0-9a-fA-F]{6}$", c));
    let theme = json!({ "dark": dark, "colors": colors.into_iter().filter(good).collect::<Map<_, _>>() });
    *panels.theme.lock().unwrap() = theme.clone();
    send_all(&app, None, "theme", &theme);
}

/// The owner's answer to a line a panel wants to run.
#[tauri::command(async)]
pub fn plugin_answer(panels: State<Panels>, id: String, answer: String) {
    if let Some(waiting) = panels.answers.lock().unwrap().remove(&id) {
        let _ = waiting.send(answer);
    }
}

/// A Claude session finished its turn.
pub fn hook(app: &AppHandle, store: &crate::Shared, message: &Value) {
    let hook = &message["architect_hook"];
    if text(hook, "hook_event_name") != "Stop" || app.state::<Panels>().open.lock().unwrap().is_empty() {
        return;
    }
    if let Ok(Some(project)) = crate::with(store, |s| Ok(crate::agents::project_for(s, text(hook, "cwd")))) {
        send_all(app, Some(&project), "agentStopped", &json!({}));
    }
}

/// The Code tab has written a file.
pub fn saved(app: &AppHandle, project: &str, path: &str) {
    send_all(app, Some(project), "fileSaved", &json!({ "path": path }));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::plugins::Plugins;
    use std::cell::RefCell;
    use std::sync::Arc;

    fn write(root: &Path, rel: &str, text: &str) {
        let f = root.join(rel);
        std::fs::create_dir_all(f.parent().unwrap()).unwrap();
        std::fs::write(f, text).unwrap();
    }

    #[test]
    fn serves_a_plugins_own_files_only() {
        let home = crate::store::tests::home();
        let root = home.join("plug");
        for f in ["panels/a.html", ".git/config", ".hidden.html", "a.html"] { write(&root, f, "a"); }
        write(&home, "outside/secret.txt", "secret");
        assert!(file(&root, "/panels/a.html").is_ok() && file(&root, "/panels%2Fa.html").is_ok());
        for bad in ["/../outside/secret.txt", "/panels/%2E%2E/%2E%2E/outside/secret.txt", "/panels%2F..%2F..%2Foutside%2Fsecret.txt", "/.git/config", "/.hidden.html",
            "//etc/passwd", "/panels%5C..%5C..%5Coutside%5Csecret.txt", "/a.html::$DATA", "/C:/x", "/a.html%00", "/a.html.", "/a.html%20", "/%zz", "/%", "", "/", CALL] {
            assert_eq!(file(&root, bad), Err(403), "{bad}");
        }
        assert_eq!((file(&root, "/panels/none.html"), file(&root, "/panels")), (Err(404), Err(404)));
        #[cfg(unix)]
        {
            use std::os::unix::fs::symlink;
            symlink(home.join("outside/secret.txt"), root.join("panels/out.txt")).unwrap();
            symlink(home.join("outside"), root.join("outdir")).unwrap();
            symlink(root.join(".git"), root.join("git1")).unwrap(); // as a short name on Windows
            symlink(root.join("a.html"), root.join("inside.html")).unwrap();
            for bad in ["/panels/out.txt", "/outdir/secret.txt", "/git1/config"] { assert_eq!(file(&root, bad), Err(403), "{bad}"); }
            assert!(file(&root, "/inside.html").is_ok());
        }
        std::fs::File::create(root.join("big.bin")).unwrap().set_len(MAX_FILE + 1).unwrap();
        assert_eq!(file(&root, "/big.bin"), Err(403));

        let own = if cfg!(windows) { "http://architect-plugin.localhost" } else { "architect-plugin://localhost" };
        let o = Opened { folder: root.clone(), ..Default::default() };
        let ask = |o: Option<&Opened>, method: &str, url: &str, origin: &str, body: Vec<u8>| {
            let r = Request::builder().method(method).uri(url).header("Origin", origin).body(body).unwrap();
            let said = serve(o, &r, |name, _| Ok(name.into()));
            (said.status().as_u16(), String::from_utf8(said.body().clone()).unwrap(), said.headers()["Content-Security-Policy"].to_str().unwrap().to_string())
        };
        let page = "architect-plugin://localhost/a.html?x=1";
        let there = "architect-plugin://localhost/.architect/call";
        let (status, body, csp) = ask(Some(&o), "GET", page, "", vec![]);
        assert!(status == 200 && body == "a" && !csp.contains("http") && csp.contains("webrtc 'block'") && csp.contains("connect-src 'self' data: blob:;"));
        assert!(policy(true).contains("https:") && !policy(true).contains("webrtc"));
        assert_eq!(ask(None, "GET", page, "", vec![]).0, 403, "another window");
        for bad in ["architect-plugin://evil.com/a.html", "architect-plugin://localhost:80/a.html", "architect-plugin://me@localhost/a.html"] {
            assert_eq!(ask(Some(&o), "GET", bad, "", vec![]).0, 403, "{bad}");
        }
        assert_eq!(ask(Some(&o), "POST", page, own, vec![]).0, 403);
        assert_eq!(ask(Some(&o), "POST", there, own, br#"{"call":"theme"}"#.to_vec()).1, r#"{"value":"theme"}"#);
        for (method, origin, size) in [("GET", own, 0), ("POST", "https://example.com", 0), ("POST", "null", 0), ("POST", "http://tauri.localhost", 0), ("POST", own, MAX_CALL + 1)] {
            assert_eq!(ask(Some(&o), method, there, origin, vec![b' '; size]).0, 403, "{method} {origin} {size}");
        }
        assert!(is_own(&format!("{own}/a.html").parse().unwrap()));
        for bad in ["https://example.com", "http://tauri.localhost/", "tauri://localhost/", "http://architect-plugin.localhost:81/", "file:///etc", "data:text/html,x", "about:blank"] {
            assert!(!is_own(&bad.parse().unwrap()), "{bad}");
        }
        std::fs::remove_dir_all(home).unwrap();
    }

    #[derive(Default)]
    struct Owner {
        says: RefCell<&'static str>,
        asked: RefCell<Vec<String>>,
        told: RefCell<Vec<(String, Value)>>,
    }
    impl Acts for Owner {
        fn ask(&self, line: &str, _: &Opened) -> Result<String, String> {
            self.asked.borrow_mut().push(line.into());
            Ok(self.says.borrow().to_string())
        }
        fn tell(&self, event: &str, detail: Value) {
            self.told.borrow_mut().push((event.into(), detail));
        }
    }

    /// The bridge part of the Mac app's CheckPluginPanels.swift.
    #[test]
    fn the_bridge_does_what_was_granted() {
        let home = crate::store::tests::home();
        let (dir, folder) = (home.join("plugins").join("panes"), home.join("proj"));
        write(&dir, "plugin.json", r#"{"name":"panes","title":"Panes","permissions":["tasks:read","tasks:write","files:read","terminal:run","network","disk:everything"],"panels":[{"id":"list","where":"tab","title":"List","icon":"bolt","page":"p.html"}]}"#);
        write(&dir, "p.html", "p");
        write(&folder, "src/main.rs", "x");
        write(&home, "outside.txt", "secret");
        let mut s = crate::store::Store::open(&home).unwrap();
        let project = s.add_project(folder.to_str().unwrap()).unwrap();
        let store: crate::Shared = Arc::new(Mutex::new(Ok(s)));
        let mut all = Plugins::open(&home);
        all.reload(&[]);
        let id = dir.to_string_lossy().into_owned();
        let panel = all.get(&id).unwrap().panels[0].clone();
        let plugins: Shared = Mutex::new(all);
        let o = Opened { plugin: id.clone(), name: "panes".into(), title: "Panes".into(), folder: dir, panel, project: project.clone(), ..Default::default() };
        let owner = Owner::default();
        let call = |name: &str, args: Value| call(&store, &plugins, &o, &json!({ "dark": true }), &owner, name, args.as_object().unwrap());

        let calls = [("tasks.list", json!({})), ("tasks.add", json!({ "title": "From a panel" })), ("tasks.setStatus", json!({ "id": "PRO-1", "status": "done" })),
            ("files.open", json!({ "path": "src/main.rs" })), ("terminal.run", json!({ "line": "echo hi" }))];
        for (name, args) in &calls {
            let why = call(name, args.clone()).unwrap_err();
            assert!(why.contains("Not allowed") && why.contains(needs(name).unwrap().unwrap()), "{name}: {why}");
        }
        assert!(owner.asked.borrow().is_empty() && owner.told.borrow().is_empty());
        for name in ["project", "theme", "permissions"] { assert!(call(name, json!({})).is_ok()); }
        assert_eq!(call("project", json!({})).unwrap()["panel"], "list");
        assert!(call("disk.read", json!({})).is_err());

        let grant = |allow: bool, list: &[&str]| {
            let mut p = plugins.lock().unwrap();
            let plugin = p.get(&id).unwrap().clone();
            let key = p.review("permissions", plugin, None, None)["key"].as_str().unwrap().to_string();
            p.confirm(&key, allow, false, &list.iter().map(|s| s.to_string()).collect::<Vec<_>>(), &|_| Err("".into())).unwrap();
        };
        grant(true, &["tasks:read", "tasks:write", "files:read", "network", "disk:everything", "terminal:run"]);
        assert_eq!(plugins.lock().unwrap().granted(&id).len(), 5, "never one the app does not know");
        assert_eq!(call("tasks.add", json!({ "title": "From a panel", "detail": "d" })).unwrap()["id"], "PRO-1");
        let first = || crate::with(&store, |s| Ok(s.project(&project)?["tasks"][0].clone())).unwrap();
        assert_eq!((&first()["status"], &first()["source"], &first()["activity"][0]["who"]), (&json!("inbox"), &json!("From plugin Panes"), &json!("plugin · Panes")));
        call("tasks.setStatus", json!({ "id": "pro-1", "status": "done" })).unwrap();
        assert_eq!(first()["status"], "done");
        for bad in [json!({ "id": "PRO-1", "status": "nope" }), json!({ "id": "PRO-9", "status": "done" }), json!({ "id": "PRO-1", "status": "inbox" })] {
            assert!(call("tasks.setStatus", bad).is_err());
        }
        for bad in [json!({ "title": " " }), json!({ "title": "x", "status": "nope" }), json!({ "title": "x".repeat(301) }), json!({ "title": "x", "detail": "x".repeat(20_001) })] {
            assert!(call("tasks.add", bad).is_err());
        }
        owner.told.borrow_mut().clear();
        call("files.open", json!({ "path": "src/main.rs", "line": 3 })).unwrap();
        call("files.open", json!({ "path": folder.join("src").join("main.rs") })).unwrap();
        assert!(owner.told.borrow().iter().all(|(e, d)| e == "plugin-open" && d["path"] == "src/main.rs"));
        #[cfg(unix)]
        std::os::unix::fs::symlink(home.join("outside.txt"), folder.join("link.txt")).unwrap();
        for bad in ["../outside.txt", "link.txt", "src", home.join("outside.txt").to_str().unwrap(), "src/../../outside.txt", "nope.txt", ""] {
            assert!(call("files.open", json!({ "path": bad })).is_err(), "{bad}");
        }
        assert_eq!(owner.told.borrow().len(), 2);

        // asks for each line, runs nothing refused, remembers only what it is told to
        let run = |line: &str| call("terminal.run", json!({ "line": line }));
        let count = || (owner.asked.borrow().len(), owner.told.borrow().iter().filter(|t| t.0 == "plugin-run").count());
        *owner.says.borrow_mut() = "no";
        assert!(run("echo hi").is_err() && count() == (1, 0));
        *owner.says.borrow_mut() = "once";
        assert!(run("echo hi").is_ok() && count() == (2, 1));
        *owner.says.borrow_mut() = "always";
        assert!(run("echo hi").is_ok() && run(" echo hi ").is_ok() && count() == (3, 3));
        *owner.says.borrow_mut() = "no";
        assert!(run("echo hi; rm -rf ~").is_err() && count() == (4, 3));
        for bad in ["echo a\necho b", "echo \u{1b}[2J", "echo \u{202e}x", ""] { assert!(run(bad).is_err() && count() == (4, 3), "{bad:?}"); }
        assert!(run(&"x".repeat(2001)).is_err() && count() == (4, 3));

        // taken back: at once, with the remembered line
        grant(false, &["tasks:read"]);
        assert!(run("echo hi").is_err() && call("tasks.list", json!({})).is_ok() && call("tasks.add", json!({ "title": "x" })).is_err());
        assert!(!plugins.lock().unwrap().line_allowed(&id, "echo hi"));
        plugins.lock().unwrap().set(&id, &[("off", true.into())]).unwrap();
        assert!(call("tasks.list", json!({})).is_err(), "off");
        drop(store);
        std::fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn tells_what_changed() {
        let of = |tasks: Value| super::tasks(&json!({ "key": "A", "tasks": tasks }));
        let old = of(json!([{ "id": "1", "number": 1, "title": "a", "status": "ready" }, { "id": "2", "number": 2, "title": "b", "status": "ready" }]));
        let new = of(json!([{ "id": "1", "number": 1, "title": "a", "status": "done" }]));
        let found = differences(&old, &new);
        assert_eq!((&found[0]["status"], &found[1]), (&json!("done"), &json!({ "id": "A-2", "removed": true })));
        assert!(differences(&new, &new).is_empty());
        assert_eq!((hears("taskChanged"), hears("fileSaved"), hears("agentStopped")), (Some("tasks:read"), Some("files:read"), None));
    }
}
