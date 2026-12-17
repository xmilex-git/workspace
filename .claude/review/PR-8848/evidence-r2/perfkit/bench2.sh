#!/bin/bash
# bench2.sh <run-dir> <base12> <head12> <rounds> <db> <prefix>...: as bench.sh, for the queries <prefix>x3/x1(_off).sql
# of database <db>; oscache = the volume files read into the OS cache, cold = their cache dropped (dd iflag=nocache)
R=$1; B=$R/install-$2; H=$R/install-$3; N=$4; DB=$5; shift 5
VOLS=$(ls $CUBRID_DATABASES/$DB/$DB $CUBRID_DATABASES/$DB/${DB}_x* 2>/dev/null)
sda() { awk '$3=="sda"{print $6*512}' /proc/diskstats; }
one() { lab=$1 inst=$2 f=$3 mode=$4
  for v in $VOLS; do if [ $mode = cold ]; then dd if=$v iflag=nocache count=0 status=none; else cat $v > /dev/null; fi; done
  r0=$(sda); l0=$(cut -d' ' -f1 /proc/loadavg)
  t=$(cd $CUBRID_DATABASES/$DB && CUBRID=$inst PATH=$inst/bin:/usr/bin:/bin LD_LIBRARY_PATH=$inst/lib csql -S -u dba -i $R/kit/$f $DB 2>&1 | grep -oE 'selected\. \([0-9.]+ sec' | grep -oE '[0-9.]+' | tr '\n' ' ')
  r1=$(sda)
  echo "$mode $lab $f times=[ $t] sda_read_MB=$(( (r1 - r0) / 1048576 )) load=$l0"
}
for r in $(seq 1 $N); do
  for q in "$@"; do
    one base $B ${q}x3.sql oscache; one head $H ${q}x3.sql oscache; one off $H ${q}x3_off.sql oscache
    one base $B ${q}x1.sql cold;    one head $H ${q}x1.sql cold;    one off $H ${q}x1_off.sql cold
  done
done
