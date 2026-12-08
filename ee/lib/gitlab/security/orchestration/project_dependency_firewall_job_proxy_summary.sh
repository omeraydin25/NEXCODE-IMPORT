_dfw="/tmp/dfw-glab-${CI_JOB_ID:-job}"
if [ -x "$_dfw/bin/dfw-glab" ]; then _dfw_glab="$_dfw/bin/dfw-glab"; else _dfw_glab=glab; fi
if command -v "$_dfw_glab" >/dev/null 2>&1; then
  GLAB_ENABLE_CI_AUTOLOGIN=true "$_dfw_glab" dependency-firewall ci-summary || true
  # The proxy is detached, so on a persistent runner it outlives the job unless stopped. `stop` also
  # removes its CA from the system trust store, and finds both through the state dir the bootstrap pinned.
  if [ -d "$_dfw/proxy" ]; then
    GLAB_DF_JOB_PROXY_STATE_DIR="$_dfw/proxy" "$_dfw_glab" dependency-firewall job-proxy stop >/dev/null 2>&1 || true
  fi
fi
rm -rf "$_dfw"
