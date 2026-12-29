//! The way from the terminal `mail` to the orchestrator session: `hc send` into the terminal that the orchestrator file names.
//! hc puts a text of an agent terminal into <hc from="t12 mail">...</hc>, so that it is not the word of the user. It does that only for
//! a terminal that reports its state (OSC 7501), so this program reports, and sends nothing while hc does not know it.
//! An event is done when the session that took it has ended a turn: the number `turn` of `hc get` has gone up.
use crate::{App, Event, decide, now, show};
use serde_json::Value;
use std::io::Write;
use std::process::Command;
use std::time::Duration;
use std::{fs, thread};

/// Seconds after which a session that rests, and has not begun, did not take the text.
const NOT_TAKEN: i64 = 60;

pub fn hc(args: &[&str]) -> Option<Value> { Command::new("hc").args(args).output().ok().filter(|o| o.status.success()).map(|o| serde_json::from_slice(&o.stdout).unwrap_or_default()) }
fn s<'a>(v: &'a Value, p: &str) -> &'a str { v.pointer(p).and_then(Value::as_str).unwrap_or("") }

/// A Claude session that lives in a terminal.
struct Seen { turn: u64, state: String, title: String, /** its turn has ended, but a shell of it runs in the background: hc says "working" */ shells: bool }
fn look(terminal: &str) -> Result<Seen, String> {
    let v = hc(&["get", terminal]).ok_or(format!("터미널 {terminal} 없음"))?;
    // a session that has ended leaves its shell: a text would be a command there
    if v["state"] != "live" || s(&v, "/status/app") != "claude-code" { return Err(format!("터미널 {terminal}에 Claude 세션이 없음")); }
    Ok(Seen { turn: v["turn"].as_u64().unwrap_or(0), state: s(&v, "/status/state").into(), title: s(&v, "/title").into(), shells: s(&v, "/status/state") == "working" && s(&v, "/status/msg").contains(" still running") })
}
/// The lines `session=` and `hc=` of the orchestrator file.
pub fn orchestrator(app: &App) -> Result<(String, String), String> {
    let text = fs::read_to_string(&app.cfg.orchestrator).map_err(|_| "오케스트레이터 파일 없음")?;
    let of = |k: &str| text.lines().find_map(|l| l.strip_prefix(k)).unwrap_or("").trim().to_string();
    let t = of("hc=");
    if t.is_empty() || !t.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') { return Err("오케스트레이터 파일에 hc=가 없음".into()); }
    Ok((of("session="), t))
}
/// The terminal that gets the events now, and its session.
fn target(app: &App) -> Result<(String, Seen), String> {
    let (name, t) = orchestrator(app)?;
    let seen = look(&t)?;
    if !name.is_empty() && !seen.title.is_empty() && !seen.title.contains(&name) { return Err(format!("터미널 {t}의 세션이 오케스트레이터 파일과 다름")); }
    if seen.state == "blocked" { return Err(format!("터미널 {t}의 세션이 사람의 답을 기다림")); }
    Ok((t, seen))
}

/// Tells hc what this terminal is; without that a text would arrive as the words of the user.
pub fn report() { let mut o = std::io::stdout(); let _ = write!(o, "\x1b]7501;state=idle:app=mail\x1b\\").and_then(|_| o.flush()); }
fn known() -> bool {
    let me = std::env::var("HC_TERMINAL_ID").unwrap_or_default();
    let is = || !me.is_empty() && hc(&["get", &me]).is_some_and(|v| s(&v, "/status/app") == "mail");
    is() || { report(); thread::sleep(Duration::from_millis(500)); is() }
}
/// hc waits while a person has an unfinished draft in the input line, and refuses a session that asks a person. The turn in which the text went in.
fn send(terminal: &str, text: &str) -> Result<u64, String> {
    if !known() { return Err("hc가 이 터미널을 모름: 보내지 않음".into()); }
    let o = Command::new("timeout").args(["150", "hc", "send", terminal, text, "--json"]).output().map_err(|e| format!("hc: {e}"))?;
    let v: Value = serde_json::from_slice(&o.stdout).unwrap_or_default();
    v["turn"].as_u64().filter(|_| o.status.success()).ok_or(format!("hc가 글을 받지 않음: {}", s(&v, "/error/kind")))
}

/// What became of an event that a session took.
enum Fate { Open, Done, Again(i64) }
fn fate(e: &mut Event, again: i64) -> Fate {
    let Ok(l) = look(&e.to) else { return Fate::Again(now()) }; // the session or its terminal is gone
    if l.turn > e.turn {
        match l.state.as_str() {
            "blocked" => { e.turn = l.turn; Fate::Open } // the number goes up here too, and the turn goes on after the answer
            "idle" | "error" => Fate::Again((e.gave + again).max(now())), // the user has interrupted it, or it failed
            _ => Fate::Done,
        }
    } else if l.shells { if e.began { Fate::Done } else if now() - e.gave > NOT_TAKEN { Fate::Again(now()) } else { Fate::Open } }
    else if l.state == "working" { e.began = true; Fate::Open }
    else if l.state != "blocked" && now() - e.gave > NOT_TAKEN { Fate::Again(now()) }
    else { Fate::Open }
}

/// One round: which events are done, and one message for all lines that are due. A doubtful event goes along, and alone only after some hours.
pub fn round(app: &App) {
    if app.st().pending.is_empty() && now() % 10 != 0 { return; } // nothing to give: only the state of the way, now and then
    let given: Vec<Event> = app.st().pending.iter().filter(|p| !p.to.is_empty()).cloned().collect();
    for mut e in given {
        let (id, f) = (e.id.clone(), fate(&mut e, app.cfg.again));
        if let Fate::Done = f { app.handled(&[id]); continue; }
        if let Fate::Again(next) = f { e.to.clear(); e.next = next; show(format!("끝나지 않음, 다시 줌: {}", e.id)); }
        let mut st = app.st();
        let Some(p) = st.pending.iter_mut().find(|p| p.id == e.id) else { continue };
        if (&p.to, p.turn, p.began) != (&e.to, e.turn, e.began) { *p = e; app.save(&st); }
    }
    let to = target(app);
    let (terminal, seen) = match to { Ok(t) => t, Err(why) => { app.away(Some(why)); return } };
    let t = now();
    let ready = |p: &Event| !p.check && !p.when.is_empty() && p.to.is_empty() && p.next <= t;
    let mut out: Vec<Event> = { let st = app.st(); st.pending.iter().filter(|p| ready(p)).cloned().collect() };
    if !out.iter().any(|p| p.attempt > 0 || t - p.at >= if p.when == "send" { app.cfg.gather } else { app.cfg.wait }) { app.away(None); return; }
    out.sort_by_key(|p| p.when != "send");
    let turn = match send(&terminal, &decide::message(&out)) { Ok(n) => n, Err(why) => { app.away(Some(why)); thread::sleep(Duration::from_secs(5)); return } };
    app.away(None);
    let mut st = app.st();
    for p in st.pending.iter_mut().filter(|p| out.iter().any(|o| o.id == p.id)) {
        p.attempt += 1;
        (p.to, p.turn, p.gave, p.began) = (terminal.clone(), turn, now(), seen.state == "working" && !seen.shells);
        show(decide::screen(&decide::record(app, p, if p.attempt > 1 { "again" } else { "sent" }, "")));
    }
    app.save(&st); app.publish(&st);
}
