# swap-poller.ps1 -- mailbox job entry: arms the poller v2 swap. ASCII only.
# Runs inside the CURRENT poller's job cycle, so it cannot replace the poller file
# itself. It stages the new poller as D:\mailbox\mailbox-poller.ps1.new, copies the
# apply script to D:\mailbox\swap-apply.ps1, and registers a one-time task
# (PollerSwap, +2 minutes) that performs the replace between polls and self-deletes.
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$new = Join-Path $here "mailbox-poller-v2.ps1"
if (-not (Test-Path $new)) { Write-Output "SWAP-FAIL: mailbox-poller-v2.ps1 not in the job folder"; exit 1 }
$expect = (Get-FileHash $new -Algorithm SHA256).Hash.ToLower()
Copy-Item $new "D:\mailbox\mailbox-poller.ps1.new" -Force
Copy-Item (Join-Path $here "swap-apply.ps1") "D:\mailbox\swap-apply.ps1" -Force
$st = (Get-Date).AddMinutes(2).ToString("HH:mm")
& schtasks /create /tn PollerSwap /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\mailbox\swap-apply.ps1" /sc once /st $st /f | Out-Null
Write-Output "SWAP-ARMED: poller v2 staged (sha256 $expect), PollerSwap task fires at $st. Result lands in D:\mailbox\swap-result.txt and C:\SmartzHub\logs\swap-result.txt."
exit 0
