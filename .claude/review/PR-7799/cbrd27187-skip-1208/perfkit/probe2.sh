#!/usr/bin/env bash
# discriminating probe: the same parallel group by skip join with a covered inner lookup (rows pass through) and a heap
# inner lookup (rows held by the worker's nested-loop batch); serial and LIMIT forms as references
set -u
D=$1 P=$2
u() { bash "$RUN/perfkit/unit.sh" "$@"; }
u "$P" pr 4 probe2 dcov a b
u "$P" pr 4 probe2 dheap a b c
u "$P" pr 4 probe2 dheapnp a
u "$P" pr 4 probe2 dheaplim a
u "$D" dev 4 probe2 dheaplim a b
u "$D" dev 4 probe2 dheap a
echo "PROBE2 DONE $(date '+%F %T')"
