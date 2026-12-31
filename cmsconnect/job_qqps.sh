#!/bin/bash
# Original DELPHI setup: DELSIM's internal qqbar generator (runsim -igen qqps = JETSET 7.3 with
# DELPHI fixes, tuning of 26/10/94) -> DELSIM/DELANA -> DST -> Vienna EOS.
# Usage: job_qqps.sh <nevents> <seed> <output URL|none> [94|95] [archive|data]    Exit codes as in job.sh
#   archive (default): beam spot of the release title file and 2 x 45.625 GeV, as in the archived
#                      qqps samples of 2002 (Open Data, simulated-data/cern/qqps/v94c|v95d/91.25)
#   data: beam spot and energy as in job.sh and job_herwig.sh
set -uo pipefail
NEV="${1:?nevents}"; SEED="${2:?seed}"; OUT="${3:?output URL or none}"; YEAR="${4:-94}"
SPOT="${5:-archive}"
TOP="$PWD"
# delphi-pythia8:latest of 2026-12-31, pinned so that all rounds of a production use the same software
IMAGE=/cvmfs/unpacked.cern.ch/.flat/27/27a6e56c17263caaf9d378c85207565958b2264a71d53f43c7fc8b6d0b4dc9c0
DDB=/cvmfs/delphi.cern.ch/condition-data
fail() { echo "ERROR: $2"; exit "$1"; }

NRUN=$(( 3000 + SEED % 88000 ))   # same rule as run_generic.sh; also the seed of the generator
case "$YEAR" in   # DELPHI version and beam spot in the data (cm)
  94) export DELSIM_VERSION=v94c XYZP="-0.29911 0.14225 -0.6121" XYZW="0.01052 0.00512 0.1349" ;;
  95) export DELSIM_VERSION=v95d XYZP="-0.32026 0.11079 -0.7589" XYZW="0.01208 0.01219 0.30102" ;;
  *) fail 15 "year must be 94 or 95, not $YEAR" ;;
esac
case "$SPOT" in
  archive) EBEAM=45.625; XYZP=; XYZW= ;;
  data)    EBEAM=45.6 ;;            # the Pythia 8 config uses eCM = 91.2
  *) fail 15 "beam spot must be archive or data, not $SPOT" ;;
esac

echo "== $(date -u +%FT%TZ) host=$(hostname) site=${GLIDEIN_CMSSite:-local} nev=$NEV seed=$SEED nrun=$NRUN year=$YEAR spot=$SPOT out=$OUT"
. /etc/os-release; echo "os=$PRETTY_NAME cpu=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2)"
for p in "$IMAGE/delphi" "$DDB/DBgeom.dat"; do [ -e "$p" ] || fail 10 "not available: $p"; done
echo "image=$(readlink -f "$IMAGE")"
command -v singularity >/dev/null || export PATH="$PATH:/cvmfs/oasis.opensciencegrid.org/mis/apptainer/bin"
singularity --version || fail 11 "no singularity/apptainer"
if [ "$OUT" != none ]; then
  command -v xrdcp >/dev/null || fail 12 "no xrdcp"
  [ -d "${X509_CERT_DIR:-/etc/grid-security/certificates}" ] || export X509_CERT_DIR=/cvmfs/grid.cern.ch/etc/grid-security/certificates
  [ -s "${X509_USER_PROXY:-}" ] || fail 12 "no proxy (X509_USER_PROXY=${X509_USER_PROXY:-unset})"
fi

export TMPDIR="$TOP/tmp"; W="$TOP/work"; mkdir -p "$TMPDIR" "$W" stage pipeline
tar -xzf pipeline.tgz -C pipeline || fail 13 "cannot unpack pipeline.tgz"
singularity exec --bind "$W:/host_scratch" "$IMAGE" cp -a /work/. /host_scratch/ || fail 11 "the DELPHI container does not start"
# the DELPHI environment is taken from the pipeline script, so both chains use the same one
grep '^export ' pipeline/run_delsim_only.sh > "$W/env.sh"
[ -s "$W/env.sh" ] || fail 13 "no environment in run_delsim_only.sh"

cat > "$W/run_qqps.sh" <<'EOF'
#!/bin/bash
# inside the container; args: nev nrun ebeam xyzp xyzw version; empty xyzp/xyzw = keep the release values
set -e
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
. ./env.sh
SIM="runsim -VERSION $6 -LABO CERN -NRUN $2 -EBEAM $3 -igen qqps"
# short run, only to let runsim write a complete title file; then edit it as run_delsim_only.sh does.
# LUDECV stays FALSE (original): DELSIM draws the decay lengths from its own lifetime table.
$SIM -NEVMAX 2 > prerun.log 2>&1 || { tail -30 prerun.log; exit 1; }
[ -f simlocal.title ] || { echo "ERROR: no simlocal.title"; exit 1; }
sed ${4:+-e "s|^XYZP[[:space:]].*|XYZP    $4|"} ${5:+-e "s|^XYZW[[:space:]].*|XYZW    $5|"} \
    -e "s|^NEVMAX[[:space:]].*|NEVMAX    $1|" simlocal.title > qqps.title
grep -nE '^(NEVMAX|XYZP|XYZW|IGENER|JPSEL|EBEAM|IRUN|LUDECV|VTAU|BDOS|BSOS)' qqps.title
rm -f simana.* FOR* fort.* simdec.data igtots.logn delsimrn.out88 scanlist.sumr T.FSEQ1 simlocal.title
$SIM -NEVMAX "$1" -STITL qqps.title
EOF

export APPTAINERENV_DELPHI_DDB="$DDB" SINGULARITYENV_DELPHI_DDB="$DDB"
T0=$(date +%s)
timeout 4h singularity exec --bind /cvmfs:/cvmfs --bind "$W:/work" "$IMAGE" \
  bash -c 'cd /work && bash ./run_qqps.sh "$@"' _ "$NEV" "$NRUN" "$EBEAM" "$XYZP" "$XYZW" "$DELSIM_VERSION" 2>&1 | tee run.log
RC=$?
echo "TIMING: $(( $(date +%s)-T0 )) s for $NEV events (rc=$RC)"
ls -l "$W"/simana.*
[ "$RC" = 0 ] || fail 20 "runsim failed or timed out"
[ -s "$W/simana.sdst" ] && [ -s "$W/simana.fadana" ] || fail 20 "DST missing"

mv "$W/simana.sdst" stage/qqps.sdst; mv "$W/simana.fadana" stage/qqps.fadana
cp "$W/qqps.title" stage/; gzip -c run.log > stage/run.log.gz
if [ "$OUT" != none ]; then
  for f in stage/*; do
    xrdcp --nopbar --path --cksum adler32 "$f" "$OUT/${f##*/}" || fail 30 "copy failed: $f -> $OUT"
  done
fi
echo "JOB OK $(date -u +%FT%TZ)"
