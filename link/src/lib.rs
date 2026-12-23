//! Connects two computers that run Architect: the Windows app is the host, the Mac app asks. No account, no open port:
//! iroh dials a computer by its key, directly when it can and else through a relay, which only passes on what it can't
//! read (QUIC with TLS 1.3 between the two keys).
//!
//! A connection belongs to a paired computer or is closed. On it the Mac opens one stream for each thing it wants. A
//! stream starts with a line of JSON, `{"op": …}`, and is answered with a line of JSON, `{"ok": true}` or
//! `{"error": "…"}`; what follows is up to the op. `port` is answered here: the stream is then a TCP connection to
//! that port of the host's own localhost, unless the computer may use only some folders. All others go to the host's handler.
//!
//! Pairing (pair.rs) puts the two keys in each other's link.json.

mod pair;

use iroh::address_lookup::AddressLookup as _;
use iroh::endpoint::{Connection, ConnectionError, QuicTransportConfig, RecvStream, SendStream, presets};
use iroh::{Endpoint, EndpointAddr, EndpointId, RelayMode, SecretKey};
use iroh_mdns_address_lookup::MdnsAddressLookup;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader, Join};
use tokio::net::TcpStream;

pub use pair::{Found, Look, Offer, Pairing};

const ALPN: &[u8] = b"architect/1";
const PAIR: &[u8] = b"architect/pair/1";
/// Why a host closes a connection: the key is not, or no longer, paired.
const NOT_PAIRED: u32 = 1;
/// The longest line of JSON a stream may start with.
const LINE: u64 = 64 * 1024;
const PATIENCE: Duration = Duration::from_secs(20);

/// What is left of a stream after its first line.
pub type Stream = Join<BufReader<RecvStream>, SendStream>;
pub type Handler = Arc<dyn Fn(Peer, Value, Stream) -> Pin<Box<dyn Future<Output = ()> + Send>> + Send + Sync>;

/// A paired computer.
#[derive(Clone, Debug, PartialEq)]
pub struct Peer {
    /// Its public key.
    pub id: String,
    pub name: String,
    /// The folders of this computer it may use; None for all of it. The host's handler keeps to that.
    pub folders: Option<Vec<String>>,
}

/// How a connection runs at the moment.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Route {
    /// Not through a relay.
    pub direct: bool,
    pub milliseconds: u64,
}

pub struct Link {
    file: PathBuf,
    peers: Mutex<Vec<Peer>>,
    endpoint: Endpoint,
    live: Mutex<HashMap<String, Vec<Connection>>>,
    /// Held while the Mac connects, so that two streams do not make two connections.
    dialing: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    /// How many computers may be trying to pair at once.
    strangers: tokio::sync::Semaphore,
    pairing: Mutex<Option<Pairing>>,
}

fn random<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).expect("this computer gives no random numbers");
    bytes
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Option<Vec<u8>> {
    let digits: Option<Vec<u8>> = text.chars().map(|c| c.to_digit(16).map(|d| d as u8)).collect();
    digits.filter(|d| d.len() % 2 == 0).map(|d| d.chunks(2).map(|p| p[0] << 4 | p[1]).collect())
}

/// What a name from another computer may hold: it is shown to the owner.
fn clean(name: &str) -> String {
    let name: String = name.chars().filter(|c| !c.is_control()).take(60).collect();
    if name.trim().is_empty() { "Computer".into() } else { name.trim().into() }
}

async fn read_line(from: &mut (impl AsyncBufRead + Unpin)) -> Result<Value, String> {
    let mut line = vec![];
    from.take(LINE).read_until(b'\n', &mut line).await.map_err(|e| e.to_string())?;
    if line.last() != Some(&b'\n') {
        return Err("The other computer ended the connection.".into());
    }
    serde_json::from_slice(&line).map_err(|e| e.to_string())
}

async fn write_line(to: &mut (impl AsyncWrite + Unpin), value: &Value) -> Result<(), String> {
    to.write_all(format!("{value}\n").as_bytes()).await.map_err(|e| e.to_string())?;
    to.flush().await.map_err(|e| e.to_string())
}

async fn within<T>(time: Duration, f: impl Future<Output = Result<T, String>>) -> Result<T, String> {
    tokio::time::timeout(time, f).await.unwrap_or(Err("The other computer does not answer.".into()))
}

/// link.json: `{"secret": this computer's key, "paired": [{"id", "name", "folders"}]}`; "folders" is there only for a
/// computer that may not use everything. Whatever else it holds than a list of texts gives no folder at all.
fn read_peer(p: &Value) -> Option<Peer> {
    let folders = p.get("folders").map(|f| f.as_array().into_iter().flatten().filter_map(|f| Some(f.as_str()?.into())).collect());
    Some(Peer { id: p["id"].as_str()?.into(), name: p["name"].as_str()?.into(), folders })
}

fn read_file(file: &Path) -> Result<(Option<SecretKey>, Vec<Peer>), String> {
    let fail = |e: String| format!("{} could not be read: {e}", file.display());
    let data = match std::fs::read(file) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok((None, vec![])),
        other => other.map_err(|e| fail(e.to_string()))?,
    };
    let all: Value = serde_json::from_slice(&data).map_err(|e| fail(e.to_string()))?;
    let secret = all["secret"].as_str().and_then(unhex).and_then(|b| <[u8; 32]>::try_from(b).ok()).ok_or_else(|| fail("no key".into()))?;
    let peers = all["paired"].as_array().into_iter().flatten().filter_map(read_peer);
    Ok((Some(SecretKey::from_bytes(&secret)), peers.collect()))
}

fn write_file(file: &Path, secret: &SecretKey, peers: &[Peer]) -> Result<(), String> {
    let one = |p: &Peer| match &p.folders {
        Some(folders) => json!({ "id": p.id, "name": p.name, "folders": folders }),
        None => json!({ "id": p.id, "name": p.name }),
    };
    let peers: Vec<Value> = peers.iter().map(one).collect();
    let text = json!({ "secret": hex(&secret.to_bytes()), "paired": peers }).to_string();
    let new = file.with_extension("json.new");
    let _ = std::fs::remove_file(&new); // an old one could be readable by others
    let mut how = std::fs::OpenOptions::new();
    how.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut how, 0o600); // on Windows the data folder is the owner's alone
    let write = how.open(&new).and_then(|mut f| {
        std::io::Write::write_all(&mut f, text.as_bytes())?;
        f.sync_all()
    });
    write.and_then(|_| std::fs::rename(&new, file)).map_err(|e| format!("{} could not be saved: {e}", file.display()))
}

/// The computers paired in this data folder, without going on the network.
pub fn paired_in(home: &Path) -> Vec<Peer> {
    read_file(&home.join("link.json")).map(|f| f.1).unwrap_or_default()
}

impl Link {
    /// Goes on the network with this data folder's key, made the first time. `local` stays on this network, for tests.
    pub async fn start(home: &Path, local: bool) -> Result<Arc<Link>, String> {
        let file = home.join("link.json");
        let (secret, peers) = read_file(&file)?;
        let secret = match secret {
            Some(secret) => secret,
            None => {
                let secret = SecretKey::from_bytes(&random());
                write_file(&file, &secret, &peers)?;
                secret
            }
        };
        // Whoever knows this computer's key can connect to it, so before it is known who that is there is one stream.
        // A computer that is gone without a word is noticed after 15 seconds; every 5 there is a sign of life.
        let silence = Duration::from_secs(15).try_into().map_err(|_| "bad timeout")?;
        let transport = QuicTransportConfig::builder().max_concurrent_bidi_streams(1u32.into()).max_concurrent_uni_streams(0u32.into()).max_idle_timeout(Some(silence)).build();
        let builder = if local { Endpoint::builder(presets::Minimal).relay_mode(RelayMode::Disabled) } else { Endpoint::builder(presets::N0) };
        let endpoint = builder.secret_key(secret).transport_config(transport).alpns(vec![ALPN.to_vec(), PAIR.to_vec()]).bind().await;
        let endpoint = endpoint.map_err(|e| format!("Architect can't use the network: {e}"))?;
        // So that two computers at home find each other without the internet. A network without multicast is no error.
        let nearby = MdnsAddressLookup::builder().service_name("architect").discovery_cadence(Duration::from_secs(2)).build(endpoint.id());
        if let (Ok(nearby), Ok(all)) = (nearby, endpoint.address_lookup()) {
            all.add(nearby);
        }
        Ok(Arc::new(Link {
            file, peers: Mutex::new(peers), endpoint, live: Mutex::default(), dialing: Mutex::default(), strangers: tokio::sync::Semaphore::new(8), pairing: Mutex::default(),
        }))
    }

    pub fn id(&self) -> String {
        self.endpoint.id().to_string()
    }

    pub fn peers(&self) -> Vec<Peer> {
        self.peers.lock().unwrap().clone()
    }

    fn peer(&self, id: &str) -> Option<Peer> {
        self.peers.lock().unwrap().iter().find(|p| p.id == id).cloned()
    }

    fn add(&self, peer: Peer) -> Result<(), String> {
        let mut peers = self.peers.lock().unwrap();
        let mut new = peers.clone();
        new.retain(|p| p.id != peer.id);
        new.push(peer);
        write_file(&self.file, self.endpoint.secret_key(), &new)?;
        *peers = new;
        Ok(())
    }

    /// Forgets a computer and ends its connections at once.
    pub fn remove(&self, id: &str) -> Result<(), String> {
        let mut peers = self.peers.lock().unwrap();
        let new: Vec<Peer> = peers.iter().filter(|p| p.id != id).cloned().collect();
        write_file(&self.file, self.endpoint.secret_key(), &new)?;
        *peers = new;
        drop(peers);
        self.cut(id, NOT_PAIRED, b"not paired");
        Ok(())
    }

    /// Changes what a computer may use here. Its connections end, so nothing goes on that it may no longer do; it
    /// connects again by itself.
    pub fn set_folders(&self, id: &str, folders: Option<Vec<String>>) -> Result<(), String> {
        let mut peers = self.peers.lock().unwrap();
        let mut new = peers.clone();
        new.iter_mut().find(|p| p.id == id).ok_or("That computer is not paired any more.")?.folders = folders;
        write_file(&self.file, self.endpoint.secret_key(), &new)?;
        *peers = new;
        drop(peers);
        self.cut(id, 0, b"its access changed");
        Ok(())
    }

    fn cut(&self, id: &str, code: u32, why: &[u8]) {
        for connection in self.live.lock().unwrap().remove(id).into_iter().flatten() {
            connection.close(code.into(), why);
        }
    }

    /// How the connection with a computer runs, when there is one.
    pub fn route(&self, id: &str) -> Option<Route> {
        let live = self.live.lock().unwrap();
        let connection = live.get(id)?.iter().rev().find(|c| c.close_reason().is_none())?;
        let paths = connection.paths();
        let path = paths.iter().find(|p| p.is_selected())?;
        Some(Route { direct: path.is_ip(), milliseconds: path.rtt().as_millis() as u64 })
    }

    /// The network is another one, or the computer slept: look for new ways at once.
    pub async fn network_changed(&self) {
        self.endpoint.network_change().await;
    }

    pub async fn close(&self) {
        self.stop_pairing();
        self.endpoint.close().await;
    }

    // MARK: the host

    /// Answers paired computers until the link is closed, and pairing ones while the owner has started that.
    pub async fn serve(self: Arc<Self>, handler: Handler) {
        while let Some(incoming) = self.endpoint.accept().await {
            let (link, handler) = (self.clone(), handler.clone());
            tokio::spawn(async move {
                let Ok(Ok(connection)) = tokio::time::timeout(PATIENCE, async { incoming.await }).await else { return };
                match connection.alpn() {
                    PAIR => {
                        // Anyone may try, but not with any number of connections.
                        let Ok(_one) = link.strangers.try_acquire() else { return };
                        link.answer_pairing(connection).await
                    }
                    _ => link.answer(connection, handler).await,
                }
            });
        }
    }

    async fn answer(self: Arc<Self>, connection: Connection, handler: Handler) {
        let id = connection.remote_id().to_string();
        {
            // Looked up and noted under one lock, so that remove() either comes first or finds the connection.
            let mut live = self.live.lock().unwrap();
            if self.peer(&id).is_none() {
                return connection.close(NOT_PAIRED.into(), b"not paired");
            }
            let mine = live.entry(id.clone()).or_default();
            mine.retain(|c| c.close_reason().is_none());
            mine.push(connection.clone());
        }
        // A page of a web server here can open many connections at once.
        connection.set_max_concurrent_bi_streams(1024u32.into());
        while let Ok((send, recv)) = connection.accept_bi().await {
            let (link, handler, id) = (self.clone(), handler.clone(), id.clone());
            tokio::spawn(async move {
                let mut stream = tokio::io::join(BufReader::new(recv), send);
                let Ok(ask) = within(PATIENCE, read_line(&mut stream)).await else { return };
                let Some(peer) = link.peer(&id) else { return };
                if ask["op"] == "port" {
                    // Any program of this computer may listen there, not only a server of those folders.
                    if peer.folders.is_some() {
                        let _ = write_line(&mut stream, &json!({ "error": "That computer shares only folders with this Mac, not its web servers." })).await;
                        return;
                    }
                    return serve_port(&ask, stream).await;
                }
                handler(peer, ask, stream).await;
            });
        }
    }

    // MARK: the Mac

    /// Opens a stream to a paired computer that starts with the line `ask`, and gives it once it was accepted.
    pub async fn open(&self, id: &str, ask: &Value) -> Result<Stream, String> {
        let peer = self.peer(id).ok_or("That computer is not paired with this one.")?;
        let connection = self.dial(&peer).await?;
        let talk = async {
            let (send, recv) = connection.open_bi().await.map_err(|e| e.to_string())?;
            let mut stream = tokio::io::join(BufReader::new(recv), send);
            write_line(&mut stream, ask).await?;
            let answer = read_line(&mut stream).await?;
            answer["error"].as_str().map_or(Ok(stream), |e| Err(e.into()))
        };
        within(PATIENCE, talk).await.map_err(|e| match connection.close_reason() {
            Some(ConnectionError::ApplicationClosed(c)) if c.error_code == NOT_PAIRED.into() => format!("{} no longer lets this Mac in. Pair them again.", peer.name),
            _ => e,
        })
    }

    async fn dial(&self, peer: &Peer) -> Result<Connection, String> {
        let known = || self.live.lock().unwrap().get(&peer.id).and_then(|c| c.last()).filter(|c| c.close_reason().is_none()).cloned();
        if let Some(c) = known() {
            return Ok(c);
        }
        // One call at a time for each computer: one that is off must not hold up the others.
        let one = self.dialing.lock().unwrap().entry(peer.id.clone()).or_default().clone();
        let _one = one.lock().await;
        if let Some(c) = known() {
            return Ok(c);
        }
        let id: EndpointId = peer.id.parse().map_err(|_| "That computer's key is damaged. Pair them again.")?;
        let connection = self.connect(id.into(), ALPN).await.map_err(|e| format!("{} can't be reached: {e}", peer.name))?;
        self.live.lock().unwrap().insert(peer.id.clone(), vec![connection.clone()]);
        Ok(connection)
    }

    async fn connect(&self, to: EndpointAddr, alpn: &[u8]) -> Result<Connection, String> {
        within(PATIENCE, async { self.endpoint.connect(to, alpn).await.map_err(|e| e.to_string()) }).await
    }
}

/// One TCP connection to a port of this computer's localhost. Servers listen on either address: Vite only on ::1.
/// Both are tried at once, as Windows takes two seconds to say that nothing listens.
async fn serve_port(ask: &Value, mut stream: Stream) {
    let Some(port) = ask["port"].as_u64().and_then(|p| u16::try_from(p).ok()) else { return };
    let (v4, v6) = (TcpStream::connect(("127.0.0.1", port)), TcpStream::connect(("::1", port)));
    tokio::pin!(v4, v6);
    let to = tokio::select! {
        Ok(s) = &mut v4 => Some(s),
        Ok(s) = &mut v6 => Some(s),
        else => None,
    };
    let Some(mut to) = to else {
        let _ = write_line(&mut stream, &json!({ "error": format!("Nothing listens on port {port}.") })).await;
        return;
    };
    let _ = to.set_nodelay(true);
    if write_line(&mut stream, &json!({ "ok": true })).await.is_ok() {
        let _ = tokio::io::copy_bidirectional(&mut stream, &mut to).await;
    }
}


#[cfg(test)]
mod tests;
