//! The connections: TCP with keepalive, TLS, the few IMAP commands that the channel needs, one HTTP GET.
use rustls::pki_types::{CertificateDer, ServerName, pem::PemObject};
use std::io::{self, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::os::fd::AsRawFd;
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

pub trait Rw: Read + Write + Send {}
impl<T: Read + Write + Send> Rw for T {}

#[derive(Debug)]
pub enum Error {
    /// the server refused the login
    Login(String),
    Other(String),
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        let (Error::Login(s) | Error::Other(s)) = self;
        f.write_str(s)
    }
}
impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self { Error::Other(e.to_string()) }
}
pub type Res<T> = Result<T, Error>;
fn other<T>(s: impl Into<String>) -> Res<T> { Err(Error::Other(s.into())) }

unsafe extern "C" {
    fn setsockopt(fd: i32, level: i32, name: i32, value: *const i32, len: u32) -> i32;
}

fn tls() -> Res<Arc<rustls::ClientConfig>> {
    static CONFIG: OnceLock<Arc<rustls::ClientConfig>> = OnceLock::new();
    if let Some(c) = CONFIG.get() { return Ok(c.clone()); }
    let mut roots = rustls::RootCertStore::empty();
    for file in ["/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/certs/ca-certificates.crt"] {
        if let Ok(certs) = CertificateDer::pem_file_iter(file) {
            roots.add_parsable_certificates(certs.flatten());
            break;
        }
    }
    if roots.is_empty() { return other("no CA certificates on this system"); }
    #[allow(deprecated)] // ring has no post-quantum key exchange; the other provider needs cmake and is larger
    let ring = rustls::crypto::ring::default_provider();
    let c = rustls::ClientConfig::builder_with_provider(Arc::new(ring))
        .with_safe_default_protocol_versions().map_err(|e| Error::Other(e.to_string()))?
        .with_root_certificates(roots).with_no_client_auth();
    Ok(CONFIG.get_or_init(|| Arc::new(c)).clone())
}

/// A connection whose reads end after a second, so that the caller can look at its own deadline.
pub fn connect(host: &str, port: u16, secure: bool) -> Res<Box<dyn Rw>> {
    let mut last = Error::Other(format!("no address for {host}"));
    let mut addrs: Vec<_> = (host, port).to_socket_addrs()?.collect();
    addrs.sort_by_key(|a| a.is_ipv6()); // a host without a route for IPv6 waits for the whole timeout there
    for addr in addrs {
        let sock = match TcpStream::connect_timeout(&addr, Duration::from_secs(15)) {
            Ok(s) => s,
            Err(e) => { last = e.into(); continue; }
        };
        // SO_KEEPALIVE, then TCP_KEEPIDLE, TCP_KEEPINTVL, TCP_KEEPCNT, TCP_USER_TIMEOUT: a dead peer shows in two minutes
        for (level, name, value) in [(1, 9, 1), (6, 4, 60), (6, 5, 15), (6, 6, 4), (6, 18, 120_000)] {
            unsafe { setsockopt(sock.as_raw_fd(), level, name, &value, 4) };
        }
        sock.set_read_timeout(Some(Duration::from_secs(1)))?;
        sock.set_write_timeout(Some(Duration::from_secs(30)))?;
        if !secure { return Ok(Box::new(sock)); }
        let name = ServerName::try_from(host.to_string()).map_err(|e| Error::Other(e.to_string()))?;
        let conn = rustls::ClientConnection::new(tls()?, name).map_err(|e| Error::Other(e.to_string()))?;
        return Ok(Box::new(rustls::StreamOwned::new(conn, sock)));
    }
    Err(last)
}

fn wait(e: &io::Error) -> bool { matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut | io::ErrorKind::Interrupted) }

/// One response: the line with each literal as `{n}`, and the literals.
#[derive(Default)]
pub struct Resp { pub text: String, pub literals: Vec<Vec<u8>> }

pub struct Imap { io: Box<dyn Rw>, buf: Vec<u8>, tag: u32, /** an EXISTS came that nobody has looked at */ pub news: bool }

const ANSWER: Duration = Duration::from_secs(60);
const LITERAL_MAX: usize = 1 << 26;

pub fn quote(s: &str) -> String { format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"")) }

impl Imap {
    pub fn open(host: &str, port: u16, secure: bool, user: &str, token: &str) -> Res<Imap> {
        let mut c = Imap { io: connect(host, port, secure)?, buf: vec![], tag: 0, news: false };
        let hello = c.response(Instant::now() + ANSWER)?.ok_or(Error::Other("no greeting".into()))?;
        if !hello.text.starts_with("* OK") { return other(format!("greeting: {}", hello.text)); }
        match c.command(&format!("AUTHENTICATE XOAUTH2 {}", base64(format!("user={user}\x01auth=Bearer {token}\x01\x01").as_bytes()))) {
            Ok(_) => Ok(c),
            // a server that is busy also says NO: only the other refusals are about the login
            Err(Error::Other(s)) if s.starts_with("NO") && !["UNAVAILABLE", "LIMIT", "INUSE"].iter().any(|w| s.contains(w)) => Err(Error::Login(s.replace(token, "***"))),
            Err(e) => other(e.to_string().replace(token, "***")),
        }
    }

    /// None at the deadline; a part of a line stays in the buffer.
    fn line(&mut self, deadline: Instant) -> Res<Option<Vec<u8>>> {
        let mut from = 0;
        loop {
            if let Some(i) = self.buf[from..].iter().position(|&b| b == b'\n') {
                return Ok(Some(self.buf.drain(..=from + i).collect()));
            }
            from = self.buf.len();
            if from > LITERAL_MAX { return other("line without an end"); }
            if !self.more(deadline)? { return Ok(None); }
        }
    }
    fn more(&mut self, deadline: Instant) -> Res<bool> {
        let mut chunk = [0; 16384];
        loop {
            match self.io.read(&mut chunk) {
                Ok(0) => return other("the server closed the connection"),
                Ok(n) => { self.buf.extend_from_slice(&chunk[..n]); return Ok(true); }
                Err(e) if wait(&e) => if Instant::now() >= deadline { return Ok(false) },
                Err(e) => return Err(e.into()),
            }
        }
    }
    fn response(&mut self, deadline: Instant) -> Res<Option<Resp>> {
        let Some(mut line) = self.line(deadline)? else { return Ok(None) };
        let mut r = Resp::default();
        loop {
            let s = String::from_utf8_lossy(&line).trim_end_matches(['\r', '\n']).to_string();
            r.text += &s;
            let Some(n) = s.strip_suffix('}').and_then(|s| s.rsplit_once('{')).and_then(|(_, n)| n.trim_end_matches('+').parse::<usize>().ok()) else { break };
            if n > LITERAL_MAX { return other("literal too large"); }
            let end = Instant::now() + ANSWER;
            while self.buf.len() < n { if !self.more(end)? { return other("no answer in a literal"); } }
            r.literals.push(self.buf.drain(..n).collect());
            line = self.line(end)?.ok_or(Error::Other("no answer after a literal".into()))?;
        }
        let mut w = r.text.split(' ');
        if w.next() == Some("*") && w.next().is_some_and(|n| n.parse::<u32>().is_ok()) && w.next().is_some_and(|x| x.eq_ignore_ascii_case("EXISTS")) { self.news = true; }
        Ok(Some(r))
    }
    fn write(&mut self, s: &str) -> Res<()> { self.io.write_all(s.as_bytes())?; self.io.flush()?; Ok(()) }
    fn answer(&mut self, tag: &str) -> Res<Vec<Resp>> {
        let mut all = vec![];
        loop {
            let r = self.response(Instant::now() + ANSWER)?.ok_or(Error::Other("no answer".into()))?;
            if let Some(rest) = r.text.strip_prefix(tag) {
                let rest = rest.trim_start();
                return if rest.starts_with("OK") { Ok(all) } else { other(rest) };
            }
            // the reason of a refused XOAUTH2 comes as a question; an empty line ends it
            if r.text.starts_with('+') { self.write("\r\n")?; }
            all.push(r);
        }
    }
    pub fn command(&mut self, c: &str) -> Res<Vec<Resp>> {
        self.tag += 1;
        let tag = format!("a{}", self.tag);
        self.write(&format!("{tag} {c}\r\n"))?;
        self.answer(&tag)
    }
    /// Waits in IDLE until a mail comes or `most` is over. An EXISTS on the way out of IDLE also sets `news`: nothing is lost between two IDLEs.
    pub fn idle(&mut self, most: Duration, stop: &std::sync::atomic::AtomicBool) -> Res<()> {
        self.tag += 1;
        let (tag, end) = (format!("a{}", self.tag), Instant::now() + ANSWER);
        self.write(&format!("{tag} IDLE\r\n"))?;
        loop {
            let r = self.response(end)?.ok_or(Error::Other("no answer to IDLE".into()))?;
            if r.text.starts_with('+') { break; }
            if r.text.starts_with(&tag) { return other(format!("IDLE refused: {}", r.text)); }
        }
        let end = Instant::now() + most;
        while !self.news {
            match self.response(end.min(Instant::now() + Duration::from_secs(1)))? {
                None => if Instant::now() >= end || stop.load(std::sync::atomic::Ordering::Relaxed) { break },
                Some(r) if r.text.starts_with("* BYE") => return other(r.text),
                Some(r) if r.text.starts_with(&tag) => return Ok(()),
                Some(_) => {}
            }
        }
        self.write("DONE\r\n")?;
        self.answer(&tag).map(|_| ())
    }
}

fn base64(b: &[u8]) -> String {
    const T: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    b.chunks(3).map(|c| {
        let n = (c[0] as usize) << 16 | (*c.get(1).unwrap_or(&0) as usize) << 8 | *c.get(2).unwrap_or(&0) as usize;
        (0..4).map(|i| if i <= c.len() { T[n >> (18 - 6 * i) & 63] as char } else { '=' }).collect::<String>()
    }).collect()
}

/// GET with a login, or POST of a form.
pub fn http(url: &str, login: Option<(&str, &str)>, form: Option<&str>) -> Res<(u16, Vec<u8>)> {
    let login = login.map_or(String::new(), |(u, p)| format!("Authorization: Basic {}\r\n", base64(format!("{u}:{p}").as_bytes())));
    match form { Some(f) => post(url, &login, "application/x-www-form-urlencoded", f), None => ask(url, "GET", &login, "") }
}
/// `headers`: whole lines.
pub fn post(url: &str, headers: &str, kind: &str, body: &str) -> Res<(u16, Vec<u8>)> { ask(url, "POST", &format!("{headers}Content-Type: {kind}\r\nContent-Length: {}\r\n", body.len()), body) }
/// HTTP/1.0, so that the body comes in one piece. Follows no redirection.
fn ask(url: &str, verb: &str, headers: &str, body: &str) -> Res<(u16, Vec<u8>)> {
    let (scheme, rest) = url.split_once("://").ok_or(Error::Other("not a URL".into()))?;
    let (host, path) = rest.split_once('/').unwrap_or((rest, ""));
    let secure = scheme == "https";
    let (name, port) = host.split_once(':').map_or((host, if secure { 443 } else { 80 }), |(h, p)| (h, p.parse().unwrap_or(0)));
    let mut io = connect(name, port, secure)?;
    io.write_all(format!("{verb} /{path} HTTP/1.0\r\nHost: {host}\r\n{headers}Accept: application/json\r\nConnection: close\r\n\r\n{body}").as_bytes())?;
    io.flush()?;
    let (end, mut all, mut chunk) = (Instant::now() + Duration::from_secs(10), vec![], [0; 16384]);
    loop {
        match io.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => all.extend_from_slice(&chunk[..n]),
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => break,
            Err(e) if wait(&e) => if Instant::now() >= end { return other("no answer in 10 seconds") },
            Err(e) => return Err(e.into()),
        }
        if all.len() > 1 << 22 { return other("answer too large"); }
    }
    let head = all.windows(4).position(|w| w == b"\r\n\r\n").ok_or(Error::Other("not an HTTP answer".into()))?;
    let code = String::from_utf8_lossy(&all[..head]).split(' ').nth(1).and_then(|c| c.parse().ok()).ok_or(Error::Other("not an HTTP answer".into()))?;
    Ok((code, all.split_off(head + 4)))
}
