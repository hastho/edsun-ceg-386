#!/bin/bash
# mkdos.sh - write the Turbo Pascal package for the 386 into dos/
#
#   dos/BUILD.BAT, dos/README.TXT      from tools/dos/
#   dos/COMMON, 1-START, 2-LINES,      every source and batch file of the
#   3-COLOUR, 4-TEXT (+ 4-TEXT/TST)    milestone, text files with CRLF
#
# Test data (.MD, .KEY, .TXT) and binary data is copied byte for byte; the Python and shell
# tools stay behind (they run on Linux).  Generated test files are made
# once: 4-TEXT/BIG.MD (MKBIG.PY), 4-TEXT/TST/BIG.PGM (MKIMAGE.PY BIG) and
# the GIFs (MKGIF.PY).  Nothing is deleted: what the 386 wrote into dos/
# (EXEs, logs, test results) stays.  Spelling dictionaries are not part
# of the repository; copy them into dos/4-TEXT yourself (see Makefile).
set -e
cd "$(dirname "$0")/.."
OUT=${DOSOUT:-dos}   # DOSOUT=dir: write the package elsewhere
crlf() { sed 's/\r$//; s/$/\r/' "$1" > "$2"; }

n=0
for d in COMMON 1-START 2-LINES 3-COLOUR 4-TEXT 4-TEXT/TST; do
  mkdir -p "$OUT/$d"
  for f in $(git ls-files "$d" | grep "^$d/[^/]*$"); do
    b=$(basename "$f")
    case "$b" in
      *.PY|*.py|*.sh|*.md) continue ;;
      *.PAS|*.INC|*.BAT) crlf "$f" "$OUT/$d/$b" ;;
      *) cp "$f" "$OUT/$d/$b" ;;   # test data and binaries: bytes as they are
    esac
    n=$((n + 1))
  done
done
for f in tools/dos/*; do crlf "$f" "$OUT/$(basename "$f")"; n=$((n + 1)); done

# generated test data
[ -f $OUT/4-TEXT/BIG.MD ] || { python3 4-TEXT/MKBIG.PY | sed 's/$/\r/' > $OUT/4-TEXT/BIG.MD; echo "made 4-TEXT/BIG.MD"; }
if [ ! -f $OUT/4-TEXT/TST/BIG.PGM ]; then
  R=$PWD; T=$(mktemp -d); (cd $T && python3 "$R/4-TEXT/MKIMAGE.PY" BIG > /dev/null)
  mv $T/BIG.PGM $OUT/4-TEXT/TST/; rm -rf $T; echo "made 4-TEXT/TST/BIG.PGM"
fi
[ -f $OUT/4-TEXT/TST/COL.GIF ] || { python3 4-TEXT/MKGIF.PY $OUT/4-TEXT/TST > /dev/null; echo "made the GIFs"; }
echo "$n files written to $OUT/"
