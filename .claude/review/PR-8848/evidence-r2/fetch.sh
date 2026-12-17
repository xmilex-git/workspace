#!/bin/bash
# fetch.sh: download and extract the four CI tarballs for the r2 A/B
set -eu
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
H=61f051e09650435505445366ed15caa22c80f4b0
B=3d41155f12ea968a2e2ff547ff21ad1d1be7dd56
get() { L=$1 URL=$2
  mkdir -p $S/runtime/$L; cd $S/runtime/$L
  curl --noproxy '*' -sf -o CUBRID.tar.gz $URL/CUBRID.tar.gz
  curl --noproxy '*' -sf -o build.meta $URL/build.meta
  tar xzf CUBRID.tar.gz && rm -f CUBRID.tar.gz
  echo "$L $(grep -E '^(sha|mode)=' build.meta | tr '\n' ' ') libcubrid=$(sha256sum CUBRID/lib/libcubrid.so | cut -c1-16)"
}
get head-release http://192.168.1.48:30080/builds/pr/$H/release &
get head-debug http://192.168.1.48:30080/builds/pr/$H/debug &
get base-release http://192.168.1.48:30080/builds/develop/$B/release &
get base-debug http://192.168.1.48:30080/builds/develop/$B/debug &
wait
