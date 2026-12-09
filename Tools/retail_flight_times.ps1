<#
.SYNOPSIS
Opens the OUS Retail Flight Times interactive maintenance console.

.DESCRIPTION
Generates Retail-only candidates from local OUS2 exports, displays review reports,
and passes explicitly approved promotions to update_retail_flight_times.py.
Python validates and writes the database. The console never commits, deploys,
or publishes changes. The export format cannot verify Retail provenance.

.NOTES
Requires Windows PowerShell 5.1, Python 3.9+ on PATH, and a Lua 5.1 compiler
(luac5.1 or luac) on PATH for generation, promotion, and regression tests.
Inputs, candidates, and backups live under tmp/ous-data/retail-flight-times/.
Promotion requires review confirmation and the exact word PROMOTE.

.EXAMPLE
PS> & '.\Tools\retail_flight_times.ps1'
#>

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$toolPath = Join-Path $PSScriptRoot 'update_retail_flight_times.py'
$workspace = Join-Path $repository 'tmp\ous-data\retail-flight-times'
$inputDirectory = Join-Path $workspace 'inputs'
$candidateDirectory = Join-Path $workspace 'candidates'
$backupDirectory = Join-Path $workspace 'backups'

function Read-ConsoleInput([string]$Message) {
    Write-Host "$Message " -ForegroundColor Cyan -NoNewline
    Read-Host
}

function Show-Cancelled {
    Write-Host 'WARNING: Operation cancelled.' -ForegroundColor Yellow
}

function Invoke-Python([string]$Operation, [string[]]$PythonArguments) {
    # Preserve native stderr and check the process exit code explicitly.
    $ErrorActionPreference = 'Continue'
    & $pythonPath @PythonArguments | Out-Host
    $exitCode = $LASTEXITCODE
    if ($exitCode -eq 0) {
        Write-Host "SUCCESS: $Operation completed (exit code 0)." -ForegroundColor Green
    } else {
        Write-Host "ERROR: $Operation failed (exit code $exitCode). See Python output above." -ForegroundColor Red
    }
    return $exitCode
}

function Get-LocalPath([string]$Path) {
    # Match the Python tool's filesystem boundary without following reparse points.
    $fullPath = [IO.Path]::GetFullPath($Path)
    $component = $fullPath
    while ($component) {
        if (Test-Path -LiteralPath $component) {
            $item = Get-Item -LiteralPath $component -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "A link or reparse point is not allowed at $component"
            }
        }
        $component = [IO.Path]::GetDirectoryName($component)
    }
    return $fullPath
}

function Get-PathInside([string]$Path, [string]$Directory) {
    $fullPath = Get-LocalPath $Path
    $prefix = (Get-LocalPath $Directory).TrimEnd('\') + '\'
    if (-not $fullPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Select a file or directory under $Directory"
    }
    return $fullPath
}

function Open-LocalDirectory([string]$Directory) {
    $folder = Get-LocalPath $Directory
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        Write-Host "WARNING: Directory does not exist yet. $folder" -ForegroundColor Yellow
        return
    }
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $folder)
}

function New-TimingCandidate {
    Write-Host 'Generate flight timing candidate' -ForegroundColor Cyan
    Write-Host "Input directory  $inputDirectory" -ForegroundColor DarkGray
    Write-Host 'WARNING: The export must contain Retail measurements exclusively. Its origin cannot be verified automatically.' -ForegroundColor Yellow
    while ($true) {
        $entry = Read-ConsoleInput 'Export filename or absolute path (OPEN opens the input directory, blank cancels)'
        if (-not $entry -or -not $entry.Trim()) { Show-Cancelled; return }
        $entry = $entry.Trim()
        if ($entry -ne 'OPEN') { break }
        $folder = Get-LocalPath $inputDirectory
        [void][IO.Directory]::CreateDirectory($folder)
        Open-LocalDirectory $folder
    }
    if ($entry -match '^(["''])(.+)\1$') { $entry = $Matches[2] }
    if (-not [IO.Path]::IsPathRooted($entry)) {
        $entry = Join-Path $inputDirectory $entry
    }
    $export = Get-PathInside $entry $inputDirectory
    if (-not (Test-Path -LiteralPath $export -PathType Leaf)) {
        throw "Export file not found. $export"
    }
    $build = Read-ConsoleInput 'Declared build (blank if unknown, CANCEL to return)'
    if ($build -eq 'CANCEL') { Show-Cancelled; return }
    $locale = Read-ConsoleInput 'Declared locale (blank if unknown, CANCEL to return)'
    if ($locale -eq 'CANCEL') { Show-Cancelled; return }
    foreach ($value in @($build, $locale)) {
        if ($value -and $value -notmatch '^[A-Za-z0-9._-]+$') {
            throw 'Build and locale declarations must contain only letters, digits, periods, underscores, or hyphens.'
        }
    }
    Write-Host 'WARNING: Confirm that all measurements in the selected export are from Retail.' -ForegroundColor Yellow
    if ((Read-ConsoleInput 'Type RETAIL to confirm, or press Enter to cancel') -cne 'RETAIL') {
        Show-Cancelled
        return
    }
    $arguments = @('-B', $toolPath, 'generate', '--input', $export, '--client', 'retail')
    if ($build) { $arguments += "--build=$build" }
    if ($locale) { $arguments += "--locale=$locale" }
    [void](Invoke-Python 'Candidate generation' $arguments)
}

function Read-Candidate([string]$Directory) {
    $folder = Get-PathInside $Directory $candidateDirectory
    $database = Get-PathInside (Join-Path $folder 'FlightData.candidate.lua') $candidateDirectory
    $reportPath = Get-PathInside (Join-Path $folder 'review.json') $candidateDirectory
    if (-not (Test-Path -LiteralPath $database -PathType Leaf) -or -not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        throw 'Candidate Lua or its sibling review.json is missing.'
    }
    $report = Get-Content -LiteralPath $reportPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($report.provenance.client -cne 'Retail' -or
        $report.candidate_sha256 -cnotmatch '^[a-f0-9]{64}$' -or $report.baseline_sha256 -cnotmatch '^[a-f0-9]{64}$') {
        throw 'Unsupported review report. Expected Retail provenance and both reviewed SHA-256 values.'
    }
    $counts = @($report.changes.added, $report.changes.updated, $report.changes.removed,
                $report.legacy_transfers, $report.ambiguous_short_names)
    foreach ($entries in $counts) {
        if ($entries -isnot [array]) { throw 'Unsupported review report. Expected change lists.' }
    }
    return [pscustomobject]@{
        Directory = $folder
        Database = $database
        ReportPath = $reportPath
        Report = $report
    }
}

function Show-Candidate($Candidate) {
    $report = $Candidate.Report
    $folder = Get-Item -LiteralPath $Candidate.Directory
    Write-Host "Candidate $($folder.Name)" -ForegroundColor Cyan
    Write-Host ("Directory created {0:yyyy-MM-dd HH:mm:ss}" -f $folder.CreationTime) -ForegroundColor DarkGray
    Write-Host "Declared client $($report.provenance.client) | Build $($report.provenance.build) | Locale $($report.provenance.locale)" -ForegroundColor White
    Write-Host "Added $($report.changes.added.Count) | Updated $($report.changes.updated.Count) | Removed $($report.changes.removed.Count)" -ForegroundColor White
    Write-Host "Transfers $($report.legacy_transfers.Count) | Ambiguous names $($report.ambiguous_short_names.Count)" -ForegroundColor White
    Write-Host "Candidate SHA-256 $($report.candidate_sha256)" -ForegroundColor DarkGray
    Write-Host "Baseline SHA-256  $($report.baseline_sha256)" -ForegroundColor DarkGray
    Write-Host "Review report     $($Candidate.ReportPath)" -ForegroundColor DarkGray
}

function Select-Candidate {
    $folder = Get-LocalPath $candidateDirectory
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        Write-Host "WARNING: No candidate directory yet. $folder" -ForegroundColor Yellow
        return
    }
    $candidates = @(
        foreach ($directory in (Get-ChildItem -LiteralPath $folder -Directory -Force | Sort-Object Name)) {
            try {
                Read-Candidate $directory.FullName
            } catch {
                Write-Host "WARNING: Skipping $($directory.Name). $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
    )
    if ($candidates.Count -eq 0) {
        Write-Host 'WARNING: No reviewable candidates found.' -ForegroundColor Yellow
        return
    }
    for ($index = 0; $index -lt $candidates.Count; $index++) {
        Write-Host ("[{0}] " -f ($index + 1)) -ForegroundColor Magenta -NoNewline
        Show-Candidate $candidates[$index]
    }
    while ($true) {
        $choice = Read-ConsoleInput 'Select a candidate (blank cancels)'
        if (-not $choice) { Show-Cancelled; return }
        $selection = 0
        if ([int]::TryParse($choice, [ref]$selection) -and $selection -ge 1 -and $selection -le $candidates.Count) {
            return (Read-Candidate $candidates[$selection - 1].Directory)
        }
        Write-Host 'WARNING: Select one of the displayed candidate numbers.' -ForegroundColor Yellow
    }
}

function Review-Candidate {
    $candidate = Select-Candidate
    if (-not $candidate) { return }
    Show-Candidate $candidate
    $choice = Read-ConsoleInput 'Type FOLDER to open the directory, REPORT to open review.json, or press Enter to return'
    switch ($choice) {
        'FOLDER' { Open-LocalDirectory $candidate.Directory }
        'REPORT' { Invoke-Item -LiteralPath (Get-PathInside $candidate.ReportPath $candidateDirectory) }
        '' {}
        default { Write-Host 'WARNING: No review file or directory opened.' -ForegroundColor Yellow }
    }
}

function Invoke-ReviewedPromotion {
    $candidate = Select-Candidate
    if (-not $candidate) { return }
    Show-Candidate $candidate
    Write-Host "WARNING: Promotion replaces $repository\FlightData.lua after Python verifies the reviewed hashes and creates a backup." -ForegroundColor Yellow
    if ((Read-ConsoleInput 'Have you reviewed the candidate and its report? Type YES to confirm') -cne 'YES' -or
        (Read-ConsoleInput 'Type PROMOTE to approve production replacement') -cne 'PROMOTE') {
        Show-Cancelled
        return
    }
    $report = $candidate.Report
    $arguments = @('-B', $toolPath, 'promote', '--candidate', $candidate.Database,
                   '--candidate-sha256', $report.candidate_sha256, '--baseline-sha256', $report.baseline_sha256,
                   '--confirm-production')
    if ((Invoke-Python 'Promotion' $arguments) -eq 0) {
        Write-Host 'Review the resulting Git diff before deployment or release.' -ForegroundColor Cyan
    }
}

function Show-Help {
    Write-Host 'Retail Flight Times help' -ForegroundColor Cyan
    Write-Host "Save Retail-only OUS2 Flight Master exports in $inputDirectory." -ForegroundColor White
    Write-Host 'Generate a candidate, then review the Lua file and its JSON report. Production is unchanged during generation.' -ForegroundColor White
    Write-Host 'Select an approved candidate, confirm review, then type PROMOTE. Cancel before the second confirmation to leave production untouched.' -ForegroundColor White
    Write-Host "Verified backups are stored in $backupDirectory." -ForegroundColor White
    Write-Host 'Forever durations differ and can depend on the Legacy perk. The export does not distinguish game clients.' -ForegroundColor Yellow
    Write-Host 'Requires Python 3.9+ and a Lua 5.1 compiler on PATH. The direct CLI also accepts --luac.' -ForegroundColor White
    $command = Read-ConsoleInput 'Type CLI, GENERATE, or PROMOTE to view Python help, or press Enter to return'
    switch ($command) {
        'CLI' { [void](Invoke-Python 'CLI help' @('-B', $toolPath, '--help')) }
        'GENERATE' { [void](Invoke-Python 'Generate help' @('-B', $toolPath, 'generate', '--help')) }
        'PROMOTE' { [void](Invoke-Python 'Promote help' @('-B', $toolPath, 'promote', '--help')) }
        '' {}
        default { Write-Host 'WARNING: Unrecognized help selection.' -ForegroundColor Yellow }
    }
}

try {
    if (-not (Test-Path -LiteralPath $toolPath -PathType Leaf)) { throw "Required Python tool not found. $toolPath" }
    $python = Get-Command python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $python) { throw 'Python was not found on PATH. Install Python 3.9 or later.' }
    $pythonPath = $python.Source
    & $pythonPath -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)'
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.9 or later must be available as python on PATH.' }
    Set-Location -LiteralPath $repository
} catch {
    Write-Host "ERROR: Startup failed. $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$menu = [ordered]@{
    '1' = 'Generate flight timing candidate'
    '2' = 'Review existing candidates'
    '3' = 'Promote reviewed candidate'
    '4' = 'Open backup directory'
    '5' = 'Run regression tests'
    '6' = 'Help'
    '0' = 'Exit'
}

while ($true) {
    Write-Host '----------------------------------------' -ForegroundColor DarkGray
    Write-Host 'ODYSSEUS UTILITY SUITE' -ForegroundColor Magenta
    Write-Host 'Retail Flight Times Manager' -ForegroundColor Cyan
    Write-Host 'Client scope: RETAIL ONLY' -ForegroundColor Cyan
    Write-Host "Development repository  $repository" -ForegroundColor DarkGray
    Write-Host 'WARNING: Production changes require explicit approval.' -ForegroundColor Yellow
    foreach ($option in $menu.GetEnumerator()) {
        Write-Host "[$($option.Key)] " -ForegroundColor Magenta -NoNewline
        Write-Host $option.Value -ForegroundColor White
    }
    $choice = Read-ConsoleInput 'Select an option'
    if ($null -eq $choice -or $choice -eq '0') { exit 0 }
    try {
        switch ($choice) {
            '1' { New-TimingCandidate }
            '2' { Review-Candidate }
            '3' { Invoke-ReviewedPromotion }
            '4' { Open-LocalDirectory $backupDirectory }
            '5' { [void](Invoke-Python 'Regression tests' @('-B', '-m', 'unittest', 'discover', '-s', $PSScriptRoot, '-p', 'test_update_retail_flight_times.py')) }
            '6' { Show-Help }
            default { Write-Host 'WARNING: Choose one of the displayed menu options.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
}
