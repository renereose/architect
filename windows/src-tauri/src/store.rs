//! Every project, kept in projects.json in the format of the Mac app (Sources/Architect/Core/Models.swift).
//! Projects stay JSON values, so keys this app does not know are written back as they were.

use crate::board::{self, list};
use serde_json::{Value, json};
use std::fs::{self, File, TryLockError};
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};

pub struct Store {
    file: PathBuf,
    projects: Vec<Value>,
    /// Where projects.json went when it could not be read.
    pub set_aside: Option<PathBuf>,
    /// Called after every change, while the store is held.
    pub on_change: Box<dyn Fn() + Send>,
    /// Held while the app runs: a second copy would save over the changes of the first.
    _lock: File,
}

impl Store {
    pub fn open(home: &Path) -> Result<Store, String> {
        let fail = |e: std::io::Error| format!("Could not open {}: {e}", home.display());
        fs::create_dir_all(home).map_err(fail)?;
        let lock = File::create(home.join("app.lock")).map_err(fail)?;
        lock.try_lock().map_err(|e| match e {
            TryLockError::WouldBlock => "Architect is already open.".to_string(),
            TryLockError::Error(e) => fail(e),
        })?;

        let file = home.join("projects.json");
        let (projects, set_aside) = match fs::read(&file) {
            Ok(data) => match parse(&data) {
                Some(mut projects) => {
                    projects.iter_mut().for_each(|p| board::record(p, None, "you")); // ids and history for an older file
                    (projects, None)
                }
                None => (vec![], Some(put_aside(&file).map_err(fail)?)),
            },
            Err(e) if e.kind() == ErrorKind::NotFound => (vec![], None),
            // It may be fine but locked or not permitted: starting empty would save over it.
            Err(e) => return Err(fail(e)),
        };
        Ok(Store { file, projects, set_aside, on_change: Box::new(|| {}), _lock: lock })
    }

    pub fn projects(&self) -> &[Value] {
        &self.projects
    }

    pub fn add_project(&mut self, path: &str) -> Result<String, String> {
        if let Some(p) = self.projects.iter().find(|p| p["path"] == path) {
            return Ok(p["id"].as_str().unwrap_or_default().to_string());
        }
        let folder = Path::new(path);
        if !folder.is_dir() {
            return Err(format!("{path} is not a folder."));
        }
        // The root of a drive has no name of its own.
        let name = folder.file_name().map_or(path.into(), |n| n.to_string_lossy());
        let id = board::new_id();
        let mut project = json!({ "id": id, "name": name, "path": path, "tasks": [], "decisions": [] });
        board::record(&mut project, None, "you");
        self.change(|all| all.push(project))?;
        Ok(id)
    }

    pub fn rename_project(&mut self, id: &str, name: &str) -> Result<(), String> {
        let name = name.trim();
        if name.is_empty() {
            return Err("A project needs a name.".into());
        }
        let i = self.index(id)?;
        self.change(|all| all[i]["name"] = name.into())
    }

    /// Up (-1) or down (1) in the sidebar; nothing happens at either end.
    pub fn move_project(&mut self, id: &str, step: isize) -> Result<(), String> {
        let i = self.index(id)?;
        match i.checked_add_signed(step) {
            Some(to) if to < self.projects.len() => self.change(|all| all.swap(i, to)),
            _ => Ok(()),
        }
    }

    /// Its folder is not touched.
    pub fn remove_project(&mut self, id: &str) -> Result<(), String> {
        let i = self.index(id)?;
        self.change(|all| {
            all.remove(i);
        })
    }

    /// Changes one project as `who`, for the activity of its tasks. Nothing is kept when `f` fails.
    pub fn edit<T>(&mut self, id: &str, who: &str, f: impl FnOnce(&mut Value) -> Result<T, String>) -> Result<T, String> {
        let i = self.index(id)?;
        let mut project = self.projects[i].clone();
        let out = f(&mut project)?;
        board::record(&mut project, Some(&self.projects[i]), who);
        if project != self.projects[i] {
            self.change(|all| all[i] = project)?;
        }
        Ok(out)
    }

    /// Keeps a project as it is given: a paired Mac has numbered its tasks and written their activity itself.
    pub fn put(&mut self, project: Value) -> Result<(), String> {
        let i = self.index(project["id"].as_str().unwrap_or_default())?;
        if project == self.projects[i] { Ok(()) } else { self.change(|all| all[i] = project) }
    }

    /// Puts the projects in the order of these ids; others come last.
    pub fn order(&mut self, ids: &[String]) -> Result<(), String> {
        self.change(|all| all.sort_by_key(|p| ids.iter().position(|id| p["id"] == id.as_str()).unwrap_or(usize::MAX)))
    }

    pub fn project(&self, id: &str) -> Result<&Value, String> {
        self.index(id).map(|i| &self.projects[i])
    }

    fn index(&self, id: &str) -> Result<usize, String> {
        self.projects.iter().position(|p| p["id"] == id).ok_or("That project is gone.".into())
    }

    /// Keeps a change only once it is saved, so the window never shows what is not on disk.
    fn change(&mut self, f: impl FnOnce(&mut Vec<Value>)) -> Result<(), String> {
        let mut next = self.projects.clone();
        f(&mut next);
        serde_json::to_vec_pretty(&next).map_err(Into::into).and_then(|data| write(&self.file, &data)).map_err(|e: std::io::Error| format!("Could not save {}: {e}", self.file.display()))?;
        self.projects = next;
        (self.on_change)();
        Ok(())
    }
}

/// None unless it is a list of projects.
fn parse(data: &[u8]) -> Option<Vec<Value>> {
    let projects: Vec<Value> = serde_json::from_slice(data).ok()?;
    let valid = |p: &Value| {
        ["id", "name", "path"].iter().all(|k| p[k].is_string())
            && ["tasks", "decisions"].iter().all(|k| p[k].is_array())
            && list(p, "tasks").iter().all(|t| t["title"].is_string())
    };
    projects.iter().all(valid).then_some(projects)
}

/// Written next to the file and then renamed over it, so a crash leaves the old file or the new one.
pub fn write(file: &Path, data: &[u8]) -> std::io::Result<()> {
    let new = file.with_extension("json.new");
    let mut f = File::create(&new)?;
    f.write_all(data)?;
    f.sync_all()?;
    drop(f);
    fs::rename(new, file)
}

/// Moves a file that can't be read out of the way, never onto one that was put aside earlier.
fn put_aside(file: &Path) -> std::io::Result<PathBuf> {
    let mut to = file.with_extension("json.broken");
    let mut n = 2;
    while to.exists() {
        to = file.with_extension(format!("json.broken-{n}"));
        n += 1;
    }
    fs::rename(file, &to)?;
    Ok(to)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// Short, because the path of a socket in it may have only 104 bytes on a Mac.
    pub fn home() -> PathBuf {
        let dir = std::env::temp_dir().join(format!("arc-{}", &board::new_id()[..8]));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn keeps_what_it_does_not_know() {
        let home = home();
        let file = home.join("projects.json");
        // As the Mac app writes it, plus keys from a newer version.
        let old = json!([{
            "id": "A", "name": "One", "path": "/one", "decisions": [], "cycles": [{ "id": "C", "name": "Wave 1" }], "newer": { "x": 1 },
            "key": "ONE", "lastNumber": 2, "tasks": [{
                "id": "T", "title": "Ünïcode", "status": "ready", "number": 2, "createdAt": "2026-12-22T10:00:00Z", "newer": [true, null],
                "activity": [{ "date": "2026-12-22T10:00:00Z", "who": "you", "what": "created" }],
            }],
        }]);
        fs::write(&file, old.to_string()).unwrap();
        Store::open(&home).unwrap().rename_project("A", " Two ").unwrap();

        let mut expected = old;
        expected[0]["name"] = "Two".into();
        let saved: Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
        assert_eq!(saved, expected);
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn reads_an_old_file_with_only_titles() {
        let home = home();
        fs::write(home.join("projects.json"), r#"[{"id":"A","name":"One","path":"/one","decisions":[],"tasks":[{"title":"Old"}]}]"#).unwrap();
        let mut s = Store::open(&home).unwrap();
        let task = &s.project("A").unwrap()["tasks"][0];
        assert_eq!((&task["status"], &task["number"]), (&json!("ready"), &json!(1)));
        let before = fs::read(home.join("projects.json")).unwrap();
        assert!(s.edit("A", "you", |p| { p["name"] = "Lost".into(); Err::<(), _>("no".into()) }).is_err());
        assert_eq!(s.project("A").unwrap()["name"], "One");
        assert_eq!(fs::read(home.join("projects.json")).unwrap(), before, "a change that fails is not saved");
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn adds_moves_and_removes() {
        let home = home();
        let (a, b) = (home.join("a"), home.join("b"));
        fs::create_dir_all(&a).unwrap();
        fs::create_dir_all(&b).unwrap();
        let mut s = Store::open(&home).unwrap();
        let first = s.add_project(a.to_str().unwrap()).unwrap();
        let second = s.add_project(b.to_str().unwrap()).unwrap();
        assert_eq!(s.add_project(a.to_str().unwrap()).unwrap(), first, "the same folder is one project");
        assert!(s.add_project(home.join("missing").to_str().unwrap()).is_err());
        assert!(s.rename_project(&first, "  ").is_err());

        s.move_project(&second, 1).unwrap(); // already last
        s.move_project(&second, -1).unwrap();
        assert_eq!(s.projects()[0]["id"], second.as_str());
        s.remove_project(&second).unwrap();
        assert!(s.remove_project(&second).is_err());
        assert!(b.is_dir(), "the folder stays");

        drop(s);
        let s = Store::open(&home).unwrap();
        assert_eq!(s.projects().len(), 1);
        assert_eq!(s.projects()[0]["name"], "a");
        drop(s);
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn puts_a_damaged_file_aside() {
        let home = home();
        for (text, name) in [("[{\"id\":", "projects.json.broken"), ("[{\"id\": 1}]", "projects.json.broken-2")] {
            fs::write(home.join("projects.json"), text).unwrap();
            let s = Store::open(&home).unwrap();
            assert_eq!(s.set_aside, Some(home.join(name)));
            assert_eq!(fs::read_to_string(home.join(name)).unwrap(), text);
            assert!(s.projects().is_empty());
        }
        fs::remove_dir_all(home).unwrap();
    }

    #[test]
    fn opens_once() {
        let home = home();
        let first = Store::open(&home).unwrap();
        assert_eq!(Store::open(&home).err().unwrap(), "Architect is already open.");
        drop(first);
        assert!(Store::open(&home).is_ok());
        fs::remove_dir_all(home).unwrap();
    }
}
