# brain-up-002 - memory check + pinned Qwen2.5-1.5B load test. READ-MOSTLY.
# Reads Hermes config.yaml (model/provider/base_url/context lines only). Never prints hermes.env.
# Detached work script: mailbox/detached/launch.ps1 -> worker.ps1 (job.json timeout_min=25). Writes only under D:\hermes-work (log, models, run logs). Nothing on C: or I: (I: is inventory-only). No config/task/pagefile/PATH/Syncthing changes.
# PowerShell 5.1, ASCII only.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$PIN_FILE = 'qwen2.5-1.5b-instruct-q4_k_m.gguf'
$PIN_SHA  = '6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e'
$PIN_SIZE = [int64]1117320736
$PIN_URL  = 'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf'
$WORK     = 'D:\hermes-work'
$RUN      = 'D:\hermes-work\brain-up-002-run'
$LOGFILE  = 'D:\hermes-work\brain-up-002.txt'
$DL_CAP_S = 600

$B = New-Object System.Collections.ArrayList
$S = New-Object System.Collections.ArrayList
$script:verdict = 'SKIP'
$script:reason = 'not decided'
$script:reco = ''
$swAll = [Diagnostics.Stopwatch]::StartNew()

function Add-B([string]$s) { [void]$B.Add($s) }
function Add-S([string]$s) { [void]$S.Add($s) }
function Asc([string]$s) { if ($null -eq $s) { return '' } return ([regex]::Replace($s, '[^\x20-\x7E]', '?')) }
function Redact([string]$s) {
  $s = Asc $s
  $s = [regex]::Replace($s, '(?i)(api[_-]?key|token|secret|passw(or)?d|bearer|authorization)(\s*[:=]\s*)\S+', '$1$3[REDACTED]')
  $s = [regex]::Replace($s, '(?i)(--api-key\s+)\S+', '$1[REDACTED]')
  $s = [regex]::Replace($s, '\b(sk|hf|ghp|gho|xox[a-z]|AKIA)[-_A-Za-z0-9]{12,}', '[REDACTED]')
  $s = [regex]::Replace($s, '[A-Za-z0-9_\-]{40,}', '[REDACTED-LONG]')
  return $s
}
function Cut([string]$s, [int]$n) { if ($s.Length -gt $n) { return $s.Substring(0, $n) + '...' } return $s }
function Set-Verdict([string]$v, [string]$r, [string]$rec) { $script:verdict = $v; $script:reason = $r; if ($rec) { $script:reco = $rec } }
function Test-Dir([string]$p) { try { return (Test-Path -LiteralPath $p -PathType Container) } catch { return $false } }

$serverProc = $null
$haveD = Test-Dir 'D:\'

try {
  Add-B ('BRAIN-UP-002 BEGIN ' + (Get-Date -Format o) + ' host=' + $env:COMPUTERNAME + ' user=' + $env:USERNAME + ' ps=' + $PSVersionTable.PSVersion)

  # ---------- 1. memory ----------
  Add-B '== 1 MEMORY =='
  $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
  $freeMB = 0; $totMB = 0
  if ($os) {
    $freeMB = [int]($os.FreePhysicalMemory / 1024)
    $totMB = [int]($os.TotalVisibleMemorySize / 1024)
    $commitLimitMB = [int]($os.TotalVirtualMemorySize / 1024)
    $commitFreeMB = [int]($os.FreeVirtualMemory / 1024)
    Add-B ('RAM: freeMB=' + $freeMB + ' totalMB=' + $totMB)
    Add-B ('COMMIT: limitMB=' + $commitLimitMB + ' freeMB=' + $commitFreeMB + ' usedMB=' + ($commitLimitMB - $commitFreeMB))
    Add-S ('RAM free ' + $freeMB + ' of ' + $totMB + ' MB; commit free ' + $commitFreeMB + ' of ' + $commitLimitMB + ' MB')
  } else { Add-B 'RAM: Win32_OperatingSystem unavailable'; Add-S 'RAM: unavailable' }
  $pfs = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
  if ($pfs.Count -eq 0) { Add-B 'PAGEFILE: none reported by Win32_PageFileUsage'; Add-S 'Pagefiles: NONE reported' }
  else {
    $pfTxt = @()
    foreach ($pf in $pfs) { Add-B ('PAGEFILE: ' + $pf.Name + ' allocMB=' + $pf.AllocatedBaseSize + ' currentMB=' + $pf.CurrentUsage + ' peakMB=' + $pf.PeakUsage); $pfTxt += ($pf.Name + '=' + $pf.AllocatedBaseSize + 'MB') }
    Add-S ('Pagefiles: ' + ($pfTxt -join '; '))
  }
  $dFreeGB = 0
  $ld = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='D:'" -ErrorAction SilentlyContinue
  if ($ld) { $dFreeGB = [math]::Round($ld.FreeSpace / 1GB, 2); Add-B ('D: sizeGB=' + [math]::Round($ld.Size / 1GB, 2) + ' freeGB=' + $dFreeGB + ' fs=' + $ld.FileSystem); Add-S ('D: free ' + $dFreeGB + ' GB') }
  else { Add-B 'D: ABSENT'; Add-S 'D: ABSENT'; $haveD = $false }
  $cores = 0
  foreach ($cpu in @(Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue)) { $cores += [int]$cpu.NumberOfCores }
  if ($cores -lt 1) { $cores = 2 }
  Add-B ('CPU physical cores=' + $cores)

  # ---------- 2. config.yaml (read-only) ----------
  Add-B '== 2 HERMES CONFIG (read only) =='
  $cfgDirs = New-Object System.Collections.ArrayList
  if ($env:HERMES_HOME) { [void]$cfgDirs.Add($env:HERMES_HOME) }
  if ($env:USERPROFILE) { [void]$cfgDirs.Add((Join-Path $env:USERPROFILE '.hermes')) }
  if ($env:LOCALAPPDATA) { [void]$cfgDirs.Add((Join-Path $env:LOCALAPPDATA 'hermes')) }
  foreach ($u in @(Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue)) { [void]$cfgDirs.Add((Join-Path $u.FullName '.hermes')); [void]$cfgDirs.Add((Join-Path $u.FullName 'AppData\Local\hermes')) }
  foreach ($d in @('D:\hermes-work', 'D:\hermes', 'D:\offline-team', 'C:\SmartzHub')) { [void]$cfgDirs.Add($d) }
  $cfgPath = $null; $envPath = $null
  $seen = @{}
  foreach ($d in $cfgDirs) {
    if (-not $d -or $seen.ContainsKey($d)) { continue }
    $seen[$d] = 1
    if (-not (Test-Dir $d)) { continue }
    $c = Join-Path $d 'config.yaml'
    if (-not $cfgPath -and (Test-Path -LiteralPath $c -PathType Leaf)) { $cfgPath = $c }
    $e = Join-Path $d 'hermes.env'
    if (-not $envPath -and (Test-Path -LiteralPath $e -PathType Leaf)) { $envPath = $e }
  }
  if (-not $cfgPath -and $haveD) {
    foreach ($root in @('D:\hermes-work', 'D:\offline-team')) {
      if (-not (Test-Dir $root)) { continue }
      $f = Get-ChildItem -LiteralPath $root -Recurse -Depth 3 -Filter 'config.yaml' -File -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($f) { $cfgPath = $f.FullName; break }
    }
  }
  if (-not $envPath -and $cfgPath) { $e2 = Join-Path (Split-Path $cfgPath -Parent) 'hermes.env'; if (Test-Path -LiteralPath $e2 -PathType Leaf) { $envPath = $e2 } }
  $cfgPort = 0; $cfgHost = ''; $cfgModelPath = $null; $cfgServerExe = $null; $cfgCtx = ''
  if ($cfgPath) {
    Add-B ('CONFIG-YAML: ' + $cfgPath)
    Add-S ('config.yaml: ' + $cfgPath)
    $keyRx = '(?i)^\s*(-\s*)?[\w.\-]*(model|provider|base_url|baseurl|url|endpoint|context|ctx|max_tokens|port|host|gguf|llama|api_mode)[\w.\-]*\s*:'
    $shown = 0
    $lines = @(Get-Content -LiteralPath $cfgPath -ErrorAction SilentlyContinue)
    foreach ($ln in $lines) {
      if ($ln -match '^\s*#') { continue }
      if ($ln -match $keyRx) {
        if ($shown -lt 40) { Add-B ('  CFG: ' + (Cut (Redact $ln) 170)); $shown++ }
        if ($ln -match '(?i)base_url|baseurl|endpoint|\burl\b') {
          if ($ln -match 'https?://([^/:\s"'']+):(\d+)') { $cfgHost = $Matches[1]; $cfgPort = [int]$Matches[2] }
        }
        if ($ln -match '(?i)context|ctx') { if ($ln -match ':\s*(\d{3,6})\b') { $cfgCtx = $Matches[1] } }
      }
      if (-not $cfgModelPath -and $ln -match '([A-Za-z]:[\\/][^\s"''\r\n]*\.gguf)') { $cfgModelPath = ($Matches[1] -replace '/', '\') }
      if (-not $cfgServerExe -and $ln -match '([A-Za-z]:[\\/][^\s"''\r\n]*llama-server(\.exe)?)') { $cfgServerExe = ($Matches[1] -replace '/', '\') }
    }
    if ($shown -eq 0) { Add-B '  CFG: (no model/provider/base_url/context lines matched)' }
    Add-B ('CFG-PARSED: host=' + $cfgHost + ' port=' + $cfgPort + ' ctx=' + $cfgCtx + ' ggufPath=' + $cfgModelPath + ' serverExe=' + $cfgServerExe)
  } else {
    Add-B 'CONFIG-YAML: NOT FOUND in HERMES_HOME, %USERPROFILE%\.hermes, C:\Users\*\.hermes, LocalAppData\hermes, D:\hermes-work, D:\offline-team, C:\SmartzHub'
    Add-S 'config.yaml: NOT FOUND'
  }
  if ($envPath) { Add-B ('HERMES-ENV: exists at ' + $envPath + ' (contents NOT read)') } else { Add-B 'HERMES-ENV: not found in the same places (contents never read anyway)' }
  Add-S ('hermes.env: ' + $(if ($envPath) { 'exists (not read)' } else { 'not found' }))

  # ---------- 3. llama-server ----------
  Add-B '== 3 LLAMA-SERVER =='
  $runProcs = @(Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" -ErrorAction SilentlyContinue)
  foreach ($rp in $runProcs) { Add-B ('RUNNING llama-server pid=' + $rp.ProcessId + ' cmd=' + (Cut (Redact $rp.CommandLine) 300)) }
  if ($runProcs.Count -eq 0) { Add-B 'RUNNING llama-server: none' }
  $exe = $null
  $cands = New-Object System.Collections.ArrayList
  if ($cfgServerExe) { [void]$cands.Add($(if ($cfgServerExe -match '\.exe$') { $cfgServerExe } else { $cfgServerExe + '.exe' })) }
  foreach ($rp in $runProcs) { if ($rp.ExecutablePath) { [void]$cands.Add($rp.ExecutablePath) } }
  $gc = Get-Command 'llama-server.exe' -ErrorAction SilentlyContinue
  if ($gc) { [void]$cands.Add($gc.Source) }
  foreach ($p in @('D:\hermes-work\llama-server.exe', 'D:\hermes-work\llama.cpp\llama-server.exe', 'D:\hermes-work\bin\llama-server.exe', 'D:\llama.cpp\llama-server.exe', 'D:\llama\llama-server.exe', 'D:\offline-team\llama-server.exe', 'D:\offline-team\bin\llama-server.exe', 'C:\llama.cpp\llama-server.exe', 'C:\llama\llama-server.exe')) { [void]$cands.Add($p) }
  foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { $exe = $c; break } }
  if (-not $exe -and $haveD) {
    foreach ($root in @('D:\hermes-work', 'D:\offline-team', 'D:\')) {
      if (-not (Test-Dir $root)) { continue }
      $f = Get-ChildItem -LiteralPath $root -Recurse -Depth 4 -Filter 'llama-server.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($f) { $exe = $f.FullName; break }
    }
  }
  $exeVer = ''
  if ($exe) {
    Add-B ('LLAMA-SERVER: ' + $exe)
    try {
      New-Item -ItemType Directory -Force -Path $RUN | Out-Null
      $vo = Join-Path $RUN 'ver.out'; $ve = Join-Path $RUN 'ver.err'
      $vp = Start-Process -FilePath $exe -ArgumentList '--version' -WorkingDirectory (Split-Path $exe -Parent) -WindowStyle Hidden -PassThru -RedirectStandardOutput $vo -RedirectStandardError $ve
      if (-not $vp.WaitForExit(20000)) { try { $vp.Kill() } catch {}; $exeVer = '(version call timed out)' }
      else {
        $vt = @(); if (Test-Path $vo) { $vt += @(Get-Content $vo -ErrorAction SilentlyContinue) }; if (Test-Path $ve) { $vt += @(Get-Content $ve -ErrorAction SilentlyContinue) }
        $exeVer = Cut (Redact (($vt | Where-Object { $_ -match 'version|build' } | Select-Object -First 2) -join ' | ')) 200
        if (-not $exeVer) { $exeVer = Cut (Redact (($vt | Select-Object -First 2) -join ' | ')) 200 }
      }
    } catch { $exeVer = 'version error: ' + (Cut (Asc $_.Exception.Message) 120) }
    Add-B ('LLAMA-VERSION: ' + $exeVer)
    Add-S ('llama-server: ' + $exe + ' [' + $exeVer + ']')
  } else {
    Add-B 'LLAMA-SERVER: ABSENT (not downloading llama.cpp; that needs a ruling)'
    Add-S 'llama-server: ABSENT'
  }

  # ---------- 4. model ----------
  Add-B '== 4 MODEL =='
  $modelOk = $null
  $modelCands = New-Object System.Collections.ArrayList
  # ---------- 4a. I:\models inventory (no copy, no move, no download to I:) ----------
  $haveI = Test-Dir 'I:\'
  $iPinPath = $null
  $iQ40 = $false
  $iQ4km = $false
  $iHashed = @{}
  $igg = @()
  Add-B '== 4a I:\models (inventory only; no copy, no move, no write, no download to I:) =='
  if (-not $haveI) { Add-B 'I-DRIVE: ABSENT'; Add-S 'I: ABSENT' }
  elseif (-not (Test-Dir 'I:\models')) { Add-B 'I-MODELS: ABSENT (I: exists)'; Add-S 'I:\models: ABSENT' }
  else {
    $igg = @(Get-ChildItem -LiteralPath 'I:\models' -Recurse -Depth 4 -Filter '*.gguf' -File -ErrorAction SilentlyContinue)
    Add-B ('I-MODELS: ' + $igg.Count + ' gguf file(s)')
    $nList = 0
    foreach ($g in $igg) {
      if ($nList -lt 40) { Add-B ('  I-GGUF: ' + $g.FullName + ' bytes=' + $g.Length); $nList++ }
      $is15 = ($g.Name -like 'qwen2.5-1.5b*') -or ($g.FullName -match '(?i)qwen2\.5-1\.5b')
      if ($is15 -and ($g.Name -like '*q4_0*.gguf')) { $iQ40 = $true }
      if ($is15) {
        $hh = (Get-FileHash -LiteralPath $g.FullName -Algorithm SHA256).Hash.ToLower()
        $iHashed[$g.FullName.ToLower()] = $hh
        Add-B ('  I-1.5B-HASH: ' + $g.FullName + ' bytes=' + $g.Length + ' sha256=' + $hh)
        if ($hh -eq $PIN_SHA) { $iQ4km = $true; $iPinPath = $g.FullName }
      }
    }
    if ($igg.Count -gt 40) { Add-B ('  I-GGUF: ... ' + ($igg.Count - 40) + ' more not listed') }
    Add-B ('I-1.5B-PRESENT: q4_k_m=' + $(if ($iQ4km) { 'YES ' + $iPinPath } else { 'NO' }) + ' ; q4_0=' + $(if ($iQ40) { 'YES' } else { 'NO' }) + ' (kit models.json accepts *q4_0* only; Hermes pin is q4_k_m)')
    Add-S ('I:\models 1.5B: q4_k_m=' + $(if ($iQ4km) { 'YES' } else { 'NO' }) + ' q4_0=' + $(if ($iQ40) { 'YES' } else { 'NO' }))
    Add-B 'KIT-MODELS expected vs found (offline-kit-001 offline-team/tools/models.json; all seats use file_pattern *q4_0*.gguf under I:\models):'
    $kit = @(
      @{ seat = 'triage'; dir = 'qwen2.5-0.5b-instruct*'; file = '*q4_0*.gguf'; role = 'Runner triage -- routing only' },
      @{ seat = 'drafter'; dir = 'qwen2.5-1.5b-instruct*'; file = '*q4_0*.gguf'; role = 'Drafter -- drafting and note work' },
      @{ seat = 'verify-rec'; dir = 'qwen2.5-1.5b-instruct*'; file = '*q4_0*.gguf'; role = 'Records verification -- dual-wording union' },
      @{ seat = 'verify-code'; dir = 'qwen3-4b*'; file = '*q4_0*.gguf'; role = 'Code verification -- the only arm at the absolute bar' },
      @{ seat = 'resident'; dir = 'qwen2.5-1.5b-instruct*'; file = '*q4_0*.gguf'; role = 'Resident brain (Hermes) -- kit lists *q4_0*; Hermes pin is q4_k_m' }
    )
    foreach ($k in $kit) {
      $hits = New-Object System.Collections.ArrayList
      foreach ($g in $igg) {
        if (-not ($g.Name -like $k.file)) { continue }
        $pathHit = $false
        foreach ($seg in $g.FullName.Split('\')) { if ($seg -like $k.dir) { $pathHit = $true } }
        if (-not $pathHit -and ($g.Name -like $k.dir)) { $pathHit = $true }
        if ($pathHit) { [void]$hits.Add($g.FullName + ' bytes=' + $g.Length) }
      }
      Add-B ('  EXPECTED seat=' + $k.seat + ' dir=' + $k.dir + ' file=' + $k.file)
      if ($hits.Count -eq 0) { Add-B '    FOUND: none' } else { foreach ($h in $hits) { Add-B ('    FOUND: ' + $h) } }
    }
    Add-S ('kit I:\models: triage 0.5B q4_0=' + $(if ($igg | Where-Object { $_.Name -like '*q4_0*.gguf' -and ($_.Name -like 'qwen2.5-0.5b*' -or $_.FullName -match '(?i)qwen2\.5-0\.5b') }) { 'YES' } else { 'NO' }) + ' ; verify-code qwen3-4b q4_0=' + $(if ($igg | Where-Object { $_.Name -like '*q4_0*.gguf' -and ($_.Name -like 'qwen3-4b*' -or $_.FullName -match '(?i)qwen3-4b') }) { 'YES' } else { 'NO' }))
  }

  if ($cfgModelPath) { [void]$modelCands.Add($cfgModelPath) }
  foreach ($rp in $runProcs) { if ($rp.CommandLine -match '-m\s+"?([A-Za-z]:[^"\r\n]*?\.gguf)') { [void]$modelCands.Add($Matches[1]) } }
  [void]$modelCands.Add((Join-Path $WORK ('models\' + $PIN_FILE)))
  if ($haveD) {
    foreach ($root in @('D:\hermes-work', 'D:\offline-team', 'D:\models', 'D:\')) {
      if (-not (Test-Dir $root)) { continue }
      $gg = @(Get-ChildItem -LiteralPath $root -Recurse -Depth 4 -Filter '*.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 10)
      foreach ($g in $gg) { [void]$modelCands.Add($g.FullName) }
      if ($gg.Count -gt 0 -and $root -ne 'D:\') { break }
    }
  }
  if ($haveI) {
    if ($iPinPath) { [void]$modelCands.Add($iPinPath) }
    foreach ($root in @('I:\models', 'I:\hermes-work', 'I:\offline-team')) {
      if (-not (Test-Dir $root)) { continue }
      $gg = @(Get-ChildItem -LiteralPath $root -Recurse -Depth 4 -Filter '*.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 10)
      foreach ($g in $gg) { [void]$modelCands.Add($g.FullName) }
    }
  }
  $seenM = @{}
  foreach ($m in $modelCands) {
    if (-not $m -or $seenM.ContainsKey($m.ToLower())) { continue }
    $seenM[$m.ToLower()] = 1
    if (-not (Test-Path -LiteralPath $m -PathType Leaf)) { Add-B ('MODEL-CAND: absent ' + $m); continue }
    $fi = Get-Item -LiteralPath $m
    Add-B ('MODEL-CAND: found ' + $m + ' bytes=' + $fi.Length)
    if ($fi.Length -ne $PIN_SIZE) { Add-B '  size differs from pin; not hashing, not using'; continue }
    if ($iHashed.ContainsKey($m.ToLower())) { $hh = $iHashed[$m.ToLower()] } else { $hh = (Get-FileHash -LiteralPath $m -Algorithm SHA256).Hash.ToLower() }
    if ($hh -eq $PIN_SHA) { Add-B '  SHA256 matches pin (using in place; not copied or moved)'; $modelOk = $m; break }
    else { Add-B ('  SHA256 MISMATCH got ' + $hh + ' (not used, not deleted)') }
  }
  if ($cfgModelPath) { Add-B ('MODEL-EXPECTED-BY-CONFIG: ' + $cfgModelPath + ' present=' + (Test-Path -LiteralPath $cfgModelPath -PathType Leaf)) }
  $dlState = ''
  if (-not $modelOk) {
    $target = Join-Path $WORK ('models\' + $PIN_FILE)
    if ($cfgModelPath -and $cfgModelPath -match '^[Dd]:\\') { $target = $cfgModelPath }
    $part = $target + '.part'
    $partLen = 0; if (Test-Path -LiteralPath $part) { $partLen = (Get-Item -LiteralPath $part).Length }
    if (-not $haveD) { $dlState = 'D: absent, no download'; Add-B $dlState }
    elseif (($dFreeGB * 1GB + $partLen) -lt 4GB) { $dlState = 'D: free < 4 GB, no download'; Add-B $dlState }
    else {
      Add-B ('DOWNLOAD: pinned URL -> ' + $part + ' (D: only, never I:; resume from ' + $partLen + ' bytes, cap ' + $DL_CAP_S + 's)')
      $dlStatus = 'error'
      try {
        New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
        if ($partLen -gt $PIN_SIZE) { Remove-Item -LiteralPath $part -Force; $partLen = 0 }
        $req = [Net.HttpWebRequest]::Create($PIN_URL)
        $req.UserAgent = 'brain-up-002'; $req.Timeout = 60000; $req.ReadWriteTimeout = 60000
        if ($partLen -gt 0) { $req.AddRange([int64]$partLen) }
        $resp = $req.GetResponse()
        $mode = [IO.FileMode]::Append
        if ($partLen -gt 0 -and [int]$resp.StatusCode -ne 206) { $mode = [IO.FileMode]::Create; $partLen = 0; Add-B '  server ignored range, restarting from 0' }
        if ($partLen -eq 0) { $mode = [IO.FileMode]::Create }
        $fs = New-Object IO.FileStream($part, $mode, [IO.FileAccess]::Write)
        $rs = $resp.GetResponseStream()
        $buf = New-Object byte[] 1048576
        $swDl = [Diagnostics.Stopwatch]::StartNew()
        $timedOut = $false
        try {
          while (($n = $rs.Read($buf, 0, $buf.Length)) -gt 0) {
            $fs.Write($buf, 0, $n)
            if ($swDl.Elapsed.TotalSeconds -gt $DL_CAP_S) { $timedOut = $true; break }
          }
        } finally { $fs.Close(); $rs.Close(); $resp.Close() }
        $gotLen = (Get-Item -LiteralPath $part).Length
        Add-B ('  downloaded so far=' + $gotLen + ' of ' + $PIN_SIZE + ' in ' + [int]$swDl.Elapsed.TotalSeconds + 's')
        if ($gotLen -eq $PIN_SIZE) { $dlStatus = 'complete' } elseif ($timedOut) { $dlStatus = 'partial' } else { $dlStatus = 'short' }
      } catch { $dlStatus = 'error'; Add-B ('  download error: ' + (Cut (Asc $_.Exception.Message) 200) + ' (part kept for resume)') }
      if ($dlStatus -eq 'complete') {
        $hh = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash.ToLower()
        if ($hh -eq $PIN_SHA) { Move-Item -LiteralPath $part -Destination $target -Force; $modelOk = $target; $dlState = 'downloaded and verified'; Add-B ('  SHA256 verified, saved ' + $target) }
        else { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue; $dlState = 'FAIL sha mismatch'; Add-B ('  SHA256 MISMATCH got ' + $hh + ' ; part deleted'); Set-Verdict 'FAIL' 'downloaded model failed sha256 check (part deleted)' 'do not use; re-check network path and the pin' }
      } else { $dlState = 'download ' + $dlStatus + ' (part kept; resend with a new job_id to resume)' }
    }
  }
  if ($modelOk) { Add-S ('model: OK ' + $modelOk + ' sha ' + $PIN_SHA.Substring(0, 12) + ' size ' + $PIN_SIZE) }
  else { Add-S ('model: NOT READY (' + $dlState + ')') }
  if ($modelOk -and $cfgModelPath -and ($modelOk -ne $cfgModelPath)) { Add-B ('NOTE: config expects ' + $cfgModelPath + ' but verified file is ' + $modelOk + ' (config NOT changed; zoran-mini to rule)') }

  # ---------- 5. start + test ----------
  Add-B '== 5 LOAD TEST =='
  $ctx = 0
  if ($freeMB -ge 2500) { $ctx = 4096 } elseif ($freeMB -ge 1500) { $ctx = 2048 }
  Add-B ('AUTO-CTX: freeMB=' + $freeMB + ' -> ctx=' + $ctx + ' (4096 if >=2500, 2048 if >=1500, else no start)')
  $baseUrl = $null; $mode = ''
  if ($cfgPort -gt 0 -and ($cfgHost -eq '127.0.0.1' -or $cfgHost -eq 'localhost')) {
    try { $hr = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 ('http://127.0.0.1:' + $cfgPort + '/health'); if ($hr.StatusCode -eq 200) { $baseUrl = 'http://127.0.0.1:' + $cfgPort; $mode = 'existing' } } catch {}
  }
  if (-not $baseUrl) {
    try { $hr = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 'http://127.0.0.1:18083/health'; if ($hr.StatusCode -eq 200) { $baseUrl = 'http://127.0.0.1:18083'; $mode = 'existing' } } catch {}
  }
  $loadSec = 0; $peakMB = 0
  if ($mode -eq 'existing') {
    Add-B ('Configured/known server already answering at ' + $baseUrl + ' ; testing it, not starting another')
  } elseif (-not $exe) {
    Set-Verdict 'SKIP' 'llama-server.exe ABSENT (no download without a ruling)' 'Hub to rule on providing the pinned llama.cpp build; model step reported above'
  } elseif (-not $modelOk) {
    Set-Verdict 'SKIP' ('model not ready: ' + $dlState) 'get the verified model onto D: first'
  } elseif ($ctx -eq 0) {
    Set-Verdict 'SKIP' ('free RAM ' + $freeMB + ' MB is below 1500 MB; not starting the brain') 'free memory first (close browser/other apps) or add pagefile headroom on D:; need about 2.5 GB free for -c 4096, about 1.5 GB for -c 2048'
  } else {
    $tl = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Parse('127.0.0.1'), 0)
    $tl.Start(); $port = ([Net.IPEndPoint]$tl.LocalEndpoint).Port; $tl.Stop()
    if ($port -eq $cfgPort) { $tl = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Parse('127.0.0.1'), 0); $tl.Start(); $port = ([Net.IPEndPoint]$tl.LocalEndpoint).Port; $tl.Stop() }
    New-Item -ItemType Directory -Force -Path $RUN | Out-Null
    $so = Join-Path $RUN 'server.out'; $se = Join-Path $RUN 'server.err'
    Remove-Item $so, $se -Force -ErrorAction SilentlyContinue
    $argStr = '-m "' + $modelOk + '" -c ' + $ctx + ' -t ' + $cores + ' -np 1 --host 127.0.0.1 --port ' + $port
    Add-B ('START: ' + $exe + ' ' + $argStr)
    $swSrv = [Diagnostics.Stopwatch]::StartNew()
    $serverProc = Start-Process -FilePath $exe -ArgumentList $argStr -WorkingDirectory (Split-Path $exe -Parent) -WindowStyle Hidden -PassThru -RedirectStandardOutput $so -RedirectStandardError $se
    $baseUrl = 'http://127.0.0.1:' + $port; $mode = 'started'
    $healthy = $false
    while ($swSrv.Elapsed.TotalSeconds -lt 180) {
      Start-Sleep -Seconds 2
      try { $serverProc.Refresh(); if ($serverProc.WorkingSet64 / 1MB -gt $peakMB) { $peakMB = [int]($serverProc.WorkingSet64 / 1MB) } } catch {}
      if ($serverProc.HasExited) { break }
      try { $hr = Invoke-WebRequest -UseBasicParsing -TimeoutSec 4 ($baseUrl + '/health'); if ($hr.StatusCode -eq 200) { $healthy = $true; break } } catch {}
    }
    $loadSec = [math]::Round($swSrv.Elapsed.TotalSeconds, 1)
    if (-not $healthy) {
      $why = 'server did not become healthy'
      if ($serverProc.HasExited) { $why = 'server exited early, exit code ' + $serverProc.ExitCode } else { $why = 'server not healthy within 180 s' }
      Add-B ($why + '; last server log lines:')
      foreach ($f in @($se, $so)) { if (Test-Path $f) { foreach ($t in @(Get-Content $f -Tail 8 -ErrorAction SilentlyContinue)) { Add-B ('  LOG: ' + (Cut (Redact $t) 200)) } } }
      Set-Verdict 'FAIL' $why ('at -c ' + $ctx + ' with ' + $freeMB + ' MB free it did not load: needs pagefile headroom or free memory; check log lines above')
      $baseUrl = $null
    } else { Add-B ('HEALTH ok after ' + $loadSec + ' s on port ' + $port) }
  }
  if ($baseUrl) {
    $reqBody = '{"prompt":"Say hello in five words.","n_predict":32,"temperature":0,"cache_prompt":false}'
    $t0 = Get-Date
    try {
      $remain = 240
      $rr = Invoke-RestMethod -Method Post -Uri ($baseUrl + '/completion') -Body $reqBody -ContentType 'application/json' -TimeoutSec $remain
      $wall = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
      $txt = Cut (Asc ([string]$rr.content)) 160
      $tps = ''; $pps = ''; $pn = ''
      if ($rr.timings) { $tps = [string][math]::Round([double]$rr.timings.predicted_per_second, 2); $pps = [string][math]::Round([double]$rr.timings.prompt_per_second, 2); $pn = [string]$rr.timings.predicted_n }
      if ($serverProc) { try { $serverProc.Refresh(); $peakMB = [int]([math]::Max($peakMB, $serverProc.PeakWorkingSet64 / 1MB)) } catch {} }
      Add-B ('COMPLETION: wall=' + $wall + 's predicted_n=' + $pn + ' tok/s=' + $tps + ' prompt_tok/s=' + $pps)
      Add-B ('REPLY: ' + $txt)
      $ctxTxt = $ctx; if ($mode -eq 'existing') { $ctxTxt = 'n/a(existing)' }
      if ($txt.Length -gt 0) {
        $slow = ''
        if ($tps -ne '' -and [double]$tps -lt 2) { $slow = ' Slow (<2 tok/s): use for batch/background work.' }
        Set-Verdict 'PASS' ('brain answered; mode=' + $mode + ' ctx=' + $ctxTxt + ' load=' + $loadSec + 's tok/s=' + $tps + ' peakWS=' + $peakMB + 'MB') ('ok at -c ' + $ctxTxt + ' with ' + $freeMB + ' MB free before load.' + $slow)
      } else { Set-Verdict 'FAIL' 'completion returned empty text' 'server up but empty reply; check server.err in D:\hermes-work\brain-up-002-run' }
    } catch { Set-Verdict 'FAIL' ('completion request failed: ' + (Cut (Asc $_.Exception.Message) 160)) 'server loaded but did not answer in time; likely too slow or memory-starved (swapping)' }
    if ($mode -eq 'existing') {
      $ep = Get-Process llama-server -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($ep) { Add-B ('EXISTING server pid=' + $ep.Id + ' workingSetMB=' + [int]($ep.WorkingSet64 / 1MB) + ' (left running, untouched)') }
    }
  }
}
catch {
  Add-B ('SCRIPT ERROR: ' + (Cut (Asc $_.Exception.Message) 240) + ' at line ' + $_.InvocationInfo.ScriptLineNumber)
  Set-Verdict 'FAIL' ('script error: ' + (Cut (Asc $_.Exception.Message) 120)) 'see SCRIPT ERROR line'
}
finally {
  # ---------- 6. stop ONLY what we started ----------
  if ($serverProc) {
    try {
      if (-not $serverProc.HasExited) { $serverProc.Kill(); [void]$serverProc.WaitForExit(15000) }
      Add-B ('STOPPED our llama-server pid=' + $serverProc.Id + ' exited=' + $serverProc.HasExited)
    } catch { Add-B ('stop error: ' + (Cut (Asc $_.Exception.Message) 120)) }
  }
}

if (-not $script:reco) { $script:reco = 'none' }
$head = @()
$head += 'BRAIN-UP-002 SUMMARY'
$head += ('BRAIN-UP: ' + $script:verdict + ' - ' + $script:reason)
$head += ('RECOMMENDATION: ' + $script:reco)
foreach ($x in $S) { $head += ('  ' + $x) }
$head += ('elapsed=' + [int]$swAll.Elapsed.TotalSeconds + 's ; log copy: ' + $LOGFILE + ' ; no config/task/pagefile/PATH/Syncthing changes made')
$head += '----- detail -----'
$all = @($head) + @($B) + @('BRAIN-UP-002 END')
$text = ($all -join "`r`n")
if ($text.Length -gt 9500) { $text = $text.Substring(0, 9500) + "`r`n...[truncated by script]" }
if ($haveD) { try { New-Item -ItemType Directory -Force -Path $WORK | Out-Null; Set-Content -LiteralPath $LOGFILE -Value $text -Encoding ASCII } catch {} }
$text
