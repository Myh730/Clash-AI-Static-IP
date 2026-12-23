#Requires -Version 5.1
# Adapted from LoveAsuna07/Claude- (MIT, Copyright 2026 Asuna).
# No settings.json output. Direct network probe is opt-in.
param(
    [ValidateRange(1,65535)][int]$ProxyPort = 7897,
    [switch]$ProbeDirect
)
$ErrorActionPreference = 'Stop'
$script:failed = 0
function Test-Condition([bool]$Ok, [string]$Label) {
    if ($Ok) { Write-Host "[PASS] $Label" }
    else { $script:failed++; Write-Host "[FAIL] $Label" }
}

$rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -ErrorAction Stop | Where-Object {
    $_.DisplayName -like 'Claude-AntiDirect-*' -or $_.Group -eq 'Claude-AntiDirect'
})
$bad = @($rules | Where-Object { [string]$_.Enabled -ne 'True' -or [string]$_.Action -ne 'Block' -or [string]$_.Direction -ne 'Outbound' })
Test-Condition ($rules.Count -gt 0 -and !$bad.Count) "Outbound block rules enabled ($($rules.Count) total, $($bad.Count) invalid)"
$paths = @($rules | Get-NetFirewallApplicationFilter | ForEach-Object { $_.Program } |
    Where-Object { $_ -and $_ -ne 'Any' } | Sort-Object -Unique)
$missing = @($paths | Where-Object { -not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($_))) })
Test-Condition (!$missing.Count) "Application paths are current ($($missing.Count) missing or inaccessible)"
$desktop = @(Get-AppxPackage -Name '*Claude*' -ErrorAction SilentlyContinue | Where-Object { $_.InstallLocation })
foreach ($app in $desktop) {
    $exe = Join-Path $app.InstallLocation 'app\claude.exe'
    Test-Condition ($paths -contains $exe) "Installed Claude Desktop executable covered"
}

$global4 = @($rules | Where-Object { $_.DisplayName -eq 'Claude-AntiDirect-Global-Anthropic-ASN-IPv4' })
$global6 = @($rules | Where-Object { $_.DisplayName -eq 'Claude-AntiDirect-Global-Anthropic-ASN-IPv6' })
Test-Condition ($global4.Count -gt 0 -and $global6.Count -gt 0) 'Global IPv4 and IPv6 block rules present'
$profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object { [string]$_.Enabled -ne 'True' })
Test-Condition (!$profiles.Count) "Firewall profiles enabled"
foreach ($entry in @(
    @{ Browser='Edge'; Key='HKLM:\Software\Policies\Microsoft\Edge'; Field='WebRtcLocalhostIpHandling' },
    @{ Browser='Chrome'; Key='HKLM:\Software\Policies\Google\Chrome'; Field='WebRtcIPHandling' }
)) {
    $policy = Get-ItemProperty -LiteralPath $entry.Key -ErrorAction SilentlyContinue
    $field = $entry.Field
    Test-Condition ($policy.$field -eq 'disable_non_proxied_udp' -and $policy.DnsOverHttpsMode -eq 'off') "$($entry.Browser) registry values present (verify effective policies in browser)"
}
$hostsFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$hostsText = Get-Content -LiteralPath $hostsFile -Raw
foreach ($name in 'claude.ai','api.anthropic.com') {
    Test-Condition ($hostsText -match ('(?im)^\s*0\.0\.0\.0[ \t]+' + [regex]::Escape($name) + '(?:\s|$)')) "Hosts entry for $name"
}

if ($ProbeDirect) {
    if (!$global4.Count -or $bad.Count -or $profiles.Count) {
        Write-Host '[SKIP] Cannot establish firewall preconditions for the direct probe.'
    } else {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $blocked = $false
        try {
            $iar = $tcp.BeginConnect('160.79.104.10', 443, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(2000, $false)) { $tcp.EndConnect($iar) }
        } catch {
            $errorObject = $_.Exception.GetBaseException()
            $blocked = $errorObject -is [System.Net.Sockets.SocketException] -and $errorObject.NativeErrorCode -eq 10013
        } finally { $tcp.Dispose() }
        Test-Condition $blocked 'Direct TCP probe denied by local policy (WSAEACCES)'
    }
} else { Write-Host '[SKIP] No direct connection attempted. -ProbeDirect can disclose your IP if blocking fails.' }

foreach ($target in @('https://www.gstatic.com/generate_204','https://api.anthropic.com/')) {
    $status = & curl.exe -q -s --noproxy localhost --max-time 12 --proxy "http://127.0.0.1:$ProxyPort" -o NUL -w '%{http_code}' -- $target
    $ok = ($LASTEXITCODE -eq 0 -and $status -match '^[2345][0-9]{2}$')
    Test-Condition $ok "Received HTTP response via local proxy from $target ($status)"
}
if ($script:failed) { exit 1 }
exit 0
