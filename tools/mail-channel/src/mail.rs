//! What a mail is: the check of its origin, the filter of GitHub and Jira mails, and the text of the event.
use crate::{App, Cfg, Event, imap, now};
use mail_parser::{Message, MessageParser};
use std::hash::{Hash, Hasher};

macro_rules! re {
    ($s:expr) => {{ static R: std::sync::LazyLock<regex_lite::Regex> = std::sync::LazyLock::new(|| regex_lite::Regex::new($s).unwrap()); &*R }};
}
pub(crate) use re;
pub const GITHUB_FROM: &str = "notifications@github.com";
pub const NO_DKIM: &str = "github: no dkim=pass of github.com by the mail server";
const BODY_MAX: usize = 6000;
pub enum Verdict { Out(String), Give(Box<Event>) }
use Verdict::*;
fn out(s: &str) -> Verdict { Out(s.into()) }

pub fn one(s: &str) -> String { s.split_whitespace().collect::<Vec<_>>().join(" ") }
fn cut(s: &str, n: usize) -> String {
    if s.chars().count() <= n { s.into() } else { s.chars().take(n - 20).collect::<String>() + "\n[cut at the limit]" }
}

pub struct Mail<'a> { m: Message<'a>, headers: Vec<(String, String)>, pub subject: String, name: String, text: String }
impl<'a> Mail<'a> {
    pub fn parse(raw: &'a [u8]) -> Option<Mail<'a>> {
        let m = MessageParser::new().parse(raw)?;
        let headers = m.headers().iter().map(|h| (h.raw_name().trim().to_ascii_lowercase(), one(&String::from_utf8_lossy(h.raw_value())))).collect();
        let name = m.from().and_then(|f| f.first()).and_then(|f| f.name()).map(one).unwrap_or_default();
        // direction marks and blanks without a width can hide a text from the reader
        let text = m.body_text(0).unwrap_or_default().chars()
            .filter(|c| !matches!(*c, '\r' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{2069}' | '\u{feff}')).collect();
        Some(Mail { headers, subject: one(m.subject().unwrap_or("")), name, text, m })
    }
    fn all<'b>(&'b self, name: &'b str) -> impl Iterator<Item = &'b str> { self.headers.iter().filter(move |h| h.0 == name).map(|h| h.1.as_str()) }
    fn first(&self, name: &str) -> &str { self.headers.iter().find(|h| h.0 == name).map_or("", |h| h.1.as_str()) }
    pub fn id(&self) -> &str { self.m.message_id().unwrap_or("") }
    pub fn sender(&self) -> Option<String> {
        let from: Vec<_> = self.m.all_from().flat_map(|l| l.mailboxes().collect::<Vec<_>>()).collect();
        if from.len() != 1 || self.all("from").count() != 1 { return None; }
        from[0].address().map(|a| a.to_ascii_lowercase())
    }
    fn jira_name(&self) -> &str { self.name.trim_end_matches(" (JIRA)") }
    /// Why GitHub sent this mail: X-GitHub-Reason, or the words that Cc holds.
    fn reason(&self) -> String {
        let r = self.first("x-github-reason").to_ascii_lowercase();
        if !r.is_empty() { return r; }
        re!(r"([\w-]+)@noreply\.github\.com").captures(&self.all("cc").collect::<Vec<_>>().join(" ").to_ascii_lowercase()).map_or("no reason".into(), |c| c[1].to_string())
    }
    pub fn header_names(&self) -> Vec<String> {
        let mut v: Vec<String> = self.headers.iter().map(|h| h.0.clone()).collect();
        v.sort(); v.dedup(); v
    }
}

/// Does the topmost Authentication-Results say dkim=pass for this domain? It is of the own mail server; one below it came with the mail.
/// Exchange Online starts the value with its name, and one time in some hundred mails with the first result.
fn signed(value: &str, domain: &str) -> bool {
    let (mut plain, mut quoted, mut depth, mut chars) = (String::new(), false, 0, value.chars());
    while let Some(c) = chars.next() {
        match c {
            '\\' if quoted || depth > 0 => { chars.next(); }
            '"' if quoted => quoted = false,
            _ if quoted => {} // the sender chooses quoted text and comments
            '"' => { quoted = true; plain.push('_') }
            '(' => depth += 1,
            ')' if depth == 0 => return false,
            ')' => depth -= 1,
            _ if depth > 0 => {}
            c => plain.push(c),
        }
    }
    let first = plain.trim_start().split([' ', ';']).next().unwrap_or("");
    if quoted || depth > 0 || !(first.contains('=') || first.eq_ignore_ascii_case("mx.microsoft.com")) { return false; }
    plain.split(';').any(|p| re!(r"(?i)^\s*dkim=pass\b.*\bheader\.d=([\w.-]+)").captures(p).is_some_and(|d| d[1].eq_ignore_ascii_case(domain)))
}

fn no_tags(s: &str) -> String { re!(r"(?i)<(\s*/?\s*(?:channel|system-reminder)\b)").replace_all(s, "‹$1").into_owned() }
/// The query string of a URL can be a personal token.
fn clean_urls(s: &str) -> String {
    re!(r#"https?://[^\s<>"'\])]+"#).replace_all(s, |c: &regex_lite::Captures| {
        if c[0].contains("/unsubscribe") || c[0].contains("/notifications/beacon") { return "[link removed]".into(); }
        let (url, anchor) = c[0].split_once('#').unwrap_or((&c[0], ""));
        let url = url.split('?').next().unwrap_or("");
        if !anchor.is_empty() && anchor.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') { format!("{url}#{anchor}") } else { url.into() }
    }).into_owned()
}
pub fn body(text: &str) -> String {
    let low = text.to_ascii_lowercase(); // keeps the byte positions
    let end = ["reply to this email directly", "this message was sent by atlassian jira"].iter().filter_map(|e| low.find(e)).min().unwrap_or(text.len());
    let t = no_tags(&clean_urls(&text[..end]));
    let t = re!(r"\n{3,}").replace_all(&re!(r"[ \t]+\n").replace_all(&t, "\n"), "\n\n").into_owned();
    t.trim().trim_end_matches("--").trim().into()
}
fn strip_html(h: &str) -> String {
    let t = re!(r"(?is)<(?:style|script)\b.*?</(?:style|script)>|<[^>]*>").replace_all(h, " ").into_owned();
    let t = re!(r"&#(\d+);").replace_all(&t, |c: &regex_lite::Captures| c[1].parse().ok().and_then(char::from_u32).unwrap_or(' ').to_string()).into_owned();
    one(&t.replace("&nbsp;", " ").replace("&middot;", "·").replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&amp;", "&"))
}
/// An answer in my thread that only says "확인했습니다": each part of it after a quote starts so, and no word asks or limits (P20).
pub fn only_confirms(text: &str) -> bool {
    let (mut start, mut any) = (true, false);
    for l in text.lines().map(str::trim).filter(|l| !l.is_empty() && !l.ends_with(" commented on this pull request.")) {
        if l.starts_with('>') { start = true; continue; }
        if start && !l.starts_with("확인했습니다") { return false; }
        (start, any) = (false, true);
        if ["?", "부탁", "주세요", "주시", "바랍", "다만", "그런데", "하지만", "아직", "그러나", "같습니다만"].iter().any(|w| l.contains(w)) { return false; }
    }
    any
}
/// An hc terminal name of at most 32 characters.
pub fn route(title: &str, repo: &str, n: &str) -> String {
    if let Some(m) = re!(r"(?i)\bCBRD-(\d+)").captures(title) { return format!("cbrd-{}", &m[1]); }
    let r = repo.rsplit('/').next().unwrap_or(repo);
    let r = match r { "cubrid" => "c", "cubrid-testcases" => "tc", "cubrid-testcases-private-ex" => "pex", r => r };
    format!("pr-{r}-{n}").chars().take(32).collect()
}

pub const GATE: &str = "TC Merge Gate";
fn ci_mail(app: &App, m: &Mail) -> Verdict {
    let Some(s) = re!(r"(?i)^(?:Re: )?\[([\w.-]+/[\w.-]+)\] (?:PR )?Run ([^:]+): (.+)$").captures(&m.subject) else { return unknown(m, "github", "ci", &m.name) };
    let (repo, result) = (&s[1], s[2].to_ascii_lowercase());
    let w = re!(r"^(.*?)(?:, Attempt #(\d+))? - (.+) \([0-9a-f]+\)$").captures(&s[3]);
    let (workflow, attempt, branch) = w.as_ref().map_or((&s[3], 1, ""), |w| (w.get(1).unwrap().as_str(), w.get(2).map_or(1, |a| a.as_str().parse().unwrap_or(1)), w.get(3).unwrap().as_str()));
    let (main, good, cancelled) = (workflow == app.cfg.ci_workflow, result.starts_with("succe"), result.starts_with("cancel"));
    if result == "skipped" { return out("ci: skipped run"); }
    if !main && (good || cancelled) { return out("ci: a workflow beside the main one did not fail"); }
    // the PR number is only in the html
    let html = strip_html(&m.m.body_html(0).unwrap_or_default());
    let all = format!("{} {html}", one(&m.text));
    let pr = re!(r"\bPR #(\d+) · (.*?)(?:: (?:All|Some|No)\b| / |$)").captures(&all);
    let (n, title) = pr.as_ref().map_or(("", ""), |p| (p.get(1).unwrap().as_str(), p.get(2).unwrap().as_str()));
    let key = if n.is_empty() { repo.to_string() } else { format!("{repo}#{n}") };
    let mine = !n.is_empty() && app.is_mine(&key);
    // GitHub sends the mail of a run to the one who started it, with that name; X-GitHub-Sender can be another person
    if m.name != app.cfg.github_name && !mine { return out("ci: run of another"); }
    // no mail tells of a PR that I opened after the last read, so a PR that is not in the list is "unknown" and not "no"
    let whose = if mine { "yes" } else if app.watched(&key) == Some(false) { "no" } else { "unknown" };
    let run = re!(r"https://github\.com/[\w.-]+/[\w.-]+/actions/runs/(\d+)").captures(&all);
    let jobs: Vec<(&str, &str)> = m.text.lines().filter_map(|l| {
        let c = re!(r"^\s*\* (.+?) (timed out|startup failure|action required|[a-z]+) \(\d+ annotations?\)\s*$").captures(l)?;
        Some((c.get(1).unwrap().as_str(), c.get(2).unwrap().as_str()))
    }).collect();
    if good && (n.is_empty() || !jobs.iter().any(|j| j.1 == "succeeded" && j.0 != "gate")) { return out("ci: a success that tested nothing"); }
    let bad: Vec<_> = jobs.iter().filter(|j| !["succeeded", "skipped"].contains(&j.1)).collect();
    let mut t = format!("Run {result}: {workflow}{}\n", if attempt > 1 { format!(", attempt {attempt}") } else { String::new() });
    t += &if n.is_empty() { format!("no PR number; branch or title: {branch}\n") } else { format!("PR {key} {title}\n") };
    if !bad.is_empty() { t += "Jobs that did not succeed:\n"; for (j, s) in &bad { t += &format!("- {j}: {s}\n"); } }
    let mut t = no_tags(&clean_urls(&t));
    if bad.is_empty() && !good { t += &format!("No failed job found in the mail:\n{}", cut(&body(&m.text), BODY_MAX - t.chars().count().min(BODY_MAX - 500))); }
    let conflict = bad.len() == 1 && bad[0].0 == "merge" && bad[0].1 == "failed";
    let yes = |b| if b { "yes" } else { "no" };
    Give(Box::new(Event { kind: "ci".into(), route: route(if n.is_empty() { branch } else { title }, repo, if n.is_empty() { "run" } else { n }), key, author: "CI".into(),
        url: run.as_ref().map_or(String::new(), |r| r[0].into()), content: t.trim().into(),
        meta: vec![("result".into(), result), ("workflow".into(), workflow.into()), ("attempt".into(), attempt.to_string()),
            ("mine".into(), whose.into()), ("merge_conflict".into(), yes(conflict).into())],
        ids: run.filter(|_| main).map(|r| format!("run|{}|{}", &r[1], if good { "green" } else { "failed" })).into_iter().collect(), rerun: attempt > 1,
        // one push to TC develop turns the gates of all my PRs red within seconds: they go out together (P20)
        next: if workflow == GATE { now() + app.cfg.review_wait } else { 0 }, ..Default::default() }))
}

/// What only the sender and the recipient decide: the text of such a mail is never fetched. A mailbox can get the mails of another
/// GitHub account, for every PR.
pub fn not_for_me(c: &Cfg, m: &Mail) -> Option<&'static str> {
    match m.sender() {
        Some(a) if a == GITHUB_FROM => (!m.first("x-github-recipient").eq_ignore_ascii_case(&c.github_login)).then_some("github: X-GitHub-Recipient is not me"),
        Some(a) if a == c.jira_from => if !m.subject.contains("[JIRA]") { Some("other mail") } else { (m.jira_name() == c.jira_name).then_some("jira: my own activity") },
        _ => Some("other mail"),
    }
}

/// A mail for me that no rule knows: the notifier judges it.
fn unknown(m: &Mail, kind: &str, repo: &str, author: &str) -> Verdict {
    let key = re!(r"\b[A-Z][A-Z0-9]*-\d+\b").find(&m.subject).map_or(repo, |k| k.as_str());
    Give(Box::new(Event { kind: kind.into(), route: key.rsplit('/').next().unwrap_or(key).to_ascii_lowercase().chars().take(32).collect(), key: key.into(), author: author.into(),
        content: format!("{}\n\n{}", no_tags(&m.subject), cut(&body(&m.text), BODY_MAX)), meta: vec![("mine".into(), "unknown".into())], ..Default::default() }))
}

fn github_mail(app: &App, m: &Mail) -> Verdict {
    let c = &app.cfg;
    if !signed(m.first("authentication-results"), "github.com") { return out(NO_DKIM); }
    let repo = re!(r"(?i)^(?:Re: )?\[([\w.-]+/[\w.-]+)\]").captures(&m.subject).map_or("", |r| r.get(1).unwrap().as_str());
    if c.ignored.iter().any(|i| i.eq_ignore_ascii_case(repo)) { return out("github: a repository that the reader ignores"); }
    // why GitHub sent it: "Author <author@noreply.github.com>" in Cc, and the same words in X-GitHub-Reason
    let cc = m.all("cc").collect::<Vec<_>>().join(" ").to_ascii_lowercase();
    let reasons = m.first("x-github-reason").to_ascii_lowercase();
    let because = |r: &str| cc.contains(&format!("{r}@noreply.github.com")) || reasons.split(';').any(|x| x.trim() == r);
    if because("ci_activity") || re!(r"(?i)^(?:Re: )?\[[^\]]+\] (?:PR )?Run [^:]+: ").is_match(&m.subject) { return ci_mail(app, m); }
    // a shown name can be chosen by anybody: the login decides when the mail has it
    let login = m.first("x-github-sender");
    let author = if login.is_empty() { m.name.as_str() } else { login };
    let by_me = if login.is_empty() { m.name == c.github_name } else { login.eq_ignore_ascii_case(&c.github_login) };
    let Some(s) = re!(r"(?i)^(Re: )?\[([\w.-]+/[\w.-]+)\] (.*) \(PR #(\d+)\)$").captures(&m.subject) else { return if by_me { out("github: my own activity") } else { unknown(m, "github", re!(r"^(?:Re: )?\[([\w.-]+/[\w.-]+)\]").captures(&m.subject).map_or("github", |r| r.get(1).unwrap().as_str()), author) } };
    let (repo, title, n) = (&s[2], &s[3], &s[4]);
    let key = format!("{repo}#{n}");
    if by_me {
        if s.get(1).is_none() { app.add_mine(&key); }
        return out("github: my own activity");
    }
    if m.id().contains("/push/") { return out("github: a push asks nothing"); }
    let text = body(&m.text);
    // by what it says, not by its name: another comment of the same bot can be a stopped merge
    if author == "github-actions[bot]" && c.routine.iter().any(|r| text.chars().take(200).collect::<String>().contains(r.as_str())) { return out("github: a routine comment of the bot"); }
    if re!(r"^/run\b[^\n]*$").is_match(&text) { return out("github: a CI command asks nothing"); }
    if because("author") { app.add_mine(&key); }
    let tc_of = re!(r"^TC changes for PR ([\w.-]+/[\w.-]+#\d+)").captures(title).map(|t| t[1].to_string());
    let watched = app.watched(&key);
    if watched == Some(false) { return out("github: PR of another"); }
    let mine = app.is_mine(&key) || tc_of.as_ref().is_some_and(|k| app.is_mine(k));
    let review = !mine; // GitHub mails me about the PR of another only when I take part in it: the read of that PR decides
    if mine && m.id().contains("/issue_event/") { return out("github: a change of state asks nothing"); }
    // a new inline comment quotes the diff from its "@@" line on, an answer in a thread quotes it without that line
    let quotes = m.text.lines().any(|l| l.starts_with("> ")) && !m.text.lines().any(|l| l.starts_with("> @@"));
    if mine && quotes && only_confirms(&text) { return out("github: an answer that only confirms"); }
    let id = re!(r"/pull/\d+/(?:c|review/)(\d+)@").captures(m.id()).map(|i| i[1].to_string());
    let anchor = re!(r"(?is)view it on GitHub.*?(#(?:issuecomment-|pullrequestreview-|discussion_r)(\d+))").captures(&m.text);
    let mut ids: Vec<String> = id.into_iter().chain(anchor.as_ref().map(|a| a[2].to_string())).map(|i| format!("gh|{i}")).collect();
    ids.dedup();
    Give(Box::new(Event { kind: if review { "review" } else { "github" }.into(), route: route(title, repo, n), key, author: author.into(),
        url: format!("https://github.com/{repo}/pull/{n}{}", anchor.as_ref().map_or("", |a| a.get(1).unwrap().as_str())),
        content: format!("{}\n\n{}", no_tags(title), cut(&text, BODY_MAX)),
        meta: vec![("mine".into(), if mine { "yes" } else { "no" }.into()), ("answer".into(), if quotes { "yes" } else { "no" }.into()), ("pr_kind".into(), if tc_of.is_some() { "tc" } else if mine { "mine" } else { "review" }.into()), ("reason".into(), m.reason())],
        // the state of a PR that I review is not in the mail: one read for all its mails of a minute
        check: review, next: if review { now() + c.review_wait } else { 0 }, ids, ..Default::default() }))
}

#[derive(Clone)]
pub struct Issue { pub assignee: String, pub assignee_shown: String, pub reporter: String, pub status: String }

/// The changed fields of a Jira mail: name, old value, new value. Each is a row; the parts of a value are marked by their class.
fn changes(html: &str) -> Vec<(String, String, String)> {
    re!(r"(?is)<th[^>]*>\s*([^<:]+):\s*</th>\s*<td[^>]*>(.*?)</td>").captures_iter(html).filter(|r| &r[1] != "Change By").map(|r| {
        let side = |not: &str| one(&re!(r#"(?is)<span class="diff(\w+)"[^>]*>(.*?)</span>"#).captures_iter(&r[2]).filter(|s| &s[1] != not).map(|s| strip_html(&s[2])).collect::<Vec<_>>().join(" "));
        (r[1].to_string(), side("addedchars"), side("removedchars"))
    }).collect()
}
/// To Open or Confirmed from a later status, or from Resolved and later back to the work. A status that is not known here counts as back.
fn went_back(old: &str, new: &str) -> bool {
    let rank = |s: &str| ["Open", "Reopened", "Confirmed", "Analysis", "Develop", "Handover", "Resolved", "Test", "Tested", "Closed"].iter().position(|x| *x == s);
    match (rank(old), rank(new)) { (Some(o), Some(n)) => (n <= 2 && o > n) || (o >= 6 && n <= 5) || (new == "Reopened" && o != n), _ => old != new }
}

fn jira_mail(app: &App, m: &Mail) -> Verdict {
    let c = &app.cfg;
    let Some(s) = re!(r"^(?:Re: )?\[JIRA\] (?:([A-Z][A-Za-z ]+): )?\(([A-Z][A-Z0-9]*-\d+)\) (.*)$").captures(&m.subject) else { return unknown(m, "jira", "jira", &m.name) };
    let (action, key, title) = (s.get(1).map_or("Updated", |a| a.as_str()), &s[2], &s[3]);
    let name = m.jira_name();
    let text = body(&m.text);
    if let Some(why) = app.seen_before(m, key, &text) { return Out(why); } // before Jira is asked
    let comment = ["Commented", "Comment Edited"].contains(&action);
    let names_me = text.contains(&c.jira_name) || text.contains(&format!("[~{}]", c.jira_user));
    // of the updates: a new assignee, Confirmed, my name; and for an issue that I have or reported, an end without a fix, a way back, a change that has no row
    let (fields, plain) = (changes(&m.m.body_html(0).unwrap_or_default()), ["Assigned", "Created"].contains(&action));
    let field = |f: &str| fields.iter().find(|c| c.0 == f);
    let no_row = !comment && !plain && fields.is_empty();
    let turn = no_row || !comment && (field("Status").is_some_and(|s| went_back(&s.1, &s.2)) || field("Resolution").is_some_and(|r| !["", "Fixed", "Unresolved"].contains(&r.2.as_str())));
    if !comment && !plain && !turn && !names_me && field("Assignee").is_none() && field("Status").is_none_or(|s| s.2 != "Confirmed") { return out("jira: an update that asks nothing"); }
    let issue = app.jira_issue(key, !comment);
    let watched = app.watched(key);
    let mine = match (&issue, watched) {
        (_, Some(w)) => Some(w),
        (Some(i), _) if comment || turn => Some(i.assignee == c.jira_user || i.reporter == c.jira_user),
        (Some(i), _) => Some(i.assignee == c.jira_user),
        (None, _) => None,
    };
    if mine == Some(false) && !(names_me && watched.is_none()) { return out("jira: issue of another"); }
    // the words of the assignee on an issue that I only reported, also a new description: that person has the work (P21)
    if (comment || no_row) && !names_me && watched.is_none() && issue.as_ref().is_some_and(|i| i.assignee != c.jira_user && i.assignee_shown == name) { return out("jira: the assignee on an issue that I only reported"); }
    let status = issue.as_ref().map_or("", |i| i.status.as_str());
    if !comment && !turn && issue.as_ref().is_some_and(|i| i.reporter == c.jira_user) && status != "Confirmed" { return out("jira: my own issue before its triage"); }
    let private = c.private.iter().any(|p| key.starts_with(p.as_str()));
    let when = m.m.date().map_or_else(now, |d| d.to_timestamp());
    let content = format!("{}{}{}\n\n{}", if mine.is_none() { "내 이슈인지 확인 못 함\n" } else { "" }, if private { "PRIVATE: unpublished security matter\n" } else { "" }, no_tags(title), cut(&text, BODY_MAX));
    Give(Box::new(Event { kind: "jira".into(), route: key.to_ascii_lowercase(), key: key.into(), author: name.into(), url: format!("{}/browse/{key}", c.jira_url), content,
        meta: vec![("action".into(), action.into()), ("status".into(), status.into()), ("mine".into(), match mine { Some(true) => "yes", Some(false) => "no", None => "unknown" }.into()),
            ("names_me".into(), if names_me { "yes" } else { "no" }.into()), ("private".into(), if private { "yes" } else { "no" }.into())],
        facts: jira_facts(c, issue.as_ref(), name, &m.m.body_html(0).unwrap_or_default()),
        // in the decisions mode also the comment that came with another change: the read would bring it again. The change itself is
        // always news, also when the same person wrote a comment a moment before
        rerun: !comment,
        ids: if comment || (c.decisions() && text.lines().skip(1).take_while(|l| !l.contains(&format!(" / {key}"))).any(|l| !l.trim().is_empty())) { vec![format!("jira|{key}|{name}|{when}")] } else { vec![] }, ..Default::default() }))
}

/// Who has the issue, and to whom the comment speaks: a mention in the text has another form than the name of the writer in the head of the mail.
fn jira_facts(c: &Cfg, issue: Option<&Issue>, name: &str, html: &str) -> Vec<(String, String)> {
    let Some(i) = issue else { return vec![] };
    let to: Vec<String> = re!(r#"<a href="[^"]*ViewProfile\.jspa\?name=([^"&]+)" class="user-hover""#).captures_iter(html).map(|m| m[1].to_string()).collect();
    facts(if i.assignee == c.jira_user { "assignee" } else if i.reporter == c.jira_user { "reporter" } else { "" }, !name.is_empty() && i.assignee_shown == name, !to.is_empty() && !to.contains(&c.jira_user))
}
pub fn facts(role: &str, by_assignee: bool, to_other: bool) -> Vec<(String, String)> {
    let yes = |b| if b { "yes" } else { "no" }.to_string();
    vec![("role".into(), role.into()), ("by_assignee".into(), yes(by_assignee)), ("to_other".into(), yes(to_other))]
}

pub fn hash(key: &str, text: &str) -> u64 {
    let mut h = std::hash::DefaultHasher::new();
    (key, one(text)).hash(&mut h); h.finish()
}

pub fn judge(app: &App, m: &Mail) -> Verdict {
    if let Some(why) = not_for_me(&app.cfg, m) { return out(why); }
    let github = m.sender().is_some_and(|a| a == GITHUB_FROM);
    let r = if github { github_mail(app, m) } else { jira_mail(app, m) };
    if github && let Out(why) = r { return Out(format!("{why} [{}]", m.reason())); }
    if let Give(e) = &r {
        let text = body(&m.text);
        if e.kind != "jira" && let Some(why) = app.seen_before(m, &e.key, &text) { return Out(why); }
        app.remember(m, &e.kind, &e.key, &text);
    }
    r
}

pub fn jira_read(url: &str, key: &str, user: &str, pass: &str) -> Result<(u16, Option<Issue>), imap::Error> {
    let (code, b) = imap::http(&format!("{url}/rest/api/2/issue/{key}?fields=assignee,reporter,status"), Some((user, pass)), None)?;
    let v: serde_json::Value = serde_json::from_slice(&b).unwrap_or_default();
    let f = &v["fields"];
    let s = |v: &serde_json::Value| v["name"].as_str().unwrap_or("").to_string();
    Ok((code, (code == 200 && f.is_object()).then(|| Issue { assignee: s(&f["assignee"]), assignee_shown: f["assignee"]["displayName"].as_str().unwrap_or("").into(), reporter: s(&f["reporter"]), status: s(&f["status"]) })))
}
