#Requires -Version 5.1
<#
.SYNOPSIS
    Remove all Claude-AntiDirect firewall rules, hosts entries, and browser policies cleanly.
#>

$ErrorActionPreference = "Stop"

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    Write-Host "[*] Requesting Administrator privileges (UAC)..." -ForegroundColor Yellow
    Start-Process powershell.exe -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
    exit 0
}

$RulePrefix = "Claude-AntiDirect-"
$RuleGroup  = "Claude-AntiDirect"

$rules = Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object {
    $_.DisplayName -like "${RulePrefix}*" -or $_.Group -eq $RuleGroup
}

if ($rules) {
    $count = $rules.Count
    $rules | Remove-NetFirewallRule
    Write-Host "[+] Removed $count Claude-AntiDirect firewall rules." -ForegroundColor Green
} else {
    Write-Host "[*] No Claude-AntiDirect firewall rules found." -ForegroundColor Yellow
}

# Remove managed hosts block
$hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
$beginMark = "# BEGIN CLAUDE-ANTIDIRECT"
$endMark   = "# END CLAUDE-ANTIDIRECT"
if (Test-Path -LiteralPath $hostsPath) {
    $rawHosts = Get-Content -LiteralPath $hostsPath -Raw -ErrorAction SilentlyContinue
    if ($rawHosts -and $rawHosts -match [regex]::Escape($beginMark)) {
        $pattern = "(?ms)\r?\n?$([regex]::Escape($beginMark)).*?$([regex]::Escape($endMark))\r?\n?"
        $cleanHosts = [regex]::Replace($rawHosts, $pattern, "").TrimEnd() + "`r`n"
        [System.IO.File]::WriteAllText($hostsPath, $cleanHosts, (New-Object System.Text.UTF8Encoding($false)))
        ipconfig /flushdns | Out-Null
        Write-Host "[+] Removed Claude-AntiDirect entries from Windows hosts & flushed DNS." -ForegroundColor Green
    }
}

# Remove browser policies
Remove-ItemProperty -Path "HKLM:\Software\Policies\Microsoft\Edge" -Name "WebRtcLocalhostIpHandling" -ErrorAction SilentlyContinue
Remove-ItemProperty -Path "HKLM:\Software\Policies\Microsoft\Edge" -Name "DnsOverHttpsMode" -ErrorAction SilentlyContinue
Remove-ItemProperty -Path "HKLM:\Software\Policies\Google\Chrome" -Name "WebRtcIPHandling" -ErrorAction SilentlyContinue
Remove-ItemProperty -Path "HKLM:\Software\Policies\Google\Chrome" -Name "DnsOverHttpsMode" -ErrorAction SilentlyContinue
Write-Host "[+] Cleared Edge/Chrome WebRTC & DoH policies (restart browser to revert)." -ForegroundColor Green

Read-Host "`nPress Enter to close"
