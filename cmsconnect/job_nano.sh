#!/bin/bash
# CMS Connect job: short DSTs of the production -> delphi-nanoaod -> EOS
# Usage: job_nano.sh <sample> <input base URL> <output base URL|none> <seed> [<seed> ...]
#   reads <input base>/<sample>/<seed>/{fort.26,qqps}.sdst; for tau94 and tau95 the archived KK2f tau pairs in the
#   Open Data, where <seed> is the run number in the file name. Writes <output base>/<sample>/<sample>-<seed>.{root,json}
# The conversion can be repeated, so existing output files are overwritten (unlike in job.sh).
# A file that fails does not stop the others; the job then ends with the exit code of the last failure.
# Exit codes: 10 CVMFS, 12 xrdcp/proxy, 13 tar, 14 converter does not load, 15 bad argument,
#             16 input copy failed, 20 conversion failed, 21 validation failed, 30 output copy failed
set -uo pipefail
SAMPLE="${1:?sample}"; IN="${2:?input base URL}"; OUT="${3:?output base URL or none}"; shift 3
TOP="$PWD"
fail() { echo "ERROR: $2"; exit "$1"; }
[ $# -gt 0 ] || fail 15 "no seeds"
case "$SAMPLE" in
  py9[45]|hw9[45]) DST=fort.26.sdst ;;
  qqps9[45]) DST=qqps.sdst ;;
  tau94) ARC=v94c ;;
  tau95) ARC=v95d ;;
  *) fail 15 "unknown sample $SAMPLE" ;;
esac

echo "== $(date -u +%FT%TZ) host=$(hostname) site=${GLIDEIN_CMSSite:-local} sample=$SAMPLE files=$# out=$OUT"
LCG=/cvmfs/sft.cern.ch/lcg/views/LCG_110/x86_64-el9-gcc15-opt/setup.sh
for p in /cvmfs/delphi.cern.ch/setup.sh /cvmfs/delphi.cern.ch/condition-data/DBgeom.dat "$LCG"; do
  [ -e "$p" ] || fail 10 "not available: $p"
done
command -v xrdcp >/dev/null || fail 12 "no xrdcp"
[ -d "${X509_CERT_DIR:-/etc/grid-security/certificates}" ] || export X509_CERT_DIR=/cvmfs/grid.cern.ch/etc/grid-security/certificates
[ -s "${X509_USER_PROXY:-}" ] || fail 12 "no proxy (X509_USER_PROXY=${X509_USER_PROXY:-unset})"
mkdir -p nanoaod && tar -xzf nanoaod.tgz -C nanoaod --strip-components=1 || fail 13 "cannot unpack nanoaod.tgz"
SHARE="$TOP/nanoaod/share/delphi-nanoaod"

# run a command with the DELPHI and LCG software; xrdcp stays outside, with the system libraries
sw() { ( set +u; source /cvmfs/delphi.cern.ch/setup.sh; source "$LCG"
         export DELPHI_DDB=/cvmfs/delphi.cern.ch/condition-data; "$@" ); }
sw bash -c '! ldd nanoaod/bin/delphi-nanoaod | grep "not found"' || fail 14 "the converter does not load"

copy() { # <source> <destination>, up to 3 attempts
  local k; for k in 1 2 3; do timeout 600 xrdcp -f --nopbar --path --cksum adler32 "$1" "$2" && return; sleep $((k*10)); done; return 1; }

convert() { # <seed>
  local t="$SAMPLE-$1" src="$IN/$SAMPLE/$1/${DST:-}"
  [ -z "${ARC:-}" ] || src="root://eospublic.cern.ch//eos/opendata/delphi/simulated-data/cern/kk2f4146/$ARC/91.25/kk2f4146_tthl_91.25_$1.sdst"
  copy "$src" "$PWD/$t.sdst" || return 16
  echo "FILE = $PWD/$t.sdst" > files.pdl
  sw timeout 1800 "$TOP/nanoaod/bin/delphi-nanoaod" --pdlinput files.pdl --config "$SHARE/config/delphi-nanoaod.yaml" \
    --output "$t.root" --mc --summary "$t.json" > log 2>&1 || { tail -30 log; return 20; }
  sw python3 "$SHARE/tools/validate.py" "$SHARE/schema.json" "$t.root" > val.log 2>&1 || { tail -30 val.log; return 21; }
  grep -o '"events_[a-z]*":[0-9]*' "$t.json" | tr '\n' ' '
  [ "$OUT" = none ] && return
  copy "$t.root" "$OUT/$SAMPLE/$t.root" && copy "$t.json" "$OUT/$SAMPLE/$t.json" || return 30
}

RC=0; NOK=0
for s in "$@"; do
  mkdir -p "work/$s"; cd "work/$s"; T0=$(date +%s)
  convert "$s"; r=$?
  cd "$TOP"
  if [ $r = 0 ]; then echo "FILE OK $SAMPLE $s $(($(date +%s)-T0)) s"; NOK=$((NOK+1)); else echo "FILE FAILED $SAMPLE $s code $r"; RC=$r; fi
  [ "$OUT" = none ] || rm -rf "work/$s"
  rm -f "work/$s/$SAMPLE-$s.sdst"
done
echo "$NOK of $# files converted"
[ $RC = 0 ] || fail $RC "some files failed, see FILE FAILED"
echo "JOB OK $(date -u +%FT%TZ)"
