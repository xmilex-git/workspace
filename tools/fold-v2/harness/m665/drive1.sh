#!/bin/bash
# drive1.sh: develop CAS vs fold, workload C, 8 cores x2 rounds then 4 cores x1 (results.txt gets every RESULT line).
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/p99
D=$HOME/release/CUBRID-develop-7ccb5bc867-p99; F=$HOME/release/CUBRID-fold-p99
INST=$D LABEL=develop bash $S/ycsb-local.sh load
INST=$D LABEL=develop bash $S/ycsb-local.sh run C 1
INST=$F LABEL=fold FOLD=1 bash $S/ycsb-local.sh run C 2
INST=$D LABEL=develop bash $S/ycsb-local.sh run C 2
CPUS=32-35 INST=$D LABEL=develop bash $S/ycsb-local.sh run C 4c1
CPUS=32-35 INST=$F LABEL=fold FOLD=1 bash $S/ycsb-local.sh run C 4c1
echo DRIVE DONE
