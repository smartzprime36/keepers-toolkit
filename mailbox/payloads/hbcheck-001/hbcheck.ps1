$out = @()
if (Test-Path D:\mailbox\heartbeat-last.log) { $out += "HB-LOG: " + ((Get-Content D:\mailbox\heartbeat-last.log -Raw) -replace "`r?`n"," | ") } else { $out += "HB-LOG: ABSENT" }
$i = Get-ScheduledTaskInfo -TaskName LaptopHeartbeat -ErrorAction SilentlyContinue
if ($i) { $out += "HB-TASK: last=" + $i.LastRunTime + " result=" + $i.LastTaskResult + " next=" + $i.NextRunTime }
$p = Get-Process llama-server -ErrorAction SilentlyContinue
if ($p) { $out += "BRAIN-PROC: pid=" + $p.Id } else { $out += "BRAIN-PROC: none" }
try { $out += "BRAIN-HEALTH: " + (Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://127.0.0.1:18083/health).StatusCode } catch { $out += "BRAIN-HEALTH: FAIL" }
Get-Process | Where-Object { $_.ProcessName -match 'install-main|Hermes|WinStore|Store' } | ForEach-Object { $out += "PROC: " + $_.ProcessName + " pid=" + $_.Id }
$os = Get-CimInstance Win32_OperatingSystem
$out += "FREE-RAM-MB: " + [int]($os.FreePhysicalMemory/1024)
$out += "HBCHECK-OK"
$out -join "`n"
