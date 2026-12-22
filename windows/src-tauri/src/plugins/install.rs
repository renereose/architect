//! Getting plugins onto disk and off it, after the Mac app's PluginInstaller and PluginIndex. Git runs with hooks off,
//! over https only and without asking for passwords; nothing in a plugin's folder is ever run.

use super::{Plugin, is, plain, valid_name, valid_path};
use serde_json::{Map, Value, json};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};

/// Downloads wait here to be looked at: on the same disk as the plugins, so moving one in is a rename. Hidden folders
/// are not read as plugins.
pub const INCOMING: &str = ".incoming";
const MAX_BYTES: u64 = 200_000_000;
const MAX_TIME: Duration = Duration::from_secs(180);

/// Only https: no local paths, no ssh, none of git's ext:: transport, and nothing git could read as an option.
pub fn check(url: &str) -> Result<(), String> {
    if url.is_empty() {
        return Err("Enter the address of a Git repository.".into());
    }
    if url.chars().any(char::is_whitespace) || !plain(url) {
        return Err("An address cannot contain spaces.".into());
    }
    let host = url.strip_prefix("https://").ok_or("Use an https:// address.")?;
    let host = host.split('/').next().unwrap_or_default().rsplit('@').next().unwrap_or_default();
    if host.is_empty() || host.starts_with('-') { Err("That address has no usable host name.".into()) } else { Ok(()) }
}

fn size(folder: &Path) -> u64 {
    std::fs::read_dir(folder).into_iter().flatten().flatten().map(|e| match e.metadata() {
        Ok(m) if m.is_dir() => size(&e.path()),
        Ok(m) => m.len(),
        Err(_) => 0,
    }).sum()
}

/// Runs git in `folder`; `watch` is the folder a download fills, which must stay below the limit. `protocols` is
/// "https", but for the tests.
fn git(args: &[&str], folder: &Path, watch: Option<&Path>, protocols: &str) -> Result<String, String> {
    let name = if cfg!(windows) { "git.exe" } else { "git" };
    let program = crate::system::find_program(&[name]).ok_or("Git is not installed.")?;
    let mut c = crate::system::quiet(program);
    // A folder that is not there: no hooks. Links would need rights on Windows; they are refused below anyway.
    c.arg("-c").arg(format!("core.hooksPath={}", folder.join("no-hooks").display()));
    for option in ["core.fsmonitor=false", "core.symlinks=false", "core.autocrlf=false", "core.longpaths=true", "submodule.recurse=false", "protocol.allow=never"] {
        c.args(["-c", option]);
    }
    for p in protocols.split(':') {
        c.arg("-c").arg(format!("protocol.{p}.allow=always"));
    }
    for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_TEMPLATE_DIR"] {
        c.env_remove(key);
    }
    c.env("GIT_TERMINAL_PROMPT", "0").env("GCM_INTERACTIVE", "never").env("GIT_ALLOW_PROTOCOL", protocols).env("GIT_LFS_SKIP_SMUDGE", "1");
    let mut child = c.args(args).current_dir(folder).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e| format!("git: {e}"))?;
    let read = |mut from: Box<dyn std::io::Read + Send>| std::thread::spawn(move || {
        let mut all = vec![];
        let _ = from.read_to_end(&mut all);
        String::from_utf8_lossy(&all).trim().to_string()
    });
    let (out, err) = (read(Box::new(child.stdout.take().unwrap())), read(Box::new(child.stderr.take().unwrap())));
    let start = Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
            break status;
        }
        let wrong = if start.elapsed() > MAX_TIME { "It took longer than 3 minutes." } else if watch.is_some_and(|w| size(w) > MAX_BYTES) { "It is larger than 200 MB." } else { "" };
        if !wrong.is_empty() {
            let _ = child.kill();
            let _ = child.wait();
            return Err(wrong.into());
        }
        std::thread::sleep(Duration::from_millis(100));
    };
    let (out, err) = (out.join().unwrap_or_default(), err.join().unwrap_or_default());
    if status.success() { Ok(out) } else if err.is_empty() { Err("git failed.".into()) } else { Err(err) }
}

/// Clones the newest commit of `url` and reads the plugin in it, or in its folder `path`. Gives the download and the
/// plugin, which is in it.
pub fn download(url: &str, path: Option<&str>, root: &Path, protocols: &str) -> Result<(PathBuf, Plugin), String> {
    if protocols == "https" { check(url)?; }
    if let Some(path) = path.filter(|p| !valid_path(p)) {
        return Err(format!("\"{path}\" is not a usable folder in a repository."));
    }
    let incoming = root.join(INCOMING);
    std::fs::create_dir_all(&incoming).map_err(|e| format!("{}: {e}", incoming.display()))?;
    let to = incoming.join(crate::board::new_id());
    let read = || {
        let args = ["clone", "--depth", "1", "--quiet", "--no-recurse-submodules", "--template=", "--", url, &to.to_string_lossy()];
        git(&args, &incoming, Some(&to), protocols).map_err(|e| format!("Could not download it: {e}"))?;
        if size(&to) > MAX_BYTES {
            return Err("It is larger than 200 MB.".into());
        }
        // By git's own list, as a link is written as a plain file here.
        let tree = git(&["ls-tree", "-r", "-z", "HEAD", "--", path.unwrap_or(".")], &to, None, protocols)?;
        if tree.split('\0').any(|line| line.starts_with("120000") || line.starts_with("160000")) {
            return Err("It holds links or other repositories, which a plugin for Windows cannot.".into());
        }
        let folder = match path {
            Some(path) => subfolder(&to, path).ok_or(format!("The repository has no folder {path}, or it leads out of the repository."))?,
            None => to.clone(),
        };
        let plugin = Plugin::load(&folder, None, false);
        if plugin.manifest.is_none() { Err(plugin.problems.concat()) } else { Ok(plugin) }
    };
    match read() {
        Ok(plugin) => Ok((to, plugin)),
        Err(e) => {
            let _ = std::fs::remove_dir_all(&to);
            Err(e)
        }
    }
}

/// The newest version from where the plugin came from; none when that is the installed one.
pub fn newer(folder: &Path, root: &Path, protocols: &str) -> Result<Option<(PathBuf, Plugin)>, String> {
    let url = git(&["config", "--local", "--get", "remote.origin.url"], folder, None, protocols).map_err(|_| "It does not say where it came from.")?;
    let (to, plugin) = download(&url, None, root, protocols)?;
    let head = |f: &Path| git(&["rev-parse", "HEAD"], f, None, protocols);
    if head(folder)? == head(&to)? {
        let _ = std::fs::remove_dir_all(to);
        return Ok(None);
    }
    Ok(Some((to, plugin)))
}

/// `path` in a download, when it is a folder there and not a link, nor below one.
pub fn subfolder(download: &Path, path: &str) -> Option<PathBuf> {
    let (dir, base) = (download.join(path), download.canonicalize().ok()?);
    let real = dir.canonicalize().ok()?;
    (real.is_dir() && real != base && real.starts_with(&base) && !dir.symlink_metadata().ok()?.is_symlink()).then_some(dir)
}

/// Moves a reviewed download into place as `<root>/<name>`.
pub fn place(from: &Path, name: &str, root: &Path) -> Result<PathBuf, String> {
    if !valid_name(name) {
        return Err(format!("\"{name}\" is not a usable plugin name."));
    }
    let to = root.join(name);
    if to.symlink_metadata().is_ok() {
        return Err(format!("A plugin named {name} is already installed."));
    }
    std::fs::rename(from, &to).map_err(|e| format!("{}: {e}", to.display()))?;
    Ok(to)
}

/// The folder that may be removed for `path`: one level inside `root` once links are followed, and nothing else.
pub fn removable(path: &Path, root: &Path) -> Result<PathBuf, String> {
    let refused = || "That is not in the plugins folder, so it was not removed.".to_string();
    let (real, base) = (path.canonicalize().map_err(|_| refused())?, root.canonicalize().map_err(|_| refused())?);
    // `path` itself, not what it resolves to: the Recycle Bin does not take \\?\ paths.
    if real.parent() == Some(&base) && path.parent() == Some(root) && !path.symlink_metadata().is_ok_and(|m| m.is_symlink()) { Ok(path.into()) } else { Err(refused()) }
}

// MARK: the public list

const MAX_INDEX: usize = 512_000;

fn entry(v: &Value) -> Option<Value> {
    let get = |key: &str| v[key].as_str();
    let (name, repository, description, tag) = (get("name")?, get("repository")?, get("description")?.trim(), get("tag")?);
    let path = v.get("path");
    let good = valid_name(name) && repository.len() <= 300 && check(repository).is_ok() && (1..=300).contains(&description.chars().count()) && plain(description)
        && is("^[a-z0-9][a-z0-9-]{0,23}$", tag) && path.is_none_or(|p| p.as_str().is_some_and(valid_path));
    good.then(|| json!({ "name": name, "repository": repository, "path": path, "description": description, "tag": tag }))
}

/// The usable entries, and how many were left out. The list is untrusted: every field is checked.
pub fn index(text: &str) -> Result<Value, String> {
    if text.len() > MAX_INDEX {
        return Err("The list is larger than 512 KB.".into());
    }
    let root: Value = serde_json::from_str(text).unwrap_or_default();
    let list = root["plugins"].as_array().ok_or("The list is not in the expected form: an object with \"plugins\".")?;
    if list.len() > 500 {
        return Err("The list has more than 500 entries.".into());
    }
    let mut entries: Vec<Value> = vec![];
    for e in list.iter().filter_map(entry) {
        if !entries.iter().any(|o| o["name"] == e["name"]) { entries.push(e) }
    }
    Ok(json!({ "skipped": list.len() - entries.len(), "entries": entries }))
}

// MARK: export

pub fn export(to: &Path, settings: &Map<String, Value>, known: &[String]) -> Result<(), String> {
    let name = to.file_name().unwrap_or_default().to_string_lossy().into_owned();
    if !valid_name(&name) {
        return Err("Name the folder with lowercase letters, digits and dashes, like my-setup.".into());
    }
    if to.symlink_metadata().is_ok() {
        return Err(format!("{} already exists.", to.display()));
    }
    let write = |rel: &str, value: Value| {
        let file = to.join(rel);
        std::fs::create_dir_all(file.parent().unwrap()).and_then(|_| std::fs::write(&file, format!("{value:#}\n"))).map_err(|e| format!("{}: {e}", file.display()))
    };
    write("plugin.json", json!({ "name": name, "title": "My Setup", "version": "1.0.0", "description": "Themes, shortcuts and settings exported from Architect." }))?;
    for (i, theme) in settings.get("customThemes").and_then(Value::as_array).into_iter().flatten().enumerate() {
        write(&format!("themes/theme-{}.json", i + 1), theme.clone())?;
    }
    if let Some(keys) = settings.get("keys") {
        write("keys.json", keys.clone())?;
    }
    let refused = |k: &String| k == "keys" || super::REFUSED_DEFAULTS.contains(&k.as_str());
    let defaults: Map<String, Value> = settings.iter().filter(|(k, _)| known.contains(k) && !refused(k)).map(|(k, v)| (k.clone(), v.clone())).collect();
    if defaults.is_empty() { Ok(()) } else { write("settings.json", json!({ "defaults": defaults })) }
}
