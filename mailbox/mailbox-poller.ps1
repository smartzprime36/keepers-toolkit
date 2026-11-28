# mailbox-poller.ps1 -- the laptop end of the mailbox road. BOTH-ROADS VARIANT (Forge).
# Jobs from zoran-mini are accepted as a DIRECT message to this laptop (bus_claim) OR as a broadcast
# (bus_broadcasts; empty while the laptop is a guest). Works whether the laptop is guest or core.
# Logs go to zoran-mini as kind fyi, <=3900 chars per part, <=6 parts per job (guest limits: 4000 chars, 10 posts/hour).
# A job is marked done / cursor advanced BEFORE it runs, and a job_id that already ran is skipped, so nothing runs twice.
# Hub, Nov 28, 2026. ASCII only. Runs once per scheduled-task trigger, then exits.
#
# Discipline:
# - Jobs arrive ONLY from sender zoran-mini (direct or broadcast) with subject "MAILBOX-JOB <id>".
# - A job body is a JSON manifest: { job_id, entry, files: [{name, url, sha256}], args: [] }
# - Every payload file is downloaded from its URL and SHA-256 verified BEFORE anything runs.
#   A hash mismatch = the job does not run; a HASH-FAIL log goes back.
# - The entry script runs with output captured; the log returns to zoran-mini on the bus
#   as MAILBOX-LOG posts (kind fyi, chunked at 3900 chars).
# - Config: D:\mailbox\mailbox-config.json { supabase_url, anon_key, agent_token }
#   (the laptop's own bus identity -- BusPoller's values. Never leaves the box.)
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
        $chunks = @()
        for ($i = 0; $i -lt $text.Length; $i += 3900) { $chunks += $text.Substring($i, [math]::Min(3900, $text.Length - $i)) }
        if ($chunks.Count -eq 0) { $chunks = @("(empty log)") }
        for ($i = 0; $i -lt $chunks.Count; $i++) {
            Rpc "bus_post" @{ agent_token = $cfg.agent_token; recipient = "zoran-mini"; kind = "fyi";
                              subject = "MAILBOX-LOG $jobId part $($i + 1)/$($chunks.Count)"; body = $chunks[$i] } | Out-Null
        }
    }

    # Road A: direct messages to this laptop (works for guest and core).
    $rows = @(Rpc "bus_claim" @{ agent_token = $cfg.agent_token; n = 5 })
    # Road B: broadcasts (only returns rows if this identity is core; empty for a guest).
    $cursorFile = Join-Path $root "cursor.txt"
    if (-not (Test-Path $cursorFile)) {
        $maxId = 0   # first run: walk to the NEWEST broadcast so nothing old is replayed
        for ($p = 0; $p -lt 1000; $p++) {
            $page = @(Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $maxId; n = 30 })
            $before = $maxId
            foreach ($r in $page) { if ($r.id -gt $maxId) { $maxId = $r.id } }
            if ($page.Count -eq 0 -or $maxId -eq $before) { break }
        }
        Set-Content -Path $cursorFile -Value $maxId -Encoding ASCII
    } else {
        $cursor = [int64](Get-Content $cursorFile -Raw).Trim()
        $bc = @(Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $cursor; n = 30 })
        foreach ($r in $bc) { if ($r.id -gt $cursor) { $cursor = $r.id } }
        Set-Content -Path $cursorFile -Value $cursor -Encoding ASCII   # advance before running: at-most-once
        $rows += $bc
    }
    foreach ($row in @($rows)) {
        if ($row.sender -ne "zoran-mini") { continue }
        if ($row.subject -notmatch "^MAILBOX-JOB ") { continue }
        if ($row.recipient -ne "all") { Rpc "bus_ack" @{ agent_token = $cfg.agent_token; ids = @([int64]$row.id); new_status = "done" } | Out-Null }   # at-most-once
        $job = $null
        try { $job = $row.body | ConvertFrom-Json } catch {}
        if (-not $job -or -not $job.job_id -or -not $job.entry) { PostLog "bad-manifest-$($row.id)" "Job post $($row.id) did not parse as a manifest."; continue }
        # Forge hardening: shelf-only URLs, plain file names
        $shelf = "https://raw.githubusercontent.com/smartzprime36/keepers-toolkit/"
        $safe = '^[A-Za-z0-9][A-Za-z0-9._-]*$'
        $bad = $null
        if ($job.job_id -notmatch $safe -or $job.job_id -match '\.\.' -or $job.entry -notmatch $safe -or $job.entry -match '\.\.') { $bad = "REFUSED bad job_id or entry name" }
        foreach ($f in @($job.files)) {
            if ($f.name -notmatch $safe -or $f.name -match '\.\.') { $bad = "REFUSED bad file name: $($f.name)"; break }
            if (-not "$($f.url)".StartsWith($shelf)) { $bad = "REFUSED url not on shelf: $($f.name)"; break }
            if ("$($f.sha256)" -notmatch '^[0-9a-fA-F]{64}$') { $bad = "REFUSED no valid sha256: $($f.name)"; break }
        }
        if (-not (@($job.files) | Where-Object { $_.name -eq $job.entry })) { $bad = "REFUSED entry not among hashed files" }
        if ($bad) { PostLog "refused-$($row.id)" $bad; continue }
        $jobDir = Join-Path $root ("jobs\" + $job.job_id)
        if (Test-Path (Join-Path $jobDir "run-output.txt")) { continue }   # same job seen on both roads: run once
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
        if ($logText.Length -gt 21000) { $logText = $logText.Substring(0, 10500) + "`n... [middle elided by poller] ...`n" + $logText.Substring($logText.Length - 10000) }
        PostLog $job.job_id $logText
    }
} finally {
    Remove-Item $lock -ErrorAction SilentlyContinue
}
