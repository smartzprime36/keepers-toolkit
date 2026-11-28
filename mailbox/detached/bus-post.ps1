# bus-post.ps1 -- shared posting helper for detached mailbox jobs. ASCII only.
# Adapted to the real road (Hub, Nov 28, 2026): config is the mailbox poller's own
# D:\mailbox\mailbox-config.json { supabase_url, anon_key, agent_token }, and bus_post
# takes { agent_token, recipient, kind, subject, body } -- copied from the poller's
# working post call (Claude draft 1b ASSUMPTION B3 resolved against live code).
# The token is read at runtime and never written anywhere.
$MailboxConfigPath = "D:\mailbox\mailbox-config.json"
$BusChunk = 3900

function Send-BusPost([string]$subject, [string]$body) {
    $cfg = Get-Content $MailboxConfigPath -Raw | ConvertFrom-Json
    $base = $cfg.supabase_url.TrimEnd("/")
    $headers = @{ "apikey" = $cfg.anon_key; "Authorization" = "Bearer $($cfg.anon_key)"; "Content-Type" = "application/json" }
    # guest agents may only post task/fyi
    $payload = @{ agent_token = $cfg.agent_token; recipient = "zoran-mini"; kind = "fyi"; subject = $subject; body = $body }
    $json = $payload | ConvertTo-Json -Depth 4 -Compress
    Invoke-RestMethod -Method Post -Uri "$base/rest/v1/rpc/bus_post" -Headers $headers -Body $json -TimeoutSec 60 | Out-Null
}

# Chunked MAILBOX-LOG with retry. Returns $true if every part posted.
function Send-MailboxLog([string]$jobId, [string]$text) {
    if ([string]::IsNullOrEmpty($text)) { $text = "(empty)" }
    if ($text.Length -gt 15600) { $text = $text.Substring(0, 7600) + "`n... [middle elided by poller] ...`n" + $text.Substring($text.Length - 7600) }
    $parts = @()
    for ($i = 0; $i -lt $text.Length; $i += $BusChunk) { $parts += $text.Substring($i, [math]::Min($BusChunk, $text.Length - $i)) }
    $n = $parts.Count
    for ($k = 0; $k -lt $n; $k++) {
        $subject = "MAILBOX-LOG {0} part {1}/{2}" -f $jobId, ($k + 1), $n
        $ok = $false
        foreach ($wait in 0, 30, 60, 120, 240, 480) {
            if ($wait -gt 0) { Start-Sleep -Seconds $wait }
            try { Send-BusPost $subject $parts[$k]; $ok = $true; break } catch { }
        }
        if (-not $ok) { return $false }
    }
    return $true
}
