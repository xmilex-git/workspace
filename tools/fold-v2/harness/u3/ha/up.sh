#!/bin/bash
# up.sh <run-tag> <install> [nodes=2]: an HA cluster of map ticket #669 (U3) in rootless podman, one container per
# node (private network, an install copy per node, --ipc=private, cores bound to the host). After ws691/scripts/up.sh.
# RUN_NAME: the run directory under runs/ (default: the tag), which must not exist yet.
# EXTRA_CONF: lines appended to every node's cubrid.conf; EXTRA_HA: lines appended to cubrid_ha.conf.
set -euo pipefail
D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/u3
IMG=docker.io/cubridci/cubridci@sha256:16034cb1f0965880f62b8b95477c7a6bf6561e28701cfb9c01dbef7131830608
TAG="${1:?run tag}"; INST="${2:?install}"; N="${3:-2}"
R=$D/runs/${RUN_NAME:-$TAG}
[ ! -e "$R/n1" ] || { echo "run directory $R is in use: a run gets a directory of its own"; exit 2; }
NET=u3_${TAG}_net
SUB=${SUB:-10.89.169}
mkdir -p "$R"
podman network exists "$NET" || podman network create --subnet $SUB.0/24 "$NET" >/dev/null
nodes=$(seq -s: -f 'hanode%g' 1 "$N")
sync=$(for _ in $(seq 1 "$N"); do printf 'sync:'; done); sync=${sync%:}
for n in $(seq 1 "$N"); do
  mkdir -p "$R/n$n" "$R/cores/n$n"
  [ -d "$R/n$n/CUBRID" ] || cp -a --reflink=auto "$INST" "$R/n$n/CUBRID"
  C=$R/n$n/CUBRID/conf
  cp "$INST/conf/cubrid.conf" "$C/cubrid.conf"
  printf 'ha_mode=on\nforce_remove_log_archives=no\nlog_max_archives=10\n%s\n' "${EXTRA_CONF:-}" >>"$C/cubrid.conf"
  printf '[common]\nha_port_id=59901\nha_node_list=hagrp@%s\nha_db_list=hadb\nha_copy_sync_mode=%s\nha_apply_max_mem_size=500\n%s\n' \
    "$nodes" "$sync" "${EXTRA_HA:-}" >"$C/cubrid_ha.conf"
done
hosts=()
for n in $(seq 1 "$N"); do hosts+=( --add-host "hanode$n:$SUB.1$n" ); done
for n in $(seq 1 "$N"); do
  name=u3_${TAG}_n$n
  podman container exists "$name" && continue
  podman run -d --init --name "$name" --hostname "hanode$n" \
    --network "$NET" --ip "$SUB.1$n" "${hosts[@]}" \
    --ipc=private --cgroupns=private --shm-size=2g --ulimit core=-1 \
    -e CUBRID=/home/CUBRID -e CUBRID_DATABASES=/home/CUBRID/databases \
    -e LD_LIBRARY_PATH=/home/CUBRID/lib -e TZ=Asia/Seoul \
    -v "$R/n$n/CUBRID:/home/CUBRID:rw" \
    -v "$R/cores/n$n:/data/core:rw" \
    -v "$D/ha:/probe:ro" \
    --entrypoint /bin/sleep "$IMG" infinity >/dev/null
  echo "started $name"
done
podman ps --filter "name=u3_${TAG}_" --format '{{.Names}} {{.Status}}'
