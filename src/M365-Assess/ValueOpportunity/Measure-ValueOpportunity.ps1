function Measure-ValueOpportunity {
    <#
    .SYNOPSIS
        Joins the three Value Opportunity results into the valueOpportunity part of the report data.
    .DESCRIPTION
        Returns one entry per licensed feature, and the features that need another license.
        There is no overall percentage: the features differ too much in size to add up.
        When the licenses could not be read, licensesRead is $false and every feature is
        listed with the result that the collected data supports.
        Returns nothing for results that an older version of the module wrote, because
        their columns answer a different question.
    .PARAMETER LicenseUtilization
        Rows of 40-License-Utilization.csv.
    .PARAMETER FeatureAdoption
        Rows of 41-Feature-Adoption.csv.
    .PARAMETER FeatureReadiness
        Rows of 42-Feature-Readiness.csv.
    .PARAMETER FeatureMap
        Parsed sku-feature-map.json.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter()]
        [AllowNull()][AllowEmptyCollection()]
        [object[]]$LicenseUtilization,

        [Parameter()]
        [AllowNull()][AllowEmptyCollection()]
        [object[]]$FeatureAdoption,

        [Parameter()]
        [AllowNull()][AllowEmptyCollection()]
        [object[]]$FeatureReadiness,

        [Parameter(Mandatory)]
        $FeatureMap
    )

    $licenses = @($LicenseUtilization | Where-Object { $_.FeatureId -and $_.LicenseStatus })
    $results = @{}
    foreach ($row in @($FeatureAdoption | Where-Object { $_.FeatureId -and $_.Result })) { $results[$row.FeatureId] = $row }
    $readiness = @{}
    foreach ($row in @($FeatureReadiness | Where-Object { $_.FeatureId })) { $readiness[$row.FeatureId] = $row }
    if (-not $licenses.Count -or -not $results.Count -or -not $readiness.Count) { return }

    $split = { param($text, $separator) @("$text" -split $separator | ForEach-Object Trim | Where-Object { $_ }) }
    $features = [System.Collections.Generic.List[object]]::new()
    $notLicensed = [System.Collections.Generic.List[object]]::new()
    foreach ($license in $licenses) {
        $id = $license.FeatureId
        $feature = $FeatureMap.featureGroups.$id
        $row = $results[$id]
        if (-not $feature -or -not $row) { continue }

        $entry = [ordered]@{
            id          = $id
            name        = $feature.displayName
            description = $feature.description
            category    = $feature.category
            learnUrl    = $feature.learnUrl
        }
        if ($license.LicenseStatus -eq 'Not licensed') {
            $entry.licenseName = $feature.licenseName
            $notLicensed.Add($entry)
            continue
        }
        $entry.result     = $row.Result
        $entry.evidence   = $row.Evidence
        $entry.checks     = @(& $split $row.EvidenceChecks ',')
        $entry.source     = $row.EvidenceSource
        $entry.products   = @(& $split $license.Products ';')
        $entry.effort     = $feature.effortTier
        $entry.needsFirst = @(if ($readiness[$id].ReadinessState -eq 'Blocked') {
                & $split $readiness[$id].Blockers ';' | ForEach-Object { $_ -replace '^Requires ' }
            })
        $features.Add($entry)
    }

    [ordered]@{
        licensesRead = @($licenses | Where-Object LicenseStatus -eq 'Unknown').Count -eq 0
        features     = $features.ToArray()
        notLicensed  = $notLicensed.ToArray()
    }
}
