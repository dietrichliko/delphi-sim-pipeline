#!/bin/bash
# Append jobs of one sample to a list file for prod.sub, using the next free seeds of the sample.
# Usage: ./prod_list.sh <list file> <py94|py95|hw94|hw95|qqps94|qqps95> <number of jobs>
# All prod_*.list files in this directory count as used. Every sample has a block of 5,000 seeds (py95: 3,000, because
# DELSIM run = 3000 + seed must stay below the archived runs 21000-21165).
set -euo pipefail
cd "$(dirname "$0")"
L="${1:?list file}"; SAMPLE="${2:?sample}"; N="${3:?number of jobs}"
[[ "$L" == prod_*.list ]] || { echo "ERROR: the list file must be called prod_*.list"; exit 1; }
MAX=5000
case "$SAMPLE" in
  py94) F=10000 ;; py95) F=15000; MAX=3000 ;; hw94) F=20000 ;; hw95) F=25000 ;; qqps94) F=30000 ;; qqps95) F=35000 ;;
  *) echo "ERROR: unknown sample $SAMPLE"; exit 1 ;;
esac
case "$SAMPLE" in py*) S=job.sh G=pythia8_key4hep ;; hw*) S=job.sh G=herwig ;; *) S=job_qqps.sh G= ;; esac
touch "$L"
NEXT=$(cat prod_*.list | awk -F', *' -v s="$SAMPLE" -v f=$F '$2==s && $3>=m {m=$3+1} END {print (m>f ? m : f)}')
[ $((NEXT + N)) -le $((F + MAX)) ] || { echo "ERROR: only $((F + MAX - NEXT)) seeds left for $SAMPLE"; exit 1; }
for ((i = NEXT; i < NEXT + N; i++)); do echo "$S, $SAMPLE, $i, ${SAMPLE: -2}${G:+, $G}"; done >> "$L"
echo "$SAMPLE: $N jobs, seeds $NEXT-$((NEXT + N - 1)) -> $L"
