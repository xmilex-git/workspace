#!/bin/bash
# down.sh <run-tag>: remove the run's containers and network (the run directory stays for reading)
TAG="${1:?run tag}"
for c in $(podman ps -a --filter "name=u3_${TAG}_" --format '{{.Names}}'); do podman rm -f -t 2 "$c" >/dev/null && echo "removed $c"; done
podman network exists "u3_${TAG}_net" && podman network rm "u3_${TAG}_net" >/dev/null
exit 0
