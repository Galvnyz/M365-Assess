<#
.SYNOPSIS
    Checks what has to be set up first for features that are not in use.
.DESCRIPTION
    For each licensed feature that is not in use, says whether another feature has to
    be set up first (Ready or Blocked). A feature that is in use, even partly, is never
    blocked. Reads sibling CSVs from the assessment folder. Zero API calls.
.PARAMETER ProjectRoot
    Path to the module root (contains controls/).
.PARAMETER AssessmentFolder
    Path to the assessment output folder (contains sibling CSVs).
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$ProjectRoot,

    [Parameter()]
    [string]$AssessmentFolder
)

function Get-FeatureReadiness {
    <#
    .SYNOPSIS
        One row per feature: In use, Partly set up, Ready, Blocked, Not licensed or Not verified.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject[]]$FeatureAdoption,

        [Parameter(Mandatory)]
        $FeatureMap,

        [Parameter()]
        [string]$OutputPath
    )

    $resultLookup = @{}
    foreach ($row in $FeatureAdoption) { $resultLookup[$row.FeatureId] = $row.Result }

    $results = foreach ($row in $FeatureAdoption) {
        $feature = $FeatureMap.featureGroups.($row.FeatureId)
        if (-not $feature) { continue }

        $blockers = ''
        $state = switch ($row.Result) {
            'Not licensed' { $blockers = "Requires $($feature.licenseName)"; 'Not licensed' }
            'Not verified' { 'Not verified' }
            'Not in use' {
                # Only a prerequisite that is known to be off blocks. An unverified one does not.
                $missing = @($feature.prerequisites | Where-Object { $_ -and $resultLookup[$_] -in 'Not in use', 'Not licensed' })
                $blockers = @($missing | ForEach-Object { "Requires $($FeatureMap.featureGroups.$_.displayName)" }) -join '; '
                if ($missing.Count) { 'Blocked' } else { 'Ready' }
            }
            default { $row.Result }
        }

        [PSCustomObject]@{
            FeatureId      = $row.FeatureId
            FeatureName    = $feature.displayName
            Category       = $feature.category
            ReadinessState = $state
            Blockers       = $blockers
            EffortTier     = $feature.effortTier
            LearnUrl       = $feature.learnUrl
        }
    }

    if ($OutputPath) {
        $results | Export-Csv -Path $OutputPath -Encoding UTF8
        Write-Output "Exported feature readiness ($($results.Count) features) to $OutputPath"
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

    $adpCsvPath = Join-Path -Path $AssessmentFolder -ChildPath '41-Feature-Adoption.csv'
    if (-not (Test-Path -LiteralPath $adpCsvPath)) {
        Write-Warning 'Could not check prerequisites: the Feature Adoption results are missing.'
        return
    }

    Get-FeatureReadiness -FeatureAdoption @(Import-Csv -LiteralPath $adpCsvPath) -FeatureMap $featureMap
}
