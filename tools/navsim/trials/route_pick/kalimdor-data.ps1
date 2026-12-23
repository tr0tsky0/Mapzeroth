# Switch the local Kalimdor ground data: kalimdor-data.ps1 40 (trial) or 60 (as before). Then /reload.
param([Parameter(Mandatory = $true)][ValidateSet("40", "60")][string]$Areas)
$nav = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "../../../navdata"))
foreach ($d in "", "Rough1", "Rough2") {
    $name = "Mapzeroth-Dev_NavKalimdor$d"
    $from = Join-Path $PSScriptRoot "navdata_r$Areas/$name"
    if (-not (Test-Path "$from/NavDone.lua")) { throw "missing $from" }
    robocopy $from (Join-Path $nav $name) /MIR /IS /IT /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "copying $name failed ($LASTEXITCODE)" }
}
Write-Output "Kalimdor: $Areas yd areas in place"
exit 0
