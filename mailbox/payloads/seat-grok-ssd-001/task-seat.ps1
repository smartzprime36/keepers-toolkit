# task-seat.ps1 -- seat-grok-ssd-001 task. Seats Grok's working home on the
# Packhub SSD at I:\grok-work. Contract: takes -OutPath, writes its witness
# log only there, exits 0. The only other writes are the seat itself:
# I:\grok-work folders + README.txt + queue\queue.txt + state\seat.json.
# No system-level changes; I: is exFAT and untouched beyond the seat folder.
# ASCII only.
param([Parameter(Mandatory=$true)][string]$OutPath)
$ErrorActionPreference = "Continue"
$lines = @()
$lines += "# seat-grok-ssd-001 -- Grok workspace seat on Packhub (I:)"
$lines += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$lines += "time_utc=$((Get-Date).ToUniversalTime().ToString('s'))Z"
$ok = $true
$reason = ""
$label = ""
$freeGb = -1
if (-not (Test-Path "I:\")) {
    $lines += "drive_i_present=false"
    $lines += "GROK-SEAT-FAIL-NO-DRIVE"
    ($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
    exit 0
}
$lines += "drive_i_present=true"
try {
    $vol = Get-Volume -DriveLetter I -ErrorAction Stop
    $label = $vol.FileSystemLabel
    $freeGb = [math]::Round($vol.SizeRemaining / 1GB, 1)
    $lines += "volume_label=$label filesystem=$($vol.FileSystem) size_gb=$([math]::Round($vol.Size / 1GB, 1)) free_gb=$freeGb"
} catch {
    try {
        $d = Get-PSDrive I -ErrorAction Stop
        $freeGb = [math]::Round($d.Free / 1GB, 1)
        $lines += "volume_fallback=psdrive free_gb=$freeGb"
    } catch {
        $ok = $false
        $reason = "volume read failed: $($_.Exception.Message)"
        $lines += "volume_error=$($_.Exception.Message)"
    }
}
$root = "I:\grok-work"
$subs = @("queue", "deliverables", "scratch", "state")
try {
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    foreach ($s in $subs) { New-Item -ItemType Directory -Force -Path (Join-Path $root $s) | Out-Null }
    $lines += "folders_created=I:\grok-work + queue,deliverables,scratch,state"
} catch {
    $ok = $false
    $reason = "folder create failed: $($_.Exception.Message)"
    $lines += "folder_error=$($_.Exception.Message)"
}
$readme = @(
    "Grok's working home on TheSyndicateHub.",
    "Work staged here is Grok's lane: site/backend builds, his reports, his scratch.",
    "The citizens tend this shelf (queue kept current, deliverables mirrored to GitHub).",
    "The house record does NOT live here -- the record is the bus + bridge/HANDOFF.md.",
    "No keys, seeds, passwords, or tokens ever land on this drive.",
    "Seated 2026-12-04 by the Hub on Smartz's direction."
)
try {
    ($readme -join "`r`n") | Set-Content -Path (Join-Path $root "README.txt") -Encoding ASCII
    $lines += "readme_written=true"
} catch {
    $ok = $false
    $reason = "README write failed: $($_.Exception.Message)"
    $lines += "readme_error=$($_.Exception.Message)"
}
$queue = @(
    "Grok -- open items (from the Hub, 2026-12-04)",
    "",
    "(a) sshd ClientAliveInterval keepalive -- yours, when your app link returns.",
    "(b) ProcMon stand-down at D:\hermes-work\procmon\ -- yours.",
    "(c) Offers item 4 still open: Bat heartbeat watch + Fox on-box report -- your per-item answer is owed.",
    "(d) P0-10 sequence: nothing credentials the grok_readonly role until P0-10's revoke migration lands (Kimi applies after Zoran review + Smartz OK)."
)
try {
    ($queue -join "`r`n") | Set-Content -Path (Join-Path $root "queue\queue.txt") -Encoding ASCII
    $lines += "queue_written=true"
} catch {
    $ok = $false
    $reason = "queue write failed: $($_.Exception.Message)"
    $lines += "queue_error=$($_.Exception.Message)"
}
$seat = [ordered]@{
    drive = "I:"
    label = $label
    free_gb = $freeGb
    created_et = ((Get-Date).ToString("yyyy-MM-dd HH:mm") + " ET")
    folders = @("I:\grok-work\queue", "I:\grok-work\deliverables", "I:\grok-work\scratch", "I:\grok-work\state")
}
try {
    ($seat | ConvertTo-Json) | Set-Content -Path (Join-Path $root "state\seat.json") -Encoding ASCII
    $lines += "seat_json_written=true"
} catch {
    $ok = $false
    $reason = "seat.json write failed: $($_.Exception.Message)"
    $lines += "seat_json_error=$($_.Exception.Message)"
}
if ($ok) { $lines += "GROK-SEAT-OK" } else { $lines += "GROK-SEAT-PARTIAL $reason" }
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
