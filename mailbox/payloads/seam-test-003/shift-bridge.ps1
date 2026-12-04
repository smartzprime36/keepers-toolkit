# shift-bridge.ps1 -- the claimed-job -> shift-runner seam bridge (Hub, Dec 4 2026). ASCII only.
# Runs as a NORMAL mailbox job entry (Forge's poller, unmodified): the poller has
# already downloaded + sha256-verified every file in this job folder, including
# shift-tasks.json. This bridge is the missing feeder the seam map proved absent:
#   D:\mailbox\jobs\<job_id>\shift-tasks.json  ->  D:\offline-team\inbox\<id>.task.json
# Journal-first: every state transition is appended to the on-box seam journal
# D:\offline-team\seam\seam-journal.jsonl BEFORE the next step, so the handoff can
# never half-happen silently. Writes are atomic (.tmp -> rename) and read-back
# verified by sha256. Idempotent: a task id that already has an outbox result, a
# work copy, or an identical inbox file is journaled SKIP_DUP and never rewritten;
# a DIFFERENT inbox file for the same id is a loud FAIL, never an overwrite.
# Fences: local files only, D:\offline-team only. No network, no sends, no signing.
$ErrorActionPreference = "Continue"
$enc = New-Object System.Text.UTF8Encoding($false)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$SeamDir = "D:\offline-team\seam"
$Journal = Join-Path $SeamDir "seam-journal.jsonl"
$Inbox = "D:\offline-team\inbox"
$Work = "D:\offline-team\work"
$Outbox = "D:\offline-team\outbox"
New-Item -ItemType Directory -Force -Path $SeamDir, $Inbox | Out-Null

function Journal($obj) {
    $obj.time = (Get-Date -Format o)
    $obj.host = $env:COMPUTERNAME
    [IO.File]::AppendAllText($Journal, (($obj | ConvertTo-Json -Compress -Depth 6) + "`n"), $enc)
}
function ShaOf($path) { (Get-FileHash $path -Algorithm SHA256).Hash.ToLower() }

$tasksPath = Join-Path $here "shift-tasks.json"
if (-not (Test-Path $tasksPath)) {
    Journal ([ordered]@{ event = "BRIDGE_FAIL"; job_dir = $here; reason = "shift-tasks.json missing" })
    Write-Output "SEAM-BRIDGE FAIL shift-tasks.json missing in $here"
    exit 1
}
$doc = $null
try { $doc = [IO.File]::ReadAllText($tasksPath) | ConvertFrom-Json } catch {}
if (-not $doc -or -not $doc.job_id -or -not $doc.tasks) {
    Journal ([ordered]@{ event = "BRIDGE_FAIL"; job_dir = $here; reason = "shift-tasks.json did not parse" })
    Write-Output "SEAM-BRIDGE FAIL shift-tasks.json did not parse"
    exit 1
}
$jobId = [string]$doc.job_id
Journal ([ordered]@{ event = "BRIDGE_START"; job_id = $jobId; tasks = @($doc.tasks).Count; tasks_sha256 = (ShaOf $tasksPath) })
$ok = 0; $fail = 0
foreach ($t in @($doc.tasks)) {
    $id = [string]$t.id
    if (-not $id -or $id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
        Journal ([ordered]@{ event = "TASK_FAIL"; job_id = $jobId; task_id = $id; reason = "bad task id" }); $fail++; continue
    }
    # Journal the claim of this task BEFORE any inbox write (journal-first).
    Journal ([ordered]@{ event = "TASK_RECEIVED"; job_id = $jobId; task_id = $id; kind = [string]$t.kind })
    $dest = Join-Path $Inbox "$id.task.json"
    $body = $t | ConvertTo-Json -Depth 6
    $tmpBody = Join-Path $SeamDir "$id.body.json"
    [IO.File]::WriteAllText($tmpBody, $body, $enc)
    $want = ShaOf $tmpBody
    $already = $false
    if ((Test-Path (Join-Path $Outbox "$id.result.json")) -or (Test-Path (Join-Path $Work "$id.task.json"))) { $already = $true }
    if (Test-Path $dest) {
        if ((ShaOf $dest) -eq $want) { $already = $true }
        else {
            Journal ([ordered]@{ event = "TASK_FAIL"; job_id = $jobId; task_id = $id; reason = "inbox file exists with different content; refusing overwrite" })
            Write-Output "SEAM-BRIDGE FAIL $id inbox conflict"; $fail++; continue
        }
    }
    if ($already) {
        Journal ([ordered]@{ event = "TASK_SKIP_DUP"; job_id = $jobId; task_id = $id; sha256 = $want })
        Write-Output "SEAM-BRIDGE SKIP_DUP $id"; $ok++; continue
    }
    $tmp = Join-Path $Inbox "$id.task.json.tmp"
    Copy-Item $tmpBody $tmp -Force
    Move-Item $tmp $dest -Force
    # Read-back verification: the file the runner will read must hash to the task we journaled.
    if ((Test-Path $dest) -and ((ShaOf $dest) -eq $want)) {
        Journal ([ordered]@{ event = "TASK_INBOX_VERIFIED"; job_id = $jobId; task_id = $id; sha256 = $want; path = $dest })
        Write-Output "SEAM-BRIDGE INBOX_VERIFIED $id sha256=$want"
        $ok++
    } else {
        Journal ([ordered]@{ event = "TASK_FAIL"; job_id = $jobId; task_id = $id; reason = "read-back hash mismatch after inbox write" })
        Write-Output "SEAM-BRIDGE FAIL $id read-back mismatch"; $fail++
    }
}
Journal ([ordered]@{ event = "BRIDGE_DONE"; job_id = $jobId; ok = $ok; failed = $fail })
Write-Output "SEAM-BRIDGE DONE job=$jobId ok=$ok failed=$fail journal=$Journal"
if ($fail -gt 0) { exit 1 }
exit 0
