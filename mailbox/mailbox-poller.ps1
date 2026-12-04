# mailbox-poller.ps1 -- the laptop end of the mailbox road. v3 (Hub design, Forge hardening, Grok review).
# Hub, Nov 28, 2026. ASCII only. Runs once per scheduled-task trigger, then exits.
#
# Discipline:
# - Jobs are accepted ONLY from sender zoran-mini with subject "MAILBOX-JOB <id>", arriving either as a
#   DIRECT message to this laptop (bus_claim; the road while the laptop is a guest) or as a broadcast
#   (bus_broadcasts; returns nothing while the laptop is a guest).
# - A job body is a JSON manifest: { job_id, entry, files: [{name, url, sha256}], args: [] }
# - Every URL must be a plain file under keepers-toolkit mailbox/payloads/ (strict pattern, no "..",
#   no escapes); names are plain, non-reserved; the entry must be one of the hashed files.
# - Every payload file is downloaded and SHA-256 verified BEFORE anything runs. Mismatch = no run.
# - At most once: a job is marked (direct: acked done; broadcast: cursor advanced) and its job folder
#   gets result.txt BEFORE download. A job_id seen again is not run; a SKIPPED log goes back.
# - Logs go to zoran-mini as kind fyi, <=3900 chars a part, <=4 parts a job, through an outbox
#   (D:\mailbox\outbox). A post refused by the guest limit (10/hour) stays queued and is retried next run.
# - Non-job direct messages are acked "read" so they do not come back.
# - Config: D:\mailbox\mailbox-config.json { supabase_url, anon_key, agent_token }
#   (the laptop's own bus identity. Never leaves the box.)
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
    $outbox = Join-Path $root "outbox"
    New-Item -ItemType Directory -Force -Path $outbox | Out-Null

    function Rpc($fn, $obj) {
        $json = $obj | ConvertTo-Json -Depth 6 -Compress
        return Invoke-RestMethod -Method Post -Uri "$base/rest/v1/rpc/$fn" -Headers $headers -Body $json -TimeoutSec 60
    }
    function FlushOutbox {
        foreach ($f in @(Get-ChildItem -LiteralPath $outbox -Filter "*.json" | Sort-Object Name)) {
            $m = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
            try {
                Rpc "bus_post" @{ agent_token = $cfg.agent_token; recipient = "zoran-mini"; kind = "fyi"; subject = $m.subject; body = $m.body } | Out-Null
                Remove-Item -LiteralPath $f.FullName
            } catch { return }   # rate limit or network: keep the rest queued, in order
        }
    }
    function PostLog($jobId, $text) {
        if (-not $text) { $text = "(empty log)" }
        if ($text.Length -gt 15600) { $text = $text.Substring(0, 7600) + "`n... [middle elided by poller] ...`n" + $text.Substring($text.Length - 7600) }
        $chunks = @()
        for ($i = 0; $i -lt $text.Length; $i += 3900) { $chunks += $text.Substring($i, [math]::Min(3900, $text.Length - $i)) }
        $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddHHmmssfff")
        for ($i = 0; $i -lt $chunks.Count; $i++) {
            $msg = @{ subject = "MAILBOX-LOG $jobId part $($i + 1)/$($chunks.Count)"; body = $chunks[$i] }
            $msg | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $outbox ("{0}-{1:D2}.json" -f $stamp, $i)) -Encoding UTF8
        }
        FlushOutbox
    }
    function SafeName($n) {
        $n = "$n"
        if ($n -notmatch '\A[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z') { return $false }
        if ($n.Contains("..") -or $n.EndsWith(".")) { return $false }
        if ($n -match '\A(?i:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?\z') { return $false }
        return $true
    }
    $urlPattern = '\Ahttps://raw\.githubusercontent\.com/smartzprime36/keepers-toolkit/(main|[0-9a-f]{40})/mailbox/payloads/[A-Za-z0-9][A-Za-z0-9_-]{0,63}/[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z'

    FlushOutbox   # logs held back by the rate limit last run go first

    # Road A: direct messages to this laptop.
    $rows = @(Rpc "bus_claim" @{ agent_token = $cfg.agent_token; n = 5 } | ForEach-Object { $_ })   # PS 5.1 returns a JSON array as ONE Object[]; unroll it
    # Road B: broadcasts (empty while guest).
    $cursorFile = Join-Path $root "cursor.txt"
    if (-not (Test-Path $cursorFile)) {
        $maxId = 0   # first run: walk to the NEWEST broadcast so nothing old is replayed
        for ($p = 0; $p -lt 1000; $p++) {
            $page = @(Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $maxId; n = 30 } | ForEach-Object { $_ })
            $before = $maxId
            foreach ($r in $page) { if ($r.id -gt $maxId) { $maxId = $r.id } }
            if ($page.Count -eq 0 -or $maxId -eq $before) { break }
        }
        Set-Content -Path $cursorFile -Value $maxId -Encoding ASCII
    } else {
        $cursor = [int64](Get-Content $cursorFile -Raw).Trim()
        $bc = @(Rpc "bus_broadcasts" @{ agent_token = $cfg.agent_token; since_id = $cursor; n = 30 } | ForEach-Object { $_ })
        foreach ($r in $bc) { if ($r.id -gt $cursor) { $cursor = $r.id } }
        Set-Content -Path $cursorFile -Value $cursor -Encoding ASCII   # advance before running
        $rows += $bc
    }

    foreach ($row in @($rows)) {
        $direct = ($row.recipient -ne "all")
        $isJob = ($row.sender -eq "zoran-mini" -and "$($row.subject)" -match '\AMAILBOX-JOB ')
        if ($direct) {
            $st = if ($isJob) { "done" } else { "read" }   # jobs: at most once; others: stop them coming back
            Rpc "bus_ack" @{ agent_token = $cfg.agent_token; ids = @([int64]$row.id); new_status = $st } | Out-Null
        }
        if (-not $isJob) { continue }
        $job = $null
        try { $job = $row.body | ConvertFrom-Json } catch {}
        if (-not $job -or -not $job.job_id -or -not $job.entry) { PostLog "bad-manifest-$($row.id)" "Job post $($row.id) did not parse as a manifest."; continue }
        $bad = $null
        if (-not (SafeName $job.job_id) -or -not (SafeName $job.entry)) { $bad = "REFUSED bad job_id or entry name" }
        foreach ($f in @($job.files)) {
            if ($bad) { break }
            if (-not (SafeName $f.name)) { $bad = "REFUSED bad file name"; break }
            $u = "$($f.url)"
            if ($u -notmatch $urlPattern -or $u.Contains("..") -or $u.Contains("%") -or $u.Contains("@") -or $u.Contains("\")) { $bad = "REFUSED url not a plain shelf file: $($f.name)"; break }
            if ("$($f.sha256)" -notmatch '\A[0-9a-fA-F]{64}\z') { $bad = "REFUSED no valid sha256: $($f.name)"; break }
        }
        if (-not $bad -and -not (@($job.files) | Where-Object { $_.name -eq $job.entry })) { $bad = "REFUSED entry not among hashed files" }
        if ($bad) { PostLog "refused-$($row.id)" $bad; continue }
        $jobDir = Join-Path $root ("jobs\" + $job.job_id)
        $result = Join-Path $jobDir "result.txt"
        if (Test-Path -LiteralPath $result) { PostLog $job.job_id "SKIPPED duplicate job_id $($job.job_id) (post $($row.id)); it was already taken: $((Get-Content -LiteralPath $result -Raw).Trim())"; continue }
        New-Item -ItemType Directory -Force -Path $jobDir | Out-Null
        Set-Content -LiteralPath $result -Value "taken $(Get-Date -Format o) from post $($row.id)" -Encoding ASCII
        $fail = $null
        foreach ($f in @($job.files)) {
            $dest = Join-Path $jobDir $f.name
            try { Invoke-WebRequest -UseBasicParsing -Uri $f.url -OutFile $dest -TimeoutSec 300 }
            catch { $fail = "download failed: $($f.name)"; break }
            $h = (Get-FileHash $dest -Algorithm SHA256).Hash.ToLower()
            if ($h -ne $f.sha256.ToLower()) { $fail = "HASH-FAIL $($f.name) expected $($f.sha256) got $h"; break }
        }
        if ($fail) { Add-Content -LiteralPath $result -Value $fail; PostLog $job.job_id $fail; continue }
        $entryPath = Join-Path $jobDir $job.entry
        $argLine = (@($job.args) -join " ")
        $outFile = Join-Path $jobDir "run-output.txt"
        & powershell -NoProfile -ExecutionPolicy Bypass -File $entryPath $argLine *>&1 | Out-File -FilePath $outFile -Encoding utf8
        Add-Content -LiteralPath $result -Value "ran exit $LASTEXITCODE $(Get-Date -Format o)"
        PostLog $job.job_id (Get-Content $outFile -Raw)
    }
} finally {
    Remove-Item $lock -ErrorAction SilentlyContinue
}
