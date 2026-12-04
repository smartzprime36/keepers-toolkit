# task-mesh.ps1 -- mesh-witness-002 task. READ-ONLY. Contract: takes -OutPath,
# writes only there, exits 0. Reads the laptop's own Syncthing REST API
# (127.0.0.1:8384, apikey from the laptop's own Syncthing config.xml) and
# records connections + smartzhub folder status as JSON. ASCII only.
# FIX vs 001: the laptop's Syncthing GUI has TLS on, so the plain http://
# read died with a trust error. This script reads the gui.tls flag from
# config.xml and picks the scheme; with TLS it disables cert validation
# for this loopback read only (PS 5.1 has no -SkipCertificateCheck).
# Falls back to the other scheme once if the first fails.
param([Parameter(Mandatory=$true)][string]$OutPath)
$ErrorActionPreference = "Continue"
$lines = @()
$lines += "# mesh-witness-002 -- laptop-side Syncthing witness"
$lines += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$lines += "time_utc=$((Get-Date).ToUniversalTime().ToString('s'))Z"
$ok = $true
$key = $null
$tls = $false
$addr = "127.0.0.1:8384"
try {
    $cfgPath = Join-Path $env:LOCALAPPDATA "Syncthing\config.xml"
    if (-not (Test-Path $cfgPath)) { throw "config not found: $cfgPath" }
    [xml]$cfg = Get-Content $cfgPath -Raw
    $key = $cfg.configuration.gui.apikey
    if (-not $key) { throw "no apikey in config" }
    $addr = $cfg.configuration.gui.address
    if (-not $addr) { $addr = "127.0.0.1:8384" }
    $tls = ($cfg.configuration.gui.tls -eq "true")
    $lines += "config=$cfgPath apikey_found=true gui_tls=$tls gui_address=$addr"
} catch {
    $ok = $false
    $lines += "config_error=$($_.Exception.Message)"
}
function Get-Api($Path, $Headers) {
    $schemes = @()
    if ($script:tls) { $schemes = @("https", "http") } else { $schemes = @("http", "https") }
    foreach ($s in $schemes) {
        try {
            if ($s -eq "https") {
                [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
            }
            $r = Invoke-RestMethod -Uri "${s}://$script:addr$Path" -Headers $Headers -TimeoutSec 30
            return @{ ok = $true; scheme = $s; data = $r }
        } catch {
            $script:lastErr = $_.Exception.Message
        }
    }
    return @{ ok = $false; scheme = $null; data = $null }
}
if ($key) {
    $hdr = @{ "X-API-Key" = $key }
    $c = Get-Api "/rest/system/connections" $hdr
    if ($c.ok) {
        $lines += "scheme=$($c.scheme)"
        $lines += "--- /rest/system/connections ---"
        $lines += ($c.data | ConvertTo-Json -Depth 10)
    } else {
        $ok = $false
        $lines += "connections_error=$lastErr"
    }
    $s2 = Get-Api "/rest/db/status?folder=smartzhub" $hdr
    if ($s2.ok) {
        $lines += "--- /rest/db/status?folder=smartzhub ---"
        $lines += ($s2.data | ConvertTo-Json -Depth 10)
    } else {
        $ok = $false
        $lines += "folder_status_error=$lastErr"
    }
}
if ($ok) { $lines += "MESH-WITNESS-OK" } else { $lines += "MESH-WITNESS-PARTIAL" }
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
