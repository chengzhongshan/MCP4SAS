#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "${SCRIPT_DIR}/common.sh"

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  die "Install Xcode Command Line Tools, then rerun this script"
fi

find_macos_python() {
  local candidate
  for candidate in "${MCP4SAS_PYTHON_BIN:-}" python3.13 python3.14 python3.12 python3.11 python3.10 \
    /Library/Frameworks/Python.framework/Versions/3.14/bin/python3.14 python3 python; do
    [ -n "$candidate" ] || continue
    command_exists "$candidate" || continue
    if "$candidate" -c 'import ensurepip, ssl, sys, venv; sys.exit(sys.version_info < (3, 10))' >/dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  return 1
}

install_macos_python() (
  # python.org publishes one installer for both macOS architectures.
  local version=3.14.11 temp_dir package sha256=ce89b7aaf6567e80fb08ff2e99626c5779ebf40cba81bcae477060a4b7eefbf9
  temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/mcp4sas-python.XXXXXX")"
  package="${temp_dir}/python-${version}-macos11.pkg"
  trap 'rm -f -- "$package"; rmdir "$temp_dir"' EXIT
  log "Installing Python ${version} from python.org"
  /usr/bin/curl --fail --silent --show-error --location --retry 3 --connect-timeout 20 \
    --output "$package" "https://www.python.org/ftp/python/${version}/python-${version}-macos11.pkg"
  printf '%s  %s\n' "$sha256" "$package" | /usr/bin/shasum -a 256 --check
  sudo /usr/sbin/installer -pkg "$package" -target /
)

command_exists perl || die "Perl is required to install MCP4SAS"
command_exists curl || die "curl is required to download Perl dependencies"

PYTHON_BIN="$(find_macos_python || true)"
if [ -z "$PYTHON_BIN" ]; then
  install_macos_python
  PYTHON_BIN=/Library/Frameworks/Python.framework/Versions/3.14/bin/python3.14
  [ -x "$PYTHON_BIN" ] || die "Could not locate Python after installation: ${PYTHON_BIN}"
fi
log "Using Python at ${PYTHON_BIN}"

java_bin="$(resolve_unix_java_for_saspy || true)"
if [ -z "$java_bin" ] || ! "$java_bin" -version >/dev/null 2>&1; then
  if ! command_exists brew; then
    if [ ! -x /opt/homebrew/bin/brew ] && [ ! -x /usr/local/bin/brew ]; then
      log "Installing Homebrew for the Temurin cask"
      NONINTERACTIVE=1 /bin/bash -c "$(/usr/bin/curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    if [ -x /opt/homebrew/bin/brew ]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    else
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  fi
  log "Installing Eclipse Temurin 17 for SASPy"
  brew install --cask temurin@17
  java_home="$(/usr/libexec/java_home -v 17)" || die "Temurin 17 is installed but macOS could not locate its Java home"
  java_bin="${java_home}/bin/java"
fi
"$java_bin" -version >/dev/null 2>&1 || die "Java runtime could not start: $java_bin"
export SASPY_JAVA="$java_bin"

create_python_venv "${PYTHON_BIN}"
install_perl_deps
finish_install
