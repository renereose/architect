//! Pairing: the host shows a 6-digit number for two minutes, and whoever types it into the other computer is let in
//! from then on.
//!
//! The number is never sent. Both sides feed it to SPAKE2, a password-authenticated key exchange, together with both
//! computers' keys, which TLS has already proven. They end up with the same secret only when the number and the two keys
//! are the same, so neither someone in between nor someone who listens gets more than one guess per attempt.
//! Every attempt uses the number up, whether it ends or not, and after three the owner has to start again: at most
//! three chances in a million.
//!
//! On the stream, a line of JSON each: Mac `{"name", "long", "share"}`, host `{"share"}`, Mac `{"proof"}`, host
//! `{"proof", "name"}`. The Mac proves first, so the host never helps a wrong guess. A host that can't be found on the
//! network is paired by a code to copy: its key and a longer secret, used in place of the number.

use super::*;
use iroh::address_lookup::EndpointData;
use iroh_mdns_address_lookup::DiscoveryEvent;
use n0_future::StreamExt;
use spake2::{Ed25519Group, Identity, Password, Spake2};
use std::time::Instant;

/// How long the owner has to walk over and type.
pub const TIME: Duration = Duration::from_secs(120);
const TRIES: u8 = 3;
/// What announces a host that is being paired. Not the name the paired ones find each other by.
const SERVICE: &str = "architect-pair";
/// The digits of a computer's key in hexadecimal, and of the secret after it in a code to copy.
const KEY: usize = 64;
const SECRET: usize = 32;

/// What the host has on offer.
pub struct Pairing {
    number: String,
    secret: String,
    name: String,
    /// What the computer that pairs may use.
    folders: Option<Vec<String>>,
    pub(super) until: Instant,
    left: u8,
    /// Who came in with it.
    done: Option<Peer>,
    /// Announces the host as long as it is kept.
    _nearby: Option<MdnsAddressLookup>,
}

/// What the host's window shows.
#[derive(Clone, Debug, PartialEq)]
pub enum Offer {
    None,
    Open { number: String, code: String, seconds: u64, tries_left: u8 },
    Paired(Peer),
    TooManyTries,
    TooLate,
}

/// A host on this network that is being paired.
#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub name: String,
    pub address: EndpointAddr,
}

pub struct Look {
    events: n0_future::boxed::BoxStream<DiscoveryEvent>,
    found: Vec<Found>,
    _nearby: MdnsAddressLookup,
}

impl Look {
    /// All that are there, once that has changed.
    pub async fn next(&mut self) -> Option<Vec<Found>> {
        match self.events.next().await? {
            DiscoveryEvent::Discovered { endpoint_info, .. } => {
                let name = clean(endpoint_info.user_data().map(|u| u.as_ref()).unwrap_or_default());
                let new = Found { name, address: endpoint_info.into_endpoint_addr() };
                self.found.retain(|f| f.address.id != new.address.id);
                self.found.push(new);
            }
            DiscoveryEvent::Expired { endpoint_id } => self.found.retain(|f| f.address.id != endpoint_id),
            _ => {}
        }
        Some(self.found.clone())
    }
}

fn number() -> String {
    loop {
        let n = u32::from_le_bytes(random());
        if n < 4_294_000_000 {
            return format!("{:06}", n % 1_000_000); // every number is as likely
        }
    }
}

/// Proves that this side has the key, and which side it is.
fn proof(key: &[u8], side: &str) -> Result<blake3::Hash, String> {
    let key = <[u8; 32]>::try_from(key).map_err(|_| "The keys do not match.")?;
    Ok(blake3::keyed_hash(&key, format!("architect pairing 1: {side}").as_bytes()))
}

/// The same as `proof`, compared without telling by its time how much was right.
fn proves(key: &[u8], side: &str, said: &Value) -> bool {
    let said = said["proof"].as_str().and_then(|p| blake3::Hash::from_hex(p).ok());
    said.is_some_and(|said| proof(key, side).is_ok_and(|p| p == said))
}

fn share(said: &Value) -> Result<Vec<u8>, String> {
    said["share"].as_str().and_then(unhex).ok_or("The other computer said something else than expected.".into())
}

impl Link {
    // MARK: the host

    /// Shows a new number. `name` is what the other computer calls this one, `folders` what it may use here (see `Peer`).
    pub fn start_pairing(&self, name: &str, folders: Option<Vec<String>>) {
        let name = clean(name);
        let nearby = MdnsAddressLookup::builder().service_name(SERVICE).build(self.endpoint.id()).ok();
        if let Some(nearby) = &nearby {
            let data = EndpointData::from(self.endpoint.addr());
            nearby.publish(&name.parse().map_or(data.clone(), |n| data.with_user_data(n)));
        }
        *self.pairing.lock().unwrap() =
            Some(Pairing { number: number(), secret: hex(&random::<{ SECRET / 2 }>()), name, folders, until: Instant::now() + TIME, left: TRIES, done: None, _nearby: nearby });
    }

    pub fn stop_pairing(&self) {
        *self.pairing.lock().unwrap() = None;
    }

    pub fn offer(&self) -> Offer {
        let all = self.pairing.lock().unwrap();
        let Some(p) = &*all else { return Offer::None };
        let left = p.until.saturating_duration_since(Instant::now());
        match &p.done {
            Some(peer) => Offer::Paired(peer.clone()),
            None if p.left == 0 => Offer::TooManyTries,
            None if left.is_zero() => Offer::TooLate,
            None => Offer::Open { number: p.number.clone(), code: self.id() + &p.secret, seconds: left.as_secs() + 1, tries_left: p.left },
        }
    }

    /// Uses the number up for one attempt; gives it, or the long secret, and this computer's name.
    fn attempt(&self, long: bool) -> Result<(String, String), String> {
        let mut all = self.pairing.lock().unwrap();
        let open = all.as_mut().filter(|p| p.done.is_none() && p.left > 0 && Instant::now() < p.until);
        let p = open.ok_or("That computer is not being paired. Click Start Pairing on it first.")?;
        p.left -= 1;
        let number = std::mem::replace(&mut p.number, number());
        Ok((if long { p.secret.clone() } else { number }, p.name.clone()))
    }

    pub(super) async fn answer_pairing(&self, connection: Connection) {
        let talk = async {
            let (send, recv) = connection.accept_bi().await.map_err(|e| e.to_string())?;
            let mut stream = tokio::io::join(BufReader::new(recv), send);
            if let Err(e) = self.let_in(&connection, &mut stream).await {
                write_line(&mut stream, &json!({ "error": e })).await?;
            }
            stream.shutdown().await.map_err(|e| e.to_string())
        };
        let _ = within(PATIENCE, talk).await;
        let _ = tokio::time::timeout(PATIENCE, connection.closed()).await; // it has read the last line
    }

    async fn let_in(&self, connection: &Connection, stream: &mut Stream) -> Result<(), String> {
        let ask = read_line(stream).await?;
        let theirs = share(&ask)?;
        let (password, name) = self.attempt(ask["long"] == true)?;
        let id = connection.remote_id();
        let (state, mine) = Spake2::<Ed25519Group>::start_b(&Password::new(password), &Identity::new(id.as_bytes()), &Identity::new(self.endpoint.id().as_bytes()));
        write_line(stream, &json!({ "share": hex(&mine) })).await?;
        let key = state.finish(&theirs).map_err(|_| "The keys do not match.")?;
        if !proves(&key, "asks", &read_line(stream).await?) {
            return Err("That is not the number.".into());
        }
        let mut peer = Peer { id: id.to_string(), name: clean(ask["name"].as_str().unwrap_or_default()), folders: None };
        {
            // Not when the owner has closed the window meanwhile.
            let mut all = self.pairing.lock().unwrap();
            let p = all.as_mut().filter(|p| p.done.is_none()).ok_or("Pairing was stopped.")?;
            peer.folders = p.folders.clone();
            self.add(peer.clone())?;
            p.done = Some(peer);
        }
        write_line(stream, &json!({ "proof": proof(&key, "answers")?.to_hex().as_str(), "name": name })).await
    }

    // MARK: the Mac

    /// Looks for hosts on this network that are being paired, for as long as the result is kept.
    pub async fn look(&self) -> Result<Look, String> {
        let nearby = MdnsAddressLookup::builder().service_name(SERVICE).advertise(false).build(self.endpoint.id());
        let nearby = nearby.map_err(|e| format!("Architect can't look around on this network: {e}"))?;
        let events = nearby.subscribe().await.boxed();
        Ok(Look { events, found: vec![], _nearby: nearby })
    }

    /// Pairs with a host: `typed` is its number and `with` where it was found, or `typed` is the long code. `name` is
    /// what the host calls this computer.
    pub async fn pair(&self, with: Option<EndpointAddr>, typed: &str, name: &str) -> Result<Peer, String> {
        let typed: String = typed.chars().filter(|c| !c.is_whitespace() && *c != '-').collect::<String>().to_lowercase();
        let (to, password, long) = if typed.len() == KEY + SECRET && typed.is_ascii() {
            let id: EndpointId = typed[..KEY].parse().map_err(|_| "That is not a code from the other computer.")?;
            (with.filter(|w| w.id == id).unwrap_or(id.into()), typed[KEY..].to_string(), true)
        } else if typed.len() == 6 && typed.chars().all(|c| c.is_ascii_digit()) {
            (with.ok_or("No computer that is being paired was found on this network.")?, typed, false)
        } else {
            return Err("Type the six digits, or paste the whole code.".into());
        };
        let id = to.id;
        let connection = self.connect(to, PAIR).await.map_err(|e| format!("That computer can't be reached: {e}"))?;
        let talk = async {
            let (send, recv) = connection.open_bi().await.map_err(|e| e.to_string())?;
            let mut stream = tokio::io::join(BufReader::new(recv), send);
            let (state, mine) = Spake2::<Ed25519Group>::start_a(&Password::new(password), &Identity::new(self.endpoint.id().as_bytes()), &Identity::new(id.as_bytes()));
            write_line(&mut stream, &json!({ "name": name, "long": long, "share": hex(&mine) })).await?;
            let hear = async |stream: &mut Stream| {
                let said = read_line(stream).await?;
                said["error"].as_str().map_or(Ok(said.clone()), |e| Err(clean_error(e)))
            };
            let key = state.finish(&share(&hear(&mut stream).await?)?).map_err(|_| "The keys do not match.")?;
            write_line(&mut stream, &json!({ "proof": proof(&key, "asks")?.to_hex().as_str() })).await?;
            let last = hear(&mut stream).await?;
            if !proves(&key, "answers", &last) {
                return Err("That computer does not know the number either. It may not be yours.".to_string());
            }
            let peer = Peer { id: id.to_string(), name: clean(last["name"].as_str().unwrap_or_default()), folders: None };
            self.add(peer.clone())?;
            Ok(peer)
        };
        let result = within(PATIENCE, talk).await;
        connection.close(0u32.into(), b"done");
        result
    }
}

/// An error text of a computer that is not trusted yet.
fn clean_error(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).take(200).collect()
}
