# task-wifi.ps1 -- wifi-state-001 task. READ-ONLY. Contract: takes -OutPath,
# writes only there, exits 0. Wi-Fi state: netsh interfaces + drivers,
# adapter + power management, last 20 WLAN-AutoConfig operational events.
# ASCII only.
param([Parameter(Mandatory=$true)][string]$OutPath)
$ErrorActionPreference = "Continue"
$lines = @()
$lines += "# wifi-state-001 -- laptop Wi-Fi state read"
$lines += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$lines += "time_utc=$((Get-Date).ToUniversalTime().ToString('s'))Z"
$ok = $true
try {
    $lines += "--- netsh wlan show interfaces ---"
    $lines += ((& netsh wlan show interfaces 2>&1) | Out-String)
} catch { $ok = $false; $lines += "netsh_interfaces_error=$($_.Exception.Message)" }
try {
    $lines += "--- netsh wlan show drivers ---"
    $lines += ((& netsh wlan show drivers 2>&1) | Out-String)
} catch { $ok = $false; $lines += "netsh_drivers_error=$($_.Exception.Message)" }
try {
    $lines += "--- Get-NetAdapter ---"
    foreach ($a in (Get-NetAdapter -ErrorAction Stop)) {
        $lines += "adapter name=$($a.Name) desc=$($a.InterfaceDescription) status=$($a.Status) linkspeed=$($a.LinkSpeed) mac=$($a.MacAddress)"
    }
    $wifi = Get-NetAdapter -ErrorAction Stop | Where-Object { $_.InterfaceDescription -match 'Wireless|Wi-Fi|802\.11|WLAN' -or $_.Name -match 'Wi-Fi|Wireless' }
    foreach ($w in $wifi) {
        $lines += "--- Get-NetAdapterPowerManagement: $($w.Name) ---"
        try {
            $pm = Get-NetAdapterPowerManagement -Name $w.Name -ErrorAction Stop
            $lines += ($pm | Format-List * | Out-String)
        } catch { $lines += "powermgmt_error=$($_.Exception.Message)" }
    }
    if (-not $wifi) { $lines += "wifi_adapter=none matched" }
} catch { $ok = $false; $lines += "adapter_error=$($_.Exception.Message)" }
try {
    $lines += "--- WLAN-AutoConfig/Operational last 20 events ---"
    $evs = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational' } -MaxEvents 20 -ErrorAction Stop
    foreach ($e in $evs) {
        $msg = ($e.Message -split "`r?`n")[0]
        $lines += "event $($e.TimeCreated.ToUniversalTime().ToString('s'))Z id=$($e.Id) $msg"
    }
} catch { $ok = $false; $lines += "event_error=$($_.Exception.Message)" }
if ($ok) { $lines += "WIFI-STATE-OK" } else { $lines += "WIFI-STATE-PARTIAL" }
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
