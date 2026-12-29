BeforeAll {
    $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$moduleRoot/ValueOpportunity/Measure-ValueOpportunity.ps1"
    . "$moduleRoot/Common/Build-ReportData.ps1"
    $script:map = Get-Content "$moduleRoot/controls/sku-feature-map.json" -Raw | ConvertFrom-Json
    $script:licenses = @(
        [PSCustomObject]@{ FeatureId = 'identity-protection'; LicenseStatus = 'Licensed'; Products = 'Microsoft 365 E5; Microsoft Entra ID P2' }
        [PSCustomObject]@{ FeatureId = 'dlp-policies'; LicenseStatus = 'Licensed'; Products = 'Microsoft 365 E5' }
        [PSCustomObject]@{ FeatureId = 'customer-lockbox'; LicenseStatus = 'Not licensed'; Products = '' }
    )
    $script:adoption = @(
        [PSCustomObject]@{ FeatureId = 'identity-protection'; Result = 'Not in use'; Evidence = 'No policy.'; EvidenceChecks = 'CA-SIGNINRISK-001, CA-USERRISK-001'; EvidenceSource = '' }
        [PSCustomObject]@{ FeatureId = 'dlp-policies'; Result = 'In use'; Evidence = 'One policy.'; EvidenceChecks = 'COMPLIANCE-DLP-001'; EvidenceSource = '' }
        [PSCustomObject]@{ FeatureId = 'customer-lockbox'; Result = 'Not licensed'; Evidence = ''; EvidenceChecks = ''; EvidenceSource = '' }
    )
    $script:readiness = @(
        [PSCustomObject]@{ FeatureId = 'identity-protection'; ReadinessState = 'Blocked'; Blockers = 'Requires Multi-Factor Authentication' }
        [PSCustomObject]@{ FeatureId = 'dlp-policies'; ReadinessState = 'In use'; Blockers = '' }
        [PSCustomObject]@{ FeatureId = 'customer-lockbox'; ReadinessState = 'Not licensed'; Blockers = 'Requires Office 365 E5' }
    )
    $script:read = { param([hashtable]$SectionData) (Build-ReportDataJson -SectionData $SectionData).Substring('window.REPORT_DATA = '.Length).TrimEnd(';') }
}

Describe 'Measure-ValueOpportunity' {
    It 'separates licensed features from those that need another license' {
        $value = Measure-ValueOpportunity -LicenseUtilization $licenses -FeatureAdoption $adoption -FeatureReadiness $readiness -FeatureMap $map
        $value.licensesRead | Should -BeTrue
        $value.features.id | Should -Be 'identity-protection', 'dlp-policies'
        $value.features[0].checks | Should -Be 'CA-SIGNINRISK-001', 'CA-USERRISK-001'
        $value.features[0].products | Should -Be 'Microsoft 365 E5', 'Microsoft Entra ID P2'
        $value.features[0].needsFirst | Should -Be 'Multi-Factor Authentication'
        $value.features[1].needsFirst | Should -BeNullOrEmpty
        $value.notLicensed.licenseName | Should -Be 'Office 365 E5'
    }

    It 'names a trial only when nothing else supplies the feature (#1397)' {
        $trial = [PSCustomObject]@{ License = 'Microsoft 365 E5'; Status = 'Enabled'; IsTrial = 'True'; NextDate = '2027-01-15' }
        $paid = [PSCustomObject]@{ License = 'Microsoft 365 E5'; Status = 'Enabled'; IsTrial = 'False'; NextDate = '2027-06-01' }
        $common = @{ LicenseUtilization = $licenses; FeatureAdoption = $adoption; FeatureReadiness = $readiness; FeatureMap = $map }
        $value = Measure-ValueOpportunity @common -Subscription $trial
        $value.features[1].trial.product, $value.features[1].trial.date | Should -Be 'Microsoft 365 E5', '2027-01-15'
        $value.features[0].Contains('trial') | Should -BeFalse -Because 'it is not in use'
        (Measure-ValueOpportunity @common -Subscription $trial, $paid).features[1].Contains('trial') | Should -BeFalse
        (Measure-ValueOpportunity @common).features[1].Contains('trial') | Should -BeFalse
    }

    It 'says when the licenses could not be read' {
        $unknown = [PSCustomObject]@{ FeatureId = 'dlp-policies'; LicenseStatus = 'Unknown'; Products = '' }
        $value = Measure-ValueOpportunity -LicenseUtilization $unknown -FeatureAdoption $adoption -FeatureReadiness $readiness -FeatureMap $map
        $value.licensesRead | Should -BeFalse
        $value.features.Count | Should -Be 1
        $value.notLicensed.Count | Should -Be 0
    }

    It 'returns nothing for files of an older version or an incomplete section' {
        $old = [PSCustomObject]@{ FeatureId = 'dlp-policies'; IsLicensed = 'True' }
        Measure-ValueOpportunity -LicenseUtilization $old -FeatureAdoption $adoption -FeatureReadiness $readiness -FeatureMap $map | Should -BeNullOrEmpty
        Measure-ValueOpportunity -LicenseUtilization $licenses -FeatureAdoption $null -FeatureReadiness $readiness -FeatureMap $map | Should -BeNullOrEmpty
    }
}

Describe 'valueOpportunity in the report data' {
    It 'is there when the section ran, and matches the schema' {
        $json = & $read @{ 'license-use' = $licenses; 'feature-use' = $adoption; 'feature-readiness' = $readiness }
        Test-Json -Json $json -SchemaFile "$moduleRoot/schemas/report-data.schema.json" | Should -BeTrue
        $value = ($json | ConvertFrom-Json).valueOpportunity
        $value.features.Count | Should -Be 2
        , $value.features[1].needsFirst | Should -BeOfType [array]
    }

    It 'has the seats, the dates and the active users when they were collected (#1396 to #1398)' {
        $user = { param($licenses, $enabled) [PSCustomObject]@{ Licenses = $licenses; AccountEnabled = $enabled; LastActivityDateTime = '2020-01-01T00:00:00Z'; CreatedDateTime = ''; SignInDataStatus = 'Available' } }
        $json = & $read @{
            'license-use' = $licenses; 'feature-use' = $adoption; 'feature-readiness' = $readiness
            'licenses'       = [PSCustomObject]@{ License = 'Microsoft 365 E5'; SkuPartNumber = 'SPE_E5'; Total = '5'; Assigned = '2'; Suspended = '0'; Warning = '0' }
            'user-inventory' = (& $user 'SPE_E5' 'False'), (& $user 'SPE_E5' 'True')
            'subscriptions'  = [PSCustomObject]@{ License = 'Microsoft 365 E5'; SkuPartNumber = 'SPE_E5'; Status = 'Enabled'; IsTrial = 'False'; Seats = '5'; NextDate = '2027-01-15' }
            'service-usage'  = [PSCustomObject]@{ Area = 'Microsoft 365'; Service = 'All services'; LicensedUsers = ''; ActiveUsers = ''; PeriodDays = '0'; RefreshDate = ''; DataStatus = 'Not available in this cloud' }
        }
        Test-Json -Json $json -SchemaFile "$moduleRoot/schemas/report-data.schema.json" | Should -BeTrue
        $value = ($json | ConvertFrom-Json).valueOpportunity
        $value.seats.products[0].unassigned | Should -Be 3
        , $value.seats.products[0].disabled | Should -BeOfType [array]
        $value.seats.products[0].disabled, $value.seats.products[0].inactive | Should -Be 1, 2
        $value.subscriptions[0].date | Should -Be '2027-01-15'
        $value.usage[0].active | Should -BeNullOrEmpty
    }

    It 'is absent when the section did not run' {
        ($(& $read @{}) | ConvertFrom-Json).PSObject.Properties.Name | Should -Not -Contain 'valueOpportunity'
    }
}
