#!/bin/bash
# Build the binaries with the pinned key4hep release and pack what the jobs need into
# cmsconnect/pipeline.tgz. Rerun it after every change of the pipeline.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE/.."
KEY4HEP_SETUP="$HERE/k4_pinned.sh" ./build_key4hep.sh hepmc2fadgen closure_gen
tar -czf "$HERE/pipeline.tgz" --transform='s|^cmsconnect/||' \
  cmsconnect/k4_pinned.sh run_generic.sh k4_reexec.sh m2_delsim_lxplus.sh run_delsim_only.sh hepmc2fadgen \
  generators/pythia8_key4hep/{generate.sh,closure_gen,config_default_isr_on.txt} \
  generators/herwig/{generate.sh,LEP-DELPHI.in}
echo "wrote $HERE/pipeline.tgz ($(git describe --always --dirty 2>/dev/null || echo 'no git'))"
