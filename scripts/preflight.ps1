#Requires -Version 5.1
<#
.SYNOPSIS
    Read-only environment scan for the Claude static-exit setup.
    Reports facts the setup depends on. Changes nothing, prints no credentials.
.DESCRIPTION
    Sections: Clash Verge Rev, other proxy clients, system proxy, proxy environment
    variables, Claude installs, kill-switch state. Every value that could hold a
    credential is masked before output.
    Script source is pure ASCII so Windows PowerShell 5.1 parses it on any locale.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File preflight.ps1
#>

$ErrorActionPreference = "SilentlyContinue"

function Get-Scalar($text, $key) {
    $m = [regex]::Match($text, "(?m)^" + [regex]::Escape($key) + ":\s*(.*?)\s*$")
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}
function Get-Sub($text, $key) {
    # value of an indented "key: value" line inside a nested block
    $m = [regex]::Match($text, "(?m)^\s*" + [regex]::Escape($key) + ":\s*(.*?)\s*$")
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Mask-Url($value) {
    if (-not $value) { return "(not set)" }
    if ($value -match '^(?:https?://|socks5h?://)?(?:localhost|127\.0\.0\.1|\[::1\]):\d+/?$') { return $value }
    return "(set, hidden)"
}

function Test-PortListening([int]$port) {
    if ($port -le 0) { return $false }
    return [bool](Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Get-UrlPort($value) {
    $m = [regex]::Match([string]$value, ":(\d+)\s*$")
    if ($m.Success) { return [int]$m.Groups[1].Value }
    return 0
}

Write-Output "=== 1. CLASH VERGE REV ==="
$base = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"
$runtime = Join-Path $base "clash-verge.yaml"
$vergeFile = Join-Path $base "verge.yaml"
$scriptFile = Join-Path $base "profiles\Script.js"
$clashProcs = Get-Process | Where-Object { $_.ProcessName -match "^(verge-mihomo|clash-verge|verge-mihomo-alpha)$" }
Write-Output ("  running processes        : " + $(if ($clashProcs) { ($clashProcs.ProcessName | Sort-Object -Unique) -join ", " } else { "NONE" }))
Write-Output ("  config directory         : " + $(if (Test-Path $base) { "found" } else { "NOT FOUND" }))

if (Test-Path $runtime) {
    $rt = Get-Content -LiteralPath $runtime -Raw -Encoding UTF8
    Write-Output ("  runtime mode             : " + (Get-Scalar $rt "mode") + "   (expected: rule)")
    Write-Output ("  runtime mixed-port       : " + (Get-Scalar $rt "mixed-port"))
    $tunBlock = [regex]::Match($rt, "(?ms)^tun:(.*?)(?=^\S|\z)").Groups[1].Value
    $sniffBlock = [regex]::Match($rt, "(?ms)^sniffer:(.*?)(?=^\S|\z)").Groups[1].Value
    Write-Output ("  TUN enabled              : " + (Get-Sub $tunBlock "enable"))
    Write-Output ("  sniffer enabled          : " + (Get-Sub $sniffBlock "enable"))
    $sniff443 = ($sniffBlock -match "(?m)^\s*-\s*443\s*$") -and ($sniffBlock -match "TLS")
    $override = Get-Sub $sniffBlock "override-destination"
    Write-Output ("  sniffer TLS on 443       : " + $sniff443 + "   override-destination: " + $override)
    if ($sniff443 -and $override -eq "true") {
        Write-Output "  NOTE: direct local tests against a proxy listening on port 443 are re-routed by the sniffer."
        Write-Output "        Such a proxy can only be qualified through Clash (scripts/proxy-qualify.ps1)."
    }
    $mixed = [int](Get-Scalar $rt "mixed-port")
    Write-Output ("  mixed-port listening     : " + (Test-PortListening $mixed))
}
if (Test-Path $vergeFile) {
    $vg = Get-Content -LiteralPath $vergeFile -Raw -Encoding UTF8
    Write-Output ("  system proxy on          : " + (Get-Scalar $vg "enable_system_proxy") + "   (expected: true)")
    Write-Output ("  system proxy guard on    : " + (Get-Scalar $vg "enable_proxy_guard") + "   (expected: true)")
    Write-Output ("  DNS override on          : " + (Get-Scalar $vg "enable_dns_settings") + "   (expected: false)")
}
if (Test-Path $scriptFile) {
    $sc = Get-Content -LiteralPath $scriptFile -Raw -Encoding UTF8
    $item = Get-Item -LiteralPath $scriptFile
    Write-Output ("  global extend script     : found  (" + $item.Length + " bytes, modified " + $item.LastWriteTime.ToString("yyyy-MM-dd HH:mm") + ")")
    Write-Output ("    uses dialer-proxy chain: " + ($sc -match "dialer-proxy"))
    Write-Output ("    placeholder left       : " + ($sc -match '[:=]\s*["'']YOUR_'))
    Write-Output ("    sets proxy-server-nameserver (must be absent): " + ($sc -match "proxy-server-nameserver[\x22\x27]?\s*:"))
    Write-Output "    (script content is not printed: it holds the proxy credentials)"
} else {
    Write-Output "  global extend script     : NOT FOUND (no static-exit chain configured)"
}

Write-Output ""
Write-Output "=== 2. OTHER PROXY CLIENTS / SYSTEM PROXY ==="
$known = "flclash|clash-win64|v2rayn|nekoray|nekobox|sing-box|hiddify|karing|shadowsocks|clash for windows|cfw"
$others = Get-Process | Where-Object { $_.ProcessName -match $known } | Select-Object -ExpandProperty ProcessName -Unique
Write-Output ("  other proxy processes    : " + $(if ($others) { $others -join ", " } else { "none" }))
$inet = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
Write-Output ("  Windows system proxy     : enable=" + $inet.ProxyEnable + " server=" + (Mask-Url $inet.ProxyServer))
Write-Output ("  listening proxy-like ports: " + ((7890, 7891, 7892, 7897, 7898, 1080, 10808, 10809 | Where-Object { Test-PortListening $_ }) -join ", "))

Write-Output ""
Write-Output "=== 3. PROXY ENVIRONMENT VARIABLES (CLI tools honour these, not the system proxy) ==="
$scopes = @("User", "Machine")
$envProblems = 0
foreach ($scope in $scopes) {
    foreach ($name in @("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY")) {
        $val = [Environment]::GetEnvironmentVariable($name, $scope)
        if ($val) {
            $port = Get-UrlPort $val
            $listening = Test-PortListening $port
            if (-not $listening) { $envProblems++ }
            Write-Output ("  " + $scope.PadRight(8) + $name.PadRight(12) + "= " + (Mask-Url $val) + "   port listening: " + $listening)
        }
    }
    $np = [Environment]::GetEnvironmentVariable("NO_PROXY", $scope)
    if ($np) { Write-Output ("  " + $scope.PadRight(8) + "NO_PROXY".PadRight(12) + "= " + "(set, hidden)") }
}
if ($envProblems -eq 0) { Write-Output "  result: no proxy variable points at a closed port" }
else { Write-Output ("  PROBLEM: " + $envProblems + " variable(s) point at a port nothing listens on (CLI tools fail with 'connection refused')") }

Write-Output ""
Write-Output "=== 4. CLAUDE INSTALLS ==="
$pkgs = Get-AppxPackage -Name "*Claude*"
if ($pkgs) {
    foreach ($p in $pkgs) { Write-Output ("  Claude Desktop (MSIX)    : " + $p.Name + " " + $p.Version + "  " + $p.InstallLocation) }
} else {
    Write-Output "  Claude Desktop (MSIX)    : not installed"
}
$claudeProcs = Get-Process | Where-Object { $_.ProcessName -match "^(claude|cowork-svc)$" } | Select-Object -ExpandProperty ProcessName -Unique
Write-Output ("  running Claude processes : " + $(if ($claudeProcs) { $claudeProcs -join ", " } else { "none" }))
$cli = Get-Command claude -ErrorAction SilentlyContinue
Write-Output ("  claude CLI on PATH       : " + $(if ($cli) { $cli.Source } else { "not found" }))
$node = Get-Command node -ErrorAction SilentlyContinue
Write-Output ("  node on PATH             : " + $(if ($node) { $node.Source } else { "not found" }))
$settings = Join-Path $env:USERPROFILE ".claude\settings.json"
if (Test-Path $settings) {
    Write-Output ("  ~/.claude/settings.json  : found")
    try {
        $j = Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.env) {
            foreach ($k in @("HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY")) {
                if ($j.env.$k) { Write-Output ("    env." + $k.PadRight(12) + "= " + (Mask-Url $j.env.$k)) }
                else { Write-Output ("    env." + $k.PadRight(12) + "= (not set)") }
            }
        } else { Write-Output "    env block              : (not set)" }
    } catch { Write-Output "    could not parse settings.json as JSON" }
} else {
    Write-Output "  ~/.claude/settings.json  : not found"
}

Write-Output ""
Write-Output "=== 5. KILL SWITCH STATE (Windows firewall / hosts / browser policies) ==="
$rules = Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "Claude-AntiDirect-*" -or $_.Group -eq "Claude-AntiDirect" }
if ($rules) {
    $enabled = @($rules | Where-Object { [string]$_.Enabled -eq "True" })
    Write-Output ("  Claude-AntiDirect rules  : " + @($rules).Count + " total, " + $enabled.Count + " enabled")
    $paths = @($rules | ForEach-Object { ($_ | Get-NetFirewallApplicationFilter).Program } | Where-Object { $_ -and $_ -ne "Any" } | Sort-Object -Unique)
    $missing = @($paths | Where-Object { -not (Test-Path -LiteralPath $_) })
    if ($missing.Count -gt 0) {
        Write-Output "  STALE: rules reference programs that no longer exist (app was updated?). Re-run the enable script:"
        foreach ($m in $missing) { Write-Output ("    " + $m) }
    } else { Write-Output "  rule program paths       : all exist" }
} else {
    Write-Output "  Claude-AntiDirect rules  : NONE (kill switch not installed)"
}
$hostsFile = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
$hostsText = Get-Content -LiteralPath $hostsFile -Raw
Write-Output ("  hosts blackhole block    : " + ($hostsText -match "# BEGIN CLAUDE-ANTIDIRECT"))
$resolved = (Resolve-DnsName claude.ai -Type A -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress } | Select-Object -First 1).IPAddress
Write-Output ("  local DNS for claude.ai  : " + $resolved + "   (0.0.0.0 = blackholed; expected while the kill switch is installed)")
$edge = Get-ItemProperty "HKLM:\Software\Policies\Microsoft\Edge"
$chrome = Get-ItemProperty "HKLM:\Software\Policies\Google\Chrome"
Write-Output ("  Edge WebRtc policy       : " + $edge.WebRtcLocalhostIpHandling + "   DoH: " + $edge.DnsOverHttpsMode + "   (expected: disable_non_proxied_udp / off)")
Write-Output ("  Chrome WebRtc policy     : " + $chrome.WebRtcIPHandling + "   DoH: " + $chrome.DnsOverHttpsMode + "   (expected: disable_non_proxied_udp / off)")
Write-Output ""
Write-Output "Scan complete. Nothing was modified."
