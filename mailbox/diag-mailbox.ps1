# diag-mailbox.ps1 -- read-only mailbox road diagnosis (Hub, Nov 28, 2026). ASCII only.
# Writes D:\mailbox\diag-report.txt. Changes nothing.
$out = @()
$out += "DIAG $(Get-Date -Format o)"
$out += "computer=$env:COMPUTERNAME user=$env:USERNAME"
$task = schtasks /query /tn MailboxPoller /v /fo list 2>&1 | Select-String "Last Run Time|Last Result|Next Run Time|Status|Task To Run"
foreach ($l in $task) { $out += "task: $($l.Line.Trim())" }
$cur = "D:\mailbox\cursor.txt"
if (Test-Path $cur) { $out += "cursor.txt = '$((Get-Content $cur -Raw).Trim())'" } else { $out += "cursor.txt MISSING" }
$can = "D:\mailbox\canary-hello.txt"
if (Test-Path $can) { $out += "canary-hello.txt EXISTS:"; $out += (Get-Content $can -Raw) } else { $out += "canary-hello.txt MISSING" }
$jobs = "D:\mailbox\jobs"
if (Test-Path $jobs) {
    $out += "jobs dir:"
    Get-ChildItem $jobs -Directory | ForEach-Object {
        $names = (Get-ChildItem $_.FullName -File | Select-Object -ExpandProperty Name) -join ", "
        $out += "  job $($_.Name) mtime $($_.LastWriteTime.ToString('s')) files: $names"
    }
} else { $out += "jobs dir MISSING" }
if (Test-Path "D:\mailbox\poller.lock") { $out += "poller.lock EXISTS mtime $((Get-Item 'D:\mailbox\poller.lock').LastWriteTime.ToString('s'))" } else { $out += "poller.lock absent" }
$out += "powershell processes: $(@(Get-Process powershell -ErrorAction SilentlyContinue).Count)"
($out -join "`r`n") | Set-Content "D:\mailbox\diag-report.txt" -Encoding ASCII
