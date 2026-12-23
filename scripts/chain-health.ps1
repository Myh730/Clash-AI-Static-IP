# Read-only helper: list static-chain nodes and their last health-check result from the Clash core (named pipe API).# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File chain-health.ps1
$base = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev"
$runtime = Join-Path $base "clash-verge.yaml"
if (-not (Test-Path -LiteralPath $runtime)) { Write-Output "runtime config not found: $runtime"; exit 1 }
$runtimeText = Get-Content -LiteralPath $runtime -Raw -Encoding UTF8
$secret = [regex]::Match($runtimeText, "(?m)^secret:\s*(.+?)\s*$").Groups[1].Value.Trim().Trim("'", '"')
$pipeName = [System.IO.Directory]::GetFiles("\\.\pipe\") | ForEach-Object { $_ -replace "^\\\\\.\\pipe\\", "" } | Where-Object { $_ -match "^verge-mihomo" } | Select-Object -First 1
if (-not $pipeName) { Write-Output "no verge-mihomo pipe found (is the Clash core running?)"; exit 1 }

$client = New-Object System.IO.Pipes.NamedPipeClientStream(".", $pipeName, [System.IO.Pipes.PipeDirection]::InOut)
$client.Connect(8000)
$req = "GET /proxies HTTP/1.1`r`nHost: mihomo`r`nAuthorization: Bearer $secret`r`nConnection: close`r`n`r`n"
$bytes = [Text.Encoding]::UTF8.GetBytes($req)
$client.Write($bytes, 0, $bytes.Length)
$client.Flush()
$ms = New-Object IO.MemoryStream
$buf = New-Object byte[] 65536
while (($n = $client.Read($buf, 0, $buf.Length)) -gt 0) { $ms.Write($buf, 0, $n) }
$client.Close()
$text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
$body = $text.Substring($text.IndexOf("`r`n`r`n") + 4)
# chunked transfer encoding: strip chunk-size lines
$body = [regex]::Replace($body, "(?m)^[0-9a-fA-F]+\r?\n", "")
$json = $body | ConvertFrom-Json

$chainMark = [string][char]0xD83D + [char]0xDD17   # link emoji, written as UTF-16 escapes so this file stays ASCII
$chains = @($json.proxies.PSObject.Properties | Where-Object { $_.Name.StartsWith($chainMark) })
Write-Output ("static chains: " + $chains.Count)
foreach ($c in $chains) {
    $p = $c.Value
    $last = ""
    if ($p.history -and @($p.history).Count -gt 0) { $h = @($p.history)[-1]; $last = "delay " + $h.delay + " (" + $h.time + ")" }
    Write-Output ("  {0,-44} type {1,-8} alive {2,-5} {3}" -f $c.Name, $p.type, $p.alive, $last)
}
foreach ($g in @($json.proxies.PSObject.Properties | Where-Object { ($_.Name -match "\uD83D\uDD12") -or ($_.Name -match "\uD83D\uDE80") })) {
    Write-Output ("group {0}: now -> {1}" -f $g.Name, $g.Value.now)
}
