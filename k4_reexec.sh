# k4_reexec.sh — sourced (not executed) at the top of every script that sources key4hep.
#
# key4hep's setup.sh only supports CentOS/RHEL 7, Alma/Rocky/RHEL 9 and Ubuntu 22.04/24.04.
# On any other host OS (e.g. RHEL 10 on CBE.next) this re-executes the CALLING script inside
# the official key4hep image from CVMFS. It is a separate process, so the "subshell A"
# isolation is unchanged: key4hep never leaks into the caller or into the DELSIM container.
#
# Usage, in the caller, before it sources key4hep:
#     source "<repo>/k4_reexec.sh" "$@"
# Env:
#     K4_IMAGE      image to use (default: k4-deploy alma9 from /cvmfs/unpacked.cern.ch)
#     K4_CONTAINER  set to "none" to never re-exec (run natively, whatever the OS)

_k4_os_supported() {
  [ -r /etc/os-release ] || return 1
  local ID="" ID_LIKE="" VERSION_ID=""
  # shellcheck disable=SC1091
  . /etc/os-release
  case "$ID $ID_LIKE" in
    *ubuntu*) [ "$VERSION_ID" = 22.04 ] || [ "$VERSION_ID" = 24.04 ] ;;
    *rhel*|*centos*|*fedora*) case "${VERSION_ID%%.*}" in 7|9) return 0 ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
}

if [ "${K4_CONTAINER:-}" != none ] && [ -z "${K4_IN_CONTAINER:-}" ] && ! _k4_os_supported; then
  _k4_img="${K4_IMAGE:-/cvmfs/unpacked.cern.ch/gitlab-registry.cern.ch/key4hep/k4-deploy/alma9:latest}"
  _k4_rt="$(command -v apptainer || command -v singularity)" \
    || { echo "ERROR: host OS unsupported by key4hep and no apptainer/singularity to run $_k4_img" >&2; exit 1; }
  [ -d "$_k4_img/usr" ] || { echo "ERROR: key4hep image not found: $_k4_img" >&2; exit 1; }
  _k4_binds=(--bind /cvmfs)
  for _d in /scratch /groups /users "$PWD"; do [ -d "$_d" ] && _k4_binds+=(--bind "$_d"); done
  echo "[k4_reexec] host OS unsupported by key4hep -> re-running $(basename "${BASH_SOURCE[1]}") in $(basename "$_k4_img")" >&2
  export APPTAINERENV_K4_IN_CONTAINER=1 SINGULARITYENV_K4_IN_CONTAINER=1
  exec "$_k4_rt" exec "${_k4_binds[@]}" --pwd "$PWD" "$_k4_img" bash "${BASH_SOURCE[1]}" "$@"
fi
unset -f _k4_os_supported
