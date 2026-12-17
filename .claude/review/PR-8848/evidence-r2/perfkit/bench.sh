#!/bin/bash
# bench.sh <run-dir> <base12> <head12> <rounds>: q3/q4 on t_oos with a 256M buffer, interleaved base/head/off;
# oscache = volume file read into the OS cache first, 3 statements in one SA process (each reads the table from the
# OS cache); cold = the volume file's cache dropped (dd iflag=nocache), 1 statement
R=$1; B=$R/install-$2; H=$R/install-$3; N=$4
VOL=$CUBRID_DATABASES/radb/radb
sda() { awk '$3=="sda"{print $6*512}' /proc/diskstats; }
one() { lab=$1 inst=$2 f=$3 mode=$4
  if [ $mode = cold ]; then dd if=$VOL iflag=nocache count=0 status=none; else cat $VOL > /dev/null; fi
  r0=$(sda); l0=$(cut -d' ' -f1 /proc/loadavg)
  t=$(cd $CUBRID_DATABASES/radb && CUBRID=$inst PATH=$inst/bin:/usr/bin:/bin LD_LIBRARY_PATH=$inst/lib csql -S -u dba -i $R/kit/$f radb 2>&1 | grep -oE 'selected\. \([0-9.]+ sec' | grep -oE '[0-9.]+' | tr '\n' ' ')
  r1=$(sda)
  echo "$mode $lab $f times=[ $t] sda_read_MB=$(( (r1 - r0) / 1048576 )) load=$l0"
}
for r in $(seq 1 $N); do
  for q in q3 q4; do
    one base $B ${q}x3.sql oscache; one head $H ${q}x3.sql oscache; one off $H ${q}x3_off.sql oscache
    one base $B ${q}x1.sql cold;    one head $H ${q}x1.sql cold;    one off $H ${q}x1_off.sql cold
  done
done
