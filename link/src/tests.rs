use super::*;
use std::sync::atomic::{AtomicU32, Ordering};
use tokio::net::TcpListener;

fn home() -> PathBuf {
    static N: AtomicU32 = AtomicU32::new(0);
    let folder = std::env::temp_dir().join(format!("architect-link-{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)));
    std::fs::create_dir_all(&folder).unwrap();
    folder
}

/// A host that echoes, and a computer that asks it.
async fn two() -> (Arc<Link>, Arc<Link>) {
    let (host, mac) = (Link::start(&home(), true).await.unwrap(), Link::start(&home(), true).await.unwrap());
    let echo: Handler = Arc::new(|_, ask, mut stream| {
        Box::pin(async move {
            write_line(&mut stream, &json!({ "ok": ask["op"] })).await.unwrap();
            let mut buffer = [0; 4096];
            while let Ok(n @ 1..) = stream.read(&mut buffer).await {
                stream.write_all(&buffer[..n]).await.unwrap();
            }
        })
    });
    tokio::spawn(host.clone().serve(echo));
    (host, mac)
}

fn number(host: &Link) -> String {
    let Offer::Open { number, .. } = host.offer() else { panic!("{:?}", host.offer()) };
    number
}

fn wrong(number: &str) -> String {
    format!("{:06}", (number.parse::<u32>().unwrap() + 1) % 1_000_000)
}

async fn pair(host: &Link, mac: &Link) {
    host.start_pairing("PC", None);
    mac.pair(Some(host.endpoint.addr()), &number(host), "Mac").await.unwrap();
}

#[tokio::test]
async fn pairs_with_the_number_and_talks() {
    let (host, mac) = two().await;
    host.start_pairing(" My\nPC ", None);
    let typed = number(&host);
    let peer = mac.pair(Some(host.endpoint.addr()), &format!("{} {}", &typed[..3], &typed[3..]), "Mac").await.unwrap();
    assert_eq!(peer, Peer { id: host.id(), name: "MyPC".into(), folders: None });
    assert_eq!(host.offer(), Offer::Paired(Peer { id: mac.id(), name: "Mac".into(), folders: None }));
    // The number is used up.
    let third = Link::start(&home(), true).await.unwrap();
    assert!(third.pair(Some(host.endpoint.addr()), &typed, "Other").await.is_err());
    // Both keep it.
    assert_eq!(paired_in(host.file.parent().unwrap()), host.peers());
    assert_eq!(paired_in(mac.file.parent().unwrap()), [peer]);
    #[cfg(unix)]
    assert_eq!(std::os::unix::fs::PermissionsExt::mode(&std::fs::metadata(&mac.file).unwrap().permissions()) & 0o777, 0o600);

    // By its key alone: mDNS finds it. Streams side by side, and bytes of every value.
    let bytes: Vec<u8> = (0..=255).cycle().take(200_000).collect();
    for _ in 0..3 {
        let mut stream = mac.open(&host.id(), &json!({ "op": "x" })).await.unwrap();
        let (mut from, mut to) = tokio::io::split(&mut stream);
        let mut back = vec![0; bytes.len()];
        let (sent, got) = tokio::join!(to.write_all(&bytes), from.read_exact(&mut back));
        sent.unwrap();
        got.unwrap();
        assert!(back == bytes);
    }
    assert!(mac.route(&host.id()).unwrap().direct);
}

#[tokio::test]
async fn three_wrong_numbers_end_it() {
    let (host, mac) = two().await;
    let at = Some(host.endpoint.addr());
    assert!(mac.pair(at.clone(), "123456", "Mac").await.unwrap_err().contains("Start Pairing"), "not started");
    host.start_pairing("PC", None);
    for left in [2, 1, 0] {
        let shown = number(&host);
        assert_eq!(mac.pair(at.clone(), &wrong(&shown), "Mac").await.unwrap_err(), "That is not the number.");
        if left > 0 {
            assert!(matches!(host.offer(), Offer::Open { tries_left, .. } if tries_left == left));
            assert_ne!(number(&host), shown);
        }
    }
    assert_eq!(host.offer(), Offer::TooManyTries);
    assert!(host.peers().is_empty() && mac.peers().is_empty());
    host.start_pairing("PC", None);
    host.pairing.lock().unwrap().as_mut().unwrap().until = std::time::Instant::now();
    assert_eq!(host.offer(), Offer::TooLate);
    assert!(mac.pair(at, "123456", "Mac").await.is_err());
}

/// An attempt that is broken off is one as well: else a guess could be tried without the host noticing.
#[tokio::test]
async fn a_broken_off_attempt_counts() {
    let (host, mac) = two().await;
    host.start_pairing("PC", None);
    let shown = number(&host);
    let connection = mac.connect(host.endpoint.addr(), PAIR).await.unwrap();
    let (send, recv) = connection.open_bi().await.unwrap();
    let mut stream = tokio::io::join(BufReader::new(recv), send);
    write_line(&mut stream, &json!({ "name": "x", "share": "00" })).await.unwrap();
    assert!(read_line(&mut stream).await.unwrap()["proof"].is_null());
    connection.close(0u32.into(), b"");
    assert!(matches!(host.offer(), Offer::Open { tries_left: 2, .. }) && number(&host) != shown);
}

/// Someone in between passes the messages on. The keys TLS proved differ on the two sides, so the right number fails.
#[tokio::test]
async fn someone_in_between_gets_nothing() {
    let (host, mac) = two().await;
    let middle = Link::start(&home(), true).await.unwrap();
    host.start_pairing("PC", None);
    let relay = {
        let (middle, to) = (middle.clone(), host.endpoint.addr());
        tokio::spawn(async move {
            let in_ = middle.endpoint.accept().await.unwrap().await.unwrap();
            let (send, recv) = in_.accept_bi().await.unwrap();
            let out = middle.connect(to, PAIR).await.unwrap();
            let (send2, recv2) = out.open_bi().await.unwrap();
            let (mut a, mut b) = (tokio::io::join(recv, send), tokio::io::join(recv2, send2));
            let _ = tokio::io::copy_bidirectional(&mut a, &mut b).await;
        })
    };
    assert_eq!(mac.pair(Some(middle.endpoint.addr()), &number(&host), "Mac").await.unwrap_err(), "That is not the number.");
    assert!(host.peers().is_empty() && mac.peers().is_empty());
    relay.abort();
}

#[tokio::test]
async fn the_long_code_works_and_is_checked() {
    let (host, mac) = two().await;
    host.start_pairing("PC", None);
    let Offer::Open { code, .. } = host.offer() else { panic!() };
    let at = Some(host.endpoint.addr());
    let bad = format!("{}{}", &code[..code.len() - 1], if code.ends_with('0') { "1" } else { "0" });
    assert!(mac.pair(at.clone(), &bad, "Mac").await.is_err());
    assert!(mac.pair(at.clone(), "12345", "Mac").await.is_err() && mac.pair(None, "123456", "Mac").await.is_err());
    mac.pair(at, &code.to_uppercase(), "Mac").await.unwrap();
}

#[tokio::test]
async fn only_paired_ones_come_in_and_removed_ones_go() {
    let (host, mac) = two().await;
    mac.add(Peer { id: host.id(), name: "PC".into(), folders: None }).unwrap(); // it says so, the host knows nothing of it
    let to = mac.connect(host.endpoint.addr(), ALPN).await.unwrap();
    assert!(matches!(to.closed().await, ConnectionError::ApplicationClosed(c) if c.error_code == NOT_PAIRED.into()));

    pair(&host, &mac).await;
    let mut stream = mac.open(&host.id(), &json!({ "op": "x" })).await.unwrap();
    host.remove(&mac.id()).unwrap();
    assert!(!matches!(tokio::time::timeout(Duration::from_secs(5), stream.read_u8()).await, Ok(Ok(_)) | Err(_)), "still open");
    assert!(mac.open(&host.id(), &json!({ "op": "x" })).await.unwrap_err().contains("no longer lets this Mac in"));
}

#[tokio::test]
async fn some_folders_are_kept_and_changed() {
    let (host, mac) = two().await;
    let some = Some(vec!["/code".to_string()]);
    host.start_pairing("PC", some.clone());
    mac.pair(Some(host.endpoint.addr()), &number(&host), "Mac").await.unwrap();
    assert_eq!((&host.peers()[0].folders, &paired_in(host.file.parent().unwrap())[0].folders), (&some, &some));
    assert!(mac.open(&host.id(), &json!({ "op": "port", "port": 1 })).await.unwrap_err().contains("only folders"));

    // A change ends what is open, and the next connection has the new access.
    let mut stream = mac.open(&host.id(), &json!({ "op": "x" })).await.unwrap();
    host.set_folders(&mac.id(), None).unwrap();
    assert!(!matches!(tokio::time::timeout(Duration::from_secs(5), stream.read_u8()).await, Ok(Ok(_)) | Err(_)), "still open");
    assert!(mac.open(&host.id(), &json!({ "op": "port", "port": 1 })).await.unwrap_err().contains("port 1"));
    assert!(host.set_folders("nobody", None).is_err());
    // A damaged entry gives nothing, rather than everything.
    for bad in [json!(null), json!("/"), json!([1])] {
        assert_eq!(read_peer(&json!({ "id": "a", "name": "b", "folders": bad })).unwrap().folders, Some(vec![]));
    }
}

#[tokio::test]
async fn reaches_a_server_on_the_hosts_localhost() {
    let (host, mac) = two().await;
    pair(&host, &mac).await;
    for address in ["127.0.0.1:0", "[::1]:0"] {
        let server = TcpListener::bind(address).await.unwrap();
        let port = server.local_addr().unwrap().port();
        tokio::spawn(async move {
            let (mut s, _) = server.accept().await.unwrap();
            let mut said = [0; 4];
            s.read_exact(&mut said).await.unwrap();
            s.write_all(b"pong").await.unwrap();
        });
        let mut stream = mac.open(&host.id(), &json!({ "op": "port", "port": port })).await.unwrap();
        stream.write_all(b"ping").await.unwrap();
        stream.flush().await.unwrap();
        let mut answer = String::new();
        stream.read_to_string(&mut answer).await.unwrap(); // the server's end is passed on
        assert_eq!(answer, "pong");
    }
    assert!(mac.open(&host.id(), &json!({ "op": "port", "port": 1 })).await.unwrap_err().contains("port 1"));
}

/// Needs a network that lets multicast through, so CI leaves it out.
#[tokio::test]
#[ignore]
async fn finds_the_host_while_it_is_being_paired() {
    let (host, mac) = two().await;
    host.start_pairing("PC", None);
    let mut look = mac.look().await.unwrap();
    let at = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            let found = look.next().await.unwrap();
            if let Some(at) = found.into_iter().find(|f| f.address.id == host.endpoint.id()) { break at }
        }
    });
    let at = at.await.unwrap();
    assert_eq!(at.name, "PC");
    mac.pair(Some(at.address), &number(&host), "Mac").await.unwrap();
}

/// By key alone over the internet's name lookup and relays, as from another network. Run by hand.
#[tokio::test]
#[ignore]
async fn reaches_it_over_the_internet() {
    let (host, mac) = (Link::start(&home(), false).await.unwrap(), Link::start(&home(), false).await.unwrap());
    tokio::spawn(host.clone().serve(Arc::new(|_, _, mut s| Box::pin(async move { write_line(&mut s, &json!({ "ok": true })).await.unwrap() }))));
    host.start_pairing("PC", None);
    host.endpoint.online().await;
    let Offer::Open { code, .. } = host.offer() else { panic!() };
    let start = std::time::Instant::now();
    mac.pair(None, &code, "Mac").await.unwrap();
    println!("paired in {:?}", start.elapsed());
    mac.open(&host.id(), &json!({ "op": "x" })).await.unwrap();
    println!("open after {:?}, {:?}", start.elapsed(), mac.route(&host.id()));
}
