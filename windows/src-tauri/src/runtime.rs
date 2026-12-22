//! The Runtime tab: the project's containers and local servers, after the Mac's RuntimeScan. And the little the
//! Overview asks git.

use crate::store::Store;
use crate::system::output;
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::io::Read;
use std::path::{Path, PathBuf};
use tauri::webview::NewWindowResponse;
use tauri::{AppHandle, Manager, State, Url, WebviewUrl, WebviewWindowBuilder, Window, WindowEvent};

/// The folders whose processes and containers are the project's: its own and its worktree.
fn roots(store: &crate::Shared, id: &str) -> Result<Vec<String>, String> {
    crate::with(store, |s: &mut Store| {
        let p = s.project(id)?;
        Ok([p["path"].as_str(), p["worktree"].as_str()].into_iter().flatten().map(str::to_string).collect())
    })
}

/// One spelling of a path, so that Docker's label and ours compare. Windows paths ignore case.
fn plain(path: &str) -> String {
    let p = path.replace('\\', "/").trim_end_matches('/').to_string();
    if cfg!(windows) { p.to_lowercase() } else { p }
}

fn within(path: &str, roots: &[String]) -> bool {
    let path = plain(path);
    roots.iter().map(|r| plain(r)).any(|r| path == r || path.strip_prefix(&r).is_some_and(|rest| rest.starts_with('/')))
}

// MARK: containers

/// Published host ports of "127.0.0.1:1025->1025/tcp, 6379/tcp".
fn host_ports(s: &str) -> BTreeSet<u16> {
    s.split(", ").filter_map(|part| part.split_once("->")?.0.rsplit(':').next()?.parse().ok()).collect()
}

/// The compose containers started from the project's folders, out of `docker ps -a --format {{json .}}`.
fn containers(ps: &str, roots: &[String]) -> Vec<Value> {
    let mut found: Vec<Value> = ps
        .lines()
        .filter_map(|line| {
            let o: Value = serde_json::from_str(line).ok()?;
            let labels: BTreeMap<&str, &str> = o["Labels"].as_str()?.split(',').filter_map(|p| p.split_once('=')).collect();
            if !within(labels.get("com.docker.compose.project.working_dir")?, roots) {
                return None;
            }
            let names = o["Names"].as_str().unwrap_or_default();
            Some(json!({
                "id": o["ID"], "name": labels.get("com.docker.compose.service").copied().unwrap_or(names), "command": names,
                "status": o["Status"], "running": o["State"] == "running", "ports": host_ports(o["Ports"].as_str().unwrap_or_default()),
            }))
        })
        .collect();
    found.sort_by(|a, b| a["name"].as_str().cmp(&b["name"].as_str()));
    found
}

fn docker_containers(folder: &Path, roots: &[String]) -> Result<Vec<Value>, String> {
    output("docker", &["ps", "-a", "--no-trunc", "--format", "{{json .}}"], folder)
        .map(|ps| containers(&ps, roots))
        .map_err(|e| if e == "docker is not installed." { "Docker is not installed.".into() } else { format!("Docker is not running. {e}") })
}

/// Only a container that is listed for this project is acted on.
fn own_container(store: &crate::Shared, id: &str, container: &str) -> Result<PathBuf, String> {
    let folder = crate::folder_of(store, id)?;
    let listed = docker_containers(&folder, &roots(store, id)?)?;
    if listed.iter().any(|c| c["id"] == container) { Ok(folder) } else { Err("That container is gone.".into()) }
}

#[tauri::command(async)]
pub fn runtime_container(store: State<crate::Shared>, id: String, container: String, verb: String) -> Result<(), String> {
    if !["start", "stop", "restart"].contains(&verb.as_str()) {
        return Err(format!("{verb} is not something to do with a container."));
    }
    let folder = own_container(&store, &id, &container)?;
    output("docker", &[&verb, "--", &container], &folder).map(drop)
}

/// The last 200 lines of a container's output. One pipe keeps stdout and stderr in order.
#[tauri::command(async)]
pub fn runtime_logs(store: State<crate::Shared>, id: String, container: String) -> Result<String, String> {
    let folder = own_container(&store, &id, &container)?;
    let name = if cfg!(windows) { "docker.exe" } else { "docker" };
    let docker = crate::system::find_program(&[name]).ok_or("Docker is not installed.")?;
    let (mut read, write) = std::io::pipe().map_err(|e| e.to_string())?;
    let mut command = crate::system::quiet(docker);
    command.args(["logs", "--tail", "200", "--", &container]).current_dir(folder);
    command.stdout(write.try_clone().map_err(|e| e.to_string())?).stderr(write);
    let mut child = command.spawn().map_err(|e| format!("Could not start docker: {e}"))?;
    drop(command); // it holds the writing end, which would keep the read from ending
    let mut said = Vec::new();
    read.read_to_end(&mut said).map_err(|e| e.to_string())?;
    let _ = child.wait();
    Ok(if said.is_empty() { "(no output)".into() } else { String::from_utf8_lossy(&said).into_owned() })
}

// MARK: local servers

type Listening = BTreeMap<u32, BTreeSet<u16>>;

/// pid to ports from `netstat -ano`. Its words are translated, so a listener is told by its foreign address, and the
/// pid is the last column: the state before it may be more than one word.
fn netstat(out: &str) -> Listening {
    let mut found = Listening::new();
    for line in out.lines() {
        let f: Vec<&str> = line.split_whitespace().collect();
        if f.len() < 4 || f[0] != "TCP" || !(f[2] == "0.0.0.0:0" || f[2] == "[::]:0") {
            continue;
        }
        let (Some(Ok(port)), Ok(pid)) = (f[1].rsplit(':').next().map(str::parse), f[f.len() - 1].parse()) else { continue };
        found.entry(pid).or_default().insert(port);
    }
    found
}

/// pid to (program, session number) from `tasklist /FO CSV /NH`.
fn tasklist(out: &str) -> BTreeMap<u32, (String, String)> {
    out.lines()
        .filter_map(|line| {
            let f: Vec<&str> = line.trim().trim_matches('"').split("\",\"").collect();
            Some((f.get(1)?.parse().ok()?, (f[0].to_string(), f.get(3)?.to_string())))
        })
        .collect()
}

/// The owner's own servers. Windows does not say in which folder a process works, so these are all of the computer's,
/// without services (session 0), the system, and what carries Docker's ports.
fn windows_servers(listening: Listening, programs: BTreeMap<u32, (String, String)>) -> Vec<Value> {
    let carriers = ["com.docker.backend.exe", "wslrelay.exe", "vpnkit.exe"];
    listening
        .into_iter()
        .filter_map(|(pid, ports)| {
            let (name, session) = programs.get(&pid)?;
            let hidden = pid <= 4 || session == "0" || carriers.iter().any(|c| name.eq_ignore_ascii_case(c));
            (!hidden).then(|| json!({ "pid": pid, "name": name, "command": name, "meta": format!("pid {pid}"), "ports": ports }))
        })
        .collect()
}

/// pid and value pairs of `lsof -Fpn`.
fn lsof(out: &str) -> Vec<(u32, &str)> {
    let mut pid = None;
    out.lines()
        .filter_map(|l| {
            if let Some(p) = l.strip_prefix('p') {
                pid = p.parse().ok();
            }
            Some((pid?, l.strip_prefix('n')?))
        })
        .collect()
}

/// The servers whose working folder is in the project, as on the Mac app. Only used where this app is developed.
fn unix_servers(folder: &Path, roots: &[String]) -> Result<Vec<Value>, String> {
    // lsof ends with 1 when there is nothing to list.
    let listen = output("lsof", &["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"], folder).unwrap_or_default();
    let mut ports = Listening::new();
    for (pid, address) in lsof(&listen) {
        if let Some(Ok(port)) = address.rsplit(':').next().map(str::parse) {
            ports.entry(pid).or_default().insert(port);
        }
    }
    if ports.is_empty() {
        return Ok(Vec::new());
    }
    let pids = ports.keys().map(u32::to_string).collect::<Vec<_>>().join(",");
    let cwds = output("lsof", &["-a", "-d", "cwd", "-p", &pids, "-Fpn"], folder).unwrap_or_default();
    let table = output("ps", &["-o", "pid=,args=", "-p", &pids], folder)?;
    let args: BTreeMap<u32, &str> = table.lines().filter_map(|l| l.trim().split_once(' ').and_then(|(p, a)| Some((p.parse().ok()?, a.trim())))).collect();
    Ok(lsof(&cwds)
        .into_iter()
        .filter(|(_, cwd)| within(cwd, roots))
        .filter_map(|(pid, cwd)| {
            let line = *args.get(&pid)?;
            let program = line.split(' ').next()?;
            // Claude Code's binary is named after its version.
            let name = if program.contains("/claude/versions/") { "claude" } else { program.rsplit('/').next()? };
            let command: String = format!("{name}{}", &line[program.len()..]).chars().take(120).collect();
            Some(json!({ "pid": pid, "name": name, "command": command, "meta": cwd, "ports": ports.get(&pid)? }))
        })
        .collect())
}

fn servers(folder: &Path, roots: &[String]) -> Result<Vec<Value>, String> {
    let mut found = if cfg!(windows) {
        windows_servers(netstat(&output("netstat", &["-ano"], folder)?), tasklist(&output("tasklist", &["/FO", "CSV", "/NH"], folder)?))
    } else {
        unix_servers(folder, roots)?
    };
    found.sort_by_key(|s| s["name"].as_str().unwrap_or_default().to_lowercase());
    Ok(found)
}

/// What runs: `docker` and `local` hold the reason when a half could not be read.
#[tauri::command(async)]
pub fn runtime(store: State<crate::Shared>, id: String) -> Result<Value, String> {
    let (folder, roots) = (crate::folder_of(&store, &id)?, roots(&store, &id)?);
    let (containers, docker) = match docker_containers(&folder, &roots) {
        Ok(c) => (c, None),
        Err(e) => (Vec::new(), Some(e)),
    };
    let (servers, local) = match servers(&folder, &roots) {
        Ok(s) => (s, None),
        Err(e) => (Vec::new(), Some(e)),
    };
    Ok(json!({ "containers": containers, "docker": docker, "servers": servers, "local": local, "everywhere": cfg!(windows) }))
}

/// Ends a server's process. It is looked up again first, so that only one that still listens is ended.
#[tauri::command(async)]
pub fn runtime_stop(store: State<crate::Shared>, id: String, pid: u32, name: String) -> Result<(), String> {
    let folder = crate::folder_of(&store, &id)?;
    if !servers(&folder, &roots(&store, &id)?)?.iter().any(|s| s["pid"] == pid && s["name"] == name.as_str()) {
        return Err(format!("{name} (pid {pid}) is not listening any more."));
    }
    let pid = pid.to_string();
    if cfg!(windows) { output("taskkill", &["/PID", &pid, "/F"], &folder) } else { output("kill", &["-TERM", &pid], &folder) }.map(drop)
}

// MARK: the browser window

// Pages get a window of their own, never a frame: Tauri puts its invoke key into frames on Windows. This window's label
// is in no capability, so a page in it is refused every command, and channel data is queued by label.

/// What the window may show: web pages, but none of the app's own, which would run with the app's rights.
fn page(url: &Url) -> bool {
    let own = matches!(url.host_str(), Some("tauri.localhost" | "ipc.localhost" | "asset.localhost" | "architect-plugin.localhost"));
    let dev = tauri::is_dev() && url.port() == Some(1420);
    url.as_str() == "about:blank" || (matches!(url.scheme(), "http" | "https") && !own && !dev)
}

fn address(url: &str) -> Result<Url, String> {
    Url::parse(url)
        .ok()
        .filter(|u| (url.starts_with("http://") || url.starts_with("https://")) && !url.chars().any(|c| c.is_control() || c.is_whitespace()) && page(u))
        .ok_or_else(|| format!("{url} is not a web address."))
}

/// Shows a page in the browser window, opening it when it is not there.
#[tauri::command(async)]
pub fn browser_go(app: AppHandle, url: String) -> Result<(), String> {
    let url = address(&url)?;
    let title = url.host_str().unwrap_or("Browser").to_string();
    let show = || -> tauri::Result<()> {
        if let Some(window) = app.get_webview_window("browser") {
            window.navigate(url)?;
            window.unminimize()?;
            window.show()?;
            return window.set_focus();
        }
        let handle = app.clone();
        let builder = WebviewWindowBuilder::new(&app, "browser", WebviewUrl::External(url))
            .title(title)
            .inner_size(1100.0, 800.0)
            .data_directory(app.path().app_local_data_dir()?.join("browser")) // its cookies stay apart from the app's
            .on_navigation(page)
            // A link for a new window is followed in this one.
            .on_new_window(move |url, _| {
                if let Some(window) = handle.get_webview_window("browser").filter(|_| page(&url)) {
                    let _ = window.navigate(url);
                }
                NewWindowResponse::Deny
            })
            .on_page_load(|window, load| {
                let _ = window.set_title(load.url().host_str().unwrap_or("Browser"));
            });
        builder.build().map(drop)
    };
    show().map_err(|e| e.to_string())
}

#[tauri::command(async)]
pub fn browser_do(app: AppHandle, action: String) -> Result<(), String> {
    let Some(window) = app.get_webview_window("browser") else { return Ok(()) };
    match action.as_str() {
        "back" => window.eval("history.back()"),
        "forward" => window.eval("history.forward()"),
        "reload" => window.reload(),
        _ => return Err(format!("{action} is not something the browser does.")),
    }
    .map_err(|e| e.to_string())
}

/// Where the browser window is now.
#[tauri::command(async)]
pub fn browser_url(app: AppHandle) -> Option<String> {
    app.get_webview_window("browser")?.url().ok().map(String::from)
}

#[tauri::command(async)]
pub fn browser_close(app: AppHandle) -> Result<(), String> {
    app.get_webview_window("browser").map_or(Ok(()), |w| w.destroy().map_err(|e| e.to_string()))
}

/// The browser window goes with the main one, so it never keeps the app running.
pub fn on_window_event(window: &Window, event: &WindowEvent) {
    if window.label() == "main" && matches!(event, WindowEvent::Destroyed) {
        if let Some(browser) = window.app_handle().get_webview_window("browser") {
            let _ = browser.destroy();
        }
    }
}

// MARK: git, for the Overview

/// Branch, what waits to be pushed or pulled, and changed files of `git status --porcelain -b -z`.
fn status(out: &str) -> Value {
    let mut entries = out.split('\0').filter(|e| !e.is_empty());
    let head = entries.next().unwrap_or_default().trim_start_matches("## ");
    let head = head.strip_prefix("No commits yet on ").unwrap_or(head);
    let (names, sync) = head.split_once(" [").unwrap_or((head, ""));
    let count = |word: &str| sync.trim_end_matches(']').split(", ").find_map(|s| s.strip_prefix(word)?.trim().parse::<u32>().ok()).unwrap_or(0);
    let mut files = Vec::new();
    while let Some(entry) = entries.next() {
        let (Some(mark), Some(path)) = (entry.get(..2), entry.get(3..)) else { continue };
        files.push(json!({ "mark": mark.trim(), "path": path }));
        if mark.contains(['R', 'C']) {
            entries.next(); // where it came from
        }
    }
    json!({ "branch": names.split("...").next(), "ahead": count("ahead"), "behind": count("behind"), "files": files })
}

/// Null when the folder is not a git repository.
#[tauri::command(async)]
pub fn runtime_git(store: State<crate::Shared>, id: String) -> Result<Value, String> {
    let folder = crate::folder_of(&store, &id)?;
    // A repository's own settings must not start a program here.
    let git = |args: &[&str]| output("git", &[&["-c", "core.fsmonitor=false", "--no-optional-locks"], args].concat(), &folder);
    let mut found = match git(&["status", "--porcelain=v1", "-b", "-z"]) {
        Ok(out) => status(&out),
        Err(e) if e.contains("not a git repository") => return Ok(Value::Null),
        Err(e) => return Err(e),
    };
    let log = git(&["log", "-n", "5", "--format=%h%x09%an%x09%ar%x09%s"]).unwrap_or_default(); // fails before the first commit
    found["commits"] = log
        .lines()
        .filter_map(|l| {
            let mut f = l.splitn(4, '\t');
            Some(json!({ "hash": f.next()?, "author": f.next()?, "when": f.next()?, "subject": f.next()? }))
        })
        .collect();
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn netstat_in_any_language() {
        let german = "\r\nAktive Verbindungen\r\n\r\n  Proto  Lokale Adresse         Remoteadresse          Status           PID\r\n  TCP    0.0.0.0:135            0.0.0.0:0              ABHÖREN         1084\r\n  TCP    [::1]:5173             [::]:0                 ABHÖREN         4200\r\n  TCP    127.0.0.1:3000         0.0.0.0:0              ABHÖREN         4200\r\n  TCP    127.0.0.1:50000        127.0.0.1:3000         HERGESTELLT     900\r\n  UDP    0.0.0.0:5353           *:*                                    77\r\n";
        let estonian = "  Protokoll  Kohalik aadress  Võõraadress  Olek  PID\n  TCP    0.0.0.0:8080   0.0.0.0:0   KUULAB PORTI   12\n";
        let found = netstat(german);
        assert_eq!(found.keys().copied().collect::<Vec<_>>(), [1084, 4200]);
        assert_eq!(found[&4200], BTreeSet::from([3000, 5173]));
        assert_eq!(netstat(estonian), BTreeMap::from([(12, BTreeSet::from([8080]))]));
    }

    #[test]
    fn servers_are_named_and_services_left_out() {
        let list = "\"svchost.exe\",\"1084\",\"Services\",\"0\",\"12,345 K\"\r\n\"node.exe\",\"4200\",\"Console\",\"1\",\"80 120 K\"\r\n\"wslrelay.exe\",\"12\",\"Console\",\"1\",\"9 K\"\r\n";
        let ports = |p| BTreeSet::from([p]);
        let found = windows_servers(BTreeMap::from([(1084, ports(135)), (4200, ports(3000)), (12, ports(8080)), (99, ports(1))]), tasklist(list));
        assert_eq!(found.len(), 1);
        assert_eq!((found[0]["name"].as_str(), found[0]["ports"][0].as_u64()), (Some("node.exe"), Some(3000)));
        assert_eq!(lsof("p7\nn*:3000\np8\nfcwd\nn/a/b\n"), [(7, "*:3000"), (8, "/a/b")]);
    }

    #[test]
    fn only_the_projects_containers() {
        let ps = concat!(
            r#"{"ID":"a1","Names":"shop-db-1","State":"running","Status":"Up 2 hours","Ports":"127.0.0.1:1025->1025/tcp, [::]:1025->1025/tcp, 6379/tcp","Labels":"com.docker.compose.service=db,com.docker.compose.project.working_dir=/w/shop/infra"}"#,
            "\n",
            r#"{"ID":"b2","Names":"other","State":"exited","Status":"Exited","Ports":"","Labels":"com.docker.compose.project.working_dir=/w/shop-two"}"#,
            "\nnot json\n",
        );
        let found = containers(ps, &["/w/shop".to_string()]);
        assert_eq!(found, [json!({ "id": "a1", "name": "db", "command": "shop-db-1", "status": "Up 2 hours", "running": true, "ports": [1025] })]);
    }

    #[test]
    fn the_browser_shows_no_page_of_the_app() {
        for good in ["http://localhost:3000/a", "https://example.com"] { assert!(address(good).is_ok(), "{good}"); }
        for bad in ["http://tauri.localhost/", "http://IPC.localhost/x", "tauri://localhost", "file:///etc", "javascript:alert(1)", "http://a b"] {
            assert!(address(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn git_status() {
        let found = status("## main...origin/main [ahead 2, behind 1]\0 M a b.txt\0R  new\0old\0?? x\0");
        assert_eq!((found["branch"].as_str(), found["ahead"].as_u64(), found["behind"].as_u64()), (Some("main"), Some(2), Some(1)));
        assert_eq!(found["files"], json!([{ "mark": "M", "path": "a b.txt" }, { "mark": "R", "path": "new" }, { "mark": "??", "path": "x" }]));
        assert_eq!(status("## No commits yet on main\0")["branch"], "main");
    }
}
