# mailbox-poller.ps1 -- the laptop end of the mailbox road.
# Hub, Nov 28, 2026. ASCII only. Runs once per scheduled-task trigger, then exits.
#
# Discipline:
# - Jobs arrive ONLY as team-bus broadcasts from zoran-mini with subject "MAILBOX-JOB <id>".
# - A job body is a JSON manifest: { job_id, entry, files: [{name, url, sha256}], args: [] }
# - Every payload file is downloaded from its URL and SHA-256 verified BEFORE anything runs.
#   A hash mismatch = the job does not run; a HASH-FAIL log goes back.
# - The entry script runs with output captured; the log returns to zoran-mini on the bus
#   as MAILBOX-LOG posts (chunked at 18000 chars).
# - Config: D:\mailbox\mailbox-config.json { supabase_url, anon_key, agent_token }
#   (the laptop's own bus identity -- BusPoller's values. Never leaves the box.)
# - Cursor: D:\mailbox\cursor.txt (last broadcast id seen). First run initializes it.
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
        for ($i = 0; $i -lt $text.Length; $i += 18000) { $chunks += $text.Substring($i, [math]::Min(18000, $text.Length - $i)) }
        if ($chunks.Count -eq 0) { $chunks = @("(empty log)") }
        for ($i = 0; $i -lt $chunks.Count; $i++) {
            Rpc "bus_post" @{ agent_token = $cfg.agent_token; recipient = "zoran-mini"; kind = "status";
                              subject = "MAILBOX-LOG $jobId part $($i + 1)/$($chunks.Count)"; body = $chunks[$i] } | Out-Null
        }
    }

    $cursorFile = Join-Path $root "cursor.txt"
    if (-not (Test-Path $cursorFile)) {
        $latest = Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = 0; n = 1 }
        $maxId = 0
        foreach ($r in @($latest)) { if ($r.id -gt $maxId) { $maxId = $r.id } }
        Set-Content -Path $cursorFile -Value $maxId -Encoding ASCII
        exit 0
    }
    $cursor = [int](Get-Content $cursorFile -Raw).Trim()
    $rows = Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $cursor; n = 30 }
    foreach ($row in @($rows)) {
        if ($row.id -gt $cursor) { $cursor = $row.id }
        if ($row.sender -ne "zoran-mini") { continue }
        if ($row.subject -notmatch "^MAILBOX-JOB ") { continue }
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
        if ($logText.Length -gt 54000) { $logText = $logText.Substring(0, 27000) + "`n... [middle elided by poller] ...`n" + $logText.Substring($logText.Length - 27000) }
        PostLog $job.job_id $logText
    }
    Set-Content -Path $cursorFile -Value $cursor -Encoding ASCII
} finally {
    Remove-Item $lock -ErrorAction SilentlyContinue
}
