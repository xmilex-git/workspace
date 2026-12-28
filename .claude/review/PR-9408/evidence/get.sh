#!/bin/bash
# get.sh <label> <url dir>
D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408/runtime
mkdir -p "$D/$1" && cd "$D/$1" || exit 1
curl -s --noproxy '*' "$2/build.meta" -o build.meta
curl -s --noproxy '*' "$2/CUBRID.tar.gz" | tar xz || exit 1
echo "$1: $(ls) $(find . -maxdepth 3 -name libcubrid.so.11.5 -exec sha256sum {} +)"
