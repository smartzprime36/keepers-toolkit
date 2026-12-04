# deploy-v17.ps1 -- Phase 2 deploy: replace I:\offline-team\shift-worker.ps1 (v1.6)
# with shift-worker-v1.7.ps1 staged in this job folder. ASCII only.
# Runs as a NORMAL mailbox job entry (Forge's poller, unmodified): the poller has
# already downloaded + sha256-verified every file in this job folder.
# Steps: hash incumbent -> back it up (never overwrite an existing backup) ->
# atomic swap (.tmp -> rename) -> read-back hash verify against the expected
# v1.7 sha256 -> write deploy record to the mission output path. On any
# post-swap hash mismatch: restore from backup, verify the restore, say so.
# State preservation: standing-jobs flags, inbox, and all config files are
# READ for the record only -- never written, moved, or flipped.
# Fences: local files only. No network sends, no signing, no brain restart.
$ErrorActionPreference = "Continue"
$enc = New-Object System.Text.UTF8Encoding($false)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

$JobId    = "deploy-runner-v17-001"
$Src      = Join-Path $here "shift-worker-v1.7.ps1"
$Target   = "I:\offline-team\shift-worker.ps1"
$Backup   = "I:\offline-team\shift-worker.v1.6.bak.ps1"
$Expected = "c471b3b47736b8527db2cf74b384e9d68167d34f18d063b13e39c1645ea30358"
$OutDir   = "D:\offline-team\missions\$JobId\c1"
$OutFile  = Join-Path $OutDir "deploy.out.txt"

$lines = New-Object System.Collections.Generic.List[string]
function Rec($s) { $lines.Add($s); Write-Output $s }
function ShaOf($p) { if (Test-Path $p) { (Get-FileHash $p -Algorithm SHA256).Hash.ToLower() } else { "<missing>" } }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Rec "DEPLOY $JobId at $(Get-Date -Format o) host=$env:COMPUTERNAME"
Rec "src=$Src"
Rec "target=$Target"
Rec "backup=$Backup"
Rec "expected_sha256=$Expected"

$status = "FAIL"
try {
    $srcHash = ShaOf $Src
    Rec "src_sha256=$srcHash"
    if ($srcHash -ne $Expected) { Rec "ABORT staged source hash != expected; target untouched"; throw "src hash" }

    $oldHash = ShaOf $Target
    $oldBytes = if (Test-Path $Target) { (Get-Item $Target).Length } else { 0 }
    Rec "old_sha256=$oldHash old_bytes=$oldBytes"

    if (Test-Path $Backup) {
        Rec "backup_action=kept-existing backup_sha256=$(ShaOf $Backup)"
    } else {
        Copy-Item $Target $Backup -Force -ErrorAction Stop
        Rec "backup_action=created backup_sha256=$(ShaOf $Backup)"
    }

    # state witnesses (read-only): the drill gate + inbox must stay exactly as found
    Rec "standing_jobs_on_exists=$(Test-Path 'D:\offline-team\standing-jobs.on')"
    Rec "standing_jobs_off_exists=$(Test-Path 'D:\offline-team\standing-jobs.off')"
    $inboxCount = @(Get-ChildItem 'D:\offline-team\inbox' -Filter '*.task.json' -ErrorAction SilentlyContinue).Count
    Rec "inbox_task_files=$inboxCount"

    # atomic swap with a couple of retries (a pass boundary could hold the file briefly)
    $tmp = "$Target.v17tmp"
    Copy-Item $Src $tmp -Force -ErrorAction Stop
    $swapped = $false
    for ($i = 0; $i -lt 3 -and -not $swapped; $i++) {
        try { Move-Item $tmp $Target -Force -ErrorAction Stop; $swapped = $true }
        catch { Start-Sleep -Seconds 5 }
    }
    if (-not $swapped) { Rec "SWAP FAILED (file locked?); target still incumbent"; throw "swap" }

    $newHash = ShaOf $Target
    $newBytes = (Get-Item $Target).Length
    Rec "new_sha256=$newHash new_bytes=$newBytes"
    $firstLine = (Get-Content $Target -TotalCount 1)
    Rec "deployed_first_line=$firstLine"

    if ($newHash -eq $Expected) {
        $status = "OK"
        Rec "verdict=DEPLOYED hash match"
    } else {
        Rec "verdict=HASH MISMATCH after swap -- restoring from backup"
        Copy-Item $Backup $Target -Force -ErrorAction Stop
        $restoredHash = ShaOf $Target
        Rec "restored_sha256=$restoredHash"
        if ($restoredHash -eq $oldHash) { Rec "verdict=RESTORED incumbent verified" } else { Rec "verdict=RESTORE HASH DIFFERS FROM OLD -- MANUAL CHECK" }
        $status = "RESTORED"
    }
} catch {
    Rec "error=$($_.Exception.Message)"
    if ($status -ne "RESTORED") { $status = "FAIL" }
}
Rec "status=$status"
[IO.File]::WriteAllText($OutFile, ($lines -join "`r`n") + "`r`n", $enc)
Write-Output "DEPLOY-RECORD written to $OutFile status=$status"
if ($status -eq "OK") { exit 0 } else { exit 1 }
