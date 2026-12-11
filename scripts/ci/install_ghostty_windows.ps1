param(
  [Parameter(Mandatory = $true)]
  [ValidateSet("x86_64", "arm64")]
  [string]$Arch
)

$ErrorActionPreference = "Stop"

# Keep in sync with GHOSTTY_LIB_VERSION in native/nauterm_core/build.rs.
$version = "1.0.2"
if ($Arch -eq "arm64") {
  $target = "aarch64"
  $expectedSha256 = "463f092cd94540580b1e4d3b3e57661b60eceafbf9f74f53ecb2db5eb05cbdd9"
} else {
  $target = "x86_64"
  $expectedSha256 = "f16ec4c167631e7feb24b9793d1f4b8e9b922e959c900dee984b111bb94a8fa8"
}
$package = "ghostty-vt-$version-$target-windows-gnu"
$cacheDir = Join-Path $env:RUNNER_TEMP "nauterm-ghostty-vt-archives"
$archive = Join-Path $cacheDir "$package.zip"
$url = "https://release.files.ghostty.org/libghostty-vt/$version/$package.zip"

if ((Test-Path -LiteralPath $archive -PathType Leaf) -and
    ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -eq $expectedSha256)) {
  Write-Host "Using verified libghostty-vt $version Windows $Arch archive from cache."
} else {
  $download = Join-Path $env:RUNNER_TEMP "ghostty-vt-$([guid]::NewGuid()).zip"
  try {
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $download -UseBasicParsing
    $actualSha256 = (Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
      throw "libghostty-vt archive checksum mismatch: expected $expectedSha256, got $actualSha256"
    }
    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    Move-Item -LiteralPath $download -Destination $archive -Force
  } finally {
    if (Test-Path -LiteralPath $download -PathType Leaf) {
      Remove-Item -LiteralPath $download -Force
    }
  }
}

Expand-Archive -LiteralPath $archive -DestinationPath $env:RUNNER_TEMP -Force
$packageDir = Join-Path $env:RUNNER_TEMP $package
$binDir = Join-Path $packageDir "bin"
$dllPath = Join-Path $binDir "ghostty-vt.dll"
if (-not (Test-Path $dllPath -PathType Leaf)) {
  throw "libghostty-vt DLL not found: $dllPath"
}
$libDir = Join-Path $packageDir "lib"
Add-Content -Path $env:GITHUB_ENV -Value "NAUTERM_GHOSTTY_VT_LIB_DIR=$libDir"
# Flutter tests run outside Cargo and need to find the Ghostty DLL when loading nauterm_core.dll.
Add-Content -LiteralPath $env:GITHUB_PATH -Value $binDir
