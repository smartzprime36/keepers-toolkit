# task-mesh.ps1 -- mesh-witness-001 task. READ-ONLY. Contract: takes -OutPath,
# writes only there, exits 0. Reads the laptop's own Syncthing REST API
# (127.0.0.1:8384, apikey from the laptop's own Syncthing config.xml) and
# records connections + smartzhub folder status as JSON. ASCII only.
param([Parameter(Mandatory=$true)][string]$OutPath)
$ErrorActionPreference = "Continue"
$lines = @()
$lines += "# mesh-witness-001 -- laptop-side Syncthing witness"
$lines += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$lines += "time_utc=$((Get-Date).ToUniversalTime().ToString('s'))Z"
$ok = $true
$key = $null
try {
    $cfgPath = Join-Path $env:LOCALAPPDATA "Syncthing\config.xml"
    if (-not (Test-Path $cfgPath)) { throw "config not found: $cfgPath" }
    [xml]$cfg = Get-Content $cfgPath -Raw
    $key = $cfg.configuration.gui.apikey
    if (-not $key) { throw "no apikey in config" }
    $lines += "config=$cfgPath apikey_found=true"
} catch {
    $ok = $false
    $lines += "config_error=$($_.Exception.Message)"
}
if ($key) {
    $hdr = @{ "X-API-Key" = $key }
    try {
        $conn = Invoke-RestMethod -Uri "http://127.0.0.1:8384/rest/system/connections" -Headers $hdr -TimeoutSec 30
        $lines += "--- /rest/system/connections ---"
        $lines += ($conn | ConvertTo-Json -Depth 10)
    } catch {
        $ok = $false
        $lines += "connections_error=$($_.Exception.Message)"
    }
    try {
        $st = Invoke-RestMethod -Uri "http://127.0.0.1:8384/rest/db/status?folder=smartzhub" -Headers $hdr -TimeoutSec 30
        $lines += "--- /rest/db/status?folder=smartzhub ---"
        $lines += ($st | ConvertTo-Json -Depth 10)
    } catch {
        $ok = $false
        $lines += "folder_status_error=$($_.Exception.Message)"
    }
}
if ($ok) { $lines += "MESH-WITNESS-OK" } else { $lines += "MESH-WITNESS-PARTIAL" }
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
