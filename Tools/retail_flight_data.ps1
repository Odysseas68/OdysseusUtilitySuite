<#
.SYNOPSIS
Opens the Retail flight timing and taxi routing maintenance menus.
#>
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot

$menu = [ordered]@{
    '1' = 'Flight Times Manager'
    '2' = 'Taxi Routes Manager'
    '3' = 'Help'
    '0' = 'Exit'
}

while ($true) {
    Write-Host '============================================================' -ForegroundColor DarkGray
    Write-Host '                  ODYSSEUS UTILITY SUITE' -ForegroundColor Magenta
    Write-Host '                  Retail Flight Data Manager' -ForegroundColor Magenta
    Write-Host '============================================================' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host ' Client scope: RETAIL ONLY' -ForegroundColor Cyan
    Write-Host ' Production changes require explicit approval.' -ForegroundColor Yellow
    Write-Host " Development repository  $repository" -ForegroundColor DarkGray
    Write-Host ''
    foreach ($item in $menu.GetEnumerator()) {
        Write-Host " [$($item.Key)] " -ForegroundColor Magenta -NoNewline
        Write-Host $item.Value -ForegroundColor White
    }
    Write-Host ' Select an option: ' -ForegroundColor Cyan -NoNewline
    $choice = Read-Host
    if ($null -eq $choice -or $choice -eq '0') { exit 0 }
    try {
        switch ($choice) {
            '1' { & (Join-Path $PSScriptRoot 'retail_flight_times.ps1') -AsSubmenu }
            '2' { & (Join-Path $PSScriptRoot 'retail_taxi_routes.ps1') -AsSubmenu }
            '3' {
                Write-Host ' RETAIL FLIGHT DATA HELP' -ForegroundColor Cyan
                Write-Host ' Flight Times uses OUS timing exports and maintains Data/FlightData.lua.'
                Write-Host ' Taxi Routes uses wow.export CSVs and maintains Data/FlightRoutingDB.lua.'
                Write-Host ' Both workflows require review and explicit production confirmation.'
            }
            default { Write-Host 'WARNING: Choose one of the displayed menu options.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
}
