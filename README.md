# hail releases

`hail` 0.2.3 is the command line for hail/2 records. It writes and reads `hail/2-draft` records with rules-version
1, as [shoalmark/hail](https://github.com/shoalmark/hail) publishes them, and gives the expected result on all 786
record cases of [shoalmark/hail-vectors](https://github.com/shoalmark/hail-vectors). hail/2 is a draft and is not
locked. `hail` 0.2.2, 0.2.1 and 0.2.0, and `hail` 0.1.1 for the third edition of hail/1, stay on their release
pages.

The builds of `hail` for macOS, Linux and Windows. This repository holds no source: each release's builds are on its
release page, and `SHA256SUMS` lists the sha256 of every build in that release; the same list is committed here as
`SHA256SUMS-<tag>`.

The source of hail is not public.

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
your PATH, and does not change your PATH. Where another `hail` comes first on your PATH, it says so, naming both
paths and both versions, or naming that `hail` and saying that the folder is not on your PATH at all. To install into
another folder of your own, set `HAIL_INSTALL_DIR`.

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

Each build's name gives its platform and architecture. The macOS builds are signed and notarized. The Linux builds
are not signed, and need glibc 2.36 or later. `hail.exe` is not code-signed. `install.ps1` downloads it without a
browser, so it carries no Mark-of-the-Web, and checks it against the sha256 copied into the script from
`SHA256SUMS` before it unpacks anything. A `.zip` downloaded in a browser may bring a SmartScreen prompt on its first
run. Signing with a hardware key (an `sk-` key) on Windows needs Win32-OpenSSH 8.9 or later.

## Since 0.2.2

`hail` 0.2.3 writes and reads the same records as 0.2.2, and reads a long one: 0.2.2 and earlier stop at about 2,000
commits of a record, with exit 2 on every command. Every `hail` that reads a long record needs 0.2.3: each sender,
each clone's pre-push hook, each watcher, and the `hail` an app carries. `hail send --preview` and the send now refuse
a repeat, a second answer and a send that would push while earlier hails are held, before anything is signed; the
release notes of `hail-v0.2.3` say which, and what `--again` allows. After installing 0.2.3, restart any running
`hail next --wait`, so that it runs 0.2.3.
