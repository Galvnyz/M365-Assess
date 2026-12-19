<#
.SYNOPSIS
    Loads the control registry and builds lookup tables for the report layer.
.DESCRIPTION
    Loads check data from the local controls/registry.json file (synced from
    CheckID via CI). Returns a hashtable keyed by CheckId with framework
    mappings and risk severity.

    Supports both CheckID schema versions:
    - v1.x: licensing.requiredServicePlans (array of plan IDs)
    - v2.0.0: licensing.minimum ("E3" or "E5") normalized via licensing-overlay.json

    Also builds a reverse lookup from CIS control IDs to CheckIds (stored
    under the special key '__cisReverseLookup') for backward compatibility
    with CSVs that still use the CisControl column.
.PARAMETER ControlsPath
    Path to the controls/ directory containing registry.json,
    risk-severity.json, and licensing-overlay.json.
.PARAMETER CisFrameworkId
    Framework ID for the active CIS benchmark version, used for the reverse
    lookup. Defaults to 'cis-m365-v6'.
.OUTPUTS
    [hashtable] - Keys are CheckIds, values are registry entry objects.
    Special key '__cisReverseLookup' maps CIS control IDs to CheckIds.
    Each entry carries severityRated ($true when risk-severity.json has an
    explicit rating; $false means riskSeverity is the 'Medium' default).
.NOTES
    When controls/sync-scope.json is present, checks whose collector is not in
    its allowlist are excluded at load time (defense-in-depth behind the sync
    workflow's M365 partition). Checks listed in its excludedCheckIds map
    (upstream duplicates of emitted checks, #1091) are excluded the same way.
#>
function Import-ControlRegistry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ControlsPath,

        [Parameter()]
        [string]$CisFrameworkId = 'cis-m365-v6'
    )

    $registryPath = Join-Path -Path $ControlsPath -ChildPath 'registry.json'
    if (-not (Test-Path -Path $registryPath)) {
        Write-Warning "Control registry not found: $registryPath"
        return @{}
    }

    $raw = Get-Content -Path $registryPath -Raw | ConvertFrom-Json
    $checks = @($raw.checks)
    $schemaVersion = if ($raw.PSObject.Properties.Name -contains 'schemaVersion') { $raw.schemaVersion } else { '1.x' }
    Write-Verbose "Loaded $($checks.Count) checks from registry.json (schema $schemaVersion, data $($raw.dataVersion))"

    # Scope guard: registry.json is partitioned to M365-scoped collectors at sync
    # time (sync-checkid.yml). If an unpartitioned registry slips through (manual
    # edit, sync filter failure), exclude out-of-scope checks here so check counts,
    # progress totals, and report denominators stay honest. Controls directories
    # without sync-scope.json (e.g. test fixtures) load unfiltered.
    $scopePath = Join-Path -Path $ControlsPath -ChildPath 'sync-scope.json'
    if (Test-Path -Path $scopePath) {
        $scopeData = Get-Content -Path $scopePath -Raw | ConvertFrom-Json
        $allowedCollectors = @($scopeData.collectors)
        if ($allowedCollectors.Count -gt 0) {
            $inScope = @($checks | Where-Object { -not $_.collector -or $allowedCollectors -contains $_.collector })
            $outOfScope = $checks.Count - $inScope.Count
            if ($outOfScope -gt 0) {
                Write-Warning "Import-ControlRegistry: excluded $outOfScope registry entries outside the M365 collector scope (see controls/sync-scope.json). Re-run the CheckID sync to repartition registry.json."
                $checks = $inScope
            }
        }
        # Upstream duplicates of checks a collector already emits (#1091). The sync
        # drops them too; this keeps a hand-synced registry from counting them.
        if ($scopeData.PSObject.Properties.Name -contains 'excludedCheckIds' -and $scopeData.excludedCheckIds) {
            $excludedIds = @($scopeData.excludedCheckIds.PSObject.Properties.Name)
            $kept = @($checks | Where-Object { $excludedIds -notcontains $_.checkId })
            $duplicateCount = $checks.Count - $kept.Count
            if ($duplicateCount -gt 0) {
                Write-Warning "Import-ControlRegistry: excluded $duplicateCount registry entries listed in sync-scope.json excludedCheckIds. Re-run the CheckID sync to repartition registry.json."
                $checks = $kept
            }
        }
    }

    # Load licensing overlay (M365-Assess-specific service plan gating)
    $licensingOverlay = @{}
    $overlayPath = Join-Path -Path $ControlsPath -ChildPath 'licensing-overlay.json'
    if (Test-Path -Path $overlayPath) {
        $overlayData = Get-Content -Path $overlayPath -Raw | ConvertFrom-Json
        foreach ($prop in $overlayData.checks.PSObject.Properties) {
            $licensingOverlay[$prop.Name] = @($prop.Value)
        }
        Write-Verbose "Loaded $($licensingOverlay.Count) licensing overrides from licensing-overlay.json"
    }

    # Build hashtable keyed by CheckId
    $lookup = @{}
    $cisReverse = @{}

    foreach ($check in $checks) {
        # Normalize licensing across schema versions:
        # v1.x: { requiredServicePlans: [...] }  — pass through
        # v2.0.0: { minimum: "E3"|"E5" }         — resolved via licensing-overlay.json
        # Initialize to empty array; only populated if overlay or v1.x data matches.
        # Note: $requiredPlans must be declared with @() before conditional mutation —
        # assigning @() via an if/else expression returns $null in PowerShell because
        # an empty array emits nothing to the pipeline in that context.
        $requiredPlans = @()
        if ($licensingOverlay.ContainsKey($check.checkId)) {
            $requiredPlans = $licensingOverlay[$check.checkId]
        } elseif ($check.licensing -and $check.licensing.PSObject.Properties.Name -contains 'requiredServicePlans') {
            $requiredPlans = @($check.licensing.requiredServicePlans)
        }

        $entry = @{
            checkId           = $check.checkId
            name              = $check.name
            category          = $check.category
            collector         = $check.collector
            hasAutomatedCheck = $check.hasAutomatedCheck
            licensing         = @{ requiredServicePlans = $requiredPlans }
            frameworks        = @{}
            scf               = $check.scf           # PSCustomObject from CheckID v2.0.0; $null for local extensions
            impactRating      = $check.impactRating   # PSCustomObject from CheckID v2.0.0; $null for local extensions
            remediation       = if ($check.remediation) { [string]$check.remediation } else { '' }  # empty string not $null
            # #1052: narrative and planning fields the report reads per finding.
            # Missing here meant every finding fell back to defaults.
            impact            = if ($check.impact) { [string]$check.impact } else { $null }
            rationale         = if ($check.rationale) { [string]$check.rationale } else { $null }
            references        = @(if ($check.references) { @($check.references | Where-Object { $_ -and $_.url }) })
            effort            = ConvertTo-EffortTier -Effort $check.effort
            effortDetail      = $check.effort     # CheckID v2 object: complexity, isPhased, phaseCount, disruptionRisk
        }

        # Convert framework PSCustomObject properties to hashtable
        foreach ($prop in $check.frameworks.PSObject.Properties) {
            $entry.frameworks[$prop.Name] = $prop.Value
        }

        $entry.riskSeverity = 'Medium'  # default, overridden from risk-severity.json below
        $entry.severityRated = $false   # flipped to $true when risk-severity.json has an explicit rating
        $lookup[$check.checkId] = $entry

        # Build CIS reverse lookup (parameterized for version upgrades)
        $cisMapping = $check.frameworks.$CisFrameworkId
        if ($cisMapping -and $cisMapping.controlId) {
            $cisReverse[$cisMapping.controlId] = $check.checkId
        }
    }

    $lookup['__cisReverseLookup'] = $cisReverse

    # Load risk severity overlay (local to M365-Assess, not in CheckID)
    $severityPath = Join-Path -Path $ControlsPath -ChildPath 'risk-severity.json'
    if (Test-Path -Path $severityPath) {
        $severityData = Get-Content -Path $severityPath -Raw | ConvertFrom-Json
        foreach ($prop in $severityData.checks.PSObject.Properties) {
            if ($lookup.ContainsKey($prop.Name)) {
                $lookup[$prop.Name].riskSeverity = $prop.Value
                $lookup[$prop.Name].severityRated = $true
            }
        }
    }

    # Load learnMore overlay (local to M365-Assess, not in CheckID)
    $learnMorePath = Join-Path -Path $ControlsPath -ChildPath 'learn-more.json'
    if (Test-Path -Path $learnMorePath) {
        $learnMoreData = Get-Content -Path $learnMorePath -Raw | ConvertFrom-Json
        foreach ($prop in $learnMoreData.checks.PSObject.Properties) {
            if ($lookup.ContainsKey($prop.Name)) {
                $lookup[$prop.Name].learnMore = $prop.Value
            }
        }
    }

    # Keep corrections to published Microsoft behavior across upstream registry syncs.
    $guidancePath = Join-Path -Path $ControlsPath -ChildPath 'guidance-overrides.json'
    if (Test-Path -LiteralPath $guidancePath) {
        $guidance = Get-Content -LiteralPath $guidancePath -Raw | ConvertFrom-Json -AsHashtable
        foreach ($id in $guidance.checks.Keys) {
            if ($lookup.ContainsKey($id)) {
                $lookup[$id].impact = $guidance.checks[$id].impact
                $lookup[$id].rationale = $guidance.checks[$id].rationale
            }
        }
    }

    return $lookup
}

function ConvertTo-EffortTier {
    <#
    .SYNOPSIS
        Maps a CheckID effort block to the report's small | medium | large tier (#1052).
    .DESCRIPTION
        CheckID v2 registry entries describe effort as an object whose
        complexity runs from 1 (single config toggle) to 5 (multi-team,
        multi-phase project). The report, remediation lanes and XLSX work with
        three tiers: complexity 1-2 is small, 3 is medium, 4-5 is large.
        A plain tier string passes through. Anything else is medium, the
        documented default.
    .PARAMETER Effort
        The registry entry's effort value: object, string or $null.
    .OUTPUTS
        System.String - 'small', 'medium' or 'large'.
    .EXAMPLE
        ConvertTo-EffortTier -Effort ([pscustomobject]@{ complexity = 2 })   # small
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Effort
    )

    if ($null -eq $Effort) { return 'medium' }
    if ($Effort -is [string]) {
        $tier = $Effort.Trim().ToLowerInvariant()
        if ($tier -in @('small', 'medium', 'large')) { return $tier }
        return 'medium'
    }

    $complexity = $null
    if ($Effort -is [System.Collections.IDictionary]) { $complexity = $Effort['complexity'] }
    elseif ($Effort.PSObject.Properties['complexity']) { $complexity = $Effort.complexity }

    $value = 0
    if ($null -eq $complexity -or -not [int]::TryParse([string]$complexity, [ref]$value)) { return 'medium' }
    if ($value -le 2) { return 'small' }
    if ($value -ge 4) { return 'large' }
    return 'medium'
}
