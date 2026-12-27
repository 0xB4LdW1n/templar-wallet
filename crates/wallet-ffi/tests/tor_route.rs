//! Own process so the session route cannot affect direct-mode tests.
use std::{
    io::{Read, Write},
    net::TcpListener,
    time::Duration,
};
use templar_core::{http, route};

#[test]
fn https_uses_authenticated_connect_without_dns_or_bypass() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let token = "a".repeat(64);
    assert!(!route::install_tor_with_relay(0, &token, None));
    assert!(!route::install_tor_with_relay(port, "invalid", None));
    assert!(route::install_tor_with_relay(port, &token, None));
    assert!(route::tor_enabled());
    let timeout = Duration::from_secs(3);
    assert!(http::client_through(timeout, "https://relay.invalid").is_err());
    let client = http::client(timeout).unwrap();
    assert!(client.get("http://no-plaintext.invalid").send().is_err());
    let worker = std::thread::spawn(move || {
        assert!(client
            .get("https://no-local-dns.invalid/secret")
            .send()
            .is_err());
    });
    listener.set_nonblocking(true).unwrap();
    let deadline = std::time::Instant::now() + timeout;
    let mut socket = loop {
        if let Ok((s, _)) = listener.accept() {
            break s;
        }
        assert!(std::time::Instant::now() < deadline, "no proxy request");
        std::thread::sleep(Duration::from_millis(10));
    };
    socket.set_read_timeout(Some(timeout)).unwrap();
    let mut bytes = Vec::new();
    while !bytes.ends_with(b"\r\n\r\n") {
        let mut b = [0];
        socket.read_exact(&mut b).unwrap();
        bytes.push(b[0]);
        assert!(bytes.len() < 4096);
    }
    let headers = String::from_utf8(bytes).unwrap().to_lowercase();
    assert!(headers.starts_with("connect no-local-dns.invalid:443 http/1.1"));
    assert!(headers.contains("proxy-authorization: basic "));
    assert!(!headers.contains("secret"));
    socket
        .write_all(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
        .unwrap();
    worker.join().unwrap();
    // A nested Payjoin CONNECT must first send a TLS ClientHello to
    // loopback with the real relay name, even for an unresolvable relay.
    let relay = TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = relay.local_addr().unwrap();
    let bridge = std::sync::Arc::new(move |host: String, port| {
        assert_eq!((host.as_str(), port), ("relay.invalid", 8443));
        Ok(addr)
    });
    assert!(route::install_tor_with_relay(port, &token, Some(bridge)));
    let client = http::client_through(timeout, "https://relay.invalid:8443").unwrap();
    let task = std::thread::spawn(move || {
        assert!(client.get("https://directory.invalid/keys").send().is_err());
    });
    relay.set_nonblocking(true).unwrap();
    let deadline = std::time::Instant::now() + timeout;
    let mut tls = loop {
        if let Ok((s, _)) = relay.accept() {
            break s;
        }
        assert!(
            std::time::Instant::now() < deadline,
            "no local relay connection"
        );
        std::thread::sleep(Duration::from_millis(10));
    };
    tls.set_read_timeout(Some(timeout)).unwrap();
    let mut record = [0; 5];
    tls.read_exact(&mut record).unwrap();
    assert_eq!(record[0], 22);
    let mut hello = vec![0; u16::from_be_bytes([record[3], record[4]]) as usize];
    tls.read_exact(&mut hello).unwrap();
    assert!(hello.windows(13).any(|s| s == b"relay.invalid"));
    drop(tls);
    task.join().unwrap();
    route::clear_tor();
    assert!(!route::tor_enabled());
}
