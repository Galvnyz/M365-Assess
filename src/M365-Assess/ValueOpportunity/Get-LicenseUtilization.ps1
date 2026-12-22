<#
.SYNOPSIS
    Cross-references tenant licenses against the feature map.
.DESCRIPTION
    For each feature in sku-feature-map.json, checks if the tenant has any of the
    service plans that include it, and names the products that supply them. Entries
    of kind 'setting' are left out: they harden a service that is always on, so
    there is nothing to adopt. Findings covers them.
    Called by the orchestrator as a data collector (with -ProjectRoot param)
    or dot-sourced by tests to access the Get-LicenseUtilization function.
.PARAMETER ProjectRoot
    Path to the module root (contains controls/). When provided, runs as
    a self-contained script.
.PARAMETER AssessmentFolder
    Path to the assessment output folder. Passed by the orchestrator via PassProjectContext.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$ProjectRoot,

    [Parameter()]
    [string]$AssessmentFolder
)

function Get-LicenseUtilization {
    <#
    .SYNOPSIS
        One row per feature with its license status and the products that include it.
    .PARAMETER TenantLicenses
        Output of Resolve-TenantLicenses. When Resolved is $false, every feature is Unknown.
    .PARAMETER ProductNames
        Display name per SkuPartNumber. A product without one keeps its SkuPartNumber.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$TenantLicenses,

        [Parameter(Mandatory)]
        $FeatureMap,

        [Parameter()]
        [hashtable]$ProductNames = @{},

        [Parameter()]
        [string]$OutputPath
    )

    $resolved = -not $TenantLicenses.ContainsKey('Resolved') -or $TenantLicenses.Resolved

    $results = foreach ($entry in $FeatureMap.featureGroups.PSObject.Properties) {
        $feature = $entry.Value
        if ($feature.kind -eq 'setting') { continue }

        $plans = @($feature.servicePlans | Where-Object { $TenantLicenses.ActiveServicePlans.Contains($_) })
        $products = @(foreach ($plan in $plans) {
            foreach ($sku in $TenantLicenses.PlanSkus.$plan) { if ($ProductNames[$sku]) { $ProductNames[$sku] } else { $sku } }
        }) | Sort-Object -Unique

        [PSCustomObject]@{
            FeatureId     = $entry.Name
            FeatureName   = $feature.displayName
            Category      = $feature.category
            LicenseStatus = if (-not $resolved) { 'Unknown' } elseif ($plans.Count) { 'Licensed' } else { 'Not licensed' }
            Products      = $products -join '; '
            SourcePlans   = $plans -join ', '
            LicenseName   = $feature.licenseName
            EffortTier    = $feature.effortTier
            LearnUrl      = $feature.learnUrl
        }
    }

    if ($OutputPath) {
        $results | Export-Csv -Path $OutputPath -Encoding UTF8
        Write-Output "Exported license utilization ($($results.Count) features) to $OutputPath"
    }
    else {
        Write-Output $results
    }
}

# --- Script entry point (called by orchestrator with -ProjectRoot) ---
if ($ProjectRoot) {
    $featureMapPath = Join-Path -Path $ProjectRoot -ChildPath 'controls\sku-feature-map.json'
    if (-not (Test-Path -Path $featureMapPath)) {
        Write-Warning "sku-feature-map.json not found at $featureMapPath"
        return
    }
    $featureMap = Get-Content -Path $featureMapPath -Raw | ConvertFrom-Json

    $resolverPath = Join-Path -Path $ProjectRoot -ChildPath 'Common\Resolve-TenantLicenses.ps1'
    if (-not (Test-Path -Path $resolverPath)) {
        Write-Warning "Resolve-TenantLicenses.ps1 not found"
        return
    }
    . $resolverPath
    $tenantLicenses = Resolve-TenantLicenses

    # The license report of this run has current names. The bundled list fills the rest.
    $productNames = @{}
    $licenseCsv = if ($AssessmentFolder) { Join-Path -Path $AssessmentFolder -ChildPath '08-License-Summary.csv' }
    if ($licenseCsv -and (Test-Path -LiteralPath $licenseCsv)) {
        foreach ($row in Import-Csv -LiteralPath $licenseCsv) {
            if ($row.SkuPartNumber) { $productNames[$row.SkuPartNumber] = $row.License }
        }
    }
    $bundledCsv = Join-Path -Path $ProjectRoot -ChildPath 'assets\sku-friendly-names.csv'
    if (@($tenantLicenses.SkuPartNumbers | Where-Object { -not $productNames[$_] }).Count -and (Test-Path -Path $bundledCsv)) {
        foreach ($row in Import-Csv -Path $bundledCsv) {
            $sku = $row.String_Id.Trim()
            if (-not $productNames[$sku]) { $productNames[$sku] = $row.Product_Display_Name }
        }
    }

    Get-LicenseUtilization -TenantLicenses $tenantLicenses -FeatureMap $featureMap -ProductNames $productNames
}
