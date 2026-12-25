# Installs hail for the current user on Windows x86_64, in PowerShell:
#
#   irm https://raw.githubusercontent.com/shoalmark/hail-releases/main/install.ps1 | iex
#
# It downloads the zip of the version named below from this repository's release of that version, and checks the
# zip's sha256 against the value written below. On any difference it stops before anything is unpacked. Then it puts
# hail.exe in %LOCALAPPDATA%\hail\bin, or in the folder HAIL_INSTALL_DIR names. It asks for no administrator right.
# It does not change your PATH; it says whether the folder is on it. The Windows build is not code-signed.
#
# The version and the sum are written in by hand for each release, from that release's SHA256SUMS.

& {
  $Version = '0.2.3'
  $Sha256WindowsX86_64 = 'e3a0b33c8e23053c362b10ac7b36aaf90e4847b77b135f27fd236811858804c1'

  $Releases = 'https://github.com/shoalmark/hail-releases/releases/download'
  $Manual = 'download a build by hand from https://github.com/shoalmark/hail-releases/releases'
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'

  # A script that names no release refuses, before it looks at anything else.
  if ($Version -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$') {
    throw "install.ps1: this copy names no release yet (version '$Version'); $Manual"
  }
  if ($Sha256WindowsX86_64 -cnotmatch '^[0-9a-f]{64}$') {
    throw "install.ps1: this copy has no sha256 written in for version $Version ('$Sha256WindowsX86_64'); $Manual"
  }

  if ($env:OS -ne 'Windows_NT') {
    throw 'install.ps1: this script is for Windows; on macOS and Linux, use install.sh'
  }
  $arch = $env:PROCESSOR_ARCHITEW6432
  if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
  if ($arch -ne 'AMD64') {
    throw "install.ps1: there is no build of hail for Windows on ${arch}: the Windows build is for x86_64 (AMD64). On Windows on Arm, the x86_64 zip runs under emulation; $Manual"
  }

  if ($env:HAIL_INSTALL_DIR) {
    $dir = $env:HAIL_INSTALL_DIR
  } else {
    if (-not $env:LOCALAPPDATA) { throw 'install.ps1: LOCALAPPDATA is not set; name a folder of your own with HAIL_INSTALL_DIR' }
    $dir = Join-Path (Join-Path $env:LOCALAPPDATA 'hail') 'bin'
  }

  if ($PSVersionTable.PSEdition -ne 'Core') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  }
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

  $tag = "hail-v$Version"
  $file = "$tag-windows-x86_64-unsigned.zip"
  $url = "$Releases/$tag/$file"
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('hail-install-' + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    $zip = Join-Path $tmp $file
    Write-Host "Downloading $url"
    try {
      Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    } catch {
      throw "install.ps1: could not download ${url}: $($_.Exception.Message)"
    }

    # The check comes before anything is unpacked.
    $got = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
    if ($got -ne $Sha256WindowsX86_64) {
      throw "install.ps1: the download's sha256 is $got, not $Sha256WindowsX86_64 as this script expects for $file; nothing was installed"
    }
    Write-Host "sha256 $got matches"

    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try { $names = @($archive.Entries | ForEach-Object { $_.FullName }) } finally { $archive.Dispose() }
    if ($names.Count -ne 1 -or $names[0] -cne 'hail.exe') {
      throw "install.ps1: $file holds something other than the one file hail.exe; nothing was installed"
    }
    $unpacked = Join-Path $tmp 'unpacked'
    Expand-Archive -LiteralPath $zip -DestinationPath $unpacked

    try {
      New-Item -ItemType Directory -Force -Path $dir | Out-Null
      Copy-Item -LiteralPath (Join-Path $unpacked 'hail.exe') -Destination (Join-Path $dir 'hail.exe') -Force
    } catch {
      throw "install.ps1: cannot write hail.exe to ${dir}: $($_.Exception.Message)"
    }
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }

  $exe = Join-Path $dir 'hail.exe'
  Write-Host "hail $Version is installed: $exe"
  $onPath = $false
  foreach ($scope in 'User', 'Machine') {
    $value = [Environment]::GetEnvironmentVariable('Path', $scope)
    if ($value) {
      foreach ($entry in $value.Split(';')) {
        if ([Environment]::ExpandEnvironmentVariables($entry.Trim()).TrimEnd('\') -eq $dir.TrimEnd('\')) { $onPath = $true }
      }
    }
  }
  $first = Get-Command hail.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($first -and $first.Path -ne [IO.Path]::GetFullPath($exe)) {
    $older = 'version unknown'
    try {
      $reported = & $first.Path -V 2>$null
      if ($LASTEXITCODE -eq 0 -and $reported) { $older = $reported }
    } catch { }
    if ($onPath) {
      Write-Warning "PATH selects $($first.Path) ($older) before $exe (hail $Version). Put $dir first on PATH."
      return
    }
    Write-Warning "PATH selects $($first.Path) ($older), and $dir is not on your PATH."
  }
  if ($onPath) {
    Write-Host "$dir is on your PATH, so a new terminal runs it as hail."
  } else {
    Write-Host "$dir is not on your PATH, and this script did not change it. To add it for your user alone, run this,"
    Write-Host 'then open a new terminal:'
    Write-Host "  [Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ';$dir', 'User')"
  }
}
