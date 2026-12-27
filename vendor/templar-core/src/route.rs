//! Process-wide transport, switched under the host call barrier. Only the private loopback endpoint can
//! be selected. A failed tunnel never clears this setting or resolves locally.
use std::{sync::RwLock, time::Duration};

pub type RelayBridge =
    std::sync::Arc<dyn Fn(String, u16) -> Result<std::net::SocketAddr, String> + Send + Sync>;

#[derive(Clone)]
pub(crate) struct Route {
    port: u16,
    token: String,
    relay: Option<RelayBridge>,
}
static TOR: RwLock<Option<Route>> = RwLock::new(None);

/// Only the host may switch modes, after draining all active calls.
pub fn install_tor(port: u16, token: &str) -> bool {
    install_tor_with_relay(port, token, None)
}

pub fn install_tor_with_relay(port: u16, token: &str, relay: Option<RelayBridge>) -> bool {
    if port == 0 || token.len() != 64 || !token.bytes().all(|c| c.is_ascii_hexdigit()) {
        return false;
    }
    *TOR.write().unwrap_or_else(|e| e.into_inner()) = Some(Route {
        port,
        token: token.to_owned(),
        relay,
    });
    true
}
pub fn clear_tor() {
    *TOR.write().unwrap_or_else(|e| e.into_inner()) = None;
}
pub fn tor_enabled() -> bool {
    TOR.read().unwrap_or_else(|e| e.into_inner()).is_some()
}

pub(crate) fn electrum(
    url: &str,
    timeout: Duration,
    retry: u8,
    validate: bool,
) -> Result<electrum_client::Client, String> {
    let mut config = electrum_client::ConfigBuilder::new()
        .retry(retry)
        .timeout(Some(timeout))
        .validate_domain(validate);
    if let Some(tor) = TOR.read().unwrap_or_else(|e| e.into_inner()).as_ref() {
        if !url.starts_with("ssl://") || !validate {
            return Err("Tor requires verified Electrum TLS".into());
        }
        let proxy = electrum_client::Socks5Config::with_credentials(
            format!("127.0.0.1:{}", tor.port),
            "wallet".into(),
            tor.token.clone(),
        );
        config = config
            .socks5(Some(proxy))
            .timeout(Some(Duration::from_secs(30)))
            .retry(0);
    }
    electrum_client::Client::from_config(url, config.build()).map_err(|e| e.to_string())
}

pub(crate) fn http_proxy() -> Result<Option<reqwest::Proxy>, String> {
    TOR.read()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .map(|tor| {
            reqwest::Proxy::all(format!("http://127.0.0.1:{}", tor.port))
                .map(|p| p.basic_auth("wallet", &tor.token))
                .map_err(|_| "Invalid Tor proxy".to_string())
        })
        .transpose()
}

/// Detached registry retries must finish before switching and must never
/// carry an asset identifier across transport generations.
pub static BACKGROUND: RwLock<u64> = RwLock::new(0);

pub(crate) fn tunnel(
    host: &str,
    port: u16,
    limit: Duration,
) -> std::io::Result<Option<std::net::TcpStream>> {
    use std::{
        io::{Error, Read, Write},
        net::{Ipv4Addr, TcpStream},
    };
    let Some(route) = TOR.read().unwrap().clone() else {
        return Ok(None);
    };
    if !host
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b".-".contains(&b))
    {
        return Err(Error::other("Invalid tunnel host"));
    }
    let mut tcp = TcpStream::connect_timeout(&(Ipv4Addr::LOCALHOST, route.port).into(), limit)?;
    tcp.set_read_timeout(Some(limit))?;
    tcp.set_write_timeout(Some(limit))?;
    write!(
        tcp,
        "T{}CONNECT {host}:{port} HTTP/1.1\r\n\r\n",
        route.token
    )?;
    const EXPECTED: &[u8] = b"HTTP/1.1 200 Connection established\r\n\r\n";
    let mut response = [0; EXPECTED.len()];
    tcp.read_exact(&mut response)?;
    if &response != EXPECTED {
        return Err(Error::other("Tor tunnel failed"));
    }
    Ok(Some(tcp))
}

pub(crate) fn relay_endpoint(host: String, port: u16) -> Result<std::net::SocketAddr, String> {
    let relay = TOR
        .read()
        .unwrap()
        .as_ref()
        .and_then(|r| r.relay.clone())
        .ok_or("Tor relay unavailable")?;
    let endpoint = relay(host, port)?;
    if !endpoint.ip().is_loopback() {
        return Err("Expected local bridge".into());
    }
    Ok(endpoint)
}

#[cfg(feature = "block-filters")]
pub(crate) fn current() -> Option<Route> {
    TOR.read().unwrap_or_else(|e| e.into_inner()).clone()
}

#[cfg(feature = "block-filters")]
impl Route {
    pub(crate) fn endpoint(&self) -> std::net::SocketAddr {
        (std::net::Ipv4Addr::LOCALHOST, self.port).into()
    }
    pub(crate) async fn authenticated(&self, tag: u8) -> std::io::Result<tokio::net::TcpStream> {
        use tokio::io::AsyncWriteExt;
        let mut s = tokio::net::TcpStream::connect(self.endpoint()).await?;
        s.write_u8(tag).await?;
        s.write_all(self.token.as_bytes()).await?;
        Ok(s)
    }

    pub(crate) async fn tunnel(
        &self,
        host: &str,
        port: u16,
    ) -> std::io::Result<tokio::net::TcpStream> {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let mut s = self.authenticated(b'T').await?;
        s.write_all(format!("CONNECT {host}:{port} HTTP/1.1\r\n\r\n").as_bytes())
            .await?;
        const OK: &[u8] = b"HTTP/1.1 200 Connection established\r\n\r\n";
        let mut response = [0; OK.len()];
        s.read_exact(&mut response).await?;
        if response != OK {
            return Err(std::io::Error::other("Tor tunnel failed"));
        }
        Ok(s)
    }
}
