# launch.ps1 -- detached-job entry the poller runs. Returns in seconds. ASCII only.
# Claude draft 1b, adapted: finds its own folder via $PSScriptRoot (our poller does not
# guarantee the working directory), jobs live under D:\offline-team\jobs\<job_id>.
# Note: processes created by Win32_Process.Create run in session 0. No GUI work, ever.
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$job  = Get-Content (Join-Path $here "job.json") -Raw | ConvertFrom-Json
if ($job.job_id -notmatch '^[A-Za-z0-9._-]{1,80}$') { Write-Output "LAUNCH REFUSED: bad job_id"; exit 2 }

$jobDir = Join-Path "D:\offline-team\jobs" $job.job_id
if (Test-Path (Join-Path $jobDir "started.json")) { Write-Output ("LAUNCH REFUSED: {0} already started" -f $job.job_id); exit 3 }
New-Item -ItemType Directory -Force -Path $jobDir | Out-Null
foreach ($f in "job.json","worker.ps1","bus-post.ps1",$job.work) { Copy-Item (Join-Path $here $f) $jobDir -Force }

$cmd = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}\worker.ps1" -JobDir "{0}"' -f $jobDir
$r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; CurrentDirectory = $jobDir }
if ($r.ReturnValue -ne 0) { Write-Output ("LAUNCH FAILED: Win32_Process.Create rc={0}" -f $r.ReturnValue); exit 4 }

@{ job_id = $job.job_id; worker_pid = $r.ProcessId; started_at = (Get-Date).ToUniversalTime().ToString("s") + "Z" } |
    ConvertTo-Json | Set-Content (Join-Path $jobDir "started.json") -Encoding ASCII
Write-Output ("LAUNCHED {0} worker_pid={1} dir={2} -- completion will post as MAILBOX-LOG {0}" -f $job.job_id, $r.ProcessId, $jobDir)
exit 0
