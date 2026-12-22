//! What the tabs share: running programs, the Recycle Bin, and opening things outside the app.
#![allow(dead_code)]

use std::path::{Path, PathBuf};

pub use crate::connect::{find_program, quiet};

/// Runs a program without a console window and gives what it printed, or its error text. Never through a shell.
pub fn output(program: &str, args: &[&str], folder: &Path) -> Result<String, String> {
    let name = if cfg!(windows) { format!("{program}.exe") } else { program.into() };
    let found = find_program(&[&name]).ok_or(format!("{program} is not installed."))?;
    let out = quiet(found).args(args).current_dir(folder).output().map_err(|e| format!("{program}: {e}"))?;
    if out.status.success() {
        return Ok(String::from_utf8_lossy(&out.stdout).into_owned());
    }
    let said = String::from_utf8_lossy(&out.stderr).trim().to_string();
    Err(if said.is_empty() { format!("{program} ended with {}", out.status) } else { said })
}

/// `path` (relative, forward slashes) in `root`, refused when it leads out of it, also through a link.
pub fn inside(root: &Path, path: &str) -> Result<PathBuf, String> {
    let refused = || format!("{path} is not in the project's folder.");
    let relative = Path::new(path);
    if !relative.components().all(|c| matches!(c, std::path::Component::Normal(_) | std::path::Component::CurDir)) {
        return Err(refused());
    }
    let full = root.join(relative);
    let real_root = root.canonicalize().map_err(|e| format!("{}: {e}", root.display()))?;
    // A new file is not there yet: then the nearest folder that is decides.
    let there = full.ancestors().find(|p| p.symlink_metadata().is_ok()).ok_or_else(refused)?;
    if there.canonicalize().map_err(|_| refused())?.starts_with(&real_root) { Ok(full) } else { Err(refused()) }
}

/// Moves it to the Recycle Bin.
pub fn trash(path: &Path) -> Result<(), String> {
    trash::delete(path).map_err(|e| format!("{} could not be moved to the Recycle Bin: {e}", path.display()))
}

/// Opens a web page in the default browser.
#[tauri::command(async)]
pub fn open_url(url: String) -> Result<(), String> {
    if !(url.starts_with("https://") || url.starts_with("http://")) || url.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(format!("{url} is not a web address."));
    }
    let mut c = if cfg!(windows) { quiet("rundll32.exe") } else { quiet("open") };
    if cfg!(windows) { c.arg("url.dll,FileProtocolHandler"); }
    c.arg(url).spawn().map(drop).map_err(|e| e.to_string())
}

/// Shows a file or folder in File Explorer.
#[tauri::command(async)]
pub fn reveal(path: PathBuf) -> Result<(), String> {
    if !path.exists() {
        return Err(format!("{} is not there.", path.display()));
    }
    #[cfg(windows)]
    let mut c = {
        use std::os::windows::process::CommandExt;
        let mut c = quiet("explorer.exe");
        c.raw_arg(format!("/select,\"{}\"", path.display().to_string().replace('/', "\\"))); // a path can't hold a quote
        c
    };
    #[cfg(not(windows))]
    let mut c = { let mut c = quiet("open"); c.arg("-R").arg(&path); c };
    c.spawn().map(drop).map_err(|e| e.to_string())
}

/// The folders in a folder, for choosing one from a Mac: Windows' own dialog would open on the PC's screen. Without a
/// path, the owner's home; the parent of a drive is "", which holds the drives.
#[tauri::command(async)]
pub fn folders(path: Option<String>) -> Result<serde_json::Value, String> {
    let path = path.unwrap_or_else(|| std::env::home_dir().unwrap_or_default().to_string_lossy().into_owned());
    if cfg!(windows) && path.is_empty() {
        let drives: Vec<String> = ('A'..='Z').map(|d| format!("{d}:\\")).filter(|d| Path::new(d).is_dir()).collect();
        return Ok(serde_json::json!({ "path": "", "parent": null, "folders": drives }));
    }
    let folder = Path::new(&path);
    if !folder.is_absolute() {
        return Err(format!("{path} is not a whole path, such as {}.", if cfg!(windows) { "C:\\Code" } else { "/Users/me/code" }));
    }
    let entries = std::fs::read_dir(folder).map_err(|e| format!("{path}: {e}"))?;
    let mut names: Vec<String> = entries.flatten().filter(|e| e.path().is_dir()).map(|e| e.file_name().to_string_lossy().into_owned()).collect();
    names.retain(|n| !n.starts_with(['.', '$']));
    names.sort_by_key(|n| n.to_lowercase());
    let parent = folder.parent().map(|p| p.to_string_lossy().into_owned()).or(cfg!(windows).then(String::new));
    Ok(serde_json::json!({ "path": path, "parent": parent, "folders": names }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stays_inside() {
        let root = crate::store::tests::home();
        std::fs::create_dir_all(root.join("a")).unwrap();
        for good in ["a", "a/new/file.txt", "./a", "a..b"] { assert!(inside(&root, good).is_ok(), "{good}"); }
        for bad in ["../x", "a/../../x", "/etc/passwd"] { assert!(inside(&root, bad).is_err(), "{bad}"); }
        #[cfg(windows)]
        for bad in ["C:\\x", "\\\\server\\x", "..\\x"] { assert!(inside(&root, bad).is_err(), "{bad}"); }
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink("/etc", root.join("out")).unwrap();
            assert!(inside(&root, "out/passwd").is_err());
        }
        assert!(open_url("file:///etc".into()).is_err() && open_url("https://a b".into()).is_err());
        let _ = std::fs::remove_dir_all(root);
    }
}
