#!/bin/sh
# Installs what formal verification runs on: make, ESBMC and formal-lib's pf.
# Each is tried whatever became of the others, and what came of each is
# written as the JSON the `setup` card draws.
#
#   setup.sh --check                 say what is installed, install nothing
#   setup.sh [--skip-make] [--skip-esbmc] [--skip-formal-lib]
#
# Entoli's desktop app names its tools directory in ENTOLI_TOOLS_DIR, whose
# bin/ is on every command's PATH. Without one this is a phone's Alpine, and
# /usr/local is its own.
set -u

# Pinned: verification-report's report.py reads the JSON this version writes.
FORMAL_LIB_VERSION=1.4.0

ROOT="${ENTOLI_TOOLS_DIR:-/usr/local}"
BIN="$ROOT/bin"
OUT="${ENTOLI_CHAT_WORKSPACE:-.}/verifier-setup.json"
OS=$(uname -s)
case "$OS" in
  MINGW*|MSYS*|CYGWIN*) OS=Windows; EXE=.exe ;;
  *) EXE= ;;
esac
# Windows' own form would split PATH at the drive's colon.
[ "$OS" != Windows ] || BIN=$(cygpath -u "$BIN")

check=
skip=" "
for arg in "$@"; do
  case "$arg" in
    --check) check=1 ;;
    --skip-make|--skip-esbmc|--skip-formal-lib) skip="$skip${arg#--skip-} " ;;
    *) echo "setup.sh: unknown option $arg" >&2; exit 2 ;;
  esac
done

# Ends the step it is called in, which runs in a subshell. Its line is what
# the card says.
fail() {
  echo "$*" >&2
  exit 1
}

have() {
  command -v "$1" >/dev/null 2>&1
}

# Runs, not just present. A Mac without the command line tools has stand-ins
# in /usr/bin that open an installer window when run.
works() {
  at=$(command -v "$1" 2>/dev/null) || return 1
  case "$OS:$at" in
    Darwin:/usr/bin/*) xcode-select -p >/dev/null 2>&1 || return 1 ;;
  esac
  "$1" --version >/dev/null 2>&1
}

find_brew() {
  for brew in "$(command -v brew 2>/dev/null)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -n "$brew" ] && [ -x "$brew" ] && return 0
  done
  return 1
}

# Installs a formula, upgrading nothing the user already has.
brew_install() {
  find_brew || fail "needs Homebrew, which is not installed"
  HOMEBREW_NO_INSTALL_UPGRADE=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 \
    HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1 \
    "$brew" install "$1" || fail "Homebrew could not install $1"
}

# Linked, not copied: a brew upgrade moves the libraries a copy would still
# load.
link_tool() {
  ln -sf "$2" "$BIN/$1" && works "$BIN/$1" ||
    fail "$1 was installed but does not run"
}

install_make() {
  if have apk; then
    apk add --no-cache make || fail "apk could not install make"
  elif [ "$OS" = Darwin ]; then
    brew_install make
    # Homebrew's make is gmake on PATH.
    link_tool make "$("$brew" --prefix)/opt/make/libexec/gnubin/make"
  else
    fail "not installed; install make with the system's package manager"
  fi
}

download() {
  if have curl; then
    curl -fsSL --connect-timeout 30 --retry 2 -o "$2" "$1"
  elif have wget; then
    wget -q -T 30 -O "$2" "$1"
  else
    fail "neither curl nor wget is available"
  fi || fail "could not download $1"
}

extract() {
  if have unzip; then
    unzip -q -o "$1" -d "$2"
  elif works python3; then
    python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
  else
    fail "neither unzip nor python3 is available"
  fi || fail "could not extract the ESBMC archive"
}

install_esbmc() {
  # The mac release loads Homebrew's z3, LLVM and boost by absolute path and
  # ships none of them, so on a Mac the formula is the one that starts.
  if [ "$OS" = Darwin ]; then
    brew_install esbmc
    link_tool esbmc "$("$brew" --prefix)/bin/esbmc"
    return
  fi
  case "$OS:$(uname -m)" in
    Windows:*) asset=esbmc-windows.zip ;;
    Linux:x86_64|Linux:amd64) asset=esbmc-linux.zip ;;
    Linux:aarch64|Linux:arm64) asset=esbmc-linux-armv8.zip ;;
    *) fail "ESBMC has no release for $OS on $(uname -m)" ;;
  esac
  # Beside bin/ on a desktop, so the last move is a rename. In a guest, the
  # workspace: iOS unpacks natively only what is in a host directory.
  if [ -n "${ENTOLI_TOOLS_DIR:-}" ]; then
    near="$ROOT"
  else
    near="${ENTOLI_CHAT_WORKSPACE:-$ROOT}"
  fi
  # A run killed outright leaves its scratch for the next to sweep.
  rm -rf "$near"/.esbmc-download.*
  scratch=$(mktemp -d "$near/.esbmc-download.XXXXXX") ||
    fail "could not make a directory in $near"
  trap 'rm -rf "$scratch"' EXIT
  trap 'exit 1' HUP INT TERM
  echo "==> Downloading $asset"
  download "https://github.com/esbmc/esbmc/releases/latest/download/$asset" "$scratch/esbmc.zip"
  echo "==> Extracting $asset"
  mkdir "$scratch/x"
  extract "$scratch/esbmc.zip" "$scratch/x"
  found=$(find "$scratch/x" -path "*/bin/esbmc$EXE" -type f | head -n 1)
  [ -n "$found" ] || fail "$asset holds no ESBMC"
  # The whole bin/: the Windows release loads a DLL from beside the program.
  chmod +x "$found"
  mv -f "$(dirname "$found")"/* "$BIN/" || fail "could not write to $BIN"
  works "$BIN/esbmc$EXE" || fail "ESBMC was installed but does not run"
}

install_formal_lib() {
  # In an environment of its own, never in the user's Python.
  if works uv; then
    UV_TOOL_DIR="$ROOT/uv-tools" UV_TOOL_BIN_DIR="$BIN" \
      UV_PYTHON_INSTALL_DIR="$ROOT/python" \
      uv tool install --no-config --force --python ">=3.12" "formal-lib==$FORMAL_LIB_VERSION" ||
      fail "uv could not install formal-lib $FORMAL_LIB_VERSION"
  else
    works python3 || ! have apk || apk add --no-cache python3
    works python3 || fail "needs Python 3.12 or newer, which is not installed"
    venv="$ROOT/formal-lib"
    rm -rf "$venv"
    python3 -m venv "$venv" || fail "python3 could not make a virtual environment"
    "$venv/bin/python" -m pip install --quiet --disable-pip-version-check \
      "formal-lib==$FORMAL_LIB_VERSION" ||
      fail "pip could not install formal-lib $FORMAL_LIB_VERSION, which needs Python 3.12 or newer"
    ln -sf "$venv/bin/pf" "$BIN/pf"
  fi
  works "$BIN/pf$EXE" || fail "formal-lib was installed but pf does not run"
}

# The first line of a tool's version, or nothing where it is not there to use.
version_of() {
  case "$1" in
    make) works make && make --version 2>&1 | head -n 1 ;;
    esbmc) works esbmc && esbmc --version 2>&1 | head -n 1 ;;
    formal-lib)
      [ "$(pf --version 2>/dev/null)" = "formal-lib $FORMAL_LIB_VERSION" ] &&
        echo "$FORMAL_LIB_VERSION" ;;
  esac
}

# Text as it can stand between a JSON string's quotes.
plain() {
  printf '%s' "$1" | tr '\\"' "/'" | tr '\000-\037' ' '
}

PATH="$BIN:$PATH"
export PATH

if [ -n "$check" ]; then
  for tool in make esbmc formal-lib; do
    version=$(version_of "$tool")
    echo "$tool: ${version:-not installed}"
  done
  if [ "$OS" = Darwin ] && ! find_brew; then
    echo "Homebrew: not installed"
  fi
  exit 0
fi

mkdir -p "$BIN" || exit 1
errors=$(mktemp) || exit 1
tools=
installed=0
failed=0
for tool in make esbmc formal-lib; do
  case "$tool" in
    make) name=make ;;
    esbmc) name=ESBMC ;;
    formal-lib) name=formal-lib ;;
  esac
  link=
  case "$skip" in
    *" $tool "*) state=skipped; detail="Skipped" ;;
    *)
      version=$(version_of "$tool")
      if [ -z "$version" ]; then
        echo "==> Installing $name"
        case "$tool" in
          make) (install_make) 2>"$errors" ;;
          esbmc) (install_esbmc) 2>"$errors" ;;
          formal-lib) (install_formal_lib) 2>"$errors" ;;
        esac
        ended=$?
        cat "$errors" >&2
        [ "$ended" -eq 0 ] && version=$(version_of "$tool")
      fi
      if [ -n "$version" ]; then
        state=ok; detail=$version; installed=$((installed + 1))
      else
        state=failed; failed=$((failed + 1))
        detail=$(grep . "$errors" | tail -n 1)
        case "$detail" in *Homebrew,*) link=https://brew.sh ;; esac
      fi
      ;;
  esac
  echo "$name: $state, $detail"
  tools="$tools${tools:+,}{\"name\":\"$name\",\"$state\":true,\"detail\":\"$(plain "$detail")\"${link:+,\"link\":\"$link\"}}"
done
rm -f "$errors"

summary="$installed ready"
[ "$failed" -eq 0 ] || summary="$summary · $failed not installed"
printf '{"summary":"%s","tools":[%s]}\n' "$summary" "$tools" > "$OUT" || exit 1
echo 'Show with the show_card tool: skill "verifier-setup", card "setup", file "chat:verifier-setup.json"'
