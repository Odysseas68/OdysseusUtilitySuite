<#
.SYNOPSIS
Reviews, deploys and restores approved OUS packages through the Python manager.
.PARAMETER FixtureRoot
Existing isolated fixture under the development checkout's tmp/ous-deploy-fixtures.
#>
param([string]$FixtureRoot)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$toolPath = Join-Path $PSScriptRoot 'deploy_addon.py'
if ($FixtureRoot) { $FixtureRoot = [IO.Path]::GetFullPath($FixtureRoot) }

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

function Format-Count([long]$Number) {
    return $Number.ToString('N0', [Globalization.CultureInfo]::InvariantCulture)
}

function Open-Directory([string]$Location) {
    if (-not (Test-Path -LiteralPath $Location -PathType Container)) {
        Write-Host " WARNING: Directory does not exist. $Location" -ForegroundColor Yellow
        return
    }
    Invoke-Item -LiteralPath $Location
}


function Invoke-DeploymentTool([string[]]$ToolArguments) {
    $ErrorActionPreference = 'Continue'
    $arguments = @('-B', $toolPath)
    if ($FixtureRoot) { $arguments += @('--fixture-root', $FixtureRoot) }
    $output = & $pythonPath @arguments @ToolArguments 2>&1
    $code = $LASTEXITCODE
    $report = ($output -join [Environment]::NewLine) | ConvertFrom-Json
    if ($code -ne 0 -and $report.status -notin @('partial', 'failed')) { throw $report.error }
    return $report
}

function Read-Target([switch]$Single) {
    Show-Option 1 'Retail'
    Show-Option 2 'Forever'
    if (-not $Single) { Show-Option 3 'Both' }
    switch (Read-ConsoleInput 'Select a target (Enter to cancel):') {
        '1' { return 'retail' }
        '2' { return 'forever' }
        '3' { if (-not $Single) { return 'both' } }
    }
}

function Read-PackageArguments([switch]$Optional) {
    $heading = if ($Optional) { 'ZIP path (Enter to review inventory only):' } else { 'ZIP path (Enter to cancel):' }
    $archive = Read-ConsoleInput $heading
    if (-not $archive) { return }
    $manifest = Read-ConsoleInput 'Manifest path (Enter for the adjacent versioned manifest):'
    $arguments = @('--package', $archive.Trim().Trim('"'))
    if ($manifest) { $arguments += @('--manifest', $manifest.Trim().Trim('"')) }
    return $arguments
}

function Show-Files([string]$Heading, [object[]]$Items) {
    Show-Section $Heading
    if (-not $Items.Count) {
        Write-Host ' None.' -ForegroundColor DarkGray
        return
    }
    for ($i = 0; $i -lt $Items.Count; $i++) {
        if ($i -gt 0 -and $i % 12 -eq 0) {
            $entry = Read-ConsoleInput "Showing $i of $($Items.Count). Enter for more, CANCEL to return:"
            if ($null -eq $entry -or $entry -eq 'CANCEL') { return }
        }
        Write-Host " $($Items[$i])" -ForegroundColor White
    }
}

function Show-TargetReview($View) {
    Show-Section "$($View.target.client.ToUpperInvariant()) INSTALLATION"
    Show-Value 'Target path' $View.target.path
    Show-Value 'Client Interface' $View.target.interface
    if ($View.installed) {
        $size = ($View.installed.files | Measure-Object -Property bytes -Sum).Sum
        Show-Value 'Installed files' (Format-Count $View.installed.files.Count)
        Show-Value 'Installed bytes' (Format-Count $size)
        if ($View.installed_metadata) {
            Show-Value 'Installed version' $View.installed_metadata.version
            Show-Value 'Installed Interfaces' ($View.installed_metadata.interfaces -join ', ')
        } else {
            Show-Value 'Installed version' 'Unavailable' 'Yellow'
        }
        Show-Value 'Backup required' 'Yes'
    } else {
        Show-Value 'Installation' 'Fresh. No original directory to back up.'
    }
    if ($View.development.Count) { Show-Value 'Workspace indicators' ($View.development -join ', ') 'Yellow' }
    if ($View.changes) {
        foreach ($kind in @('new','modified','unchanged','obsolete','unexpected')) {
            Show-Value $kind (Format-Count $View.changes.$kind.Count)
        }
        foreach ($name in $View.changes.unexpected) { Show-Value 'Unexpected' $name 'Yellow' }
    }
    if ($View.latest_transaction) {
        Show-Value 'Latest transaction' "$($View.latest_transaction.id) ($($View.latest_transaction.phase))"
    }
    if ($null -ne $View.package_match) { Show-Value 'Verified package match' $View.package_match }
}

function Show-ReviewedPlan($Plan) {
    Show-Title '                    OUS Deployment Review'
    Show-Value 'Operation' $Plan.operation
    if ($Plan.package) {
        Show-Value 'Package' $Plan.package.archive
        Show-Value 'Package version' $Plan.package.metadata.version
        Show-Value 'Archive SHA-256' $Plan.package.archive_sha256
        Show-Value 'Manifest SHA-256' $Plan.package.manifest_sha256
    }
    if ($Plan.backup) { Show-Value 'Selected backup' $Plan.backup.id }
    foreach ($view in $Plan.targets) { Show-TargetReview $view }
    Show-Value 'Windows process check' $Plan.running_clients.status
    Show-Value 'Process detail' $Plan.running_clients.detail 'DarkGray'
    Show-Value 'Plan SHA-256' $Plan.plan_sha256 'DarkGray'
    foreach ($warning in $Plan.warnings) { Show-Value 'WARNING' $warning 'Yellow' }
    foreach ($blocker in $Plan.blockers) { Show-Value 'BLOCKED' $blocker 'Red' }
}

function Show-Details($Views) {
    while ((Read-ConsoleInput 'Type FILES for paginated file details, or press Enter to continue:') -ceq 'FILES') {
        foreach ($view in $Views) {
            if ($view.installed) {
                Show-Files "$($view.target.client) installed files (bytes, SHA-256, path)" @(
                    foreach ($row in $view.installed.files) { "$($row.bytes)  $($row.sha256)  $($row.path)" }
                )
                Show-Files "$($view.target.client) installed directories" $view.installed.directories
            }
            if ($view.changes) {
                foreach ($kind in @('new','modified','unchanged','obsolete','unexpected')) {
                    Show-Files "$($view.target.client) $kind" $view.changes.$kind
                }
            }
        }
    }
}

function Show-Outcome($Report) {
    $color = if ($Report.status -eq 'verified') { 'Green' } else { 'Red' }
    Show-Value 'Result' $Report.status $color
    if ($Report.targets) {
        foreach ($row in $Report.targets) {
            Show-Value $row.client $row.status
            if ($row.error) { Show-Value 'Error' $row.error 'Red' }
            if ($row.recovery) { Show-Value 'Recovery' $row.recovery }
            if ($row.recovery_error) { Show-Value 'Recovery error' $row.recovery_error 'Red' }
            if ($row.transaction_path) { Show-Value 'Transaction directory' $row.transaction_path 'DarkGray' }
            if ($row.backup_path) { Show-Value 'Verified backup' $row.backup_path }
            if ($row.original_path) { Show-Value 'Preserved original' $row.original_path }
            if ($row.recovery_paths) {
                foreach ($item in $row.recovery_paths.PSObject.Properties) { Show-Value $item.Name $item.Value 'DarkGray' }
            }
        }
        if ($Report.not_started.Count) { Show-Value 'Not started' ($Report.not_started -join ', ') 'Yellow' }
    } else {
        if ($Report.error) { Show-Value 'Error' $Report.error 'Red' }
        if ($Report.recovery) { Show-Value 'Recovery' $Report.recovery }
        if ($Report.transaction_path) { Show-Value 'Transaction directory' $Report.transaction_path 'DarkGray' }
        if ($Report.backup_path) { Show-Value 'Verified backup' $Report.backup_path }
        if ($Report.original_path) { Show-Value 'Preserved original' $Report.original_path }
        if ($Report.recovery_error) { Show-Value 'Recovery error' $Report.recovery_error 'Red' }
        $paths = if ($Report.paths) { $Report.paths } else { $Report.recovery_paths }
        if ($paths) {
            foreach ($item in $paths.PSObject.Properties) { Show-Value $item.Name $item.Value 'DarkGray' }
        }
    }
}

function Start-DeploymentReview([switch]$Execute) {
    $target = Read-Target
    if (-not $target) { return }
    $packageArguments = @(Read-PackageArguments)
    if (-not $packageArguments.Count) { return }
    $operation = Read-ConsoleInput 'Press Enter for ordinary deployment, or type MIGRATE to review workspace preservation:'
    if ($null -eq $operation -or ($operation -ne '' -and $operation -cne 'MIGRATE')) { return }
    $arguments = @('--target', $target) + $packageArguments
    if ($operation -ceq 'MIGRATE') { $arguments += '--migration' }
    $plan = Invoke-DeploymentTool (@('preview') + $arguments)
    Show-ReviewedPlan $plan
    Show-Details $plan.targets
    if (-not $Execute -or $plan.blockers.Count) { return }
    if ($operation -ceq 'MIGRATE') {
        $migration = Read-ConsoleInput 'Type MIGRATE to approve preserving the complete original workspace for this plan:'
        if ($migration -cne 'MIGRATE') { Write-Host ' WARNING: Migration cancelled.' -ForegroundColor Yellow; return }
        $arguments += @('--migration-plan-sha256', $plan.plan_sha256)
    }
    if ((Read-ConsoleInput 'Type DEPLOY to authorize exactly this plan:') -cne 'DEPLOY') {
        Write-Host ' WARNING: Deployment cancelled.' -ForegroundColor Yellow
        return
    }
    Show-Outcome (Invoke-DeploymentTool (@('deploy', '--confirm', 'DEPLOY', '--plan-sha256', $plan.plan_sha256) + $arguments))
}

function Start-InstalledReview {
    $target = Read-Target
    if (-not $target) { return }
    $arguments = @('review', '--target', $target) + @(Read-PackageArguments -Optional)
    $report = Invoke-DeploymentTool $arguments
    if ($report.package) {
        Show-Value 'Compared package' $report.package.archive
        Show-Value 'Archive SHA-256' $report.package.archive_sha256
    } else {
        Write-Host ' Installation inventory only. Package comparison was not performed.' -ForegroundColor DarkGray
    }
    foreach ($view in $report.targets) { Show-TargetReview $view }
    Show-Details $report.targets
}

function Read-BackupRecord([string]$Target) {
    $report = Invoke-DeploymentTool @('backups', '--target', $Target)
    Show-Section "$Target TRANSACTIONS"
    if (-not $report.backups.Count) {
        Write-Host ' No recognized transactions.' -ForegroundColor DarkGray
        return
    }
    for ($i = 0; $i -lt $report.backups.Count; $i++) {
        $row = $report.backups[$i]
        $kind = if ($row.fresh_install) { 'fresh, no prior backup' } else { $row.operation }
        Show-Option ($i + 1) "$($row.id)  $($row.created)  $($row.phase) ($kind)"
    }
    $entry = Read-ConsoleInput 'Select a transaction number (Enter to cancel):'
    $number = 0
    if ([int]::TryParse($entry, [ref]$number) -and $number -gt 0 -and $number -le $report.backups.Count) {
        return $report.backups[$number - 1]
    }
}

function Start-BackupManager {
    while ($true) {
        Show-Section 'BACKUP AND ROLLBACK MANAGER'
        Show-Option 1 'List and verify a backup'
        Show-Option 2 'Preview or execute rollback'
        Show-Option 3 'Preview or recover an interrupted transaction'
        Show-Option 4 'Open backup directory'
        Show-Option 0 'Return'
        $choice = Read-ConsoleInput 'Select an option:'
        if ($null -eq $choice -or $choice -eq '0') { return }
        if ($choice -eq '4') { Open-Directory $configuration.backup_root; continue }
        if ($choice -notin @('1','2','3')) { continue }
        try {
            $target = Read-Target -Single
            if (-not $target) { continue }
            $selected = Read-BackupRecord $target
            if (-not $selected) { continue }
            $arguments = @('--target', $target, '--backup-id', $selected.id)
            switch ($choice) {
                '1' {
                    $backup = Invoke-DeploymentTool (@('verify-backup') + $arguments)
                    Show-Value 'Verified transaction' $backup.id 'Green'
                    Show-Value 'Original target' $backup.target.path
                    Show-Value 'Original version' $backup.metadata.version
                    Show-Value 'Backup SHA-256' $backup.backup_sha256
                    Show-Value 'Backup path' $backup.backup_path
                    Show-Value 'Preserved original' $backup.original_path
                    if ($backup.fresh_install) { Write-Host ' Fresh installation. There was no prior directory.' }
                    else { Show-Files 'BACKUP CONTENTS' @($backup.inventory.files | ForEach-Object { "$($_.sha256)  $($_.path)" }) }
                }
                '2' {
                    $plan = Invoke-DeploymentTool (@('rollback-preview') + $arguments)
                    Show-ReviewedPlan $plan
                    Show-Details $plan.targets
                    if (-not $plan.blockers.Count -and (Read-ConsoleInput 'Type ROLLBACK to authorize:') -ceq 'ROLLBACK') {
                        Show-Outcome (Invoke-DeploymentTool (@('rollback', '--confirm', 'ROLLBACK', '--plan-sha256', $plan.plan_sha256) + $arguments))
                    }
                }
                '3' {
                    $arguments = @('--target', $target, '--transaction-id', $selected.id)
                    $plan = Invoke-DeploymentTool (@('recover-preview') + $arguments)
                    Show-Value 'Target' $plan.target.path
                    Show-Value 'Interrupted phase' $plan.phase 'Yellow'
                    Show-Value 'Plan SHA-256' $plan.plan_sha256
                    foreach ($item in $plan.paths.PSObject.Properties) { Show-Value $item.Name $item.Value 'DarkGray' }
                    foreach ($blocker in $plan.blockers) { Show-Value 'BLOCKED' $blocker 'Red' }
                    if (-not $plan.blockers.Count -and (Read-ConsoleInput 'Type RECOVER to restore the prior state:') -ceq 'RECOVER') {
                        Show-Outcome (Invoke-DeploymentTool (@('recover', '--confirm', 'RECOVER', '--plan-sha256', $plan.plan_sha256) + $arguments))
                    }
                }
            }
        } catch { Show-Value 'ERROR' $_.Exception.Message 'Red' }
    }
}

try {
    $pythonPath = (Get-Command python -CommandType Application | Select-Object -First 1).Source
    & $pythonPath -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)'
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.9 or later is required.' }
    Set-Location -LiteralPath $repository
    $configuration = Invoke-DeploymentTool @('metadata')
} catch {
    Show-Value 'ERROR' $_.Exception.Message 'Red'
    exit 1
}

while ($true) {
    Show-Title '                    OUS Deployment Manager'
    Show-Value 'Development checkout' $repository 'DarkGray'
    if ($configuration.fixture) { Show-Value 'Target mode' 'ISOLATED FIXTURE' 'Yellow' }
    else { Show-Value 'Target mode' 'ACTUAL GAME INSTALLATIONS' 'Yellow' }
    Show-Value 'Development version' $configuration.metadata.version
    Show-Value 'Retail Interface' ($configuration.metadata.retail_interfaces -join ', ')
    Show-Value 'Forever Interface' ($configuration.metadata.forever_interfaces -join ', ')
    Show-Value 'Retail path' $configuration.paths.retail 'DarkGray'
    Show-Value 'Forever path' $configuration.paths.forever 'DarkGray'
    Write-Host ''
    Show-Option 1 'Preview deployment'
    Show-Option 2 'Deploy addon'
    Show-Option 3 'Review installed addon'
    Show-Option 4 'Backup and rollback manager'
    Show-Option 5 'Open installation directory'
    Show-Option 6 'Run regression tests'
    Show-Option 7 'Help'
    Show-Option 0 'Exit'
    $choice = Read-ConsoleInput 'Select an option:'
    if ($null -eq $choice -or $choice -eq '0') { exit 0 }
    try {
        switch ($choice) {
            '1' { Start-DeploymentReview }
            '2' { Start-DeploymentReview -Execute }
            '3' { Start-InstalledReview }
            '4' { Start-BackupManager }
            '5' {
                $target = Read-Target -Single
                if ($target) {
                    $view = (Invoke-DeploymentTool @('review', '--target', $target)).targets[0]
                    Open-Directory $view.target.path
                }
            }
            '6' {
                & $pythonPath -B -m unittest discover -s $PSScriptRoot -p 'test_deploy_addon.py'
                if ($LASTEXITCODE -ne 0) { throw "Deployment tests failed (exit code $LASTEXITCODE)." }
                Show-Value 'SUCCESS' 'Deployment regressions passed.' 'Green'
            }
            '7' {
                Show-Section 'DEPLOYMENT HELP'
                Write-Host ' Start with a validated ZIP and matching manifest. Preview checks each target independently.'
                Write-Host ' DEPLOY, MIGRATE, ROLLBACK and RECOVER are case-sensitive. Close WoW before writes.'
                Write-Host ' Backups and originals remain outside AddOns. Two-target deployment can partially succeed.'
                Write-Host ' This manager works only on OUS. WTF, SavedVariables, packages, and other addons are outside its scope.'
            }
            default { Show-Value 'WARNING' 'Choose a displayed menu option.' 'Yellow' }
        }
    } catch { Show-Value 'ERROR' $_.Exception.Message 'Red' }
}
