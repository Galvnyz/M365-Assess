BeforeDiscovery {
    # Features that each product must and must not include. Between the two lists sit features
    # that Microsoft adds to a product over time, such as Defender for Office 365 in E3.
    $base = 'conditional-access', 'mfa-enforcement', 'device-management', 'dlp-policies', 'sensitivity-labels', 'data-retention'
    $office = 'defender-safe-links', 'defender-safe-attachments', 'defender-antiphishing'
    $p2 = 'privileged-identity-management', 'identity-protection'
    $e5 = $p2 + 'customer-lockbox', 'defender-priority-accounts', 'defender-cloud-apps', 'defender-endpoint'
    $script:products = @(
        @{ Sku = 'SPE_E5'; With = $base + $office + $e5; Without = @() }
        @{ Sku = 'M365_G5_GCC'; With = $base + $office + $e5; Without = @() }
        @{ Sku = 'SPE_E5_USGOV_GCCHIGH'; With = $base + $office + $e5; Without = @() }
        @{ Sku = 'SPE_E3'; With = $base; Without = $e5 }
        @{ Sku = 'M365EDU_A3_FACULTY'; With = $base; Without = $e5 }
        @{ Sku = 'M365_G3_GOV'; With = $base; Without = $e5 }
        @{ Sku = 'SPB'; With = $base + $office + 'defender-endpoint'; Without = $p2 + 'customer-lockbox', 'defender-priority-accounts' }
        @{ Sku = 'SPE_F1'; With = 'conditional-access', 'mfa-enforcement', 'device-management'; Without = $e5 }
    )
}

BeforeAll {
    $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$moduleRoot/ValueOpportunity/Get-LicenseUtilization.ps1"
    $script:map = Get-Content "$moduleRoot/controls/sku-feature-map.json" -Raw | ConvertFrom-Json
    $script:plans = Import-Csv "$moduleRoot/assets/sku-friendly-names.csv" | Group-Object { $_.String_Id.Trim() } -AsHashTable

    function New-TestLicense {
        # The shape of Resolve-TenantLicenses, from the plans in Microsoft's list
        param([string[]]$Sku, [switch]$Unresolved)
        $active = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $planSkus = @{}
        foreach ($name in $Sku) {
            foreach ($plan in $script:plans[$name].Service_Plan_Name) { $null = $active.Add($plan); $planSkus[$plan] = @($planSkus[$plan]) + $name | Where-Object { $_ } }
        }
        @{ ActiveServicePlans = $active; SkuPartNumbers = $Sku; PlanSkus = $planSkus; Resolved = -not $Unresolved }
    }
}

Describe 'Get-LicenseUtilization' {
    It 'finds the features of <Sku>' -ForEach $script:products {
        $script:plans.ContainsKey($Sku) | Should -BeTrue
        $rows = Get-LicenseUtilization -TenantLicenses (New-TestLicense $Sku) -FeatureMap $script:map
        $licensed = @($rows | Where-Object LicenseStatus -eq 'Licensed')
        foreach ($id in $With) { $licensed.FeatureId | Should -Contain $id }
        foreach ($id in $Without) { $licensed.FeatureId | Should -Not -Contain $id }
        $licensed.Products | Sort-Object -Unique | Should -Be $Sku
    }

    It 'names each product once and leaves settings out' {
        $rows = Get-LicenseUtilization -TenantLicenses (New-TestLicense 'SPE_E3', 'SPB') -FeatureMap $script:map -ProductNames @{ SPE_E3 = 'Microsoft 365 E3'; SPB = 'Microsoft 365 Business Premium' }
        ($rows | Where-Object FeatureId -eq 'conditional-access').Products | Should -BeExactly 'Microsoft 365 Business Premium; Microsoft 365 E3'
        $rows.FeatureId | Should -Contain 'conditional-access'
        foreach ($row in $rows) { $script:map.featureGroups.($row.FeatureId).kind | Should -Be 'feature' }
    }

    It 'names the license that adds a missing feature' {
        $rows = Get-LicenseUtilization -TenantLicenses (New-TestLicense 'SPE_E3') -FeatureMap $script:map
        $row = $rows | Where-Object FeatureId -eq 'customer-lockbox'
        $row.LicenseStatus | Should -Be 'Not licensed'
        $row.LicenseName | Should -Be 'Office 365 E5'
        $row.Products | Should -BeNullOrEmpty
    }

    It 'says Unknown for every feature when the licenses could not be read' {
        $rows = Get-LicenseUtilization -TenantLicenses (New-TestLicense -Unresolved) -FeatureMap $script:map
        $rows.LicenseStatus | Sort-Object -Unique | Should -Be 'Unknown'
    }

    It 'finds Power BI by its own plans, not by an Exchange plan' {
        $script:map.featureGroups.PSObject.Properties | Where-Object { $_.Value.displayName -match 'Power BI' } | ForEach-Object {
            $_.Value.servicePlans | Should -Match '^BI_AZURE_'
        }
    }
}

Describe 'Get-LicenseUtilization collector' {
    BeforeAll {
        function global:Get-MgSubscribedSku {
            [CmdletBinding()] param([switch]$All)
            $plan = [PSCustomObject]@{ ServicePlanName = 'AAD_PREMIUM'; ProvisioningStatus = 'Success' }
            [PSCustomObject]@{ SkuPartNumber = 'SPE_E3'; CapabilityStatus = 'Enabled'; ServicePlans = @($plan) }
            [PSCustomObject]@{ SkuPartNumber = 'EMS'; CapabilityStatus = 'Warning'; ServicePlans = @($plan) }
            [PSCustomObject]@{ SkuPartNumber = 'EMSPREMIUM'; CapabilityStatus = 'Suspended'; ServicePlans = @([PSCustomObject]@{ ServicePlanName = 'AAD_PREMIUM_P2'; ProvisioningStatus = 'Success' }) }
        }
    }
    AfterAll { Remove-Item function:global:Get-MgSubscribedSku -ErrorAction SilentlyContinue }

    It 'skips a suspended subscription and takes product names from the run, then from the bundled list' {
        [PSCustomObject]@{ SkuPartNumber = 'SPE_E3'; License = 'Current name of E3' } | Export-Csv "$TestDrive/08-License-Summary.csv"
        $rows = & "$script:moduleRoot/ValueOpportunity/Get-LicenseUtilization.ps1" -ProjectRoot $script:moduleRoot -AssessmentFolder $TestDrive
        $rows.Count | Should -Be @($script:map.featureGroups.PSObject.Properties | Where-Object { $_.Value.kind -eq 'feature' }).Count
        ($rows | Where-Object FeatureId -eq 'conditional-access').Products | Should -BeExactly 'Current name of E3; Enterprise Mobility + Security E3'
        ($rows | Where-Object FeatureId -eq 'privileged-identity-management').LicenseStatus | Should -Be 'Not licensed'
    }
}
