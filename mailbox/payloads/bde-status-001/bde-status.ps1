# bde-status.ps1 -- mailbox job: report D: BitLocker state + pagefile facts.
$bde = & manage-bde.exe -status D: 2>&1 | Out-String
Write-Output $bde
$mm = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
Write-Output ("PagingFiles: " + ((Get-ItemProperty $mm).PagingFiles -join ' | '))
Write-Output ("pagefile-D-exists: " + (Test-Path 'D:\pagefile.sys'))
Write-Output ("pagefile-C-exists: " + (Test-Path 'C:\pagefile.sys'))
Write-Output "BDE-STATUS-OK"
