//! settings.json: the owner's settings by key, the same keys as the Mac app's (docs/SETTINGS.md).

use serde_json::{Map, Value};
use std::path::Path;

fn read(file: &Path) -> Result<Map<String, Value>, String> {
    match std::fs::read(file) {
        Ok(data) => serde_json::from_slice(&data).map_err(|e| format!("settings.json could not be read: {e}")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Map::new()),
        Err(e) => Err(format!("settings.json could not be read: {e}")),
    }
}

/// `null` removes the key. A file that can't be read is not written over.
fn set(file: &Path, key: &str, value: Value) -> Result<(), String> {
    let mut all = read(file)?;
    if value.is_null() { all.remove(key); } else { all.insert(key.into(), value); }
    let new = file.with_extension("json.new");
    std::fs::write(&new, serde_json::to_vec_pretty(&all).unwrap()).and_then(|_| std::fs::rename(&new, file)).map_err(|e| format!("settings.json could not be saved: {e}"))
}

#[tauri::command]
pub fn settings() -> Result<Map<String, Value>, String> {
    read(&crate::home().join("settings.json"))
}

#[tauri::command]
pub fn set_setting(key: String, value: Value) -> Result<(), String> {
    set(&crate::home().join("settings.json"), &key, value)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_what_it_cannot_read() {
        let folder = crate::store::tests::home();
        let file = folder.join("settings.json");
        set(&file, "a", 1.into()).unwrap();
        set(&file, "b", 2.into()).unwrap();
        set(&file, "a", Value::Null).unwrap();
        assert_eq!(serde_json::to_string(&read(&file).unwrap()).unwrap(), r#"{"b":2}"#);
        std::fs::write(&file, "{ broken").unwrap();
        assert!(set(&file, "a", 1.into()).is_err());
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "{ broken");
        let _ = std::fs::remove_dir_all(folder);
    }
}
