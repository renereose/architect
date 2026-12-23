//! `architect --daemon`: a process in the background that owns the terminals, so they go on when the app is quit.
//! The app starts it when it needs one (terminals.rs); it ends by itself when it has no terminal and no caller.
//!
//! It listens on daemon.sock in the data folder. A connection starts with one line of JSON from the app, and the
//! daemon answers with one line of JSON, `{"version":1}` with more in it, or `{"version":1,"error":"…"}`:
//!
//!   {"version":1,"op":"list"}                          answer: "terminals": [{"id","project","name","task","cwd"}], oldest first
//!     ("cwd", where it was opened, is missing from an older daemon)
//!   {"version":1,"op":"rename","id":"…","name":"…"}
//!   {"version":1,"op":"close","id":"…"}                ends the shell
//!   {"version":1,"op":"stop"}                          ends every terminal, and then the daemon
//!   {"version":1,"op":"open","id","project","name","task","cwd","argv":["…"],"env":{"K":"V"},"cols","rows"}
//!   {"version":1,"op":"attach","id":"…","cols","rows"}
//!
//! After the answer to "open" and "attach" the connection belongs to that terminal:
//!   daemon to app: its output as it is, for "attach" after what it printed before. It ends when the shell has ended,
//!     or when another connection attaches: a terminal has one at a time.
//!   app to daemon: frames of a type (1 byte), a length (4 bytes, big-endian) and that many bytes.
//!     0 is typed input, 1 is a new size: columns and rows, 2 bytes each, big-endian.
//!
//! No answer means that the daemon was just ending: the app starts another one. `version` is that of the app. A daemon
//! older than the app ends when it has no terminals, for the app to start its own; with terminals it goes on serving.
//! So requests may get new keys and new ops may be added, but what is here must keep its meaning.

use crate::board::{list, text};
use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::Shutdown;
#[cfg(unix)]
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::mpsc::{Sender, channel};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;
#[cfg(windows)]
use uds_windows::{UnixListener, UnixStream};

pub const SOCKET: &str = "daemon.sock";
pub const VERSION: u64 = 1;
pub const TYPED: u8 = 0;
pub const SIZE: u8 = 1;
const MAX_BYTES: u64 = 4_000_000;
/// How long it stays without a terminal and a caller.
const IDLE: Duration = Duration::from_secs(if cfg!(test) { 1 } else { 10 });
/// How much of a terminal's output is kept for the next window, at least; half as much more before it is cut.
const KEPT: usize = 256 * 1024;

#[derive(Default)]
struct Daemon {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
struct State {
    terminals: Vec<Arc<Terminal>>,
    callers: usize,
    /// Nobody is answered any more.
    closing: bool,
    over: bool,
}

struct Terminal {
    id: String,
    project: String,
    task: Value,
    cwd: String,
    name: Mutex<String>,
    /// Read by a thread of its own, so a program that does not read its input holds up nothing else.
    input: Sender<Vec<u8>>,
    /// None once the shell has ended.
    master: Mutex<Option<Box<dyn MasterPty + Send>>>,
    killer: Mutex<Box<dyn ChildKiller + Send + Sync>>,
    screen: Mutex<Screen>,
}

/// The connection that shows a terminal.
struct Window {
    stream: Arc<UnixStream>,
    /// Held while writing, so live output waits for the earlier output. Never taken by whoever holds the screen.
    writing: Mutex<()>,
}

#[derive(Default)]
struct Screen {
    /// The end of the output. Never starts inside an escape sequence or a character.
    kept: Vec<u8>,
    /// Terminal modes set or reset in what was cut off, such as bracketed paste: programs set them only once.
    modes: BTreeMap<u16, bool>,
    window: Option<Arc<Window>>,
    ended: bool,
}

/// Serves until it is not needed any more. Returns at once when another daemon runs.
pub fn run(home: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        unsafe extern "C" {
            safe fn setsid() -> i32;
        }
        setsid(); // so it does not end with the terminal the app was started from
    }
    let lock = File::create(home.join("daemon.lock"))?;
    if lock.try_lock().is_err() {
        return Ok(());
    }
    let path = home.join(SOCKET);
    let _ = std::fs::remove_file(&path); // left by one that was killed: the lock says that none is running
    let listener = UnixListener::bind(&path)?;
    #[cfg(unix)] // whoever can connect gets a shell; on Windows only the owner's account can get into the folder
    std::fs::set_permissions(&path, std::os::unix::fs::PermissionsExt::from_mode(0o600))?;

    let daemon = Arc::new(Daemon::default());
    let serving = daemon.clone();
    std::thread::spawn(move || {
        loop {
            let Ok((stream, _)) = listener.accept() else {
                std::thread::sleep(Duration::from_millis(100)); // do not spin when out of handles
                continue;
            };
            let call = Call::new(&serving);
            std::thread::spawn(move || call.0.serve(stream));
        }
    });

    let mut state = daemon.state.lock().unwrap();
    while !state.over {
        if state.is_needed() {
            state = daemon.changed.wait(state).unwrap();
            continue;
        }
        let (next, waited) = daemon.changed.wait_timeout_while(state, IDLE, |s| !s.over && !s.is_needed()).unwrap();
        state = next;
        if waited.timed_out() {
            state.closing = true;
            break;
        }
    }
    let _ = std::fs::remove_file(path);
    Ok(())
}

/// Counts a caller for as long as it is served.
struct Call(Arc<Daemon>);

impl Call {
    fn new(daemon: &Arc<Daemon>) -> Call {
        daemon.state.lock().unwrap().callers += 1;
        daemon.changed.notify_all();
        Call(daemon.clone())
    }
}

impl Drop for Call {
    fn drop(&mut self) {
        self.0.state.lock().unwrap().callers -= 1;
        self.0.changed.notify_all();
    }
}

impl State {
    fn is_needed(&self) -> bool {
        self.callers > 0 || !self.terminals.is_empty()
    }
}

impl Daemon {
    fn serve(self: &Arc<Self>, stream: UnixStream) -> Option<()> {
        let stream = Arc::new(stream);
        stream.set_read_timeout(Some(Duration::from_secs(10))).ok()?; // a caller that stalls is dropped
        let mut reader = BufReader::new(&*stream);
        let mut line = vec![];
        (&mut reader).take(MAX_BYTES).read_until(b'\n', &mut line).ok()?;
        let m: Value = serde_json::from_slice(&line).ok()?;
        {
            let mut s = self.state.lock().unwrap();
            if s.terminals.is_empty() && m["version"].as_u64()? > VERSION {
                (s.closing, s.over) = (true, true);
                self.changed.notify_all();
            }
            if s.closing {
                return None;
            }
        }
        let answer = |mut a: Value| {
            a["version"] = VERSION.into();
            (&*stream).write_all(format!("{a}\n").as_bytes()).ok()
        };
        let id = text(&m, "id");
        let found = || self.state.lock().unwrap().terminals.iter().find(|t| t.id == id).cloned();
        let number = |key: &str| m[key].as_u64().and_then(|n| n.try_into().ok()).unwrap_or(0);
        let (cols, rows) = (number("cols"), number("rows"));

        let (terminal, window) = match text(&m, "op") {
            "list" => {
                let all = self.state.lock().unwrap().terminals.clone();
                let say = |t: &Arc<Terminal>| json!({ "id": t.id, "project": t.project, "name": *t.name.lock().unwrap(), "task": t.task, "cwd": t.cwd });
                return answer(json!({ "terminals": all.iter().map(say).collect::<Vec<_>>() }));
            }
            "rename" => {
                if let Some(t) = found() {
                    *t.name.lock().unwrap() = text(&m, "name").into();
                }
                return answer(json!({}));
            }
            "close" => {
                if let Some(t) = found() {
                    t.close();
                }
                return answer(json!({}));
            }
            "stop" => {
                let mut s = self.state.lock().unwrap();
                s.closing = true;
                s.terminals.iter().for_each(|t| t.close());
                // What does not end by then loses its terminal with the daemon.
                drop(self.changed.wait_timeout_while(s, Duration::from_secs(3), |s| !s.terminals.is_empty()));
                answer(json!({}));
                self.state.lock().unwrap().over = true;
                self.changed.notify_all();
                return None;
            }
            "open" => match self.open(&m, size(cols, rows)) {
                Err(e) => return answer(json!({ "error": format!("Could not open a terminal: {e}") })),
                Ok((t, read)) => {
                    answer(json!({}));
                    // Shown before anything is read: ConPTY first asks where the cursor is, and waits for the answer.
                    let window = t.show(&stream, false);
                    read();
                    (t, window)
                }
            },
            "attach" => {
                let Some(t) = found() else { return answer(json!({ "error": "That terminal has ended." })) };
                answer(json!({}));
                let window = t.show(&stream, true);
                // Full-screen programs draw again when the size changes, also for a window of the same size. ConPTY
                // keeps a screen of its own that a row more or less could shift, so there only a real change counts.
                if cfg!(unix) {
                    t.resize(cols, rows.saturating_add(1));
                }
                t.resize(cols, rows);
                (t, window)
            }
            op => return answer(json!({ "error": format!("This terminal daemon does not know \"{op}\".") })),
        };

        let _ = stream.set_read_timeout(None);
        let mut head = [0; 5];
        while reader.read_exact(&mut head).is_ok() {
            let length = u32::from_be_bytes([head[1], head[2], head[3], head[4]]);
            let mut data = vec![0; length as usize];
            if u64::from(length) > MAX_BYTES || reader.read_exact(&mut data).is_err() {
                break;
            }
            match (head[0], &data[..]) {
                (TYPED, _) => drop(terminal.input.send(data)),
                (SIZE, &[a, b, c, d]) => terminal.resize(u16::from_be_bytes([a, b]), u16::from_be_bytes([c, d])),
                _ => {}
            }
        }
        terminal.forget(&window);
        Some(())
    }

    /// Starts the shell. Its output is read once the function that comes with it is called.
    fn open(self: &Arc<Self>, m: &Value, size: PtySize) -> Result<(Arc<Terminal>, impl FnOnce() + use<>), Box<dyn std::error::Error + Send + Sync>> {
        let mut c = CommandBuilder::from_argv(list(m, "argv").iter().filter_map(Value::as_str).map(Into::into).collect());
        c.env_clear(); // the daemon's own is that of the app that started it, maybe days ago
        for (key, value) in m["env"].as_object().into_iter().flatten() {
            c.env(key, value.as_str().unwrap_or_default());
        }
        c.cwd(text(m, "cwd"));
        let pair = native_pty_system().openpty(size)?;
        let mut reader = pair.master.try_clone_reader()?;
        let mut writer = pair.master.take_writer()?;
        let mut child = pair.slave.spawn_command(c)?;
        drop(pair.slave);

        let (input, typed) = channel::<Vec<u8>>();
        let terminal = Arc::new(Terminal {
            id: text(m, "id").into(), project: text(m, "project").into(), task: m["task"].clone(), cwd: text(m, "cwd").into(),
            name: Mutex::new(text(m, "name").into()), input, master: Mutex::new(Some(pair.master)),
            killer: Mutex::new(child.clone_killer()), screen: Mutex::default(),
        });
        self.state.lock().unwrap().terminals.push(terminal.clone());
        std::thread::spawn(move || {
            for data in typed {
                if writer.write_all(&data).and_then(|_| writer.flush()).is_err() {
                    return;
                }
            }
        });

        let (daemon, t) = (self.clone(), terminal.clone());
        let read = move || {
            let (done, all_read) = channel::<()>();
            let printing = t.clone();
            std::thread::spawn(move || {
                let mut buffer = [0; 65536];
                while let Ok(n @ 1..) = reader.read(&mut buffer) {
                    printing.printed(&buffer[..n]);
                }
                drop(done);
            });
            std::thread::spawn(move || {
                let _ = child.wait();
                let master = t.master.lock().unwrap().take();
                drop(master); // closes the console, and with it what the shell left running
                let _ = all_read.recv_timeout(Duration::from_secs(2));
                daemon.state.lock().unwrap().terminals.retain(|o| !Arc::ptr_eq(o, &t));
                daemon.changed.notify_all();
                t.end();
            });
        };
        Ok((terminal, read))
    }
}

fn size(cols: u16, rows: u16) -> PtySize {
    PtySize { cols: cols.max(2), rows: rows.max(2), pixel_width: 0, pixel_height: 0 }
}

impl Terminal {
    /// Keeps output and passes it on. A window that is slow to take it slows the program down, so nothing piles up.
    fn printed(&self, data: &[u8]) {
        let window = {
            let mut s = self.screen.lock().unwrap();
            s.push(data);
            s.window.clone()
        };
        let Some(window) = window else { return };
        let writing = window.writing.lock().unwrap();
        let sent = (&*window.stream).write_all(data);
        drop(writing);
        if sent.is_err() {
            self.forget(&window);
        }
    }

    /// Shows it on this connection from now on, and `again` what it printed before. The one that did until now ends.
    fn show(&self, stream: &Arc<UnixStream>, again: bool) -> Arc<Window> {
        let window = Arc::new(Window { stream: stream.clone(), writing: Mutex::new(()) });
        let writing = window.writing.lock().unwrap();
        let (before, earlier, ended) = {
            let mut s = self.screen.lock().unwrap();
            (s.window.replace(window.clone()), if again { s.earlier() } else { vec![] }, s.ended)
        };
        if let Some(before) = before {
            let _ = before.stream.shutdown(Shutdown::Write);
        }
        let _ = (&**stream).write_all(&earlier);
        if ended {
            let _ = stream.shutdown(Shutdown::Write);
        }
        drop(writing);
        window
    }

    fn forget(&self, window: &Arc<Window>) {
        let mut s = self.screen.lock().unwrap();
        if s.window.as_ref().is_some_and(|w| Arc::ptr_eq(w, window)) {
            s.window = None;
        }
    }

    fn end(&self) {
        let window = {
            let mut s = self.screen.lock().unwrap();
            s.ended = true;
            s.window.take()
        };
        if let Some(window) = window {
            let _writing = window.writing.lock().unwrap(); // its last output first
            let _ = window.stream.shutdown(Shutdown::Write);
        }
    }

    fn resize(&self, cols: u16, rows: u16) {
        if let Some(master) = &*self.master.lock().unwrap() {
            let _ = master.resize(size(cols, rows));
        }
    }

    fn close(&self) {
        let _ = self.killer.lock().unwrap().kill();
    }
}

impl Screen {
    fn push(&mut self, data: &[u8]) {
        self.kept.extend_from_slice(data);
        if self.kept.len() < KEPT + KEPT / 2 {
            return; // cut now and then, not for every line
        }
        let enough = self.kept.len() - KEPT;
        let mut at = 0;
        while at < enough {
            if self.kept[at] != 0x1b {
                at += 1;
                continue;
            }
            let Some(n) = sequence(&self.kept[at..]) else {
                // One that is longer than all that is kept, such as an image: its beginning stays, its middle goes.
                self.kept.drain(at + 2..enough.max(at + 2));
                break;
            };
            if let Some([params @ .., on @ (b'h' | b'l')]) = self.kept[at..at + n].strip_prefix(b"\x1b[?") {
                let modes = str::from_utf8(params).unwrap_or_default().split(';').filter_map(|p| p.parse().ok());
                self.modes.extend(modes.map(|m| (m, *on == b'h')));
            }
            at += n;
        }
        while self.kept.get(at).is_some_and(|b| b & 0xc0 == 0x80) {
            at += 1;
        }
        self.kept.drain(..at);
    }

    /// What a new window is given. Without what programs asked of the last one, such as where the cursor is: it would
    /// answer again, and the shell would take that as typed.
    fn earlier(&self) -> Vec<u8> {
        let mut out: Vec<u8> = self.modes.iter().flat_map(|(m, on)| format!("\x1b[?{m}{}", if *on { 'h' } else { 'l' }).into_bytes()).collect();
        let mut rest = &self.kept[..];
        while !rest.is_empty() {
            let n = if rest[0] == 0x1b { sequence(rest) } else { rest.iter().position(|b| *b == 0x1b) };
            let (piece, more) = rest.split_at(n.unwrap_or(rest.len()));
            if !is_question(piece) {
                out.extend_from_slice(piece);
            }
            rest = more;
        }
        out
    }
}

/// How long the escape sequence is that `data` starts with; None when its end is not there yet.
fn sequence(data: &[u8]) -> Option<usize> {
    let first = |is: &dyn Fn(u8) -> bool| data.iter().skip(2).position(|b| is(*b)).map(|i| i + 2);
    match *data.get(1)? {
        0x1b => Some(1),
        b'[' => first(&|b| !(0x20..=0x3f).contains(&b)).map(|i| if (0x40..=0x7e).contains(&data[i]) { i + 1 } else { i }),
        kind @ (b']' | b'P' | b'X' | b'^' | b'_') => {
            let i = first(&|b| matches!(b, 0x1b | 0x18 | 0x1a) || (b == 7 && kind == b']'))?;
            if data[i] != 0x1b { Some(i + 1) } else if *data.get(i + 1)? == b'\\' { Some(i + 2) } else { Some(i) }
        }
        0x20..=0x2f => first(&|b| !(0x20..=0x2f).contains(&b)).map(|i| i + 1),
        _ => Some(2),
    }
}

/// Whether a terminal answers this escape sequence: device, cursor, mode, colour and version requests.
fn is_question(sequence: &[u8]) -> bool {
    match sequence {
        [0x1b, b'[', .., b'n' | b'c' | b't'] | [0x1b, b'[', .., b'$', b'p'] | [0x1b, b'[', b'>', .., b'q'] | [0x1b, b'[', b'?', .., b'u'] => true,
        [0x1b, b']', b'8', b';', ..] => false, // a link
        [0x1b, b']', rest @ ..] => rest.windows(2).any(|w| w == b";?"),
        [0x1b, b'P', b'$' | b'+', b'q', ..] => true,
        _ => false,
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    pub fn listen(home: &Path) -> UnixListener {
        UnixListener::bind(home.join(SOCKET)).unwrap()
    }

    /// Not a test: the daemon of the tests in terminals.rs, which run this executable with "as-daemon".
    #[test]
    #[ignore]
    fn as_daemon() {
        if std::env::args().any(|a| a == "as-daemon") {
            run(&crate::home()).unwrap();
        }
    }

    #[test]
    fn cuts_between_characters_and_sequences() {
        let line = "é\x1b[38;5;200m漢字\x1b]0;a title\x07\x1b(B|\x1b]8;;http://x\x1b\\link\x1b]8;;\x1b\\\r\n";
        for shift in 0..line.len() {
            let mut s = Screen::default();
            s.push(b"\x1b[?2004;25h\x1b[?25l");
            s.push(&vec![b'x'; shift]);
            for _ in 0..KEPT / line.len() * 2 {
                s.push(line.as_bytes());
            }
            assert!(s.kept.len() >= KEPT - line.len() && s.kept.len() < KEPT * 3 / 2);
            assert_eq!(s.modes, BTreeMap::from([(25, false), (2004, true)]));
            let kept = str::from_utf8(&s.kept).unwrap();
            let rest = &kept[..kept.find('\n').unwrap() + 1];
            let starts = ["é", "\x1b[38", "漢", "字", "\x1b]0", "\x1b(", "|", "\x1b]8", "l", "i", "n", "k", "\r", "\n"];
            assert!(line.ends_with(rest) && starts.iter().any(|p| rest.starts_with(p)), "{rest:?}");
            assert!(s.earlier().starts_with(b"\x1b[?25l\x1b[?2004h"));
        }

        let mut image = Screen::default();
        image.push(b"\x1bPq");
        for _ in 0..KEPT / 100 {
            image.push(&[b'~'; 300]);
        }
        image.push(b"\x1b\\end");
        assert!(image.kept.starts_with(b"\x1bP~") && image.kept.ends_with(b"~\x1b\\end") && image.kept.len() < KEPT * 3 / 2);
    }

    #[test]
    fn asks_nothing_again() {
        let mut s = Screen::default();
        s.push(b"a\x1b[6nb\x1b[c\x1b[>0cc\x1b]11;?\x07d\x1b[?2026$p\x1bP$qm\x1b\\e\x1b[>q\x1b[31mf\x1b]0;why?\x07\x1b[6");
        assert_eq!(String::from_utf8(s.earlier()).unwrap(), "abcde\x1b[31mf\x1b]0;why?\x07\x1b[6");
    }
}
