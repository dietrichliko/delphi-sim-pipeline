#!/bin/bash
# Run a job script on this node in the same container as on the grid, without the copy to EOS.
# Usage: ./local.sh pythia8_key4hep|herwig|qqps [nevents|check] [94|95]   (default 5 events, 94)
# Keep it small, this is meant for a submit node. "check" is not available for qqps.
set -euo pipefail
cd "$(dirname "$0")"
GEN="${1:?pythia8_key4hep, herwig or qqps}"; N="${2:-5}"; YEAR="${3:-94}"
[ -s pipeline.tgz ] || { echo "ERROR: run ./make_tarball.sh first"; exit 1; }
W="$(mktemp -d "$PWD/local.XXXXXX")"
cp job.sh job_qqps.sh pipeline.tgz "$W/"
echo "work directory: $W"
case "$GEN" in qqps) CMD=(./job_qqps.sh) ;; *) CMD=(./job.sh "$GEN") ;; esac
apptainer exec --cleanenv --contain --home "$W:/srv" --pwd /srv --bind /cvmfs \
  /cvmfs/singularity.opensciencegrid.org/cmssw/cms:rhel9 "${CMD[@]}" "$N" 1234 none "$YEAR"
