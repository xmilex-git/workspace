#!/bin/bash
# node-poll.sh <tag>: HOOK of m662/ycsb-node.sh (cwd = the run's out/); starts node-poll.py 40 s into the measured run.
T=${1:?tag}; sleep ${PROBE_DELAY:-40}; python3 "$(dirname "$0")/node-poll.py" ${PROBE_SECS:-40} ${PROBE_MS:-10} > $PWD/$T.poll 2>&1; cat $PWD/$T.poll
