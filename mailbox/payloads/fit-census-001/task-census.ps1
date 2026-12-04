# task-census.ps1 -- fit-census-001 task. READ-ONLY. Contract: takes -OutPath,
# writes only there, exits 0. Process/commit census: machine commit totals,
# top 25 processes by private memory, full process list. ASCII only.
param([Parameter(Mandatory=$true)][string]$OutPath)
$ErrorActionPreference = "Continue"
$lines = @()
$lines += "# fit-census-001 -- process and commit census"
$lines += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$lines += "time_utc=$((Get-Date).ToUniversalTime().ToString('s'))Z"
$ok = $true
try {
    $cs = (Get-Counter '\Memory\Committed Bytes','\Memory\Commit Limit' -ErrorAction Stop).CounterSamples
    foreach ($s in $cs) {
        $lines += "counter $($s.Path) = $([int64]$s.CookedValue)"
    }
} catch {
    $lines += "counter_error=$($_.Exception.Message)"
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $lines += "os_total_virtual_kb=$($os.TotalVirtualMemorySize) os_free_virtual_kb=$($os.FreeVirtualMemory)"
        $lines += "os_total_physical_kb=$($os.TotalVisibleMemorySize) os_free_physical_kb=$($os.FreePhysicalMemory)"
    } catch {
        $ok = $false
        $lines += "os_error=$($_.Exception.Message)"
    }
}
try {
    $procs = @(Get-Process -ErrorAction Stop)
    $totWS = 0; $totPriv = 0
    foreach ($p in $procs) { $totWS += $p.WorkingSet64; $totPriv += $p.PrivateMemorySize64 }
    $lines += "process_count=$($procs.Count) sum_workingset=$totWS sum_private=$totPriv"
    $fmt = "{0,-28} {1,7} {2,14} {3,14} {4,10} {5}"
    $lines += "--- top 25 by PrivateMemorySize64 ---"
    $lines += ($fmt -f "name","pid","workingset","private","cpu_s","start")
    foreach ($p in ($procs | Sort-Object PrivateMemorySize64 -Descending | Select-Object -First 25)) {
        $st = ""; try { $st = $p.StartTime.ToUniversalTime().ToString('s') + "Z" } catch { $st = "n/a" }
        $cpu = ""; try { $cpu = [int]$p.CPU } catch { $cpu = "n/a" }
        $lines += ($fmt -f $p.ProcessName, $p.Id, $p.WorkingSet64, $p.PrivateMemorySize64, $cpu, $st)
    }
    $lines += "--- all processes by PrivateMemorySize64 desc ---"
    foreach ($p in ($procs | Sort-Object PrivateMemorySize64 -Descending)) {
        $st = ""; try { $st = $p.StartTime.ToUniversalTime().ToString('s') + "Z" } catch { $st = "n/a" }
        $cpu = ""; try { $cpu = [int]$p.CPU } catch { $cpu = "n/a" }
        $lines += ($fmt -f $p.ProcessName, $p.Id, $p.WorkingSet64, $p.PrivateMemorySize64, $cpu, $st)
    }
} catch {
    $ok = $false
    $lines += "process_error=$($_.Exception.Message)"
}
if ($ok) { $lines += "FIT-CENSUS-OK" } else { $lines += "FIT-CENSUS-PARTIAL" }
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
