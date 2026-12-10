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

param([switch]$AsSubmenu)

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
        $entry = Read-ConsoleInput 'Export filename or absolute path (Enter uses update.txt, OPEN opens inputs, CANCEL returns)'
        if ($null -eq $entry -or $entry.Trim() -eq 'CANCEL') { Show-Cancelled; return }
        $entry = $entry.Trim()
        $useDefault = -not $entry
        if ($useDefault) { $entry = 'update.txt' }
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
        if ($useDefault) {
            Write-Host "WARNING: Default input update.txt is missing. Save a Retail export at $export or select another file." -ForegroundColor Yellow
            return
        }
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
    if ($report.PSObject.Properties['legacy_replacements'] -and $report.legacy_replacements -isnot [array]) {
        throw 'Unsupported review report. Expected a legacy replacement list.'
    }
    return [pscustomobject]@{
        Directory = $folder
        Database = $database
        ReportPath = $reportPath
        Report = $report
    }
}

function Show-ReviewSection([string]$Title) {
    Write-Host ''
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host ' ----------------------------------------------------------' -ForegroundColor DarkGray
}

function Show-ReviewValue([string]$Label, [string]$Value, [ConsoleColor]$Color = 'White') {
    Write-Host (' {0,-31} {1,12}' -f $Label, $Value) -ForegroundColor $Color
}

function Format-ReviewCount([long]$Count, [switch]$Signed) {
    $culture = [Globalization.CultureInfo]::InvariantCulture
    if ($Signed) { return $Count.ToString('+#,##0;-#,##0;0', $culture) }
    return $Count.ToString('N0', $culture)
}

function Format-UpdatedMeasurement($Record) {
    $delta = Format-ReviewCount ($Record.after - $Record.before) -Signed
    return (" {0} -> {1}{2}     {3} s -> {4} s ({5} s)" -f $Record.start, $Record.destination,
            [Environment]::NewLine, $Record.before, $Record.after, $delta)
}

function Show-ReviewSummary($Candidate) {
    $report = $Candidate.Report
    Write-Host '============================================================' -ForegroundColor DarkGray
    Write-Host '                  ODYSSEUS UTILITY SUITE' -ForegroundColor Magenta
    Write-Host '                 Retail Flight Times Review' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor DarkGray
    Write-Host " Candidate $(Split-Path -Leaf $Candidate.Directory) | Declared client: $($report.provenance.client)" -ForegroundColor White
    Write-Host ' Retail provenance is operator-declared. The export cannot verify its client or detect mixed data.' -ForegroundColor DarkGray
    if ($report.candidate_sha256 -ceq $report.baseline_sha256) {
        Write-Host ' NO CHANGE: Reviewed candidate and baseline hashes are identical.' -ForegroundColor Cyan
    }

    Show-ReviewSection 'DATABASE SUMMARY'
    Show-ReviewValue 'Original database' (Format-ReviewCount $report.timings_before)
    Show-ReviewValue 'Candidate database' (Format-ReviewCount $report.timings_after)
    Show-ReviewValue 'Net growth' (Format-ReviewCount ($report.timings_after - $report.timings_before) -Signed)

    Show-ReviewSection 'MEASUREMENT CHANGES'
    Show-ReviewValue 'Added measurements' (Format-ReviewCount $report.changes.added.Count)
    Show-ReviewValue 'Updated measurements' (Format-ReviewCount $report.changes.updated.Count)
    Show-ReviewValue 'Removed records' (Format-ReviewCount $report.changes.removed.Count)
    if ($report.PSObject.Properties['legacy_replacements']) {
        Show-ReviewValue 'Legacy replacements' (Format-ReviewCount $report.legacy_replacements.Count)
    } else {
        Show-ReviewValue 'Legacy replacements' 'Not recorded' DarkGray
    }
    Show-ReviewValue 'Legacy transfers' (Format-ReviewCount $report.legacy_transfers.Count)

    Show-ReviewSection 'VALIDATION'
    Show-ReviewValue 'Ambiguous names' (Format-ReviewCount $report.ambiguous_short_names.Count)
    Show-ReviewValue 'Duplicate export records' (Format-ReviewCount $report.duplicate_export_rows)
    Show-ReviewValue 'Duplicate baseline records' (Format-ReviewCount $report.duplicate_baseline_rows)
    Show-ReviewValue 'Zero-duration records' (Format-ReviewCount $report.zero_duration_export_rows)
    Show-ReviewValue 'Unexplained removals' (Format-ReviewCount @(Get-UnexplainedRemovals $report).Count)
    $warnings = @(Get-ReviewWarnings $report)
    foreach ($warning in ($warnings | Select-Object -First 2)) {
        Write-Host " WARNING: $warning" -ForegroundColor Yellow
    }
    if ($warnings.Count -gt 2) {
        Write-Host " WARNING: $($warnings.Count - 2) more concerns. See option 4." -ForegroundColor Yellow
    }

    Show-ReviewSection 'UPDATED MEASUREMENTS'
    $previewSize = 3
    if (-not $report.changes.updated.Count) { Write-Host ' No entries.' -ForegroundColor DarkGray }
    foreach ($record in ($report.changes.updated | Select-Object -First $previewSize)) {
        Write-Host (Format-UpdatedMeasurement $record) -ForegroundColor White
        Write-Host ''
    }
    if ($report.changes.updated.Count -gt $previewSize) {
        Write-Host " Showing the first $previewSize updates. See option 2 for the complete list." -ForegroundColor DarkGray
    }
}

function Show-CandidateTechnicalDetails($Candidate) {
    $report = $Candidate.Report
    $folder = Get-Item -LiteralPath $Candidate.Directory
    Show-ReviewSection 'CANDIDATE TECHNICAL DETAILS'
    Write-Host " Candidate          $($folder.Name)" -ForegroundColor DarkGray
    Write-Host (" Directory created  {0:yyyy-MM-dd HH:mm:ss}" -f $folder.CreationTime) -ForegroundColor DarkGray
    Write-Host " Declared client    $($report.provenance.client)" -ForegroundColor DarkGray
    Write-Host " Declared build     $($report.provenance.build)" -ForegroundColor DarkGray
    Write-Host " Declared locale    $($report.provenance.locale)" -ForegroundColor DarkGray
    Write-Host ' Build, locale, and client are operator declarations. The export cannot verify provenance.' -ForegroundColor DarkGray
    Write-Host " Candidate SHA-256  $($report.candidate_sha256)" -ForegroundColor DarkGray
    Write-Host " Baseline SHA-256   $($report.baseline_sha256)" -ForegroundColor DarkGray
    if ($report.input) { Write-Host " Input              $($report.input)" -ForegroundColor DarkGray }
    if ($report.input_sha256) { Write-Host " Input SHA-256      $($report.input_sha256)" -ForegroundColor DarkGray }
    Write-Host " Candidate Lua      $($Candidate.Database)" -ForegroundColor DarkGray
    Write-Host " Review report      $($Candidate.ReportPath)" -ForegroundColor DarkGray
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
        $item = $candidates[$index]
        $report = $item.Report
        Write-Host "$(Split-Path -Leaf $item.Directory) | $($report.provenance.client) | +$($report.changes.added.Count) / ~$($report.changes.updated.Count) / -$($report.changes.removed.Count)" -ForegroundColor White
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

function Get-ReportedTransfer($Report, $Record) {
    # Only an explicit report link establishes a corresponding full-name replacement.
    foreach ($transfer in $Report.legacy_transfers) {
        if ($transfer.from[0] -ceq $Record.start -and $transfer.from[1] -ceq $Record.destination) {
            return $transfer
        }
    }
}

function Get-ReportedReplacement($Report, $Record) {
    foreach ($replacement in $Report.legacy_replacements) {
        if ($replacement.legacy_start -ceq $Record.start -and
            $replacement.legacy_destination -ceq $Record.destination -and
            $replacement.legacy_seconds -eq $Record.seconds) {
            return $replacement
        }
    }
}

function Get-UnexplainedRemovals($Report) {
    foreach ($record in $Report.changes.removed) {
        if (-not (Get-ReportedTransfer $Report $record) -and -not (Get-ReportedReplacement $Report $record)) {
            $record
        }
    }
}

function Get-ReviewWarnings($Report) {
    foreach ($entry in $Report.ambiguous_short_names) {
        $routes = if ($entry.legacy) { $entry.legacy -join ' -> ' } else {
            ($entry.legacy_routes | ForEach-Object { $_ -join ' -> ' }) -join '; '
        }
        $targets = if ($entry.target) { $entry.target -join ' -> ' } else {
            ($entry.targets | ForEach-Object { $_ -join ' -> ' }) -join '; '
        }
        "Ambiguous $routes ($($entry.reason)). Potential targets: $targets"
    }
    foreach ($record in (Get-UnexplainedRemovals $Report)) {
        "Unpaired removal: $($record.start) -> $($record.destination). The report has no explicit replacement link."
    }
    if ($Report.duplicate_export_rows -or $Report.duplicate_baseline_rows) {
        "Identical duplicate rows collapsed. Export $($Report.duplicate_export_rows), baseline $($Report.duplicate_baseline_rows)."
    }
    if ($Report.zero_duration_export_rows) {
        "Zero-duration export records: $($Report.zero_duration_export_rows). Zero does not overwrite a measured duration."
    }
    if ($Report.candidate_sha256 -cne $Report.baseline_sha256 -and
        -not ($Report.changes.added.Count -or $Report.changes.updated.Count -or $Report.changes.removed.Count)) {
        'No timing changes, but the reviewed candidate bytes differ from the baseline.'
    }
}

function Show-ReviewPage([string]$Heading, [object[]]$Lines, [ConsoleColor]$Color = 'White', [scriptblock]$Render) {
    Write-Host $Heading -ForegroundColor Cyan
    if (-not $Lines.Count) {
        Write-Host 'No entries.' -ForegroundColor DarkGray
        return
    }
    $pageSize = 12
    for ($index = 0; $index -lt $Lines.Count; $index++) {
        if ($index -gt 0 -and $index % $pageSize -eq 0) {
            $answer = Read-ConsoleInput "Showing $index of $($Lines.Count). Enter for more, CANCEL to return"
            if ($null -eq $answer -or $answer -eq 'CANCEL') { return }
        }
        if ($Render) {
            & $Render $Lines[$index]
        } else {
            Write-Host $Lines[$index] -ForegroundColor $Color
        }
    }
}

function Show-ReviewMenu($Candidate, [switch]$ForPromotion) {
    $report = $Candidate.Report
    Show-ReviewSummary $Candidate
    $items = [ordered]@{
        '1' = 'View added measurements'
        '2' = 'View updated measurements'
        '3' = 'View removed records'
        '4' = 'View warnings and ambiguities'
        '5' = 'Open full JSON report'
        '6' = 'Open candidate directory'
        '7' = 'View candidate technical details'
    }
    if ($ForPromotion) { $items['8'] = 'Continue to promotion confirmation' }
    $items['0'] = 'Return to main menu'
    while ($true) {
        Show-ReviewSection 'REVIEW OPTIONS'
        foreach ($item in $items.GetEnumerator()) {
            Write-Host "[$($item.Key)] " -ForegroundColor Magenta -NoNewline
            Write-Host $item.Value -ForegroundColor White
        }
        $choice = Read-ConsoleInput 'Select a review option'
        if (-not $choice -or $choice -eq '0') { return $false }
        if ($ForPromotion -and $choice -eq '8') { return $true }
        switch ($choice) {
            '1' {
                $lines = foreach ($record in $report.changes.added) {
                    "$($record.start) -> $($record.destination): $($record.seconds) s"
                }
                Show-ReviewPage 'Added measurements' @($lines)
            }
            '2' {
                $lines = foreach ($record in $report.changes.updated) {
                    Format-UpdatedMeasurement $record
                }
                Show-ReviewPage 'Updated measurements' @($lines)
            }
            '3' {
                Show-ReviewPage 'Removed records' $report.changes.removed -Render {
                    param($record)
                    Write-Host "$($record.start) -> $($record.destination) ($($record.seconds) s)" -ForegroundColor White
                    $replacement = Get-ReportedReplacement $report $record
                    $transfer = Get-ReportedTransfer $report $record
                    if ($replacement) {
                        Write-Host '  Replaced by:' -ForegroundColor Green
                        Write-Host "  $($replacement.replacement_start) -> $($replacement.replacement_destination) ($($replacement.replacement_seconds) s)" -ForegroundColor Green
                    } elseif ($transfer) {
                        Write-Host "  Legacy duration transferred to $($transfer.to -join ' -> ') ($($transfer.seconds) s)" -ForegroundColor Green
                    } else {
                        Write-Host '  WARNING: No replacement linked by the report.' -ForegroundColor Yellow
                    }
                    Write-Host ''
                }
            }
            '4' { Show-ReviewPage 'Warnings and ambiguities' @(Get-ReviewWarnings $report) Yellow }
            '5' { Invoke-Item -LiteralPath (Get-PathInside $Candidate.ReportPath $candidateDirectory) }
            '6' { Open-LocalDirectory $Candidate.Directory }
            '7' { Show-CandidateTechnicalDetails $Candidate }
            default { Write-Host 'WARNING: Choose one of the displayed review options.' -ForegroundColor Yellow }
        }
    }
}

function Review-Candidate {
    $candidate = Select-Candidate
    if ($candidate) { [void](Show-ReviewMenu $candidate) }
}

function Invoke-ReviewedPromotion {
    $candidate = Select-Candidate
    if (-not $candidate) { return }
    if (-not (Show-ReviewMenu $candidate -ForPromotion)) { Show-Cancelled; return }
    Write-Host "WARNING: Promotion may replace $repository\Data\FlightData.lua after Python verifies the reviewed hashes." -ForegroundColor Yellow
    Write-Host "Reviewed candidate SHA-256  $($candidate.Report.candidate_sha256)" -ForegroundColor DarkGray
    Write-Host "Reviewed baseline SHA-256   $($candidate.Report.baseline_sha256)" -ForegroundColor DarkGray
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
        Write-Host 'If the database changed, review the Git diff before deployment or release.' -ForegroundColor Cyan
    }
}

function Show-Help {
    Write-Host 'Retail Flight Times help' -ForegroundColor Cyan
    Write-Host "For Retail-only exports, Enter uses update.txt in $inputDirectory. Use OPEN to open that folder or CANCEL to return." -ForegroundColor White
    Write-Host 'Generate a candidate, then review counts and changes in the console. JSON remains available for full review.' -ForegroundColor White
    Write-Host 'Select an approved candidate, confirm review, then type PROMOTE. Cancel before the second confirmation to leave production untouched.' -ForegroundColor White
    Write-Host "Python keeps the latest three recognized verified backups in $backupDirectory. An identical candidate changes nothing." -ForegroundColor White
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
    if (-not $AsSubmenu) { Set-Location -LiteralPath $repository }
} catch {
    Write-Host "ERROR: Startup failed. $($_.Exception.Message)" -ForegroundColor Red
    if ($AsSubmenu) { return }
    exit 1
}

$menu = [ordered]@{
    '1' = 'Generate flight timing candidate'
    '2' = 'Review existing candidates'
    '3' = 'Promote reviewed candidate'
    '4' = 'Open backup directory'
    '5' = 'Run regression tests'
    '6' = 'Help'
    '0' = $(if ($AsSubmenu) { 'Return to main menu' } else { 'Exit' })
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
    if ($null -eq $choice -or $choice -eq '0') {
        if ($AsSubmenu) { return }
        exit 0
    }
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
