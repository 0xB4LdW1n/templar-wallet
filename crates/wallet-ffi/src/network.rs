//! All engine calls take a shared lease. Switching drains those calls and
//! tears down the old runtime before selecting another network.
use base64::{engine::general_purpose::STANDARD, Engine};
use std::{io, net::Ipv4Addr, sync::Arc, time::Duration};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};

use arti_client::{config::TorClientConfigBuilder, BootstrapBehavior, TorClient};
use serde_json::{json, Value};
use std::{
    path::Path,
    sync::{
        atomic::{AtomicU8, Ordering},
        RwLock,
    },
};
use tokio::{runtime::Runtime, task::JoinHandle};
mod peers;
use templarlib::filters;
use tor_rtcompat::{PreferredRuntime, RuntimeSubstExt};
type Client = Arc<TorClient<peers::Runtime>>;

enum Mode {
    Blocked,
    Direct,
    Tor(Session),
}
static MODE: RwLock<Mode> = RwLock::new(Mode::Blocked);

struct Session {
    peers: peers::Peers,
    _runtime: Runtime,
    worker: JoinHandle<()>,
    progress: Arc<AtomicU8>,
    port: u16,
}
impl Session {
    fn start(root: &Path, token: String) -> io::Result<Self> {
        if !root.is_absolute() || token.len() != 64 || !token.bytes().all(|c| c.is_ascii_hexdigit())
        {
            return Err(invalid());
        }
        let _ = rustls::crypto::ring::default_provider().install_default();
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()?;
        let listener = runtime.block_on(TcpListener::bind((Ipv4Addr::LOCALHOST, 0)))?;
        let port = listener.local_addr()?.port();
        let progress = Arc::new(AtomicU8::new(0));
        let state = progress.clone();
        let mut config =
            TorClientConfigBuilder::from_directories(root.join("state"), root.join("cache"));
        config
            .stream_timeouts()
            .connect_timeout(Duration::from_secs(30));
        #[cfg(target_os = "android")]
        config
            .storage()
            .permissions()
            .ignore_prefix(root.parent().ok_or_else(invalid)?.to_path_buf());
        let config = config.build().map_err(|_| invalid())?;
        let ready = Arc::new(std::sync::OnceLock::<Client>::new());
        let client_ref = ready.clone();
        let handle = runtime.handle().clone();
        let relay = Arc::new(move |host: String, port: u16| {
            let client = client_ref.get().ok_or("Tor unavailable")?.clone();
            let listener = handle
                .block_on(TcpListener::bind((Ipv4Addr::LOCALHOST, 0)))
                .map_err(|_| "Relay bridge unavailable")?;
            let endpoint = listener
                .local_addr()
                .map_err(|_| "Relay address unavailable")?;
            // One TLS connection to one fixed relay, with a short accept window.
            handle.spawn(async move {
                let Ok(Ok((mut local, _))) =
                    timeout(Duration::from_secs(3), listener.accept()).await
                else {
                    return;
                };
                drop(listener);
                if let Ok(mut stream) = client.connect((host.as_str(), port)).await {
                    let _ = tokio::io::copy_bidirectional(&mut local, &mut stream).await;
                }
            });
            Ok(endpoint)
        });
        if !templar_core::route::install_tor_with_relay(port, &token, Some(relay)) {
            return Err(invalid());
        }
        let peers = peers::Peers::default();
        let observer = peers.clone();
        let worker = runtime.spawn(async move {
            let Ok(base) = PreferredRuntime::current() else { return };
            let runtime = base.with_tcp_provider(peers::Observer(base.clone(), observer));
            let Ok(client) = TorClient::with_runtime(runtime)
                .config(config)
                .bootstrap_behavior(BootstrapBehavior::Manual)
                .create_unbootstrapped_async()
                .await else { return };
            {
                let boot = timeout(Duration::from_secs(120), client.bootstrap());
                tokio::pin!(boot);
                loop {
                    tokio::select! {
                        result = &mut boot => {
                            if !matches!(result, Ok(Ok(()))) { return; }
                            break;
                        },
                        _ = tokio::time::sleep(Duration::from_millis(300)) => {
                            state.store((client.bootstrap_status().as_frac()*99.) as u8,Ordering::Release);
                        }
                    }
                }
            }
            let _ = ready.set(client.clone());
            let slots = Arc::new(Semaphore::new(48));
            loop {
                let status = client.bootstrap_status();
                let progress = if status.ready_for_traffic() { 100 } else {
                    (status.as_frac() * 99.) as u8
                };
                state.store(progress, Ordering::Release);
                let Ok(result) = timeout(Duration::from_secs(1), listener.accept()).await else {
                    continue;
                };
                let Ok((socket, _)) = result else { return };
                let Ok(permit) = slots.clone().try_acquire_owned() else { continue };
                let client = client.clone();
                let token = token.clone();
                tokio::spawn(async move {
                    let _permit = permit;
                    let _ = forward(socket, client, &token).await;
                });
            }
        });
        Ok(Self {
            peers,
            _runtime: runtime,
            worker,
            progress,
            port,
        })
    }
    fn ready(&self) -> bool {
        !self.worker.is_finished() && self.progress.load(Ordering::Acquire) == 100
    }
}

pub fn dispatch(method: &str, params: &Value, call: impl FnOnce() -> Value) -> Value {
    if method == "wallet_network" {
        match params["mode"].as_str() {
            Some("status") => {}
            Some(mode @ ("direct" | "tor")) => {
                let _drain = filters::drain();
                let mut active = MODE.write().unwrap();
                let mut generation = templar_core::route::BACKGROUND.write().unwrap();
                *generation += 1;
                *active = Mode::Blocked;
                if mode == "direct" {
                    templar_core::route::clear_tor();
                    *active = Mode::Direct;
                } else if let (Some(root), Some(token)) =
                    (params["root"].as_str(), params["token"].as_str())
                {
                    if let Ok(session) = Session::start(Path::new(root), token.to_owned()) {
                        *active = Mode::Tor(session);
                    }
                }
            }
            _ => return json!({"err":"Invalid network mode"}),
        }
        return match &*MODE.read().unwrap() {
            Mode::Direct => json!({"ok":{"mode":"direct"}}),
            Mode::Tor(s) if !s.worker.is_finished() => {
                json!({"ok":{"mode":"tor","port":s.port,"peers":s.peers.snapshot(),"progress":s.progress.load(Ordering::Acquire)}})
            }
            _ => json!({"err":"Network blocked"}),
        };
    }
    if method == "set_bitcoin_sync" {
        let enabled = match params["method"].as_str() {
            Some("filters") => true,
            Some("electrum") => false,
            _ => return json!({"err":"Invalid Bitcoin sync method"}),
        };
        let _drain = filters::drain();
        #[expect(
            clippy::readonly_write_lock,
            reason = "Switching sync backends must exclude wallet calls holding MODE.read()"
        )]
        let active = MODE.write().unwrap();
        if matches!(*active, Mode::Blocked) {
            return json!({"err":"Network suspended"});
        }
        filters::select(enabled);
        return json!({"ok":true});
    }
    if method == "bitcoin_sync_progress" {
        return json!({"ok":filters::progress()});
    }
    if matches!(
        method,
        "lock_vault" | "close_wallet" | "set_developer_nodes"
    ) {
        filters::cancel();
    }
    let active = MODE.read().unwrap();
    // A disconnected device must still be able to lock its vault.
    if matches!(method, "lock_vault" | "vault_status") {
        return call();
    }
    match &*active {
        Mode::Direct => call(),
        Mode::Tor(s) if s.ready() => call(),
        _ => json!({"err":"Network suspended. Check Tor connection."}),
    }
}
fn invalid() -> io::Error {
    io::Error::other("Tor tunnel rejected")
}

async fn forward(mut socket: TcpStream, client: Client, token: &str) -> io::Result<()> {
    // Authenticated remote seed resolution for the compact filter client.
    // Arti asks an exit, never the operating system resolver.
    let mut tag = [0];
    if timeout(Duration::from_secs(4), socket.peek(&mut tag)).await?? == 1 && tag[0] == b'R' {
        let host = timeout(Duration::from_secs(4), async {
            let mut auth = [0; 65];
            socket.read_exact(&mut auth).await?;
            if &auth[1..] != token.as_bytes() {
                return Err(invalid());
            }
            let mut name = vec![0; socket.read_u8().await? as usize];
            socket.read_exact(&mut name).await?;
            String::from_utf8(name).map_err(|_| invalid())
        })
        .await??;
        let seed = host
            .strip_prefix("x49.")
            .or_else(|| host.strip_prefix("x849."))
            .unwrap_or(&host);
        if !matches!(
            seed,
            "seed.testnet4.bitcoin.sprovoost.nl" | "seed.testnet4.wiz.biz"
        ) {
            return Err(invalid());
        }
        let addresses = timeout(Duration::from_secs(10), client.resolve(&host))
            .await?
            .map_err(|_| invalid())?;
        for ip in addresses {
            if let std::net::IpAddr::V4(addr) = ip {
                socket.write_all(&addr.octets()).await?;
            }
        }
        return Ok(());
    }
    let (host, port, socks) =
        timeout(Duration::from_secs(4), handshake(&mut socket, token)).await??;
    if port == 0
        || host.is_empty()
        || host.len() > 253
        || !host
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b".-".contains(&c))
        || !client.bootstrap_status().ready_for_traffic()
    {
        return Err(invalid());
    }
    let mut remote = timeout(Duration::from_secs(24), async {
        // An exit may silently drop Testnet4 connections. Leave time for
        // an independent circuit before the outer deadline expires.
        let first = if port == 48333 { 10 } else { 24 };
        match timeout(
            Duration::from_secs(first),
            client.connect((host.as_str(), port)),
        )
        .await
        {
            Ok(Ok(s)) => Ok(s),
            _ => {
                client
                    .isolated_client()
                    .connect((host.as_str(), port))
                    .await
            }
        }
    })
    .await?
    .map_err(|_| invalid())?;
    if socks {
        socket.write_all(&[5, 0, 0, 1, 0, 0, 0, 0, 0, 0]).await?;
    } else {
        socket
            .write_all(b"HTTP/1.1 200 Connection established\r\n\r\n")
            .await?;
    }
    tokio::io::copy_bidirectional(&mut socket, &mut remote).await?;
    Ok(())
}

async fn handshake(s: &mut TcpStream, token: &str) -> io::Result<(String, u16, bool)> {
    let first = s.read_u8().await?;
    if first == 5 {
        // electrum-client offers password authentication plus no-auth.
        let mut methods = [0; 3];
        s.read_exact(&mut methods).await?;
        if methods != [2, 2, 0] {
            return Err(invalid());
        }
        s.write_all(&[5, 2]).await?;
        let mut auth = [0; 73];
        s.read_exact(&mut auth).await?;
        if &auth[..9] != b"\x01\x06wallet\x40" || &auth[9..] != token.as_bytes() {
            return Err(invalid());
        }
        s.write_all(&[1, 0]).await?;
        let mut cmd = [0; 4];
        s.read_exact(&mut cmd).await?;
        if cmd != [5, 1, 0, 3] {
            return Err(invalid());
        }
        let mut host = vec![0; s.read_u8().await? as usize];
        s.read_exact(&mut host).await?;
        return Ok((
            String::from_utf8(host).map_err(|_| invalid())?,
            s.read_u16().await?,
            true,
        ));
    }
    // Flutter sends the token outside HTTP, before CONNECT. Dart can
    // otherwise attach proxy credentials to the tunneled request as well.
    let flutter = first == b'T';
    let first = if flutter {
        let mut secret = [0; 64];
        s.read_exact(&mut secret).await?;
        if secret != token.as_bytes() {
            return Err(invalid());
        }
        s.read_u8().await?
    } else {
        first
    };
    if first != b'C' {
        return Err(invalid());
    }
    let mut bytes = vec![first];
    while !bytes.ends_with(b"\r\n\r\n") {
        if bytes.len() >= 4096 {
            return Err(invalid());
        }
        bytes.push(s.read_u8().await?);
    }
    let mut lines = std::str::from_utf8(&bytes).map_err(|_| invalid())?.lines();
    let target = lines
        .next()
        .and_then(|v| v.strip_prefix("CONNECT "))
        .and_then(|v| v.strip_suffix(" HTTP/1.1"))
        .ok_or_else(invalid)?;
    let expected = format!("Basic {}", STANDARD.encode(format!("wallet:{token}")));
    if !flutter
        && !lines.any(|l| {
            l.split_once(':').is_some_and(|(k, v)| {
                k.eq_ignore_ascii_case("proxy-authorization") && v.trim() == expected
            })
        })
    {
        return Err(invalid());
    }
    let (host, port) = target.rsplit_once(':').ok_or_else(invalid)?;
    Ok((host.to_owned(), port.parse().map_err(|_| invalid())?, false))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fail_closed_until_explicit_direct_selection() {
        let request = || dispatch("sync", &Value::Null, || json!(true));
        assert!(request()["err"].is_string());
        assert_eq!(dispatch("lock_vault", &Value::Null, || json!(true)), true);
        assert_eq!(
            dispatch(
                "wallet_network",
                &json!({"mode":"direct"}),
                || unreachable!()
            )["ok"]["mode"],
            "direct"
        );
        assert_eq!(request(), true);
        assert!(dispatch(
            "wallet_network",
            &json!({"mode":"tor","root":"/","token":"invalid"}),
            || unreachable!()
        )["err"]
            .is_string());
        assert!(request()["err"].is_string());
    }

    #[test]
    #[ignore = "uses the public Tor network, without loading the wallet"]
    fn bootstrap_embedded_client() {
        let root = tempfile::tempdir().unwrap();
        let session = Session::start(&root.path().join("arti"), "a".repeat(64)).unwrap();
        for _ in 0..130 {
            if session.ready() {
                break;
            }
            assert!(
                !session.worker.is_finished(),
                "Arti stopped at {}%",
                session.progress.load(Ordering::Acquire)
            );
            std::thread::sleep(Duration::from_secs(1));
        }
        assert!(session.ready());
        if std::env::var_os("TEMPLAR_TEST_TOR_TIPS").is_some() {
            use templar_core::{
                peg::BitcoinChainView, BitcoinBackend, LiquidBackend, LiquidChain, LiquidNetwork,
            };
            let liquid = LiquidChain::new(
                LiquidNetwork::LiquidTestnet,
                LiquidBackend::testnet_default(),
            )
            .unwrap()
            .tip_height();
            let bitcoin = BitcoinChainView::connect(&BitcoinBackend::testnet_default())
                .and_then(|chain| chain.tip_height());
            eprintln!("Liquid {liquid:?}, Bitcoin {bitcoin:?}");
            assert!(liquid.unwrap() > 0 && bitcoin.unwrap() > 0);
        }
        templar_core::route::clear_tor();
        drop(session);
    }

    #[tokio::test]
    async fn authenticated_tunnels_keep_hostnames_and_reject_wrong_credentials() {
        let token = "a".repeat(64);
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        for prefix in [
            format!("T{token}"),
            format!("T{}", "b".repeat(64)),
            String::new(),
        ] {
            let mut socket = TcpStream::connect(listener.local_addr().unwrap())
                .await
                .unwrap();
            let (mut peer, _) = listener.accept().await.unwrap();
            socket
                .write_all(format!("{prefix}CONNECT node.invalid:443 HTTP/1.1\r\n\r\n").as_bytes())
                .await
                .unwrap();
            let result = handshake(&mut peer, &token).await;
            if prefix == format!("T{token}") {
                assert_eq!(result.unwrap(), ("node.invalid".into(), 443, false));
            } else {
                assert!(result.is_err())
            }
        }
        let mut socket = TcpStream::connect(listener.local_addr().unwrap())
            .await
            .unwrap();
        let (mut peer, _) = listener.accept().await.unwrap();
        socket
            .write_all(
                format!(
                    "\x05\x02\x02\x00\x01\x06wallet\x40{token}\x05\x01\x00\x03\x0cnode.invalid"
                )
                .as_bytes(),
            )
            .await
            .unwrap();
        socket.write_u16(60002).await.unwrap();
        assert_eq!(
            handshake(&mut peer, &token).await.unwrap(),
            ("node.invalid".into(), 60002, true)
        );
    }
}
