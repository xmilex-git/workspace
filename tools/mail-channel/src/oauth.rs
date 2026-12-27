//! The login to the mailbox (Exchange Online): `mail-channel login`, and an access token for each connection.
//! token.json holds the tokens (mode 600). No token goes to the terminal, a log or an error text.
use crate::{App, imap, now, write_file};
use serde_json::{Value, json};
use std::fs::File;
use std::path::Path;
use std::time::Duration;

/// `authority` is the address of the tenant: https://login.microsoftonline.com/<tenant>
pub struct Conf { pub authority: String, pub client_id: String }
pub enum Fail {
    /// only a new login of the user helps
    Login(String),
    /// try again later
    Net(String),
}
pub const HINT: &str = "run mail-channel login";
pub const NONE: &str = "no login yet";
/// The mail server refuses a token that is new: another login of the user would not change that.
pub const REFUSED: &str = "the mail server refuses a new token";
const SCOPE: &str = "https://outlook.office.com/IMAP.AccessAsUser.All offline_access";

fn encode(s: &str) -> String { s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect() }
/// The word of the error and the number of Microsoft; the rest of the description can name the user.
fn why(v: &Value) -> String {
    let d = v["error_description"].as_str().unwrap_or("");
    let code: String = d.find("AADSTS").map_or(String::new(), |i| d[i..].chars().take_while(|c| c.is_ascii_alphanumeric()).collect());
    format!("{} {code}", v["error"].as_str().unwrap_or("no reason given")).trim_end().into()
}
fn post(c: &Conf, path: &str, form: &[(&str, &str)]) -> Result<(u16, Value), String> {
    let body = form.iter().map(|(k, v)| format!("{k}={}", encode(v))).collect::<Vec<_>>().join("&");
    let (code, b) = imap::http(&format!("{}/oauth2/v2.0/{path}", c.authority), None, Some(&body)).map_err(|e| format!("login server: {e}"))?;
    Ok((code, serde_json::from_slice(&b).map_err(|_| format!("login server: HTTP {code} without JSON"))?))
}
fn load(dir: &Path) -> Value { std::fs::read_to_string(dir.join("token.json")).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default() }
/// One process and one thread at a time renews the token: the others wait, and then find the new one.
fn locked(dir: &Path) -> Result<File, Fail> {
    let f = File::create(dir.join("token.lock")).and_then(|f| f.lock().map(|_| f));
    f.map_err(|e| Fail::Net(format!("token.lock: {e}")))
}
/// Keeps the old refresh token when the answer has no new one.
fn store(dir: &Path, c: &Conf, v: &Value, old: &Value) -> Result<(String, i64), Fail> {
    let refresh = v["refresh_token"].as_str().or(old["refresh_token"].as_str());
    let (Some(access), Some(refresh)) = (v["access_token"].as_str(), refresh) else { return Err(Fail::Login("the answer has no token".into())) };
    let until = now() + v["expires_in"].as_i64().unwrap_or(3600).max(600); // a shorter one would only renew in a loop
    if !write_file(&dir.join("token.json"), &json!({"client_id": c.client_id, "access_token": access, "until": until, "refresh_token": refresh}).to_string(), true) { return Err(Fail::Net("token.json is not written".into())); }
    Ok((access.into(), until))
}
/// An access token for more than 5 minutes, and its end. `new`: the mail server refused the one that is stored.
pub fn access(dir: &Path, c: &Conf, new: bool) -> Result<(String, i64), Fail> {
    let _lock = locked(dir)?;
    let t = load(dir);
    let Some(refresh) = t["refresh_token"].as_str().filter(|_| t["client_id"] == c.client_id.as_str()) else { return Err(Fail::Login(NONE.into())) };
    if let (false, Some(a), Some(until)) = (new, t["access_token"].as_str(), t["until"].as_i64()) && until - now() > 300 { return Ok((a.into(), until)); }
    let (code, v) = post(c, "token", &[("client_id", &c.client_id), ("grant_type", "refresh_token"), ("refresh_token", refresh), ("scope", SCOPE)]).map_err(Fail::Net)?;
    match code {
        200 => store(dir, c, &v, &t),
        429 | 500.. => Err(Fail::Net(format!("login server: HTTP {code}"))),
        _ if v["error"] == "temporarily_unavailable" => Err(Fail::Net(why(&v))),
        _ => Err(Fail::Login(why(&v))),
    }
}

/// The device code flow: the user types a code on a page of Microsoft, on any device.
fn device(c: &Conf) -> Result<Value, String> {
    let (code, d) = post(c, "devicecode", &[("client_id", &c.client_id), ("scope", SCOPE)])?;
    let (200, Some(device)) = (code, d["device_code"].as_str()) else { return Err(why(&d)) };
    println!("Open   {}\nType   {}\nThen sign in with the account of the mailbox. This program waits.", d["verification_uri"].as_str().unwrap_or("?"), d["user_code"].as_str().unwrap_or("?"));
    let (mut pause, end) = (d["interval"].as_u64().unwrap_or(5), now() + d["expires_in"].as_i64().unwrap_or(900));
    while now() < end {
        std::thread::sleep(Duration::from_secs(pause));
        let (code, v) = match post(c, "token", &[("client_id", &c.client_id), ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"), ("device_code", device)]) { Ok(r) => r, Err(e) => { println!("{e}; it goes on"); continue } };
        match v["error"].as_str() { None if code == 200 => return Ok(v), Some("authorization_pending") => {} Some("slow_down") => pause += 5, _ => return Err(why(&v)) }
    }
    Err("the code is too old".into())
}
/// `mail-channel login`: signs in, stores the token, and opens the mailbox one time.
pub fn login(app: &App) -> i32 {
    let c = &app.cfg.oauth;
    let r = device(c).and_then(|v| locked(&app.dir).and_then(|_lock| store(&app.dir, c, &v, &Value::Null)).map_err(|e| match e { Fail::Login(e) | Fail::Net(e) => e }));
    if let Err(e) = r {
        eprintln!("The login did not work: {e}");
        // consent is missing: 65001, 65004 (declined), 90094 and 90095 (an administrator has to approve)
        if ["65001", "65004", "90094", "90095"].iter().any(|n| e.contains(n)) { eprintln!("The application has no consent for this mailbox. An administrator of the company can have to approve it."); }
        return 1;
    }
    println!("The login is stored.");
    match app.open(false).and_then(|(mut i, _)| i.command(&format!("EXAMINE {}", imap::quote(&app.cfg.folders[0])))) {
        Ok(_) => { println!("The mailbox opens, read-only."); 0 }
        Err(e) => { println!("The mailbox does not open: {e}"); 1 }
    }
}
