//! The Mac app's side of the link, as a program of its own: `architect-link <data folder>`. It says "ready" on its
//! output, and ends when its input does, so it never outlives the app.
//!
//! The app talks to it over link.sock in the data folder, one connection for each thing it wants. A connection starts
//! with a line of JSON, and is answered with one that may have an "error":
//! - `{"op": "list"}`: `{"computers": [{"id", "name", "direct"?, "milliseconds"?}]}`; the last two when it is connected.
//! - `{"op": "look"}`: a line `{"found": [{"id", "name"}]}` whenever that changes, until the app hangs up.
//! - `{"op": "pair", "id"?, "typed", "name"}`: `{"id", "name"}`.
//! - `{"op": "remove", "id"}`: `{}`.
//! - `{"op": "network"}`: `{}`. The network changed, or the Mac slept.
//! - `{"op": "open", "id", "ask"}`: `{}`, then the connection is a stream to that computer (lib.rs) that asked `ask`.
//! - `{"op": "forward", "id", "port", "at"?}`: `{}`, then that port of the computer is there on this Mac's localhost,
//!   as the same port or as `at`, until the app hangs up. `{"error", "taken": true}` when the Mac uses it itself.

#[cfg(not(unix))]
fn main() {
    eprintln!("architect-link is for the Mac app");
}

#[cfg(unix)]
#[tokio::main]
async fn main() {
    if let Err(e) = mac::run().await {
        eprintln!("architect-link: {e}");
        std::process::exit(1);
    }
}

#[cfg(unix)]
mod mac {
    use architect_link::{Found, Link};
    use serde_json::{Value, json};
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};
    use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
    use tokio::net::{TcpListener, TcpStream, UnixListener, UnixStream};

    type App = BufReader<UnixStream>;

    struct Helper {
        link: Arc<Link>,
        /// What the last look around found, for `pair`.
        found: Mutex<Vec<Found>>,
    }

    pub async fn run() -> Result<(), String> {
        let home = PathBuf::from(std::env::args_os().nth(1).ok_or("usage: architect-link <data folder>")?);
        let socket = home.join("link.sock");
        let link = Link::start(&home, std::env::var_os("ARCHITECT_LINK_LOCAL").is_some()).await?;
        let _ = std::fs::remove_file(&socket);
        let listener = UnixListener::bind(&socket).map_err(|e| format!("{}: {e}", socket.display()))?;
        // Only the owner's programs may use it. Until this is set, macOS keeps those out who may not write to it.
        std::fs::set_permissions(&socket, std::os::unix::fs::PermissionsExt::from_mode(0o600)).map_err(|e| e.to_string())?;
        println!("ready");
        let helper = Arc::new(Helper { link, found: Mutex::default() });
        let mut input = tokio::io::stdin();
        let mut nothing = [0; 64];
        loop {
            tokio::select! {
                app = listener.accept() => {
                    if let Ok((app, _)) = app {
                        tokio::spawn(answer(helper.clone(), BufReader::new(app)));
                    }
                }
                read = input.read(&mut nothing) => if !matches!(read, Ok(1..)) { break },
            }
        }
        let _ = std::fs::remove_file(&socket);
        let _ = tokio::time::timeout(std::time::Duration::from_secs(2), helper.link.close()).await;
        std::process::exit(0) // the reading of the input would hold it up
    }

    async fn say(app: &mut App, value: Value) -> bool {
        app.write_all(format!("{value}\n").as_bytes()).await.is_ok()
    }

    async fn answer(helper: Arc<Helper>, mut app: App) {
        let mut line = String::new();
        if app.read_line(&mut line).await.is_err() {
            return;
        }
        let ask: Value = serde_json::from_str(&line).unwrap_or_default();
        let id = ask["id"].as_str().unwrap_or_default();
        let result = match ask["op"].as_str().unwrap_or_default() {
            "list" => Ok(list(&helper.link)),
            "look" => return look(&helper, &mut app).await,
            "pair" => {
                let at = helper.found.lock().unwrap().iter().find(|f| f.address.id.to_string() == id).map(|f| f.address.clone());
                let pair = helper.link.pair(at, ask["typed"].as_str().unwrap_or_default(), ask["name"].as_str().unwrap_or("Mac"));
                pair.await.map(|p| json!({ "id": p.id, "name": p.name }))
            }
            "remove" => helper.link.remove(id).map(|_| json!({})),
            "network" => Ok(helper.link.network_changed().await).map(|_| json!({})),
            "open" => match helper.link.open(id, &ask["ask"]).await {
                Err(e) => Err(e),
                Ok(mut stream) => {
                    if say(&mut app, json!({})).await {
                        let _ = tokio::io::copy_bidirectional(&mut app, &mut stream).await;
                    }
                    return;
                }
            },
            "forward" => return forward(&helper.link, id, &ask, &mut app).await,
            other => Err(format!("There is no {other}.")),
        };
        say(&mut app, result.unwrap_or_else(|e| json!({ "error": e }))).await;
    }

    fn list(link: &Link) -> Value {
        let computers: Vec<Value> = link
            .peers()
            .into_iter()
            .map(|p| match link.route(&p.id) {
                Some(r) => json!({ "id": p.id, "name": p.name, "direct": r.direct, "milliseconds": r.milliseconds }),
                None => json!({ "id": p.id, "name": p.name }),
            })
            .collect();
        json!({ "computers": computers })
    }

    async fn look(helper: &Helper, app: &mut App) {
        let mut look = match helper.link.look().await {
            Ok(look) => look,
            Err(e) => {
                say(app, json!({ "error": e })).await;
                return;
            }
        };
        let (mut found, mut nothing) = (vec![], [0; 1]);
        loop {
            let names: Vec<Value> = found.iter().map(|f: &Found| json!({ "id": f.address.id.to_string(), "name": f.name })).collect();
            if !say(app, json!({ "found": names })).await {
                return;
            }
            *helper.found.lock().unwrap() = std::mem::take(&mut found);
            found = tokio::select! {
                Some(now) = look.next() => now,
                _ = app.read(&mut nothing) => return,
            };
        }
    }

    async fn forward(link: &Arc<Link>, id: &str, ask: &Value, app: &mut App) {
        let number = |key: &str| ask[key].as_u64().and_then(|p| u16::try_from(p).ok());
        let Some((port, at)) = number("port").zip(number("at").or(number("port"))).filter(|(_, at)| *at >= 1024) else {
            say(app, json!({ "error": "Only ports from 1024 up can be opened." })).await;
            return;
        };
        // macOS lets two programs listen on one port when one of them does on all addresses, so binding does not tell.
        let used = TcpStream::connect(("127.0.0.1", at)).await.is_ok() || TcpStream::connect(("::1", at)).await.is_ok();
        // Both addresses, as "localhost" may be either.
        let (v4, v6) = (TcpListener::bind(("127.0.0.1", at)).await, TcpListener::bind(("::1", at)).await);
        let (Ok(v4), Ok(v6), false) = (v4, v6, used) else {
            say(app, json!({ "error": format!("This Mac uses port {at} itself."), "taken": true })).await;
            return;
        };
        if !say(app, json!({})).await {
            return;
        }
        let mut nothing = [0; 1];
        loop {
            let from = tokio::select! {
                Ok((s, _)) = v4.accept() => s,
                Ok((s, _)) = v6.accept() => s,
                _ = app.read(&mut nothing) => return,
            };
            let (link, id) = (link.clone(), id.to_string());
            tokio::spawn(async move {
                let mut from = from;
                let _ = from.set_nodelay(true);
                // Without a stream it is closed, as when nothing listens.
                if let Ok(mut to) = link.open(&id, &json!({ "op": "port", "port": port })).await {
                    let _ = tokio::io::copy_bidirectional(&mut from, &mut to).await;
                }
            });
        }
    }
}
