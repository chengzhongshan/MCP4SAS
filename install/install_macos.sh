#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "${SCRIPT_DIR}/common.sh"

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  die "Install Xcode Command Line Tools, then rerun this script"
fi

if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

if ! command_exists brew; then
  log "Installing Homebrew"
  NONINTERACTIVE=1 /bin/bash -c "$(/usr/bin/curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

log "Installing macOS packages"
brew install curl cpanminus perl python
homebrew_prefix="$(brew --prefix)"
export PATH="${homebrew_prefix}/opt/perl/bin:${homebrew_prefix}/opt/curl/bin:${homebrew_prefix}/bin:${PATH}"
if [ -x "${homebrew_prefix}/bin/python3" ]; then
  MCP4SAS_PYTHON_BIN="${homebrew_prefix}/bin/python3"
  export MCP4SAS_PYTHON_BIN
fi

java_bin="$(resolve_unix_java_for_saspy || true)"
if [ -z "$java_bin" ] || ! "$java_bin" -version >/dev/null 2>&1; then
  log "Installing Eclipse Temurin 17 for SASPy"
  brew install --cask temurin@17
  java_home="$(/usr/libexec/java_home -v 17)" || die "Temurin 17 is installed but macOS could not locate its Java home"
  java_bin="${java_home}/bin/java"
fi
"$java_bin" -version >/dev/null 2>&1 || die "Java runtime could not start: $java_bin"
export SASPY_JAVA="$java_bin"

PYTHON_BIN="$(find_python)" || die "Python >= 3.8 not found"
create_python_venv "${PYTHON_BIN}"
install_perl_deps
finish_install
