#!/bin/bash
# CMS Connect job: Pythia 8 or Herwig 7.3 -> fort.26 -> DELSIM/DELANA -> DST -> EOS
# Usage: job.sh <pythia8_key4hep|herwig> <nevents|check> <seed> <output URL|none> [94|95]
#   check: only test the environment, generate nothing
# Exit codes: 10 CVMFS, 11 container, 12 xrdcp/proxy, 13 tar, 14 key4hep/binaries, 15 bad argument,
#             20 no DST, 30 copy failed
set -uo pipefail
GEN="${1:?generator}"; NEV="${2:?nevents or check}"; SEED="${3:?seed}"; OUT="${4:?output URL or none}"; YEAR="${5:-94}"
TOP="$PWD"
# delphi-pythia8:latest of 2026-12-31, pinned so that all rounds of a production use the same software
IMAGE=/cvmfs/unpacked.cern.ch/.flat/27/27a6e56c17263caaf9d378c85207565958b2264a71d53f43c7fc8b6d0b4dc9c0
fail() { echo "ERROR: $2"; exit "$1"; }
NEED=()
case "$GEN" in   # generator binary, its log in out/ and its card
  pythia8_key4hep) BIN=closure_gen; LOG=gen.log; CARD=config_default_isr_on.txt ;;
  herwig) BIN=Herwig; LOG=run.log; CARD=LEP-DELPHI.in; NEED=(/cvmfs/sft.cern.ch/lcg/external/lhapdfsets/current) ;;
  *) fail 15 "generator must be pythia8_key4hep or herwig, not $GEN" ;;
esac
case "$YEAR" in   # DELPHI version and beam spot in the data (cm)
  94) export DELSIM_VERSION=v94c XYZP="-0.29911 0.14225 -0.6121" XYZW="0.01052 0.00512 0.1349" ;;
  95) export DELSIM_VERSION=v95d XYZP="-0.32026 0.11079 -0.7589" XYZW="0.01208 0.01219 0.30102" ;;
  *) fail 15 "year must be 94 or 95, not $YEAR" ;;
esac

echo "== $(date -u +%FT%TZ) host=$(hostname) site=${GLIDEIN_CMSSite:-local} gen=$GEN nev=$NEV seed=$SEED year=$YEAR out=$OUT"
. /etc/os-release; echo "os=$PRETTY_NAME cpu=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2)"
df -h "$TOP" | tail -1

export TMPDIR="$TOP/tmp"; mkdir -p "$TMPDIR"
for p in /cvmfs/sw.hsf.org/key4hep/setup.sh "$IMAGE/delphi" /cvmfs/delphi.cern.ch/condition-data/DBgeom.dat ${NEED[@]+"${NEED[@]}"}; do
  [ -e "$p" ] || fail 10 "not available: $p"
done
echo "image=$(readlink -f "$IMAGE")"

# apptainer inside the CMS container comes from CVMFS
command -v singularity >/dev/null || export PATH="$PATH:/cvmfs/oasis.opensciencegrid.org/mis/apptainer/bin"
singularity --version || fail 11 "no singularity/apptainer"
singularity exec --bind /cvmfs:/cvmfs --bind "$TMPDIR:/work" "$IMAGE" \
  bash -c 'ls -d /delphi/releases/almalinux-9-x86_64/latest/scripts/runsim && touch /work/ok' \
  && [ -e "$TMPDIR/ok" ] || fail 11 "the DELPHI container does not start"

if [ "$OUT" != none ]; then
  command -v xrdcp >/dev/null || fail 12 "no xrdcp"
  [ -d "${X509_CERT_DIR:-/etc/grid-security/certificates}" ] || export X509_CERT_DIR=/cvmfs/grid.cern.ch/etc/grid-security/certificates
  [ -s "${X509_USER_PROXY:-}" ] || fail 12 "no proxy (X509_USER_PROXY=${X509_USER_PROXY:-unset})"
fi

mkdir -p pipeline && tar -xzf pipeline.tgz -C pipeline || fail 13 "cannot unpack pipeline.tgz"
ln -sfn "$IMAGE" pipeline/delphi-sim.sif
export KEY4HEP_SETUP="$TOP/pipeline/k4_pinned.sh"
( set +u; source "$KEY4HEP_SETUP" >/dev/null 2>&1; echo "Pythia $(pythia8-config --version)"
  export PATH="$PATH:$TOP/pipeline/generators/pythia8_key4hep"; command -v "$BIN" || exit 1
  ! ldd pipeline/hepmc2fadgen pipeline/generators/pythia8_key4hep/closure_gen | grep 'not found' ) \
  || fail 14 "key4hep or the binaries do not load"
[ "$NEV" = check ] && { echo "CHECK OK"; exit 0; }

export KEEP_FADANA=1
export DELSIM_EBEAM=45.6   # beam energy in the DST; both generator cards use eCM = 91.2
export PYTHIA_CONFIG="$TOP/pipeline/generators/pythia8_key4hep/config_default_isr_on.txt"   # used by Pythia 8 only
T0=$(date +%s)
timeout 4h bash pipeline/run_generic.sh "$GEN" "$NEV" "$TOP/out" "$SEED" 2>&1 | tee run.log
RC=${PIPESTATUS[0]}
T1=$(date +%s)
echo "TIMING: $((T1-T0)) s for $NEV events (rc=$RC)"
ls -l out
[ "$RC" = 0 ] || fail 20 "run_generic.sh failed or timed out"
[ -s out/fort.26.sdst ] || fail 20 "no short DST produced"

mkdir -p stage
gzip -c out/fort.26 > stage/fort.26.gz; gzip -c run.log > stage/run.log.gz
cp "out/$LOG" "stage/$GEN.log"; cp "pipeline/generators/$GEN/$CARD" stage/
mv out/fort.26.sdst out/fort.26.fadana stage/ || fail 20 "full DST missing"
if [ "$OUT" != none ]; then
  for f in stage/*; do
    xrdcp --nopbar --path --cksum adler32 "$f" "$OUT/${f##*/}" || fail 30 "copy failed: $f -> $OUT"
  done
fi
echo "JOB OK $(date -u +%FT%TZ)"
