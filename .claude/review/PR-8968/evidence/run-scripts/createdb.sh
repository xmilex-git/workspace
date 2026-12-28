# usage: bash createdb.sh head|base
. "$(dirname "$0")/env.sh" "$1"
cd $CUBRID_DATABASES && cubrid createdb --db-volume-size=256M --log-volume-size=256M $DB en_US.utf8 > $R/$V/createdb.log 2>&1; echo "createdb rc=$?"
