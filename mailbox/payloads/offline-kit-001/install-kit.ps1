# install-kit.ps1 -- mailbox entry for offline-kit-001. ASCII only.
# The kit archive rides the road as base64 text (the GitHub snapshot lane is
# UTF-8 only). Decodes it, verifies its SHA-256, expands it, and hands over to
# the kit's own deploy-kit.ps1.
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$zipSha = "6bff63db36d2b495f39186723e52f463612d9df3ad71be45f63179e487489caf"
$b64 = Join-Path $here "offline-kit.zip.b64"
$zip = Join-Path $here "offline-kit.zip"
[System.IO.File]::WriteAllBytes($zip, [System.Convert]::FromBase64String((Get-Content $b64 -Raw)))
$h = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($h -ne $zipSha) { Write-Output "KIT-FAIL: zip hash mismatch ($h)"; exit 1 }
$dest = Join-Path $here "kit-tree"
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath $dest -Force
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest "deploy-kit.ps1")
