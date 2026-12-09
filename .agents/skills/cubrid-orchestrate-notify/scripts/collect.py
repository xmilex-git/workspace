#!/usr/bin/env python3
"""Notifier collector: snapshot my open CUBRID PRs, the PRs I review, their bot TC PRs and my JIRA issues,
and diff the snapshot against the state file.

  collect.py diff              print {"baseline", "counts", "events"} (or {"error", "repeat"}), write state.next.json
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
LAST_ERROR, TICKS = STATE_DIR / "last_error.txt", STATE_DIR / "ticks.log"
KST = ZoneInfo("Asia/Seoul")
ORG = "org:CUBRID"
BODY_MAX = 700
# Checks whose state says nothing about the PR's tests: the TC gate stays red until the TC PRs merge.
IGNORED_CHECKS = {"Check TC PRs", "Greptile Review"}
# JIRA status a triaged issue reaches; an issue becomes work only in it (P5).
CONFIRMED = "Confirmed"

PR_FIELDS = """
  number title url headRefOid
  author { login }
  repository { nameWithOwner }
  commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 80) { nodes {
    __typename
    ... on CheckRun { name conclusion status detailsUrl }
    ... on StatusContext { context state targetUrl }
  } } } } } }
  reviews(last: 30) { nodes { id author { __typename login } state body submittedAt commit { oid } } }
  comments(last: 30) { nodes { id author { __typename login } createdAt body } }
  reviewThreads(last: 50) { nodes { comments(last: 10) { nodes { id author { __typename login } createdAt body path } } } }
  reviewRequests(first: 20) { nodes { requestedReviewer { ... on User { login } } } }
"""


def run(cmd):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    if p.returncode != 0:
        raise RuntimeError(f"{cmd[0]} {cmd[1]}: rc={p.returncode} {p.stderr.strip()[:300]}")
    return p.stdout


def graphql(query, **variables):
    cmd = ["gh", "api", "graphql", "-f", f"query={query}"]
    for k, v in variables.items():
        cmd += ["-F", f"{k}={v}"]
    return json.loads(run(cmd))["data"]


def search_prs(q):
    # shortcut: first 50 PRs per search and the last 30 comments/reviews per PR; paginate when a search returns 50
    query = "query($q: String!) { search(query: $q, type: ISSUE, first: 50) { nodes { ... on PullRequest {" + PR_FIELDS + "} } } }"
    return [n for n in graphql(query, q=q)["search"]["nodes"] if n]


def bot_tc_prs(engine_numbers):
    if not engine_numbers:
        return []
    parts = []
    for n in engine_numbers:
        for i, repo in enumerate(("cubrid-testcases", "cubrid-testcases-private-ex")):
            parts.append(f'r{n}_{i}: repository(owner: "CUBRID", name: "{repo}") {{ pullRequests(headRefName: "tc/pr-{n}", states: OPEN, first: 1) {{ nodes {{ {PR_FIELDS} }} }} }}')
    data = graphql("query {" + "\n".join(parts) + "}")
    return [pr for v in data.values() if v for pr in v["pullRequests"]["nodes"]]


def route_of(title, repo, number):
    m = re.search(r"CBRD-(\d+)", title or "")
    return f"cbrd-{m.group(1)}" if m else f"pr-{repo.split('/')[1]}-{number}"


def is_human(author, me):
    return bool(author) and author.get("__typename") != "Bot" and author.get("login") != me


def items_of(pr):
    """Every review, comment and thread comment of a PR as (id, kind, author, created, body, extra)."""
    out = []
    for r in pr["reviews"]["nodes"]:
        out.append((r["id"], "review", r["author"], r["submittedAt"], r["body"], {"state": r["state"]}))
    for c in pr["comments"]["nodes"]:
        out.append((c["id"], "comment", c["author"], c["createdAt"], c["body"], {}))
    for t in pr["reviewThreads"]["nodes"]:
        for c in t["comments"]["nodes"]:
            out.append((c["id"], "thread", c["author"], c["createdAt"], c["body"], {"path": c["path"]}))
    return out


def ci_of(pr):
    nodes = pr["commits"]["nodes"]
    rollup = nodes[0]["commit"]["statusCheckRollup"] if nodes else None
    ctx = rollup["contexts"]["nodes"] if rollup else []
    gha = sorted((c["context"], c["state"], c["targetUrl"] or "") for c in ctx
                 if c["__typename"] == "StatusContext" and c["context"].startswith("gha-ci:"))
    other_failed = sorted({c["name"] for c in ctx if c["__typename"] == "CheckRun"
                           and c["conclusion"] in ("FAILURE", "TIMED_OUT", "CANCELLED", "STARTUP_FAILURE")
                           and c["name"] not in IGNORED_CHECKS})
    return gha, other_failed


def pr_events(pr, kind, prev, me, baseline, events):
    repo, num = pr["repository"]["nameWithOwner"], pr["number"]
    base = {"route": route_of(pr["title"], repo, num), "pr": f"{repo}#{num}", "url": pr["url"], "title": pr["title"], "kind": kind}
    items = items_of(pr)
    my_reviews = [r for r in pr["reviews"]["nodes"] if r["author"] and r["author"]["login"] == me]
    if kind == "review":  # my latest decision approves the current head: an author's report asks nothing (P9)
        decided = [r for r in my_reviews if r["state"] in ("APPROVED", "CHANGES_REQUESTED")]
        base["approved_at_head"] = bool(decided) and decided[-1]["state"] == "APPROVED" \
            and (decided[-1]["commit"] or {}).get("oid") == pr["headRefOid"]
    requested = any((n["requestedReviewer"] or {}).get("login") == me for n in pr["reviewRequests"]["nodes"])
    rec = {"kind": kind, "head": pr["headRefOid"], "seen": sorted(i[0] for i in items), "requested": requested,
           "ci_sig": prev.get("ci_sig")}
    fresh = not prev
    if kind == "mine" and repo == "CUBRID/cubrid":
        gha, other_failed = ci_of(pr)
        pending = any(s in ("PENDING", "EXPECTED") for _, s, _ in gha)
        if gha and not pending:
            sig = json.dumps(gha)
            if sig != prev.get("ci_sig") and not baseline:
                failed = [c for c, s, _ in gha if s != "SUCCESS"]
                events.append({**base, "type": "ci_finished", "result": "failed" if failed else "green",
                               "failed_checks": failed, "other_failed_checks": other_failed,
                               "runs": sorted({u for _, _, u in gha if u}), "head": pr["headRefOid"][:10]})
            rec["ci_sig"] = sig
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
        if iid in seen or not is_human(author, me):
            continue
        events.append({**base, "type": ikind, "author": author["login"], "created": created,
                       "by_pr_author": author["login"] == (pr.get("author") or {}).get("login"),  # P3
                       "body": (body or "")[:BODY_MAX], **extra})
    return rec


def jira_jql(jql, fields, max_n=100):
    out = run(["cubrid-jira", "jql", jql, "--output", "json", "--fields", fields, "--max", str(max_n)])
    return json.loads(out)["issues"]


def jira_events(prev, now, baseline, events):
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
                if is_new and c["author"].get("name") != me:
                    events.append({"type": "jira_comment", "route": k.lower(), "issue": k, "summary": i["fields"]["summary"],
                                   "author": c["author"].get("name"), "created": c["created"], "body": (c.get("body") or "")[:BODY_MAX * 2],
                                   "url": f"https://jira.cubrid.org/browse/{k}?focusedCommentId={cid}"})
                maxid[k] = max(maxid.get(k, 0), cid)
    return {"me": me, "assigned": sorted(keys), "assigned_status": status, "since": now.strftime("%Y/%m/%d %H:%M"), "comment_max": maxid}


def diff():
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    prev = json.loads(STATE.read_text()) if STATE.exists() else None
    baseline = prev is None
    prev = prev or {"prs": {}, "jira": {}}
    now = datetime.now(KST)
    events = []
    try:
        me = run(["gh", "api", "user", "-q", ".login"]).strip()
        mine = search_prs(f"is:pr is:open {ORG} author:@me")
        review = {p["url"]: p for p in search_prs(f"is:pr is:open {ORG} review-requested:@me")}
        review.update({p["url"]: p for p in search_prs(f"is:pr is:open {ORG} reviewed-by:@me -author:@me")})
        engine = [p["number"] for p in mine if p["repository"]["nameWithOwner"] == "CUBRID/cubrid"]
        tc = bot_tc_prs(engine)
        for p in tc:  # my engine PR's bot TC PR stays `tc` even after I left a review on it (P1)
            review.pop(p["url"], None)
        prs = {}
        for kind, group in (("mine", mine), ("review", review.values()), ("tc", tc)):
            for pr in group:
                key = f'{pr["repository"]["nameWithOwner"]}#{pr["number"]}'
                prs[key] = pr_events(pr, kind, prev["prs"].get(key, {}), me, baseline, events)
        jira = jira_events(prev["jira"], now, baseline, events)
    except (RuntimeError, subprocess.TimeoutExpired, KeyError, ValueError) as e:
        msg = str(e)[:400]
        repeat = LAST_ERROR.exists() and LAST_ERROR.read_text() == msg
        LAST_ERROR.write_text(msg)
        print(json.dumps({"error": msg, "repeat": repeat}, ensure_ascii=False))
        return 2
    LAST_ERROR.unlink(missing_ok=True)
    counts = {"mine": len(mine), "review": len(review), "tc": len(tc), "jira_assigned": len(jira["assigned"])}
    by_type = {}
    for e in events:
        by_type[e["type"]] = by_type.get(e["type"], 0) + 1
    NEXT.write_text(json.dumps({"prs": prs, "jira": jira, "at": now.isoformat(timespec="seconds"),
                                "baseline": baseline, "by_type": by_type}, ensure_ascii=False))
    print(json.dumps({"baseline": baseline, "me": {"github": me, "jira": jira["me"]}, "counts": counts, "events": events},
                     ensure_ascii=False, indent=1))
    return 0


def commit(sent):
    if not NEXT.exists():
        print("no state.next.json: run diff first")
        return 1
    nxt = json.loads(NEXT.read_text())
    NEXT.replace(STATE)
    found = ",".join(f"{k}={v}" for k, v in sorted(nxt["by_type"].items())) or "-"
    with TICKS.open("a") as f:
        f.write(f'{nxt["at"]}\tbaseline={int(nxt["baseline"])}\tfound={found}\tsent={sent}\n')
    print(f"committed: found={found} sent={sent}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "diff":
        sys.exit(diff())
    if len(sys.argv) >= 2 and sys.argv[1] == "commit":
        sent = sys.argv[sys.argv.index("--sent") + 1] if "--sent" in sys.argv else "0"
        sys.exit(commit(sent))
    sys.exit(__doc__)
