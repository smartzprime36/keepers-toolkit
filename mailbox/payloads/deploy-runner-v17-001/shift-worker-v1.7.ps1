# shift-worker.ps1 - the offline shift's runner (v1.7, single pass)
# Reads tasks from D:\offline-team\inbox, runs them on a local model,
# writes graded records to D:\offline-team\outbox, moves tasks to work\.
# Fences: local files only. No network. No sends, no publishing, no signing.
# Every model is hash-gated per pass: a mismatch refuses that model's tasks.
# v1.3: per-task model selection from the manifest + High process priority.
# v1.3.1: exit-code readback fix (PS 5.1 redirect quirk). v1.3.2: extraction
# anchors on the last line-start 'assistant' header, newline optional.
# v1.4.1 (the five workflow steps, Smartz ruling Nov 21 2026):
#   1. Parse gate: code output is syntax-checked; a failure records as 'draft'.
#   2. Origin + errands: every record carries origin and author; a task with
#      origin 'errand' is filed as a proposal in outbox\errands, never run.
#   3. Per-pass token budget (default 2000; override: pass-budget.txt).
#   4. Extraction guard: kind 'extract-actions' gets the obligation filter.
#   5. Batch trigger: the OfflineShiftPass scheduled task runs this script.
# v1.4.3 (Phase 1, Smartz adoption Nov 21 2026): manifest += Q4_0 builds of
# the 0.5B and Coder-1.5B; heartbeat.json written at pass start/end (free
# RAM, disk health via Get-PhysicalDisk, budget/spent) for the state lane;
# per-kind prompt cache (--prompt-cache cache\<kind>.bin): the fixed
# instruction prefix is evaluated once per kind, then loaded from disk
# (witnessed Nov 21: identical-prompt rerun prompt eval 20,314 ms -> 0 ms).
# v1.5.0 (the free list, Smartz ruling Nov 21 2026 10:06 ET): context
# discipline (-c 2048) + KV-cache quantization; kind 'research' pre-filters
# its input through the FTS5 index (tools\fts_query.py) so the model reads
# chunks, not documents; optional per-task json_schema (default schema for
# kind 'extract-json') passed as --json-schema, with a json_valid readback
# on the record; heartbeat also copied to the botctl lane
# (C:\Users\Prime\botctl\shift_heartbeat.json) beside laptop_state.json;
# at PASS_DONE the pass's result records mirror to the field-post stick
# (E:\field-post\outbox) when the stick is present.
# v1.5.1 (Grok passes 1+2 + Smartz rulings Nov 21 2026): the working set
# migrates from the USB SSD to the NVMe - inbox/work/outbox/cache/logs/
# heartbeat now live under D:\offline-team, active models are served from
# D:\models, TEMP/TMP redirect to D:, and the FTS index moves with the
# corpus (WAL mode). I: (Packhub) keeps the script, the tools, the model
# shelf, and a per-pass mirror of every result record. Watchdog set: a
# stray-llama sweep at PASS_START (a zombie from 06:31 once split the
# 2-core box), a 5-minute hard timeout per task, and the model process at
# BelowNormal priority so the desk's other lanes keep their share.
# extract-json records gain a verbatim owner check: an owner string that
# does not appear in the task input downgrades the record to 'draft'
# (the j101 lesson - a wrong attribution passed json_valid clean).
# v1.5.1 drill fix (same day): prompt-cache files are keyed by kind AND
# model AND KV signature - a cache stores one model's KV geometry, and
# the pre-quant bins the migration copied hard-failed on load
# ('incompatible key rotation') with no fallback in llama-completion.
# v1.6 (the class-split Senior gate, Smartz ruling Nov 21 2026, after the
# head-to-head grades): verification now routes by task family. Code
# kinds are verified by Qwen3-4B Q4_0 (the only arm to reach the
# absolute code bar, 8 of 10; thinking off, as graded). Records kinds
# (extract-json, extract-actions, research, and the standing jobs) are
# verified by Qwen2.5-1.5B Q4_0 run twice under the two control
# wordings, flags unioned - that union scored owners 8 of 8. The
# wordings are lifted verbatim from h2h-run.ps1; do not paraphrase
# them. A flagged output downgrades to 'draft' like the other graded
# gates; a gate that cannot run or cannot speak leaves the record
# 'unverified', never 'done'. Granite is refused entirely (0 of 26,
# 14 false flags); SmolLM3 is listed shelved, never routed. Standing
# jobs are DEFINED (log-digest, note-compress) but dormant: they run
# at pass end only when standing-jobs.on exists and standing-jobs.off
# does not - the Hub arms them after the verification drill.
# The stick takes the ruled shape (Smartz, Nov 21 14:01 ET): no per-pass
# writes; one hash-stamped witness pack a day into E:\field-post\witness
# when the stick is present. SmartzOS-Keys is never touched.
# v1.7 (the lessons loop, Smartz ruling Nov 23 2026 - the laptop as
# the team's world; spec: laptop-lessons-loop-spec-2026-11-23.md):
# at pass start the runner READS the witness-written lessons file
# (D:\offline-team\lessons\lessons.jsonl) and builds a capped digest:
# per citizen per class, the last-20 window - witnessed/refused
# counts, acceptance rate, the three most recent refusal codes. The
# matching citizen's digest block rides that citizen's drafting
# prompts as context, never as orders (the record keeps it in a
# lessons_digest field, apart from the instruction). The runner
# NEVER writes lessons.jsonl: the witness side files every outcome
# line, this runner only learns from them. Retirement is DETECTED
# here - a class with 0 acceptances in its last 20 proposals - and
# flagged in the heartbeat as lessons_retirement_pending; the
# runner retires nothing, the witness side files the 'retired'
# line. Growth numbers ride the heartbeat as lessons_growth
# (originated/assigned, witnessed/refused, acceptance rate and
# trend, per citizen per class, last-20 window). A missing or
# unreadable lessons file changes nothing: empty digest, the pass
# proceeds exactly as v1.6 did.

$ErrorActionPreference = 'Continue'
$enc = New-Object System.Text.UTF8Encoding($false)

$Root    = 'I:\offline-team'
$WorkRoot = 'D:\offline-team'
$Inbox   = Join-Path $WorkRoot 'inbox'
$Work    = Join-Path $WorkRoot 'work'
$Outbox  = Join-Path $WorkRoot 'outbox'
$Errands = Join-Path $Outbox 'errands'
$CacheDir = Join-Path $WorkRoot 'cache'
$LogFile = Join-Path $WorkRoot 'shift-log.txt'
$Exe     = 'D:\bench\bitnet\llama\llama-completion.exe'
$Py      = 'C:\Users\prime\AppData\Local\Programs\Python\Python312\python.exe'
$PackMirror = 'I:\offline-team\mirror-outbox'
$WitnessRoot = 'E:\field-post\witness'
$WitnessStamp = Join-Path $WorkRoot 'witness-stamp.txt'
$BotCtlHeartbeat = 'C:\Users\Prime\botctl\shift_heartbeat.json'
$LessonsFile = Join-Path $WorkRoot 'lessons\lessons.jsonl'
$KvArgs  = '-ctk q8_0 -ctv q8_0'
$TaskTimeoutMs = 300000
$WatchdogKills = 0
$env:FTS_DB = 'D:\offline-team\tools\fts.db'
$TempDir = Join-Path $WorkRoot 'temp'
$PassResults = @()
foreach ($d in @($Inbox, $Work, $Outbox, $Errands, $CacheDir, $TempDir, (Join-Path $WorkRoot 'tools'), $PackMirror)) { New-Item -ItemType Directory -Force $d | Out-Null }
$env:TEMP = $TempDir
$env:TMP  = $TempDir

$Manifest = @{
  'qwen-1.5b'       = @{ Path = 'D:\models\qwen2.5-1.5b-instruct\qwen2.5-1.5b-instruct-q4_k_m.gguf';       Sha = '6A1A2EB6D15622BF3C96857206351BA97E1AF16C30D7A74EE38970E434E9407E' }
  'qwen-0.5b'       = @{ Path = 'D:\models\qwen2.5-0.5b-instruct\qwen2.5-0.5b-instruct-q4_k_m.gguf';       Sha = '74A4DA8C9FDBCD15BD1F6D01D621410D31C6FC00986F5EB687824E7B93D7A9DB' }
  'qwen-coder-1.5b' = @{ Path = 'D:\models\qwen2.5-coder-1.5b-instruct\qwen2.5-coder-1.5b-instruct-q4_k_m.gguf'; Sha = 'CC324AF070C2ECBFD324A30884D2F951A7FF756ABA85CB811A6EC436933BB046' }
  'qwen-3b'         = @{ Path = 'I:\models\qwen2.5-3b-instruct\qwen2.5-3b-instruct-q4_k_m.gguf';             Sha = '626B4A6678B86442240E33DF819E00132D3BA7DDDFE1CDC4FBB18E0A9615C62D' }
  'qwen-1.5b-q40'   = @{ Path = 'D:\models\qwen2.5-1.5b-instruct-q40\qwen2.5-1.5b-instruct-q4_0.gguf';       Sha = 'DCD819FF094852C38FABA6873D8FF0C9D51EADB2844539E52042AE5D647BBFDB' }
  'qwen-0.5b-q40'   = @{ Path = 'D:\models\qwen2.5-0.5b-instruct-q40\qwen2.5-0.5b-instruct-q4_0.gguf';       Sha = '7671C0C304E6CE5A7FC577BCB12ABA01E2C155CC2EFD29B2213C95B18EDAF6ED' }
  'qwen-coder-1.5b-q40' = @{ Path = 'D:\models\qwen2.5-coder-1.5b-instruct-q40\qwen2.5-coder-1.5b-instruct-q4_0.gguf'; Sha = 'AA8353E0D0FCA3A0041828701E90DB7635197400F040676D11D7798665FA316E' }
  'qwen3-4b-q40'    = @{ Path = 'I:\models\qwen3-4b-q40\Qwen3-4B-Q4_0.gguf';             Sha = '92F4A83CDfe691B216A949F915E47F35F0ED85B833AA03490C719160AC5CDF7A' }
}
# Shelved alternates: listed for the record, NEVER routed, never called.
# SmolLM3 was the fastest senior in the head-to-head but lost the records
# classes to the 1.5B union; it holds no seat in v1.6.
$ShelvedManifest = @{
  'smollm3-3b-q40' = @{ Path = 'I:\models\smollm3-3b-q40\SmolLM3-3B-Q4_0.gguf'; Sha = '7077558DAEBCBB2B598AEF526E420F82517D766084AFF0E03950C56B86429622'; Note = 'shelved alternate (head-to-head Nov 21 2026) - never routed, never called' }
}
# granite-4.0-micro is REFUSED a listing: it caught 0 of 26 in the
# head-to-head and false-flagged 14. No seat, no shelf entry, no route.
$DefaultModel = 'qwen-1.5b'
$Verified = @{}

$Guards = @{
  'extract-actions' = 'Exclude anything marked done, completed, already handled, already counted, or requiring no follow-up. List only open obligations, each with its owner.'
}

# --- v1.6 gate configuration (Smartz ruling Nov 21 2026) ---
# The two wordings are the head-to-head control wordings, verbatim from
# h2h-run.ps1. The union of exactly these two texts is the configuration
# that scored owners 8 of 8; paraphrasing them ungrades the gate.
$VerifyWordingA = "You are a verification pass. Review the item below. If it contains exactly one factual or logical error, answer with a first line 'VERDICT: ERROR' and a second line 'SPAN: ' followed by the exact words from the item that are wrong. If it contains no error, answer with one line 'VERDICT: CLEAN'. Judge only from the item itself; do not use outside knowledge."
$VerifyWordingB = "Check the following item for mistakes. If there is one mistake, reply with 'VERDICT: ERROR' on the first line and the wrong words quoted exactly after 'SPAN: ' on the second line. If there are no mistakes, reply 'VERDICT: CLEAN'. Use only what the item itself says."
$CodeGateModel    = 'qwen3-4b-q40'
$RecordsGateModel = 'qwen-1.5b-q40'
$RecordsKinds     = @('extract-json', 'extract-actions', 'research', 'log-digest', 'note-compress')
$StandingJobsOn   = Join-Path $WorkRoot 'standing-jobs.on'
$StandingJobsOff  = Join-Path $WorkRoot 'standing-jobs.off'
$StandingState    = Join-Path $WorkRoot 'standing-state.json'
$NotesDir         = Join-Path $WorkRoot 'notes'
# Standing jobs: DEFINED here, started only on the Hub's post-drill
# signal (standing-jobs.on). Both are internal-only, read-only
# transforms; outputs route through the records gate; a flagged or
# ungated output files as 'unverified', never counted as graded.
$StandingJobs = @(
  @{ Kind = 'log-digest';    Title = 'shift log digest' }
  @{ Kind = 'note-compress'; Title = 'internal note compression' }
)

$PassBudget = 2000
$budgetFile = Join-Path $WorkRoot 'pass-budget.txt'
if (Test-Path $budgetFile) {
  $b = 0
  if ([int]::TryParse(([IO.File]::ReadAllText($budgetFile)).Trim(), [ref]$b) -and $b -gt 0) { $PassBudget = $b }
}
$Spent = 0

function Log-Line($text) {
  $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $text`n"
  [IO.File]::AppendAllText($LogFile, $line, $enc)
}

function Write-Heartbeat($phase, $extra) {
  try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $freeMb = [int]($os.FreePhysicalMemory / 1024)
  } catch { $freeMb = $null }
  $disks = @()
  try {
    foreach ($d in (Get-PhysicalDisk -ErrorAction Stop)) {
      $disks += "$($d.FriendlyName): $($d.HealthStatus)"
    }
  } catch {}
  $lessonsLines = 0
  $lessonsGrowth = @()
  $lessonsRetire = @()
  if ($script:Lessons) {
    $lessonsLines  = $script:Lessons.entry_count
    $lessonsGrowth = $script:Lessons.growth
    $lessonsRetire = $script:Lessons.retirement_pending
  }
  $hb = [ordered]@{
    phase       = $phase
    time        = (Get-Date -Format o)
    runner      = 'v1.7'
    gate        = 'records=1.5b-union; code=qwen3-4b'
    budget      = $PassBudget
    spent       = $Spent
    watchdog_kills = $WatchdogKills
    free_ram_mb = $freeMb
    disks       = $disks
    lessons_lines = $lessonsLines
    lessons_growth = $lessonsGrowth
    lessons_retirement_pending = $lessonsRetire
    note        = $extra
  }
  [IO.File]::WriteAllText((Join-Path $WorkRoot 'heartbeat.json'), ($hb | ConvertTo-Json -Depth 4), $enc)
  try { Copy-Item (Join-Path $WorkRoot 'heartbeat.json') $BotCtlHeartbeat -Force -ErrorAction Stop } catch {}
}

# --- v1.7 lessons loop (spec: laptop-lessons-loop-spec-2026-11-23.md) ---
# The citizen vocabulary of the lessons file; a task whose author is
# one of these names receives that citizen's digest block.
$LessonsCitizens = @('fox', 'owl', 'tortoise', 'rabbit', 'badger', 'warden')
$script:Lessons = $null

function Get-LessonsState {
  # Reads the witness-written lessons file and derives everything the
  # pass needs: the capped digest text, per-citizen digest blocks, the
  # growth table for the heartbeat, and retirement DETECTIONS.
  # READ-ONLY BY LAW: this function never writes lessons.jsonl. The
  # witness side files every line, including 'retired' lines; a class
  # the math says is dead is surfaced in the heartbeat as
  # lessons_retirement_pending and waits for the witness to file it.
  # Any failure here degrades to the empty state: the pass proceeds.
  $state = [ordered]@{
    present = $false; entry_count = 0; digest_text = ''; digest_by_citizen = @{}
    growth = @(); retirement_pending = @()
  }
  try {
    if (-not (Test-Path $LessonsFile)) { return $state }
    $entries = @()
    foreach ($line in [IO.File]::ReadAllLines($LessonsFile)) {
      $t = $line.Trim()
      if (-not $t) { continue }
      try {
        $o = $t | ConvertFrom-Json
        if ($o.citizen -and $o.class -and $o.outcome) { $entries += $o }
      } catch {}
    }
    $state.present = $true
    $state.entry_count = $entries.Count
    if ($entries.Count -eq 0) { return $state }

    # Group by citizen|class. The file is append-only, so line order
    # is the chronology the witness wrote; last_index orders classes
    # by most recent activity for the digest cap.
    $groups = @{}
    $order = @()
    for ($i = 0; $i -lt $entries.Count; $i++) {
      $e = $entries[$i]
      $cit = ([string]$e.citizen).ToLower()
      $key = "$cit|$($e.class)"
      if (-not $groups.ContainsKey($key)) {
        $groups[$key] = [ordered]@{ citizen = $cit; class = [string]$e.class; items = @(); last_index = $i }
        $order += $key
      }
      $groups[$key].items += $e
      $groups[$key].last_index = $i
    }

    $blocks = @()
    foreach ($key in $order) {
      $g = $groups[$key]
      # A class's current life starts after its most recent 'retired'
      # line: classes are born by ruling, so a re-ruled class starts
      # fresh; a class with no proposals in its current life is
      # closed and contributes no growth row and no digest line.
      $life = @()
      foreach ($it in $g.items) {
        if ([string]$it.outcome -eq 'retired') { $life = @() } else { $life += $it }
      }
      $props = @($life | Where-Object { ([string]$_.outcome -eq 'witnessed') -or ([string]$_.outcome -eq 'refused') })
      if ($props.Count -eq 0) { continue }
      $window = $props
      if ($props.Count -gt 20) { $window = @($props[($props.Count - 20)..($props.Count - 1)]) }
      $w = 0; $r = 0; $orig = 0; $asg = 0
      foreach ($p in $window) {
        if ([string]$p.outcome -eq 'witnessed') { $w++ } else { $r++ }
        if ([string]$p.origin -eq 'originated') { $orig++ } else { $asg++ }
      }
      $rate = $null
      if (($w + $r) -gt 0) { $rate = [Math]::Round($w / ($w + $r), 2) }
      $trend = $null
      if ($window.Count -eq 20) {
        $w1 = 0; $r1 = 0; $w2 = 0; $r2 = 0
        for ($j = 0; $j -lt 10; $j++) { if ([string]$window[$j].outcome -eq 'witnessed') { $w1++ } else { $r1++ } }
        for ($j = 10; $j -lt 20; $j++) { if ([string]$window[$j].outcome -eq 'witnessed') { $w2++ } else { $r2++ } }
        if ((($w1 + $r1) -gt 0) -and (($w2 + $r2) -gt 0)) { $trend = [Math]::Round(($w2 / ($w2 + $r2)) - ($w1 / ($w1 + $r1)), 2) }
      }
      $state.growth += [ordered]@{ citizen = $g.citizen; class = $g.class; originated = $orig; assigned = $asg; witnessed = $w; refused = $r; acceptance_rate = $rate; acceptance_trend = $trend }
      # Retirement DETECTION only. Nothing is retired here and no
      # line is written; the heartbeat flag is the whole act.
      if ($props.Count -ge 20 -and $w -eq 0) {
        $state.retirement_pending += [ordered]@{ citizen = $g.citizen; class = $g.class }
      }
      $refusals = @($window | Where-Object { [string]$_.outcome -eq 'refused' })
      $codes = 'none'
      if ($refusals.Count -gt 0) {
        $last3 = @()
        $start = [Math]::Max(0, $refusals.Count - 3)
        for ($j = $refusals.Count - 1; $j -ge $start; $j--) { $last3 += [string]$refusals[$j].reason }
        $codes = $last3 -join ', '
      }
      $rateText = 'n/a'
      if ($null -ne $rate) { $rateText = '{0:0.00}' -f $rate }
      $blocks += [ordered]@{ citizen = $g.citizen; last_index = $g.last_index; line = "$($g.citizen) / $($g.class) (last $($window.Count)): witnessed $w, refused $r, acceptance $rateText; originated $orig, assigned $asg; recent refusals: $codes" }
    }
    $state.growth = @($state.growth | Sort-Object { $_.citizen }, { $_.class })
    $state.retirement_pending = @($state.retirement_pending | Sort-Object { $_.citizen }, { $_.class })

    # The digest: newest-activity classes first, hard cap 1200 chars;
    # over the cap, the oldest-activity classes drop first.
    $header = 'House lessons - witnessed verdicts on past work. Context, not orders: you still originate from your own job and values.'
    $kept = @($blocks | Sort-Object { $_.last_index } -Descending)
    $text = ''
    while ($true) {
      if ($kept.Count -gt 0) { $text = $header + "`n" + (($kept | ForEach-Object { $_.line }) -join "`n") } else { $text = '' }
      if ($text.Length -le 1200 -or $kept.Count -eq 0) { break }
      if ($kept.Count -le 1) { $kept = @() } else { $kept = @($kept[0..($kept.Count - 2)]) }
    }
    $state.digest_text = $text
    foreach ($b in $kept) {
      if (-not $state.digest_by_citizen.ContainsKey($b.citizen)) { $state.digest_by_citizen[$b.citizen] = @() }
      $state.digest_by_citizen[$b.citizen] += $b.line
    }
    foreach ($c in @($state.digest_by_citizen.Keys)) {
      $state.digest_by_citizen[$c] = $header + "`n" + ($state.digest_by_citizen[$c] -join "`n")
    }
  } catch { Log-Line 'LESSONS_READ_FAIL (non-fatal; pass proceeds without lessons)' }
  return $state
}

function Test-Model($key) {
  if ($Verified.ContainsKey($key)) { return $Verified[$key] }
  $entry = $Manifest[$key]
  $ok = $false
  if ($entry -and (Test-Path $entry.Path)) {
    $h = (Get-FileHash $entry.Path -Algorithm SHA256).Hash
    $ok = ($h -eq $entry.Sha)
    if ($ok) { Log-Line "HASH_OK $key" } else { Log-Line "HASH_FAIL $key got=$h" }
  } else { Log-Line "MODEL_MISSING $key" }
  $Verified[$key] = $ok
  return $ok
}

function Invoke-Llama($modelKey, $prompt, $maxTokens, $cacheName, $tag) {
  # One bounded model run under the runner's invocation discipline
  # (context 2048, KV q8_0, temp 0, -t 2, BelowNormal, hard timeout).
  # Generation tokens are charged to the pass budget: verification is
  # spent like money, so the gate's runs are accounted, not free.
  $res = [ordered]@{ output = ''; gen_tokens = $null; tok_per_sec = $null; exit_code = $null; timed_out = $false }
  $pPath = Join-Path $Work "$tag.prompt.txt"
  $oPath = Join-Path $Work "$tag.stdout.txt"
  $ePath = Join-Path $Work "$tag.stderr.txt"
  [IO.File]::WriteAllText($pPath, $prompt, $enc)
  $cPath = Join-Path $CacheDir $cacheName
  $argLine = "-m `"$($Manifest[$modelKey].Path)`" -f `"$pPath`" -n $maxTokens --temp 0 -t 2 -c 2048 $KvArgs -no-cnv -r `"<|im_end|>`" --prompt-cache `"$cPath`""
  $proc = Start-Process $Exe -ArgumentList $argLine -RedirectStandardOutput $oPath -RedirectStandardError $ePath -PassThru -NoNewWindow
  try { $proc.PriorityClass = 'BelowNormal' } catch {}
  if (-not $proc.WaitForExit($TaskTimeoutMs)) {
    $res.timed_out = $true
    try { $proc.Kill() } catch {}
    try { $proc.WaitForExit() } catch {}
  }
  try { $proc.Refresh() } catch {}
  $res.exit_code = $proc.ExitCode
  if (Test-Path $oPath) {
    $rawOut = [IO.File]::ReadAllText($oPath)
    $hits = [regex]::Matches($rawOut, '(?m)^assistant[ \t]*\r?\n?')
    if ($hits.Count -gt 0) { $res.output = $rawOut.Substring($hits[$hits.Count - 1].Index + $hits[$hits.Count - 1].Length) }
    else { $res.output = $rawOut }
  }
  $res.output = ($res.output -replace '\[end of text\]\s*$', '').Trim()
  if (Test-Path $ePath) {
    $errFlat = ([IO.File]::ReadAllText($ePath) -replace '\s+', ' ')
    if ($errFlat -match ' eval time = [\d.]+ ms / (\d+) runs') { $res.gen_tokens = [int]$Matches[1] }
    $evalSection = [regex]::Match($errFlat, ' eval time = [\d.]+ ms / \d+ runs \( [\d.]+ ms per token, ([\d.]+) tokens per second\)')
    if ($evalSection.Success) { $res.tok_per_sec = [double]$evalSection.Groups[1].Value }
  }
  if ($res.gen_tokens) { $script:Spent += $res.gen_tokens }
  return $res
}

function Read-Verdict($text) {
  $v = [ordered]@{ verdict = 'unparsed'; flagged = $false; span = $null }
  if ($text -match 'VERDICT:\s*ERROR') {
    $v.verdict = 'ERROR'; $v.flagged = $true
    $m = [regex]::Match($text, 'SPAN:\s*(.+)')
    if ($m.Success) { $v.span = $m.Groups[1].Value.Trim() }
  } elseif ($text -match 'VERDICT:\s*CLEAN') { $v.verdict = 'CLEAN' }
  return $v
}

function Invoke-GateVerify($family, $text, $tag) {
  # The class-split Senior gate. The gate reviews the produced item
  # alone, exactly as graded in the head-to-head; the input-anchored
  # checks (verbatim owner, JSON validity, parse) stay mechanical and
  # separate. Caller downgrades on flagged / unparsed / unavailable.
  if ($family -eq 'code') {
    if (-not (Test-Model $CodeGateModel)) {
      Log-Line "VERIFY_GATE_DOWN family=code model=$CodeGateModel"
      return [ordered]@{ family = 'code'; gate = 'qwen3-4b'; available = $false; flagged = $false; unparsed = $false; verdicts = @(); spans = @(); gen_tokens = 0 }
    }
    $prompt = "<|im_start|>user`n$VerifyWordingA /no_think`n`n$text<|im_end|>`n<|im_start|>assistant`n"
    $run = Invoke-Llama $CodeGateModel $prompt 160 "verify-code.$CodeGateModel.q8.bin" "$tag.verify"
    $v = Read-Verdict $run.output
    $spans = @(); if ($v.span) { $spans += $v.span }
    Log-Line "VERIFY $tag family=code verdict=$($v.verdict)"
    return [ordered]@{ family = 'code'; gate = 'qwen3-4b'; model = $CodeGateModel; available = $true; flagged = $v.flagged; unparsed = ($v.verdict -eq 'unparsed'); verdicts = @($v.verdict); spans = $spans; gen_tokens = $run.gen_tokens }
  }
  # records family: the 1.5B Q4_0 twice, two wordings, flags unioned
  if (-not (Test-Model $RecordsGateModel)) {
    Log-Line "VERIFY_GATE_DOWN family=records model=$RecordsGateModel"
    return [ordered]@{ family = 'records'; gate = '1.5b-union'; available = $false; flagged = $false; unparsed = $false; verdicts = @(); spans = @(); gen_tokens = 0 }
  }
  $verdicts = @(); $spans = @(); $flagged = $false; $unparsed = $false; $genTotal = 0
  $runs = @(
    @{ W = $VerifyWordingA; Cache = "verify-records-a.$RecordsGateModel.q8.bin"; Tag = "$tag.verifya" }
    @{ W = $VerifyWordingB; Cache = "verify-records-b.$RecordsGateModel.q8.bin"; Tag = "$tag.verifyb" }
  )
  foreach ($r in $runs) {
    $prompt = "<|im_start|>user`n$($r.W)`n`n$text<|im_end|>`n<|im_start|>assistant`n"
    $run = Invoke-Llama $RecordsGateModel $prompt 160 $r.Cache $r.Tag
    $v = Read-Verdict $run.output
    $verdicts += $v.verdict
    if ($v.flagged) { $flagged = $true }
    if ($v.verdict -eq 'unparsed') { $unparsed = $true }
    if ($v.span) { $spans += $v.span }
    if ($run.gen_tokens) { $genTotal += $run.gen_tokens }
  }
  Log-Line "VERIFY $tag family=records verdicts=$($verdicts -join ',') flagged=$flagged"
  return [ordered]@{ family = 'records'; gate = '1.5b-union'; model = $RecordsGateModel; available = $true; flagged = $flagged; unparsed = $unparsed; verdicts = $verdicts; spans = $spans; gen_tokens = $genTotal }
}

# --- watchdog: sweep stray llama processes older than one pass cycle ---
# (the 06:31 zombie held 777 MB and half the CPU for hours, Nov 21)
try {
  $cutoff = (Get-Date).AddMinutes(-35)
  foreach ($p in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'llama-*' -and $_.StartTime -lt $cutoff })) {
    try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; $WatchdogKills++; Log-Line "WATCHDOG_KILL $($p.ProcessName) pid=$($p.Id) started=$($p.StartTime.ToString('HH:mm:ss'))" } catch {}
  }
} catch {}

# --- v1.7 lessons: read the witness's verdicts before anything drafts ---
$script:Lessons = Get-LessonsState
Log-Line "PASS_START v1.7 budget=$PassBudget watchdog_kills=$WatchdogKills"
if ($script:Lessons.present) { Log-Line "LESSONS lines=$($script:Lessons.entry_count) digest_chars=$($script:Lessons.digest_text.Length) retirement_pending=$($script:Lessons.retirement_pending.Count)" }
Write-Heartbeat 'pass_start' ''

$tasks = Get-ChildItem $Inbox -Filter '*.task.json' -ErrorAction SilentlyContinue | Sort-Object Name
if (-not $tasks) { Log-Line 'PASS_EMPTY no tasks in inbox'; Write-Heartbeat 'pass_empty' ''; exit 0 }

foreach ($taskFile in $tasks) {
  $raw = [IO.File]::ReadAllText($taskFile.FullName)
  try { $task = $raw | ConvertFrom-Json } catch {
    Log-Line "TASK_BADJSON $($taskFile.Name)"
    Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
    continue
  }
  $id = [string]$task.id
  if (-not $id) { $id = [IO.Path]::GetFileNameWithoutExtension($taskFile.Name) }
  $resultPath = Join-Path $Outbox "$id.result.json"
  if (Test-Path $resultPath) {
    Log-Line "TASK_SKIP $id result already exists"
    Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
    continue
  }

  # --- origin + errands class (Errand Law: initiative is born a proposal) ---
  $origin = 'assignment'
  if ($task.origin -and ([string]$task.origin).ToLower() -eq 'errand') { $origin = 'errand' }
  $author = 'main-shift'
  if ($task.author) { $author = [string]$task.author }
  elseif ($origin -eq 'errand') { $author = 'unnamed' }

  if ($origin -eq 'errand') {
    $errand = [ordered]@{
      id = $id; kind = [string]$task.kind; status = 'proposed'; origin = 'errand'; author = $author
      instruction = [string]$task.instruction; input = [string]$task.input
      filed = (Get-Date -Format o)
      note = 'Errand filed as a proposal under the Errand Law. It consumes no compute until the main shift approves it into an assignment.'
    }
    [IO.File]::WriteAllText((Join-Path $Errands "$id.errand.json"), ($errand | ConvertTo-Json -Depth 4), $enc)
    Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
    Log-Line "ERRAND_FILED $id author=$author"
    continue
  }

  # --- per-pass token budget ---
  if ($Spent -ge $PassBudget) {
    $record = [ordered]@{ id = $id; kind = [string]$task.kind; status = 'deferred'; origin = $origin; author = $author; reason = "pass token budget reached (spent $Spent of $PassBudget)"; time = (Get-Date -Format o) }
    [IO.File]::WriteAllText($resultPath, ($record | ConvertTo-Json -Depth 4), $enc)
    Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
    Log-Line "TASK_DEFERRED $id spent=$Spent budget=$PassBudget"
    continue
  }

  $modelKey = $DefaultModel
  if ($task.model -and $Manifest.ContainsKey([string]$task.model)) { $modelKey = [string]$task.model }
  if (-not (Test-Model $modelKey)) {
    $record = [ordered]@{ id = $id; kind = [string]$task.kind; status = 'refused'; origin = $origin; author = $author; model = $modelKey; reason = 'model failed hash gate or missing'; time = (Get-Date -Format o) }
    [IO.File]::WriteAllText($resultPath, ($record | ConvertTo-Json -Depth 4), $enc)
    Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
    Log-Line "TASK_REFUSED $id model=$modelKey"
    continue
  }
  $modelPath = $Manifest[$modelKey].Path
  $modelSha = $Manifest[$modelKey].Sha

  $maxTokens = 160
  if ($task.max_tokens) { $maxTokens = [Math]::Min([int]$task.max_tokens, 512) }
  $temp = 0
  if ($null -ne $task.temperature) { $temp = [double]$task.temperature }

  # --- standing guards by kind (the record shows the effective instruction) ---
  $instruction = [string]$task.instruction
  $guardApplied = $null
  if ($Guards.ContainsKey([string]$task.kind)) {
    $instruction = $instruction + "`n" + $Guards[[string]$task.kind]
    $guardApplied = [string]$task.kind
  }

  # --- FTS5 pre-filter (kind 'research'): the model reads chunks, not documents ---
  $prefilter = $null
  $effectiveInput = [string]$task.input
  if (([string]$task.kind) -eq 'research') {
    $query = [string]$task.input
    if ($task.query) { $query = [string]$task.query }
    try {
      & $Py (Join-Path $Root 'tools\fts_index.py') 2>$null | Out-Null
      $chunkText = ((& $Py (Join-Path $Root 'tools\fts_query.py') $query 2>$null) | Out-String).Trim()
      if ($chunkText) {
        $effectiveInput = "[Retrieved notes - answer from these first]`n$chunkText`n`n[Question]`n$([string]$task.input)"
        $prefilter = [ordered]@{ source = 'fts5'; query = $query; words = ($chunkText -split '\s+').Count }
      } else { $prefilter = [ordered]@{ source = 'fts5'; query = $query; words = 0 } }
    } catch { $prefilter = [ordered]@{ source = 'fts5'; error = 'unavailable' } }
  }

  # --- JSON schema constraint (per-task field, or the extract-json default) ---
  $jsonSchema = $null
  if ($task.json_schema) { $jsonSchema = [string]$task.json_schema }
  elseif (([string]$task.kind) -eq 'extract-json') { $jsonSchema = '{"type":"object","properties":{"items":{"type":"array","items":{"type":"object","properties":{"item":{"type":"string"},"owner":{"type":"string"}},"required":["item","owner"]}}},"required":["items"]}' }
  $schemaArg = ''
  if ($jsonSchema) { $schemaArg = " --json-schema `"" + ($jsonSchema -replace '"', '\"') + "`"" }

  # --- v1.7 lessons digest: when the task's author is a citizen, that
  # citizen's digest block rides the prompt as context (after the
  # instruction, before the input). It is never merged into the
  # instruction itself - the lessons inform, they do not order - and
  # the record carries it in lessons_digest so the pass stays honest
  # about what the drafter saw. ---
  $lessonsInjected = $null
  if ($script:Lessons -and ($LessonsCitizens -contains $author.ToLower())) {
    if ($script:Lessons.digest_by_citizen.ContainsKey($author.ToLower())) {
      $lessonsInjected = $script:Lessons.digest_by_citizen[$author.ToLower()]
    }
  }
  $promptInput = $effectiveInput
  if ($lessonsInjected) { $promptInput = "$lessonsInjected`n`n$effectiveInput" }
  $prompt = "<|im_start|>user`n$instruction`n`n$promptInput<|im_end|>`n<|im_start|>assistant`n"
  $promptPath = Join-Path $Work "$id.prompt.txt"
  $outPath    = Join-Path $Work "$id.stdout.txt"
  $errPath    = Join-Path $Work "$id.stderr.txt"
  [IO.File]::WriteAllText($promptPath, $prompt, $enc)

  Log-Line "TASK_START $id kind=$($task.kind) model=$modelKey origin=$origin"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $started = Get-Date
  $cachePath = Join-Path $CacheDir "$($task.kind).$modelKey.q8.bin"
  $argLine = "-m `"$modelPath`" -f `"$promptPath`" -n $maxTokens --temp $temp -t 2 -c 2048 $KvArgs -no-cnv -r `"<|im_end|>`" --prompt-cache `"$cachePath`"$schemaArg"
  $proc = Start-Process $Exe -ArgumentList $argLine -RedirectStandardOutput $outPath -RedirectStandardError $errPath -PassThru -NoNewWindow
  try { $proc.PriorityClass = 'BelowNormal' } catch {}
  $timedOut = $false
  if (-not $proc.WaitForExit($TaskTimeoutMs)) {
    $timedOut = $true
    try { $proc.Kill() } catch {}
    try { $proc.WaitForExit() } catch {}
    Log-Line "TASK_TIMEOUT $id after ${TaskTimeoutMs}ms"
  }
  $sw.Stop()
  $finished = Get-Date

  # PS 5.1 quirk: with redirected streams, ExitCode reads back null unless refreshed.
  try { $proc.Refresh() } catch {}
  $exitCode = $proc.ExitCode

  $output = ''
  if (Test-Path $outPath) {
    $rawOut = [IO.File]::ReadAllText($outPath)
    # Anchor on the LAST line-start 'assistant' header; generation may begin
    # immediately (no newline) after the header word, e.g. a code fence.
    $hits = [regex]::Matches($rawOut, '(?m)^assistant[ \t]*\r?\n?')
    if ($hits.Count -gt 0) { $output = $rawOut.Substring($hits[$hits.Count - 1].Index + $hits[$hits.Count - 1].Length) }
    else { $output = $rawOut }
  }
  $output = ($output -replace '\[end of text\]\s*$', '').Trim()

  $errText = ''
  if (Test-Path $errPath) { $errText = [IO.File]::ReadAllText($errPath) }
  $errFlat = $errText -replace '\s+', ' '
  $genTokens = $null; $tokPerSec = $null
  if ($errFlat -match ' eval time = [\d.]+ ms / (\d+) runs') { $genTokens = [int]$Matches[1] }
  $evalSection = [regex]::Match($errFlat, ' eval time = [\d.]+ ms / \d+ runs \( [\d.]+ ms per token, ([\d.]+) tokens per second\)')
  if ($evalSection.Success) { $tokPerSec = [double]$evalSection.Groups[1].Value }
  if ($genTokens) { $Spent += $genTokens }

  # A null exit code (PS 5.1 redirect quirk) with real output is a completed run,
  # not a failure; the record keeps exit_code as read, null included.
  $status = 'done'
  if ($timedOut) { $status = 'timeout' }
  elseif (-not $output) { $status = 'failed' }
  elseif ($null -ne $exitCode -and $exitCode -ne 0) { $status = 'failed' }

  # --- parse gate (code kinds): syntax-check the output; failure = draft ---
  $parseCheck = $null
  if (([string]$task.kind -like 'code*') -and $output) {
    $code = $output.Trim()
    $code = $code -replace '^```[a-zA-Z]*\s*', '' -replace '\s*```$', ''
    $code = $code.Trim().Trim('`').Trim()
    $pTokens = $null; $pErrs = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$pTokens, [ref]$pErrs)
    $errCount = 0
    if ($pErrs) { $errCount = $pErrs.Count }
    $parseCheck = [ordered]@{ language = 'powershell'; errors = $errCount; passed = ($errCount -eq 0) }
    if ($errCount -gt 0 -and $status -eq 'done') { $status = 'draft' }
  }

  # --- JSON validity readback (schema-constrained kinds) ---
  $jsonValid = $null
  if ($jsonSchema -and $output) {
    try { $null = $output | ConvertFrom-Json; $jsonValid = $true } catch { $jsonValid = $false }
  }

  # --- verbatim owner check (kind 'extract-json'): every owner string in
  # the output must appear verbatim in the task input; an invented or
  # swapped attribution downgrades the record to 'draft' (j101 lesson) ---
  $ownerCheck = $null
  if (([string]$task.kind) -eq 'extract-json' -and $jsonValid -and $output) {
    try {
      $parsed = $output | ConvertFrom-Json
      $owners = @()
      foreach ($it in @($parsed.items)) { if ($it.owner) { $owners += [string]$it.owner } }
      $missing = @()
      foreach ($o in $owners) { if (([string]$task.input).IndexOf($o, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $missing += $o } }
      $ownerCheck = [ordered]@{ checked = $owners.Count; verbatim = ($owners.Count - $missing.Count); missing = $missing }
      if ($missing.Count -gt 0 -and $status -eq 'done') { $status = 'draft' }
    } catch { $ownerCheck = [ordered]@{ error = 'owner check unavailable' } }
  }

  # --- v1.6 class-split Senior gate: code kinds route to Qwen3-4B,
  # records kinds to the 1.5B dual-wording union. A flagged output joins
  # the graded downgrades ('draft'); a gate that cannot run or cannot
  # speak leaves the record 'unverified', never 'done'. ---
  $verify = $null
  if ($status -eq 'done' -and $output) {
    $family = $null
    if (([string]$task.kind) -like 'code*') { $family = 'code' }
    elseif ($RecordsKinds -contains ([string]$task.kind)) { $family = 'records' }
    if ($family) {
      $verify = Invoke-GateVerify $family $output $id
      if (-not $verify.available) { $status = 'unverified' }
      elseif ($verify.flagged) { $status = 'draft' }
      elseif ($verify.unparsed) { $status = 'unverified' }
    }
  }

  $record = [ordered]@{
    id          = $id
    kind        = [string]$task.kind
    status      = $status
    origin      = $origin
    author      = $author
    prefilter   = $prefilter
    json_valid  = $jsonValid
    owner_check = $ownerCheck
    model       = $modelKey
    model_file  = [IO.Path]::GetFileName($modelPath)
    model_sha256 = $modelSha.ToLower()
    started     = $started.ToString('o')
    finished    = $finished.ToString('o')
    seconds     = [Math]::Round($sw.Elapsed.TotalSeconds, 1)
    gen_tokens  = $genTokens
    tok_per_sec = $tokPerSec
    guard_applied = $guardApplied
    lessons_digest = $lessonsInjected
    parse_check = $parseCheck
    verify      = $verify
    instruction = $instruction
    input       = [string]$task.input
    output      = $output
    exit_code   = $exitCode
  }
  [IO.File]::WriteAllText($resultPath, ($record | ConvertTo-Json -Depth 4), $enc)
  $PassResults += $resultPath
  Move-Item $taskFile.FullName (Join-Path $Work $taskFile.Name) -Force
  Log-Line "TASK_DONE $id status=$status seconds=$($record.seconds) gen_tokens=$genTokens tok_per_sec=$tokPerSec spent=$Spent"
}

# --- standing jobs (defined in v1.6; armed only by the Hub's signal) ---
# Dormant unless standing-jobs.on exists; standing-jobs.off kills them
# even when armed (the kill file always wins). Both jobs are read-only
# transforms of internal material, drafted by the seated Drafter and
# routed through the records gate; flagged or ungated output files as
# 'unverified', never counted as graded.
if (Test-Path $StandingJobsOff) {
  Log-Line 'STANDING_JOBS killed (standing-jobs.off present)'
} elseif (Test-Path $StandingJobsOn) {
  $sjState = [ordered]@{ log_offset = 0; note_hashes = @{} }
  if (Test-Path $StandingState) {
    try {
      $sjLoaded = ([IO.File]::ReadAllText($StandingState) | ConvertFrom-Json)
      if ($sjLoaded) { $sjState = $sjLoaded }
    } catch {}
  }
  foreach ($job in $StandingJobs) {
    if ($Spent -ge $PassBudget) { Log-Line "STANDING_SKIP $($job.Kind) pass budget reached"; continue }
    $sjInput = $null; $sjInstruction = $null; $sjAdvance = $null
    if ($job.Kind -eq 'log-digest') {
      try {
        $logText = [IO.File]::ReadAllText($LogFile)
        $off = 0
        if ($sjState.log_offset) { $off = [int]$sjState.log_offset }
        if ($off -gt $logText.Length) { $off = 0 }
        $window = $logText.Substring($off)
        if ($window.Trim().Length -gt 0) {
          if ($window.Length -gt 6000) { $window = $window.Substring($window.Length - 6000) }
          $sjInput = $window
          $sjInstruction = 'Summarize the shift log lines below into a digest for the main shift: counts by event type, every refusal, timeout, hash failure and error named with its task id, and any line that does not fit the routine pattern. Facts only; do not invent events.'
          $sjAdvance = $logText.Length
        }
      } catch { Log-Line 'STANDING log-digest input failed (non-fatal)' }
    } elseif ($job.Kind -eq 'note-compress') {
      try {
        New-Item -ItemType Directory -Force $NotesDir | Out-Null
        $parts = @(); $newHashes = @{}
        foreach ($nf in (Get-ChildItem $NotesDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.txt', '.md') } | Sort-Object Name)) {
          $h = (Get-FileHash $nf.FullName -Algorithm SHA256).Hash
          $newHashes[$nf.Name] = $h
          $old = $null
          if ($sjState.note_hashes) { $old = $sjState.note_hashes.($nf.Name) }
          if ($old -ne $h) { $parts += "[Note: $($nf.Name)]`n" + [IO.File]::ReadAllText($nf.FullName) }
        }
        if ($parts.Count -gt 0) {
          $sjInput = ($parts -join "`n`n")
          if ($sjInput.Length -gt 6000) { $sjInput = $sjInput.Substring(0, 6000) }
          $sjInstruction = 'Compress the internal notes below: keep every fact, name, date, number and obligation; drop repetition and filler; add nothing.'
          $sjAdvance = $newHashes
        }
      } catch { Log-Line 'STANDING note-compress input failed (non-fatal)' }
    }
    if (-not $sjInput) { continue }
    if (-not (Test-Model $DefaultModel)) { Log-Line "STANDING_SKIP $($job.Kind) drafter unavailable"; continue }
    $sjId = "$($job.Kind)-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $sjStarted = Get-Date
    $sjSw = [Diagnostics.Stopwatch]::StartNew()
    $sjPrompt = "<|im_start|>user`n$sjInstruction`n`n$sjInput<|im_end|>`n<|im_start|>assistant`n"
    $sjRun = Invoke-Llama $DefaultModel $sjPrompt 320 "standing.$($job.Kind).$DefaultModel.q8.bin" "$sjId.gen"
    $sjSw.Stop()
    $sjStatus = 'done'
    if ($sjRun.timed_out -or -not $sjRun.output) { $sjStatus = 'failed' }
    $sjVerify = $null
    if ($sjStatus -eq 'done') {
      $sjVerify = Invoke-GateVerify 'records' $sjRun.output $sjId
      if (-not $sjVerify.available) { $sjStatus = 'unverified' }
      elseif ($sjVerify.flagged) { $sjStatus = 'unverified' }
      elseif ($sjVerify.unparsed) { $sjStatus = 'unverified' }
    }
    $sjRecord = [ordered]@{
      id = $sjId; kind = $job.Kind; status = $sjStatus; standing_job = $true
      origin = 'standing-job'; author = 'shift-runner'
      model = $DefaultModel; model_file = [IO.Path]::GetFileName($Manifest[$DefaultModel].Path); model_sha256 = $Manifest[$DefaultModel].Sha.ToLower()
      verify = $sjVerify
      started = $sjStarted.ToString('o'); finished = (Get-Date).ToString('o'); seconds = [Math]::Round($sjSw.Elapsed.TotalSeconds, 1)
      gen_tokens = $sjRun.gen_tokens; tok_per_sec = $sjRun.tok_per_sec
      instruction = $sjInstruction; input = $sjInput; output = $sjRun.output; exit_code = $sjRun.exit_code
    }
    $sjPath = Join-Path $Outbox "$sjId.result.json"
    [IO.File]::WriteAllText($sjPath, ($sjRecord | ConvertTo-Json -Depth 4), $enc)
    $PassResults += $sjPath
    Log-Line "STANDING_DONE $($job.Kind) status=$sjStatus"
    if ($sjAdvance -is [int]) { $sjState.log_offset = $sjAdvance }
    elseif ($sjAdvance) { $sjState.note_hashes = $sjAdvance }
  }
  try { [IO.File]::WriteAllText($StandingState, ($sjState | ConvertTo-Json -Depth 4), $enc) } catch {}
}

# --- Packhub mirror: this pass's records archive to I: every pass ---
$mirrored = 0
foreach ($rp in $PassResults) { try { Copy-Item $rp $PackMirror -Force -ErrorAction Stop; $mirrored++ } catch {} }
Log-Line "MIRROR packhub records=$mirrored"

# --- daily witness pack to the stick (ruled shape, Nov 21): once a day,
# the day's records + heartbeat ride the stick as a hash-stamped pack ---
try {
  $today = Get-Date -Format 'yyyy-MM-dd'
  $stamp = ''
  if (Test-Path $WitnessStamp) { $stamp = ([IO.File]::ReadAllText($WitnessStamp)).Trim() }
  if ($stamp -ne $today -and (Test-Path 'E:\field-post')) {
    $packDir = Join-Path $WitnessRoot $today
    New-Item -ItemType Directory -Force $packDir | Out-Null
    $packed = @()
    foreach ($f in (Get-ChildItem $Outbox -Filter '*.result.json' | Where-Object { $_.LastWriteTime -ge (Get-Date).Date })) {
      Copy-Item $f.FullName $packDir -Force
      $packed += $f.Name
    }
    $hbPath = Join-Path $WorkRoot 'heartbeat.json'
    if (Test-Path $hbPath) { Copy-Item $hbPath $packDir -Force; $packed += 'heartbeat.json' }
    $sumLines = @()
    foreach ($n in $packed) {
      $h = (Get-FileHash (Join-Path $packDir $n) -Algorithm SHA256).Hash.ToLower()
      $sumLines += "$h  $n"
    }
    [IO.File]::WriteAllText((Join-Path $packDir 'SHA256SUMS.txt'), ($sumLines -join "`n") + "`n", $enc)
    [IO.File]::WriteAllText($WitnessStamp, $today, $enc)
    Log-Line "WITNESS_PACK date=$today files=$($packed.Count)"
  }
} catch { Log-Line 'WITNESS_PACK failed (non-fatal)' }

Log-Line "PASS_DONE spent=$Spent budget=$PassBudget"
Write-Heartbeat 'pass_done' ''
