# mailbox-poller-v2.ps1 -- the laptop end of the mailbox road, with the cursor guard.
# Hub, Nov 28, 2026. ASCII only. Runs once per scheduled-task trigger, then exits.
# v2 changes vs v1 (Claude draft 1a, adapted to the real road; Smartz ruling Nov 28):
# - First-run / bad-cursor init finds the TRUE max broadcast id by binary search over the
#   existing bus_broadcasts read (~2 x log2(max) calls, once), never the oldest post, never 0.
# - A floor is stored at init (D:\mailbox\cursor-floor.txt): no post at or below the floor
#   ever runs as a job. An existing cursor with no floor adopts floor = cursor (upgrade path).
# - Backlog guard: if the cursor falls more than 200 behind the true max, it fast-forwards
#   and runs nothing that poll.
# - NO stale-job age refusal (Smartz ruled Nov 28: the floor guard alone).
#
# Discipline (unchanged from v1):
# - Jobs arrive ONLY as team-bus broadcasts from zoran-mini with subject "MAILBOX-JOB <id>".
# - A job body is a JSON manifest: { job_id, entry, files: [{name, url, sha256}], args: [] }
# - Every payload file is downloaded from its URL and SHA-256 verified BEFORE anything runs.
#   A hash mismatch = the job does not run; a HASH-FAIL log goes back.
# - The entry script runs with output captured; the log returns to zoran-mini on the bus
#   as MAILBOX-LOG posts (chunked at 3900 chars, at most 4 parts).
# - Config: D:\mailbox\mailbox-config.json { supabase_url, anon_key, agent_token }
#   (the laptop's own bus identity -- BusPoller's values. Never leaves the box.)
# - Cursor: D:\mailbox\cursor.txt (last broadcast id seen).
# Guest-tier note: for a guest token, bus_broadcasts returns nothing, so direct messages
# via bus_claim are needed (see PR #4, https://github.com/smartzprime36/keepers-toolkit/pull/4).
$ErrorActionPreference = "Continue"
$root = "D:\mailbox"
New-Item -ItemType Directory -Force -Path $root | Out-Null
$lock = Join-Path $root "poller.lock"
if (Test-Path $lock) {
    $age = (Get-Date) - (Get-Item $lock).LastWriteTime
    if ($age.TotalMinutes -lt 30) { exit 0 }
}
Set-Content -Path $lock -Value (Get-Date -Format o) -Encoding ASCII

try {
    $cfg = Get-Content (Join-Path $root "mailbox-config.json") -Raw | ConvertFrom-Json
    $base = $cfg.supabase_url.TrimEnd("/")
    $headers = @{ "apikey" = $cfg.anon_key; "Authorization" = "Bearer $($cfg.anon_key)"; "Content-Type" = "application/json" }

    function Rpc($fn, $obj) {
        $json = $obj | ConvertTo-Json -Depth 6 -Compress
        return Invoke-RestMethod -Method Post -Uri "$base/rest/v1/rpc/$fn" -Headers $headers -Body $json -TimeoutSec 60
    }
    function PostLog($jobId, $text) {
        if (-not $text) { $text = "(empty log)" }
        if ($text.Length -gt 15600) { $text = $text.Substring(0, 7600) + "`n... [middle elided by poller] ...`n" + $text.Substring($text.Length - 7600) }
        $chunks = @()
        for ($i = 0; $i -lt $text.Length; $i += 3900) { $chunks += $text.Substring($i, [math]::Min(3900, $text.Length - $i)) }
        if ($chunks.Count -eq 0) { $chunks = @("(empty log)") }
        for ($i = 0; $i -lt $chunks.Count; $i++) {
            # guest agents may only post task/fyi
            Rpc "bus_post" @{ agent_token = $cfg.agent_token; recipient = "zoran-mini"; kind = "fyi";
                              subject = "MAILBOX-LOG $jobId part $($i + 1)/$($chunks.Count)"; body = $chunks[$i] } | Out-Null
        }
    }
    # Cursor guard (v2). BusHasAfter(x) is true exactly when x < max visible id:
    # bus_broadcasts returns posts ascending after since_id (v1's init bug proved the order).
    function BusHasAfter([long]$x) {
        $r = Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $x; n = 1 }
        return (@($r).Count -gt 0)
    }
    function FindBusMaxId {
        if (-not (BusHasAfter 0)) { return [long]0 }
        $lo = [long]0; $hi = [long]1024
        while (BusHasAfter $hi) {
            $lo = $hi; $hi = $hi * 2
            if ($hi -gt 1000000000000) { throw "FindBusMaxId: probe runaway" }
        }
        while (($hi - $lo) -gt 1) {
            $mid = [long][math]::Floor(($lo + $hi) / 2)
            if (BusHasAfter $mid) { $lo = $mid } else { $hi = $mid }
        }
        return $hi
    }

    $cursorFile = Join-Path $root "cursor.txt"
    $floorFile  = Join-Path $root "cursor-floor.txt"
    $cursor = $null; $floor = $null
    if (Test-Path $cursorFile) {
        try { $cursor = [long](Get-Content $cursorFile -Raw).Trim() } catch { $cursor = $null }
        if ($null -ne $cursor -and $cursor -lt 1) { $cursor = $null }
    }
    if (Test-Path $floorFile) {
        try { $floor = [long](Get-Content $floorFile -Raw).Trim() } catch { $floor = $null }
    }
    if ($null -eq $cursor) {
        # Missing or bad cursor: NEVER fall back to 0. Init to the true max; run nothing.
        $maxId = FindBusMaxId
        Set-Content -Path $cursorFile -Value $maxId -Encoding ASCII
        Set-Content -Path $floorFile -Value $maxId -Encoding ASCII
        PostLog "cursor-guard" "CURSOR INIT to max id $maxId (fresh install or bad cursor). Floor set to $maxId. No jobs run this poll."
        exit 0
    }
    if ($null -eq $floor) {
        # Existing cursor, no floor yet (the v1 -> v2 upgrade path): floor = current cursor.
        $floor = $cursor
        Set-Content -Path $floorFile -Value $floor -Encoding ASCII
        PostLog "cursor-guard" "CURSOR FLOOR adopted at $floor (existing cursor, first v2 run). Nothing at or below it will ever run."
    }
    # Backlog guard: never page through history.
    $maxNow = FindBusMaxId
    if (($maxNow - $cursor) -gt 200) {
        PostLog "cursor-guard" "CURSOR FAST-FORWARD from $cursor to $maxNow (backlog $($maxNow - $cursor) > 200). Skipped posts never run."
        Set-Content -Path $cursorFile -Value $maxNow -Encoding ASCII
        exit 0
    }

    $rows = Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $cursor; n = 30 }
    foreach ($row in @($rows)) {
        if ($row.id -gt $cursor) { $cursor = $row.id }
        if ($row.sender -ne "zoran-mini") { continue }
        if ($row.subject -notmatch "^MAILBOX-JOB ") { continue }
        if ([long]$row.id -le $floor) { continue }
        $job = $null
        try { $job = $row.body | ConvertFrom-Json } catch {}
        if (-not $job -or -not $job.job_id -or -not $job.entry) { PostLog "bad-manifest-$($row.id)" "Job post $($row.id) did not parse as a manifest."; continue }
        $jobDir = Join-Path $root ("jobs\" + $job.job_id)
        New-Item -ItemType Directory -Force -Path $jobDir | Out-Null
        $fail = $null
        foreach ($f in @($job.files)) {
            $dest = Join-Path $jobDir $f.name
            try { Invoke-WebRequest -UseBasicParsing -Uri $f.url -OutFile $dest -TimeoutSec 300 }
            catch { $fail = "download failed: $($f.name)"; break }
            $h = (Get-FileHash $dest -Algorithm SHA256).Hash.ToLower()
            if ($h -ne $f.sha256.ToLower()) { $fail = "HASH-FAIL $($f.name) expected $($f.sha256) got $h"; break }
        }
        if ($fail) { PostLog $job.job_id $fail; continue }
        $entryPath = Join-Path $jobDir $job.entry
        $argLine = (@($job.args) -join " ")
        $outFile = Join-Path $jobDir "run-output.txt"
        & powershell -NoProfile -ExecutionPolicy Bypass -File $entryPath $argLine *>&1 | Out-File -FilePath $outFile -Encoding utf8
        $logText = Get-Content $outFile -Raw
        if ($logText.Length -gt 15600) { $logText = $logText.Substring(0, 7600) + "`n... [middle elided by poller] ...`n" + $logText.Substring($logText.Length - 7600) }
        PostLog $job.job_id $logText
    }
    Set-Content -Path $cursorFile -Value $cursor -Encoding ASCII
} finally {
    Remove-Item $lock -ErrorAction SilentlyContinue
}
