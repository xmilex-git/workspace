#!/bin/bash
# cti.sh <apalache run dir>: State0 and the lines of State1 that differ, from violation1.tla
f=$(find "$1" -name violation1.tla | head -1)
awk '/^State0 ==/{s=0} /^State1 ==/{s=1} /^\(\* State1/{next} s==0 && /^    \/\\/{a[++n]=$0} s==1 && /^    \/\\/{b[++m]=$0} END{for(i=1;i<=n;i++)print "S0 "a[i]; for(i=1;i<=m;i++){f=0; for(j=1;j<=n;j++) if(a[j]==b[i]) f=1; if(!f) print "S1 "b[i]}}' "$f"
grep -m1 "_transition" "$f"
