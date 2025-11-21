<# 
.SYNOPSIS
  Install WSL2 and import Ubuntu 24.04 to a custom path/disk.

.PARAMETER InstallPath
  Destination directory for the distro files (the ext4.vhdx will live here).

.PARAMETER DistroName
  Logical WSL name. Defaults to 'Ubuntu-24.04-Custom'.

.PARAMETER RootFsPath
  Optional path to an existing Ubuntu 24.04 rootfs tarball (.tar/.tar.gz/.tar.xz).
  If omitted, the script will try to download a suitable rootfs automatically.

.PARAMETER DefaultUser
  Optional Linux username to create and set as default (otherwise root stays default).

.NOTES
  Run as Administrator. Works on Windows 10 2004+ and Windows 11.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)]
  [string]$InstallPath,

  [string]$DistroName = 'Ubuntu-24.04-Custom',

  [string]$RootFsPath,

  [string]$DefaultUser
)

function Assert-Admin {
  $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
  ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $isAdmin) {
    throw "Please run this script in an elevated PowerShell (Run as Administrator)."
  }
}

function Ensure-WSL {
  Write-Host "Ensuring WSL and virtualization features are enabled..."
  # Enable features (safe if already enabled)
  & dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart | Out-Null
  & dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart | Out-Null

  # Install/update the WSL kernel and set default to version 2
  try { wsl.exe --version | Out-Null } catch { } # Probe availability
  wsl.exe --install --no-distribution | Out-Null 2>$null
  wsl.exe --update | Out-Null 2>$null
  wsl.exe --set-default-version 2 | Out-Null
}

function New-TempDir {
  $d = Join-Path $env:TEMP ("wslsetup_" + ([System.Guid]::NewGuid().ToString("N")))
  New-Item -ItemType Directory -Path $d | Out-Null
  return $d
}

function Get-RootFs {
  param(
    [string]$ProvidedPath
  )

  if ($ProvidedPath) {
    if (-not (Test-Path $ProvidedPath)) {
      throw "RootFsPath not found: $ProvidedPath"
    }
    return (Resolve-Path $ProvidedPath).Path
  }

  # Auto-download a known-good Ubuntu 24.04 rootfs (minimal cloud image rootfs).
  # If this URL ever changes, you can supply -RootFsPath to a local tarball instead.
  $tmp = New-TempDir
  $url = "https://cloud-images.ubuntu.com/minimal/releases/noble/release/ubuntu-24.04-minimal-cloudimg-amd64-root.tar.xz"
  $downloadTo = Join-Path $tmp "ubuntu-24.04-rootfs.tar.xz"

  Write-Host "Downloading Ubuntu 24.04 rootfs..."
  try {
    Invoke-WebRequest -Uri $url -OutFile $downloadTo -UseBasicParsing
  } catch {
    throw "Download failed. Provide -RootFsPath to a local tarball or check your connectivity. Inner error: $($_.Exception.Message)"
  }
  return $downloadTo
}

function Convert-ToPlainTarIfNeeded {
  param(
    [string]$RootFsIn
  )

  $ext = [System.IO.Path]::GetExtension($RootFsIn).ToLowerInvariant()

  # WSL --import accepts an uncompressed .tar best. If gzip/xz compressed,
  # we’ll decompress and produce a plain .tar.
  if ($ext -eq ".tar") {
    return $RootFsIn
  }

  $tmp = New-TempDir
  $work = Join-Path $tmp "rootfs_extracted"
  New-Item -ItemType Directory -Path $work | Out-Null
  $outTar = Join-Path $tmp "ubuntu-24.04-rootfs.tar"

  Write-Host "Converting '$RootFsIn' to plain .tar for WSL import (this may take a minute)..."

  # Extract the compressed tarball (supports .tar.gz and .tar.xz via Windows bsdtar)
  # 1) Extract into a directory to get the actual root filesystem tree:
  tar -xf "$RootFsIn" -C "$work"

  # The minimal/cloud rootfs archive typically contains the root tree directly.
  # Re-tar its contents into an uncompressed tar stream:
  Push-Location $work
  try {
    tar -cf "$outTar" .
  } finally {
    Pop-Location
  }

  return $outTar
}

function Import-Distro {
  param(
    [string]$Name,
    [string]$Path,
    [string]$RootFsTar
  )

  if (-not (Test-Path $Path)) {
    New-Item -ItemType Directory -Path $Path | Out-Null
  }

  # If a distro with the same name already exists, stop early.
  $existing = & wsl.exe --list --quiet | Where-Object { $_ -eq $Name }
  if ($existing) {
    throw "A WSL distro named '$Name' already exists. Pick a different -DistroName or unregister the existing one."
  }

  Write-Host "Importing distro '$Name' to '$Path'..."
  wsl.exe --import "$Name" "$Path" "$RootFsTar" --version 2
}

function Configure-DefaultUser {
  param(
    [string]$Name,
    [string]$User
  )

  if ([string]::IsNullOrWhiteSpace($User)) {
    Write-Host "Skipping user creation; default user will remain 'root'."
    return
  }

  Write-Host "Creating user '$User' and setting as default..."

  # Create the user, add to sudo, and set wsl.conf to make it default.
  $cmd = @"
set -e
if ! id -u $User >/dev/null 2>&1; then
  adduser --disabled-password --gecos ""''"" $User
  echo ""$User ALL=(ALL) NOPASSWD:ALL"" > /etc/sudoers.d/90-$User-nopasswd
  chmod 440 /etc/sudoers.d/90-$User-nopasswd
fi
mkdir -p /etc
if [ ! -f /etc/wsl.conf ] || ! grep -q '^\[user\]' /etc/wsl.conf; then
  printf "[user]\ndefault=$User\n" >> /etc/wsl.conf
else
  awk 'BEGIN{found=0} /^\[user\]/{print;print "default=$User";found=1;next} {print} END{if(!found)print "[user]\ndefault=$User"}' /etc/wsl.conf > /etc/wsl.conf.new && mv /etc/wsl.conf.new /etc/wsl.conf
fi
"@

  wsl.exe -d "$Name" -u root -- bash -lc "$cmd"
}

try {
  Assert-Admin

  # Normalize paths and names
  $InstallPath = (Resolve-Path (New-Item -ItemType Directory -Force -Path $InstallPath)).Path
  $DistroName  = $DistroName.Trim()

  Ensure-WSL

  $rootfs = Get-RootFs -ProvidedPath $RootFsPath
  $plainTar = Convert-ToPlainTarIfNeeded -RootFsIn $rootfs

  Import-Distro -Name $DistroName -Path $InstallPath -RootFsTar $plainTar

  # Optional: make this the default distro
  wsl.exe -s "$DistroName" | Out-Null

  if ($PSBoundParameters.ContainsKey('DefaultUser')) {
    Configure-DefaultUser -Name $DistroName -User $DefaultUser
    # Restart the distro so wsl.conf takes effect
    wsl.exe --shutdown
  }

  Write-Host ""
  Write-Host "✅ Done!"
  Write-Host "Distro:   $DistroName"
  Write-Host "Location: $InstallPath"
  Write-Host "Try: wsl -d $DistroName"
}
catch {
  Write-Error $_.Exception.Message
  exit 1
}
