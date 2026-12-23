#Requires -Version 5.1
<#
.SYNOPSIS
    Enable Claude-only Anti-Direct-Connection Kill Switch + WebRTC Anti-Leak.
    Default mode (Domestic-Friendly):
      - Even when Clash is OFF, domestic internet works normally in Edge, Chrome, VS Code, Node.js,
        WeChat, games, etc.
      - ONLY Claude is blocked from ever using your local IP:
          1) Global Windows Firewall block on Anthropic ASN (160.79.104.0/21, 2607:6bc0::/48)
          2) Windows Firewall hard lock on Claude Desktop (all exes + built-in browser UDP block)
             and native Claude CLI
          3) Windows hosts blackhole (0.0.0.0) for Claude/Anthropic domains + browser DoH disabled
             (Clash Script.js sets use-system-hosts: false so Claude works normally via 127.0.0.1:7897)
          4) Official Edge & Chrome WebRTC anti-leak policies (disable_non_proxied_udp)
          5) Physical NIC Fake-IP (198.18.0.0/16) leak block

.PARAMETER LockEdge
    Optional. Also strictly lock Edge in Windows Firewall (Edge loses internet when Clash is off).

.PARAMETER LockChrome
    Optional. Also strictly lock Chrome in Windows Firewall (Chrome loses internet when Clash is off).

.PARAMETER LockDevTools
    Optional. Also strictly lock Node.js and VS Code in Windows Firewall.
#>
param(
    [switch]$LockEdge,
    [switch]$LockChrome,
    [switch]$LockDevTools
)

$ErrorActionPreference = "Stop"

# Auto-elevate if not running as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    Write-Host "[*] Requesting Administrator privileges (UAC)..." -ForegroundColor Yellow
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
    if ($LockEdge)     { $argList += "-LockEdge" }
    if ($LockChrome)   { $argList += "-LockChrome" }
    if ($LockDevTools) { $argList += "-LockDevTools" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit 0
}

$RulePrefix = "Claude-AntiDirect-"
$RuleGroup  = "Claude-AntiDirect"

$BlockedIPv4 = @(
    "0.0.0.0-126.255.255.255",
    "128.0.0.0-198.17.255.255",
    "198.19.0.0-255.255.255.255"
)
$BlockedIPv6 = @(
    "::",
    "::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
)

# Anthropic official ASN (AS399358)
$AnthropicIPv4 = @("160.79.104.0/21")
$AnthropicIPv6 = @("2607:6bc0::/48")

# Claude/Anthropic hostnames to blackhole in Windows hosts (bypassed by Clash when use-system-hosts: false)
$ClaudeHosts = @(
    "claude.ai",
    "www.claude.ai",
    "a.claude.ai",
    "api.claude.ai",
    "downloads.claude.ai",
    "a-cdn.claude.ai",
    "claude.com",
    "www.claude.com",
    "platform.claude.com",
    "docs.claude.com",
    "support.claude.com",
    "status.claude.com",
    "code.claude.com",
    "claude.dev",
    "clau.de",
    "anthropic.com",
    "www.anthropic.com",
    "api.anthropic.com",
    "console.anthropic.com",
    "docs.anthropic.com",
    "auth.anthropic.com",
    "statsig.anthropic.com",
    "assets-proxy.anthropic.com",
    "claudeusercontent.com",
    "bridge.claudeusercontent.com",
    "claudemcpclient.com",
    "claudemcpcontent.com",
    "servd-anthropic-website.b-cdn.net"
)

function Resolve-RealPath([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($item.LinkType -and $item.Target) {
            return @($item.Target)[0]
        }
        $parts = @($item.Name)
        $dir = if ($item.PSIsContainer) { $item.Parent } else { $item.Directory }
        while ($dir) {
            if ($dir.LinkType -and $dir.Target) {
                $targetBase = @($dir.Target)[0]
                [array]::Reverse($parts)
                return (Join-Path $targetBase ($parts -join '\'))
            }
            $parts += $dir.Name
            $dir = $dir.Parent
        }
        return $item.FullName
    } catch {
        return $Path
    }
}

function Add-AppLockRules([string]$Tag, [string]$ExePath, [switch]$BlockFakeIpUdp) {
    $real = Resolve-RealPath $ExePath
    if (-not $real -or -not (Test-Path -LiteralPath $real)) { return }

    New-NetFirewallRule `
        -DisplayName "${RulePrefix}App-${Tag}-IPv4" `
        -Group $RuleGroup `
        -Direction Outbound `
        -Action Block `
        -Profile Any `
        -Program $real `
        -RemoteAddress $BlockedIPv4 `
        -Description "Block direct IPv4 outbound (allow only 127.0.0.0/8 and Clash TUN 198.18.0.0/16)" | Out-Null

    New-NetFirewallRule `
        -DisplayName "${RulePrefix}App-${Tag}-IPv6" `
        -Group $RuleGroup `
        -Direction Outbound `
        -Action Block `
        -Profile Any `
        -Program $real `
        -RemoteAddress $BlockedIPv6 `
        -Description "Block direct IPv6 outbound (allow only ::1)" | Out-Null

    if ($BlockFakeIpUdp) {
        New-NetFirewallRule `
            -DisplayName "${RulePrefix}App-${Tag}-Block-FakeIP-UDP" `
            -Group $RuleGroup `
            -Direction Outbound `
            -Action Block `
            -Profile Any `
            -Program $real `
            -Protocol UDP `
            -RemoteAddress "198.18.0.0/16" `
            -RemotePort @("1-52", "54-65535") `
            -Description "Block WebRTC STUN/TURN UDP and QUIC via Clash TUN Fake-IP (allow DNS UDP 53 and TCP only)" | Out-Null
    }

    Write-Host "  [+] Locked: $Tag -> $real" -ForegroundColor Green
}

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  Claude Anti-Direct Kill Switch (Domestic-Friendly Mode)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 0. Clean previous rules (idempotent)
$existing = Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object {
    $_.DisplayName -like "${RulePrefix}*" -or $_.Group -eq $RuleGroup
}
if ($existing) {
    $existing | Remove-NetFirewallRule
    Write-Host "[*] Removed $($existing.Count) previous Claude-AntiDirect rules." -ForegroundColor Yellow
}

# 1. Global block on Anthropic ASN IPs
Write-Host "`n[1/6] Adding Global Anthropic ASN Block (AS399358)..." -ForegroundColor Cyan
New-NetFirewallRule `
    -DisplayName "${RulePrefix}Global-Anthropic-ASN-IPv4" `
    -Group $RuleGroup `
    -Direction Outbound `
    -Action Block `
    -Profile Any `
    -RemoteAddress $AnthropicIPv4 `
    -Description "Globally block direct IPv4 connections to Anthropic ASN (160.79.104.0/21)" | Out-Null

New-NetFirewallRule `
    -DisplayName "${RulePrefix}Global-Anthropic-ASN-IPv6" `
    -Group $RuleGroup `
    -Direction Outbound `
    -Action Block `
    -Profile Any `
    -RemoteAddress $AnthropicIPv6 `
    -Description "Globally block direct IPv6 connections to Anthropic ASN (2607:6bc0::/48)" | Out-Null
Write-Host "  [+] Blocked globally: 160.79.104.0/21 and 2607:6bc0::/48" -ForegroundColor Green

# 2. Block Clash Fake-IP range (198.18.0.0/16) on present physical NICs
Write-Host "`n[2/6] Blocking Clash Fake-IP leakage on physical adapters..." -ForegroundColor Cyan
$physAdapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne "Not Present" }
$blockedNics = @()
foreach ($nic in $physAdapters) {
    try {
        New-NetFirewallRule `
            -DisplayName "${RulePrefix}Block-FakeIP-NIC-$($nic.ifIndex)" `
            -Group $RuleGroup `
            -Direction Outbound `
            -Action Block `
            -Profile Any `
            -InterfaceAlias $nic.Name `
            -RemoteAddress "198.18.0.0/16" `
            -Description "Prevent Clash Fake-IP packets from touching physical NIC $($nic.Name)" | Out-Null
        $blockedNics += $nic.Name
    } catch {
        Write-Host "  [!] Skipped adapter '$($nic.Name)' ($($nic.Status)): $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
if ($blockedNics.Count -gt 0) {
    Write-Host "  [+] Blocked 198.18.0.0/16 on physical NICs: $($blockedNics -join ', ')" -ForegroundColor Green
}

# 3. Lock Claude Desktop (always locked + built-in browser UDP blocked)
Write-Host "`n[3/6] Locking Claude Desktop executables (+ built-in browser UDP block)..." -ForegroundColor Cyan
$claudeDirs = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)

Get-AppxPackage *Claude* -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.InstallLocation -and (Test-Path -LiteralPath $_.InstallLocation)) {
        $resolved = Resolve-RealPath $_.InstallLocation
        if ($resolved) { [void]$claudeDirs.Add($resolved) }
    }
}
foreach ($root in @("C:\Program Files\WindowsApps", "D:\WindowsApps", "$env:LOCALAPPDATA\AnthropicClaude")) {
    if (Test-Path -LiteralPath $root) {
        if ($root -like "*AnthropicClaude") {
            [void]$claudeDirs.Add($root)
        } else {
            Get-ChildItem -LiteralPath $root -Directory -Filter "Claude_*" -ErrorAction SilentlyContinue | ForEach-Object {
                $resolved = Resolve-RealPath $_.FullName
                if ($resolved) { [void]$claudeDirs.Add($resolved) }
            }
        }
    }
}

$seenExes = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
foreach ($dir in $claudeDirs) {
    Get-ChildItem -LiteralPath $dir -Recurse -File -Filter "*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
        $real = Resolve-RealPath $_.FullName
        if ($real -and $seenExes.Add($real)) {
            $tag = "ClaudeDesktop-" + [IO.Path]::GetFileNameWithoutExtension($real)
            Add-AppLockRules -Tag $tag -ExePath $real -BlockFakeIpUdp
        }
    }
}

# 4. Lock native Claude CLI + optional strict locks for Chrome / Edge / DevTools
Write-Host "`n[4/6] Locking Claude CLI (and optional strict browser/dev locks)..." -ForegroundColor Cyan
$targets = @()

foreach ($cliSearch in @(
    "$env:USERPROFILE\.local\bin\claude.exe",
    "$env:USERPROFILE\.claude\local\claude.exe"
)) {
    if (Test-Path -LiteralPath $cliSearch) { $targets += @{ Tag = "ClaudeCLI"; Path = $cliSearch } }
}
if (Test-Path -LiteralPath "$env:USERPROFILE\.local\share\claude") {
    Get-ChildItem -LiteralPath "$env:USERPROFILE\.local\share\claude" -Recurse -File -Filter "claude.exe" -ErrorAction SilentlyContinue | ForEach-Object {
        $targets += @{ Tag = "ClaudeCLI-Share"; Path = $_.FullName }
    }
}

if ($LockChrome) {
    foreach ($p in @(
        "C:\Program Files\Google\Chrome\Application\chrome.exe",
        "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    )) {
        if (Test-Path -LiteralPath $p) { $targets += @{ Tag = "Chrome"; Path = $p } }
    }
}
if ($LockEdge) {
    foreach ($p in @(
        "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        "C:\Program Files\Microsoft\Edge\Application\msedge.exe"
    )) {
        if (Test-Path -LiteralPath $p) { $targets += @{ Tag = "Edge"; Path = $p } }
    }
}
if ($LockDevTools) {
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if ($nodeCmd -and $nodeCmd.Source) { $targets += @{ Tag = "NodeJS"; Path = $nodeCmd.Source } }
    $codeCmd = Get-Command code -ErrorAction SilentlyContinue
    if ($codeCmd -and $codeCmd.Source) {
        $vscExe = Join-Path (Split-Path (Split-Path $codeCmd.Source -Parent) -Parent) "Code.exe"
        if (Test-Path -LiteralPath $vscExe) { $targets += @{ Tag = "VSCode"; Path = $vscExe } }
    }
    foreach ($vscPath in @("$env:LOCALAPPDATA\Programs\Microsoft VS Code\Code.exe", "C:\Program Files\Microsoft VS Code\Code.exe")) {
        if (Test-Path -LiteralPath $vscPath) { $targets += @{ Tag = "VSCode-Std"; Path = $vscPath } }
    }
}

foreach ($t in $targets) {
    $real = Resolve-RealPath $t.Path
    if ($real -and $seenExes.Add($real)) {
        Add-AppLockRules -Tag $t.Tag -ExePath $real
    }
}
if (-not $LockEdge -and -not $LockChrome) {
    Write-Host "  [*] Edge & Chrome left open for domestic direct browsing (Claude domains blocked via hosts + ASN)." -ForegroundColor Gray
}

# 5. Update Windows hosts with Claude/Anthropic blackhole (0.0.0.0)
Write-Host "`n[5/6] Adding Claude/Anthropic direct-block entries to Windows hosts..." -ForegroundColor Cyan
$hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
$beginMark = "# BEGIN CLAUDE-ANTIDIRECT"
$endMark   = "# END CLAUDE-ANTIDIRECT"

$rawHosts = Get-Content -LiteralPath $hostsPath -Raw -ErrorAction SilentlyContinue
if (-not $rawHosts) { $rawHosts = "" }
# Strip existing managed block if present
$pattern = "(?ms)\r?\n?$([regex]::Escape($beginMark)).*?$([regex]::Escape($endMark))\r?\n?"
$cleanHosts = [regex]::Replace($rawHosts, $pattern, "").TrimEnd()

$blockLines = @("", $beginMark)
foreach ($h in $ClaudeHosts) {
    $blockLines += "0.0.0.0 $h"
}
$blockLines += $endMark
$newHosts = $cleanHosts + "`r`n" + ($blockLines -join "`r`n") + "`r`n"
[System.IO.File]::WriteAllText($hostsPath, $newHosts, (New-Object System.Text.UTF8Encoding($false)))
ipconfig /flushdns | Out-Null
Write-Host "  [+] Blackholed $($ClaudeHosts.Count) Claude/Anthropic domains in hosts & flushed DNS cache." -ForegroundColor Green

# 6. Browser Policies: Disable WebRTC non-proxied UDP + Disable DoH (so browsers cannot bypass hosts)
Write-Host "`n[6/6] Setting Edge & Chrome policies (WebRTC Anti-Leak + Disable DoH)..." -ForegroundColor Cyan
New-Item -Path "HKLM:\Software\Policies\Microsoft\Edge" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\Software\Policies\Microsoft\Edge" -Name "WebRtcLocalhostIpHandling" -Value "disable_non_proxied_udp" -Type String
Set-ItemProperty -Path "HKLM:\Software\Policies\Microsoft\Edge" -Name "DnsOverHttpsMode" -Value "off" -Type String
Write-Host "  [+] Edge:   WebRtcLocalhostIpHandling=disable_non_proxied_udp, DnsOverHttpsMode=off" -ForegroundColor Green

New-Item -Path "HKLM:\Software\Policies\Google\Chrome" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\Software\Policies\Google\Chrome" -Name "WebRtcIPHandling" -Value "disable_non_proxied_udp" -Type String
Set-ItemProperty -Path "HKLM:\Software\Policies\Google\Chrome" -Name "DnsOverHttpsMode" -Value "off" -Type String
Write-Host "  [+] Chrome: WebRtcIPHandling=disable_non_proxied_udp, DnsOverHttpsMode=off" -ForegroundColor Green

$activeRules = Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue
Write-Host "`n==========================================================" -ForegroundColor Cyan
Write-Host "  DONE! Active Claude-AntiDirect rules: $($activeRules.Count)" -ForegroundColor Green
Write-Host "  - Clash OFF: Domestic sites work in Edge/Chrome; Claude is BLOCKED." -ForegroundColor Green
Write-Host "  - Clash ON (System Proxy ON): Claude works via 127.0.0.1:7897." -ForegroundColor Green
Write-Host "  NOTE: Reload Clash Verge profile & restart Edge/Chrome (or edge://policy)." -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Cyan
Read-Host "`nPress Enter to close"
