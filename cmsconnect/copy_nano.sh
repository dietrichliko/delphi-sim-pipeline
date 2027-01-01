#!/bin/bash
# Copy the nanoaod files of the new production from Vienna to the home EOS at CERN, by streaming. Run it on lxplus, in
# screen or tmux:
#   voms-proxy-init -voms cms -valid 96:00
#   ./copy_nano.sh [sample ...]        (default: py94 py95 hw94 hw95 qqps94 qqps95)
# Files are renamed from <sample>-<seed> to the nicknames used at CERN, see below. The archived tau pairs (tau94, tau95)
# are old MC and are not copied.
# Can be restarted: files that are there with the right size are skipped. Every copy is checked with adler32 and gets its
# final name only when it is complete.
# Third-party copies from Vienna to eosuser do not work (tried 2027-01-01): xrootd "failed tpc", https 403 from eosuser.
# Settings: DEST (mounted directory), SRC (directory at Vienna), NPAR (parallel copies, default 6)
set -uo pipefail
export H=eos.grid.vbc.ac.at
SRC="${SRC:-/eos/vbc/experiments/cms/store/user/liko/delphi/nano/v1.3.1}"
DEST="${DEST:-/eos/user/l/liko/delphi-nanoaod/vienna-mc/v1.3.1}"
[ $# -gt 0 ] || set -- py94 py95 hw94 hw95 qqps94 qqps95

nickname() {
  case "$1" in
    py94) echo sh_py83_v94_2l_c2 ;;   py95) echo sh_py83_v95_1l_d2 ;;
    hw94) echo sh_hw73_v94_2l_c2 ;;   hw95) echo sh_hw73_v95_1l_d2 ;;
    qqps94) echo sh_qqps_v94_2l_c2 ;; qqps95) echo sh_qqps_v95_1l_d2 ;;
    *) echo "ERROR: $1 is not a sample of the new production" >&2; return 1 ;;
  esac
}

one() { # <size> <source path> <destination file>
  local k e
  [ "$(stat -c %s "$3" 2>/dev/null)" = "$1" ] && { echo "SKIP $3"; return; }
  for k in 1 2 3; do
    e=$(timeout 900 xrdcp -f --nopbar --cksum adler32 "root://$H/$2" "$3.part" 2>&1 > /dev/null) \
      && [ "$(stat -c %s "$3.part")" = "$1" ] && mv "$3.part" "$3" && { echo "COPIED $3"; return; }
    sleep $((k*5))
  done
  rm -f "$3.part"; echo "FAILED $3: $(tail -n 1 <<< "$e")"
}
export -f one

mkdir -p "$DEST" || exit 1
L=$(mktemp); trap 'rm -f "$L"' EXIT
for s in "$@"; do
  n=$(nickname "$s") || exit 1
  xrdfs $H ls -l "$SRC/$s" | awk -v s="$s" -v d="$DEST/$n" \
    '/\.(root|json)$/ {n=split($NF,a,"/"); f=a[n]; sub("^" s, "", f); print $4, $NF, d f}' >> "$L" \
    || { echo "ERROR: cannot list $SRC/$s (valid proxy?)"; exit 1; }
done
echo "$(grep -c 'root$' "$L") root files, $(awk '{t+=$1} END {printf "%.1f", t/1e9}' "$L") GB -> $DEST"
xargs -P "${NPAR:-6}" -L1 bash -c 'one "$@"' _ < "$L" | awk '/^FAILED/ {print} {n[$1]++; if (NR%200==0) {print NR " done"; fflush()}}
  END {printf "copied %d, already there %d, failed %d (root and json)\n", n["COPIED"], n["SKIP"], n["FAILED"]; exit n["FAILED"]>0}'
