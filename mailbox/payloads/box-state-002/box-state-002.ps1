$out = @()
$out += "BOX-STATE-002 BEGIN " + (Get-Date -Format o)

# --- Drive I: survey (Smartz direction, Nov 30) ---
if (Test-Path I:\) {
  $ld = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='I:'" -ErrorAction SilentlyContinue
  if ($ld) { $out += "I-TYPE: drivetype=" + $ld.DriveType + " sizeGB=" + [math]::Round($ld.Size/1GB,2) + " freeGB=" + [math]::Round($ld.FreeSpace/1GB,2) + " fs=" + $ld.FileSystem + " label=" + $ld.VolumeName }
  $out += "I-ROOT:"
  Get-ChildItem I:\ -ErrorAction SilentlyContinue | ForEach-Object { $out += "  I-ITEM: " + $_.Name }
  try { $bde = (manage-bde -status I: 2>&1 | Select-String -Pattern "Conversion Status|Percentage Encrypted|Protection Status") -join " ; "; $out += "I-BDE: " + $bde } catch { $out += "I-BDE: ERROR " + $_.Exception.Message }
  if (Test-Path I:\models) { $out += "I-MODELS:"; Get-ChildItem I:\models -ErrorAction SilentlyContinue | ForEach-Object { $out += "  MODEL: " + $_.Name } } else { $out += "I-MODELS: ABSENT" }
  if (Test-Path I:\offline-team) { $out += "I-OFFLINE-TEAM:"; Get-ChildItem I:\offline-team -ErrorAction SilentlyContinue | ForEach-Object { $out += "  OT: " + $_.Name } } else { $out += "I-OFFLINE-TEAM: ABSENT" }
  $out += "I-PAGEFILE: " + (Test-Path I:\pagefile.sys)
} else { $out += "I-DRIVE: ABSENT" }

# --- Pagefile state (primary reads, no changes) ---
try { $pf = Get-ItemPropertyValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" -Name PagingFiles -ErrorAction Stop; $out += "PF-REGISTRY: " + ($pf -join " | ") } catch { $out += "PF-REGISTRY: ERROR " + $_.Exception.Message }
Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue | ForEach-Object { $out += "PF-USAGE: " + $_.Name + " allocMB=" + $_.AllocatedBaseSize + " currentMB=" + $_.CurrentUsage + " peakMB=" + $_.PeakUsage }
Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue | ForEach-Object { $out += "PF-SETTING: " + $_.Name + " initMB=" + $_.InitialSize + " maxMB=" + $_.MaximumSize }
try { $bdeD = (manage-bde -status D: 2>&1 | Select-String -Pattern "Conversion Status|Percentage Encrypted|Protection Status") -join " ; "; $out += "D-BDE: " + $bdeD } catch { $out += "D-BDE: ERROR " + $_.Exception.Message }
$out += "D-PAGEFILE: " + (Test-Path D:\pagefile.sys)

# --- Midnight pagefile fix-attempt logs ---
foreach ($dir in @("C:\SmartzHub\logs", "D:\hardening")) {
  if (Test-Path $dir) {
    Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 8 | ForEach-Object { $out += "LOGFILE: " + $_.FullName + " mtime=" + $_.LastWriteTime.ToString("o") + " bytes=" + $_.Length }
  } else { $out += "LOGDIR ABSENT: " + $dir }
}
$pfLog = Get-ChildItem "C:\SmartzHub\logs","D:\hardening" -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "pagefile" } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($pfLog) { $out += "PF-FIX-LOG " + $pfLog.FullName + ":"; (Get-Content $pfLog.FullName -Tail 30 -ErrorAction SilentlyContinue) | ForEach-Object { $out += "  " + $_ } } else { $out += "PF-FIX-LOG: NONE FOUND" }

# --- Mailbox poller + brain ---
$t = Get-ScheduledTaskInfo -TaskName MailboxPoller -ErrorAction SilentlyContinue
if ($t) { $out += "POLLER-TASK: last=" + $t.LastRunTime + " result=" + $t.LastTaskResult + " next=" + $t.NextRunTime } else { $out += "POLLER-TASK: NOT FOUND" }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match "mailbox-poller" } | ForEach-Object { $out += "POLLER-PROC: pid=" + $_.ProcessId }
$p = Get-Process llama-server -ErrorAction SilentlyContinue
if ($p) { $out += "BRAIN-PROC: pid=" + $p.Id } else { $out += "BRAIN-PROC: none" }
try { $out += "BRAIN-HEALTH: " + (Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://127.0.0.1:18083/health).StatusCode } catch { $out += "BRAIN-HEALTH: FAIL" }
$os = Get-CimInstance Win32_OperatingSystem
$out += "COMMIT: limitMB=" + [int]($os.TotalVirtualMemorySize/1024) + " freeMB=" + [int]($os.FreeVirtualMemory/1024)
$out += "BOX-STATE-002 END"
$out -join "`n"
