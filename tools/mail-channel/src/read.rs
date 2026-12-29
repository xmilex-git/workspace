//! What no mail brings: one read of GitHub and Jira when the orchestrator starts (`catch-up`), and one read of a PR that I
//! review when mails about it came. Never by a timer. read.json holds what the last read has seen.
use crate::{App, Event, imap, now};
use mail_parser::DateTime;
use serde_json::{Map, Value, json};
use std::collections::BTreeSet;
use std::process::Command;

const PR: &str = "fragment P on PullRequest { id number title url headRefOid headRefName updatedAt isDraft createdAt state viewerSubscription
  timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) { nodes { ... on ReadyForReviewEvent { createdAt } } }
  author { __typename login } repository { nameWithOwner }
  commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 80) { nodes { __typename
    ... on CheckRun { name conclusion detailsUrl } ... on StatusContext { context state targetUrl description } } } } } } }
  reviews(last: 30) { nodes { id fullDatabaseId author { __typename login } state body submittedAt commit { oid } } }
  comments(last: 30) { nodes { id fullDatabaseId author { __typename login } createdAt body } }
  reviewThreads(last: 50) { nodes { comments(last: 10) { nodes { id fullDatabaseId pullRequestReview { fullDatabaseId } author { __typename login } createdAt body path replyTo { author { login } } } } } }
  reviewRequests(first: 20) { nodes { requestedReviewer { ... on User { login } } } } }";
/// The page sizes make the price of a query, so a search asks only this; a PR is read in full when it has moved.
const LIGHT: &str = "id number url title updatedAt viewerSubscription repository { nameWithOwner }";
const ENGINE: &str = "CUBRID/cubrid";
const TC: [&str; 2] = ["cubrid-testcases", "cubrid-testcases-private-ex"];
/// The status description of a CI run that could not merge its base branch, and the comment of TC Pin on a merge that stopped.
const CONFLICT: &str = "conflict with ";
const STOPPED: &str = "<!-- tc-pin stopped ";
const TC_GATE: &str = "Check TC PRs";
/// Weekdays that my ready, green engine PR may wait without a decision of a reviewer.
const WAIT_DAYS: i64 = 2;

type Res<T> = Result<T, String>;
fn s<'a>(v: &'a Value, p: &str) -> &'a str { v.pointer(p).and_then(Value::as_str).unwrap_or("") }
fn list<'a>(v: &'a Value, p: &str) -> &'a [Value] { v.pointer(p).and_then(Value::as_array).map_or(&[], Vec::as_slice) }
fn cut(t: &str, n: usize) -> String { t.chars().take(n).collect() }
fn key_of(p: &Value) -> String { format!("{}#{}", s(p, "/repository/nameWithOwner"), p["number"]) }
fn time(t: &str) -> i64 { DateTime::parse_rfc3339(t).map_or(0, |d| d.to_timestamp()) }

fn graphql(query: &str) -> Res<Value> {
    let o = Command::new("timeout").args(["60", "gh", "api", "graphql", "-f", &format!("query={query}")]).output().map_err(|e| format!("gh: {e}"))?;
    if !o.status.success() { return Err(format!("gh: {}", cut(&String::from_utf8_lossy(&o.stderr), 300))); }
    let mut v: Value = serde_json::from_slice(&o.stdout).map_err(|e| format!("gh: {e}"))?;
    Ok(v["data"].take())
}
/// Only a key of this form goes into a query.
fn full_alias(i: usize, key: &str) -> Option<String> {
    let (repo, n) = key.strip_prefix("CUBRID/")?.split_once('#')?;
    let ok = !repo.is_empty() && repo.bytes().all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b)) && !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit());
    ok.then(|| format!("f{i}: repository(owner: \"CUBRID\", name: \"{repo}\") {{ pullRequest(number: {n}) {{ ...P }} }}"))
}
fn read_full(app: &App, keys: &[String]) -> Res<Vec<(String, Value)>> {
    if keys.is_empty() { return Ok(vec![]); }
    let q: Vec<String> = keys.iter().enumerate().filter_map(|(i, k)| full_alias(i, k)).collect();
    let mut d = graphql(&format!("query {{ {} }}\n{PR}", q.join("\n")))?;
    let mut prs: Vec<(String, Value)> = keys.iter().enumerate().map(|(i, k)| (k.clone(), d[format!("f{i}")]["pullRequest"].take())).filter(|x| x.1.is_object()).collect();
    if app.cfg.decisions() { real_authors(&mut prs); }
    Ok(prs)
}
/// The author of a TC PR of the sync bot is the author of its engine PR: with that name the rules of who writes to whom hold there too.
/// Without an answer the bot stays, and the text decides.
fn real_authors(prs: &mut [(String, Value)]) {
    let of = |p: &Value| Some(s(p, "/headRefName")).filter(|_| s(p, "/author/__typename") == "Bot").and_then(crate::decide::engine_of).map(String::from);
    let q: BTreeSet<String> = prs.iter().filter_map(|p| of(&p.1)).map(|n| format!("e{n}: repository(owner: \"CUBRID\", name: \"cubrid\") {{ pullRequest(number: {n}) {{ author {{ __typename login }} }} }}")).collect();
    if q.is_empty() { return; }
    let Ok(d) = graphql(&format!("query {{ {} }}", q.into_iter().collect::<Vec<_>>().join("\n"))) else { return };
    for (_, p) in prs { if let Some(a) = of(p).map(|n| &d[format!("e{n}")]["pullRequest"]["author"]).filter(|a| a.is_object()) { p["author"] = a.clone(); } }
}

struct Item<'a> { id: &'a str, kind: &'static str, author: &'a Value, created: &'a str, body: &'a str, reply_to: Option<&'a str>, extra: Value, ids: Vec<String> }
fn items(pr: &Value) -> Vec<Item<'_>> {
    let id = |v: &Value| v["fullDatabaseId"].as_str().map(|n| format!("gh|{n}"));
    let one = |v, kind, at, extra| Item { id: s(v, "/id"), kind, author: &v["author"], created: s(v, at), body: s(v, "/body"), reply_to: None, extra, ids: id(v).into_iter().collect() };
    let mut out: Vec<Item> = list(pr, "/reviews/nodes").iter().map(|r| one(r, "review", "/submittedAt", json!({"state": r["state"]}))).collect();
    out.extend(list(pr, "/comments/nodes").iter().map(|c| one(c, "comment", "/createdAt", json!({}))));
    for c in list(pr, "/reviewThreads/nodes").iter().flat_map(|t| list(t, "/comments/nodes")) {
        let mut i = one(c, "thread", "/createdAt", json!({"path": c["path"]}));
        i.reply_to = c.pointer("/replyTo/author/login").and_then(Value::as_str);
        i.ids.extend(id(&c["pullRequestReview"])); // one mail holds a whole review
        out.push(i);
    }
    out
}
/// Another reviewer speaks to me: my name, an answer in my thread, or my words quoted. All else of them is for the author (P3, P20).
fn speaks_to_me(i: &Item, all: &[Item], me: &str) -> bool {
    let quoted = || i.body.lines().filter(|l| l.starts_with('>')).map(|l| l.trim_start_matches(['>', ' ']).trim()).filter(|q| q.chars().count() >= 20).any(|q| all.iter().any(|o| s(o.author, "/login") == me && o.body.contains(q)));
    i.body.contains(me) || i.reply_to == Some(me) || quoted()
}
/// The author of the PR answers another reviewer: a reply in their thread, or a comment that quotes them (P14).
fn answers_other(i: &Item, all: &[Item], me: &str, author: &str) -> bool {
    if i.kind == "thread" { return i.reply_to.is_some_and(|r| r != me && r != author); }
    let quoted = i.body.lines().filter(|l| l.starts_with('>')).map(|l| l.trim_start_matches(['>', ' ']).trim()).find(|q| q.chars().count() >= 20);
    quoted.is_some_and(|q| all.iter().any(|o| ![me, author].contains(&s(o.author, "/login")) && o.body.contains(q)))
}
/// Weekdays after the first day up to the second one, in Korea. shortcut: public holidays count; add a list if one wakes the user for nothing.
fn weekdays(from: i64, to: i64) -> i64 {
    let day = |t: i64| (t + 9 * 3600).div_euclid(86400);
    (day(from) + 1..=day(to)).filter(|d| !matches!((d + 4).rem_euclid(7), 0 | 6)).count() as i64 // 1970-01-01 was a Thursday
}

/// The events of one PR since `prev`, and its new record. The rules are those of the notifier skill.
fn pr_events(app: &App, pr: &Value, kind: &str, prev: &Value, told: &BTreeSet<String>, out: &mut Vec<Event>) -> Value {
    let (me, key, author) = (app.cfg.github_login.as_str(), key_of(pr), s(pr, "/author/login"));
    let (repo, n) = key.split_once('#').unwrap_or((&key, ""));
    let (head, route) = (s(pr, "/headRefOid"), crate::mail::route(s(pr, "/title"), repo, n));
    let base = json!({"route": route, "pr": key, "url": pr["url"], "title": pr["title"], "kind": kind});
    let mut give = |by: &str, ids: Vec<String>, more: Value| {
        let mut o: Map<String, Value> = base.as_object().cloned().unwrap_or_default();
        o.extend(more.as_object().cloned().unwrap_or_default());
        out.push(Event { kind: "read".into(), route: route.clone(), key: key.clone(), author: by.into(), url: s(pr, "/url").into(), content: Value::Object(o).to_string().replace('<', "‹"), ids, ..Default::default() });
    };
    let all = items(pr);
    let decided = list(pr, "/reviews/nodes").iter().rfind(|r| s(r, "/author/login") == me && ["APPROVED", "CHANGES_REQUESTED"].contains(&s(r, "/state")));
    let approved = decided.filter(|r| s(r, "/state") == "APPROVED").map(|r| s(r, "/commit/oid"));
    let by_bot = s(pr, "/author/__typename") == "Bot"; // a TC PR of the sync bot: the read does not show who its real author is
    let requested = list(pr, "/reviewRequests/nodes").iter().any(|r| s(r, "/requestedReviewer/login") == me);
    let fresh = !prev.is_object();
    let mut rec = json!({"kind": kind, "seen": all.iter().map(|i| i.id).collect::<Vec<_>>(), "requested": requested, "updated": pr["updatedAt"],
        "ci_sig": prev["ci_sig"], "gate_sig": prev["gate_sig"], "wait_sent": prev["wait_sent"], "approved_change_sent": prev["approved_change_sent"]});
    if kind == "mine" && repo == ENGINE {
        let ctx = list(pr, "/commits/nodes/0/commit/statusCheckRollup/contexts/nodes");
        let mut ci: Vec<&Value> = ctx.iter().filter(|c| s(c, "/context").starts_with("gha-ci:")).collect();
        ci.sort_by_key(|c| s(c, "/context"));
        let done = !ci.is_empty() && !ci.iter().any(|c| ["PENDING", "EXPECTED"].contains(&s(c, "/state")));
        if done {
            let sig = ci.iter().map(|c| format!("{} {} {}", s(c, "/context"), s(c, "/state"), s(c, "/targetUrl"))).collect::<Vec<_>>().join("\n");
            let failed: Vec<&str> = ci.iter().filter(|c| s(c, "/state") != "SUCCESS").map(|c| s(c, "/context")).collect();
            let conflict: BTreeSet<&str> = ci.iter().map(|c| s(c, "/description")).filter(|d| d.starts_with(CONFLICT)).collect();
            let result = if !conflict.is_empty() { "conflict" } else if !failed.is_empty() { "failed" } else { "green" };
            let run = ci.iter().filter_map(|c| s(c, "/targetUrl").split_once("/actions/runs/")?.1.split('/').next()?.parse::<u64>().ok()).max();
            let id = run.map(|r| format!("run|{r}|{}", if result == "green" { result } else { "failed" }));
            if prev["ci_sig"] != sig.as_str() && !fresh && !id.as_ref().is_some_and(|i| told.contains(i)) {
                give("CI", id.into_iter().collect(), json!({"type": "ci_finished", "result": result, "conflict": conflict, "failed_checks": failed, "run": run.map(|r| format!("https://github.com/{ENGINE}/actions/runs/{r}")), "head": cut(head, 10)}));
            }
            rec["ci_sig"] = json!(sig);
        }
        // the gate fails only when the bot could not merge a TC PR after this one (P12)
        let gate = ctx.iter().find(|c| s(c, "/name") == TC_GATE && ["FAILURE", "TIMED_OUT", "CANCELLED", "STARTUP_FAILURE"].contains(&s(c, "/conclusion"))).map(|c| s(c, "/detailsUrl"));
        if let Some(g) = gate && prev["gate_sig"] != g && !fresh { give("CI", vec![], json!({"type": "tc_gate_blocked", "run": g, "head": cut(head, 10)})); }
        rec["gate_sig"] = json!(gate);
        // ready, green, and no decision of a reviewer: one time for each ready-for-review (P11)
        let ready = list(pr, "/timelineItems/nodes").last().map_or(s(pr, "/createdAt"), |r| s(r, "/createdAt"));
        let answered = list(pr, "/reviews/nodes").iter().any(|r| ["APPROVED", "CHANGES_REQUESTED"].contains(&s(r, "/state")) && s(r, "/author/__typename") != "Bot" && s(r, "/author/login") != me);
        let green = done && ci.iter().all(|c| s(c, "/state") == "SUCCESS" || s(c, "/context") == "gha-ci: test_sql_by_cci"); // not a required check
        let days = weekdays(time(ready), now());
        if pr["isDraft"] != true && green && !answered && prev["wait_sent"] != ready && days >= WAIT_DAYS && !fresh {
            let who: Vec<&str> = list(pr, "/reviewRequests/nodes").iter().map(|r| s(r, "/requestedReviewer/login")).collect();
            give("", vec![], json!({"type": "approval_wait", "ready_since": ready, "weekdays": days, "reviewers": who}));
            rec["wait_sent"] = json!(ready);
        }
    }
    if kind == "review" && requested && prev["requested"] != true { 
        let mut e = json!({"type": "review_request", "incremental": decided.is_some()});
        // after a review of mine, also a comment, a request is a new one
        if app.cfg.decisions() { e["reviewed_at"] = json!(list(pr, "/reviews/nodes").iter().rfind(|r| s(r, "/author/login") == me).map_or("", |r| s(r, "/submittedAt"))); }
        give(author, vec![], e);
    }
    if fresh { return rec; } // a PR that is new in view brings its whole history; only what comes after is news
    let seen: BTreeSet<&str> = list(prev, "/seen").iter().filter_map(Value::as_str).collect();
    for i in all.iter().filter(|i| !seen.contains(i.id)) {
        let (by, bot) = (s(i.author, "/login"), s(i.author, "/__typename") == "Bot");
        if i.kind == "comment" && i.body.contains(STOPPED) { give(by, i.ids.clone(), json!({"type": "tc_bot_merge_stopped", "created": i.created, "body": cut(i.body, 700)})); continue; }
        if by.is_empty() || by == me || i.ids.iter().any(|x| told.contains(x)) { continue; }
        // of a bot: on my PR a review or a new inline comment, and what github-actions says beside its routine
        let routine = by != "github-actions" || app.cfg.routine.iter().any(|r| cut(i.body, 200).contains(r.as_str()));
        if bot && (kind != "mine" || i.reply_to.is_some() || (i.kind == "comment" && routine)) { continue; }
        if i.kind == "comment" && i.body.trim().starts_with("/run") && i.body.trim().lines().count() == 1 { continue; }
        if i.kind == "review" && i.extra["state"] == "COMMENTED" && i.body.trim().is_empty() { continue; } // the envelope of inline comments
        if kind != "review" && i.reply_to == Some(me) && crate::mail::only_confirms(i.body) { continue; }
        if kind == "review" && by_bot && approved.is_some() && !i.body.contains(me) { continue; } // P15, and nobody there has the login of the author (P20)
        if kind == "review" && !by_bot && by != author && !speaks_to_me(i, &all, me) { continue; }
        if kind == "review" && by == author && !i.body.contains(me) {
            if let Some(oid) = approved { // after my approval only a new request or my name asks me; an engine head that moved is told one time (P15)
                if repo == ENGINE && oid != head && rec["approved_change_sent"] != head {
                    give(by, i.ids.clone(), json!({"type": "approved_changed", "author": by, "created": i.created, "approved_commit": cut(oid, 10), "head": cut(head, 10), "body": cut(i.body, 700)}));
                    rec["approved_change_sent"] = json!(head);
                }
                continue;
            }
            if answers_other(i, &all, me, author) { continue; }
        }
        let mut e = json!({"type": i.kind, "author": by, "created": i.created, "by_pr_author": if by_bot { Value::Null } else { json!(by == author) }, "body": cut(i.body, 700)});
        if let (Some(e), Some(x)) = (e.as_object_mut(), i.extra.as_object()) { e.extend(x.clone()); }
        if kind == "review" { e["approved_at_head"] = json!(approved == Some(head)); } // P9
        if app.cfg.decisions() { e["reply_to"] = json!(i.reply_to); } // none: a new thread
        give(by, i.ids.clone(), e);
    }
    rec
}

/// The review requests of one issue (the engine PR and its TC PRs) become one event: the first one, which names the others in "also".
pub fn one_request(events: Vec<Event>) -> Vec<Event> {
    let mut out: Vec<Event> = vec![];
    for e in events {
        let read = |e: &Event| serde_json::from_str::<Value>(&e.content).ok().filter(|v| v["type"] == "review_request");
        let v = read(&e);
        let Some((v, (first, mut f))) = v.zip(out.iter_mut().filter(|o| o.route == e.route).find_map(|o| { let f = read(o)?; Some((o, f)) })) else { out.push(e); continue };
        let mut also = list(&f, "/also").to_vec();
        also.push(json!({"pr": v["pr"], "url": v["url"], "title": v["title"], "incremental": v["incremental"]}));
        if let Some(d) = v.get("reviewed_at") && let Some(a) = also.last_mut() { a["reviewed_at"] = d.clone(); }
        f["also"] = json!(also);
        first.content = f.to_string(); first.ids.extend(e.ids);
    }
    out
}

fn load(app: &App) -> Value { std::fs::read_to_string(app.dir.join("read.json")).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(json!({"prs": {}, "jira": {}})) }
fn store(app: &App, v: &Value) { crate::write_file(&app.dir.join("read.json"), &v.to_string(), false); }

/// The events of one PR for the comments with these ids, and all ids that the read has seen.
pub fn one_pr(app: &App, key: &str, ids: &[String]) -> Res<(Vec<Event>, BTreeSet<String>)> {
    let (_, pr) = read_full(app, &[key.to_string()])?.pop().ok_or("the PR is not readable")?;
    let mut state = load(app);
    let mut prev = state["prs"][key].clone();
    if !prev.is_object() { prev = json!({}); }
    prev["seen"] = items(&pr).iter().filter(|i| !i.ids.iter().any(|x| ids.contains(x))).map(|i| i.id).collect();
    prev["requested"] = json!(!ids.is_empty()); // a mail about a comment is not the request
    let mut out = vec![];
    // the bot TC PR of my engine PR is my own (P1); its author is known only in the decisions mode
    let kind = if app.cfg.decisions() && s(&pr, "/author/login") == app.cfg.github_login { "tc" } else { "review" };
    let rec = pr_events(app, &pr, kind, &prev, &BTreeSet::new(), &mut out);
    if rec["approved_change_sent"] != prev["approved_change_sent"] {
        if !state["prs"][key].is_object() { state["prs"][key] = rec.clone(); }
        state["prs"][key]["approved_change_sent"] = rec["approved_change_sent"].clone(); store(app, &state);
    }
    Ok((out, items(&pr).into_iter().flat_map(|i| i.ids).collect()))
}

fn github(app: &App, state: &mut Value, told: &BTreeSet<String>, out: &mut Vec<Event>) -> Res<String> {
    let old = state["prs"].as_object().cloned().unwrap_or_default();
    // shortcut: the first 50 PRs of a search, the last 30 comments of a PR; read pages when a search gives 50
    let q = [("mine", "author:@me"), ("req", "review-requested:@me"), ("rev", "reviewed-by:@me -author:@me")]
        .map(|(a, w)| format!("{a}: search(query: \"is:pr is:open org:CUBRID {w}\", type: ISSUE, first: 50) {{ nodes {{ ... on PullRequest {{ {LIGHT} }} }} }}"));
    let d = graphql(&format!("query {{ {} }}", q.join("\n")))?;
    let mine: Vec<Value> = list(&d, "/mine/nodes").to_vec();
    // a merged engine PR of mine stays in view while its bot TC PR is open: the bot merges that one after it (P12)
    let open: BTreeSet<String> = mine.iter().map(key_of).collect();
    let gone: Vec<String> = old.iter().filter(|(k, v)| k.starts_with("CUBRID/cubrid#") && ["mine", "landed"].contains(&s(v, "/kind")) && !open.contains(*k)).map(|x| x.0.clone()).collect();
    let landed: Vec<(String, Value)> = read_full(app, &gone)?.into_iter().filter(|p| s(&p.1, "/state") == "MERGED").collect();
    let engine: Vec<String> = mine.iter().map(key_of).chain(landed.iter().map(|l| l.0.clone())).filter_map(|k| k.strip_prefix("CUBRID/cubrid#").map(String::from)).collect();
    let q: Vec<String> = engine.iter().flat_map(|n| TC.iter().enumerate().map(move |(i, r)| format!("t{n}_{i}: repository(owner: \"CUBRID\", name: \"{r}\") {{ pullRequests(headRefName: \"tc/pr-{n}\", states: OPEN, first: 1) {{ nodes {{ {LIGHT} }} }} }}"))).collect();
    let t = if q.is_empty() { json!({}) } else { graphql(&format!("query {{ {} }}", q.join("\n")))? };
    let of = |n: &str| (0..TC.len()).flat_map(|i| list(&t[format!("t{n}_{i}")], "/pullRequests/nodes").to_vec()).collect::<Vec<Value>>();
    let tc: Vec<Value> = engine.iter().flat_map(|n| of(n)).collect();
    let tc_keys: BTreeSet<String> = tc.iter().map(key_of).collect();
    // GitHub mails me about a bot TC PR only when I am subscribed to it: those of my own open engine PRs, no other
    let mut note = String::new();
    let own: Vec<Value> = open.iter().filter_map(|k| k.strip_prefix("CUBRID/cubrid#")).flat_map(|n| of(n)).collect();
    for p in own.iter().filter(|p| s(p, "/viewerSubscription") != "SUBSCRIBED") {
        let r = graphql(&format!("mutation {{ updateSubscription(input: {{subscribableId: {}, state: SUBSCRIBED}}) {{ subscribable {{ viewerSubscription }} }} }}", p["id"]));
        // the read goes on without it: it finds the comments of this PR itself
        if let Err(e) = r { note = format!("no subscription to {}: {}", key_of(p), if e.contains("scopes") { "the gh token has no scope 'notifications'" } else { &e }); break; }
    }
    let review = list(&d, "/req/nodes").iter().chain(list(&d, "/rev/nodes")).filter(|p| !tc_keys.contains(&key_of(p)));
    let mut kinds: Vec<(String, &str, &Value)> = mine.iter().map(|p| (key_of(p), "mine", p)).chain(tc.iter().map(|p| (key_of(p), "tc", p))).collect();
    for p in review { if !kinds.iter().any(|k| k.0 == key_of(p)) { kinds.push((key_of(p), "review", p)); } }
    // my own PRs always in full: their CI changes without a move of updatedAt
    let need: Vec<String> = kinds.iter().filter(|(k, kind, p)| *kind == "mine" || old.get(k).is_none_or(|o| s(o, "/kind") != *kind || o["updated"] != p["updatedAt"])).map(|k| k.0.clone()).collect();
    let mut full: std::collections::BTreeMap<String, Value> = Default::default();
    for some in need.chunks(20) { full.extend(read_full(app, some)?); }
    let mut prs = Map::new();
    for (k, kind, _) in &kinds {
        let prev = old.get(k).cloned().unwrap_or(Value::Null);
        if *kind == "mine" { app.add_mine(k); }
        prs.insert(k.clone(), match full.get(k) { Some(p) => pr_events(app, p, kind, &prev, told, out), None => prev });
    }
    for (k, p) in &landed {
        if !of(k.trim_start_matches("CUBRID/cubrid#")).is_empty() { prs.insert(k.clone(), pr_events(app, p, "landed", &old[k], told, out)); }
    }
    state["prs"] = Value::Object(prs);
    Ok(note)
}

fn jql(app: &App, q: &str, fields: &str) -> Res<Vec<Value>> {
    let (env, _) = app.env();
    let (Some(u), Some(p)) = (env.get("JIRA_USER").filter(|u| !u.is_empty()), env.get("JIRA_PASS").filter(|p| !p.is_empty())) else { return Err("jira: no login in .env".into()) };
    let q: String = q.bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("%{b:02X}") }).collect();
    let (code, b) = imap::http(&format!("{}/rest/api/2/search?maxResults=100&fields={fields}&jql={q}", app.cfg.jira_url), Some((u, p)), None).map_err(|e| format!("jira: {e}"))?;
    if code != 200 { return Err(format!("jira: HTTP {code}")); }
    let v: Value = serde_json::from_slice(&b).map_err(|e| format!("jira: {e}"))?;
    Ok(list(&v, "/issues").to_vec())
}
fn jira(app: &App, state: &mut Value, told: &BTreeSet<String>, out: &mut Vec<Event>) -> Res<String> {
    let (me, old) = (app.cfg.jira_user.as_str(), state["jira"].clone());
    let fresh = !old["assigned_status"].is_object();
    let mut status = Map::new();
    let mut give = |i: &Value, author: &str, ids: Vec<String>, url: String, facts: Vec<(String, String)>, mut more: Value| {
        let key = s(i, "/key");
        more["issue"] = json!(key); more["summary"] = i["fields"]["summary"].clone(); more["url"] = json!(url);
        let private = app.cfg.private.iter().any(|p| key.starts_with(p.as_str()));
        out.push(Event { kind: "read".into(), route: key.to_ascii_lowercase(), key: key.into(), author: author.into(), url, content: more.to_string().replace('<', "‹"),
            meta: vec![("private".into(), if private { "yes" } else { "no" }.into())], ids, facts, ..Default::default() });
    };
    for i in jql(app, "assignee = currentUser() AND resolution = Unresolved", "summary,status,reporter")? {
        let (key, st) = (s(&i, "/key").to_string(), s(&i, "/fields/status/name").to_string());
        let before = old["assigned_status"][&key].as_str();
        let confirmed = st == "Confirmed";
        // work starts only when triage confirmed the issue (P5); one that I filed for myself is no news before that (P8)
        let news = match before { None => confirmed || s(&i, "/fields/reporter/name") != me, Some(b) => confirmed && b != "Confirmed" };
        if news && !fresh { give(&i, "", vec![], format!("{}/browse/{key}", app.cfg.jira_url), vec![], json!({"type": if confirmed { "jira_assigned" } else { "jira_assigned_unconfirmed" }, "status": st})); }
        status.insert(key, json!(st));
    }
    let since = old["since_ts"].as_i64().unwrap_or(now());
    let mut max = old["comment_max"].as_object().cloned().unwrap_or_default();
    let ago = ((now() - since) / 60 + 6).max(6); // relative, so the time zone of the server does not matter
    for i in jql(app, &format!("(assignee = currentUser() OR reporter = currentUser() OR watcher = currentUser()) AND updated >= \"-{ago}m\""), "summary,comment,assignee,reporter")? {
        let key = s(&i, "/key").to_string();
        let known = max.get(&key).and_then(Value::as_i64); // before this read: of an issue that is new here, only the time tells what is new
        for c in list(&i, "/fields/comment/comments") {
            let (id, body, shown) = (s(c, "/id").parse::<i64>().unwrap_or(0), s(c, "/body"), s(c, "/author/displayName"));
            let at = time(&format!("{}+09:00", cut(s(c, "/created"), 19)));
            let new = known.map_or(at >= since - 300, |m| id > m);
            // the mentions of the whole text: a long comment names its addressee at its end (P16)
            let names: BTreeSet<&str> = body.split("[~").skip(1).filter_map(|x| x.split(']').next()).collect();
            let to_other = !status.contains_key(&key) && !names.is_empty() && !names.contains(me);
            let this = format!("jira|{key}|{shown}|{at}");
            let (to, from) = (s(&i, "/fields/assignee/name"), s(&i, "/fields/reporter/name"));
            let facts = crate::mail::facts(if to == me { "assignee" } else if from == me { "reporter" } else { "" }, !to.is_empty() && to == s(c, "/author/name"), !names.is_empty() && !names.contains(me));
            if new && !fresh && s(c, "/author/name") != me && !to_other && !told.iter().any(|t| crate::same_id(t, &this)) {
                give(&i, shown, vec![this], format!("{}/browse/{key}?focusedCommentId={id}", app.cfg.jira_url), facts, json!({"type": "jira_comment", "author": shown, "created": c["created"], "mentions": names, "body": cut(body, 1400)}));
            }
            if max.get(&key).and_then(Value::as_i64).is_none_or(|m| id > m) { max.insert(key.clone(), json!(id)); }
        }
    }
    state["jira"] = json!({"assigned_status": status, "since_ts": now(), "comment_max": max});
    Ok(String::new())
}

/// The one read at the start of the orchestrator. A part that fails keeps its old record, so the next read finds its events.
/// Gives the number of events, the errors, and a note.
pub fn catch_up(app: &App, told: &BTreeSet<String>) -> (usize, Vec<String>, String) {
    let (mut state, mut n, mut errors, mut note) = (load(app), 0, vec![], String::new());
    for part in [github, jira] {
        let (mut next, mut found) = (state.clone(), vec![]);
        match part(app, &mut next, told, &mut found) { Ok(t) => { let found = one_request(found); n += found.len(); app.give(found); state = next; store(app, &state); note += &t; } Err(e) => errors.push(e) }
    }
    (n, errors, note)
}
