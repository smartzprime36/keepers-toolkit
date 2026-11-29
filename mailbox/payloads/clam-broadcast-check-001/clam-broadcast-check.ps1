# Mailbox CHECK entry for the CLAM broadcast lane - AltQuick Desk, Nov 29 2026.
# Proves the payload set on the box: files present (hash-pinned by the job
# manifest), python present, tx.txt coherent. Broadcasts NOTHING.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
Write-Output "CLAM-BROADCAST-CHECK starting in $PSScriptRoot"
foreach ($f in @("broadcast4.py", "clam_tx_check.py", "tx.txt")) {
    if (-not (Test-Path $f)) { throw "missing payload file: $f" }
    Write-Output ("present: {0} ({1} bytes)" -f $f, (Get-Item $f).Length)
}
$py = (Get-Command python -ErrorAction Stop).Source
Write-Output "python: $py"
& python clam_tx_check.py tx.txt
if ($LASTEXITCODE -ne 0) { throw "clam_tx_check failed with exit $LASTEXITCODE" }
Write-Output "CLAM-BROADCAST-CHECK-OK"
