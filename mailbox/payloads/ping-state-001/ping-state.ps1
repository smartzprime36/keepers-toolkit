# ping-state.ps1 -- down-box vs dead-road discriminator (Claude review, Nov 30).
Write-Output "=== PING-STATE ==="
Write-Output ("t=" + (Get-Date).ToString("o"))
Write-Output ("boot=" + (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString("o"))
$svc = Get-Service -Name "Tailscale" -ErrorAction SilentlyContinue
Write-Output ("tailscale_service=" + $(if ($svc) { $svc.Status.ToString() + " start=" + $svc.StartType.ToString() } else { "absent" }))
$sshd = Get-Service -Name "sshd" -ErrorAction SilentlyContinue
Write-Output ("sshd_service=" + $(if ($sshd) { $sshd.Status.ToString() + " start=" + $sshd.StartType.ToString() } else { "absent" }))
$tf = & typeperf.exe "\Memory\Commit Limit" "\Memory\Committed Bytes" -sc 1 2>&1 | Out-String
Write-Output $tf
Write-Output "PING-STATE-OK"
