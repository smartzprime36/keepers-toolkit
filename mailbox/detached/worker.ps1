# worker.ps1 -- runs detached. Executes the work script with a timeout, then posts
# completion as MAILBOX-LOG and records done.json. ASCII only. (Claude draft 1b.)
param([Parameter(Mandatory=$true)][string]$JobDir)
$ErrorActionPreference = "Continue"
Set-Location $JobDir
. (Join-Path $JobDir "bus-post.ps1")
$job = Get-Content (Join-Path $JobDir "job.json") -Raw | ConvertFrom-Json
$out = Join-Path $JobDir "work.out.txt"
$err = Join-Path $JobDir "work.err.txt"
$t0 = Get-Date

$p = Start-Process -FilePath "powershell.exe" -PassThru -WindowStyle Hidden `
     -ArgumentList @("-NoProfile","-NonInteractive","-ExecutionPolicy","Bypass","-File",(Join-Path $JobDir $job.work)) `
     -RedirectStandardOutput $out -RedirectStandardError $err
$timedOut = -not $p.WaitForExit([int]$job.timeout_min * 60 * 1000)
if ($timedOut) { & taskkill.exe /T /F /PID $p.Id | Out-Null; $rc = "TIMEOUT" } else { $rc = $p.ExitCode }

$mins = [math]::Round(((Get-Date) - $t0).TotalMinutes, 1)
function Tail([string]$path, [int]$chars) {
    if (-not (Test-Path $path)) { return "" }
    $t = Get-Content $path -Raw
    if ($null -eq $t) { return "" }
    if ($t.Length -le $chars) { return $t } else { return $t.Substring($t.Length - $chars) }
}
$status = if ($rc -eq 0) { "DONE" } else { "FAILED" }
$report = "JOB {0} {1} rc={2} minutes={3}`nlogs: {4}`n--- stdout tail ---`n{5}`n--- stderr tail ---`n{6}" -f `
          $job.job_id, $status, $rc, $mins, $JobDir, (Tail $out 12000), (Tail $err 4000)

$posted = Send-MailboxLog $job.job_id $report
@{ job_id = $job.job_id; status = $status; rc = "$rc"; minutes = $mins; posted = $posted } |
    ConvertTo-Json | Set-Content (Join-Path $JobDir "done.json") -Encoding ASCII
