//! Plugins (docs/PLUGINS.md), after the Mac app's Plugins folder: a folder with a plugin.json and plain files. Reading
//! one never runs anything. What the owner decided about each is kept in plugins.json in the app's own folder, never
//! in the plugin or the project, so that a cloned repository cannot say it is trusted.

pub mod install;
pub mod panels;

use crate::system;
use regex::Regex;
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tauri::ipc::Channel;
use tauri::{AppHandle, State};

pub const KNOWN: [&str; 5] = ["tasks:read", "tasks:write", "files:read", "terminal:run", "network"];
/// The version of the Mac app whose plugins this app reads: `minAppVersion` counts in its versions.
const FORMAT: &str = "0.6.0";
/// Settings that choose a program to run: a plugin's default for one would run in every new terminal.
const REFUSED_DEFAULTS: [&str; 3] = ["terminal.shell", "terminal.shellArgs", "terminal.env"];
/// No file of a plugin is read beyond this.
const MAX_FILE: u64 = 5_000_000;

fn is(pattern: &str, s: &str) -> bool {
    Regex::new(pattern).unwrap().is_match(s)
}

/// The plugin's id, its folder's name and its commands' prefix.
pub fn valid_name(s: &str) -> bool {
    is("^[a-z0-9][a-z0-9-]{0,63}$", s)
}

/// No control or format characters (line breaks, bidi overrides, zero-width marks), so a line reads as it is.
pub fn plain(s: &str) -> bool {
    !is(r"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]", s)
}

/// Whether the text of a shortcut is one, like "ctrl+alt+t". With it goes a modifier or a function key.
fn shortcut(text: &str) -> bool {
    let text = text.to_lowercase();
    let mut parts: Vec<&str> = text.split('+').collect();
    let key = parts.pop().unwrap_or_default();
    let named = ["return", "escape", "space", "tab", "delete", "up", "down", "left", "right", "pageup", "pagedown", "home", "end"];
    let function = is("^f([1-9]|1[0-2])$", key);
    let mods: Option<Vec<char>> = parts.iter().map(|m| match *m {
        "ctrl" | "control" => Some('c'),
        "cmd" | "command" => Some('m'),
        "alt" | "opt" | "option" => Some('a'),
        "shift" => Some('s'),
        _ => None,
    }).collect();
    let Some(mods) = mods else { return false };
    (function || named.contains(&key) || key.chars().count() == 1)
        && mods.iter().collect::<BTreeSet<_>>().len() == mods.len()
        && (function || mods.iter().any(|m| *m != 's'))
}

// MARK: plugin.json

#[derive(Clone, Default, Debug)]
pub struct Manifest {
    pub name: String,
    pub title: String,
    pub version: String,
    description: String,
    author: String,
    homepage: String,
    minimum: String,
    pub permissions: Vec<String>,
    panels: Option<Value>,
}

/// Keys the app does not know are ignored, so a plugin for a newer app still loads.
fn manifest(data: &[u8]) -> Result<Manifest, String> {
    let all: Map<String, Value> = serde_json::from_slice(data).map_err(|_| "plugin.json is not a JSON object.")?;
    let name = all.get("name").and_then(Value::as_str).ok_or("plugin.json has no \"name\".")?;
    if !valid_name(name) {
        return Err(format!("\"{name}\" is not a usable name: use lowercase letters, digits and dashes, starting with a letter or digit."));
    }
    let text = |key: &str| match all.get(key) {
        None => Ok(String::new()),
        Some(Value::String(s)) => Ok(s.clone()),
        Some(_) => Err(format!("\"{key}\" in plugin.json must be text.")),
    };
    let permissions = match all.get("permissions") {
        None => vec![],
        Some(p) => strings(p).ok_or("\"permissions\" in plugin.json must be a list of text.")?,
    };
    let title = text("title")?;
    Ok(Manifest {
        name: name.into(), title: if title.is_empty() { name.into() } else { title }, version: text("version")?, description: text("description")?,
        author: text("author")?, homepage: text("homepage")?, minimum: text("minAppVersion")?, permissions, panels: all.get("panels").cloned(),
    })
}

fn strings(v: &Value) -> Option<Vec<String>> {
    v.as_array()?.iter().map(|s| s.as_str().map(String::from)).collect()
}

/// Whether `version` is at least `minimum`. Missing parts count as 0; anything that is not a number, too.
fn at_least(version: &str, minimum: &str) -> bool {
    let numbers = |s: &str| {
        let mut n: Vec<u64> = s.split('.').map(|p| p.parse().unwrap_or(0)).collect();
        n.resize(n.len().max(8), 0);
        n
    };
    numbers(version) >= numbers(minimum)
}

// MARK: the files, one parser each. Each fails for the whole file, and the rest of the plugin still works.

fn commands(v: &Value) -> Result<Vec<Value>, String> {
    let list = v.as_array().filter(|l| l.iter().all(Value::is_object)).ok_or("must be a list of objects.")?;
    let mut out: Vec<Value> = vec![];
    for (i, c) in list.iter().enumerate() {
        let id = c["id"].as_str().unwrap_or_default();
        if !is("^[A-Za-z0-9_.-]+$", id) {
            return Err(format!("command {} needs an \"id\" of letters, digits, dots, dashes or underscores.", i + 1));
        }
        // Stricter than the Mac app: a hidden character would make the line read other than it runs.
        let run = c["run"].as_str().filter(|r| !r.trim().is_empty() && plain(r)).ok_or(format!("{id} needs \"run\": one line of shell, without control characters."))?;
        let place = if c["where"].is_null() { "terminal" } else { c["where"].as_str().unwrap_or_default() };
        if !["terminal", "split", "background"].contains(&place) {
            return Err(format!("{id}: \"where\" must be \"terminal\", \"split\" or \"background\"."));
        }
        if let Some(keys) = c["keys"].as_str().filter(|k| !shortcut(k)) {
            return Err(format!("{id}: \"{keys}\" is not a shortcut, like \"ctrl+alt+t\"."));
        }
        if out.iter().any(|o| o["id"] == id) {
            return Err(format!("two commands are called {id}."));
        }
        out.push(json!({ "id": id, "title": c["title"].as_str().unwrap_or(id), "run": run, "where": place, "keys": c["keys"].as_str() }));
    }
    Ok(out)
}

/// The symbols are the Mac's own, so here they are only counted.
fn icons(v: &Value) -> Result<usize, String> {
    let map = v.as_object().filter(|m| m.values().all(|l| l["symbol"].is_string())).ok_or("must map names to {\"symbol\", \"color\"}.")?;
    Ok(map.len())
}

fn theme(v: &Value, name: &str, title: &str) -> Option<Value> {
    let colors = v["colors"].as_object()?;
    let good = v["dark"].is_boolean() && colors.values().all(|c| c.as_str().is_some_and(|c| is("^#[0-9a-fA-F]{6}$", c)));
    good.then_some(json!({ "id": format!("{name}.{}", v["id"].as_str()?), "name": v["name"].as_str()?, "dark": v["dark"], "colors": colors, "source": title }))
}

fn language(v: &Value) -> Result<Value, String> {
    let id = v["id"].as_str().filter(|i| is("^[A-Za-z0-9_.+-]+$", i)).ok_or("needs an \"id\" of letters, digits and . + - _.")?;
    let mut out = json!({ "id": id });
    for key in ["extensions", "filenames", "aliases"] {
        if !v[key].is_null() {
            out[key] = strings(&v[key]).ok_or(format!("\"{key}\" must be a list of text."))?.into();
        }
    }
    if !v["configuration"].is_null() {
        out["configuration"] = Some(&v["configuration"]).filter(|c| c.is_object()).ok_or("\"configuration\" must be an object.")?.clone();
    }
    if !v["monarch"].is_null() {
        out["monarch"] = Some(&v["monarch"]).filter(|m| m["tokenizer"].is_object()).ok_or("\"monarch\" must be an object with a \"tokenizer\".")?.clone();
    }
    Ok(out)
}

/// The VS Code shape: name to {prefix, body, description}; prefix and body may be text or a list of it.
fn snippets(v: &Value) -> Result<Vec<Value>, String> {
    let map = v.as_object().filter(|m| m.values().all(Value::is_object)).ok_or("must map names to {\"prefix\", \"body\"}.")?;
    let lines = |v: &Value| v.as_str().map(|s| vec![s.to_string()]).or_else(|| strings(v));
    let mut out = vec![];
    for (name, s) in map {
        let (Some(prefixes), Some(body)) = (lines(&s["prefix"]), lines(&s["body"])) else { return Err(format!("{name} needs \"prefix\" and \"body\".")) };
        let body = body.join("\n");
        out.extend(prefixes.iter().map(|p| json!({ "name": name, "prefix": p, "body": body, "description": s["description"].as_str().unwrap_or_default() })));
    }
    Ok(out)
}

/// `defaults` for the app's own settings, and `declare`d ones in the shape of the window's settings-list.ts.
fn settings(v: &Value, plugin: &str) -> Result<(Map<String, Value>, Vec<Value>), String> {
    let v = v.as_object().ok_or("must be an object with \"defaults\" and/or \"declare\".")?;
    let defaults = v.get("defaults").map_or(Some(Map::new()), |d| d.as_object().cloned()).ok_or("\"defaults\" must be an object.")?;
    let declare = v.get("declare").map_or(Some(vec![]), |d| d.as_array().cloned()).filter(|l| l.iter().all(Value::is_object)).ok_or("\"declare\" must be a list of objects.")?;
    Ok((defaults, declare.iter().map(|d| setting(d, plugin)).collect::<Result<_, _>>()?))
}

fn setting(d: &Value, plugin: &str) -> Result<Value, String> {
    let key = d["key"].as_str().filter(|k| k.strip_prefix(plugin).and_then(|r| r.strip_prefix('.')).is_some_and(|r| !r.is_empty()));
    let key = key.ok_or(format!("a declared setting's \"key\" must start with \"{plugin}.\"."))?;
    let (kind, value) = (d["kind"].as_str().unwrap_or_default(), &d["default"]);
    if value.is_null() {
        return Err(format!("{key} needs a \"default\"."));
    }
    let range = if d["range"].is_null() { [-1e15, 1e15] } else {
        let r: Vec<f64> = d["range"].as_array().into_iter().flatten().filter_map(Value::as_f64).collect();
        <[f64; 2]>::try_from(r).ok().filter(|r| r[0] <= r[1]).ok_or(format!("{key}: \"range\" must be [lowest, highest]."))?
    };
    let options = strings(&d["options"]).unwrap_or_default();
    let whole = value.is_i64() || value.is_u64() || value.as_f64().is_some_and(|n| n.fract() == 0.0);
    let fits = match kind {
        "bool" => value.is_boolean(),
        "int" | "double" => value.as_f64().is_some_and(|n| (range[0]..=range[1]).contains(&n)) && (kind == "double" || whole),
        "string" => value.is_string(),
        "choice" if options.is_empty() => return Err(format!("{key}: a choice needs \"options\".")),
        "choice" => options.iter().any(|o| value == o),
        "list" => strings(value).is_some(),
        "map" => value.as_object().is_some_and(|m| m.values().all(Value::is_string)),
        _ => return Err(format!("{key}: \"kind\" must be bool, int, double, string, choice, list or map.")),
    };
    if !fits {
        return Err(format!("the default of {key} does not fit its kind, range or options."));
    }
    Ok(json!({
        "key": key, "kind": kind, "fallback": value, "title": d["title"].as_str().unwrap_or(key), "help": d["description"].as_str().unwrap_or_default(),
        "range": range, "options": options, "titles": options,
    }))
}

fn keys(v: &Value) -> Result<Map<String, Value>, String> {
    let map = v.as_object().filter(|m| m.values().all(Value::is_string)).ok_or("must map command ids to shortcuts.")?;
    match map.iter().find(|(_, k)| k.as_str().is_some_and(|k| !k.is_empty() && !shortcut(k))) {
        Some((id, k)) => Err(format!("{id}: {k} is not a shortcut, like \"ctrl+alt+t\".")),
        None => Ok(map.clone()),
    }
}

/// `panels` of plugin.json. One that cannot be used leaves the whole list out, as on the Mac. Whether an icon is an
/// SF Symbol cannot be told here.
fn parse_panels(v: &Value) -> Result<Vec<Value>, String> {
    let list = v.as_array().filter(|l| l.iter().all(Value::is_object)).ok_or("must be a list of objects.")?;
    let mut out: Vec<Value> = vec![];
    for (i, d) in list.iter().enumerate() {
        let get = |key: &str| d[key].as_str().unwrap_or_default();
        let (id, title, page) = (get("id"), get("title"), get("page"));
        if !valid_name(id) {
            return Err(format!("panel {} needs an \"id\" of lowercase letters, digits and dashes.", i + 1));
        }
        if !["tab", "overview", "terminal"].contains(&get("where")) {
            return Err(format!("{id}: \"where\" must be \"tab\", \"overview\" or \"terminal\"."));
        }
        if title.trim().is_empty() || title.chars().count() > 40 || !plain(title) {
            return Err(format!("{id} needs a \"title\" of 1 to 40 characters."));
        }
        if !is("^[A-Za-z0-9.]{1,100}$", get("icon")) {
            return Err(format!("{id}: \"icon\" must be an SF Symbol."));
        }
        if !valid_page(page) {
            return Err(format!("{id}: \"page\" must be an .html file inside the plugin, like \"panels/list.html\"."));
        }
        let height = if d["height"].is_null() { Some(180.0) } else { d["height"].as_f64().filter(|h| (60.0..=800.0).contains(h)) };
        let height = height.ok_or(format!("{id}: \"height\" must be a number from 60 to 800."))?;
        if out.iter().any(|p| p["id"] == id) {
            return Err(format!("two panels are called {id}."));
        }
        out.push(json!({ "id": id, "where": get("where"), "title": title, "page": page, "height": height }));
    }
    Ok(out)
}

/// Segments of letters, digits, dot, dash and underscore, none starting with a dot.
pub fn valid_path(s: &str) -> bool {
    s.len() <= 200 && s.split('/').all(|p| is("^[A-Za-z0-9_-][A-Za-z0-9._-]{0,99}$", p))
}

fn valid_page(s: &str) -> bool {
    s.ends_with(".html") && s.split('/').count() <= 8 && s.split('/').all(valid_path)
}

// MARK: a plugin's folder

#[derive(Clone, Default)]
pub struct Plugin {
    /// Its folder's path: what the owner's decisions are kept by.
    pub id: String,
    pub folder: PathBuf,
    /// The project it is in; none for the owner's own.
    pub project: Option<String>,
    /// A folder elsewhere, added with "Add local folder…".
    linked: bool,
    /// Installed from a Git address, so it can be updated.
    git: bool,
    pub manifest: Option<Manifest>,
    pub problems: Vec<String>,
    themes: Vec<Value>,
    commands: Vec<Value>,
    icons: usize,
    languages: Vec<Value>,
    snippets: Map<String, Value>,
    defaults: Map<String, Value>,
    declared: Vec<Value>,
    keys: Map<String, Value>,
    pub panels: Vec<Value>,
}

impl Plugin {
    pub fn name(&self) -> String {
        self.manifest.as_ref().map_or_else(|| self.folder.file_name().unwrap_or_default().to_string_lossy().into_owned(), |m| m.name.clone())
    }

    fn asks(&self) -> &[String] {
        self.manifest.as_ref().map_or(&[], |m| &m.permissions)
    }

    /// Reads everything in it. A file that cannot be used is left out with a line in `problems`; a broken plugin.json
    /// leaves the whole plugin out.
    pub fn load(folder: &Path, project: Option<&str>, linked: bool) -> Plugin {
        let mut p = Plugin { id: folder.to_string_lossy().into_owned(), folder: folder.into(), project: project.map(Into::into), linked, ..Default::default() };
        // A project's .git is the repository's own, and git reads its config.
        p.git = project.is_none() && !linked && folder.join(".git").is_dir();
        if let Err(why) = p.read() {
            p.manifest = None;
            p.problems = vec![why];
        }
        p
    }

    /// A file is read only if it is inside the plugin once links are followed: it cannot point at the owner's others.
    fn file(&mut self, rel: &str) -> Option<Vec<u8>> {
        self.folder.join(rel).symlink_metadata().ok()?;
        let inside = system::inside(&self.folder, rel).ok().and_then(|f| Some((f.metadata().ok()?, f)));
        match inside {
            None => self.problems.push(format!("{rel} points outside the plugin, so it is left out.")),
            Some((m, _)) if m.len() > MAX_FILE => self.problems.push(format!("{rel} is larger than 5 MB, so it is left out.")),
            Some((_, f)) => return std::fs::read(f).ok(),
        }
        None
    }

    /// Parses a JSON file; what is wrong with it is noted.
    fn json<T>(&mut self, rel: &str, parse: impl FnOnce(&Value) -> Result<T, String>) -> Option<T> {
        let data = self.file(rel)?;
        let found = serde_json::from_slice(&data).map_err(|_| "is not valid JSON.".to_string()).and_then(|v| parse(&v));
        found.map_err(|e| self.problems.push(format!("{rel}: {e}"))).ok()
    }

    fn files(&self, dir: &str) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(self.folder.join(dir)).into_iter().flatten().flatten().filter_map(|e| e.file_name().into_string().ok()).collect();
        names.retain(|n| n.ends_with(".json") && !n.starts_with('.'));
        names.sort();
        names.iter().map(|n| format!("{dir}/{n}")).collect()
    }

    fn read(&mut self) -> Result<(), String> {
        if self.project.is_some() && self.folder.symlink_metadata().is_ok_and(|m| m.is_symlink()) {
            return Err("It is a link, which a project's plugin cannot be.".into());
        }
        let data = self.file("plugin.json").ok_or("There is no plugin.json in this folder.")?;
        let m = manifest(&data)?;
        if !at_least(FORMAT, &m.minimum) {
            return Err(format!("It needs Architect {} or later; this one reads plugins for {FORMAT}.", m.minimum));
        }
        for unknown in m.permissions.iter().filter(|p| !KNOWN.contains(&p.as_str())) {
            self.problems.push(format!("It asks for \"{unknown}\", which this version of Architect does not know; that is never granted."));
        }
        for f in self.files("themes") {
            let found = self.json(&f, |v| theme(v, &m.name, &m.title).ok_or("is not a theme: it needs \"id\", \"name\", \"dark\" and \"colors\".".into()));
            self.themes.extend(found);
        }
        self.commands = self.json("commands.json", commands).unwrap_or_default();
        self.icons = self.json("icons.json", icons).unwrap_or_default();
        for f in self.files("languages") {
            let found = self.json(&f, language);
            self.languages.extend(found);
        }
        for f in self.files("snippets") {
            if let Some(s) = self.json(&f, snippets) {
                self.snippets.insert(f["snippets/".len()..f.len() - ".json".len()].into(), s.into());
            }
        }
        (self.defaults, self.declared) = self.json("settings.json", |v| settings(v, &m.name)).unwrap_or_default();
        for key in REFUSED_DEFAULTS {
            if self.defaults.remove(key).is_some() {
                self.problems.push(format!("settings.json: {key} chooses a program to run, so a plugin cannot set it."));
            }
        }
        self.keys = self.json("keys.json", keys).unwrap_or_default();
        match m.panels.as_ref().map(parse_panels) {
            Some(Err(e)) => self.problems.push(format!("panels in plugin.json: {e}")),
            Some(Ok(panels)) => for panel in panels {
                if self.file(panel["page"].as_str().unwrap_or_default()).is_some() {
                    self.panels.push(panel);
                } else {
                    self.problems.push(format!("panels: {} is missing, so {} is left out.", panel["page"], panel["id"]));
                }
            },
            None => {}
        }
        self.manifest = Some(m);
        Ok(())
    }

    /// What it adds, for the list: "1 theme · 2 commands".
    fn counts(&self) -> String {
        let snippets = self.snippets.values().filter_map(Value::as_array).map(Vec::len).sum();
        let all = [(self.themes.len(), "theme"), (self.commands.len(), "command"), (self.icons, "icon"), (self.languages.len(), "language"), (snippets, "snippet"),
            (self.declared.len() + self.defaults.len(), "setting"), (self.keys.len(), "shortcut"), (self.panels.len(), "panel")];
        let text: Vec<_> = all.iter().filter(|(n, _)| *n > 0).map(|(n, word)| format!("{n} {word}{}", if *n == 1 { "" } else { "s" })).collect();
        if text.is_empty() { "Adds nothing".into() } else { text.join(" · ") }
    }

    fn json_text(&self) -> Value {
        let m = self.manifest.clone().unwrap_or_default();
        json!({
            "id": self.id, "name": self.name(), "title": if m.title.is_empty() { self.name() } else { m.title }, "version": m.version, "description": m.description,
            "author": m.author, "homepage": m.homepage, "permissions": m.permissions, "project": self.project, "linked": self.linked, "git": self.git,
            "ok": self.manifest.is_some(), "counts": self.counts(), "problems": self.problems, "themes": self.themes, "commands": self.commands,
            "languages": self.languages, "snippets": self.snippets, "defaults": self.defaults, "declared": self.declared, "keys": self.keys, "panels": self.panels,
        })
    }
}

// MARK: what the owner decided

/// What is to be agreed to. It holds the plugin as it was shown: only the lines the owner saw are allowed, whatever is
/// on disk by then.
struct Review {
    kind: &'static str,
    plugin: Plugin,
    /// The download it was read from, to be moved in or thrown away.
    download: Option<PathBuf>,
    /// An installed plugin of the same name, or the one that is updated.
    existing: Option<Plugin>,
}

pub struct Plugins {
    /// The owner's plugins: `<home>/plugins`.
    root: PathBuf,
    file: PathBuf,
    all: Vec<Plugin>,
    /// By the plugin's id: off, trusted, granted, approved, lines (as the Mac app has them) and linked.
    state: Map<String, Value>,
    reviews: HashMap<String, Review>,
}
pub type Shared = Mutex<Plugins>;

impl Plugins {
    pub fn open(home: &Path) -> Plugins {
        let file = home.join("plugins.json");
        let state = std::fs::read(&file).ok().map(|data| {
            serde_json::from_slice::<Map<String, Value>>(&data).ok().filter(|s| s.values().all(Value::is_object)).unwrap_or_else(|| {
                // Kept aside; every plugin then starts untrusted and without grants, which is the safe side.
                let _ = std::fs::rename(&file, home.join(format!("plugins.json.broken-{}", &crate::board::new_id()[..8])));
                Map::new()
            })
        });
        let root = home.join("plugins");
        let _ = std::fs::remove_dir_all(root.join(install::INCOMING)); // downloads never reviewed
        Plugins { root, file, all: vec![], state: state.unwrap_or_default(), reviews: HashMap::new() }
    }

    /// Reads every plugin again: the owner's, then each project's (id and folder).
    pub fn reload(&mut self, projects: &[(String, PathBuf)]) {
        let scan = |dir: &Path, project: Option<&str>| -> Vec<Plugin> {
            let mut found: Vec<PathBuf> = std::fs::read_dir(dir).into_iter().flatten().flatten().map(|e| e.path()).collect();
            found.retain(|p| p.is_dir() && !p.file_name().unwrap_or_default().to_string_lossy().starts_with('.'));
            found.sort();
            found.iter().map(|p| Plugin::load(p, project, false)).collect()
        };
        self.all = scan(&self.root, None);
        self.all.extend(self.state.iter().filter(|(_, s)| s["linked"] == true).map(|(id, _)| Plugin::load(Path::new(id), None, true)));
        for (id, folder) in projects {
            if let Ok(dir) = system::inside(folder, ".architect/plugins") {
                self.all.extend(scan(&dir, Some(id)));
            }
        }
    }

    pub fn get(&self, id: &str) -> Result<&Plugin, String> {
        self.all.iter().find(|p| p.id == id).ok_or("That plugin is gone.".into())
    }

    fn list(&self, id: &str, key: &str) -> Vec<String> {
        self.state.get(id).and_then(|s| strings(&s[key])).unwrap_or_default()
    }

    fn flag(&self, id: &str, key: &str) -> bool {
        self.state.get(id).is_some_and(|s| s[key] == true)
    }

    /// Loaded, and on: the owner's unless turned off, a project's once trusted and not turned off.
    fn is_on(&self, p: &Plugin) -> bool {
        p.manifest.is_some() && (p.project.is_none() || self.flag(&p.id, "trusted")) && !self.flag(&p.id, "off")
    }

    /// The ones that are on; the first of a name wins.
    pub fn active(&self) -> Vec<&Plugin> {
        let mut used = BTreeSet::new();
        self.all.iter().filter(|p| self.is_on(p) && used.insert(p.name())).collect()
    }

    /// What it may do now: what the owner granted, of what it still asks for and the app knows.
    pub fn granted(&self, id: &str) -> BTreeSet<String> {
        let Some(p) = self.active().into_iter().find(|p| p.id == id) else { return BTreeSet::new() };
        self.list(id, "granted").into_iter().filter(|g| KNOWN.contains(&g.as_str()) && p.asks().contains(g)).collect()
    }

    /// The commands that may run: it was granted terminal:run, and the owner allowed this exact line.
    fn allowed(&self, p: &Plugin) -> Vec<&Value> {
        let lines = self.list(&p.id, "approved");
        let all = self.get(&p.id).map(|p| p.commands.as_slice()).unwrap_or_default();
        if !self.granted(&p.id).contains("terminal:run") { return vec![] }
        all.iter().filter(|c| lines.iter().any(|l| c["run"] == l.as_str())).collect()
    }

    /// Whether a panel may run a line without asking.
    pub fn line_allowed(&self, id: &str, line: &str) -> bool {
        self.granted(id).contains("terminal:run") && ["approved", "lines"].iter().any(|k| self.list(id, k).iter().any(|l| l == line))
    }

    pub fn allow_line(&mut self, id: &str, line: &str) -> Result<(), String> {
        let mut lines = self.list(id, "lines");
        lines.push(line.into());
        self.set(id, &[("lines", lines.into())])
    }

    /// Null takes a key out.
    fn set(&mut self, id: &str, changes: &[(&str, Value)]) -> Result<(), String> {
        let mut next = self.state.clone();
        let entry = next.entry(id).or_insert(json!({}));
        for (key, value) in changes {
            crate::board::set(entry, key, Some(value.clone()).filter(|v| !v.is_null() && *v != json!([])));
        }
        self.save(next)
    }

    fn save(&mut self, next: Map<String, Value>) -> Result<(), String> {
        crate::store::write(&self.file, &serde_json::to_vec_pretty(&next).unwrap_or_default()).map_err(|e| format!("plugins.json could not be saved: {e}"))?;
        self.state = next;
        Ok(())
    }

    pub fn json(&self) -> Vec<Value> {
        let active: Vec<&str> = self.active().iter().map(|p| p.id.as_str()).collect();
        self.all.iter().map(|p| {
            let mut v = p.json_text();
            v["on"] = self.is_on(p).into();
            v["active"] = active.contains(&p.id.as_str()).into();
            v["trusted"] = self.flag(&p.id, "trusted").into();
            v["granted"] = self.list(&p.id, "granted").into();
            v["allowed"] = self.allowed(p).iter().map(|c| c["id"].clone()).collect();
            v
        }).collect()
    }

    fn installed(&self, name: &str) -> Option<&Plugin> {
        self.all.iter().find(|p| p.project.is_none() && (p.name() == name || p.folder == self.root.join(name)))
    }

    /// Keeps a review, and gives what the window shows of it.
    fn review(&mut self, kind: &'static str, plugin: Plugin, download: Option<PathBuf>, existing: Option<Plugin>) -> Value {
        let key = crate::board::new_id();
        let mut shown = plugin.json_text();
        let had = existing.as_ref().map_or(plugin.id.as_str(), |e| &e.id);
        // What was granted before. A fresh install starts with nothing, also over an older one.
        shown["granted"] = if ["install", "link"].contains(&kind) { json!([]) } else { self.list(had, "granted").into() };
        let old = existing.as_ref().map(Plugin::json_text);
        self.reviews.insert(key.clone(), Review { kind, plugin, download, existing });
        json!({ "key": key, "kind": kind, "plugin": shown, "existing": old })
    }

    fn cancel(&mut self, key: &str) {
        if let Some(download) = self.reviews.remove(key).and_then(|r| r.download) {
            let _ = std::fs::remove_dir_all(download);
        }
    }

    /// Does what the review was for. `allow` grants terminal:run for exactly the command lines shown; off, it is taken
    /// back. `grant` is the other permissions ticked: one it did not have is never granted without that.
    fn confirm(&mut self, key: &str, allow: bool, replace: bool, grant: &[String], discard: &dyn Fn(&Path) -> Result<(), String>) -> Result<(), String> {
        let r = self.reviews.get(key).ok_or("That was already answered.")?;
        let (kind, p, existing) = (r.kind, r.plugin.clone(), r.existing.clone());
        let name = p.name();
        let (mut id, mut state) = (p.id.clone(), self.state.clone());
        if ["install", "link", "update"].contains(&kind) {
            if let Some(old) = &existing {
                if kind != "update" && !replace {
                    return Err(format!("A plugin named {name} is already installed."));
                }
                if kind == "update" && old.name() != name {
                    return Err(format!("The new version is called {name}, so it is another plugin. Install it from its address."));
                }
                if !(kind == "link" && old.id == p.id) {
                    self.discard(old, discard)?;
                }
                if kind != "update" { state.remove(&old.id); }
            }
            if kind != "link" {
                let to = install::place(&p.folder, &name, &self.root)?;
                id = to.to_string_lossy().into_owned();
            }
            if kind != "update" { state.insert(id.clone(), if kind == "link" { json!({ "linked": true }) } else { json!({}) }); }
        }
        let s = state.entry(&id).or_insert(json!({}));
        if kind == "trust" {
            s["trusted"] = true.into();
            crate::board::set(s, "off", None);
        }
        let mut granted: BTreeSet<&str> = grant.iter().map(String::as_str).filter(|g| *g != "terminal:run" && KNOWN.contains(g) && p.asks().iter().any(|a| a == g)).collect();
        let run = allow && p.asks().iter().any(|a| a == "terminal:run");
        if run { granted.insert("terminal:run"); }
        let some = |list: Vec<Value>| Some(Value::from(list)).filter(|l| *l != json!([]));
        crate::board::set(s, "granted", some(granted.into_iter().map(Into::into).collect()));
        crate::board::set(s, "approved", some(if run { p.commands.iter().map(|c| c["run"].clone()).collect() } else { vec![] }));
        if !run || kind == "update" { crate::board::set(s, "lines", None); }
        self.save(state)?;
        self.cancel(key); // what is left of a download that held the plugin in one of its folders
        Ok(())
    }

    /// Takes a plugin's folder away; for a linked one there is nothing to take.
    fn discard(&self, p: &Plugin, discard: &dyn Fn(&Path) -> Result<(), String>) -> Result<(), String> {
        if p.linked { Ok(()) } else { discard(&install::removable(&p.folder, &self.root)?) }
    }

    fn remove(&mut self, id: &str, discard: &dyn Fn(&Path) -> Result<(), String>) -> Result<(), String> {
        let p = self.get(id)?;
        if p.project.is_some() {
            return Err("A project's plugins are part of the project. Turn it off instead.".into());
        }
        self.discard(p, discard)?;
        let mut next = self.state.clone();
        next.remove(id);
        self.save(next)
    }
}

// MARK: commands

fn projects(store: &crate::Shared) -> Result<Vec<(String, PathBuf)>, String> {
    crate::with(store, |s| Ok(s.projects().iter().map(|p| (crate::board::text(p, "id").into(), crate::board::text(p, "path").into())).collect()))
}

/// Reads all plugins again, and closes the panels of the ones that are off by now.
fn again(app: &AppHandle, store: &crate::Shared, plugins: &Shared) -> Result<Vec<Value>, String> {
    let projects = projects(store)?;
    let list = {
        let mut p = plugins.lock().unwrap();
        p.reload(&projects);
        p.json()
    };
    panels::settle(app);
    Ok(list)
}

#[tauri::command(async)]
pub fn plugins(app: AppHandle, store: State<crate::Shared>, plugins: State<Shared>) -> Result<Vec<Value>, String> {
    again(&app, &store, &plugins)
}

/// Where the owner's plugins are.
#[tauri::command(async)]
pub fn plugins_folder(plugins: State<Shared>) -> Result<PathBuf, String> {
    let root = plugins.lock().unwrap().root.clone();
    std::fs::create_dir_all(&root).map_err(|e| e.to_string())?;
    Ok(root)
}

#[tauri::command(async)]
pub fn plugin_set_on(plugins: State<Shared>, id: String, on: bool) -> Result<(), String> {
    plugins.lock().unwrap().set(&id, &[("off", if on { Value::Null } else { true.into() })])
}

/// Takes back terminal:run: its commands go at once, and its panels ask again for every line.
#[tauri::command(async)]
pub fn plugin_disallow(plugins: State<Shared>, id: String) -> Result<(), String> {
    let mut p = plugins.lock().unwrap();
    let granted: Vec<String> = p.list(&id, "granted").into_iter().filter(|g| g != "terminal:run").collect();
    p.set(&id, &[("granted", granted.into()), ("approved", Value::Null), ("lines", Value::Null)])
}

/// The window has asked the owner before.
#[tauri::command(async)]
pub fn plugin_remove(app: AppHandle, plugins: State<Shared>, id: String) -> Result<(), String> {
    panels::close(&app, |o| o.plugin == id);
    plugins.lock().unwrap().remove(&id, &system::trash)
}

/// Downloads a plugin for the owner to look at. With `path` it is that folder of the repository.
#[tauri::command(async)]
pub fn plugin_download(plugins: State<Shared>, url: String, path: Option<String>) -> Result<Value, String> {
    let root = plugins.lock().unwrap().root.clone();
    let (download, plugin) = install::download(url.trim(), path.as_deref(), &root, "https")?;
    let mut p = plugins.lock().unwrap();
    let existing = p.installed(&plugin.name()).cloned();
    Ok(p.review("install", plugin, Some(download), existing))
}

/// Downloads the newest version for the owner to look at; null when it is the installed one.
#[tauri::command(async)]
pub fn plugin_update(plugins: State<Shared>, id: String) -> Result<Value, String> {
    let (root, old) = { let p = plugins.lock().unwrap(); (p.root.clone(), p.get(&id)?.clone()) };
    if !old.git {
        return Err("Only a plugin installed from a Git address can be updated.".into());
    }
    let Some((download, plugin)) = install::newer(&old.folder, &root, "https")? else { return Ok(Value::Null) };
    Ok(plugins.lock().unwrap().review("update", plugin, Some(download), Some(old)))
}

/// Reads a folder to add as it is, for working on a plugin.
#[tauri::command(async)]
pub fn plugin_link(plugins: State<Shared>, folder: PathBuf) -> Result<Value, String> {
    let plugin = Plugin::load(&folder, None, true);
    if plugin.manifest.is_none() {
        return Err(plugin.problems.concat());
    }
    let mut p = plugins.lock().unwrap();
    let existing = p.installed(&plugin.name()).cloned();
    Ok(p.review("link", plugin, None, existing))
}

/// To trust a project's plugin, or to change what one is allowed.
#[tauri::command(async)]
pub fn plugin_review(plugins: State<Shared>, id: String, kind: String) -> Result<Value, String> {
    let kind = ["trust", "allow", "permissions"].into_iter().find(|k| *k == kind).ok_or("There is no such review.")?;
    let mut p = plugins.lock().unwrap();
    let plugin = p.get(&id)?.clone();
    if plugin.manifest.is_none() {
        return Err(plugin.problems.concat());
    }
    Ok(p.review(kind, plugin, None, None))
}

#[tauri::command(async)]
pub fn plugin_confirm(app: AppHandle, plugins: State<Shared>, key: String, allow: bool, replace: bool, grant: Vec<String>) -> Result<(), String> {
    let name = plugins.lock().unwrap().reviews.get(&key).map(|r| r.plugin.name());
    panels::close(&app, |o| Some(&o.name) == name.as_ref()); // a new version or other grants start afresh
    plugins.lock().unwrap().confirm(&key, allow, replace, &grant, &system::trash)
}

#[tauri::command(async)]
pub fn plugin_cancel(plugins: State<Shared>, key: String) {
    plugins.lock().unwrap().cancel(&key);
}

/// Checks the public list, which the window downloads when the owner opens it.
#[tauri::command(async)]
pub fn plugin_index(text: String) -> Result<Value, String> {
    install::index(&text)
}

/// Writes the owner's themes, shortcuts and changed settings as a new plugin folder. `known` are the app's settings.
#[tauri::command(async)]
pub fn plugin_export(path: PathBuf, known: Vec<String>) -> Result<(), String> {
    install::export(&path, &crate::settings::settings()?, &known)
}

// MARK: a command in the background

/// The processes that run, by the id the window knows.
static RUNS: Mutex<BTreeMap<String, u32>> = Mutex::new(BTreeMap::new());

/// Runs an allowed command in the project's folder and sends what it prints, then its exit code. The line is the one
/// the owner allowed: the window only names it.
#[tauri::command(async)]
pub fn plugin_run(store: State<crate::Shared>, plugins: State<Shared>, project: String, id: String, command: String, run: String, output: Channel<Value>) -> Result<(), String> {
    let folder = crate::folder_of(&store, &project)?;
    let line = {
        let p = plugins.lock().unwrap();
        let plugin = p.get(&id)?;
        if plugin.project.as_ref().is_some_and(|own| *own != project) {
            return Err("That plugin belongs to another project.".into());
        }
        let found = p.allowed(plugin).into_iter().find(|c| c["id"] == command.as_str()).and_then(|c| c["run"].as_str()).map(String::from);
        found.ok_or("That command is not allowed.")?
    };
    let mut c = if cfg!(windows) {
        let mut c = system::quiet(system::find_program(&["pwsh.exe"]).unwrap_or("powershell.exe".into()));
        c.args(["-NoLogo", "-NonInteractive", "-Command", &line]);
        c
    } else {
        let mut c = system::quiet(std::env::var("SHELL").unwrap_or("/bin/sh".into()));
        c.args(["-lc", &line]);
        c
    };
    for (key, _) in std::env::vars_os().filter(|(k, _)| crate::connect::is_claudes_own(&k.to_string_lossy())) {
        c.env_remove(key);
    }
    // One pipe keeps stdout and stderr in order.
    let (mut read, write) = std::io::pipe().map_err(|e| e.to_string())?;
    c.current_dir(folder).stdin(std::process::Stdio::null()).stdout(write.try_clone().map_err(|e| e.to_string())?).stderr(write);
    let mut child = c.spawn().map_err(|e| format!("Could not start it: {e}"))?;
    drop(c); // it holds the writing end
    RUNS.lock().unwrap().insert(run.clone(), child.id());
    std::thread::spawn(move || {
        let mut buffer = [0; 16 * 1024];
        while let Ok(n) = std::io::Read::read(&mut read, &mut buffer) {
            if n == 0 || output.send(json!({ "text": String::from_utf8_lossy(&buffer[..n]) })).is_err() { break }
        }
        let code = child.wait().ok().and_then(|s| s.code()).unwrap_or(-1);
        RUNS.lock().unwrap().remove(&run);
        let _ = output.send(json!({ "code": code }));
    });
    Ok(())
}

#[tauri::command(async)]
pub fn plugin_stop(run: String) -> Result<(), String> {
    let Some(pid) = RUNS.lock().unwrap().get(&run).map(u32::to_string) else { return Ok(()) };
    let here = std::env::temp_dir();
    if cfg!(windows) { system::output("taskkill", &["/PID", &pid, "/T", "/F"], &here) } else { system::output("kill", &["-TERM", &pid], &here) }.map(drop)
}

#[cfg(test)]
mod tests;
