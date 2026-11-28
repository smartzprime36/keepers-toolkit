# swap-apply.ps1 -- replaces the live mailbox poller with the staged v2. ASCII only.
# Fired once by the PollerSwap task between polls. Retries the move for up to ~5
# minutes (the live file is only held while a poll is running), verifies the hash
# of what landed, writes the result to D:\mailbox\swap-result.txt and to the
# Syncthing scope (C:\SmartzHub\logs\) so the hub can read the verdict, then
# deletes its own task.
$ErrorActionPreference = "Continue"
$src = "D:\mailbox\mailbox-poller.ps1.new"
$dst = "D:\mailbox\mailbox-poller.ps1"
$result = "SWAP-FAIL: never attempted"
for ($i = 0; $i -lt 15; $i++) {
    try {
        Move-Item $src $dst -Force -ErrorAction Stop
        $h = (Get-FileHash $dst -Algorithm SHA256).Hash.ToLower()
        $result = "SWAP-DONE $(Get-Date -Format o) poller sha256=$h"
        break
    } catch {
        $result = "SWAP-RETRY $($i + 1): $($_.Exception.Message)"
        Start-Sleep -Seconds 20
    }
}
if ($result -match "SWAP-RETRY") { $result = "SWAP-FAIL after 15 tries: $result" }
$result | Set-Content "D:\mailbox\swap-result.txt" -Encoding ASCII
New-Item -ItemType Directory -Force -Path "C:\SmartzHub\logs" | Out-Null
$result | Set-Content "C:\SmartzHub\logs\swap-result.txt" -Encoding ASCII
& schtasks /delete /tn PollerSwap /f | Out-Null
