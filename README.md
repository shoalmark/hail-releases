# hail releases

**A preview.** These builds are release candidates: the tool's commands and a hail's form may still change. A hail
filed with them stays readable.

The builds of `hail`, the command-line tool for hail/1 frames (`hail check` and `hail send --print`), for macOS,
Linux and Windows. This repository holds no source: each release's builds are on its release page, and `SHA256SUMS`
lists the sha256 of every build in that release; the same list is committed here as `SHA256SUMS-<tag>`.

<THE OWNER'S SENTENCE ON THE SOURCE: for example "The source is not public yet.">

## Install

macOS and Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/shoalmark/hail-releases/main/install.sh | sh
```

Windows, in PowerShell:

```powershell
irm https://raw.githubusercontent.com/shoalmark/hail-releases/main/install.ps1 | iex
```

Each script names one version and the sha256 of each of its builds, copied from that release's `SHA256SUMS`. It
downloads the build for your machine and checks its sha256 against that value. On any difference it stops before
anything is unpacked, and installs nothing. It installs for your user alone, in `~/.local/bin` on macOS and Linux and
in `%LOCALAPPDATA%\hail\bin` on Windows, with no `sudo` and no administrator prompt. It says whether that folder is on
your PATH, and does not change your PATH. To install into another folder of your own, set `HAIL_INSTALL_DIR`.

To read a script before it runs, download it first, read it, then run it: `sh install.sh`, or on Windows
`powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1`.

## Download by hand

From the release page, download the build for your platform and `SHA256SUMS` into one folder, and check the build
against `SHA256SUMS` before you unpack or run it:

```sh
shasum -a 256 -c --ignore-missing SHA256SUMS   # macOS
sha256sum -c --ignore-missing SHA256SUMS       # Linux
```

```powershell
Get-FileHash .\hail-v<version>-windows-x86_64-unsigned.zip   # Windows: compare with its line in SHA256SUMS
```

On Windows there is also an installer, `hail-v<version>-windows-x86_64-unsigned.msi`: it installs for your user alone,
asks for no administrator right and puts `hail` on your PATH.

Each build's name gives its platform and architecture. The macOS builds are signed and notarized. Builds named
`-unsigned` are not code-signed, so Windows may warn before the first run. The Linux builds need glibc 2.36 or later.
