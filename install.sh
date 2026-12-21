#!/bin/sh
# Installs hail for the current user on macOS or Linux:
#
#   curl -fsSL https://raw.githubusercontent.com/shoalmark/hail-releases/main/install.sh | sh
#
# It downloads the build of the version named below that fits this machine, from this repository's release of that
# version, and checks the build's sha256 against the value written below. On any difference it stops before anything
# is unpacked. Then it puts `hail` in ~/.local/bin, or in the folder HAIL_INSTALL_DIR names. It never uses sudo and
# never asks for a password. It does not change your PATH; it says whether the folder is on it.
#
# The version and the sums are written in by hand for each release, from that release's SHA256SUMS.

set -eu

VERSION='0.2.2'
SHA256_MACOS_UNIVERSAL='008bba00447980a4fb231b07b3d2f3c22ce1847fd22428844a8b5ec0d86702b0'
SHA256_LINUX_AMD64='92bf1309eac90e157189cdd944836ee40d05da11baadd90b2ba1db84d39af98b'
SHA256_LINUX_ARM64='ea6e8686385cf42fe5ae71940434da8409a5b69519a6fb0fe502de20ecbf2c9e'

RELEASES='https://github.com/shoalmark/hail-releases/releases/download'

refuse() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

is_sha256() {
  printf '%s\n' "$1" | grep -Eq '^[0-9a-f]{64}$'
}

# The Linux builds are built against glibc 2.36; a system with an older glibc, or with another C library, cannot run
# them.
check_glibc() {
  v=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
  case $v in
    'glibc '*) v=${v#glibc } ;;
    *) refuse "this Linux has no glibc, and hail's Linux builds need glibc 2.36 or later" ;;
  esac
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%.*}
  case $major$minor in
    '' | *[!0-9]*) refuse "cannot read this system's glibc version ($v); hail's Linux builds need glibc 2.36 or later" ;;
  esac
  if [ "$major" -lt 2 ] || { [ "$major" -eq 2 ] && [ "$minor" -lt 36 ]; }; then
    refuse "this system has glibc $v, and hail's Linux builds need glibc 2.36 or later"
  fi
}

main() {
  # A script that names no release refuses, before it looks at anything else.
  printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$' \
    || refuse "this copy names no release yet (version '$VERSION'); download a build by hand from https://github.com/shoalmark/hail-releases/releases"
  for sum in "$SHA256_MACOS_UNIVERSAL" "$SHA256_LINUX_AMD64" "$SHA256_LINUX_ARM64"; do
    is_sha256 "$sum" || refuse "this copy has no sha256 written in for version $VERSION ('$sum'); download a build by hand from https://github.com/shoalmark/hail-releases/releases"
  done

  os=$(uname -s)
  arch=$(uname -m)
  case "$os/$arch" in
    Darwin/x86_64 | Darwin/arm64)
      platform=macos-universal
      want=$SHA256_MACOS_UNIVERSAL
      ;;
    Linux/x86_64 | Linux/amd64)
      platform=linux-amd64
      want=$SHA256_LINUX_AMD64
      check_glibc
      ;;
    Linux/aarch64 | Linux/arm64)
      platform=linux-arm64
      want=$SHA256_LINUX_ARM64
      check_glibc
      ;;
    *)
      refuse "there is no build of hail for $os $arch: the builds are for macOS (arm64 and x86_64), Linux (amd64 and arm64) and Windows (x86_64, with install.ps1)"
      ;;
  esac

  if command -v curl > /dev/null 2>&1; then
    fetch() { curl -fsSL --proto '=https' --tlsv1.2 -o "$2" "$1"; }
  elif command -v wget > /dev/null 2>&1; then
    fetch() { wget -q --https-only -O "$2" "$1"; }
  else
    refuse "neither curl nor wget is here to download the build with"
  fi
  if command -v sha256sum > /dev/null 2>&1; then
    sha256_of() { sha256sum "$1"; }
  elif command -v shasum > /dev/null 2>&1; then
    sha256_of() { shasum -a 256 "$1"; }
  else
    refuse "neither sha256sum nor shasum is here to check the build with"
  fi

  if [ -n "${HAIL_INSTALL_DIR:-}" ]; then
    dir=$HAIL_INSTALL_DIR
  else
    [ -n "${HOME:-}" ] || refuse "HOME is not set; name a folder of your own with HAIL_INSTALL_DIR"
    dir=$HOME/.local/bin
  fi

  tag="hail-v$VERSION"
  file="$tag-$platform.tar.gz"
  tmp=$(mktemp -d 2> /dev/null || mktemp -d -t hail-install)
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' HUP INT TERM

  printf 'Downloading %s\n' "$RELEASES/$tag/$file"
  fetch "$RELEASES/$tag/$file" "$tmp/$file" || refuse "could not download $RELEASES/$tag/$file"

  # The check comes before anything is unpacked.
  got=$(sha256_of "$tmp/$file")
  got=${got%% *}
  if [ "$got" != "$want" ]; then
    refuse "the download's sha256 is $got, not $want as this script expects for $file; nothing was installed"
  fi
  printf 'sha256 %s matches\n' "$got"

  [ "$(tar -tzf "$tmp/$file")" = hail ] || refuse "$file holds something other than the one file hail; nothing was installed"
  tar -xzf "$tmp/$file" -C "$tmp" hail

  mkdir -p "$dir" 2> /dev/null || refuse "cannot make $dir; name a folder of your own with HAIL_INSTALL_DIR"
  [ -w "$dir" ] || refuse "cannot write to $dir; name a folder of your own with HAIL_INSTALL_DIR"
  cp "$tmp/hail" "$dir/.hail.new.$$"
  chmod 755 "$dir/.hail.new.$$"
  mv -f "$dir/.hail.new.$$" "$dir/hail"

  printf 'hail %s is installed: %s/hail\n' "$VERSION" "$dir"
  case ":${PATH:-}:" in
    *":$dir:"* | *":$dir/:"*) on_path=yes ;;
    *) on_path=no ;;
  esac
  first=$(command -v hail || true)
  if [ -n "$first" ] && [ -f "$first" ] && ! [ "$first" -ef "$dir/hail" ]; then
    older=$("$first" -V 2>/dev/null || printf 'version unknown')
    if [ "$on_path" = yes ]; then
      printf 'WARNING: PATH selects %s (%s) before %s/hail (hail %s). Put %s first on PATH.\n' \
        "$first" "$older" "$dir" "$VERSION" "$dir" >&2
      return 0
    fi
    printf 'WARNING: PATH selects %s (%s), and %s is not on your PATH.\n' "$first" "$older" "$dir" >&2
  fi
  if [ "$on_path" = yes ]; then
    printf '%s is on your PATH, so a new terminal runs it as hail.\n' "$dir"
  else
    printf '%s is not on your PATH, and this script did not change it. To run hail by name, add this line to your\n' "$dir"
    printf "shell's profile (~/.zshrc, ~/.bashrc or ~/.profile), then open a new terminal:\n"
    printf '  export PATH="%s:$PATH"\n' "$dir"
  fi
}

main "$@"
