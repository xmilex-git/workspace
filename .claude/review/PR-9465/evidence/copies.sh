cd /home/cubrid/dev/workspace; R=$PWD/.git_ignored_dir/scratch/pr9465/runtime
for a in base head; do for m in release debug; do just install-copy $R/$a-$m/orig $HOME/pr9465/$a-$m 2>&1 | tail -1 & done; done; wait
