#!/usr/bin/env python3
"""Convert recorded TLATRACE logs into TLA+ trace sequences for OvfLeftoverTrace."""

import os
import re
import sys


def parse_oid(s):
    a, b, c = (int(x) for x in s.split("|"))
    return None if (a < 0 or b < 0 or c < 0) else (a, b, c)


def parse_vpid(s):
    a, b = (int(x) for x in s.split("|"))
    return None if (a < 0 or b < 0) else (a, b)


def parse_line(line):
    m = re.search(r"TLATRACE\s+(.*)$", line.strip())
    if not m:
        return None
    kv = {}
    for tok in m.group(1).split():
        if "=" in tok:
            k, v = tok.split("=", 1)
            kv[k] = v
    return kv


def load_raw(path):
    events = []
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            kv = parse_line(raw)
            if kv:
                events.append(kv)
    return events


def collect_symbols(all_events):
    oids = set()
    vpids = set()
    for kv in all_events:
        for k in ("oid", "moved", "deleted", "last_oid", "next_sep", "sep_oid"):
            if k in kv:
                o = parse_oid(kv[k])
                if o is not None:
                    oids.add(o)
        for k in ("page", "target", "dirpage"):
            if k in kv:
                v = parse_vpid(kv[k])
                if v is not None:
                    vpids.add(v)
        if kv.get("a") == "KeyDump":
            if "oids" in kv:
                for tok in kv["oids"].split(","):
                    if tok:
                        o = parse_oid(tok)
                        if o is not None:
                            oids.add(o)
            if "ents" in kv:
                for tok in kv["ents"].split(","):
                    if "@" in tok:
                        os_, vs_ = tok.split("@", 1)
                        o = parse_oid(os_)
                        v = parse_vpid(vs_)
                        if o is not None:
                            oids.add(o)
                        if v is not None:
                            vpids.add(v)
    oid_map = {o: idx + 1 for idx, o in enumerate(sorted(oids))}
    vpid_map = {v: idx + 1 for idx, v in enumerate(sorted(vpids))}
    return oid_map, vpid_map


def enc_oid(s, oid_map):
    o = parse_oid(s)
    return 0 if o is None else oid_map[o]


def enc_vpid(s, vpid_map):
    v = parse_vpid(s)
    return 0 if v is None else vpid_map[v]


def empty_rec(act):
    return {
        "act": act,
        "oid": 0,
        "moved": 0,
        "page": 0,
        "purpose": 0,
        "hit": 0,
        "found": 0,
        "pages_read": 0,
        "keep_last": 0,
        "has_next": 0,
        "last_oid": 0,
        "next_sep": 0,
        "split_at": 0,
        "num_objects": 0,
        "sep_oid": 0,
    }


def build_trace(events, oid_map, vpid_map):
    out = []
    dump = None
    for kv in events:
        act = kv.get("a", "")
        if act == "Swap":
            r = empty_rec("Swap")
            r["oid"] = enc_oid(kv["deleted"], oid_map)
            r["moved"] = enc_oid(kv["moved"], oid_map)
            r["page"] = enc_vpid(kv["page"], vpid_map)
            out.append(r)
        elif act == "CrashAfterSwap":
            r = empty_rec("CrashAfterSwap")
            r["oid"] = enc_oid(kv["deleted"], oid_map)
            r["moved"] = enc_oid(kv["moved"], oid_map)
            r["page"] = enc_vpid(kv["page"], vpid_map)
            out.append(r)
        elif act == "SplitKeepLast":
            r = empty_rec("SplitKeepLast")
            r["page"] = enc_vpid(kv["target"], vpid_map)
            r["keep_last"] = int(kv["keep_last"])
            r["has_next"] = int(kv["has_next"])
            r["last_oid"] = enc_oid(kv["last_oid"], oid_map)
            r["next_sep"] = enc_oid(kv["next_sep"], oid_map)
            r["split_at"] = int(kv["split_at"])
            r["num_objects"] = int(kv["num_objects"])
            r["sep_oid"] = enc_oid(kv["sep_oid"], oid_map)
            out.append(r)
        elif act == "LeftoverCheck":
            r = empty_rec("LeftoverCheck")
            r["oid"] = enc_oid(kv["oid"], oid_map)
            r["purpose"] = int(kv["purpose"])
            r["hit"] = int(kv["hit"])
            r["page"] = enc_vpid(kv["page"], vpid_map)
            out.append(r)
        elif act == "DirLookup":
            r = empty_rec("DirLookup")
            r["oid"] = enc_oid(kv["oid"], oid_map)
            r["purpose"] = int(kv["purpose"])
            r["found"] = int(kv["found"])
            r["page"] = enc_vpid(kv["page"], vpid_map)
            r["pages_read"] = int(kv["pages_read"])
            out.append(r)
        elif act == "KeyDump":
            part = kv.get("part", "")
            if part == "leaf":
                dump = {
                    "leaf": [enc_oid(x, oid_map) for x in kv.get("oids", "").split(",") if x],
                    "pages": [],
                    "dir": [],
                }
            elif part == "page" and dump is not None:
                pg = enc_vpid(kv["page"], vpid_map)
                oids = [enc_oid(x, oid_map) for x in kv.get("oids", "").split(",") if x]
                dump["pages"].append((pg, oids))
            elif part == "dir" and dump is not None:
                ents = []
                for tok in kv.get("ents", "").split(","):
                    if "@" in tok:
                        os_, vs_ = tok.split("@", 1)
                        ents.append((enc_oid(os_, oid_map), enc_vpid(vs_, vpid_map)))
                dump["dir"].extend(ents)
            elif part == "end" and dump is not None:
                all_pages_sorted = all(
                    oids == sorted(oids) and len(oids) > 0 for _, oids in dump["pages"]
                )
                flat = [o for _, oids in dump["pages"] for o in oids]
                chain_sorted = all(flat[i] <= flat[i + 1] for i in range(len(flat) - 1))
                dir_matches_pages = [v for _, v in dump["dir"]] == [pg for pg, _ in dump["pages"]]
                dir_seps_sorted = all(
                    dump["dir"][i][0] <= dump["dir"][i + 1][0]
                    for i in range(1, len(dump["dir"]) - 1)
                )
                seps_bound_pages = all(
                    (i == 0 or dump["dir"][i][0] <= dump["pages"][i][1][0])
                    and (i + 1 >= len(dump["dir"]) or dump["pages"][i][1][-1] <= dump["dir"][i + 1][0])
                    for i in range(len(dump["pages"]))
                )
                r = empty_rec("KeyDumpSummary")
                r["oid"] = dump["leaf"][0] if dump["leaf"] else 0
                r["page"] = dump["pages"][0][0] if dump["pages"] else 0
                r["pages_read"] = len(dump["pages"])
                r["found"] = 1 if (
                    all_pages_sorted
                    and chain_sorted
                    and dir_matches_pages
                    and dir_seps_sorted
                    and seps_bound_pages
                ) else 0
                r["last_oid"] = dump["pages"][0][1][-1] if dump["pages"] else 0
                r["next_sep"] = dump["dir"][1][0] if len(dump["dir"]) > 1 else 0
                out.append(r)
                dump = None
    return out


def format_seq(name, recs):
    lines = [f"{name} == <<"]
    fields = [
        "act", "oid", "moved", "page", "purpose", "hit", "found",
        "pages_read", "keep_last", "has_next", "last_oid", "next_sep",
        "split_at", "num_objects", "sep_oid",
    ]
    for i, r in enumerate(recs):
        parts = []
        for k in fields:
            v = f'"{r[k]}"' if k == "act" else str(r[k])
            parts.append(f"{k} |-> {v}")
        sep = "," if i + 1 < len(recs) else ""
        lines.append("  [" + ", ".join(parts) + "]" + sep)
    lines.append(">>")
    return "\n".join(lines)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    spec_dir = os.path.dirname(here)
    direct_path = os.path.join(here, "direct.log")
    split_path = os.path.join(here, "split.log")
    out_path = os.path.join(spec_dir, "OvfLeftoverTraceData.tla")

    direct_ev = load_raw(direct_path)
    split_ev = load_raw(split_path)
    oid_map, vpid_map = collect_symbols(direct_ev + split_ev)
    direct_tr = build_trace(direct_ev, oid_map, vpid_map)
    split_tr = build_trace(split_ev, oid_map, vpid_map)

    max_id = max(len(oid_map), len(vpid_map), 1)
    content = [
        "----------------------- MODULE OvfLeftoverTraceData -----------------------",
        "(* Auto-generated from instrumented PR 8714 traces (file order preserved). *)",
        f"TraceMaxId == {max_id}",
        "",
        format_seq("DirectTrace", direct_tr),
        "",
        format_seq("SplitTrace", split_tr),
        "=============================================================================",
        "",
    ]
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(content))
    print(f"Wrote {out_path}: DirectTrace={len(direct_tr)} events, SplitTrace={len(split_tr)} events, OIDs={len(oid_map)}, VPIDs={len(vpid_map)}")


if __name__ == "__main__":
    main()
