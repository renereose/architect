//! Terminals of the projects, on ConPTY. They end with the app: ponytail, the Mac app keeps them in a daemon.

use crate::connect::{find_program, is_claudes_own};
use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::Path;
use std::sync::mpsc::{Sender, channel};
use std::sync::{Arc, Mutex};

struct Terminal {
    /// Read by a thread of its own, so a program that does not read its input never blocks the window.
    input: Sender<Vec<u8>>,
    master: Box<dyn MasterPty + Send>,
    killer: Box<dyn ChildKiller + Send + Sync>,
}

#[derive(Clone, Default)]
pub struct Terminals(Arc<Mutex<HashMap<String, Terminal>>>);

fn size(cols: u16, rows: u16) -> PtySize {
    PtySize { cols: cols.max(2), rows: rows.max(2), pixel_width: 0, pixel_height: 0 }
}

/// The shell, and its arguments; with `run`, a program and one argument it starts before it is yours.
fn shell(run: Option<(&Path, &str)>) -> CommandBuilder {
    if cfg!(windows) {
        let program = find_program(&["pwsh.exe"]).unwrap_or("powershell.exe".into());
        let mut c = CommandBuilder::new(program);
        c.arg("-NoLogo");
        if let Some((program, argument)) = run {
            let quote = |s: &str| format!("'{}'", s.replace('\'', "''"));
            c.args(["-NoExit", "-Command", &format!("& {} {}", quote(&program.to_string_lossy()), quote(argument))]);
        }
        c
    } else {
        let program = std::env::var("SHELL").unwrap_or("/bin/sh".into());
        let mut c = CommandBuilder::new(&program);
        c.arg("-l");
        if let Some((run, argument)) = run {
            let quote = |s: &str| format!("'{}'", s.replace('\'', "'\\''"));
            c.args(["-c", &format!("{} {}; exec {program} -l", quote(&run.to_string_lossy()), quote(argument))]);
        }
        c
    }
}

impl Terminals {
    /// `output` gets what the terminal prints, `ended` is called when its shell has ended.
    pub fn open(
        &self, id: &str, folder: &Path, run: Option<(&Path, &str)>, (cols, rows): (u16, u16),
        mut output: impl FnMut(&[u8]) + Send + 'static, ended: impl FnOnce() + Send + 'static,
    ) -> Result<(), String> {
        if !folder.is_dir() {
            return Err(format!("{} is not there.", folder.display()));
        }
        let mut c = shell(run);
        c.cwd(folder);
        for (key, _) in std::env::vars_os().filter(|(k, _)| is_claudes_own(&k.to_string_lossy())) {
            c.env_remove(key);
        }
        c.env("TERM", "xterm-256color");
        c.env("COLORTERM", "truecolor");
        c.env("TERM_PROGRAM", "Architect");
        c.env("ARCHITECT_TERMINAL_ID", id);

        let fail = |e| format!("Could not open a terminal: {e}");
        let pair = native_pty_system().openpty(size(cols, rows)).map_err(fail)?;
        let mut reader = pair.master.try_clone_reader().map_err(fail)?;
        let mut writer = pair.master.take_writer().map_err(fail)?;
        let mut child = pair.slave.spawn_command(c).map_err(fail)?;
        drop(pair.slave);

        let (input, typed) = channel::<Vec<u8>>();
        std::thread::spawn(move || {
            for data in typed {
                if writer.write_all(&data).and_then(|_| writer.flush()).is_err() {
                    return;
                }
            }
        });
        // ponytail: nothing slows down a program that prints faster than the window draws; pause reading if it matters
        std::thread::spawn(move || {
            let mut buffer = [0; 65536];
            while let Ok(n @ 1..) = reader.read(&mut buffer) {
                output(&buffer[..n]);
            }
        });
        self.0.lock().unwrap().insert(id.into(), Terminal { input, master: pair.master, killer: child.clone_killer() });
        let (all, id) = (self.0.clone(), id.to_string());
        std::thread::spawn(move || {
            let _ = child.wait();
            let gone = all.lock().unwrap().remove(&id);
            drop(gone); // closes the console, and with it what the shell left running
            ended();
        });
        Ok(())
    }

    pub fn write(&self, id: &str, data: &str) {
        if let Some(t) = self.0.lock().unwrap().get(id) {
            let _ = t.input.send(data.into());
        }
    }

    pub fn resize(&self, id: &str, cols: u16, rows: u16) {
        if let Some(t) = self.0.lock().unwrap().get(id) {
            let _ = t.master.resize(size(cols, rows));
        }
    }

    pub fn close(&self, id: &str) {
        if let Some(t) = self.0.lock().unwrap().get_mut(id) {
            let _ = t.killer.kill();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    /// Opens a terminal, types `typed`, and waits until it printed `wanted`.
    fn talk(run: Option<(&Path, &str)>, typed: &str, wanted: &str) {
        let terminals = Terminals::default();
        let folder = crate::store::tests::home();
        let (send, printed) = channel();
        let (end, ended) = channel();
        terminals.open("T1", &folder, run, (100, 30), move |d| drop(send.send(d.to_vec())), move || end.send(()).unwrap_or(())).unwrap();
        terminals.resize("T1", 120, 40);
        terminals.write("T1", typed);
        let (mut all, start) = (String::new(), Instant::now());
        while !all.contains(wanted) {
            assert!(start.elapsed() < Duration::from_secs(40), "never printed {wanted}: {all:?}");
            let Ok(data) = printed.recv_timeout(Duration::from_millis(500)) else { continue };
            let data = String::from_utf8_lossy(&data);
            if data.contains("\x1b[6n") {
                terminals.write("T1", "\x1b[1;1R"); // ConPTY asks where the cursor is and waits, xterm.js answers
            }
            all += &data;
        }
        terminals.close("T1");
        ended.recv_timeout(Duration::from_secs(10)).expect("closing ends the shell");
        assert!(terminals.0.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(folder);
    }

    #[test]
    fn runs_a_shell() {
        let typed = if cfg!(windows) { "\"$env:ARCHITECT_TERMINAL_ID-$(40 + 2)\"\r" } else { "echo \"$ARCHITECT_TERMINAL_ID-$((40 + 2))\"\r" };
        talk(None, typed, "T1-42");
    }

    #[test]
    fn starts_a_program_with_its_argument_unchanged() {
        let said = "it's $HOME `x` & ARC-12";
        let (program, argument) = if cfg!(windows) { ("Write-Output", said) } else { ("echo", said) };
        talk(Some((Path::new(program), argument)), "", said);
    }
}
