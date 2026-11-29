# box-state.ps1 -- non-elevated box witness via the mailbox road.
Write-Output "=== BOX-STATE ==="
Write-Output ("host=" + $env:COMPUTERNAME + " user=" + $env:USERNAME)
$tf = & typeperf.exe "\Memory\Commit Limit" "\Memory\Committed Bytes" "\Memory\Available MBytes" -sc 1 2>&1 | Out-String
Write-Output $tf
foreach ($n in @("llama-server","syncthing","Grok Bot","powershell")) {
  $p = Get-Process -Name $n -ErrorAction SilentlyContinue
  Write-Output ("proc " + $n + ": " + $(if ($p) { ($p | Measure-Object).Count } else { 0 }))
}
$dt = & schtasks.exe /Query /TN DecryptD /V /FO LIST 2>&1 | Out-String
Write-Output $dt
Write-Output "BOX-STATE-OK"
