D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9557
# pair.sh LABEL-A LABEL-B GROUP...
a=$1 b=$2; shift 2
for l in $a $b; do bash $D/sh/arm.sh $l "$@" & done; wait
