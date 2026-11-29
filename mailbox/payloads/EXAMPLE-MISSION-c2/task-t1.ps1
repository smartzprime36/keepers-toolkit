# task-t1.ps1 -- example mission task. Contract: takes -OutPath, writes only there,
# exits 0 on success. ASCII only.
param([Parameter(Mandatory=$true)][string]$OutPath)
$lines = @(
    "# Example mission task output",
    "computer=$env:COMPUTERNAME user=$env:USERNAME",
    "time=$((Get-Date).ToUniversalTime().ToString('s'))Z",
    "free_ram_gb=$([math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 2))",
    "EXAMPLE-TASK-OK"
)
($lines -join "`r`n") | Set-Content -Path $OutPath -Encoding ASCII
exit 0
