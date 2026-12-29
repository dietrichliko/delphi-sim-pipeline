#!/usr/bin/env bash
# CBE.next smoke test: pythia8_key4hep -> hepmc2fadgen -> DELSIM (.sif) -> DST, 20 events.
# Submit from the repo root:  mkdir -p logs && sbatch slurm/smoke_test.sbatch [nevents] [generator]
# CBE.next sets SBATCH_EXPORT=SCRATCHDIR: pass env explicitly, e.g.
#   sbatch --export=SCRATCHDIR,PYTHIA_CONFIG=$PWD/generators/pythia8/config_z_bb.txt,RUN_SEED=5001 ...
# Env (optional): PYTHIA_CONFIG=<abs path to card>, RUN_SEED (default 1234), TAG (EOS subdir, default smoke),
#                 XYZP/XYZW beam spot (default: 94c data beam spot, as in the b-tag production)
#SBATCH --job-name=delphi-smoke
#SBATCH --partition=c
#SBATCH --qos=rapid
#SBATCH --time=01:00:00
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --mem=16G
#SBATCH --output=logs/%x-%j.out
#SBATCH --error=logs/%x-%j.out
set -euo pipefail

REPO="${SLURM_SUBMIT_DIR:-$PWD}"
NEV="${1:-20}"
GEN="${2:-pythia8_key4hep}"
SIF_STORE="${SIF_STORE:-$SCRATCHDIR/delphi-sim/delphi-sim.sif}"
OUTDIR="$SCRATCHDIR/delphi-sim/smoke_${GEN}_${SLURM_JOB_ID}"
cd "$REPO"

# grid proxy for the xrdcp stage-out: jobs have a private /tmp, so the proxy must live in $HOME.
# Must be a PLAIN proxy (no VOMS): a cms-VOMS proxy maps to a pool account without quota on
# /eos/vbc/group. Maintained by voms-agent (voms unset, path ~/.globus/x509up_u<uid>).
export X509_USER_PROXY="${X509_USER_PROXY:-$HOME/.globus/x509up_u$(id -u)}"
voms-proxy-info --file "$X509_USER_PROXY" --exists --valid 2:00 \
  || { echo "ERROR: no proxy valid >2h at $X509_USER_PROXY"; exit 1; }
echo "host=$(hostname) repo=$REPO gen=$GEN nev=$NEV out=$OUTDIR"

# 1) container image (pulled once into scratch; repo expects ./delphi-sim.sif)
if [ ! -s "$SIF_STORE" ]; then
  mkdir -p "$(dirname "$SIF_STORE")"
  export APPTAINER_CACHEDIR="$TMPDIR/apptainer-cache" APPTAINER_TMPDIR="$TMPDIR"
  echo "--- pulling docker://jingyucms/delphi-sim:latest -> $SIF_STORE ---"
  # mksquashfs sizes its buffers from the node's RAM, not the cgroup -> OOM-killed under --mem.
  # Cap it explicitly (build == pull here, but only build takes --mksquashfs-args).
  apptainer build --mksquashfs-args="-mem 2G -processors ${SLURM_CPUS_PER_TASK:-2}" \
    "$SIF_STORE.part" docker://jingyucms/delphi-sim:latest
  mv "$SIF_STORE.part" "$SIF_STORE"
fi
[ -e delphi-sim.sif ] || ln -s "$SIF_STORE" delphi-sim.sif

# 2) converter (key4hep is sourced inside build_key4hep.sh's own process)
# rebuilt if the source is newer: an old binary makes DELSIM hang on Herwig events
[ hepmc2fadgen -nt hepmc2fadgen.cpp ] || bash build_key4hep.sh hepmc2fadgen

# 3) generate -> convert -> DELSIM
# 94c DATA beam spot (cm): DELSIM's v94c default is not centred on data -> PV / impact parameters off.
export XYZP="${XYZP:--0.29911 0.14225 -0.6121}" XYZW="${XYZW:-0.01052 0.00512 0.1349}"
[ -n "${PYTHIA_CONFIG:-}" ] && export PYTHIA_CONFIG="$(realpath "$PYTHIA_CONFIG")"   # generate.sh cd's away
echo "config=${PYTHIA_CONFIG:-<default>} seed=${RUN_SEED:-1234} XYZP=($XYZP) XYZW=($XYZW)"
export KEEP_FADANA="${KEEP_FADANA:-1}"   # pilot: keep the full DST too (m2_delsim_lxplus.sh)
T0=$(date +%s)
bash run_generic.sh "$GEN" "$NEV" "$OUTDIR" "${RUN_SEED:-1234}"
T1=$(date +%s)
echo "TIMING: run_generic total $((T1-T0)) s for $NEV events"
ls -l "$OUTDIR"
[ -s "$OUTDIR/fort.26.sdst" ] || { echo "ERROR: no DST produced"; exit 1; }

# 4) stage-out to EOS with xrdcp (adler32 checked against the server). Not via the /eos mount.
#    EOS has no backup -> intermediates stay on $SCRATCHDIR (28-day cleanup) for debugging.
EOS_URL="${EOS_URL:-root://eos.grid.vbc.ac.at}"
EOS_OUT="${EOS_BASE:-/eos/vbc/group/cms/dietrich.liko/delphi-sim}/${TAG:-smoke}/${GEN}_${SLURM_JOB_ID}"
gzip -c "$OUTDIR/fort.26" > "$OUTDIR/fort.26.gz"   # GEN record actually fed to DELSIM (truth alignment)
for f in fort.26.sdst fort.26.fadana fort.26.gz gen.log run.log; do   # gen.log: Pythia 8, run.log: Herwig
  [ -e "$OUTDIR/$f" ] || continue
  xrdcp --cksum adler32 --path "$OUTDIR/$f" "$EOS_URL/$EOS_OUT/$f"   # --path creates dirs; no --force
done
echo "=== stage-out OK -> $EOS_URL/$EOS_OUT ==="; xrdfs "$EOS_URL" ls -l "$EOS_OUT"
