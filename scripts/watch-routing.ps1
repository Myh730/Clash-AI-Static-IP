#Requires -Version 5.1
<#
.SYNOPSIS
    Show which exit each domain actually uses, by reading Clash's live connection log (read-only).
.DESCRIPTION
    Opens the mihomo named pipe used as external controller, subscribes to /logs,
    sends one request per host through the local proxy port and prints, per host:
    first matching rule and the proxy / group used. The connection log can drop
    lines; a host that does not appear was not captured, which is not proof of
    anything. Cross-check with proxy-qualify.ps1 (exit IP) and check-routing.js
    (rule order).
.PARAMETER Hosts
    Comma-separated list of hosts. A value starting with http:// or https:// is used as-is.
.PARAMETER Seconds
    How long to listen (default 25).
.PARAMETER ProxyPort
    Local Clash mixed port (default 7897).
.PARAMETER Level
    Log level to read: info (connection lines), warning (dial / handshake errors), error.
.PARAMETER All
    Also show connections of other processes. By default only lines mentioning the requested hosts are shown.
.PARAMETER RawText
    Print the raw log text instead of the parsed output.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File watch-routing.ps1 -Hosts claude.ai,chatgpt.com,www.google.com
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File watch-routing.ps1 -Hosts claude.ai -Level warning
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Hosts,
    [ValidateRange(3,180)][int]$Seconds = 25,
    [int]$ProxyPort = 7897,
    [ValidateSet("info", "warning", "error")][string]$Level = "info",
    [switch]$All,
    [switch]$RawText
)

# When invoked with -File, a list argument arrives as one comma-separated string
$Hosts = @($Hosts | ForEach-Object { $_ -split "," } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

foreach ($h in $Hosts) {
    if ($h -notmatch '^(?:https?://)?[a-z0-9][a-z0-9.-]*(?::\d+)?(?:/[^\s]*)?$') { throw "Invalid host or URL" }
}
$base = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"
$runtime = Join-Path $base "clash-verge.yaml"
if (-not (Test-Path -LiteralPath $runtime)) { Write-Output "runtime config not found: $runtime"; exit 1 }
$runtimeText = Get-Content -LiteralPath $runtime -Raw -Encoding UTF8
$pipe = [regex]::Match($runtimeText, "(?m)^external-controller-pipe:\s*(.+?)\s*$").Groups[1].Value.Trim().Trim("'", '"')
$secret = [regex]::Match($runtimeText, "(?m)^secret:\s*(.+?)\s*$").Groups[1].Value.Trim().Trim("'", '"')
$pipeName = $pipe -replace "^\\\\\.\\pipe\\", ""

# The pipe name recorded in the config may differ from the one the core actually opened
$existing = [System.IO.Directory]::GetFiles("\\.\pipe\") | ForEach-Object { $_ -replace "^\\\\\.\\pipe\\", "" }
if ($existing -notcontains $pipeName) {
    $real = $existing | Where-Object { $_ -match "^verge-mihomo" } | Select-Object -First 1
    if ($real) { $pipeName = $real } else { Write-Output "no verge-mihomo pipe found (is the Clash core running?)"; exit 1 }
}

$job = Start-Job -ArgumentList $pipeName, $secret, ($Seconds + 3), $Level -ScriptBlock {
    param($pipeName, $secret, $readSeconds, $level)
    $client = New-Object System.IO.Pipes.NamedPipeClientStream(".", $pipeName, [System.IO.Pipes.PipeDirection]::InOut)
    $client.Connect(8000)
    $req = "GET /logs?level=$level HTTP/1.1`r`nHost: mihomo`r`nAuthorization: Bearer $secret`r`nConnection: close`r`n`r`n"
    $bytes = [Text.Encoding]::ASCII.GetBytes($req)
    $client.Write($bytes, 0, $bytes.Length)
    $client.Flush()
    $buf = New-Object byte[] 65536
    $sb = New-Object Text.StringBuilder
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $pending = $client.ReadAsync($buf, 0, $buf.Length)
        $decoder = [Text.Encoding]::UTF8.GetDecoder()
        $chars = New-Object char[] 65538
        while ($sw.Elapsed.TotalSeconds -lt $readSeconds -and $sb.Length -lt 4194304) {
            # Never issue a second read while the previous one is still pending.
            if (-not $pending.Wait(500)) { continue }
            if ($pending.Result -le 0) { break }
            $count = $decoder.GetChars($buf, 0, $pending.Result, $chars, 0)
            [void]$sb.Append($chars, 0, $count)
            $pending = $client.ReadAsync($buf, 0, $buf.Length)
        }
    } finally { $client.Dispose() }
    $sb.ToString()
}

Start-Sleep -Seconds 2
foreach ($h in $Hosts) {
    $url = if ($h -match "^https?://") { $h } else { "https://$h/" }
    $res = & curl.exe -q -s --noproxy localhost -m 12 --proxy "http://127.0.0.1:$ProxyPort" -o NUL -w "%{http_code} %{time_total}s" -- $url 2>&1
    Write-Output ("REQ  {0,-44} -> {1} (curl exit {2})" -f ($h -replace "^(https?://)?([^/]+).*",'$2'), (($res | Out-String).Trim()), $LASTEXITCODE)
    Start-Sleep -Milliseconds 800
}
Start-Sleep -Seconds 3
$out = Receive-Job $job -Wait
Remove-Job $job -Force
$text = ($out | Out-String)
if ($RawText) { Write-Output $text; exit 0 }
$wanted = @($Hosts | ForEach-Object { ($_ -replace "^https?://", "") -replace "/.*$", "" })

# warning / error level: print each log line once, limited to lines that mention a requested host
if ($Level -ne "info") {
    $records = [regex]::Matches($text, '\{"type":"(?:warning|error)","payload":".*?"\}')
    $printed = @{}
    foreach ($m in $records) {
        try { $o = $m.Value | ConvertFrom-Json } catch { continue }
        $payload = [string]$o.payload
        $mentioned = @($wanted | Where-Object { $payload -like ("*" + $_ + "*") })
        if (-not $All -and $mentioned.Count -eq 0) { continue }
        if ($printed.ContainsKey($payload)) { continue }
        $printed[$payload] = $true
        Write-Output ("LOG  " + $payload)
    }
    if ($printed.Count -eq 0) { Write-Output "no $($Level)-level log lines mentioning the requested hosts were captured (raw length $($text.Length))" }
    exit 0
}

$records = [regex]::Matches($text, '\{"type":"info","payload":".*?"\}')
$seen = @{}
foreach ($m in $records) {
    try { $o = $m.Value | ConvertFrom-Json } catch { continue }
    $payload = $o.payload
    if ($payload -notmatch '\[TCP\]\s+(.+?)\s+-->\s+(\S+?):\d+\s+match\s+(.+?)\s+using\s+(.+)$') { continue }
    $source = $Matches[1]; $hostName = $Matches[2]; $rule = $Matches[3]; $using = $Matches[4]
    $proc = if ($source -match '\(([^()]*)\)') { $Matches[1] } else { 'unknown' }
    if ($hostName -match "^\d+\.\d+\.\d+\.\d+$") { $hostName = "IP " + $hostName }
    $key = $proc + "|" + $hostName
    if (-not $All -and ($wanted -notcontains $hostName)) { continue }
    if ($seen.ContainsKey($key)) { continue }
    $seen[$key] = $true
    Write-Output ("{0} | {1} | rule: {2} | exit: {3}" -f $hostName, $proc, $rule, $using)
}
Write-Output ""
$captured = @($seen.Keys | ForEach-Object { ($_ -split "\|", 2)[1] })
$missing = @($wanted | Where-Object { $captured -notcontains $_ })
if ($seen.Count -eq 0) { Write-Output "no connection log lines for the requested hosts were captured (raw length $($text.Length))" }
if ($missing.Count -gt 0) { Write-Output ("not captured (log lines are dropped at random; this is NOT a routing result): " + ($missing -join ", ")) }
