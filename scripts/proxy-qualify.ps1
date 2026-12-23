#Requires -Version 5.1
# Sample Cloudflare trace through the local Clash HTTP proxy. Never store a trace file.
param(
    [ValidateRange(1,65535)][int]$ProxyPort = 7897,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9.-]*$')][string]$TraceHost = "claude.ai",
    [ValidatePattern('^([a-zA-Z0-9][a-zA-Z0-9.-]*)?$')][string]$BaselineHost = "www.cloudflare.com",
    [ValidateRange(1,100)][int]$Rounds = 10,
    [string]$DownloadUrl = "",
    [ValidateRange(1,300)][int]$DownloadSeconds = 20,
    [ValidateRange(1,120)][int]$Timeout = 12,
    [ipaddress]$ExpectedIp,
    [switch]$ShowIp
)

$proxy = "http://127.0.0.1:$ProxyPort"
if (-not (Get-NetTCPConnection -State Listen -LocalPort $ProxyPort -ErrorAction SilentlyContinue)) {
    Write-Output "FAIL: nothing is listening on port $ProxyPort."
    exit 1
}
if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { throw "curl.exe is required." }
if ($DownloadUrl -and $DownloadUrl -notmatch '^https://') { throw "DownloadUrl must be HTTPS." }

function Get-Trace($hostName) {
    # Ignore curlrc and override NO_PROXY with a non-matching host (PS 5.1 drops empty arguments).
    $url = "https://$hostName/cdn-cgi/trace"
    $raw = @(& curl.exe -q -s --noproxy localhost -m $Timeout --proxy $proxy -w "\n%{http_code} %{time_total}" -- $url 2>$null)
    $rc = $LASTEXITCODE
    $ip = $null
    $time = 0.0
    $code = "000"
    if ($raw.Count -and $raw[-1] -match '^(\d{3}) ([0-9.]+)$') {
        $code = $Matches[1]
        $time = [double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture)
    }
    foreach ($line in $raw) {
        if ($line -match '^ip=(\S+)$') {
            [void][ipaddress]::TryParse($Matches[1], [ref]$ip)
            break
        }
    }
    $ok = ($rc -eq 0 -and $code -eq "200" -and $null -ne $ip)
    return [PSCustomObject]@{ Ok = $ok; Time = $time; Ip = [string]$ip; Code = $code }
}

function Measure-Route($hostName, $label, $samples) {
    $items = @()
    for ($i = 1; $i -le $samples; $i++) {
        $r = Get-Trace $hostName
        if ($r.Ok) {
            $items += $r
            Write-Host ("  {0} {1,2}: OK   {2,5:N2}s" -f $label, $i, $r.Time)
        } else { Write-Host ("  {0} {1,2}: FAIL HTTP {2}" -f $label, $i, $r.Code) }
        if ($i -lt $samples) { Start-Sleep -Milliseconds 700 }
    }
    $times = @($items | ForEach-Object { $_.Time } | Sort-Object)
    $ips = @($items | ForEach-Object { $_.Ip } | Sort-Object -Unique)
    $rate = 100.0 * $items.Count / $samples
    $slow = @($items | Where-Object { $_.Time -ge 4.0 }).Count
    Write-Host ("{0}: {1}/{2} succeeded ({3:N1}%), distinct exits: {4}, >=4s: {5}" -f $label, $items.Count, $samples, $rate, $ips.Count, $slow)
    if ($times.Count) {
        $mid = [int][math]::Floor($times.Count / 2)
        $med = ($times[$mid] + $times[$times.Count - 1 - $mid]) / 2
        Write-Host ("  total time min {0:N2}s / median {1:N2}s / max {2:N2}s" -f $times[0], $med, $times[-1])
        if ($ShowIp) { Write-Host ("  exits: " + ($ips -join ", ")) }
    }
    return [PSCustomObject]@{ Rate = $rate; Slow = $slow; Ips = $ips; Count = $items.Count }
}

$static = Measure-Route $TraceHost "static" $Rounds
if ($BaselineHost) { $baseline = Measure-Route $BaselineHost "baseline" 3 }
if ($DownloadUrl) {
    & curl.exe -q -s --noproxy localhost --proxy $proxy --max-time $DownloadSeconds -o NUL -w "Download: %{speed_download} bytes/s, HTTP %{http_code}\n" -- $DownloadUrl
}
if ($static.Rate -lt 60) {
    Write-Output "FAIL: fewer than 60% succeeded."
    exit 1
}
if ($ExpectedIp) {
    if (@($static.Ips | Where-Object { $_ -ne $ExpectedIp.ToString() }).Count) {
        Write-Output "FAIL: observed IP differs from the expected exit."
        exit 1
    }
    Write-Output "Expected IP matched every successful static request."
} else { Write-Output "No expected IP supplied. This test only measures consistency and timing." }
$overlap = $BaselineHost -and @($static.Ips | Where-Object { $baseline.Ips -contains $_ }).Count -gt 0
if ($overlap) { Write-Output "WARN: ordinary and static routes shared an IP. Verify routing." }
if ($BaselineHost -and !$baseline.Count) { Write-Output "WARN: baseline unavailable." }
if ($static.Rate -lt 90 -or $static.Slow -gt 0 -or $static.Ips.Count -ne 1 -or $overlap -or ($BaselineHost -and !$baseline.Count)) {
    Write-Output "WARN: check success rate, elapsed times, IP consistency and baseline."
    exit 2
}
Write-Output "PASS: one observed exit, at least 90% succeeded and all successful requests took under 4s."
exit 0
