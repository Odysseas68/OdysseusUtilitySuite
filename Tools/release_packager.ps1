<#
.SYNOPSIS
Previews, creates and validates local OUS release packages.
.PARAMETER OutputDirectory
Overrides release/ with an isolated location under the checkout's tmp directory.
#>
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$toolPath = Join-Path $PSScriptRoot 'package_release.py'
$releaseDirectory = if ($OutputDirectory) {
    $OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
    $OutputDirectory
} else { Join-Path $repository 'release' }

function Read-ConsoleInput([string]$Message) {
    Write-Host " $Message " -ForegroundColor Cyan -NoNewline
    Read-Host
}

function Show-Title([string]$Title) {
    Write-Host '============================================================' -ForegroundColor DarkGray
    Write-Host '                  ODYSSEUS UTILITY SUITE' -ForegroundColor Magenta
    Write-Host $Title -ForegroundColor Magenta
    Write-Host '============================================================' -ForegroundColor DarkGray
}

function Show-Section([string]$Title) {
    Write-Host ''
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host ' ----------------------------------------------------------' -ForegroundColor DarkGray
}

function Show-Value([string]$Label, [string]$Value, [ConsoleColor]$Color = 'White') {
    Write-Host (' {0,-24} {1}' -f $Label, $Value) -ForegroundColor $Color
}

function Show-Option([string]$Number, [string]$Label) {
    Write-Host " [$Number] " -ForegroundColor Magenta -NoNewline
    Write-Host $Label -ForegroundColor White
}

function Invoke-PackageTool([string[]]$ToolArguments) {
    # Python supplies every selection and validation result.
    $ErrorActionPreference = 'Continue'
    $output = & $pythonPath -B $toolPath @ToolArguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw (($output | Out-String).Trim()) }
    return (($output -join [Environment]::NewLine) | ConvertFrom-Json)
}

function Format-Count([long]$Number) {
    return $Number.ToString('N0', [Globalization.CultureInfo]::InvariantCulture)
}

function Show-AddonInformation($Metadata) {
    $retail = $Metadata.retail_interfaces -join ', '
    $forever = $Metadata.forever_interfaces -join ', '
    Show-Value 'Addon version' $Metadata.version
    Show-Value 'Retail interface' $(if ($retail) { $retail } else { 'Unavailable' })
    Show-Value 'Forever interface' $(if ($forever) { $forever } else { 'Unavailable' })
}

function Show-List([string]$Heading, [object[]]$Items) {
    Show-Section $Heading
    if (-not $Items.Count) {
        Write-Host ' None recorded.' -ForegroundColor DarkGray
        return
    }
    foreach ($item in $Items) { Write-Host " $item" -ForegroundColor White }
}

function Show-Validation($Report) {
    Show-Section 'VALIDATION'
    foreach ($result in $Report.validation) { Write-Host " $result" -ForegroundColor Green }
    foreach ($warning in $Report.warnings) { Write-Host " WARNING: $warning" -ForegroundColor Yellow }
}

function Show-FilePages([object[]]$Files) {
    Show-Section 'PRODUCTION FILES'
    $pageSize = 12
    for ($i = 0; $i -lt $Files.Count; $i++) {
        if ($i -gt 0 -and $i % $pageSize -eq 0) {
            $entry = Read-ConsoleInput "Showing $i of $($Files.Count). Enter for more, CANCEL to return"
            if ($null -eq $entry -or $entry -eq 'CANCEL') { return }
        }
        Write-Host (' {0,12}  {1}' -f (Format-Count $Files[$i].bytes), $Files[$i].path) -ForegroundColor White
    }
}

function Get-Preview {
    $arguments = @('--preview')
    if ($OutputDirectory) { $arguments += @('--output-dir', $OutputDirectory) }
    return (Invoke-PackageTool $arguments)
}

function Show-Preview($Report) {
    Show-Section 'PRODUCTION PREVIEW'
    Show-AddonInformation $Report.metadata
    Show-Value 'Production files' (Format-Count $Report.file_count)
    Show-Value 'Uncompressed bytes' (Format-Count $Report.uncompressed_bytes)
    Show-List 'DATABASE FILES' $Report.databases
    Show-List 'THIRD-PARTY AND LEGAL FILES' $Report.legal_files
    Show-Validation $Report
}

function Open-Directory([string]$Location) {
    if (-not (Test-Path -LiteralPath $Location -PathType Container)) {
        Write-Host " WARNING: Directory does not exist. $Location" -ForegroundColor Yellow
        return
    }
    Invoke-Item -LiteralPath $Location
}

function Show-PackageReview($Report) {
    while ($true) {
        Show-Title '                   Release Package Review'
        Show-Section 'PACKAGE INFORMATION'
        Show-AddonInformation $Report.metadata
        Show-Value 'Production files' (Format-Count $Report.file_count)
        Show-Value 'Compressed bytes' (Format-Count $Report.compressed_bytes)
        Show-Value 'Uncompressed bytes' (Format-Count $Report.uncompressed_bytes)
        Show-List 'DATABASE FILES' $Report.databases
        Show-Validation $Report
        Show-Section 'REVIEW OPTIONS'
        Show-Option 1 'View packaged files'
        Show-Option 2 'View technical details'
        Show-Option 3 'Open package directory'
        Show-Option 0 'Return to main menu'
        $choice = Read-ConsoleInput 'Select a review option:'
        if ($null -eq $choice -or $choice -eq '0') { return }
        switch ($choice) {
            '1' { Show-FilePages $Report.files }
            '2' {
                Show-Section 'TECHNICAL DETAILS'
                Show-Value 'Archive path' $Report.archive
                Show-Value 'Archive SHA-256' $Report.archive_sha256
                Show-Value 'Manifest path' $(if ($Report.manifest) { $Report.manifest } else { 'Unavailable' })
                Show-Value 'Manifest SHA-256' $(if ($Report.manifest_sha256) { $Report.manifest_sha256 } else { 'Unavailable' })
                Show-Value 'TOC X-Build-Date' $(if ($Report.metadata.build_date) { $Report.metadata.build_date } else { 'Unavailable' })
                Show-Value 'TOC Interface' ($Report.metadata.interfaces -join ', ')
                Show-Value 'ZIP entry timestamp' $(if ($Report.entry_timestamp) { $Report.entry_timestamp } else { 'Unavailable or varies' })
                Show-Value 'Source comparison' $Report.source_comparison
                Write-Host ' ZIP entry timestamps do not establish when the archive was created.' -ForegroundColor DarkGray
                Show-Validation $Report
            }
            '3' { Open-Directory (Split-Path -Parent $Report.archive) }
            default { Write-Host ' WARNING: Choose a displayed review option.' -ForegroundColor Yellow }
        }
    }
}

function New-ReleasePackage {
    $report = Get-Preview
    Show-Preview $report
    Show-Value 'Destination' (Split-Path -Parent $report.archive)
    Show-Value 'Archive filename' (Split-Path -Leaf $report.archive)
    if ((Read-ConsoleInput 'Type PACKAGE to create this local archive:') -cne 'PACKAGE') {
        Write-Host ' WARNING: Package creation cancelled.' -ForegroundColor Yellow
        return
    }
    $arguments = @('--create', '--confirm', 'PACKAGE', '--expected-inventory', $report.inventory_sha256)
    if ($OutputDirectory) { $arguments += @('--output-dir', $OutputDirectory) }
    $created = Invoke-PackageTool $arguments
    Write-Host ' SUCCESS: Local ZIP and manifest created and verified.' -ForegroundColor Green
    Show-PackageReview $created
}

function Read-ExistingPackage {
    $archives = @()
    if (Test-Path -LiteralPath $releaseDirectory -PathType Container) {
        $archives = @(Get-ChildItem -LiteralPath $releaseDirectory -File -Filter '*.zip' | Sort-Object Name)
    }
    Show-Section 'SELECT A PACKAGE'
    for ($i = 0; $i -lt $archives.Count; $i++) { Show-Option ($i + 1) $archives[$i].Name }
    $entry = Read-ConsoleInput 'Package number or ZIP path (Enter to cancel):'
    if (-not $entry) { return }
    $index = 0
    if ([int]::TryParse($entry, [ref]$index)) {
        if ($index -lt 1 -or $index -gt $archives.Count) { throw 'Choose a displayed package number.' }
        $entry = $archives[$index - 1].FullName
    } else {
        $entry = $entry.Trim().Trim('"')
        if (-not [IO.Path]::IsPathRooted($entry)) { $entry = Join-Path $releaseDirectory $entry }
    }
    Show-PackageReview (Invoke-PackageTool @('--inspect', $entry))
}

try {
    $pythonPath = (Get-Command python -CommandType Application | Select-Object -First 1).Source
    & $pythonPath -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)'
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.9 or later is required.' }
    $metadata = Invoke-PackageTool @('--metadata')
} catch {
    Write-Host " ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

while ($true) {
    Show-Title '                  Release Packager Manager'
    Write-Host " Development repository  $repository" -ForegroundColor DarkGray
    Show-Section 'ADDON INFORMATION'
    Show-AddonInformation $metadata
    Write-Host ''
    Show-Option 1 'Preview production files'
    Show-Option 2 'Create release package'
    Show-Option 3 'Review and validate existing package'
    Show-Option 4 'Open release directory'
    Show-Option 5 'Run regression tests'
    Show-Option 6 'Help'
    Show-Option 0 'Exit'
    $choice = Read-ConsoleInput 'Select an option:'
    if ($null -eq $choice -or $choice -eq '0') { exit 0 }
    try {
        switch ($choice) {
            '1' {
                $report = Get-Preview
                Show-Preview $report
                if ((Read-ConsoleInput 'Press Enter to list files, or CANCEL to return:') -eq '') {
                    Show-FilePages $report.files
                }
            }
            '2' { New-ReleasePackage }
            '3' { Read-ExistingPackage }
            '4' { Open-Directory $releaseDirectory }
            '5' {
                & $pythonPath -B -m unittest discover -s $PSScriptRoot -p 'test_package_release.py'
                if ($LASTEXITCODE -ne 0) { throw "Packaging tests failed (exit code $LASTEXITCODE)." }
                Write-Host ' SUCCESS: Packaging tests passed.' -ForegroundColor Green
            }
            '6' {
                Show-Section 'RELEASE PACKAGER HELP'
                Write-Host ' Preview is read-only. Creation requires PACKAGE and preserves existing archives and staging.'
                Write-Host ' Review validates an archive in place. A matching versioned manifest is checked when available.'
                Write-Host ' Python CLI inspection also supports an explicit manifest and source comparison.'
                Write-Host ' This manager prepares local packages. Release approval, publication, and deployment are separate.'
            }
            default { Write-Host ' WARNING: Choose a displayed menu option.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host " ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
}
