# mission-runner.ps1 -- stateless one-cycle mission runner. ASCII only.
# Mission mode v2 (Claude draft 4, adopted as drafted; Smartz ruled BUILD NOW, Nov 28 2026).
# Reads mission.json from its own folder, runs that cycle's tasks sequentially, emits
# exactly one result block between ===MISSION-RESULT-BEGIN/END=== markers. Hub-side
# chaining: the box never posts the next cycle; the hub reads the block and decides.
# Short cycles: the poller runs this directly and posts its stdout.
# Long cycles: wrap in the detached template (job.json work = mission-runner.ps1);
# the worker posts the same block. One runner, two shapes.
# Task contract: each task script takes -OutPath (plus its own args), writes only
# there, exits 0 on success. Non-PowerShell work rides a 3-line PowerShell shim.
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$AllowedRoot = "D:\offline-team\missions\"
$t0 = Get-Date

function Result($obj) {
    Write-Output "===MISSION-RESULT-BEGIN==="
    Write-Output ($obj | ConvertTo-Json -Depth 6)
    Write-Output "===MISSION-RESULT-END==="
}
function Tail([string]$p, [int]$n) {
    if (-not (Test-Path $p)) { return "" }
    $t = Get-Content $p -Raw; if ($null -eq $t) { return "" }
    if ($t.Length -le $n) { $t } else { $t.Substring($t.Length - $n) }
}

# ---- validate manifest (immediate-stop class) ----
$mPath = Join-Path $here "mission.json"
$mSha  = (Get-FileHash $mPath -Algorithm SHA256).Hash
$m = Get-Content $mPath -Raw | ConvertFrom-Json
$bad = @()
if ($m.schema -ne "mission/2") { $bad += "schema" }
if (-not ($m.output_root.TrimEnd("\") + "\").StartsWith($AllowedRoot, [StringComparison]::OrdinalIgnoreCase)) { $bad += "output_root outside allowed root" }
foreach ($t in $m.tasks) {
    if ($t.output -match "\.\." -or [System.IO.Path]::IsPathRooted($t.output)) { $bad += "task $($t.task_id) output path" }
    if (-not (Test-Path (Join-Path $here $t.script))) { $bad += "task $($t.task_id) script missing" }
}
if ($bad.Count -gt 0) {
    Result ([ordered]@{ mission_id=$m.mission_id; cycle_index=$m.cycle_index; job_id=$m.job_id; manifest_sha256=$mSha
                         status="REJECTED"; recommend="HOLD"; reasons=$bad })
    exit 2
}

# ---- idempotency: a cycle runs once ----
$cycDir = Join-Path $m.output_root ("cycle-{0}" -f $m.cycle_index)
New-Item -ItemType Directory -Force -Path $cycDir | Out-Null
$doneMark = Join-Path $cycDir "cycle.done.json"
if (Test-Path $doneMark) {
    Write-Output "===MISSION-RESULT-BEGIN==="; Get-Content $doneMark -Raw; Write-Output "===MISSION-RESULT-END==="
    exit 0     # re-post of a finished cycle returns the original result, runs nothing
}

# ---- run tasks sequentially, silent (log files only) ----
$results = @()
foreach ($t in $m.tasks) {
    $outPath = Join-Path $m.output_root $t.output
    New-Item -ItemType Directory -Force -Path (Split-Path $outPath -Parent) | Out-Null
    $log = Join-Path $cycDir ("{0}.log" -f $t.task_id); $elog = Join-Path $cycDir ("{0}.err" -f $t.task_id)
    $argList = @("-NoProfile","-NonInteractive","-ExecutionPolicy","Bypass","-File",(Join-Path $here $t.script),"-OutPath",$outPath) + @($t.args)
    $s = Get-Date
    $exitUnreadable = $false
    try {
        $p = Start-Process powershell.exe -ArgumentList $argList -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $elog
        if (-not $p.WaitForExit([int]$t.timeout_s * 1000)) { & taskkill.exe /T /F /PID $p.Id | Out-Null; $st = "TIMEOUT"; $rc = $null }
        else {
            # Runner v3 verdict fix (Dec 3, 2026): on this box, ExitCode read
            # straight after WaitForExit(ms) came back null on BOTH c1 and c2
            # even though the tasks completed and wrote correct output -- the
            # old code marked them FAIL, a false verdict. Two cures: flush the
            # async stream handlers with a no-arg WaitForExit() before reading
            # ExitCode; and when the exit code is STILL unreadable, let the
            # output file govern -- it must exist, be non-empty, and have been
            # written during THIS task's run window (a stale file from an
            # earlier cycle can never pass). exit_unreadable=true is recorded
            # so the record shows which witness carried the verdict.
            try { $p.WaitForExit() } catch { }
            try { $p.Refresh(); $rc = $p.ExitCode } catch { $rc = $null }
            if ($rc -eq 0 -and (Test-Path $outPath)) { $st = "OK" }
            elseif ($rc -eq 0) { $st = "FAIL-NO-OUTPUT" }
            elseif ($null -eq $rc -and (Test-Path $outPath) -and (Get-Item $outPath).Length -gt 0 -and (Get-Item $outPath).LastWriteTime -ge $s) { $st = "OK"; $exitUnreadable = $true }
            else { $st = "FAIL" }
        }
    } catch { $st = "FAIL-LAUNCH"; $rc = $null; Add-Content $elog $_.Exception.Message }
    $r = [ordered]@{ task_id=$t.task_id; status=$st; exit=$rc; seconds=[int]((Get-Date)-$s).TotalSeconds; output=$outPath }
    if ($exitUnreadable) { $r.exit_unreadable = $true }
    if ($st -eq "OK") { $r.output_sha256 = (Get-FileHash $outPath -Algorithm SHA256).Hash; $r.output_bytes = (Get-Item $outPath).Length }
    else { $r.stderr_tail = Tail $elog 1500; $r.stdout_tail = Tail $log 500 }
    $results += $r
}

$fails = @($results | Where-Object { $_.status -ne "OK" }).Count
$res = [ordered]@{
    schema="mission-result/2"; mission_id=$m.mission_id; cycle_index=$m.cycle_index; cycle_count=$m.cycle_count
    job_id=$m.job_id; manifest_sha256=$mSha; started=$t0.ToUniversalTime().ToString("s")+"Z"
    ended=(Get-Date).ToUniversalTime().ToString("s")+"Z"; tasks_total=$results.Count; tasks_ok=$results.Count-$fails
    tasks_failed=$fails; recommend=$(if ($fails -le [int]$m.policy.max_failures) { "ADVANCE" } else { "HOLD" })
    last_cycle=([int]$m.cycle_index -ge [int]$m.cycle_count); log_dir=$cycDir; tasks=$results }
($res | ConvertTo-Json -Depth 6) | Set-Content $doneMark -Encoding ASCII
Result $res
exit 0
