//! The Code tab: files and search. Every path from the window is relative to the project's folder, with forward slashes.

use crate::system;
use ignore::WalkBuilder;
use regex::{Regex, RegexBuilder};
use serde_json::{Value, json};
use std::fs;
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use tauri::State;

const BOM: &[u8] = b"\xEF\xBB\xBF";
/// Quick Open lists no more than this.
const FILE_CAP: usize = 20_000;
/// Search stops after this many lines.
const HIT_CAP: usize = 2_000;

/// A path inside the project that is not the project's folder itself.
fn below(root: &Path, path: &str) -> Result<std::path::PathBuf, String> {
    if Path::new(path).components().all(|c| c == std::path::Component::CurDir) {
        return Err("Type a name, such as notes.md or docs/notes.md.".into());
    }
    system::inside(root, path)
}

fn said(path: &str) -> impl Fn(std::io::Error) -> String + '_ {
    move |e| format!("{path}: {e}")
}

/// Children of a folder: folders first, then files, each by name whatever its case. Names in `hidden` are left out.
fn list(root: &Path, dir: &str, hidden: &[String]) -> Result<Vec<Value>, String> {
    let mut found: Vec<(bool, String, String)> = fs::read_dir(system::inside(root, dir)?)
        .map_err(said(dir))?
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            (!hidden.contains(&name)).then(|| (!e.path().is_dir(), name.to_lowercase(), name))
        })
        .collect();
    found.sort();
    Ok(found.into_iter().map(|(file, _, name)| json!({ "name": name, "dir": !file })).collect())
}

/// Changes when the file does; None when it is not there.
fn stamp(path: &Path) -> Option<String> {
    let m = fs::metadata(path).ok()?;
    let at = m.modified().ok()?.duration_since(std::time::UNIX_EPOCH).ok()?.as_nanos();
    Some(format!("{at}:{}", m.len()))
}

/// The text without its byte order mark, or None when it is not text.
fn decode(mut data: Vec<u8>) -> Option<String> {
    if data.starts_with(BOM) {
        data.drain(..BOM.len());
    }
    if data.contains(&0) { None } else { String::from_utf8(data).ok() }
}

/// `max` is the largest size read without asking, in bytes.
fn read(root: &Path, path: &str, max: u64) -> Result<Value, String> {
    let full = below(root, path)?;
    let Ok(m) = fs::metadata(&full) else { return Ok(json!({ "kind": "missing" })) };
    if m.is_dir() {
        return Ok(json!({ "kind": "missing" }));
    }
    let stamp = stamp(&full);
    if m.len() > max {
        return Ok(json!({ "kind": "large", "size": m.len(), "stamp": stamp }));
    }
    Ok(match decode(fs::read(&full).map_err(said(path))?) {
        Some(text) => json!({ "kind": "text", "text": text, "stamp": stamp }),
        None => json!({ "kind": "binary", "stamp": stamp }),
    })
}

/// Writes an edited file. `base` is the text the edits started from: when the file no longer holds it, someone else (an
/// agent, git) changed it since, and nothing is written. Without a base it overwrites.
fn save(root: &Path, path: &str, text: &str, base: Option<&str>) -> Result<Value, String> {
    let full = below(root, path)?;
    let now = fs::read(&full).ok();
    if base.is_some_and(|base| now.clone().and_then(decode).as_deref() != Some(base)) {
        return Ok(json!({ "kind": "conflict" }));
    }
    // A link stays a link: the file it leads to is the one replaced.
    let file = full.canonicalize().unwrap_or_else(|_| full.clone());
    let permissions = fs::metadata(&file).ok().map(|m| m.permissions());
    // Replacing the file would get around its being read-only.
    if permissions.as_ref().is_some_and(|p| p.readonly()) {
        return Err(format!("{path} is read-only."));
    }
    let folder = file.parent().ok_or("That file has no folder.")?;
    fs::create_dir_all(folder).map_err(said(path))?;
    let temp = folder.join(format!(".architect-{}.tmp", uuid::Uuid::new_v4()));
    let write = || -> std::io::Result<()> {
        let mut out = fs::File::create_new(&temp)?;
        if now.as_deref().is_some_and(|d| d.starts_with(BOM)) {
            out.write_all(BOM)?;
        }
        out.write_all(text.as_bytes())?;
        out.sync_all()?;
        if let Some(p) = permissions {
            fs::set_permissions(&temp, p)?;
        }
        fs::rename(&temp, &file)
    };
    write().map_err(|e| {
        let _ = fs::remove_file(&temp);
        said(path)(e)
    })?;
    Ok(json!({ "kind": "saved", "stamp": stamp(&file) }))
}

/// Makes an empty file or a folder, and the folders on the way there. Never replaces anything.
fn create(root: &Path, path: &str, folder: bool) -> Result<(), String> {
    let full = below(root, path)?;
    if full.symlink_metadata().is_ok() {
        return Err(format!("“{path}” already exists."));
    }
    if folder {
        return fs::create_dir_all(full).map_err(said(path));
    }
    if let Some(parent) = full.parent() {
        fs::create_dir_all(parent).map_err(said(path))?;
    }
    fs::File::create_new(full).map(drop).map_err(said(path))
}

/// Renames a file or folder within its folder. Never replaces anything.
fn rename(root: &Path, path: &str, name: &str) -> Result<String, String> {
    if ["", ".", ".."].contains(&name) || name.contains(['/', '\\']) {
        return Err("A name can't be empty or contain a slash.".into());
    }
    let old = below(root, path)?;
    let to = path.rsplit_once('/').map_or(name.to_string(), |(dir, _)| format!("{dir}/{name}"));
    let new = below(root, &to)?;
    // A change of case only finds itself where names ignore case.
    let same = path.to_lowercase() == to.to_lowercase() && new.canonicalize().ok() == old.canonicalize().ok();
    // ponytail: a file made between this look and the rename would be replaced on Windows.
    if !same && new.symlink_metadata().is_ok() {
        return Err(format!("“{name}” already exists."));
    }
    fs::rename(old, new).map_err(said(path))?;
    Ok(to)
}

/// A walk of the project that keeps to .gitignore and leaves out the hidden names.
fn walk(root: &Path, hidden: &[String]) -> impl Iterator<Item = (String, std::path::PathBuf)> {
    let mut skip: Vec<String> = hidden.to_vec();
    skip.push(".git".into());
    // Outside a repository there may be no .gitignore that names them.
    if !root.ancestors().any(|a| a.join(".git").exists()) {
        skip.extend(["node_modules".into(), ".build".into()]);
    }
    let base = root.to_path_buf();
    WalkBuilder::new(root)
        .hidden(false)
        .require_git(false)
        .sort_by_file_name(|a, b| a.cmp(b))
        .filter_entry(move |e| e.depth() == 0 || !e.file_type().is_some_and(|t| t.is_dir()) || !e.file_name().to_str().is_some_and(|n| skip.iter().any(|s| s == n)))
        .build()
        .flatten()
        .filter(|e| e.file_type().is_some_and(|t| t.is_file()))
        .filter_map(move |e| Some((e.path().strip_prefix(&base).ok()?.to_str()?.replace('\\', "/"), e.into_path())))
}

fn files(root: &Path, hidden: &[String]) -> Value {
    let mut found: Vec<String> = walk(root, hidden).take(FILE_CAP + 1).map(|(path, _)| path).collect();
    let capped = found.len() > FILE_CAP;
    found.truncate(FILE_CAP);
    json!({ "files": found, "capped": capped })
}

/// What to look for. `regex` off takes the text letter for letter.
fn pattern(query: &str, regex: bool, case: bool) -> Result<Regex, String> {
    let text = if regex { query.to_string() } else { regex::escape(query) };
    RegexBuilder::new(&text).case_insensitive(!case).size_limit(1 << 20).build().map_err(|e| e.to_string())
}

/// Where it matches, in bytes. `word` wants no letter or digit right before or after.
fn matches(re: &Regex, line: &str, word: bool) -> Vec<(usize, usize)> {
    let part = |c: Option<char>| c.is_some_and(|c| c.is_alphanumeric() || c == '_');
    re.find_iter(line)
        .filter(|m| !m.is_empty() && !(word && (part(line[..m.start()].chars().next_back()) || part(line[m.end()..].chars().next()))))
        .map(|m| (m.start(), m.end()))
        .collect()
}

/// UTF-16 length: what the editor and the page count in.
fn units(s: &str) -> usize {
    s.encode_utf16().count()
}

/// Lines that match, at most one hit a line. `stop` is asked between files.
fn search(root: &Path, hidden: &[String], re: &Regex, word: bool, max: u64, stop: impl Fn() -> bool) -> Value {
    let (mut hits, mut capped) = (vec![], false);
    'files: for (path, full) in walk(root, hidden) {
        if stop() {
            break;
        }
        if fs::metadata(&full).map_or(true, |m| m.len() > max) {
            continue;
        }
        let Some(text) = fs::read(&full).ok().and_then(decode) else { continue };
        for (i, line) in text.split('\n').enumerate() {
            let line = line.trim_end_matches('\r');
            let found = matches(re, line, word);
            let Some(&(first, end)) = found.first() else { continue };
            if hits.len() == HIT_CAP {
                capped = true;
                break 'files;
            }
            // What the list shows: without the indentation, and near the first match on a very long line.
            let before = line[..first].chars().count();
            let lead = line.chars().take_while(|c| *c == ' ' || *c == '\t').count().min(before);
            let skip = if before - lead > 200 { before - 60 } else { lead };
            let from = line.char_indices().nth(skip).map_or(line.len(), |(at, _)| at);
            let shown: String = line[from..].chars().take(300).collect();
            let to = from + shown.len();
            let marks: Vec<[usize; 2]> = found
                .iter()
                .filter(|(a, _)| *a >= from && *a < to)
                .map(|&(a, b)| [units(&line[from..a]), units(&line[from..b.min(to)])])
                .collect();
            hits.push(json!({
                "path": path, "line": i + 1, "text": shown, "marks": marks,
                "column": units(&line[..first]), "length": units(&line[first..end]),
            }));
        }
    }
    json!({ "hits": hits, "capped": capped })
}

/// Kinds that run when opened. They are shown in File Explorer instead: a repository could hold anything.
const RUNS: &str = "exe bat cmd com ps1 psm1 psd1 ps1xml msi msp mst lnk vbs vbe js jse wsf wsh ws hta scr pif cpl msc jar reg inf \
    scf url appref-ms application gadget msix appx msixbundle appxbundle chm hlp settingcontent-ms library-ms search-ms diagcab \
    iso img vhd vhdx xll xlam docm dotm xlsm xltm pptm py pyw pyz pyzw rb pl sh command tool app workflow terminal pkg dmg";

fn runs(path: &Path) -> bool {
    // Windows drops dots and spaces at the end of a name.
    let name = path.file_name().map(|n| n.to_string_lossy().trim_end_matches(['.', ' ']).to_lowercase()).unwrap_or_default();
    let by_kind = name.rsplit_once('.').is_some_and(|(_, kind)| RUNS.split_whitespace().any(|k| k == kind));
    #[cfg(unix)]
    let by_mode = {
        use std::os::unix::fs::PermissionsExt;
        fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
    };
    #[cfg(not(unix))]
    let by_mode = false;
    by_kind || by_mode
}

/// Opens a file in the app that its kind belongs to.
fn open_default(full: std::path::PathBuf) -> Result<(), String> {
    // A link is judged by what it leads to as well.
    if runs(&full) || full.canonicalize().map_or(true, |real| runs(&real)) {
        return system::reveal(full);
    }
    #[cfg(windows)]
    let mut c = {
        use std::os::windows::process::CommandExt;
        let mut c = system::quiet("explorer.exe");
        c.raw_arg(format!("\"{}\"", full.display().to_string().replace('/', "\\"))); // a path can't hold a quote
        c
    };
    #[cfg(not(windows))]
    let mut c = { let mut c = system::quiet("open"); c.arg(&full); c };
    c.spawn().map(drop).map_err(|e| e.to_string())
}

/// Puts the file back as HEAD has it, in the index too.
fn revert(root: &Path, path: &str) -> Result<(), String> {
    below(root, path)?;
    system::output("git", &["-c", "core.fsmonitor=false", "--literal-pathspecs", "checkout", "HEAD", "--", path], root).map(drop)
}

// MARK: commands

#[tauri::command(async)]
pub fn code_list(store: State<crate::Shared>, project: String, dir: String, hidden: Vec<String>) -> Result<Vec<Value>, String> {
    list(&crate::folder_of(&store, &project)?, &dir, &hidden)
}

#[tauri::command(async)]
pub fn code_read(store: State<crate::Shared>, project: String, path: String, max: u64) -> Result<Value, String> {
    read(&crate::folder_of(&store, &project)?, &path, max)
}

#[tauri::command(async)]
pub fn code_stamps(store: State<crate::Shared>, project: String, paths: Vec<String>) -> Result<Vec<Option<String>>, String> {
    let root = crate::folder_of(&store, &project)?;
    Ok(paths.iter().map(|p| below(&root, p).ok().and_then(|p| stamp(&p))).collect())
}

#[tauri::command(async)]
pub fn code_save(app: tauri::AppHandle, store: State<crate::Shared>, project: String, path: String, text: String, base: Option<String>) -> Result<Value, String> {
    let said = save(&crate::folder_of(&store, &project)?, &path, &text, base.as_deref())?;
    if said["kind"] != "conflict" { crate::plugins::panels::saved(&app, &project, &path) }
    Ok(said)
}

#[tauri::command(async)]
pub fn code_create(store: State<crate::Shared>, project: String, path: String, folder: bool) -> Result<(), String> {
    create(&crate::folder_of(&store, &project)?, &path, folder)
}

#[tauri::command(async)]
pub fn code_rename(store: State<crate::Shared>, project: String, path: String, name: String) -> Result<String, String> {
    rename(&crate::folder_of(&store, &project)?, &path, &name)
}

/// The window has asked the owner before.
#[tauri::command(async)]
pub fn code_delete(store: State<crate::Shared>, project: String, path: String) -> Result<(), String> {
    system::trash(&below(&crate::folder_of(&store, &project)?, &path)?)
}

#[tauri::command(async)]
pub fn code_files(store: State<crate::Shared>, project: String, hidden: Vec<String>) -> Result<Value, String> {
    Ok(files(&crate::folder_of(&store, &project)?, &hidden))
}

/// A newer search makes the older one stop.
#[tauri::command(async)]
pub fn code_search(
    store: State<crate::Shared>, project: String, query: String, case: bool, word: bool, regex: bool, hidden: Vec<String>, max: u64,
) -> Result<Value, String> {
    static LATEST: AtomicU64 = AtomicU64::new(0);
    let mine = LATEST.fetch_add(1, Ordering::SeqCst) + 1;
    let root = crate::folder_of(&store, &project)?;
    let re = pattern(&query, regex, case)?;
    Ok(search(&root, &hidden, &re, word, max, || LATEST.load(Ordering::SeqCst) != mine))
}

#[tauri::command(async)]
pub fn code_open(store: State<crate::Shared>, project: String, path: String) -> Result<(), String> {
    open_default(below(&crate::folder_of(&store, &project)?, &path)?)
}

/// The window has asked the owner before.
#[tauri::command(async)]
pub fn code_revert(store: State<crate::Shared>, project: String, path: String) -> Result<(), String> {
    revert(&crate::folder_of(&store, &project)?, &path)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder() -> std::path::PathBuf {
        let root = crate::store::tests::home();
        fs::create_dir_all(&root).unwrap();
        root
    }

    #[test]
    fn keeps_line_endings_and_the_mark_and_refuses_a_stale_save() {
        let root = folder();
        fs::write(root.join("a.txt"), b"\xEF\xBB\xBFone\r\ntwo\r\n").unwrap();
        let got = read(&root, "a.txt", 100).unwrap();
        assert_eq!(got["text"], "one\r\ntwo\r\n");
        assert_eq!(save(&root, "a.txt", "one\r\nthree\r\n", got["text"].as_str()).unwrap()["kind"], "saved");
        assert_eq!(fs::read(root.join("a.txt")).unwrap(), b"\xEF\xBB\xBFone\r\nthree\r\n");
        assert_eq!(save(&root, "a.txt", "mine", got["text"].as_str()).unwrap()["kind"], "conflict");
        assert_eq!(fs::read(root.join("a.txt")).unwrap(), b"\xEF\xBB\xBFone\r\nthree\r\n");
        assert_eq!(read(&root, "a.txt", 3).unwrap()["kind"], "large");
        let mut p = fs::metadata(root.join("a.txt")).unwrap().permissions();
        p.set_readonly(true);
        fs::set_permissions(root.join("a.txt"), p.clone()).unwrap();
        assert!(save(&root, "a.txt", "no", None).is_err());
        #[allow(clippy::permissions_set_readonly_false)]
        p.set_readonly(false);
        fs::set_permissions(root.join("a.txt"), p).unwrap();
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(root.join("a.txt"), root.join("link")).unwrap();
            save(&root, "link", "through", None).unwrap();
            assert!(root.join("link").symlink_metadata().unwrap().is_symlink());
            assert!(fs::read(root.join("a.txt")).unwrap().ends_with(b"through"));
        }
        assert_eq!(fs::read_dir(&root).unwrap().filter(|e| e.as_ref().unwrap().file_name().to_string_lossy().ends_with(".tmp")).count(), 0);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn refuses_binary_and_the_outside_and_never_replaces() {
        let root = folder();
        fs::write(root.join("b.bin"), [1, 0, 2]).unwrap();
        fs::write(root.join("l.txt"), [0xE9]).unwrap();
        assert_eq!(read(&root, "b.bin", 100).unwrap()["kind"], "binary");
        assert_eq!(read(&root, "l.txt", 100).unwrap()["kind"], "binary");
        assert!(list(&root, "..", &[]).is_err() && read(&root, "../x", 100).is_err() && save(&root, "../x", "", None).is_err());
        assert!(create(&root, "../x", false).is_err() && below(&root, "").is_err() && below(&root, ".").is_err());
        create(&root, "d/e.txt", false).unwrap();
        assert!(create(&root, "d/e.txt", false).is_err() && rename(&root, "b.bin", "l.txt").is_err() && rename(&root, "b.bin", "../x").is_err());
        assert_eq!(rename(&root, "d/e.txt", "f.txt").unwrap(), "d/f.txt");
        let names: Vec<_> = list(&root, "", &["l.txt".into()]).unwrap().iter().map(|e| e["name"].as_str().unwrap().to_string()).collect();
        assert_eq!(names, ["d", "b.bin"]);
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn searches_what_git_would() {
        let root = folder();
        fs::write(root.join(".gitignore"), "out\n").unwrap();
        fs::create_dir_all(root.join("out")).unwrap();
        fs::write(root.join("out/x"), "Word").unwrap();
        fs::write(root.join("a.txt"), "no\r\n  é Word words\r\n").unwrap();
        let find = |q, regex, case, word| search(&root, &[], &pattern(q, regex, case).unwrap(), word, 100, || false)["hits"].clone();
        let hit = |case, word| find("word", false, case, word);
        assert_eq!(hit(false, false), json!([{ "path": "a.txt", "line": 2, "text": "é Word words", "marks": [[2, 6], [7, 11]], "column": 4, "length": 4 }]));
        assert_eq!(hit(false, true)[0]["marks"], json!([[2, 6]]));
        assert_eq!(hit(true, false)[0]["column"], 9);
        assert_eq!(find("W.rds", true, false, false)[0]["marks"], json!([[7, 12]]));
        assert_eq!(find("W.rds", false, false, false), json!([]));
        assert!(pattern("(", true, false).is_err() && pattern("a{1000}{1000}{1000}", true, false).is_err() && pattern("(", false, false).is_ok());
        for bad in ["x.exe", "X.BAT", "a.cmd.", "b.ps1 ", "c.lnk", "d.js"] { assert!(runs(Path::new(bad)), "{bad}"); }
        assert!(!runs(Path::new("notes.md")) && !runs(Path::new("exe")));
        assert_eq!(files(&root, &[])["files"], json!([".gitignore", "a.txt"]));
        let _ = fs::remove_dir_all(root);
    }
}
