#!/bin/bash
# record.sh <run> <experiment> [mutant]: one smoke experiment on the instrumented install with the trace on; the
# server is started for the run and stopped after it. The log is <scratch>/tla/<run>.raw.
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r686; R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r686
T=$HOME/optdebug/CUBRID-cas-fold-v2-686-tla
mkdir -p $R/tla; : > $R/tla/$1.raw
export CUBRID_TLA_TRACE=$R/tla/$1.raw
[ -n "${3:-}" ] && export CUBRID_TLA_MUTANT=$3
bash $H/setup.sh $T > $R/tla/$1.setup 2>&1
TAGSUFFIX=tla-$1 bash $H/smoke_r686.sh $T $2 > $R/tla/$1.smoke 2>&1
bash $H/stop.sh $T > $R/tla/$1.stop 2>&1
echo "$1: $(/usr/bin/grep -c TLATRACE $R/tla/$1.raw) events; $(/usr/bin/grep -E '^OBS' $R/tla/$1.smoke | tr '\n' ';') $(/usr/bin/grep -E '^INFO fingerprint' $R/tla/$1.smoke)"
