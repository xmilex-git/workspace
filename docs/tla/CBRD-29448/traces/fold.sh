#!/usr/bin/env bash
# usage: fold.sh <recorded log> > <trace log>: names the threads by their role, keeps the first Found of each worker (it finds the interrupt
# again in its cleanup) and puts the Clear of section_end () into its Close
awk '{ delete f; for (i = 1; i <= NF; i++) { split ($i, kv, "="); f[kv[1]] = kv[2] } }
     f["a"] == "Open" { L = f["p"]; print "TLATRACE seq=" ++n " a=Open p=L sections=" f["sections"] }
     f["a"] == "Cancel" { print "TLATRACE seq=" ++n " a=Cancel p=u" }
     f["a"] == "Found" && !(f["p"] in w) { w[f["p"]] = ++k; print "TLATRACE seq=" ++n " a=Found p=w" k " sections=" f["sections"] }
     f["a"] == "Close" { c = "TLATRACE seq=" ++n " a=Close p=L sections=" f["sections"] " kept=" f["kept"] " intr=" f["intr"] " err=" f["err"]; pend = 1; next }
     f["a"] == "Clear" && pend { print c " cleared=1"; pend = 0 }
     END { if (pend) print c " cleared=0" }' "$1"
