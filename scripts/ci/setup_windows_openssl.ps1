#requires -Version 7.0
param(
  [ValidateSet("x86_64", "arm64")]
  [string]$Arch = "x86_64",
  [ValidateSet("Resolve", "Download", "Install")]
  [string]$Step = "Install",
  [string]$SelectedPackage
)

$ErrorActionPreference = "Stop"

$opensslVersionPattern = "4.1.*"
$manifestUrl = "https://raw.githubusercontent.com/slproweb/opensslhashes/master/win32_openssl_hashes.json"
$packageArchitecture = if ($Arch -eq "arm64") { "ARM" } else { "INTEL" }
$packagePrefix = if ($Arch -eq "arm64") { "Win64ARMOpenSSL-" } else { "Win64OpenSSL-" }
if ($SelectedPackage) {
  $package = ConvertFrom-Json -InputObject $SelectedPackage
} else {
  $manifest = Invoke-RestMethod -Uri $manifestUrl -MaximumRetryCount 3 -RetryIntervalSec 5
  $package = $manifest.files.PSObject.Properties |
    Where-Object {
      $_.Name.StartsWith($packagePrefix) -and
      $_.Value.arch -eq $packageArchitecture -and
      $_.Value.bits -eq 64 -and
      -not $_.Value.light -and
      $_.Value.installer -eq "exe" -and
      $_.Value.basever -like $opensslVersionPattern
    } |
    Sort-Object { [version]$_.Value.basever } -Descending |
    Select-Object -First 1 |
    ForEach-Object {
      [PSCustomObject]@{
        Name = $_.Name
        Version = $_.Value.basever
        Architecture = $_.Value.arch
        Url = $_.Value.url
        Sha256 = $_.Value.sha256
      }
    }
}
if ($null -eq $package) {
  throw "No $Arch OpenSSL $opensslVersionPattern installer found in $manifestUrl"
}
if ($package.Architecture -ne $packageArchitecture -or $package.Sha256 -notmatch '^[0-9a-f]{64}$') {
  throw "Invalid OpenSSL installer metadata for $Arch"
}

$expectedSha256 = $package.Sha256.ToLowerInvariant()
$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$installerDir = Join-Path $tempRoot "nauterm-openssl"
$installer = Join-Path $installerDir "$Arch-$expectedSha256.exe"
if ($Step -eq "Resolve") {
  if (-not $env:GITHUB_OUTPUT) { throw "Resolve requires GITHUB_OUTPUT." }
  Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value @(
    "package=$($package | ConvertTo-Json -Compress)"
    "installer=$installer"
    "sha256=$expectedSha256"
  )
  return
}

$cachedSha256 = if (Test-Path -LiteralPath $installer -PathType Leaf) {
  (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
}
if ($cachedSha256 -eq $expectedSha256) {
  Write-Host "Using verified OpenSSL installer $($package.Name)"
} else {
  New-Item -ItemType Directory -Path $installerDir -Force | Out-Null
  $download = "$installer.$PID.download"
  try {
    Write-Host "Downloading $($package.Url)"
    Invoke-WebRequest -Uri $package.Url -OutFile $download -UseBasicParsing -MaximumRetryCount 3 -RetryIntervalSec 5
    $actualSha256 = (Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
      throw "SHA-256 mismatch for $($package.Name): expected $expectedSha256, got $actualSha256"
    }
    Move-Item -LiteralPath $download -Destination $installer -Force
  } finally {
    Remove-Item -LiteralPath $download -Force -ErrorAction SilentlyContinue
  }
}
if ($Step -eq "Download") { return }

$opensslDir = if ($Arch -eq "arm64") { "C:\OpenSSL-Win-arm64" } else { "C:\OpenSSL-Win64" }
Write-Host "Installing $Arch OpenSSL $($package.Version) to $opensslDir"
$installProcess = Start-Process -Wait -PassThru -FilePath $installer -ArgumentList "/VERYSILENT", "/DIR=$opensslDir"
if ($installProcess.ExitCode -ne 0) {
  throw "OpenSSL installer exited with code $($installProcess.ExitCode)"
}
if (-not (Test-Path (Join-Path $opensslDir "include\openssl\ssl.h"))) {
  throw "OpenSSL headers were not found at $opensslDir"
}

$opensslLibCandidates = if ($Arch -eq "arm64") {
  @(
    (Join-Path $opensslDir "lib\VC\arm64\MD"),
    (Join-Path $opensslDir "lib")
  )
} else {
  @(
    (Join-Path $opensslDir "lib\VC\x64\MD"),
    (Join-Path $opensslDir "lib")
  )
}
$opensslLibDir = $opensslLibCandidates | Where-Object {
  Test-Path (Join-Path $_ "libcrypto.lib")
} | Select-Object -First 1
if (-not $opensslLibDir) {
  throw "OpenSSL import library libcrypto.lib was not found. Checked: $($opensslLibCandidates -join ', ')"
}

Write-Host "Using OpenSSL headers from $opensslDir and libraries from $opensslLibDir"
$combinedLib = "$opensslLibDir;$env:LIB"
$env:OPENSSL_DIR = $opensslDir
$env:OPENSSL_INCLUDE_DIR = Join-Path $opensslDir "include"
$env:OPENSSL_LIB_DIR = $opensslLibDir
$env:LIB = $combinedLib
if ($env:GITHUB_ENV) {
  Add-Content -Path $env:GITHUB_ENV -Value "OPENSSL_DIR=$opensslDir"
  Add-Content -Path $env:GITHUB_ENV -Value "OPENSSL_INCLUDE_DIR=$($env:OPENSSL_INCLUDE_DIR)"
  Add-Content -Path $env:GITHUB_ENV -Value "OPENSSL_LIB_DIR=$opensslLibDir"
  Add-Content -Path $env:GITHUB_ENV -Value "LIB=$combinedLib"
}

# nauterm_core links OpenSSL through rusqlite's bundled SQLCipher, so native
# tests and the packaged app need the matching runtime DLL on PATH.
$opensslBinDir = Join-Path $opensslDir "bin"
$runtimeArchitecture = if ($Arch -eq "arm64") { "arm64" } else { "x64" }
$runtimeDll = Get-ChildItem -Path $opensslBinDir -Filter "libcrypto-*-$runtimeArchitecture.dll" -File |
  Select-Object -First 1
if (-not $runtimeDll) {
  throw "OpenSSL runtime DLL was not found in $opensslBinDir"
}
$env:PATH = "$opensslBinDir;$env:PATH"
if ($env:GITHUB_PATH) {
  Add-Content -Path $env:GITHUB_PATH -Value $opensslBinDir
}
