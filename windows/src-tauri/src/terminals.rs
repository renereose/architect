//! Terminals of the projects. The daemon (daemon.rs) owns them, so they go on when the app is quit; this is the app's
//! side of its socket.

use crate::connect::{find_program, is_claudes_own, quiet};
use crate::daemon::{SIZE, SOCKET, TYPED, VERSION};
use crate::work::{ShellSettings, shell_settings};
use portable_pty::CommandBuilder;
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader, ErrorKind, Read, Write};
#[cfg(unix)]
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::mpsc::{Sender, channel};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};
#[cfg(windows)]
use uds_windows::UnixStream;

/// How much output may wait for the window to draw it. More waits in the daemon, which slows the program down.
const BEHIND: usize = 1024 * 1024;

pub struct Terminals {
    home: PathBuf,
    /// The program that runs the daemon, and its arguments.
    daemon: Vec<String>,
    /// Held while a daemon may have to be started, so that two terminals do not start two.
    starting: Mutex<()>,
    shown: Arc<Mutex<HashMap<String, Shown>>>,
}

/// A terminal the window shows.
struct Shown {
    /// Read by a thread of its own, so nothing the daemon does ever blocks the window.
    frames: Sender<(u8, Vec<u8>)>,
    flow: Arc<Flow>,
    /// The id of the window's channel for its output.
    output: u32,
}

#[derive(Default)]
struct Flow {
    now: Mutex<Behind>,
    changed: Condvar,
}

#[derive(Default)]
struct Behind {
    bytes: usize,
    /// The window tells what it has drawn. One that never does is not waited for.
    tells: bool,
    /// Shown by another connection by now.
    left: bool,
}

/// What a new terminal is and runs.
pub struct New<'a> {
    pub id: &'a str,
    pub project: &'a str,
    pub name: &'a str,
    pub task: Option<&'a str>,
    pub folder: &'a Path,
    /// A program and its arguments the shell starts before it is yours.
    pub run: Option<(&'a Path, &'a [String])>,
    pub size: (u16, u16),
}

/// The daemon's answer, and the connection after it.
type Answer = (Value, BufReader<UnixStream>);

/// The shell, and its arguments; with `run`, a program and its arguments it starts before it is yours.
fn shell(run: Option<(&Path, &[String])>, settings: &ShellSettings) -> CommandBuilder {
    if cfg!(windows) {
        // The owner's own shell may not know PowerShell's quoting, so what the app starts keeps to PowerShell.
        let own = if run.is_none() { settings.shell.clone() } else { None };
        let arguments = settings.args.clone().filter(|_| run.is_none()).unwrap_or(if own.is_none() { vec!["-NoLogo".into()] } else { vec![] });
        let program = own.map(PathBuf::from).or_else(|| find_program(&["pwsh.exe"])).unwrap_or("powershell.exe".into());
        let mut c = CommandBuilder::new(program);
        c.args(arguments);
        if let Some((program, arguments)) = run {
            let quote = |s: &str| format!("'{}'", s.replace('\'', "''"));
            let line: Vec<_> = arguments.iter().map(|a| quote(a)).collect();
            c.args(["-NoExit", "-Command", &format!("& {} {}", quote(&program.to_string_lossy()), line.join(" "))]);
        }
        c
    } else {
        let own = if run.is_none() { settings.shell.clone() } else { None };
        let program = own.or_else(|| std::env::var("SHELL").ok()).unwrap_or("/bin/sh".into());
        let mut c = CommandBuilder::new(&program);
        c.args(settings.args.clone().filter(|_| run.is_none()).unwrap_or(vec!["-l".into()]));
        if let Some((run, arguments)) = run {
            let quote = |s: &str| format!("'{}'", s.replace('\'', "'\\''"));
            let line: Vec<_> = arguments.iter().map(|a| quote(a)).collect();
            c.args(["-c", &format!("{} {}; exec {program} -l", quote(&run.to_string_lossy()), line.join(" "))]);
        }
        c
    }
}

fn is_slow(e: &io::Error) -> bool {
    matches!(e.kind(), ErrorKind::TimedOut | ErrorKind::WouldBlock)
}

impl Terminals {
    /// `daemon` is the command that runs the daemon for the data folder `home`.
    pub fn new(home: &Path, daemon: Vec<String>) -> Terminals {
        let home = std::path::absolute(home).unwrap_or(home.into());
        Terminals { home, daemon, starting: Mutex::default(), shown: Arc::default() }
    }

    /// `print` gets what the terminal prints, and nothing (no bytes) once another connection shows it instead; `ended`
    /// is called when its shell has ended. `output` is what the window calls it in `drew`.
    pub fn open(&self, new: New, output: u32, print: impl FnMut(&[u8]) + Send + 'static, ended: impl FnOnce() + Send + 'static) -> Result<(), String> {
        let (_, connection) = self.ask_started(&request(&new)?)?;
        self.follow(new.id, connection, output, print, ended)
    }

    /// Shows a terminal that runs already: `print` first gets the end of what it printed before.
    pub fn attach(
        &self, id: &str, (cols, rows): (u16, u16), output: u32, print: impl FnMut(&[u8]) + Send + 'static, ended: impl FnOnce() + Send + 'static,
    ) -> Result<(), String> {
        // The daemon ends the connection that showed it before, which must not look like the end of its shell.
        if let Some(before) = self.shown.lock().unwrap().remove(id) {
            before.flow.now.lock().unwrap().left = true;
            before.flow.changed.notify_all();
        }
        let answer = self.ask(&json!({ "version": VERSION, "op": "attach", "id": id, "cols": cols, "rows": rows }));
        let (answer, connection) = answer.map_err(|e| format!("Could not reach that terminal: {e}"))?;
        if let Some(error) = answer["error"].as_str() {
            return Err(error.into());
        }
        self.follow(id, connection, output, print, ended)
    }

    /// Those that run, also ones the window does not show: `[{id, project, name, task}]`, oldest first.
    pub fn list(&self) -> Result<Vec<Value>, String> {
        match self.ask(&json!({ "version": VERSION, "op": "list" })) {
            Ok((answer, _)) => Ok(crate::board::list(&answer, "terminals").to_vec()),
            Err(e) if is_slow(&e) => Err("The terminals do not answer.".into()),
            Err(_) => Ok(vec![]), // no daemon runs, so no terminals
        }
    }

    pub fn write(&self, id: &str, data: &str) {
        self.send(id, TYPED, data.into());
    }

    pub fn resize(&self, id: &str, cols: u16, rows: u16) {
        self.send(id, SIZE, [cols.to_be_bytes(), rows.to_be_bytes()].concat());
    }

    /// The window drew this many bytes it got as `output`.
    pub fn drew(&self, output: u32, bytes: usize) {
        if let Some(t) = self.shown.lock().unwrap().values().find(|t| t.output == output) {
            let mut now = t.flow.now.lock().unwrap();
            now.tells = true;
            now.bytes = now.bytes.saturating_sub(bytes);
            t.flow.changed.notify_all();
        }
    }

    /// Who showed these outputs is gone: the terminals go on without waiting for anyone to draw. Gives their ids.
    pub fn release(&self, outputs: &[u32]) -> Vec<String> {
        let all = self.shown.lock().unwrap();
        let gone = all.iter().filter(|(_, t)| outputs.contains(&t.output));
        gone.map(|(id, t)| {
            t.flow.now.lock().unwrap().left = true;
            t.flow.changed.notify_all();
            id.clone()
        })
        .collect()
    }

    pub fn is_shown(&self, id: &str) -> bool {
        self.shown.lock().unwrap().contains_key(id)
    }

    pub fn rename(&self, id: &str, name: &str) -> Result<(), String> {
        let answer = self.ask(&json!({ "version": VERSION, "op": "rename", "id": id, "name": name }));
        answer.map(drop).map_err(|e| format!("Could not rename that terminal: {e}"))
    }

    pub fn close(&self, id: &str) {
        let _ = self.ask(&json!({ "version": VERSION, "op": "close", "id": id })); // without a daemon it has ended
    }

    /// Ends all of them, and the daemon.
    pub fn stop(&self) {
        let _ = self.ask(&json!({ "version": VERSION, "op": "stop" }));
    }

    fn send(&self, id: &str, kind: u8, data: Vec<u8>) {
        if let Some(t) = self.shown.lock().unwrap().get(id) {
            let _ = t.frames.send((kind, data));
        }
    }

    /// Asks the daemon that runs. An error other than a slow answer means that there is none, or that it just ended.
    fn ask(&self, message: &Value) -> io::Result<Answer> {
        let stream = UnixStream::connect(self.home.join(SOCKET))?;
        stream.set_read_timeout(Some(Duration::from_secs(30)))?;
        (&stream).write_all(format!("{message}\n").as_bytes())?;
        let mut reader = BufReader::with_capacity(65536, stream);
        let mut line = String::new();
        reader.read_line(&mut line)?;
        Ok((serde_json::from_str(&line)?, reader))
    }

    /// Asks the daemon, and starts it first when none answers.
    fn ask_started(&self, message: &Value) -> Result<Answer, String> {
        let _one = self.starting.lock().unwrap();
        let fail = |e: io::Error| format!("The terminals could not be started: {e}");
        let start = Instant::now();
        let mut started: Option<JoinHandle<()>> = None;
        loop {
            match self.ask(message) {
                Ok((answer, connection)) => return answer["error"].as_str().map_or(Ok((answer.clone(), connection)), |e| Err(e.into())),
                Err(e) if is_slow(&e) || start.elapsed() > Duration::from_secs(20) => return Err(fail(e)),
                Err(_) => {}
            }
            // It ends at once while an older one is still ending.
            if started.as_ref().is_none_or(JoinHandle::is_finished) {
                started = Some(self.start().map_err(fail)?);
            }
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    /// Starts the daemon as a process that outlives the app. The thread ends when the daemon does.
    ///
    /// Windows: CREATE_NO_WINDOW rather than DETACHED_PROCESS. Both keep it off the console the app was started from
    /// and ConPTY works in both, but with no console at all every console program it might run would open a window.
    /// Not CREATE_NEW_PROCESS_GROUP: that turns Ctrl+C off, and the shells and all they start would inherit it.
    fn start(&self) -> io::Result<JoinHandle<()>> {
        let mut c = quiet(&self.daemon[0]);
        let log = File::create(self.home.join("daemon.log")).map_or(Stdio::null(), Stdio::from);
        c.args(&self.daemon[1..]).current_dir(&self.home).env("ARCHITECT_HOME", &self.home);
        c.stdin(Stdio::null()).stdout(Stdio::null()).stderr(log);
        #[cfg(windows)]
        let child = {
            use std::os::windows::process::CommandExt;
            keep_own_handles();
            // CREATE_BREAKAWAY_FROM_JOB: what started the app may end everything in its job. A job can refuse it.
            c.creation_flags(0x0800_0000 | 0x0100_0000).spawn().or_else(|_| c.creation_flags(0x0800_0000).spawn())
        };
        #[cfg(unix)]
        let child = c.spawn();
        let mut child = child?;
        Ok(std::thread::spawn(move || drop(child.wait())))
    }

    /// Passes a terminal's output on and takes its input, until it ends or another connection shows it.
    fn follow(
        &self, id: &str, mut connection: BufReader<UnixStream>, output: u32, mut print: impl FnMut(&[u8]) + Send + 'static,
        ended: impl FnOnce() + Send + 'static,
    ) -> Result<(), String> {
        let fail = |e: io::Error| format!("Could not show that terminal: {e}");
        // Can fail on a Mac when the shell has ended already; reading then tells.
        let _ = connection.get_ref().set_read_timeout(None);
        let mut stream = connection.get_ref().try_clone().map_err(fail)?;
        let (frames, waiting) = channel::<(u8, Vec<u8>)>();
        std::thread::spawn(move || {
            for (kind, data) in waiting {
                for part in data.chunks(1024 * 1024) {
                    let frame = [&[kind], &(part.len() as u32).to_be_bytes()[..], part].concat();
                    if stream.write_all(&frame).is_err() {
                        return;
                    }
                }
            }
        });
        let flow = Arc::new(Flow::default());
        let before = self.shown.lock().unwrap().insert(id.into(), Shown { frames, flow: flow.clone(), output });
        if let Some(before) = before {
            before.flow.now.lock().unwrap().left = true;
            before.flow.changed.notify_all();
        }
        let (shown, id) = (self.shown.clone(), id.to_string());
        std::thread::spawn(move || {
            let mut buffer = vec![0; 65536];
            while let Ok(n @ 1..) = connection.read(&mut buffer) {
                let mut now = flow.now.lock().unwrap();
                if now.left {
                    continue; // read to its end, for the daemon not to wait
                }
                now.bytes += n;
                drop(now);
                print(&buffer[..n]);
                let now = flow.now.lock().unwrap();
                drop(flow.changed.wait_while(now, |b| b.tells && !b.left && b.bytes > BEHIND));
            }
            if flow.now.lock().unwrap().left {
                print(&[]);
            }
            let mut all = shown.lock().unwrap();
            if all.get(&id).is_some_and(|t| Arc::ptr_eq(&t.flow, &flow)) {
                all.remove(&id);
                drop(all);
                ended();
            }
        });
        Ok(())
    }
}

/// The daemon runs what the app says, with the app's environment: its own is from when it was started.
fn request(new: &New) -> Result<Value, String> {
    if !new.folder.is_dir() {
        return Err(format!("{} is not there.", new.folder.display()));
    }
    let settings = shell_settings();
    let mut c = shell(new.run, &settings);
    for (key, _) in std::env::vars_os().filter(|(k, _)| is_claudes_own(&k.to_string_lossy())) {
        c.env_remove(key);
    }
    for (key, value) in &settings.env {
        c.env(key, value);
    }
    c.env("TERM", "xterm-256color");
    c.env("COLORTERM", "truecolor");
    c.env("TERM_PROGRAM", "Architect");
    c.env("ARCHITECT_TERMINAL_ID", new.id);
    let env: Map<_, _> = c.iter_full_env_as_str().filter(|(k, _)| !k.is_empty() && !k.starts_with('=')).map(|(k, v)| (k.into(), v.into())).collect();
    let argv: Vec<_> = c.get_argv().iter().map(|a| a.to_string_lossy()).collect();
    Ok(json!({
        "version": VERSION, "op": "open", "id": new.id, "project": new.project, "name": new.name, "task": new.task,
        "cwd": new.folder.to_string_lossy(), "argv": argv, "env": env, "cols": new.size.0, "rows": new.size.1,
    }))
}

/// Keeps the handles the app itself was started with, such as the pipes of a script, from the daemon: who reads them
/// would wait for the daemon to end. Rust gives a new process every handle that can be inherited, and makes no others.
#[cfg(windows)]
fn keep_own_handles() {
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetStdHandle(which: u32) -> *mut std::ffi::c_void;
        fn SetHandleInformation(handle: *mut std::ffi::c_void, mask: u32, flags: u32) -> i32;
    }
    for which in [-10i32, -11, -12] {
        unsafe { SetHandleInformation(GetStdHandle(which as u32), 1, 0) }; // HANDLE_FLAG_INHERIT; fails when there is none
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc::Receiver;

    const LONG: Duration = Duration::from_secs(60);

    /// An app on a data folder of its own. Leaves no daemon behind, also when a test fails.
    struct App(Terminals);

    impl App {
        fn new() -> App {
            let me = std::env::current_exe().unwrap().to_string_lossy().into_owned();
            let run = ["daemon::tests::as_daemon", "as-daemon", "--exact", "--ignored", "--nocapture"].map(String::from);
            App(Terminals::new(&crate::store::tests::home(), [vec![me], run.to_vec()].concat()))
        }

        fn new_terminal<'a>(&'a self, id: &'a str, run: Option<(&'a Path, &'a [String])>) -> New<'a> {
            New { id, project: "P", name: "Terminal", task: None, folder: &self.0.home, run, size: (100, 30) }
        }

        fn open(&self, id: &str, run: Option<(&Path, &[String])>) -> Screen<'_> {
            let (printed, seen, print, ended) = screen();
            self.0.open(self.new_terminal(id, run), id.as_bytes()[0].into(), print, ended).unwrap();
            Screen { app: self, id: id.into(), printed, ended: seen, all: String::new() }
        }

        fn attach(&self, id: &str, output: u32) -> Screen<'_> {
            let (printed, seen, print, ended) = screen();
            self.0.attach(id, (100, 30), output, print, ended).unwrap();
            Screen { app: self, id: id.into(), printed, ended: seen, all: String::new() }
        }

        fn names(&self) -> Vec<String> {
            self.0.list().unwrap().iter().map(|t| format!("{} {}", t["id"].as_str().unwrap(), t["name"].as_str().unwrap())).collect()
        }

        fn until(&self, what: &str, mut is: impl FnMut(&App) -> bool) {
            let start = Instant::now();
            while !is(self) {
                assert!(start.elapsed() < LONG, "{what}");
                std::thread::sleep(Duration::from_millis(100));
            }
        }

        fn runs(&self) -> bool {
            self.0.ask(&json!({ "version": VERSION, "op": "list" })).is_ok()
        }
    }

    impl Drop for App {
        fn drop(&mut self) {
            self.0.stop();
            let _ = std::fs::remove_dir_all(&self.0.home);
        }
    }

    type Bytes = Vec<u8>;
    fn screen() -> (Receiver<Bytes>, Receiver<()>, impl FnMut(&[u8]) + Send + 'static, impl FnOnce() + Send + 'static) {
        let ((send, printed), (end, ended)) = (channel::<Bytes>(), channel());
        (printed, ended, move |d: &[u8]| drop(send.send(d.to_vec())), move || end.send(()).unwrap_or(()))
    }

    struct Screen<'a> {
        app: &'a App,
        id: String,
        printed: Receiver<Bytes>,
        ended: Receiver<()>,
        all: String,
    }

    impl Screen<'_> {
        fn write(&self, data: &str) {
            self.app.0.write(&self.id, data);
        }

        fn until(&mut self, wanted: &str) {
            let start = Instant::now();
            while !self.all.contains(wanted) {
                assert!(start.elapsed() < LONG, "never printed {wanted}: {:?}", self.all);
                let Ok(data) = self.printed.recv_timeout(Duration::from_millis(500)) else { continue };
                let data = String::from_utf8_lossy(&data);
                if data.contains("\x1b[6n") {
                    self.write("\x1b[1;1R"); // ConPTY asks where the cursor is and waits, xterm.js answers
                }
                self.all += &data;
            }
        }

        fn has_ended(&self) {
            self.ended.recv_timeout(LONG).expect("its shell ends");
        }
    }

    /// A line for the shell that prints the terminal's id and 40 + n, which is not in the line itself.
    fn say(n: u32) -> String {
        if cfg!(windows) { format!("\"$env:ARCHITECT_TERMINAL_ID-$(40 + {n})\"\r") } else { format!("echo \"$ARCHITECT_TERMINAL_ID-$((40 + {n}))\"\r") }
    }

    #[test]
    fn starts_a_program_with_its_argument_unchanged() {
        let app = App::new();
        let said = "it's $HOME `x` & ARC-12";
        let mut t = app.open("T1", Some((Path::new(if cfg!(windows) { "Write-Output" } else { "echo" }), &[said.into()])));
        t.until(said);
    }

    #[test]
    fn survives_the_window() {
        let app = App::new();
        assert_eq!(app.0.list().unwrap().len(), 0);
        assert!(!app.runs(), "listing starts nothing");

        let (mut a, mut b) = (app.open("A", None), app.open("B", None));
        app.0.resize("A", 120, 40);
        a.write(&say(2));
        b.write(&say(3));
        a.until("A-42");
        b.until("B-43");
        app.0.rename("A", "build").unwrap();
        assert_eq!(app.names(), ["A build", "B Terminal"]);

        // The window goes, as when the app is quit, and the shell goes on.
        a.write(if cfg!(windows) { "Start-Sleep 2; " } else { "sleep 2; " });
        a.write(&say(4));
        std::thread::sleep(Duration::from_millis(500));
        app.0.shown.lock().unwrap().get("A").unwrap().flow.now.lock().unwrap().left = true;
        drop(app.0.shown.lock().unwrap().remove("A"));
        app.0.ask(&json!({ "version": VERSION, "op": "attach", "id": "A", "cols": 100, "rows": 30 })).unwrap(); // and is dropped
        std::thread::sleep(Duration::from_secs(3));

        let mut again = app.attach("A", 2);
        again.until("A-42");
        again.until("A-44");
        assert!(!again.all.contains("\x1b[6n"), "an old question is not asked again");
        again.write(&say(5));
        again.until("A-45");

        // Another window takes over; that does not end the terminal.
        let mut last = app.attach("A", 3);
        last.until("A-45");
        last.write(&say(6));
        last.until("A-46");
        assert!(again.ended.try_recv().is_err());
        assert!(app.0.attach("C", (80, 24), 4, |_| {}, || {}).is_err());

        app.0.close("A");
        last.has_ended();
        assert_eq!(app.names(), ["B Terminal"]);
        b.write(&say(7));
        b.until("B-47");
        b.write("exit\r");
        b.has_ended();
        app.until("the daemon ends without terminals", |a| {
            std::thread::sleep(Duration::from_secs(3)); // asking it keeps it running
            !a.runs()
        });
    }

    #[test]
    fn runs_one_daemon() {
        let app = App::new();
        drop(crate::daemon::tests::listen(&app.0.home)); // its file stays, as after a daemon that was killed
        let mut t = app.open("T1", None);
        t.write(&say(2));
        t.until("T1-42");
        app.0.start().unwrap().join().unwrap(); // a second one ends at once
        assert_eq!(app.names(), ["T1 Terminal"]);

        // A newer app keeps the terminals of this daemon, and has it end once it has none.
        let newer = json!({ "version": VERSION + 1, "op": "list" });
        assert_eq!(app.0.ask(&newer).unwrap().0["terminals"][0]["id"], "T1");
        app.0.stop();
        t.has_ended();
        app.until("stopping ends the daemon", |a| !a.runs());
        app.open("T2", None);
        app.0.close("T2");
        app.until("the shell ends", |a| a.0.list().unwrap().is_empty());
        assert!(app.0.ask(&newer).is_err());
    }

    #[test]
    fn waits_for_a_slow_window() {
        let app = App::new();
        let mut slow = app.open("S", None);
        slow.write(&say(2));
        slow.until("S-42");
        app.0.drew(b'S'.into(), 0);
        let print = if cfg!(windows) { "'x' * 4000000; " } else { "head -c 4000000 /dev/zero | tr '\\0' x; " };
        slow.write(&format!("{print}{}", say(3)));
        std::thread::sleep(Duration::from_secs(5));
        let got: usize = slow.printed.try_iter().map(|d| d.len()).sum();
        assert!(got < BEHIND + 200_000, "{got} bytes came without being drawn");
        let mut other = app.open("O", None);
        other.write(&say(4));
        other.until("O-44");
        app.0.drew(b'S'.into(), got);
        let (mut end, mut done) = (String::new(), false);
        app.until("the rest comes once it draws", |app| {
            for d in slow.printed.try_iter() {
                app.0.drew(b'S'.into(), d.len());
                end = end.split_off(end.len().saturating_sub(100)) + &String::from_utf8_lossy(&d);
                done |= end.contains("S-43");
            }
            done
        });
    }
}
