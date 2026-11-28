# install-net.ps1 -- mailbox entry for offline-kit-003. ASCII only.
# Decodes the base64 net-kit archive, verifies its SHA-256, expands it, and
# hands over to deploy-net.ps1.
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$zipSha = "755770132da6dd2288a9406e843aa74bb9b0281a46b06bc1908315aa177e48cc"
$b64 = Join-Path $here "net-kit.zip.b64"
$zip = Join-Path $here "net-kit.zip"
[System.IO.File]::WriteAllBytes($zip, [System.Convert]::FromBase64String((Get-Content $b64 -Raw)))
$h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($h -ne $zipSha) { Write-Output "KIT-FAIL: zip hash mismatch ($h)"; exit 1 }
$dest = Join-Path $here "net-tree"
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath $dest -Force
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest "deploy-net.ps1")
