_dfw="/tmp/dfw-glab-${CI_JOB_ID:-job}"
# A glab without `job-proxy` prints help and exits 0, so match the text, not the exit code.
_dfw_has_job_proxy() {
  case "$("$1" dependency-firewall job-proxy --help 2>&1)" in *job-proxy*) return 0 ;; esac
  return 1
}
# BusyBox wget sends https URLs to the proxy as plain GETs, which the proxy rejects with 405.
# Match the help text, since BusyBox images link applets by symlink or by hardlink.
_dfw_busybox_wget() {
  command -v wget >/dev/null 2>&1 || return 1
  case "$(wget --help 2>&1)" in *BusyBox*) return 0 ;; esac
  return 1
}
{
  # update-ca-certificates puts the proxy CA in the system store; the glab download needs tar and
  # wget or curl. Install only what is missing, and bound apt so an offline runner fails open quickly.
  _dfw_pkgs=
  { command -v update-ca-certificates && [ -e /etc/ssl/certs/ca-certificates.crt ]; } || _dfw_pkgs=ca-certificates
  if ! _dfw_has_job_proxy glab; then
    command -v tar || _dfw_pkgs="$_dfw_pkgs tar"
    command -v wget || command -v curl || _dfw_pkgs="$_dfw_pkgs wget"
  fi
  _dfw_busybox_wget && _dfw_pkgs="$_dfw_pkgs wget"
  if [ -n "$_dfw_pkgs" ]; then
    # shellcheck disable=SC2086 # split the package list
    if command -v apk; then
      apk add --no-cache $_dfw_pkgs
    elif command -v apt-get; then
      apt-get -o Acquire::http::Timeout=20 -o Acquire::Retries=1 update &&
        apt-get -o Acquire::http::Timeout=20 -o Acquire::Retries=1 install -y --no-install-recommends $_dfw_pkgs
    fi
  fi
  if ! _dfw_has_job_proxy glab; then
    _dfw_get() { wget -q -T 20 -t 2 -O "$1" "$2" || curl -fsSL --connect-timeout 10 --max-time 120 -o "$1" "$2"; }
    # Download the pinned release for this arch and verify its checksum before trusting the binary.
    case "$(uname -m)" in
      aarch64 | arm64)
        _dfw_arch=arm64
        _dfw_sha=$DFW_CLI_SHA256_ARM64
        ;;
      *)
        _dfw_arch=amd64
        _dfw_sha=$DFW_CLI_SHA256_AMD64
        ;;
    esac
    rm -rf "$_dfw" && mkdir -p "$_dfw/bin" &&
      _dfw_get "$_dfw/glab.tgz" "https://gitlab.com/gitlab-org/cli/-/releases/v$DFW_CLI_VERSION/downloads/glab_${DFW_CLI_VERSION}_linux_${_dfw_arch}.tar.gz" &&
      printf '%s  %s\n' "$_dfw_sha" "$_dfw/glab.tgz" | sha256sum -c - >/dev/null 2>&1 &&
      tar -xzf "$_dfw/glab.tgz" -C "$_dfw" bin/glab &&
      mv "$_dfw/bin/glab" "$_dfw/bin/dfw-glab" &&
      chmod +x "$_dfw/bin/dfw-glab"
    rm -f "$_dfw/glab.tgz"
  fi
} >/dev/null 2>&1 || true
if [ -x "$_dfw/bin/dfw-glab" ]; then _dfw_glab="$_dfw/bin/dfw-glab"; else _dfw_glab=glab; fi
# Fail-open: if glab is missing, wget is still BusyBox, or the proxy does not start, the job runs
# unproxied. Only eval the `export` lines `start` prints, since a syntax error in eval exits the shell.
# Pin the state dir so the after_script, a fresh shell, can find the proxy to stop it.
if _dfw_busybox_wget; then
  echo "Dependency Firewall: the job-level proxy was not started because BusyBox wget cannot use it; this job's downloads are not checked."
elif _dfw_has_job_proxy "$_dfw_glab" &&
  _dfw_env="$(GLAB_DF_JOB_PROXY_STATE_DIR="$_dfw/proxy" GITLAB_REPO="$CI_SERVER_FQDN/$CI_PROJECT_PATH" GLAB_ENABLE_CI_AUTOLOGIN=true "$_dfw_glab" dependency-firewall job-proxy start)" &&
  [ "${_dfw_env#export }" != "$_dfw_env" ]; then
  eval "$_dfw_env"
else
  echo "Dependency Firewall: the job-level proxy did not start; this job's downloads are not checked."
fi
