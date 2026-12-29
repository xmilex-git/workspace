//! The decisions mode: what the fields of an event decide, the questions of questions.json for a text that they do not decide, and
//! the one line for the orchestrator. The rules are those of the skill cubrid-orchestrate-notify (the sonnet mode), with its numbers
//! P1 to P21: when a rule changes, correct that text, this file and questions.json together.
//! To see what a change does: `mail-channel judge < events`, one event of state.json ("pending") on each line.
use crate::{App, Event, imap, mail, now};
use serde_json::{Value, json};
use std::sync::LazyLock;

static ASK: LazyLock<Value> = LazyLock::new(|| serde_json::from_str(include_str!("../questions.json")).expect("questions.json"));
const DAY: i64 = 86400;
const QUOTE_MAX: usize = 300;
pub const CANCELLED: &str = "CI 취소";
const GATE: &str = "TC Merge Gate 막힘";

/// One line of dropped.jsonl: what was not sent, or waits, and why. Its reader compares it with what should have come.
/// Of an unpublished security matter it holds no text.
pub fn record(app: &App, e: &Event, when: &str, why: &str) -> Value {
    let v: Value = if e.kind == "read" { serde_json::from_str(&e.content).unwrap_or_default() } else { Value::Null };
    json!({"at": now(), "when": when, "route": plain(&e.route), "by": name(&e.author), "label": e.label, "value": e.fact("judged"), "why": why, "text": if private(app, e) { "[private]".into() } else { cut(&plain(&words(e, &v)), 150) }, "url": url(&e.url)})
}
/// The lines of `mail-channel dropped`.
pub fn shown(v: &Value) -> String {
    let s = |k: &str| v[k].as_str().unwrap_or("");
    let at = mail_parser::DateTime::from_timestamp(v["at"].as_i64().unwrap_or(0) + 9 * 3600); // the time of Korea
    format!("{:02}-{:02} {:02}:{:02} {} [{}] {}, {}{}{}: \"{}\" {}", at.month, at.day, at.hour, at.minute, s("when"), s("route"), s("by"), if s("label").is_empty() { "-" } else { s("label") },
        if s("value").is_empty() { String::new() } else { format!(", needs {}", s("value")) }, if s("why").is_empty() { String::new() } else { format!(", {}", s("why")) }, s("text"), s("url"))
}
/// The same on the screen of the terminal `mail`, which cuts it at its width.
pub fn screen(v: &Value) -> String {
    let s = |k: &str| v[k].as_str().unwrap_or("");
    let what = match s("when") { "sent" => "보냄", "again" => "다시", "wait" => "보류", _ => "버림" };
    [what, &format!("[{}]", s("route")), s("by"), s("label"), s("value"), &format!("\"{}\"", s("text"))].iter().filter(|p| !p.is_empty()).copied().collect::<Vec<_>>().join(" ")
}
fn private(app: &App, e: &Event) -> bool { e.meta("private") == "yes" || app.cfg.private.iter().any(|p| e.content.contains(p.as_str()) || e.key.contains(p.as_str())) }

/// What went to the orchestrator in the last day: the service has no memory of its own.
#[derive(Clone)]
pub struct Told { pub matter: String, pub route: String, pub by: String, pub text: String, pub at: i64 }

enum When { Send, Wait, Drop, /** the text decides; the floor says that it is never dropped */ Ask(Place, bool) }
use When::*;
/// Whose text it is, seen from me: it says which answers count.
#[derive(Clone, Copy, PartialEq)]
enum Place { Own, Author, Reviewer, Assignee, Reporter, Watcher, Unknown }
struct Look { when: When, label: &'static str, /** the gist of the line, or why it is dropped */ gist: String }
fn look(when: When, label: &'static str, gist: impl Into<String>) -> Look { Look { when, label, gist: gist.into() } }
fn drop(why: &str) -> Look { look(Drop, "", why) }

/// One line without anything that could end it, close its quotation marks, or look like a tag, a line or an event. The message is typed into
/// a terminal: between double quotes nothing of it can act in a shell either.
pub fn plain(s: &str) -> String {
    let hidden = |c: char| matches!(c, '\u{ad}' | '\u{61c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{fe00}'..='\u{fe0f}' | '\u{feff}' | '\u{fff9}'..='\u{fffb}' | '\u{e0000}'..='\u{e0fff}');
    let s: String = s.chars().filter(|c| !hidden(*c)).map(|c| match c { '<' => '‹', '>' => '›', '[' => '［', ']' => '］', '"' | '“' | '”' | '`' => '\'', '$' => '＄', '\\' => '＼', '!' => '！', c if c.is_control() => ' ', c => c }).collect();
    mail::one(&s)
}
fn cut(s: &str, n: usize) -> String { if s.chars().count() <= n { s.into() } else { s.chars().take(n - 1).collect::<String>() + "…" } }
/// Up to the first character that a shell could read.
fn url(s: &str) -> String { s.chars().take_while(|c| c.is_ascii_alphanumeric() || ":/#?=._~%+-".contains(*c)).take(200).collect() }

/// The words of the writer: without the quoted lines, the first line of GitHub, the header of Jira, and tags.
fn words(e: &Event, v: &Value) -> String {
    let t = v["body"].as_str().map_or_else(|| if e.kind == "read" { e.content.clone() } else { e.content.split_once("\n\n").map_or(e.content.as_str(), |t| t.1).into() }, String::from);
    let t = if e.key.contains('#') { mail::re!(r"^(?:@\S+ [^\n]* this pull request\.|\S+ left a comment [^\n]*)\s*").replace(&t, "").into_owned() } else { mail::re!(r"(?s)^.*?\nRe: [^\n]*\n").replace(&t, "").replace("\nAdd Comment", "") };
    let t: String = t.lines().filter(|l| !l.starts_with('>')).map(|l| format!("{l}\n")).collect();
    mail::re!(r"(?s)<!--.*?-->|</?[A-Za-z][^>]*>").replace_all(&t.replace('‹', "<"), "").trim().into()
}
fn quote(words: &str) -> String {
    let t = mail::re!(r"(?s)```.*?(?:```|$)|\{(code|noformat)[^}]*\}.*?(?:\{(?:code|noformat)\}|$)").replace_all(words, " … ");
    let t = cut(&plain(&t), QUOTE_MAX);
    if t.is_empty() { String::new() } else { format!(": \"{t}\"") }
}
/// A name stands outside of the quotation marks: only letters, digits and a few marks of it.
fn name(s: &str) -> String { cut(&mail::one(&plain(s).chars().map(|c| if c.is_alphanumeric() || " -_.,［］".contains(c) { c } else { ' ' }).collect::<String>()), 40) }

/// The same matter gets the same word, whichever way it came.
fn matter(e: &Event, v: &Value, url: &str) -> String {
    let run = mail::re!(r"/actions/runs/(\d+)").captures(v["run"].as_str().unwrap_or(url)).map_or(String::new(), |r| r[1].into());
    match v["type"].as_str().unwrap_or("") {
        "review_request" => format!("request|{}|{}", e.key, v["reviewed_at"].as_str().unwrap_or("")),
        t @ ("jira_assigned" | "jira_assigned_unconfirmed") => format!("{t}|{}", e.key),
        "tc_gate_blocked" => format!("gate|{run}|{}", e.route), // a mail of the gate often does not know the PR
        _ if e.kind == "jira" && !commented(e) => format!("{}|{}", match (e.meta("mine"), e.meta("status")) { ("no", _) => "not mine", _ if e.fact("role") == "reporter" => "reported", (_, "Confirmed") => "jira_assigned", _ => "jira_assigned_unconfirmed" }, e.key),
        _ if e.kind == "ci" && e.meta("workflow") == mail::GATE => format!("gate|{run}|{}", e.route),
        _ if e.kind == "ci" => format!("ci|{}", e.key),
        _ => String::new(),
    }
}
fn commented(e: &Event) -> bool { ["Commented", "Comment Edited"].contains(&e.meta("action")) }

fn ci(e: &Event) -> Look {
    let failed: Vec<&str> = e.content.lines().filter_map(|l| l.strip_prefix("- ")).collect();
    let gist = quote(&format!("{} {}, attempt {}{}", e.meta("workflow"), e.meta("result"), e.meta("attempt"), if failed.is_empty() { String::new() } else { format!(", {}", failed.join(", ")) }));
    let result = e.meta("result");
    if e.meta("mine") == "no" { return drop("P6: the CI of another"); }
    if result.starts_with("cancel") { return look(Wait, CANCELLED, gist); } // a newer run of the same PR takes it away
    if result.starts_with("succe") { return look(Send, "CI green", gist); }
    if e.meta("merge_conflict") == "yes" { return look(Send, "CI 충돌", gist); }
    if e.meta("workflow") == mail::GATE { return look(Send, "확인 필요", format!("{GATE}{gist}")); }
    look(Send, "CI 실패", gist)
}
/// A change of a Jira issue. `Confirmed` starts work, another early status only an analysis (P5); a later one is for a look.
fn issue(e: &Event) -> Look {
    let status = e.meta("status");
    let title = format!("status {}{}", name(status), quote(e.content.lines().find(|l| !l.is_empty() && !l.starts_with("내 이슈인지") && !l.starts_with("PRIVATE")).unwrap_or("")));
    match (e.meta("mine"), status) {
        ("yes", _) if e.fact("role") == "reporter" => look(Send, "확인 필요", format!("내가 등록한 이슈, {title}")), // no assignment (P21)
        ("yes", "Confirmed") => look(Send, "새 배정", title),
        ("yes", "Open" | "Reopened" | "Analysis" | "Develop") => look(Send, "미확정 배정", title),
        ("yes", _) => look(Send, "확인 필요", format!("{title}{}", quote(&words(e, &Value::Null)))),
        ("no", _) => look(Send, "확인 필요", format!("이제 내 담당이 아님, {title}")),
        _ => look(Send, "확인 필요", format!("내 이슈인지 확인 못 함, {title}")),
    }
}
/// The types of the one read that are always sent.
fn known(e: &Event, v: &Value) -> Option<Look> {
    let s = |k: &str| v[k].as_str().map_or_else(|| v[k].to_string(), String::from);
    let list = |k: &str| v[k].as_array().map_or(String::new(), |a| a.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(", "));
    let (label, gist) = match v["type"].as_str()? {
        "ci_finished" => match v["result"].as_str()? {
            "conflict" => ("CI 충돌", quote(&list("conflict"))),
            "green" => ("CI green", url(&s("run"))),
            _ => ("CI 실패", format!("{} {}", quote(&list("failed_checks")), url(&s("run")))),
        },
        "tc_gate_blocked" => ("확인 필요", format!("{GATE} {}", url(&s("run")))),
        "tc_bot_merge_stopped" => return Some(look(Send, "확인 필요", format!("봇 TC 머지 실패{}", quote(&words(e, v))))),
        "approval_wait" => ("승인 대기", format!("{} weekdays, reviewers {}", name(&s("weekdays")), name(&list("reviewers")))),
        "approved_changed" => return Some(look(Send, "승인 뒤 변경", format!("{} to {}{}", name(&s("approved_commit")), name(&s("head")), quote(&words(e, v))))),
        "review_request" => {
            let also: Vec<&str> = v["also"].as_array().map_or(vec![], |a| a.iter().filter_map(|p| p["url"].as_str()).collect());
            let more = also.iter().map(|u| format!(" {}", url(u))).collect::<String>();
            return Some(look(Send, if v["incremental"] == true { "증분 리뷰 요청" } else { "첫 리뷰 요청" }, format!("{}{more}", quote(&s("title")))));
        }
        "jira_assigned" => return Some(look(Send, "새 배정", format!("status {}{}", name(&s("status")), quote(&s("summary"))))),
        "jira_assigned_unconfirmed" => return Some(look(Send, "미확정 배정", format!("status {}{}", name(&s("status")), quote(&s("summary"))))),
        _ => return None,
    };
    Some(look(Send, label, gist))
}
/// A review, a comment, a thread: who writes to whom is in the fields.
fn text(app: &App, e: &Event, v: &Value, words: &str) -> Look {
    let me = names(app).iter().any(|n| e.content.contains(*n));
    let gist = quote(words);
    if !e.key.contains('#') {
        if e.meta("mine") == "unknown" { return look(Ask(Place::Unknown, true), "확인 필요", if e.meta("action").is_empty() { gist } else { format!("내 이슈인지 확인 못 함{gist}") }); }
        let (role, about) = (e.fact("role"), if me { "names me" } else { "" });
        if !me && e.fact("to_other") == "yes" && role != "assignee" { return drop("P16: to another person"); }
        if !me && e.fact("by_assignee") == "yes" && role != "assignee" { return drop("P21: the assignee on an issue that I do not have"); }
        return look(Ask(match role { "assignee" => Place::Assignee, "reporter" => Place::Reporter, _ => Place::Watcher }, me), "확인 필요", format!("{about}{gist}"));
    }
    let own = match (v["kind"].as_str(), e.kind.as_str(), e.meta("mine")) { (Some(k), ..) => Some(k != "review"), (_, "review", _) => Some(false), (_, _, "yes") => Some(true), _ => None };
    // of a mail: its first line has the verdict, and its anchor says that it is a whole new review
    let first = e.content.split_once("\n\n").map_or("", |t| t.1);
    let verdict = v["state"].as_str().filter(|s| ["APPROVED", "CHANGES_REQUESTED"].contains(s)).or_else(|| (v.is_null() && first.starts_with('@')).then(|| mail::re!(r"^@\S+ (approved|requested changes on) this pull request\.").captures(first).map(|c| if &c[1] == "approved" { "APPROVED" } else { "CHANGES_REQUESTED" })).flatten());
    let whole = v["type"] == "review" || (v["type"] == "thread" && v.get("reply_to").is_some_and(Value::is_null)) || e.url.contains("#pullrequestreview-");
    match own {
        Some(true) if verdict.is_some() => look(Send, "리뷰", format!("{}{gist}", verdict.unwrap_or(""))),
        Some(true) if whole => look(Send, "리뷰", gist),
        Some(true) if mail::only_confirms(words) => drop("P20: an answer that only confirms"),
        Some(true) => look(Ask(Place::Own, false), "리뷰", gist),
        Some(false) if verdict.is_some() && !me => drop("P3: the verdict of another reviewer"),
        Some(false) if e.kind == "review" => look(Ask(Place::Author, true), "확인 필요", format!("PR 상태 확인 못 함{gist}")), // the read did not work
        Some(false) if v["by_pr_author"] == false => look(Ask(Place::Reviewer, me), "확인 필요", gist),
        Some(false) => look(Ask(Place::Author, me), "증분 리뷰 요청", gist),
        None => look(Ask(Place::Unknown, true), "확인 필요", gist),
    }
}
fn names(app: &App) -> [&str; 4] { [&app.cfg.github_login, &app.cfg.jira_user, &app.cfg.jira_name, &app.cfg.github_name] }

/// Asks the service; an error text holds no word of the input and no key.
fn call(app: &App, input: &Value, questions: &Value) -> Result<Value, String> {
    let key = app.api_key().ok_or("no key")?;
    let body = json!({"model": ASK["model"], "input": input.to_string(), "questions": questions}).to_string();
    let (code, b) = imap::post(&app.cfg.api_url, &format!("x-goog-api-key: {key}\r\n"), "application/json", &body).map_err(|e| e.to_string())?;
    let v: Value = serde_json::from_slice(&b).unwrap_or_default();
    if code != 200 || !v["answers"].is_object() { return Err(format!("HTTP {code} {}", v.pointer("/error/status").or(v.pointer("/error/code")).map_or(String::new(), Value::to_string))); }
    Ok(v["answers"].clone())
}
/// The least that the questions need. My names are one word, so that nobody has to know them.
fn input(app: &App, e: &Event, v: &Value, place: Place, words: &str) -> Value {
    let mut t = words.to_string();
    for n in names(app).into_iter().filter(|n| !n.is_empty()) { t = t.replace(&format!("[~{n}]"), "@READER").replace(&format!("@{n}"), "@READER").replace(n, "@READER"); }
    let what = if v["type"] == "thread" || e.url.contains("#discussion_r") { "a reply in a review thread" } else { "a review or comment" };
    let place_of = match place {
        Place::Own => format!("{what} on a pull request that the reader wrote"),
        Place::Author | Place::Reviewer => format!("{what} on a pull request that another developer wrote and the reader reviews"),
        Place::Assignee => "a comment on a JIRA issue that the reader works on".into(),
        Place::Reporter => "a comment on a JIRA issue that the reader reported and another person works on".into(),
        Place::Watcher => "a comment on a JIRA issue of other persons".into(),
        Place::Unknown => "a notification about a software project".into(),
    };
    let writer = if e.author.ends_with("[bot]") { "a bot" } else if place == Place::Author { "the author of the pull request" } else { "another person" };
    json!({"place": place_of, "writer": writer, "text": cut(&t, 6000)})
}
/// What the answers mean for me, from 0 (nothing) to 1.
fn weigh(place: Place, a: &Value) -> f64 {
    let p = |k: &str| a[k]["noul"].as_f64().unwrap_or(1.0);
    match place {
        Place::Own | Place::Assignee | Place::Unknown | Place::Watcher => p("open_point").max(p("request")),
        Place::Author => p("answered").max(p("request")),
        Place::Reviewer | Place::Reporter => p("request"), // P21: a report is for the assignee, only a question is for the reporter
    }
}

/// Decides the event: sets its label, its line, and `when` ("send" or "wait"), or gives the reason to drop it.
pub fn judge(app: &App, e: &mut Event) -> Option<String> {
    let v: Value = if e.kind == "read" { serde_json::from_str(&e.content).unwrap_or_default() } else { Value::Null };
    let words = words(e, &v);
    let private = private(app, e);
    let mut l = match e.kind.as_str() {
        "status" => look(Send, "수집 실패", quote(&e.content)),
        "ci" => ci(e),
        "jira" if !commented(e) && !e.meta("action").is_empty() => issue(e),
        _ => known(e, &v).unwrap_or_else(|| text(app, e, &v, &words)),
    };
    e.matter = matter(e, &v, &e.url);
    let mut note = String::new();
    e.label = l.label.into();
    if let Ask(place, floor) = l.when {
        l.when = if private { note = "private, not judged".into(); Send } else {
            match call(app, &input(app, e, &v, place, &words), &ASK["questions"]) {
                Err(why) => { app.api_away(Some(why)); l.gist += " (판정 없이 전달)"; note = "no answer".into(); Send }
                Ok(a) => {
                    app.api_away(None);
                    let (p, w) = (|k: &str| a[k]["noul"].as_f64().unwrap_or(0.0), weigh(place, &a));
                    note = format!("{w:.2}"); e.facts.push(("judged".into(), note.clone()));
                    if place == Place::Own && p("request") > p("open_point") { l.label = "확인 필요"; }
                    if !floor && matches!(place, Place::Assignee | Place::Watcher) && p("qa_review") >= 0.5 { return Some("P4: a QA review of test cases".into()); }
                    if w >= ASK["send"].as_f64().unwrap_or(0.6) && place != Place::Watcher { if repeats(app, e, &words) { Wait } else { Send } }
                    else if floor || w >= ASK["wait"].as_f64().unwrap_or(0.3) { Wait } else { return Some("the text asks nothing".into()); }
                }
            }
        };
    }
    let same = !e.matter.is_empty() && app.told_of(&e.matter, e.at - if e.kind == "ci" { 3600 } else { DAY });
    // the requests of one issue are one event: a PR in it that was not told yet keeps the event
    let also: Vec<String> = v["also"].as_array().map_or(vec![], |a| a.iter().map(|p| format!("request|{}|{}", p["pr"].as_str().unwrap_or(""), p["reviewed_at"].as_str().unwrap_or(""))).collect());
    let more = also.iter().any(|m| !app.told_of(m, e.at - DAY));
    match l.when {
        Drop => return Some(l.gist),
        _ if same && more => e.when = "wait".into(),
        // a run or a result of CI is new each time: only a cancelled run is old news beside another run
        _ if same && (e.kind != "ci" || l.label == CANCELLED || e.meta("workflow") == mail::GATE) => return Some("the same matter was told today".into()),
        // the TC PR of an engine PR whose request was told goes along; a second request for the same PR does not wait
        Send if v["type"] == "review_request" && v["incremental"] != true && app.requested(&e.route, &e.key, e.at - DAY) => e.when = "wait".into(),
        Send => e.when = "send".into(),
        _ => e.when = "wait".into(),
    }
    let route: String = e.route.chars().filter(|c| c.is_ascii_alphanumeric() || "-_.".contains(*c)).collect();
    let by = if ["ci", "status"].contains(&e.kind.as_str()) { String::new() } else { name(&e.author) };
    let space = if by.is_empty() || l.gist.is_empty() || l.gist.starts_with(':') { "" } else { ", " };
    // the command line of hc can be seen by every user of this host: an unpublished matter goes without its text
    if private { l.gist = String::new(); }
    e.label = l.label.into();
    e.line = format!("{}[{route}] {}: {by}{space}{} {}", if private { "[비공개] " } else { "" }, l.label, if by.is_empty() { l.gist.trim_start_matches(": ") } else { &l.gist }, url(&e.url));
    if !note.is_empty() && e.fact("judged").is_empty() { e.facts.push(("judged".into(), note)); }
    app.remember_told(Told { matter: e.matter.clone(), route: e.route.clone(), by: e.author.clone(), text: cut(&plain(&words), QUOTE_MAX), at: e.at });
    for m in also { app.remember_told(Told { matter: m, route: e.route.clone(), by: String::new(), text: String::new(), at: e.at }); }
    None
}
/// The writer was sent before today on the same route: does the new text bring anything? Not sure is no.
fn repeats(app: &App, e: &Event, words: &str) -> bool {
    let Some(before) = app.last_told(&e.route, &e.author, e.at - DAY) else { return false };
    let a = call(app, &json!({"earlier": before, "later": cut(words, 6000)}), &json!({"repeat": ASK["repeat"]}));
    a.is_ok_and(|a| a["repeat"]["noul"].as_f64().unwrap_or(0.0) >= ASK["repeat_from"].as_f64().unwrap_or(0.8))
}

/// The message of the events that go out together. A second text of the same writer on the same PR adds only its id; a verdict never hides.
pub fn message(events: &[Event]) -> String {
    let (mut labels, mut lines): (Vec<(&str, usize)>, Vec<(String, &Event, usize)>) = (vec![], vec![]);
    for e in events {
        match labels.iter_mut().find(|l| l.0 == e.label) { Some(l) => l.1 += 1, None => labels.push((&e.label, 1)) }
        let verdict = |e: &Event| ["APPROVED", "CHANGES_REQUESTED"].iter().any(|v| e.line.contains(&format!(", {v}")));
        let twin = |f: &Event| !e.author.is_empty() && !verdict(e) && !verdict(f) && !["ci", "status"].contains(&e.kind.as_str()) && f.key == e.key && f.label == e.label && f.author == e.author;
        match lines.iter_mut().find(|l| twin(l.1)) { Some(l) => { l.0 += &format!(" [{}]", e.id); l.2 += 1; } None => lines.push((format!("[{}]", e.id), e, 0)) }
    }
    let head = labels.iter().map(|l| format!("{} {}", l.0, l.1)).collect::<Vec<_>>().join(", ");
    let body: String = lines.iter().map(|(ids, e, more)| format!("\n{}{} {ids}", e.line, if *more > 0 { format!(" (외 {more}건)") } else { String::new() })).collect();
    format!("[notify] 알림 {}건: {head}{body}", events.len())
}

/// `mail-channel judge`: decides each event of stdin as the server would, and sends nothing. The order of the lines is the order of the day.
pub fn replay(app: &App) {
    for line in std::io::stdin().lines().map_while(Result::ok) {
        let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
        let mut e = Event::load(&v);
        if e.at == 0 { e.at = now(); }
        let why = judge(app, &mut e);
        println!("{}", json!({"id": e.id, "when": if why.is_some() { "drop" } else { &e.when }, "label": e.label, "why": why, "judged": e.fact("judged"), "line": e.line}));
    }
}
/// The author of the engine PR of a bot TC PR `tc/pr-<n>`.
pub fn engine_of(head: &str) -> Option<&str> { head.strip_prefix("tc/pr-").filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())) }
