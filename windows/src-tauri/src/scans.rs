//! The Agent runs, Skills & agents and Architecture tabs: what they read from disk.

use crate::{Shared, board::text, system};
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, SystemTime};
use tauri::State;

// MARK: agent runs, from Claude Code's transcripts

/// The name Claude Code gives a folder's transcripts: everything but ASCII letters and digits becomes `-`. It counts
/// UTF-16 units, as its JavaScript does.
fn encode(path: &str) -> String {
    path.encode_utf16().map(|u| char::from_u32(u as u32).filter(char::is_ascii_alphanumeric).unwrap_or('-')).collect()
}

pub fn claude_dir() -> PathBuf {
    std::env::var_os("CLAUDE_CONFIG_DIR").map_or_else(|| std::env::home_dir().unwrap_or_default().join(".claude"), PathBuf::from)
}

/// What one transcript said so far. It is kept, so that a running session is only read from where it was left.
#[derive(Default, Clone)]
struct Transcript {
    offset: u64,
    modified: Option<SystemTime>,
    title: Option<String>,
    model: String,
    brief: String,
    result: String,
    /// The last tool call, as "Edit store.rs".
    doing: String,
    started: String,
    ended: String,
    usage: HashMap<String, [u64; 4]>,
}

static TRANSCRIPTS: Mutex<BTreeMap<PathBuf, Transcript>> = Mutex::new(BTreeMap::new());

/// Longer lines hold file contents and images, nothing shown here.
const LINE: u64 = 4 << 20;

fn head(s: &str, chars: usize) -> String {
    s.chars().take(chars).collect()
}

impl Transcript {
    /// Takes one line in; false when it is not a whole JSON value.
    fn line(&mut self, line: &[u8]) -> bool {
        let Ok(o) = serde_json::from_slice::<Value>(line) else { return false };
        let kind = text(&o, "type");
        if kind == "ai-title" {
            self.title = o["aiTitle"].as_str().map(String::from).or(self.title.take());
        }
        if kind != "user" && kind != "assistant" {
            return true;
        }
        if let Some(date) = o["timestamp"].as_str() {
            if self.started.is_empty() { self.started = date.into() }
            self.ended = date.into();
        }
        let message = &o["message"];
        if kind == "user" {
            if let (true, Some(s)) = (self.brief.is_empty(), message["content"].as_str()) { self.brief = head(s, 4000) }
            return true;
        }
        if text(message, "model").starts_with("claude") { self.model = text(message, "model").into() }
        if let Some(u) = message["usage"].as_object() {
            // A message is written once per block, each with the usage so far: the last one counts.
            let key = message["id"].as_str().map_or_else(|| format!("row{}", self.usage.len()), String::from);
            let n = |k: &str| u.get(k).and_then(Value::as_u64).unwrap_or(0);
            self.usage.insert(key, [n("input_tokens"), n("output_tokens"), n("cache_read_input_tokens"), n("cache_creation_input_tokens")]);
        }
        for block in message["content"].as_array().into_iter().flatten().filter(|b| b["type"] == "tool_use") {
            let i = &block["input"];
            let file = i["file_path"].as_str().and_then(|f| f.rsplit(['/', '\\']).next());
            let what = file.or(i["description"].as_str()).or(i["pattern"].as_str()).unwrap_or_default();
            self.doing = head(&format!("{} {what}", text(block, "name")), 60);
        }
        for block in message["content"].as_array().into_iter().flatten().filter(|b| b["type"] == "text") {
            if !text(block, "text").is_empty() { self.result = head(text(block, "text"), 4000) }
        }
        true
    }

    /// Reads what was added since last time. A last line that is only half written is left for next time.
    fn read(&mut self, path: &Path) -> std::io::Result<()> {
        let mut file = File::open(path)?;
        let meta = file.metadata()?;
        if meta.len() < self.offset { *self = Transcript::default() }
        self.modified = meta.modified().ok();
        file.seek(SeekFrom::Start(self.offset))?;
        let mut reader = BufReader::with_capacity(1 << 16, file);
        let mut line = Vec::new();
        loop {
            line.clear();
            let mut n = reader.by_ref().take(LINE).read_until(b'\n', &mut line)? as u64;
            if n == 0 { return Ok(()) }
            if line.ends_with(b"\n") {
                self.line(&line);
            } else if n < LINE {
                if self.line(&line) { self.offset += n }
                return Ok(());
            } else {
                loop {
                    let buffer = reader.fill_buf()?;
                    if buffer.is_empty() { return Ok(()) }
                    let end = buffer.iter().position(|&b| b == b'\n');
                    let take = end.map_or(buffer.len(), |i| i + 1);
                    reader.consume(take);
                    n += take as u64;
                    if end.is_some() { break }
                }
            }
            self.offset += n;
        }
    }

    fn json(&self, id: &str, name: &str, kind: &str, finished: bool) -> Value {
        let sum = |i: usize| self.usage.values().map(|u| u[i]).sum::<u64>();
        json!({ "id": id, "name": name, "type": kind, "model": self.model, "brief": self.brief, "result": self.result, "doing": self.doing,
            "started": self.started, "ended": self.ended, "finished": finished,
            "input": sum(0), "output": sum(1), "cacheRead": sum(2), "cacheWrite": sum(3) })
    }
}

fn modified(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).and_then(|m| m.modified()).ok()
}

/// Whether nothing was written to it for a minute.
fn quiet_file(path: &Path) -> bool {
    modified(path).and_then(|m| m.elapsed().ok()).is_some_and(|d| d > Duration::from_secs(60))
}

fn transcript(path: &Path) -> Transcript {
    let kept = TRANSCRIPTS.lock().unwrap().get(path).cloned();
    let mut t = kept.unwrap_or_default();
    if t.modified.is_none() || t.modified != modified(path) || fs::metadata(path).is_ok_and(|m| m.len() != t.offset) {
        let _ = t.read(path); // what could be read is shown
        TRANSCRIPTS.lock().unwrap().insert(path.into(), t.clone());
    }
    t
}

/// The 30 newest sessions of these folders, newest first.
fn sessions(projects: &Path, folders: &[String]) -> Vec<(PathBuf, SystemTime)> {
    let wanted: Vec<String> = folders.iter().map(|f| encode(f)).collect();
    let mut found = vec![];
    for dir in fs::read_dir(projects).into_iter().flatten().flatten() {
        let name = dir.file_name().to_string_lossy().into_owned();
        if !wanted.iter().any(|w| if cfg!(windows) { w.eq_ignore_ascii_case(&name) } else { *w == name }) { continue }
        for file in fs::read_dir(dir.path()).into_iter().flatten().flatten().map(|e| e.path()) {
            if file.extension().is_some_and(|e| e == "jsonl") {
                if let Some(m) = modified(&file) { found.push((file, m)) }
            }
        }
    }
    found.sort_by(|a, b| b.1.cmp(&a.1));
    found.truncate(30);
    found
}

fn stem(path: &Path) -> String {
    path.file_stem().unwrap_or_default().to_string_lossy().into_owned()
}

fn title(t: &Transcript, id: &str) -> String {
    let said = t.title.clone().unwrap_or_else(|| head(&t.brief, 80));
    if said.is_empty() { head(id, 8) } else { said }
}

/// The session in this file with its subagents.
fn run(file: &Path) -> Value {
    let main = transcript(file);
    let id = stem(file);
    let dir = file.with_extension("").join("subagents");
    let mut agents: Vec<Value> = fs::read_dir(&dir).into_iter().flatten().flatten().map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|e| e == "jsonl") && stem(p).starts_with("agent-"))
        .map(|p| {
            let aid = stem(&p);
            let meta: Value = fs::read(dir.join(format!("{aid}.meta.json"))).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
            let finished = meta["finished"].as_bool().unwrap_or_else(|| quiet_file(&p));
            transcript(&p).json(&aid, meta["description"].as_str().unwrap_or(&aid), text(&meta, "agentType"), finished)
        })
        .collect();
    agents.sort_by_key(|a| a["started"].as_str().filter(|s| !s.is_empty()).unwrap_or("~").to_string());
    json!({ "id": id, "title": title(&main, &id), "main": main.json(&id, "Main session", "", quiet_file(file)), "agents": agents })
}

/// The sessions of the project, and the chosen one (else the newest) in full.
#[tauri::command(async)]
pub fn agent_runs(store: State<Shared>, id: String, session: Option<String>) -> Result<Value, String> {
    let folders = crate::with(&store, |s| {
        let p = s.project(&id)?;
        Ok([text(p, "path").to_string(), crate::folder(p).to_string_lossy().into_owned()])
    })?;
    let found = sessions(&claude_dir().join("projects"), &folders);
    let chosen = found.iter().find(|(f, _)| Some(stem(f)) == session).or(found.first());
    let chosen = chosen.map(|(f, _)| run(f));
    let cache = TRANSCRIPTS.lock().unwrap();
    let list: Vec<Value> = found.iter().map(|(f, m)| {
        let ms = m.duration_since(SystemTime::UNIX_EPOCH).unwrap_or_default().as_millis() as u64;
        // Titles of the other sessions show once they were opened.
        let id = stem(f);
        json!({ "title": cache.get(f).map_or_else(|| head(&id, 8), |t| title(t, &id)), "id": id, "modified": ms })
    }).collect();
    Ok(json!({ "sessions": list, "run": chosen }))
}

// MARK: skills, agents and commands

struct Item {
    id: String,
    kind: &'static str,
    scope: &'static str,
    name: String,
    description: String,
    model: String,
    file: PathBuf,
    skills: Vec<String>,
    body: String,
    uses: Vec<String>,
}

/// A hand-rolled YAML subset (key: value, inline and block lists, folded text; no nested maps), as the Mac app reads
/// it. Gives each key's text and list, and the body after it.
fn front_matter(source: &str) -> (HashMap<String, (String, Vec<String>)>, String) {
    let source = source.strip_prefix('\u{feff}').unwrap_or(source);
    let lines: Vec<&str> = source.lines().collect();
    let mut fields = HashMap::new();
    let end = lines.iter().skip(1).position(|l| l.trim() == "---").map(|i| i + 1);
    let (Some(end), Some("---")) = (end, lines.first().map(|l| l.trim())) else { return (fields, source.into()) };
    let unquote = |s: &str| {
        let t = s.trim();
        ['"', '\''].iter().find_map(|&q| t.strip_prefix(q)?.strip_suffix(q)).unwrap_or(t).to_string()
    };
    let mut i = 1;
    while i < end {
        let line = lines[i];
        i += 1;
        if line.starts_with([' ', '-']) { continue }
        let Some((key, value)) = line.split_once(':') else { continue };
        let value = value.trim();
        let mut more = vec![];
        while i < end && lines[i].starts_with([' ', '\t', '-']) {
            more.push(lines[i].trim());
            i += 1;
        }
        let entry = if !more.is_empty() && more.iter().all(|l| l.is_empty() || l.starts_with('-')) {
            let list: Vec<String> = more.iter().filter(|l| !l.is_empty()).map(|l| unquote(&l[1..])).collect();
            (list.join(", "), list)
        } else {
            let mut parts = more;
            if ![">", "|", ">-", "|-", ""].contains(&value) { parts.insert(0, value) }
            let inner = value.strip_prefix('[').and_then(|v| v.strip_suffix(']')).unwrap_or(value);
            (unquote(&parts.join(" ")), inner.split(',').map(unquote).filter(|s| !s.is_empty()).collect())
        };
        fields.insert(key.trim().to_string(), entry);
    }
    (fields, lines[end + 1..].join("\n"))
}

fn mentions(name: &str, body: &str) -> bool {
    let word = |c: char| c.is_ascii_alphanumeric() || c == '_' || c == '-';
    name.len() >= 3 && body.match_indices(name).any(|(i, _)| {
        !body[..i].chars().next_back().is_some_and(word) && !body[i + name.len()..].chars().next().is_some_and(word)
    })
}

/// The .md files under `dir`, as paths relative to it with forward slashes.
fn markdown(dir: &Path, under: &str, depth: u8, found: &mut Vec<String>) {
    for entry in fs::read_dir(dir.join(under)).into_iter().flatten().flatten() {
        let name = format!("{under}{}", entry.file_name().to_string_lossy());
        if entry.path().is_dir() {
            if depth < 5 { markdown(dir, &format!("{name}/"), depth + 1, found) }
        } else if name.ends_with(".md") {
            found.push(name);
        }
    }
}

/// The commands, agents and skills in a .claude folder.
fn items(base: &Path, scope: &'static str) -> Vec<Item> {
    let mut out = vec![];
    let mut add = |kind: &'static str, file: PathBuf, fallback: String| {
        let mut data = vec![];
        if File::open(&file).and_then(|f| f.take(1 << 20).read_to_end(&mut data)).is_err() { return }
        let (mut fields, body) = front_matter(&String::from_utf8_lossy(&data));
        let mut take = |k: &str| fields.remove(k).unwrap_or_default();
        let named = take("name").0;
        let name = if kind == "command" || named.is_empty() { fallback } else { named };
        let id = if scope == "user" { format!("user:{kind}:{name}") } else { format!("{kind}:{name}") };
        out.push(Item { id, kind, scope, description: take("description").0, model: take("model").0, skills: take("skills").1, name, file, body, uses: vec![] });
    };
    for kind in ["command", "agent"] {
        let dir = base.join(format!("{kind}s"));
        let mut files = vec![];
        markdown(&dir, "", 0, &mut files);
        files.sort();
        for f in files {
            let bare = &f[..f.len() - 3];
            let name = if kind == "command" { format!("/{}", bare.replace('/', ":")) } else { bare.rsplit('/').next().unwrap_or(bare).into() };
            add(kind, dir.join(&f), name);
        }
    }
    let mut skills: Vec<_> = fs::read_dir(base.join("skills")).into_iter().flatten().flatten().map(|e| e.file_name()).collect();
    skills.sort();
    for d in skills {
        add("skill", base.join("skills").join(&d).join("SKILL.md"), d.to_string_lossy().into_owned());
    }
    out
}

/// Who calls whom. Commands call anything, agents call agents and skills. The project's own come before the user's of
/// the same name, and the user's don't call into a project.
fn link(all: &mut [Item]) {
    let own: HashSet<(&str, String)> = all.iter().filter(|i| i.scope == "project").map(|i| (i.kind, i.name.clone())).collect();
    for n in 0..all.len() {
        let x = &all[n];
        let uses = all.iter()
            .filter(|y| x.kind != "skill" && y.id != x.id && (y.kind != "command" || x.kind == "command"))
            .filter(|y| if y.scope == "user" { !own.contains(&(y.kind, y.name.clone())) } else { x.scope == "project" })
            .filter(|y| (y.kind == "skill" && x.skills.contains(&y.name)) || mentions(&y.name, &x.body))
            .map(|y| y.id.clone())
            .collect();
        all[n].uses = uses;
    }
}

#[tauri::command(async)]
pub fn claude_items(store: State<Shared>, id: String) -> Result<Vec<Value>, String> {
    let folder = crate::folder_of(&store, &id)?;
    let (project, user) = (folder.join(".claude"), claude_dir());
    let mut all = items(&project, "project");
    if project.canonicalize().ok().is_none_or(|p| user.canonicalize().ok() != Some(p)) { all.extend(items(&user, "user")) }
    link(&mut all);
    Ok(all.iter().map(|i| {
        let path = i.file.strip_prefix(&folder).ok().filter(|_| i.scope == "project").map(|p| p.to_string_lossy().replace('\\', "/"));
        let used_by: Vec<&str> = all.iter().filter(|x| x.uses.contains(&i.id)).map(|x| x.id.as_str()).collect();
        json!({ "id": i.id, "kind": i.kind, "scope": i.scope, "name": i.name, "description": i.description, "model": i.model,
            "file": i.file, "path": path, "uses": i.uses, "usedBy": used_by })
    }).collect())
}

// MARK: architecture

struct Node {
    id: String,
    name: Option<String>,
    detail: Option<String>,
    matching: Option<String>,
    port: Option<u16>,
    /// A file of the project the node names, to open in the Code tab.
    file: Option<String>,
}

struct Edge {
    from: String,
    to: String,
    label: String,
}

fn parse(data: &[u8], folder: &Path) -> Result<(Vec<Node>, Vec<Edge>), String> {
    let v: Value = serde_json::from_slice(data).map_err(|e| e.to_string())?;
    let string = |o: &Value, k: &str| match &o[k] {
        Value::Null => Ok(None),
        Value::String(s) => Ok(Some(s.clone())),
        _ => Err(format!("\"{k}\" is not text")),
    };
    let need = |o: &Value, k: &str| string(o, k)?.ok_or(format!("\"{k}\" is missing"));
    let mut nodes = vec![];
    for n in v["nodes"].as_array().ok_or("\"nodes\" is not a list")? {
        let mut node = Node {
            id: need(n, "id")?, name: string(n, "name")?, detail: string(n, "detail")?, matching: string(n, "match")?, file: None,
            port: match &n["port"] {
                Value::Null => None,
                p => Some(p.as_u64().and_then(|p| u16::try_from(p).ok()).ok_or("\"port\" is not a port number")?),
            },
        };
        node.file = [n["file"].as_str(), n["path"].as_str(), node.matching.as_deref(), node.detail.as_deref(), node.name.as_deref(), Some(&node.id)]
            .into_iter().flatten()
            .map(|c| c.replace('\\', "/"))
            .find(|c| !c.is_empty() && system::inside(folder, c).is_ok_and(|p| p.is_file()));
        nodes.push(node);
    }
    let edges = match &v["edges"] {
        Value::Null => &vec![],
        e => e.as_array().ok_or("\"edges\" is not a list")?,
    };
    let edges = edges.iter()
        .map(|e| Ok(Edge { from: need(e, "from")?, to: need(e, "to")?, label: string(e, "label")?.unwrap_or_default() }))
        .collect::<Result<_, String>>()?;
    Ok((nodes, edges))
}

/// Columns left to right; a node's column is the longest path to it from a node with no incoming edge.
fn layers(nodes: &[Node], edges: &[Edge]) -> Vec<Vec<String>> {
    let mut layer: HashMap<&str, usize> = nodes.iter().map(|n| (n.id.as_str(), 0)).collect();
    for _ in 0..nodes.len() {
        // A cycle stops growing when the passes run out.
        let mut changed = false;
        for e in edges.iter().filter(|e| e.from != e.to) {
            let (Some(&from), Some(&to)) = (layer.get(e.from.as_str()), layer.get(e.to.as_str())) else { continue };
            if to < from + 1 {
                layer.insert(&e.to, from + 1);
                changed = true;
            }
        }
        if !changed { break }
    }
    let mut seen = HashSet::new();
    let mut columns: BTreeMap<usize, Vec<String>> = BTreeMap::new();
    for n in nodes.iter().filter(|n| seen.insert(&n.id)) {
        columns.entry(layer[n.id.as_str()]).or_default().push(n.id.clone());
    }
    columns.into_values().collect()
}

const W: f64 = 168.0;
const H: f64 = 72.0;
const HGAP: f64 = 110.0;
const VGAP: f64 = 28.0;
const PAD: f64 = 24.0;

type Point = (f64, f64);

/// The bezier of an edge between two node boxes, given their top left corners.
fn curve(a: Point, b: Point) -> [Point; 4] {
    let s = (a.0 + W, a.1 + H / 2.0);
    if b.0 > a.0 + W {
        let t = (b.0, b.1 + H / 2.0);
        return [s, (s.0 + 50.0, s.1), (t.0 - 50.0, t.1), t];
    }
    // Same column or backwards: bulge out to the right of both.
    let t = (b.0 + W, b.1 + H / 2.0);
    let x = s.0.max(t.0) + 70.0;
    [s, (x, s.1), (x, t.1), t]
}

fn point(k: &[Point; 4], u: f64) -> Point {
    let v = 1.0 - u;
    let w = [v * v * v, 3.0 * v * v * u, 3.0 * v * u * u, u * u * u];
    (0..4).fold((0.0, 0.0), |p, i| (p.0 + w[i] * k[i].0, p.1 + w[i] * k[i].1))
}

/// Where each label goes: on its own curve, the first of these spots whose box misses every box placed before it, or
/// else the middle. A size of zero means no label.
fn place_labels(curves: &[[Point; 4]], sizes: &[Point]) -> Vec<Point> {
    let steps = [0.5, 1.0 / 3.0, 2.0 / 3.0, 0.42, 0.58, 0.25, 0.75, 0.17, 0.83, 0.1, 0.9];
    let mut placed: Vec<[f64; 4]> = vec![];
    curves.iter().zip(sizes).map(|(k, &(w, h))| {
        let area = |p: Point| [p.0 - w / 2.0 - 2.0, p.1 - h / 2.0 - 2.0, p.0 + w / 2.0 + 2.0, p.1 + h / 2.0 + 2.0];
        let spot = steps.iter().map(|&u| point(k, u))
            .find(|&p| { let b = area(p); !placed.iter().any(|a| a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3]) })
            .unwrap_or_else(|| point(k, 0.5));
        if w > 0.0 { placed.push(area(spot)) }
        spot
    }).collect()
}

/// The size a label takes, about: the window draws it in a small font.
fn label_size(label: &str) -> Point {
    if label.is_empty() { (0.0, 0.0) } else { (label.chars().count() as f64 * 6.5 + 10.0, 17.0) }
}

/// A Docker Compose container of this project.
struct Container {
    service: String,
    running: bool,
    ports: Vec<u16>,
}

fn containers(roots: &[PathBuf]) -> Vec<Container> {
    let Some(first) = roots.first() else { return vec![] };
    let Ok(out) = system::output("docker", &["ps", "-a", "--format", "{{json .}}"], first) else { return vec![] };
    let plain = |p: &str| p.replace('\\', "/").to_lowercase();
    out.lines().filter_map(|line| serde_json::from_str::<Value>(line).ok()).filter_map(|c| {
        let label = |k: &str| text(&c, "Labels").split(',').find_map(|l| l.strip_prefix(k)?.strip_prefix('=')).map(String::from);
        let dir = plain(&label("com.docker.compose.project.working_dir")?);
        if !roots.iter().any(|r| { let r = plain(&r.to_string_lossy()); dir == r || dir.starts_with(&format!("{r}/")) }) { return None }
        // "0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp, 6379/tcp"
        let ports = text(&c, "Ports").split(", ").filter_map(|p| p.split_once("->")?.0.rsplit(':').next()?.parse().ok()).collect();
        Some(Container { service: label("com.docker.compose.service").unwrap_or_else(|| text(&c, "Names").into()), running: c["State"] == "running", ports })
    }).collect()
}

fn listening(port: u16) -> bool {
    use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, TcpStream};
    [SocketAddr::from((Ipv4Addr::LOCALHOST, port)), SocketAddr::from((Ipv6Addr::LOCALHOST, port))]
        .iter().any(|a| TcpStream::connect_timeout(a, Duration::from_millis(100)).is_ok())
}

/// What runs the node now ("docker", "local", "stopped" or "") and what its box says under its name.
fn status(n: &Node, containers: &[Container], listening: impl Fn(u16) -> bool) -> (&'static str, String) {
    let key = n.matching.as_ref().unwrap_or(&n.id).to_lowercase();
    let mut hits = containers.iter().filter(|c| n.port.is_some_and(|p| c.ports.contains(&p)) || c.service.to_lowercase() == key);
    let hit = hits.clone().find(|c| c.running).or_else(|| hits.next());
    if let Some(c) = hit.filter(|c| c.running) {
        let port = n.port.filter(|p| c.ports.contains(p)).or(c.ports.first().copied());
        return ("docker", format!("docker · {}", port.map_or("running".into(), |p| format!(":{p}"))));
    }
    if let Some(p) = n.port.filter(|&p| listening(p)) {
        return ("local", format!("local · running :{p}"));
    }
    match hit {
        Some(_) => ("stopped", "stopped · docker".into()),
        None => ("", n.detail.clone().unwrap_or_else(|| "not running".into())),
    }
}

/// The map in `folder`, laid out for drawing. None without a file.
fn map(folder: &Path, containers: impl FnOnce() -> Vec<Container>) -> Option<Value> {
    let path = system::inside(folder, ".architect/architecture.json").ok()?;
    let mut data = vec![];
    let read = File::open(path).and_then(|f| f.take(1 << 20).read_to_end(&mut data));
    if read.as_ref().is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound) { return None }
    let (nodes, mut edges) = match read.map_err(|e| e.to_string()).and_then(|_| parse(&data, folder)) {
        Ok(map) => map,
        Err(e) => return Some(json!({ "error": format!("architecture.json could not be read: {e}") })),
    };
    let columns = layers(&nodes, &edges);
    let mut at: HashMap<&str, Point> = HashMap::new();
    for (c, ids) in columns.iter().enumerate() {
        for (r, id) in ids.iter().enumerate() {
            at.insert(id, (PAD + c as f64 * (W + HGAP), PAD + r as f64 * (H + VGAP)));
        }
    }
    edges.retain(|e| e.from != e.to && at.contains_key(e.from.as_str()) && at.contains_key(e.to.as_str()));
    let curves: Vec<_> = edges.iter().map(|e| curve(at[e.from.as_str()], at[e.to.as_str()])).collect();
    let spots = place_labels(&curves, &edges.iter().map(|e| label_size(&e.label)).collect::<Vec<_>>());
    let rows = columns.iter().map(Vec::len).max().unwrap_or(0) as f64;
    let across = columns.len() as f64;
    let containers = containers();
    let mut seen = HashSet::new();
    let boxes: Vec<Value> = nodes.iter().filter(|n| seen.insert(&n.id)).map(|n| {
        let (kind, line) = status(n, &containers, listening);
        let (x, y) = at[n.id.as_str()];
        json!({ "id": n.id, "name": n.name.as_ref().unwrap_or(&n.id), "x": x, "y": y, "kind": kind, "status": line, "file": n.file })
    }).collect();
    let lines: Vec<Value> = edges.iter().zip(&curves).zip(&spots).map(|((e, k), spot)| {
        json!({ "from": e.from, "to": e.to, "curve": k, "label": e.label, "x": spot.0, "y": spot.1, "width": label_size(&e.label).0 })
    }).collect();
    // Room on the right for edges that bulge out of the last column.
    Some(json!({ "nodes": boxes, "edges": lines, "width": PAD * 2.0 + across * W + (across - 1.0).max(0.0) * HGAP + 70.0,
        "height": PAD * 2.0 + rows * (H + VGAP) - VGAP }))
}

#[tauri::command(async)]
pub fn architecture(store: State<Shared>, id: String) -> Result<Option<Value>, String> {
    let roots = crate::with(&store, |s| {
        let p = s.project(&id)?;
        Ok([crate::folder(p), text(p, "path").into()])
    })?;
    Ok(map(&roots[0], || containers(&roots)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::tests::home;

    fn write(path: PathBuf, content: &str) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, content).unwrap();
    }

    #[test]
    fn folder_names() {
        assert_eq!(encode(r"C:\Users\me\app"), "C--Users-me-app");
        assert_eq!(encode("/Users/a b/x.y_z"), "-Users-a-b-x-y-z");
        assert_eq!(encode("é😀"), "---");
    }

    #[test]
    fn reads_a_run() {
        let root = home();
        let dir = root.join(encode("/p/app"));
        let usage = r#""usage":{"input_tokens":10,"output_tokens":2,"cache_creation_input_tokens":5,"cache_read_input_tokens":7}"#;
        let first = format!(
            "{}\nnot json\n{{\"type\":\"future\"}}\n{}\n{{\"type\":\"ai-title\",\"aiTitle\":\"Fix it\"}}\n",
            r#"{"type":"user","timestamp":"2026-01-01T10:00:00.000Z","message":{"content":"Please fix"}}"#,
            format_args!(r#"{{"type":"assistant","timestamp":"2026-01-01T10:00:05.000Z","message":{{"id":"m1","model":"claude-opus-5-6",{usage},"content":[{{"type":"tool_use","name":"Task","input":{{"description":"look"}}}},{{"type":"text","text":"On it"}}]}}}}"#),
        );
        let half = r#"{"type":"assistant","timestamp":"2026-01-01T10:00:09.000Z","message":{"id":"m2","content":[{"type":"text","text":"Do"#;
        write(dir.join("s1.jsonl"), &format!("{first}{half}"));
        write(dir.join("s1/subagents/agent-a.jsonl"), r#"{"type":"user","message":{"content":"Look around"}}"#);
        write(dir.join("s1/subagents/agent-a.meta.json"), r#"{"description":"Scout","agentType":"Explore","finished":true}"#);
        let found = sessions(&root, &["/p/app".into()]);
        assert_eq!(found.len(), 1);
        let r = run(&found[0].0);
        assert_eq!((r["title"].as_str(), r["main"]["result"].as_str(), r["main"]["brief"].as_str()), (Some("Fix it"), Some("On it"), Some("Please fix")));
        assert_eq!((r["main"]["input"].as_u64(), r["main"]["cacheWrite"].as_u64(), r["main"]["model"].as_str()), (Some(10), Some(5), Some("claude-opus-5-6")));
        assert_eq!((r["agents"][0]["name"].as_str(), r["agents"][0]["brief"].as_str(), r["agents"][0]["finished"].as_bool()), (Some("Scout"), Some("Look around"), Some(true)));
        // The half line is read once it is whole; one too long to matter is passed over.
        let huge = "x".repeat(LINE as usize + 10);
        write(dir.join("s1.jsonl"), &format!("{first}{half}ne\"}}]}}}}\n{huge}\n{{\"type\":\"ai-title\",\"aiTitle\":\"Fixed\"}}\n"));
        let r = run(&found[0].0);
        assert_eq!((r["main"]["result"].as_str(), r["title"].as_str(), r["main"]["input"].as_u64()), (Some("Done"), Some("Fixed"), Some(10)));
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn skills_with_and_without_front_matter() {
        let root = home();
        let base = root.join(".claude");
        write(base.join("commands/git/sync.md"), "Run /work then the reviewer.\n");
        write(base.join("commands/work.md"), "Use the planner agent.\n");
        write(base.join("agents/p.md"), "---\r\nname: \"planner\"\r\ndescription: >\r\n  Plans\r\n  things\r\nmodel: opus\r\nskills: [repo-map, x]\r\ntools:\r\n  - Read\r\n  - Grep\r\n---\r\nI am planner and see planners.\r\n");
        write(base.join("agents/reviewer.md"), "---\nskills: a, repo-map\n---\nAsk `planner` for help. Not re-planner.\n");
        write(base.join("skills/repo-map/SKILL.md"), "---\ndescription: Maps\n---\nbody\n");
        let (f, body) = front_matter(&fs::read_to_string(base.join("agents/p.md")).unwrap());
        assert_eq!((f["name"].0.as_str(), f["description"].0.as_str()), ("planner", "Plans things"));
        assert!(f["skills"].1 == ["repo-map", "x"] && f["tools"].1 == ["Read", "Grep"] && body.contains("I am planner"));
        let mut all = items(&base, "project");
        link(&mut all);
        let ids: Vec<&str> = all.iter().map(|i| i.id.as_str()).collect();
        assert_eq!(ids, ["command:/git:sync", "command:/work", "agent:planner", "agent:reviewer", "skill:repo-map"]);
        assert_eq!(all[2].uses, ["skill:repo-map"]);
        assert_eq!(all[3].uses, ["agent:planner", "skill:repo-map"]);
        assert_eq!(all[0].uses, ["command:/work", "agent:reviewer"]);
        assert_eq!(all[1].uses, ["agent:planner"]);
        assert!(!mentions("planner", "re-planner planners"));
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn architecture_good_and_broken() {
        let root = home();
        fs::create_dir_all(&root).unwrap();
        assert!(map(&root, Vec::new).is_none(), "missing file");
        let path = root.join(".architect/architecture.json");
        write(path.clone(), "{oops");
        assert!(text(&map(&root, Vec::new).unwrap(), "error").starts_with("architecture.json could not be read: "));
        let json = r#"{"extra":1,"nodes":[{"id":"web","name":"Web","match":"vite","x":1},{"id":"api","detail":"src/api.py"},{"id":"db"},{"id":"queue"},{"id":"worker"}],"edges":[{"from":"web","to":"api","label":"HTTPS"},{"from":"api","to":"db"},{"from":"api","to":"queue"},{"from":"queue","to":"worker"},{"from":"worker","to":"db"},{"from":"api","to":"ghost"}]}"#;
        write(path, json);
        write(root.join("src/api.py"), "");
        let (nodes, edges) = parse(json.as_bytes(), &root).unwrap();
        assert!(nodes.len() == 5 && nodes[1].name.is_none() && edges.len() == 6 && nodes[1].file.as_deref() == Some("src/api.py"));
        assert_eq!(layers(&nodes, &edges), [["web"], ["api"], ["queue"], ["worker"], ["db"]]);
        assert_eq!(map(&root, Vec::new).unwrap()["edges"].as_array().unwrap().len(), 5);
        let (nodes, edges) = parse(br#"{"nodes":[{"id":"a"},{"id":"b"}],"edges":[{"from":"a","to":"b"},{"from":"b","to":"a"}]}"#, &root).unwrap();
        let mut both = layers(&nodes, &edges).concat();
        both.sort();
        assert_eq!(both, ["a", "b"]);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn node_status() {
        let node = |id: &str, matching: Option<&str>, port| Node { id: id.into(), name: None, detail: None, matching: matching.map(String::from), port, file: None };
        let c = |service: &str, running, ports: &[u16]| Container { service: service.into(), running, ports: ports.to_vec() };
        let off = |_| false;
        let api = node("api", Some("uvicorn"), Some(8080));
        assert_eq!(status(&api, &[c("x", true, &[8080])], off).1, "docker · :8080");
        assert_eq!(status(&node("zzz", Some("API"), None), &[c("api", true, &[])], off).1, "docker · running");
        assert_eq!(status(&api, &[c("other", true, &[])], off), ("", "not running".into()));
        assert_eq!(status(&api, &[], |p| p == 8080).0, "local");
        assert_eq!(status(&node("db", None, None), &[c("db", false, &[]), c("DB", true, &[])], off).0, "docker");
        assert_eq!(status(&node("db", None, None), &[c("db", false, &[])], off).0, "stopped");
    }

    /// The demo graph of the Mac self-test: no two label boxes may overlap.
    #[test]
    fn labels_do_not_overlap() {
        let names = ["Storefront", "Checkout API", "Email worker", "Postgres", "Redis", "Stripe"];
        let node = |id: &str| Node { id: id.into(), name: None, detail: None, matching: None, port: None, file: None };
        let nodes: Vec<Node> = names.iter().map(|n| node(n)).collect();
        let edges: Vec<Edge> = [("Storefront", "Checkout API", "HTTPS"), ("Checkout API", "Postgres", "SQL"), ("Checkout API", "Postgres", "reads"),
            ("Checkout API", "Redis", "enqueues"), ("Email worker", "Redis", "consumes"), ("Checkout API", "Stripe", "charges")]
            .map(|(from, to, label)| Edge { from: from.into(), to: to.into(), label: label.into() }).into();
        let mut at = HashMap::new();
        for (c, ids) in layers(&nodes, &edges).iter().enumerate() {
            for (r, id) in ids.iter().enumerate() {
                at.insert(id.clone(), (PAD + c as f64 * (W + HGAP), PAD + r as f64 * (H + VGAP)));
            }
        }
        let curves: Vec<_> = edges.iter().map(|e| curve(at[&e.from], at[&e.to])).collect();
        let sizes: Vec<Point> = edges.iter().map(|e| label_size(&e.label)).collect();
        let spots = place_labels(&curves, &sizes);
        for i in 0..spots.len() {
            for j in i + 1..spots.len() {
                let apart = (spots[i].0 - spots[j].0).abs() >= (sizes[i].0 + sizes[j].0) / 2.0 || (spots[i].1 - spots[j].1).abs() >= (sizes[i].1 + sizes[j].1) / 2.0;
                assert!(apart, "{} and {} overlap", edges[i].label, edges[j].label);
            }
        }
    }
}
