# hello-mailbox.ps1 -- canary payload for the mailbox road. Proves a job
# crossed the mailbox, ran on the laptop, and the log came back.
# Hub, Nov 28, 2026. ASCII only. No side effects beyond its own hello file.
$work = "D:\mailbox"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$os = Get-CimInstance Win32_OperatingSystem
$free = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$line = "HELLO FROM THE LAPTOP -- mailbox canary ran on $env:COMPUTERNAME as $env:USERNAME at $(Get-Date -Format o); free RAM $free GB; OS $($os.Caption)"
Set-Content -Path (Join-Path $work "canary-hello.txt") -Value $line -Encoding ASCII
Write-Output $line
Write-Output "CANARY-OK"
