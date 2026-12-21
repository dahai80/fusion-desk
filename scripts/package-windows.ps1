# Assemble the versioned Windows package: same-revision binaries, UI
# bundle, config examples, install.ps1. No secrets, no runtime identity
# material ever enters the package. Run from the repo root on Windows
# after cargo build --release.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot/..

$bins = @("target/release/fusion-desk-host.exe",
          "target/release/fusion-desk-web.exe",
          "target/release/fusion-desk-relay.exe",
          "target/release/airhand-server.exe")
foreach ($b in $bins) {
    if (-not (Test-Path $b)) { throw "missing $b — build first" }
}

$Version = (& target/release/fusion-desk-host.exe --version) -split "/" | Select-Object -Last 1
$Rev = git rev-parse --short=7 HEAD
$Stage = Join-Path $env:TEMP ("fdstage-" + [guid]::NewGuid().ToString("N"))
$Root = Join-Path $Stage "fusion-desk-$Version-$Rev"
New-Item -ItemType Directory -Force -Path "$Root/bin", "$Root/share/web", "$Root/share/config" | Out-Null

Copy-Item $bins "$Root/bin/"
Copy-Item web-ui/dist/index.html "$Root/share/web/"
Copy-Item web-ui/dist/assets "$Root/share/web/assets" -Recurse
Copy-Item config/*.example.toml "$Root/share/config/"
Copy-Item crates/fusion-desk-web/config/*.example.toml "$Root/share/config/"
New-Item -ItemType Directory -Force -Path "$Root/packaging" | Out-Null
Copy-Item packaging/windows/install.ps1 "$Root/packaging/"
"fusion-desk $Version ($Rev)" | Set-Content "$Root/share/VERSION"

# Guard: the package must never carry private material.
$leaks = Get-ChildItem $Root -Recurse -Include *.key, *.pem, identity*, host.lock, web-identity*
if ($leaks) { throw "refusing to package: private material found" }

New-Item -ItemType Directory -Force -Path build | Out-Null
$Zip = "build/fusion-desk-$Version-$Rev-windows-x86_64.zip"
if (Test-Path $Zip) { Remove-Item $Zip }
Compress-Archive -Path $Root -DestinationPath $Zip
Remove-Item -Recurse -Force $Stage
Write-Host "packaged $Zip"
