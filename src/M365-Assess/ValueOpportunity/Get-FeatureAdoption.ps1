<#
.SYNOPSIS
    Says whether each licensed feature is in use.
.DESCRIPTION
    Uses the data this run already collected: finalized check results, and files such
    as enrolled devices and role assignments. The rules are in Common\Resolve-FeatureUse.ps1.
    Reads the sibling License Utilization CSV for the license status. Zero new API calls.
.PARAMETER ProjectRoot
    Path to the module root (contains controls/).
.PARAMETER AssessmentFolder
    Path to the assessment output folder (contains sibling CSVs).
.PARAMETER SignalFiles
    Completed and partial collector files from this run. An explicit empty list
    means nothing was collected. Standalone replays use the supplied folder.
.PARAMETER EmptyFiles
    Files of collectors that completed and found nothing, so no CSV was written.
    They let a rule say "no enrolled device" instead of "not collected".
.PARAMETER PartialFiles
    The SignalFiles whose collector reported a problem. A zero count from them proves nothing.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$ProjectRoot,

    [Parameter()]
    [string]$AssessmentFolder,

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$SignalFiles,

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$EmptyFiles = @(),

    [Parameter()]
    [AllowEmptyCollection()]
    [string[]]$PartialFiles = @()
)

. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\Resolve-FeatureUse.ps1')

function Get-FeatureAdoption {
    <#
    .SYNOPSIS
        One row per feature with its result and the evidence that decided it.
    .PARAMETER Checks
        Check rows of this run, keyed by base check ID (without the .1 suffix).
    .PARAMETER Tables
        Collected files of this run, keyed by file name. Each has Rows and Complete.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject[]]$LicenseUtilization,

        [Parameter(Mandatory)]
        $FeatureMap,

        [Parameter()]
        [hashtable]$Checks = @{},

        [Parameter()]
        [hashtable]$Tables = @{},

        [Parameter()]
        [string]$OutputPath
    )

    $results = foreach ($license in $LicenseUtilization) {
        $feature = $FeatureMap.featureGroups.($license.FeatureId)
        if (-not $feature) { continue }

        $use = if ($license.LicenseStatus -eq 'Not licensed') {
            [PSCustomObject]@{ Result = 'Not licensed'; Evidence = ''; EvidenceChecks = ''; EvidenceSource = '' }
        }
        else { Get-FeatureUse -FeatureId $license.FeatureId -Feature $feature -Checks $Checks -Tables $Tables }

        # Don't tell a tenant to start using something it may not own
        if ($license.LicenseStatus -eq 'Unknown' -and $use.Result -eq 'Not in use') {
            $use.Result = 'Not verified'
            $use.Evidence = "$($use.Evidence) The tenant's licenses could not be read."
        }

        [PSCustomObject]@{
            FeatureId      = $license.FeatureId
            FeatureName    = $feature.displayName
            Category       = $feature.category
            Result         = $use.Result
            Evidence       = $use.Evidence
            EvidenceChecks = $use.EvidenceChecks
            EvidenceSource = $use.EvidenceSource
        }
    }

    if ($OutputPath) {
        $results | Export-Csv -Path $OutputPath -Encoding UTF8
        Write-Output "Exported feature adoption ($($results.Count) features) to $OutputPath"
    }
    else {
        Write-Output $results
    }
}

# --- Script entry point (called by orchestrator with -ProjectRoot) ---
if ($ProjectRoot -and $AssessmentFolder) {
    $featureMapPath = Join-Path -Path $ProjectRoot -ChildPath 'controls\sku-feature-map.json'
    if (-not (Test-Path -Path $featureMapPath)) {
        Write-Warning "sku-feature-map.json not found at $featureMapPath"
        return
    }
    $featureMap = Get-Content -Path $featureMapPath -Raw | ConvertFrom-Json

    $licCsvPath = Join-Path -Path $AssessmentFolder -ChildPath '40-License-Utilization.csv'
    if (-not (Test-Path -LiteralPath $licCsvPath)) {
        Write-Warning 'Could not judge feature use: the License Utilization results are missing.'
        return
    }

    # Use the same final statuses as the report. Collector-local signals can
    # precede evidence checks, and session globals can belong to another run.
    $checks = @{}
    $tables = @{}
    if (-not $PSBoundParameters.ContainsKey('SignalFiles')) {
        $SignalFiles = @(Get-ChildItem -LiteralPath $AssessmentFolder -Filter '*.csv' -File | ForEach-Object Name)
    }
    # Files that a rule counts. Others are read only when they hold check results.
    $countedFiles = '03-MFA-Report.csv', '04-Admin-Roles.csv', '05-Conditional-Access.csv', '13-Device-Summary.csv',
        '14-Compliance-Policies.csv', '15p-Feature-Settings.csv', '17-Improvement-Actions.csv', '18c-Feature-Settings.csv',
        '19-DLP-Policies.csv', '19d-Feature-Settings.csv', '44-Service-Usage.csv'
    foreach ($file in $SignalFiles) {
        if ($file -notmatch '^[0-9][\w-]*\.csv$') { continue }
        $path = Join-Path $AssessmentFolder $file
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ($file -in $countedFiles) {
            $tables[$file] = [PSCustomObject]@{ Rows = @(Import-Csv -LiteralPath $path); Complete = $file -notin $PartialFiles }
            continue
        }
        $header = Get-Content -LiteralPath $path -TotalCount 1
        if ($header -notmatch '\bCheckId\b' -or $header -notmatch '\bStatus\b') { continue }
        foreach ($row in Import-Csv -LiteralPath $path) {
            if (-not $row.CheckId) { continue }
            $baseId = $row.CheckId -replace '\.\d+$'
            if (-not $checks.ContainsKey($baseId)) { $checks[$baseId] = [System.Collections.Generic.List[object]]::new() }
            $checks[$baseId].Add($row)
        }
    }
    foreach ($file in $EmptyFiles) {
        if ($file -in $countedFiles -and -not $tables.ContainsKey($file)) {
            $tables[$file] = [PSCustomObject]@{ Rows = @(); Complete = $true }
        }
    }

    Get-FeatureAdoption -LicenseUtilization @(Import-Csv -LiteralPath $licCsvPath) -FeatureMap $featureMap -Checks $checks -Tables $tables
}
