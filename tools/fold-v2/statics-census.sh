#!/bin/bash
# statics-census.sh <base build tree> <new build tree> [<fold worktree> <develop ref>]
#
# What a change (a develop merge into the fold, above all) adds to the process and thread variables of the server
# library, read from the objects of two build trees (optdebug or unit trees of the same configuration):
#   NEW  <object> SHARED|TLS <binding> <name>   a writable data object (.data*/.bss* outside .data.rel.ro) or a TLS
#        object of <new>'s server library that the same object of <base> does not have; a new object file lists
#        all of its own. Compiler artifacts are left out (guard variables, DW.ref, cubconn::statistics::
#        worker_to_string), and anonymous objects (._N) are compared by count, size and section, not by number.
#   UNLISTED <file>   with <fold worktree> and <develop ref>: a file develop compiles only into its client library
#        (cs/CMakeLists.txt, not cubrid/CMakeLists.txt) that <new>'s server library compiles and that
#        unit_tests/fold/test_fold_statics.cpp SOURCES does not list, so that test does not check it.
# Every NEW line is judged: SHARED is safe only when nothing writes it after server boot or it is synchronized
# (test_fold_statics' SHARED table states the reason for its files); TLS must end each session as the thread began
# it or be in driver_session.cpp tls_Kept (the optdebug session-end check). Every UNLISTED file goes into SOURCES.
#
# Output (tab-separated), objects in byte order: NEW lines, then UNLISTED lines; a count of the client-only files on
# stderr.
# Example: tools/fold-v2/statics-census.sh ~/dev/cubrid-worktree/cf747/build_preset_optdebug \
#            ~/dev/cubrid-worktree/cf746/build_preset_optdebug ~/dev/cubrid-worktree/cf746 origin/develop
set -u
export LC_ALL=C
base=${1:?base build tree}
new=${2:?new build tree}
dir=cubrid/CMakeFiles/cubrid.dir

# <kind> TAB <binding> TAB <size> TAB <section> TAB <demangled name> of one object's writable and TLS data objects
variables() {
  [ -f "$1" ] || return 0
  awk 'FILENAME == ARGV[1] { if (match ($0, /^ *\[ *[0-9]+\] +[^ ]+/)) { split (substr ($0, RSTART, RLENGTH), s, /[][ ]+/); sec[s[2]] = s[3] }; next }
       NF >= 8 && ($4 == "OBJECT" || $4 == "TLS") && $7 != "UND" {
         n = ($7 in sec) ? sec[$7] : $7
         if ($4 == "OBJECT" && ((n !~ /^\.data/ && n !~ /^\.bss/) || n ~ /^\.data\.rel\.ro/)) next
         print ($4 == "TLS" ? "TLS" : "SHARED") "\t" $5 "\t" $3 "\t" n "\t" $8 }' \
      <(readelf -SW "$1") <(readelf -sW "$1") \
    | c++filt \
    | /usr/bin/grep -vE $'\t(guard variable|DW\\.ref\\.|cubconn::statistics::worker_to_string$)'
}

# named: <name> TAB <kind> TAB <binding>, one line per distinct object
named() { awk -F'\t' '$5 !~ /^\._[0-9]+$/ { print $5 "\t" $1 "\t" $2 }' | sort -u; }
# anonymous: <kind> TAB <binding> TAB <size> TAB <section> TAB <count>
anonymous() { awk -F'\t' '$5 ~ /^\._[0-9]+$/ { print $1 "\t" $2 "\t" $3 "\t" $4 }' | sort | uniq -c \
                | awk '{ c = $1; sub (/^ *[0-9]+ /, ""); print $0 "\t" c }'; }

(cd "$new/$dir" && find . -name '*.o' | sed 's|^\./||' | sort) | while read -r rel; do
  b="$base/$dir/$rel"
  tag=""; [ -f "$b" ] || tag=" (new object)"
  nv=$(variables "$new/$dir/$rel"); bv=$(variables "$b")
  comm -23 <(printf '%s\n' "$nv" | named) <(printf '%s\n' "$bv" | named) \
    | awk -F'\t' -v rel="$rel" -v tag="$tag" 'NF { print "NEW\t" rel "\t" $2 "\t" $3 "\t" $1 tag }'
  awk -F'\t' -v rel="$rel" -v tag="$tag" '
    FILENAME == ARGV[1] { if (NF) base[$1 "\t" $2 "\t" $3 "\t" $4] = $5; next }
    NF { d = $5 - base[$1 "\t" $2 "\t" $3 "\t" $4]
         if (d > 0) print "NEW\t" rel "\t" $1 "\t" $2 "\t" d " anonymous object(s) of " $3 " bytes in " $4 tag }' \
    <(printf '%s\n' "$bv" | anonymous) <(printf '%s\n' "$nv" | anonymous)
done

[ $# -ge 4 ] || exit 0
wt=$3; ref=$4
files() { git -C "$wt" show "$ref:$1" | /usr/bin/grep -oE '[A-Za-z0-9_./${}-]+\.(c|cpp)\b' | sed 's|.*/||' | sort -u; }
client=$(comm -23 <(files cs/CMakeLists.txt) <(files cubrid/CMakeLists.txt))
server=$(cd "$new/$dir" && find . -name '*.o' | sed 's|.*/||; s|\.o$||' | sort -u)
sources=$(awk '/SOURCES\[\] =/ { on = 1 } on { print } on && /};/ { exit }' "$wt/unit_tests/fold/test_fold_statics.cpp" \
            | /usr/bin/grep -oE '"[^"]+"' | tr -d '"' | sort -u)
inserver=$(comm -12 <(printf '%s\n' "$client") <(printf '%s\n' "$server"))
comm -23 <(printf '%s\n' "$inserver") <(printf '%s\n' "$sources") | awk 'NF { print "UNLISTED\t" $0 }'
echo "# $(printf '%s\n' "$inserver" | /usr/bin/grep -c .) client-only files of $ref in the fold server," \
     "$(comm -12 <(printf '%s\n' "$inserver") <(printf '%s\n' "$sources") | /usr/bin/grep -c .) in SOURCES" >&2
