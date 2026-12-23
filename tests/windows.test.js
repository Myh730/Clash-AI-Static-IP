"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");
const windows = { skip: process.platform !== "win32" };
function ps(command) {
  const script = Buffer.from(command, "utf16le").toString("base64");
  const result = spawnSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
    "-EncodedCommand", script], { cwd: path.join(__dirname, ".."), timeout: 15000, encoding: "utf8" });
  if (result.error) throw result.error;
  return result;
}

test("Windows PowerShell 5.1 parses every script without running it", windows, () => {
  const r = ps(String.raw`
    $ErrorActionPreference = 'Stop'
    $files = @(Get-ChildItem ./scripts -Recurse -Filter *.ps1)
    if ($files.Count -lt 8) { throw 'Missing scripts' }
    foreach ($file in $files) {
        $tokens = $null
        $problems = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$problems)
        if ($problems.Count) { throw "$($file.Name): $($problems[0].Message)" }
    }
  `);
  assert.equal(r.status, 0, r.stderr);
});

// Test doubles replace the network, port check and sleep for this PowerShell process only.
const scenarios = [
  ["stable", 0, "PASS:"], ["slow", 2, "WARN:"], ["wrong", 1, "FAIL:"],
  ["overlap", 2, "WARN:"], ["outage", 1, "FAIL:"], ["rotating", 2, "WARN:"],
];
for (const [scenario, status, message] of scenarios) {
  test("proxy verdict: " + scenario, windows, () => {
    const cmd = String.raw`
      $ErrorActionPreference = 'Stop'
      $case = 'SCENARIO'
      $global:n = 0
      function Get-NetTCPConnection { return $true }
      function Start-Sleep {}
      function curl.exe {
          if ($args -notcontains '--proxy' -or $args -notcontains '--noproxy' -or $args[0] -ne '-q') { throw "Proxy flags missing" }
          $global:n++
          $ip = '192.0.2.30'
          if ($case -eq 'wrong' -or ($case -eq 'rotating' -and $global:n -eq 2)) { $ip = '192.0.2.31' }
          if ($args[-1] -match 'www.cloudflare.com' -and $case -ne 'overlap') { $ip = '192.0.2.32' }
          $global:LASTEXITCODE = 0
          if ($case -eq 'outage') { $global:LASTEXITCODE = 28; return '000 12.0' }
          Write-Output "ip=$ip"
          if ($case -eq 'slow') { return '200 4.00' }
          return '200 1.25'
      }
      $params = @{ Rounds = 3 }
      if ($case -ne 'rotating') { $params.ExpectedIp = '192.0.2.30' }
      & ./scripts/proxy-qualify.ps1 @params
      exit $LASTEXITCODE
    `;
    const result = ps(cmd.replace("SCENARIO", scenario));
    assert.equal(result.status, status, result.stdout + result.stderr.slice(0, 400));
    assert.ok(result.stdout.includes(message), result.stdout);
    assert.doesNotMatch(result.stdout, /192\.0\.2\./);
  });
}
