#!/bin/bash
# start.sh <run-tag> [nodes=2]: createdb on every node, heartbeat start in node order, wait until node 1 is active
TAG="${1:?run tag}"; N="${2:-2}"
for n in $(seq 1 "$N"); do podman exec u3_${TAG}_n$n bash /probe/node.sh init & done; wait
for n in $(seq 1 "$N"); do podman exec ${ENVV:-} u3_${TAG}_n$n bash /probe/node.sh hb start | tail -n 1; done
for _ in $(seq 1 60); do
  case "$(podman exec u3_${TAG}_n1 bash /probe/node.sh mode)" in *"is active"*) break;; esac
  sleep 2
done
for n in $(seq 1 "$N"); do podman exec u3_${TAG}_n$n bash /probe/node.sh mode; done
