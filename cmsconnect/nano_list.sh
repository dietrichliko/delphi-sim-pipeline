#!/bin/bash
# Append conversion jobs to a list file for nano.sub: all production files that are on EOS and in no nano_*.list yet.
# Usage: ./nano_list.sh <list file> [files per job, default 20] [sample ...]   (default: all samples)
# tau94 and tau95 are the archived KK2f tau pairs at 91.25 GeV in the Open Data, all others come from the production.
# Only complete outputs are taken: run.log.gz is the last file that the production jobs copy.
# To repeat a failed file, add a line "sample, seed" to a new list by hand.
set -euo pipefail
cd "$(dirname "$0")"
L="${1:?list file}"; N="${2:-20}"; shift; [ $# -eq 0 ] || shift
[[ "$L" == nano_*.list ]] || { echo "ERROR: the list file must be called nano_*.list"; exit 1; }
[ $# -gt 0 ] || set -- py94 py95 hw94 hw95 qqps94 qqps95 tau94 tau95
P=/eos/vbc/experiments/cms/store/user/liko/delphi/prod
A=/eos/opendata/delphi/simulated-data/cern/kk2f4146
touch "$L"
for s in "$@"; do
  case "$s" in
    tau94) H=eospublic.cern.ch D=$A/v94c/91.25 F='kk2f4146_tthl_91.25_\([0-9]*\).sdst' ;;
    tau95) H=eospublic.cern.ch D=$A/v95d/91.25 F='kk2f4146_tthl_91.25_\([0-9]*\).sdst' ;;
    *)     H=eos.grid.vbc.ac.at D=$P/$s F='\([0-9]*\)/run.log.gz' ;;
  esac
  T=$(xrdfs $H ls -R "$D") || { echo "ERROR: cannot list $D"; exit 1; }
  NEW=$(comm -23 <(sed -n "s#^$D/$F\$#\1#p" <<< "$T" | sort -u) \
                 <(cat nano_*.list | sed -n "s/^$s, *//p" | tr -s ' ' '\n' | sort -u))
  [ -n "$NEW" ] || { echo "$s: nothing new"; continue; }
  xargs -n "$N" <<< "$NEW" | sed "s/^/$s, /" >> "$L"
  echo "$s: $(wc -w <<< "$NEW") files -> $L"
done
echo "$L: $(wc -l < "$L") jobs"
