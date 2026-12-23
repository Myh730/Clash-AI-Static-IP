#Requires -Version 5.1
<#
.SYNOPSIS
    Run another PowerShell script elevated, with everything it prints saved to a log file.
.DESCRIPTION
    An elevated window closes as soon as it finishes, so an error in the middle of
    the script is lost. This wrapper relaunches itself with administrator rights,
    starts a transcript, runs the target script and reports whether it finished
    normally. Read the log afterwards to see what happened.
.PARAMETER Script
    Path of the .ps1 file to run elevated.
.PARAMETER LockEdge
    Forward the Edge lock to the installer. LockChrome and LockDevTools work similarly.
.PARAMETER LogDirectory
    Where to write the log (default: %USERPROFILE%\clash-static-exit-logs).
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File run-elevated.ps1 -Script .\killswitch\enable-claude-killswitch.ps1
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File run-elevated.ps1 -Script .\killswitch\enable-claude-killswitch.ps1 -LockEdge
#>
param(
    [Parameter(Mandatory = $true)][string]$Script,
    [switch]$LockEdge,
    [switch]$LockChrome,
    [switch]$LockDevTools,
    [string]$LogDirectory = (Join-Path $env:USERPROFILE "clash-static-exit-logs")
)

$Script = (Resolve-Path -LiteralPath $Script -ErrorAction SilentlyContinue).Path
if (-not $Script) { Write-Output "script not found: $Script"; exit 1 }

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
$flags = @{}
foreach ($key in 'LockEdge','LockChrome','LockDevTools') {
    if ($PSBoundParameters[$key]) { $flags[$key] = $true }
}
if (-not $isAdmin) {
    Write-Host "[*] Requesting Administrator privileges (UAC)..." -ForegroundColor Yellow
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-NoExit", "-File", "`"$PSCommandPath`"", "-Script", "`"$Script`"")
    foreach ($key in $flags.Keys) { $argList += "-" + $key }
    if ($LogDirectory) { $argList += "-LogDirectory", "`"$LogDirectory`"" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList -ErrorAction Stop
    Write-Output "Installer launched. Check the elevated log for completion."
    return
}

if (-not (Test-Path -LiteralPath $LogDirectory)) { [void](New-Item -ItemType Directory -Path $LogDirectory -Force) }
$log = Join-Path $LogDirectory (([IO.Path]::GetFileNameWithoutExtension($Script)) + "-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

Start-Transcript -LiteralPath $log -Force | Out-Null
$sw = [Diagnostics.Stopwatch]::StartNew()
$failed = $false
try {
    & $Script @flags
}
catch {
    $failed = $true
    Write-Host "[run-elevated] script TERMINATED with error after $([int]$sw.Elapsed.TotalSeconds)s" -ForegroundColor Red
    Write-Host "[run-elevated] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "[run-elevated] at: $($_.InvocationInfo.PositionMessage)" -ForegroundColor Red
}
if (-not $failed) { Write-Host "[run-elevated] script finished normally in $([int]$sw.Elapsed.TotalSeconds)s" -ForegroundColor Cyan }
Write-Host "[run-elevated] log saved to: $log" -ForegroundColor Cyan
Write-Host "[run-elevated] You can close this window." -ForegroundColor Cyan
Stop-Transcript | Out-Null

if ($failed) { exit 1 }
