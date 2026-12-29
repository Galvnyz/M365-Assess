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
    .PARAMETER Subscription
        Rows of 43-Subscriptions.csv. A feature that only a trial supplies names it (#1397).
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
        $FeatureMap,

        [Parameter()]
        [AllowNull()][AllowEmptyCollection()]
        [object[]]$Subscription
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
    $current = @($Subscription | Where-Object { $_.License -and $_.Status -in 'Enabled', 'Warning' })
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
        # A paid subscription for any of the products keeps the feature after the trial.
        if ($entry.products.Count -and $entry.result -in 'In use', 'Partly set up') {
            $supply = @($current | Where-Object { $_.License -in $entry.products })
            $isTrialOnly = @($entry.products | Where-Object { $_ -notin $supply.License }).Count -eq 0 -and
                @($supply | Where-Object { "$($_.IsTrial)" -ne 'True' }).Count -eq 0
            if ($isTrialOnly) {
                $last = @($supply | Sort-Object -Property NextDate -Descending)[0]
                $entry.trial = [ordered]@{ product = [string]$last.License; date = [string]$last.NextDate }
            }
        }
        $features.Add($entry)
    }

    [ordered]@{
        licensesRead = @($licenses | Where-Object LicenseStatus -eq 'Unknown').Count -eq 0
        features     = $features.ToArray()
        notLicensed  = $notLicensed.ToArray()
    }
}

function ConvertTo-ValueOpportunityRow {
    <#
    .SYNOPSIS
        Turns the result of Measure-ValueOpportunity into rows for the Excel workbook (#1400).
    .DESCRIPTION
        One row per licensed feature, with the words and the order of the report page.
    .PARAMETER Value
        The result of Measure-ValueOpportunity.
    .EXAMPLE
        ConvertTo-ValueOpportunityRow -Value $value | Export-Excel -Path $path -WorksheetName 'Value Opportunity'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Value)

    $efforts = @{ 'Quick Win' = 'Low'; 'Medium' = 'Medium'; 'Strategic' = 'Larger project' }
    # Not Sort-Object: the page shows the areas in the order in which the features list them.
    foreach ($category in @($Value.features.category | Select-Object -Unique)) {
        foreach ($feature in @($Value.features | Where-Object { $_.category -eq $category })) {
            [PSCustomObject][ordered]@{
                'Area'           = $category
                'Feature'        = $feature.name
                'Result'         = $feature.result
                'What was found' = $feature.evidence
                'Included in'    = if ($Value.licensesRead) { $feature.products -join '; ' } else { 'The licenses could not be read' }
                'Effort'         = $efforts["$($feature.effort)"]
                'Set up first'   = $feature.needsFirst -join '; '
                'Checks'         = $feature.checks -join ', '
                'Source file'    = $feature.source
                'Microsoft Learn' = $feature.learnUrl
            }
        }
    }
}
