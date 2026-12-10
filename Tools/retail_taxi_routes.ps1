<#
.SYNOPSIS
Reviews and promotes Retail taxi routing candidates through the Python tool.
#>
param([switch]$AsSubmenu)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$toolPath = Join-Path $PSScriptRoot 'build_retail_taxi_routes.py'
$workspace = Join-Path $repository 'tmp\ous-data\retail-taxi-routes'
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


function Read-CsvPath([string]$Label, [string]$Default) {
    Write-Host " $Label default  $Default" -ForegroundColor DarkGray
    while ($true) {
        $entry = Read-ConsoleInput "$Label path (Enter uses default, OPEN opens input directory, CANCEL returns)"
        if ($null -eq $entry -or $entry -eq 'CANCEL') { return }
        if ($entry -eq 'OPEN') {
            Open-LocalDirectory (Split-Path -Parent $Default)
            continue
        }
        try {
            $path = if ($entry.Trim()) { Get-LocalPath ($entry.Trim().Trim('"')) } else { Get-LocalPath $Default }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Input file does not exist. $path" }
            return $path
        } catch {
            Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}

function New-RouteCandidate {
    Write-Host 'Generate taxi routing candidate' -ForegroundColor Cyan
    Write-Host 'WARNING: Use Retail exports exclusively. The CSV schema does not attest client, build or locale.' -ForegroundColor Yellow
    $nodes = Read-CsvPath 'TaxiNodes.csv' 'D:\Wow.export.data\TaxiNodes.csv'
    if (-not $nodes) { Show-Cancelled; return }
    $paths = Read-CsvPath 'TaxiPath.csv' 'D:\Wow.export.data\TaxiPath.csv'
    if (-not $paths) { Show-Cancelled; return }

    $arguments = @('-B', $toolPath, 'generate', '--nodes', $nodes, '--paths', $paths, '--client', 'retail')
    $metadata = [ordered]@{
        'build' = 'Retail game build'
        'locale' = 'Retail locale'
        'export-version' = 'wow.export version'
        'export-date' = 'Export date/time'
    }
    foreach ($item in $metadata.GetEnumerator()) {
        $value = Read-ConsoleInput "$($item.Value) (blank if unknown, CANCEL returns)"
        if ($null -eq $value -or $value -eq 'CANCEL') { Show-Cancelled; return }
        if ($value.Trim()) { $arguments += "--$($item.Key)=$($value.Trim())" }
    }
    if ((Read-ConsoleInput 'Type RETAIL to confirm both inputs are Retail exports') -cne 'RETAIL') {
        Show-Cancelled
        return
    }
    [void](Invoke-Python 'Candidate generation' $arguments)
}

function Select-Candidate {
    $root = Get-LocalPath $candidateDirectory
    if (-not (Test-Path -LiteralPath $root -PathType Container)) {
        Write-Host "WARNING: Candidate directory does not exist yet. $root" -ForegroundColor Yellow
        return
    }
    $folders = @(Get-ChildItem -LiteralPath $root -Directory |
        Where-Object { $_.Name -cmatch '^review-[a-z0-9_]{8}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
        Sort-Object Name)
    if (-not $folders.Count) {
        Write-Host 'WARNING: No routing candidates found.' -ForegroundColor Yellow
        return
    }
    Show-ReviewSection 'SELECT A CANDIDATE'
    for ($i = 0; $i -lt $folders.Count; $i++) {
        Write-Host "[$($i + 1)] " -ForegroundColor Magenta -NoNewline
        Write-Host $folders[$i].Name -ForegroundColor White
    }
    $entry = Read-ConsoleInput 'Candidate number (Enter or CANCEL returns)'
    if (-not $entry -or $entry -eq 'CANCEL') { return }
    $number = 0
    if (-not [int]::TryParse($entry, [ref]$number) -or $number -lt 1 -or $number -gt $folders.Count) {
        throw 'Choose one of the displayed candidate numbers.'
    }
    $folder = Get-PathInside $folders[$number - 1].FullName $root
    $names = @((Get-ChildItem -LiteralPath $folder -Force).Name)
    $candidateName = 'FlightRoutingDB.candidate.lua'
    if ($names -ccontains 'Odysseus_RoutingDB.candidate.lua') {
        $candidateName = 'Odysseus_RoutingDB.candidate.lua'
    }
    if ($names.Count -ne 2 -or $names -cnotcontains $candidateName -or $names -cnotcontains 'review.json') {
        throw 'Expected one routing candidate Lua file and its sibling review.json.'
    }
    $database = Get-PathInside (Join-Path $folder $candidateName) $root
    $review = Get-PathInside (Join-Path $folder 'review.json') $root
    $report = Get-Content -LiteralPath $review -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($report.schema -cne 'ous-retail-taxi-routes-v1' -or $report.provenance.client -cne 'Retail' -or
        $report.baseline_sha256 -cnotmatch '^[a-f0-9]{64}$' -or $report.candidate_sha256 -cnotmatch '^[a-f0-9]{64}$' -or
        (Get-FileHash -LiteralPath $database -Algorithm SHA256).Hash -ine $report.candidate_sha256) {
        throw 'Unsupported review report or mismatched candidate hash.'
    }
    return [pscustomobject]@{ Directory = $folder; Database = $database; Review = $review; Report = $report }
}

function Show-RouteCounts([string]$Title, [string]$Label, $Counts) {
    Show-ReviewSection $Title
    foreach ($field in @('original', 'candidate', 'added', 'updated', 'removed')) {
        $caption = $field.Substring(0, 1).ToUpperInvariant() + $field.Substring(1)
        Show-ReviewValue "$caption $Label" (Format-ReviewCount $Counts.$field)
    }
    Show-ReviewValue 'Net growth' (Format-ReviewCount $Counts.net_growth -Signed)
}

function Show-RouteReview($Candidate, [switch]$ForPromotion) {
    $report = $Candidate.Report
    $lists = [ordered]@{
        'added_nodes' = 'added nodes'
        'changed_names' = 'updated nodes'
        'removed_nodes' = 'removed nodes'
        'added_edges' = 'added connections'
        'changed_costs' = 'updated connections'
        'removed_edges' = 'removed connections'
    }
    $keys = @($lists.Keys)
    while ($true) {
        Write-Host '============================================================' -ForegroundColor DarkGray
        Write-Host '                  ODYSSEUS UTILITY SUITE' -ForegroundColor Magenta
        Write-Host '                 Retail Taxi Routes Review' -ForegroundColor Magenta
        Write-Host '============================================================' -ForegroundColor DarkGray
        Write-Host " Candidate: $(Split-Path -Leaf $Candidate.Directory)" -ForegroundColor White
        Write-Host " Declared client: $($report.provenance.client)" -ForegroundColor White
        Show-RouteCounts 'TAXI NODES' 'nodes' $report.counts.nodes
        Show-RouteCounts 'DIRECTED CONNECTIONS' 'connections' $report.counts.connections
        Show-ReviewSection 'VALIDATION'
        foreach ($result in $report.validation) { Write-Host " $result" -ForegroundColor Green }
        foreach ($warning in $report.warnings) { Write-Host " WARNING: $warning" -ForegroundColor Yellow }
        if ($report.identical_to_baseline) {
            Write-Host ' Candidate is byte-for-byte identical to its reviewed baseline.' -ForegroundColor Green
        }

        Show-ReviewSection 'REVIEW OPTIONS'
        $options = @(foreach ($key in $keys) { "View $($lists[$key])" })
        $options += @('View warnings and validation', 'View candidate technical details', 'Open full JSON report', 'Open candidate directory')
        if ($ForPromotion) { $options += 'Continue to production confirmation' }
        for ($i = 0; $i -lt $options.Count; $i++) { Show-MenuOption ($i + 1) $options[$i] }
        Show-MenuOption 0 'Return'
        $choice = Read-ConsoleInput 'Select a review option'
        if ($null -eq $choice -or $choice -eq '0') { return $false }
        if ($choice -eq '11' -and $ForPromotion) { return $true }
        if ($choice -match '^[1-6]$') {
            $key = $keys[[int]$choice - 1]
            Show-ReviewPage $lists[$key] $report.changes.$key -Render {
                param($record)
                if ($record.PSObject.Properties['id']) {
                    $description = if ($record.PSObject.Properties['old']) { "$($record.old) -> $($record.new)" } else { $record.name }
                    Write-Host ('  {0,6}  {1}' -f $record.id, $description) -ForegroundColor White
                } else {
                    $description = if ($record.PSObject.Properties['old']) {
                        "cost $(Format-ReviewCount $record.old) -> $(Format-ReviewCount $record.new)"
                    } else { "cost $(Format-ReviewCount $record.cost)" }
                    Write-Host ('  {0,6} -> {1,-6}  {2}' -f $record.from, $record.to, $description) -ForegroundColor White
                }
            }
        } else {
            switch ($choice) {
                '7' {
                    Show-ReviewPage 'Validation' $report.validation 'Green'
                    Show-ReviewPage 'Warnings' $report.warnings 'Yellow'
                    Show-ReviewPage 'Filtered node identities' $report.inputs.filtered_nodes -Render {
                        param($record)
                        Write-Host "  $($record.id)  $($record.name)" -ForegroundColor White
                    }
                    Show-ReviewPage 'Path IDs excluded for zero endpoints' $report.inputs.zero_endpoint_path_ids
                }
                '8' {
                    Show-ReviewSection 'CANDIDATE TECHNICAL DETAILS'
                    Write-Host " Candidate  $($Candidate.Database)" -ForegroundColor DarkGray
                    Write-Host " Review     $($Candidate.Review)" -ForegroundColor DarkGray
                    Write-Host " Candidate SHA-256  $($report.candidate_sha256)" -ForegroundColor White
                    Write-Host " Baseline SHA-256   $($report.baseline_sha256)" -ForegroundColor White
                    foreach ($property in $report.provenance.PSObject.Properties) {
                        Write-Host " $($property.Name)  $($property.Value)" -ForegroundColor White
                    }
                    foreach ($inputInfo in @($report.inputs.nodes_input, $report.inputs.paths_input)) {
                        Write-Host " $($inputInfo.path)" -ForegroundColor White
                        Write-Host "   SHA-256  $($inputInfo.sha256)" -ForegroundColor White
                        Write-Host "   Filesystem modified  $($inputInfo.filesystem_modified)" -ForegroundColor DarkGray
                    }
                }
                '9' { Invoke-Item -LiteralPath (Get-LocalPath $Candidate.Review); continue }
                '10' { Open-LocalDirectory $Candidate.Directory; continue }
                default { Write-Host 'WARNING: Choose one of the displayed review options.' -ForegroundColor Yellow; continue }
            }
        }
        if ($null -eq (Read-ConsoleInput 'Press Enter to return to the review')) { return $false }
    }
}

function Invoke-RoutePromotion {
    $selected = Select-Candidate
    if (-not $selected -or -not (Show-RouteReview $selected -ForPromotion)) { Show-Cancelled; return }
    Write-Host 'WARNING: This authorizes replacement of Data\FlightRoutingDB.lua in the development checkout if candidate bytes differ.' -ForegroundColor Yellow
    if ((Read-ConsoleInput 'Type YES to approve the reviewed changes') -cne 'YES' -or
        (Read-ConsoleInput 'Type PROMOTE to authorize production promotion') -cne 'PROMOTE') {
        Show-Cancelled
        return
    }
    $report = $selected.Report
    $arguments = @('-B', $toolPath, 'promote', '--candidate', $selected.Database,
        '--candidate-sha256', $report.candidate_sha256, '--baseline-sha256', $report.baseline_sha256,
        '--confirm-production', '--approve-existing-changes')
    [void](Invoke-Python 'Promotion' $arguments)
}

function Show-MenuOption([string]$Number, [string]$Label) {
    Write-Host " [$Number] " -ForegroundColor Magenta -NoNewline
    Write-Host $Label -ForegroundColor White
}

function Show-Help {
    Show-ReviewSection 'RETAIL TAXI ROUTES'
    Write-Host ' Use the default read-only wow.export CSVs or select alternate Retail exports. Unknown metadata may be left blank.'
    Write-Host ' Review both directed connections and node changes. Approval requires the displayed review, YES and PROMOTE.'
    Write-Host ' Python verifies both hashes and Lua 5.1 syntax before any database replacement. Changed promotions create a verified backup.'
    Write-Host ' A byte-identical promotion preserves the database and backups. Verified candidate housekeeping may still run.'
    Write-Host " Working directory  $workspace" -ForegroundColor DarkGray
}

try {
    if (-not (Test-Path -LiteralPath $toolPath -PathType Leaf)) { throw "Required Python tool not found. $toolPath" }
    $python = Get-Command python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $python) { throw 'Python was not found on PATH. Install Python 3.9 or later.' }
    $pythonPath = $python.Source
    & $pythonPath -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)'
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.9 or later must be available as python on PATH.' }
} catch {
    Write-Host "ERROR: Startup failed. $($_.Exception.Message)" -ForegroundColor Red
    if ($AsSubmenu) { return }
    exit 1
}

$menu = [ordered]@{
    '1' = 'Generate taxi routing candidate'
    '2' = 'Review existing candidates'
    '3' = 'Promote reviewed candidate'
    '4' = 'Open backup directory'
    '5' = 'Run regression tests'
    '6' = 'Help'
    '0' = $(if ($AsSubmenu) { 'Return to main menu' } else { 'Exit' })
}

while ($true) {
    Show-ReviewSection 'Retail Taxi Routes Manager'
    Write-Host ' Client scope: RETAIL ONLY' -ForegroundColor Cyan
    Write-Host " Development repository  $repository" -ForegroundColor DarkGray
    foreach ($option in $menu.GetEnumerator()) { Show-MenuOption $option.Key $option.Value }
    $choice = Read-ConsoleInput 'Select an option'
    if ($null -eq $choice -or $choice -eq '0') {
        if ($AsSubmenu) { return }
        exit 0
    }
    try {
        switch ($choice) {
            '1' { New-RouteCandidate }
            '2' { $selected = Select-Candidate; if ($selected) { [void](Show-RouteReview $selected) } }
            '3' { Invoke-RoutePromotion }
            '4' { Open-LocalDirectory $backupDirectory }
            '5' { [void](Invoke-Python 'Regression tests' @('-B', '-m', 'unittest', 'discover', '-s', $PSScriptRoot, '-p', 'test_build_retail_taxi_routes.py')) }
            '6' { Show-Help }
            default { Write-Host 'WARNING: Choose one of the displayed menu options.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    }
}
