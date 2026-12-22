BeforeAll {
    $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    $script:collector = "$moduleRoot/ValueOpportunity/Get-FeatureAdoption.ps1"
    . $script:collector
    $script:map = Get-Content "$moduleRoot/controls/sku-feature-map.json" -Raw | ConvertFrom-Json
    $script:check = { param($Id, $Status, $Value) @{ $Id = [System.Collections.Generic.List[object]]@([PSCustomObject]@{ CheckId = "$Id.1"; Status = $Status; CurrentValue = $Value; Setting = 'Setting' }) } }
    $script:license = { param($Id, $Status = 'Licensed') [PSCustomObject]@{ FeatureId = $Id; LicenseStatus = $Status } }
}

Describe 'Get-FeatureAdoption' {
    It 'gives the result with the check that decided it' {
        $row = Get-FeatureAdoption -LicenseUtilization (& $license 'dlp-policies') -FeatureMap $map -Checks (& $check 'COMPLIANCE-DLP-001' 'Pass' '1 of 1 enforcing')
        $row.Result | Should -Be 'In use'
        $row.EvidenceChecks | Should -Be 'COMPLIANCE-DLP-001'
        $row.FeatureName | Should -Be $map.featureGroups.'dlp-policies'.displayName
    }

    It 'does not judge a feature that is not licensed' {
        $row = Get-FeatureAdoption -LicenseUtilization (& $license 'dlp-policies' 'Not licensed') -FeatureMap $map -Checks (& $check 'COMPLIANCE-DLP-001' 'Fail' '0')
        $row.Result | Should -Be 'Not licensed'
        $row.Evidence | Should -BeNullOrEmpty
    }

    It 'does not call a feature unused when the license is unknown, but keeps one that is in use' {
        $row = Get-FeatureAdoption -LicenseUtilization (& $license 'dlp-policies' 'Unknown') -FeatureMap $map -Checks (& $check 'COMPLIANCE-DLP-001' 'Fail' '0')
        $row.Result | Should -Be 'Not verified'
        $row.Evidence | Should -Match 'licenses could not be read'
        $row = Get-FeatureAdoption -LicenseUtilization (& $license 'dlp-policies' 'Unknown') -FeatureMap $map -Checks (& $check 'COMPLIANCE-DLP-001' 'Pass' '1 of 1 enforcing')
        $row.Result | Should -Be 'In use'
    }

    It 'ignores a feature that is no longer in the map' {
        Get-FeatureAdoption -LicenseUtilization (& $license 'retired-feature') -FeatureMap $map | Should -BeNullOrEmpty
    }
}

Describe 'Get-FeatureAdoption collector' {
    BeforeEach {
        $script:folder = Join-Path $TestDrive ([guid]::NewGuid())
        $null = New-Item -Path $folder -ItemType Directory
        'conditional-access', 'device-management', 'dlp-policies', 'defender-endpoint' | ForEach-Object { & $license $_ } | Export-Csv "$folder/40-License-Utilization.csv"
        [PSCustomObject]@{ CheckId = 'COMPLIANCE-DLP-001.1'; Status = 'Pass'; CurrentValue = '1 of 1 enforcing'; Setting = 'DLP Policies' } | Export-Csv "$folder/19b-Compliance-Security-Config.csv"
        [PSCustomObject]@{ DisplayName = 'Policy A'; State = 'disabled' } | Export-Csv "$folder/05-Conditional-Access.csv"
        [PSCustomObject]@{ ActionName = 'scid_1'; ImplementationStatus = '1/4 exposed devices' } | Export-Csv "$folder/17-Improvement-Actions.csv"
        $script:result = { param($rows, $id) ($rows | Where-Object FeatureId -eq $id).Result }
    }

    It 'reads only the files of this run' {
        $rows = & $collector -ProjectRoot $moduleRoot -AssessmentFolder $folder -SignalFiles '19b-Compliance-Security-Config.csv', '05-Conditional-Access.csv', '17-Improvement-Actions.csv'
        & $result $rows 'dlp-policies' | Should -Be 'In use'
        & $result $rows 'conditional-access' | Should -Be 'Not in use'
        & $result $rows 'defender-endpoint' | Should -Be 'In use'
        & $result $rows 'device-management' | Should -Be 'Not verified'
        $rows = & $collector -ProjectRoot $moduleRoot -AssessmentFolder $folder -SignalFiles @()
        $rows.Result | Sort-Object -Unique | Should -Be 'Not verified'
    }

    It 'takes a collector that found nothing as an answer, and a partial one not' {
        $rows = & $collector -ProjectRoot $moduleRoot -AssessmentFolder $folder -SignalFiles '05-Conditional-Access.csv' -PartialFiles '05-Conditional-Access.csv' `
            -EmptyFiles '13-Device-Summary.csv', '14-Compliance-Policies.csv'
        & $result $rows 'device-management' | Should -Be 'Not in use'
        & $result $rows 'conditional-access' | Should -Be 'Not verified'
    }

    It 'reads every file of the folder when it runs on its own' {
        & $result (& $collector -ProjectRoot $moduleRoot -AssessmentFolder $folder) 'dlp-policies' | Should -Be 'In use'
    }

    It 'stops with a warning when the license results are missing' {
        Remove-Item "$folder/40-License-Utilization.csv"
        & $collector -ProjectRoot $moduleRoot -AssessmentFolder $folder -WarningVariable warned 3>$null | Should -BeNullOrEmpty
        "$warned" | Should -Match 'License Utilization results are missing'
    }
}

Describe 'Input from the orchestrator' {
    It 'passes the collected, partial and empty files of this run' {
        $source = Get-Content "$moduleRoot/Invoke-M365Assessment.ps1" -Raw
        $block = [regex]::Match($source, "(?s)if \(\`$collector\.Name -eq '41-Feature-Adoption'\) \{.*?\n    \}").Value
        $block | Should -Not -BeNullOrEmpty
        $collector = @{ Name = '41-Feature-Adoption' }
        $collectorParams = @{}
        $notLicensedCollectors = [System.Collections.Generic.List[string]]@('Device Summary')
        $summaryResults = @(
            [PSCustomObject]@{ Collector = 'Improvement Actions'; FileName = '17-Improvement-Actions.csv'; Status = 'Complete'; Items = 1 }
            [PSCustomObject]@{ Collector = 'Conditional Access'; FileName = '05-Conditional-Access.csv'; Status = 'Partial'; Items = 2 }
            [PSCustomObject]@{ Collector = 'Compliance Policies'; FileName = '14-Compliance-Policies.csv'; Status = 'Complete'; Items = 0 }
            [PSCustomObject]@{ Collector = 'Device Summary'; FileName = '13-Device-Summary.csv'; Status = 'Complete'; Items = 0 }
            [PSCustomObject]@{ Collector = 'MFA Report'; FileName = '03-MFA-Report.csv'; Status = 'Failed'; Items = 3 }
        )
        . ([scriptblock]::Create($block))
        $collectorParams.SignalFiles | Should -Be '17-Improvement-Actions.csv', '05-Conditional-Access.csv'
        $collectorParams.PartialFiles | Should -Be '05-Conditional-Access.csv'
        $collectorParams.EmptyFiles | Should -Be '14-Compliance-Policies.csv'
        $null = $collector, $notLicensedCollectors, $summaryResults
    }
}
