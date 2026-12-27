#!/usr/bin/env python3
"""Notifier collector: snapshot my open CUBRID PRs, the PRs I review, their bot TC PRs, my merged engine PRs whose
bot TC PRs are still open, and my JIRA issues, and diff the snapshot against the state file.

  collect.py diff              print {"baseline", "counts", "events"} (or {"error"}), write state.next.json
  collect.py pr KEY [ID...]    print the events of one PR that I review for the comments with these ids (gh|<number>)
  collect.py commit [--sent N] promote state.next.json to state.json, append one line to ticks.log

State lives in .git_ignored_dir/scratch/orchestrate/ of the tooling repo (ORCH_STATE_DIR overrides it).
"""
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[4]
STATE_DIR = Path(os.environ.get("ORCH_STATE_DIR", ROOT / ".git_ignored_dir/scratch/orchestrate"))
STATE, NEXT = STATE_DIR / "state.json", STATE_DIR / "state.next.json"
TICKS = STATE_DIR / "ticks.log"
# One line {"id", "by": "mail"|"read", "at"} for each thing that the mail channel or this script has reported (P18).
LEDGER = STATE_DIR / "delivered.jsonl"
KST = ZoneInfo("Asia/Seoul")
ORG = "org:CUBRID"
BODY_MAX = 700
# Checks whose state says nothing about the PR's tests; the TC gate's failure is its own event (tc_gate_blocked).
IGNORED_CHECKS = {"Check TC PRs", "Greptile Review"}
TC_GATE = "Check TC PRs"
# A merged run that could not merge its base branch stops before the build with this status description (ADR 0093).
CONFLICT_PREFIX = "conflict with "
# TC Pin's comment on a merged engine PR whose TC PR it could not merge (CUBRID/cubrid#9130).
BOT_STOP_MARK = "<!-- tc-pin stopped "
# JIRA status a triaged issue reaches; an issue becomes work only in it (P5).
CONFIRMED = "Confirmed"
# The skills' JIRA credential file (cubrid-jira-issue-write, jira-phase.sh), read when the environment has none (P13).
JIRA_CRED = Path.home() / ".config/cubrid-skills/jira.env"
# Weekdays my ready, green engine PR may wait with no reviewer's decision before the orchestrator hears of it (P11).
APPROVAL_WAIT_DAYS = 2
# gha-ci contexts outside the required checks (user 2026-12-09: sql_by_cci is not required).
NOT_REQUIRED_GHA = {"gha-ci: test_sql_by_cci"}

PR_FIELDS = """
  number title url headRefOid updatedAt isDraft createdAt state
  timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) { nodes { ... on ReadyForReviewEvent { createdAt } } }
  author { login }
  repository { nameWithOwner }
  commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 80) { nodes {
    __typename
    ... on CheckRun { name conclusion status detailsUrl }
    ... on StatusContext { context state targetUrl description }
  } } } } } }
  reviews(last: 30) { nodes { id fullDatabaseId author { __typename login } state body submittedAt commit { oid } } }
  comments(last: 30) { nodes { id fullDatabaseId author { __typename login } createdAt body } }
  reviewThreads(last: 50) { nodes { comments(last: 10) { nodes { id fullDatabaseId pullRequestReview { fullDatabaseId } author { __typename login } createdAt body path replyTo { author { login } } } } } }
  reviewRequests(first: 20) { nodes { requestedReviewer { ... on User { login } } } }
"""


def run(cmd, env=None):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=180, env=env)
    if p.returncode != 0:
        raise RuntimeError(f"{cmd[0]} {cmd[1]}: rc={p.returncode} {p.stderr.strip()[:300]}")
    return p.stdout


def graphql(query, **variables):
    cmd = ["gh", "api", "graphql", "-f", f"query={query}"]
    for k, v in variables.items():
        cmd += ["-F", f"{k}={v}"]
    return json.loads(run(cmd))["data"]


TC_REPOS = ("cubrid-testcases", "cubrid-testcases-private-ex")
PR_FRAGMENT = "fragment P on PullRequest {" + PR_FIELDS + "}"
# What tells whether a PR changed since the last read; a PR whose updatedAt stands still is not read again.
LIGHT = "number url title updatedAt repository { nameWithOwner }"


def key_of(pr):
    return f'{pr["repository"]["nameWithOwner"]}#{pr["number"]}'


def tc_aliases(engine_numbers):
    # one engine PR has two bot TC PRs, one per TC repository, on the head branch tc/pr-<N>
    return [f'tc{n}_{i}: repository(owner: "CUBRID", name: "{repo}") {{ pullRequests(headRefName: "tc/pr-{n}", states: OPEN, first: 1) {{ nodes {{ {LIGHT} }} }} }}'
            for n in engine_numbers for i, repo in enumerate(TC_REPOS)]


def tc_nodes(data, engine_numbers):
    return [pr for n in engine_numbers for i in range(len(TC_REPOS))
            for pr in ((data.get(f"tc{n}_{i}") or {}).get("pullRequests") or {}).get("nodes", [])]


def full_aliases(keys):
    out = []
    for i, k in enumerate(keys):
        repo, n = k.split("/")[1].split("#")
        out.append(f'f{i}: repository(owner: "CUBRID", name: "{repo}") {{ pullRequest(number: {n}) {{ ...P }} }}')
    return out


def full_nodes(data, keys):
    return {k: data[f"f{i}"]["pullRequest"] for i, k in enumerate(keys) if (data.get(f"f{i}") or {}).get("pullRequest")}


def collect_github(prev_prs):
    """One GraphQL call for all three repositories: who I am, a light list of my open PRs and of the PRs I review,
    the bot TC PRs of my engine PRs, and my own PRs in full (their CI changes without moving updatedAt).
    A second call reads in full only the PRs that are new, changed kind, or moved their updatedAt; a read where
    nothing moved costs the one call. A change that does not move updatedAt is not lost: events are found by id,
    so it comes out at the PR's next move."""
    # shortcut: first 50 PRs per search and the last 30 comments/reviews per PR; paginate when a search returns 50
    searches = {"mine": f"is:pr is:open {ORG} author:@me", "req": f"is:pr is:open {ORG} review-requested:@me",
                "rev": f"is:pr is:open {ORG} reviewed-by:@me -author:@me"}
    # a merged engine PR of mine stays in view while its bot TC PR is open: the bot merges it after the engine PR (P12)
    prev_mine = [k for k, v in prev_prs.items() if v.get("kind") in ("mine", "landed")]
    prev_engine = [int(k.split("#")[1]) for k in prev_mine if k.startswith("CUBRID/cubrid#")]
    parts = ["viewer { login }"]
    parts += [f'{a}: search(query: "{q}", type: ISSUE, first: 50) {{ nodes {{ ... on PullRequest {{ {LIGHT} }} }} }}'
              for a, q in searches.items()]
    data = graphql("query {" + "\n".join(parts + tc_aliases(prev_engine) + full_aliases(prev_mine)) + "}\n" + PR_FRAGMENT)
    full = full_nodes(data, prev_mine)
    mine = [n for n in data["mine"]["nodes"] if n]
    review = {p["url"]: p for a in ("req", "rev") for p in data[a]["nodes"] if p}
    engine = [p["number"] for p in mine if p["repository"]["nameWithOwner"] == "CUBRID/cubrid"]
    tc = tc_nodes(data, [n for n in engine if n in prev_engine])
    landed = []
    for k in prev_mine:
        n = int(k.split("#")[1]) if k.startswith("CUBRID/cubrid#") else None
        if n is None or n in engine or (full.get(k) or {}).get("state") != "MERGED":
            continue
        open_tc = tc_nodes(data, [n])
        if open_tc:
            landed.append(full[k])
            tc += open_tc
    new_engine = [n for n in engine if n not in prev_engine]
    if new_engine:
        tc += tc_nodes(graphql("query {" + "\n".join(tc_aliases(new_engine)) + "}"), new_engine)
    for p in tc:  # my engine PR's bot TC PR stays `tc` even after I left a review on it (P1)
        review.pop(p["url"], None)
    groups = (("mine", mine), ("review", list(review.values())), ("tc", tc), ("landed", landed))
    need = [key_of(p) for kind, group in groups for p in group
            if key_of(p) not in full and (prev_prs.get(key_of(p), {}).get("kind") != kind
                                          or prev_prs[key_of(p)].get("updated") != p["updatedAt"])]
    if need:
        full.update(full_nodes(graphql("query {" + "\n".join(full_aliases(need)) + "}\n" + PR_FRAGMENT), need))
    return data["viewer"]["login"], groups, full


def route_of(title, repo, number):
    m = re.search(r"CBRD-(\d+)", title or "")
    if m:
        return f"cbrd-{m.group(1)}"
    # the route is an hc terminal name: at most 32 characters (cubrid-orchestrate P45)
    short = {"cubrid": "c", "cubrid-testcases": "tc", "cubrid-testcases-private-ex": "pex"}.get(repo.split("/")[1], repo.split("/")[1])
    return f"pr-{short}-{number}"[:32]


def is_human(author, me):
    return bool(author) and author.get("__typename") != "Bot" and author.get("login") != me


def read_ledger():
    """The ids that the mail channel has reported."""
    if not LEDGER.exists():
        return set()
    return {e["id"] for e in map(json.loads, filter(None, LEDGER.read_text().split("\n"))) if e.get("by") == "mail"}


def jira_mailed(mailed, key, author, epoch):
    # a mail does not name the id of the Jira comment: the issue, the author and the minute stand for it
    return any(p[:3] == ["jira", key, author] and abs(int(p[3]) - epoch) <= 180 for p in (i.split("|") for i in mailed) if len(p) == 4)


# The two routine comments of github-actions on a new PR; every other comment of it is news.
ROUTINE = ("TC Branches Ready", "TC Merge Gate — Merge Allowed")


def is_bot_news(author, ikind, body, extra):
    """On my PR: a review or a new inline comment of a bot (its answer in a thread asks nothing), and what github-actions says."""
    if not author or author.get("__typename") != "Bot":
        return False
    if ikind == "comment":
        return author.get("login") == "github-actions" and not any(r in (body or "")[:200] for r in ROUTINE)
    return not extra.get("reply_to")


def items_of(pr):
    """Every review, comment and thread comment of a PR as (id, kind, author, created, body, extra)."""
    out = []
    for r in pr["reviews"]["nodes"]:
        out.append((r["id"], "review", r["author"], r["submittedAt"], r["body"],
                    {"state": r["state"], "ids": [f'gh|{r["fullDatabaseId"]}']}))
    for c in pr["comments"]["nodes"]:
        out.append((c["id"], "comment", c["author"], c["createdAt"], c["body"], {"ids": [f'gh|{c["fullDatabaseId"]}']}))
    for t in pr["reviewThreads"]["nodes"]:
        for c in t["comments"]["nodes"]:
            out.append((c["id"], "thread", c["author"], c["createdAt"], c["body"],
                        {"ids": [f'gh|{i["fullDatabaseId"]}' for i in (c, c.get("pullRequestReview")) if i],  # one mail holds a whole review
                         "path": c["path"], "reply_to": ((c.get("replyTo") or {}).get("author") or {}).get("login")}))
    return out


def answers_other(ikind, body, extra, items, me, pr_author):
    """The PR author's answer to another reviewer (P14): a reply in their thread or a comment quoting them."""
    if ikind == "thread":
        return extra.get("reply_to") not in (None, me, pr_author)
    others = [b or "" for _, _, a, _, b, _ in items if a and a.get("login") not in (me, pr_author)]
    quoted = [l.lstrip("> ").strip() for l in (body or "").splitlines() if l.startswith(">")]
    quoted = [q for q in quoted if len(q) >= 20]
    return bool(quoted) and any(quoted[0] in b for b in others)


def ci_of(pr):
    nodes = pr["commits"]["nodes"]
    rollup = nodes[0]["commit"]["statusCheckRollup"] if nodes else None
    ctx = rollup["contexts"]["nodes"] if rollup else []
    statuses = [c for c in ctx if c["__typename"] == "StatusContext" and c["context"].startswith("gha-ci:")]
    gha = sorted((c["context"], c["state"], c["targetUrl"] or "") for c in statuses)
    conflict = sorted({c["description"] for c in statuses if (c.get("description") or "").startswith(CONFLICT_PREFIX)})
    failed_runs = [c for c in ctx if c["__typename"] == "CheckRun"
                   and c["conclusion"] in ("FAILURE", "TIMED_OUT", "CANCELLED", "STARTUP_FAILURE")]
    other_failed = sorted({c["name"] for c in failed_runs if c["name"] not in IGNORED_CHECKS})
    gate_failed = sorted({c["detailsUrl"] or "" for c in failed_runs if c["name"] == TC_GATE})
    return gha, other_failed, conflict, gate_failed


def weekdays_between(a, b):
    """Weekdays after date a up to and including date b."""
    # shortcut: Korean public holidays count as weekdays; add a holiday list if a holiday wakes the user for nothing
    return sum((a + timedelta(days=i)).weekday() < 5 for i in range(1, (b - a).days + 1))


def pr_events(pr, kind, prev, me, baseline, events, now, mailed):
    repo, num = pr["repository"]["nameWithOwner"], pr["number"]
    base = {"route": route_of(pr["title"], repo, num), "pr": f"{repo}#{num}", "url": pr["url"], "title": pr["title"], "kind": kind}
    items = items_of(pr)
    my_reviews = [r for r in pr["reviews"]["nodes"] if r["author"] and r["author"]["login"] == me]
    decided = [r for r in my_reviews if r["state"] in ("APPROVED", "CHANGES_REQUESTED")]
    i_approved = bool(decided) and decided[-1]["state"] == "APPROVED"  # nothing of mine is open with the author (P15)
    approved_oid = (decided[-1]["commit"] or {}).get("oid") if i_approved else None
    if kind == "review":  # my latest decision approves the current head: an author's report asks nothing (P9)
        base["approved_at_head"] = i_approved and approved_oid == pr["headRefOid"]
    requested = any((n["requestedReviewer"] or {}).get("login") == me for n in pr["reviewRequests"]["nodes"])
    rec = {"kind": kind, "head": pr["headRefOid"], "seen": sorted(i[0] for i in items), "requested": requested,
           "ci_sig": prev.get("ci_sig"), "updated": pr["updatedAt"], "gate_sig": prev.get("gate_sig"),
           "approved_change_sent": prev.get("approved_change_sent")}
    fresh = not prev
    if kind == "mine" and repo == "CUBRID/cubrid":
        gha, other_failed, conflict, gate_failed = ci_of(pr)
        pending = any(s in ("PENDING", "EXPECTED") for _, s, _ in gha)
        if gha and not pending:
            sig = json.dumps(gha)
            if sig != prev.get("ci_sig") and not baseline:
                failed = [c for c, s, _ in gha if s != "SUCCESS"]
                result = "conflict" if conflict else "failed" if failed else "green"  # a conflict stop built nothing
                run_ids = [int(m.group(1)) for _, _, u in gha if (m := re.search(r"/actions/runs/(\d+)", u))]
                ids = [f"run|{max(run_ids)}|{result}"] if run_ids and result != "conflict" else []
                if not (ids and ids[0] in mailed):
                    events.append({**base, "type": "ci_finished", "result": result, "conflict": conflict,
                                   "failed_checks": failed, "other_failed_checks": other_failed, "ids": ids,
                                   "runs": sorted({u for _, _, u in gha if u}), "head": pr["headRefOid"][:10]})
            rec["ci_sig"] = sig
        # the TC gate fails only when the bot could not merge a TC PR after this one (P12)
        gate_sig = json.dumps(gate_failed) if gate_failed else None
        if gate_sig and gate_sig != prev.get("gate_sig") and not baseline:
            events.append({**base, "type": "tc_gate_blocked", "runs": gate_failed, "head": pr["headRefOid"][:10]})
        rec["gate_sig"] = gate_sig
        # ready, green, and no reviewer has approved or asked for changes: once per ready-for-review (P11)
        ready = ([n["createdAt"] for n in pr["timelineItems"]["nodes"] if n] or [pr["createdAt"]])[-1]
        decided = any(r["state"] in ("APPROVED", "CHANGES_REQUESTED") and is_human(r["author"], me)
                      for r in pr["reviews"]["nodes"])
        green = bool(gha) and all(s == "SUCCESS" for c, s, _ in gha if c not in NOT_REQUIRED_GHA)
        rec["wait_sent"] = prev.get("wait_sent")
        if not pr["isDraft"] and green and not decided and prev.get("wait_sent") != ready:
            since = datetime.fromisoformat(ready.replace("Z", "+00:00")).astimezone(KST)
            days = weekdays_between(since.date(), now.date())
            if days >= APPROVAL_WAIT_DAYS and not baseline:
                events.append({**base, "type": "approval_wait", "ready_since": since.isoformat(timespec="minutes"),
                               "weekdays": days, "reviewers": sorted(
                                   (n["requestedReviewer"] or {}).get("login", "") for n in pr["reviewRequests"]["nodes"])})
                rec["wait_sent"] = ready
    if baseline:
        return rec
    if kind == "review":
        if requested and (fresh or not prev.get("requested")):
            events.append({**base, "type": "review_request", "incremental": bool(my_reviews)})
        # a push alone is no event: the author's re-request or 'fixed' comment is (P7)
    if fresh:
        return rec  # a PR newly in view brings its whole history; only what comes after is news
    seen = set(prev.get("seen", []))
    for iid, ikind, author, created, body, extra in items:
        if iid in seen:
            continue
        if ikind == "comment" and BOT_STOP_MARK in (body or ""):  # TC Pin could not merge a TC PR after this one (P12)
            events.append({**base, "type": "tc_bot_merge_stopped", "created": created, "body": (body or "")[:BODY_MAX]})
            continue
        if any(i in mailed for i in extra["ids"]):
            continue  # the mail channel has reported it
        if not is_human(author, me) and not (kind == "mine" and is_bot_news(author, ikind, body, extra)):
            continue
        if ikind == "comment" and re.fullmatch(r"/run\b.*", (body or "").strip()):
            continue  # a CI command asks nothing; its result comes as ci_finished on my PRs (P2)
        if ikind == "review" and extra["state"] == "COMMENTED" and not (body or "").strip():
            continue  # the envelope of inline replies: they arrive as thread events
        if kind == "review" and author["login"] == (pr.get("author") or {}).get("login") and me not in (body or ""):
            if i_approved:  # after my approval only a re-request or my name asks me; an engine head that moved is told once (P15)
                if repo == "CUBRID/cubrid" and approved_oid != pr["headRefOid"] \
                        and rec["approved_change_sent"] != pr["headRefOid"]:
                    events.append({**base, "type": "approved_changed", "author": author["login"], "created": created,
                                   "approved_commit": (approved_oid or "")[:10], "head": pr["headRefOid"][:10],
                                   "body": (body or "")[:BODY_MAX]})
                    rec["approved_change_sent"] = pr["headRefOid"]
                continue
            if answers_other(ikind, body, extra, items, me, author["login"]):
                continue  # the author answers another reviewer's round; mine starts when the author asks me (P14)
        events.append({**base, "type": ikind, "author": author["login"], "created": created,
                       "by_pr_author": author["login"] == (pr.get("author") or {}).get("login"),  # P3
                       "body": (body or "")[:BODY_MAX], **extra})
    return rec


def jira_env():
    # cubrid-jira reads anonymously when it finds no credentials, and an anonymous currentUser() matches no issue: an hc
    # terminal has no ~/.zshrc exports, so take them from the skills' credential file, and fail rather than read blind (P13)
    env = dict(os.environ)
    if env.get("CUBRID_JIRA_USER") and env.get("CUBRID_JIRA_PASSWORD"):
        return env
    kv = {}
    if JIRA_CRED.exists():
        for line in JIRA_CRED.read_text().splitlines():
            k, sep, v = line.strip().removeprefix("export ").partition("=")
            if sep:
                kv[k.strip()] = v.strip().strip("'\"")
    if not (kv.get("JIRA_USERNAME") and kv.get("JIRA_PASSWORD")):
        raise RuntimeError(f"cubrid-jira: no credentials (CUBRID_JIRA_USER/PASSWORD unset, none in {JIRA_CRED}); "
                           "an anonymous read sees no assigned issue")
    env["CUBRID_JIRA_USER"], env["CUBRID_JIRA_PASSWORD"] = kv["JIRA_USERNAME"], kv["JIRA_PASSWORD"]
    return env


def jira_jql(jql, fields, max_n=100):
    out = run(["cubrid-jira", "jql", jql, "--output", "json", "--fields", fields, "--max", str(max_n)], env=jira_env())
    return json.loads(out)["issues"]


def jira_events(prev, now, baseline, events, mailed):
    assigned = jira_jql("assignee = currentUser() AND resolution = Unresolved ORDER BY updated DESC", "summary,status,assignee,reporter")
    me = next((i["fields"]["assignee"]["name"] for i in assigned if i["fields"].get("assignee")), prev.get("me"))
    keys = {i["key"]: i["fields"]["summary"] for i in assigned}
    status = {i["key"]: (i["fields"].get("status") or {}).get("name", "") for i in assigned}
    reporter = {i["key"]: (i["fields"].get("reporter") or {}).get("name") for i in assigned}
    if not baseline:
        prev_assigned, prev_status = set(prev.get("assigned", [])), prev.get("assigned_status", {})
        for k in keys:
            ev = {"route": k.lower(), "issue": k, "summary": keys[k], "status": status[k],
                  "url": f"https://jira.cubrid.org/browse/{k}"}
            if k not in prev_assigned:  # newly mine: work starts only once triage confirmed it (P5)
                if reporter[k] == me and status[k] != CONFIRMED:
                    continue  # an issue I filed for myself is no news; its later Confirmed still is (P8)
                events.append({**ev, "type": "jira_assigned" if status[k] == CONFIRMED else "jira_assigned_unconfirmed"})
            elif prev_status.get(k, CONFIRMED) != CONFIRMED and status[k] == CONFIRMED:
                events.append({**ev, "type": "jira_assigned"})  # mine before triage, confirmed now
    since_ts = prev.get("since") or now.strftime("%Y/%m/%d %H:%M")
    since = datetime.strptime(since_ts, "%Y/%m/%d %H:%M").replace(tzinfo=KST)
    window = (since - timedelta(minutes=5)).strftime("%Y/%m/%d %H:%M")
    prev_max, maxid = prev.get("comment_max", {}), dict(prev.get("comment_max", {}))
    if not baseline:
        jql = f'(assignee = currentUser() OR reporter = currentUser() OR watcher = currentUser()) AND updated >= "{window}"'
        for i in jira_jql(jql, "summary,comment"):
            k = i["key"]
            for c in (i["fields"].get("comment") or {}).get("comments", []):
                cid = int(c["id"])
                created = datetime.strptime(c["created"][:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=KST)
                is_new = cid > prev_max[k] if k in prev_max else created >= since - timedelta(minutes=5)
                # mentions are read over the whole body: a long comment names its addressee after the cut (P16)
                mentions = sorted(set(re.findall(r"\[~([^\]]+)\]", c.get("body") or "")))
                epoch, shown = int(created.timestamp()), c["author"].get("displayName", "")
                if is_new and c["author"].get("name") != me and not (k not in keys and mentions and me not in mentions) \
                        and not jira_mailed(mailed, k, shown, epoch):
                    events.append({"type": "jira_comment", "route": k.lower(), "issue": k, "summary": i["fields"]["summary"],
                                   "author": c["author"].get("name"), "created": c["created"], "mentions": mentions,
                                   "ids": [f"jira|{k}|{shown}|{epoch}"],
                                   "body": (c.get("body") or "")[:BODY_MAX * 2],
                                   "url": f"https://jira.cubrid.org/browse/{k}?focusedCommentId={cid}"})
                maxid[k] = max(maxid.get(k, 0), cid)
    return {"me": me, "assigned": sorted(keys), "assigned_status": status, "since": now.strftime("%Y/%m/%d %H:%M"), "comment_max": maxid}


def diff():
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    prev = json.loads(STATE.read_text()) if STATE.exists() else None
    baseline = prev is None
    prev = prev or {"prs": {}, "jira": {}}
    now = datetime.now(KST)
    events, mailed = [], read_ledger()
    try:
        me, groups, full = collect_github(prev["prs"])
        prs = {}
        for kind, group in groups:
            for light in group:
                key = key_of(light)
                if key in full:
                    prs[key] = pr_events(full[key], kind, prev["prs"].get(key, {}), me, baseline, events, now, mailed)
                else:  # nothing moved on it since the last read
                    prs[key] = prev["prs"][key]
        mine, review, tc, landed = (g for _, g in groups)
        jira = jira_events(prev["jira"], now, baseline, events, mailed)
    except (RuntimeError, subprocess.TimeoutExpired, KeyError, ValueError) as e:
        msg = str(e)[:400]
        print(json.dumps({"error": msg}, ensure_ascii=False))
        return 2
    counts = {"mine": len(mine), "review": len(review), "tc": len(tc), "landed": len(landed), "jira_assigned": len(jira["assigned"])}
    by_type = {}
    for e in events:
        by_type[e["type"]] = by_type.get(e["type"], 0) + 1
    reported = [i for e in events for i in e.pop("ids", [])]
    NEXT.write_text(json.dumps({"prs": prs, "jira": jira, "reported": reported, "at": now.isoformat(timespec="seconds"),
                                "baseline": baseline, "by_type": by_type}, ensure_ascii=False))
    print(json.dumps({"baseline": baseline, "me": {"github": me, "jira": jira["me"]}, "counts": counts, "events": events},
                     ensure_ascii=False, indent=1))
    return 0


def one_pr(key, ids):
    """The events of one PR that I review: called by the mail channel for the mails with these ids, never by a timer."""
    data = graphql("query { viewer { login } " + "\n".join(full_aliases([key])) + "}\n" + PR_FRAGMENT)
    pr, me = full_nodes(data, [key])[key], data["viewer"]["login"]
    items = items_of(pr)
    prev = json.loads(STATE.read_text())["prs"].get(key, {}) if STATE.exists() else {}
    prev = {**prev, "seen": [i[0] for i in items if not set(i[5]["ids"]) & set(ids)], "requested": bool(ids)}
    events = []
    rec = pr_events(pr, "review", prev, me, False, events, datetime.now(KST), set())
    if rec["approved_change_sent"] != prev.get("approved_change_sent") and STATE.exists():
        state = json.loads(STATE.read_text())
        state["prs"].setdefault(key, rec)["approved_change_sent"] = rec["approved_change_sent"]
        STATE.write_text(json.dumps(state, ensure_ascii=False))
    for e in events:
        e.pop("ids", None)
    print(json.dumps({"me": me, "events": events}, ensure_ascii=False))
    return 0


def commit(sent):
    if not NEXT.exists():
        print("no state.next.json: run diff first")
        return 1
    nxt = json.loads(NEXT.read_text())
    if nxt.get("reported"):
        with LEDGER.open("a") as f:
            f.writelines(json.dumps({"id": i, "by": "read", "at": int(datetime.now().timestamp())}, ensure_ascii=False) + "\n" for i in nxt["reported"])
    NEXT.replace(STATE)
    found = ",".join(f"{k}={v}" for k, v in sorted(nxt["by_type"].items())) or "-"
    with TICKS.open("a") as f:
        f.write(f'{nxt["at"]}\tbaseline={int(nxt["baseline"])}\tfound={found}\tsent={sent}\n')
    print(f"committed: found={found} sent={sent}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "diff":
        sys.exit(diff())
    if len(sys.argv) >= 3 and sys.argv[1] == "pr":
        sys.exit(one_pr(sys.argv[2], sys.argv[3:]))
    if len(sys.argv) >= 2 and sys.argv[1] == "commit":
        sent = sys.argv[sys.argv.index("--sent") + 1] if "--sent" in sys.argv else "0"
        sys.exit(commit(sent))
    sys.exit(__doc__)
