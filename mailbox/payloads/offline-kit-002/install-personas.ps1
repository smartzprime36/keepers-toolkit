# install-personas.ps1 -- mailbox entry for offline-kit-002. ASCII only.
# Decodes the base64 persona-kit archive, verifies its SHA-256, expands it,
# and hands over to deploy-personas.ps1.
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$zipSha = "d5a66ae59b5fa5e1ad42b7b51ded070cb078c4a236bbf35942be076cbf30f9b7"
$b64 = Join-Path $here "persona-kit.zip.b64"
$zip = Join-Path $here "persona-kit.zip"
[System.IO.File]::WriteAllBytes($zip, [System.Convert]::FromBase64String((Get-Content $b64 -Raw)))
$h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($h -ne $zipSha) { Write-Output "KIT-FAIL: zip hash mismatch ($h)"; exit 1 }
$dest = Join-Path $here "persona-tree"
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath $dest -Force
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest "deploy-personas.ps1")
