# Install fusion-desk on Windows into the install home (default
# $env:USERPROFILE\.fusion-desk). Registers user-session Scheduled Tasks
# that start the three processes at logon. No SYSTEM service, no admin
# required: the host captures the logged-in desktop, so it must run in
# the user session. Run from a plain PowerShell:
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Pkg <package.tar.gz>
# Mirrors the macOS LaunchAgent semantics: the host is NOT auto-restarted
# after a crash; relay and web are.

param(
    [string]$InstallHome = "$env:USERPROFILE\.fusion-desk",
    [string]$Pkg
)

$ErrorActionPreference = "Stop"

if (-not $Pkg -or -not (Test-Path $Pkg)) {
    Write-Error "usage: install.ps1 -Pkg <package.tar.gz> [-InstallHome DIR]"
}

$Stage = Join-Path $env:TEMP ("fdinst-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $Stage | Out-Null
tar -xzf $Pkg -C $Stage
$Src = Get-ChildItem $Stage -Directory | Select-Object -First 1

New-Item -ItemType Directory -Force -Path "$InstallHome\bin", "$InstallHome\share", "$InstallHome\var\logs" | Out-Null
foreach ($log in "relay", "web", "host") {
    New-Item -ItemType File -Force -Path "$InstallHome\var\logs\$log.log" | Out-Null
}

Copy-Item "$Src\bin\*" "$InstallHome\bin\" -Force
Copy-Item "$Src\share\*" "$InstallHome\share\" -Recurse -Force

function New-TaskAction([string]$bin, [string]$cfg) {
    New-ScheduledTaskAction -Execute "$InstallHome\bin\$bin" -Argument "--config $InstallHome\etc\$cfg.toml" -WorkingDirectory $InstallHome
}
$Trigger = New-ScheduledTaskTrigger -AtLogOn
# Relay and web: restart on crash (RestartCount + interval).
$Restart = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
# Host: no auto-restart on purpose (crash must not respawn and surprise
# whoever sits at the screen).
$NoRestart = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero)

Register-ScheduledTask -TaskName "FusionDeskRelay" -Action (New-TaskAction "fusion-desk-relay.exe" "relay") `
    -Trigger $Trigger -Settings $Restart -Force | Out-Null
Register-ScheduledTask -TaskName "FusionDeskWeb" -Action (New-TaskAction "fusion-desk-web.exe" "web") `
    -Trigger $Trigger -Settings $Restart -Force | Out-Null
Register-ScheduledTask -TaskName "FusionDeskHost" -Action (New-TaskAction "fusion-desk-host.exe" "host") `
    -Trigger $Trigger -Settings $NoRestart -Force | Out-Null

Remove-Item -Recurse -Force $Stage
Write-Host "installed $(Get-Content $InstallHome\share\VERSION) into $InstallHome (tasks: FusionDesk{Relay,Web,Host}, run at logon)"
Write-Host "next: copy config examples to $InstallHome\etc\*.toml, then Start-ScheduledTask -TaskName FusionDeskRelay"
