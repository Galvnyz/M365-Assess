BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/ValueOpportunity/Get-FeatureAdoption.ps1"
}

Describe 'Get-FeatureAdoption' {
    BeforeAll {
        $script:mockFeatureMap = [PSCustomObject]@{
            featureGroups = [PSCustomObject]@{
                'test-feature' = [PSCustomObject]@{
                    displayName     = 'Test Feature'
                    category        = 'Identity & Access'
                    effortTier      = 'Quick Win'
                    servicePlans    = @('PLAN_A')
                    detectionChecks = @('TEST-001', 'TEST-002')
                    prerequisites   = @()
                    learnUrl        = 'https://learn.microsoft.com/test'
                    csvSignals      = $null
                }
            }
        }
    }

    It 'leaves only <_> evidence unscored' -ForEach @('Unknown','Review','Skipped','NotApplicable','NotLicensed','Info') {
        $signals = @{ 'TEST-001.1' = @{ Status = $_ } }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })
        $result = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder $TestDrive
        $result.AdoptionState | Should -Be 'Unknown'
        $result.TotalChecks | Should -Be 0
        $result.AdoptionScore | Should -BeNullOrEmpty
        $signals['TEST-002.1'] = @{ Status = 'Pass' }
        $result = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder $TestDrive
        $result.AdoptionState | Should -Be 'Partial'
        $result.TotalChecks | Should -Be 1
        $result.AdoptionScore | Should -BeNullOrEmpty
    }

    It 'Should score Adopted when all checks pass' {
        $signals = @{
            'TEST-001.1' = @{ Status = 'Pass'; Setting = 'S1'; CurrentValue = 'V1'; Category = 'C1' }
            'TEST-002.1' = @{ Status = 'Pass'; Setting = 'S2'; CurrentValue = 'V2'; Category = 'C2' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'Adopted'
        $results[0].AdoptionScore | Should -Be 100
        $results[0].PassedChecks | Should -Be 2
        $results[0].TotalChecks | Should -Be 2
    }

    It 'Should score Partial when some checks pass' {
        $signals = @{
            'TEST-001.1' = @{ Status = 'Pass'; Setting = 'S1'; CurrentValue = 'V1'; Category = 'C1' }
            'TEST-002.1' = @{ Status = 'Fail'; Setting = 'S2'; CurrentValue = 'V2'; Category = 'C2' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'Partial'
        $results[0].AdoptionScore | Should -Be 50
    }

    It 'Should score NotAdopted when all checks fail' {
        $signals = @{
            'TEST-001.1' = @{ Status = 'Fail'; Setting = 'S1'; CurrentValue = 'V1'; Category = 'C1' }
            'TEST-002.1' = @{ Status = 'Fail'; Setting = 'S2'; CurrentValue = 'V2'; Category = 'C2' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'NotAdopted'
        $results[0].AdoptionScore | Should -Be 0
    }

    It 'Should score NotLicensed when feature is not licensed' {
        $signals = @{}
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $false })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'NotLicensed'
    }

    It 'Should score Unknown when no signals exist for licensed feature' {
        $signals = @{}
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'Unknown'
    }

    It 'Should handle multiple sub-checks per base CheckId' {
        $signals = @{
            'TEST-001.1' = @{ Status = 'Pass'; Setting = 'S1a'; CurrentValue = 'V1'; Category = 'C1' }
            'TEST-001.2' = @{ Status = 'Pass'; Setting = 'S1b'; CurrentValue = 'V2'; Category = 'C1' }
            'TEST-002.1' = @{ Status = 'Fail'; Setting = 'S2';  CurrentValue = 'V3'; Category = 'C2' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'Partial'
        $results[0].PassedChecks | Should -Be 2
        $results[0].TotalChecks | Should -Be 3
    }

    It 'Should return correct category name from feature map' {
        $signals = @{
            'TEST-001.1' = @{ Status = 'Pass'; Setting = 'S1'; CurrentValue = 'V1'; Category = 'C1' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'test-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $script:mockFeatureMap -AssessmentFolder 'C:\nonexistent'
        $results[0].Category | Should -Be 'Identity & Access'
    }

    It 'Should handle multiple features in the map' {
        $multiMap = [PSCustomObject]@{
            featureGroups = [PSCustomObject]@{
                'feature-a' = [PSCustomObject]@{
                    displayName     = 'Feature A'
                    category        = 'Identity & Access'
                    effortTier      = 'Quick Win'
                    servicePlans    = @('PLAN_A')
                    detectionChecks = @('A-001')
                    prerequisites   = @()
                    learnUrl        = 'https://learn.microsoft.com/a'
                    csvSignals      = $null
                }
                'feature-b' = [PSCustomObject]@{
                    displayName     = 'Feature B'
                    category        = 'Email Security'
                    effortTier      = 'Medium'
                    servicePlans    = @('PLAN_B')
                    detectionChecks = @('B-001')
                    prerequisites   = @()
                    learnUrl        = 'https://learn.microsoft.com/b'
                    csvSignals      = $null
                }
            }
        }
        $signals = @{
            'A-001.1' = @{ Status = 'Pass'; Setting = 'SA'; CurrentValue = 'VA'; Category = 'CA' }
            'B-001.1' = @{ Status = 'Fail'; Setting = 'SB'; CurrentValue = 'VB'; Category = 'CB' }
        }
        $license = @(
            [PSCustomObject]@{ FeatureId = 'feature-a'; IsLicensed = $true },
            [PSCustomObject]@{ FeatureId = 'feature-b'; IsLicensed = $true }
        )

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $multiMap -AssessmentFolder 'C:\nonexistent'
        $results.Count | Should -Be 2
        ($results | Where-Object { $_.FeatureId -eq 'feature-a' }).AdoptionState | Should -Be 'Adopted'
        ($results | Where-Object { $_.FeatureId -eq 'feature-b' }).AdoptionState | Should -Be 'NotAdopted'
    }

    It 'Should not fail when CSV signal file does not exist' {
        $csvMap = [PSCustomObject]@{
            featureGroups = [PSCustomObject]@{
                'csv-feature' = [PSCustomObject]@{
                    displayName     = 'CSV Feature'
                    category        = 'Identity & Access'
                    effortTier      = 'Quick Win'
                    servicePlans    = @('PLAN_A')
                    detectionChecks = @('CSV-001')
                    prerequisites   = @()
                    learnUrl        = 'https://learn.microsoft.com/csv'
                    csvSignals      = @(
                        @{ file = 'nonexistent.csv'; metric = 'count'; column = 'Status'; pattern = 'Pass'; label = 'Passes' }
                    )
                }
            }
        }
        $signals = @{
            'CSV-001.1' = @{ Status = 'Pass'; Setting = 'S1'; CurrentValue = 'V1'; Category = 'C1' }
        }
        $license = @([PSCustomObject]@{ FeatureId = 'csv-feature'; IsLicensed = $true })

        $results = Get-FeatureAdoption -AdoptionSignals $signals -LicenseUtilization $license -FeatureMap $csvMap -AssessmentFolder 'C:\nonexistent'
        $results[0].AdoptionState | Should -Be 'Adopted'
        $results[0].DepthMetric | Should -Be ''
    }
}

Describe 'Current assessment adoption inputs' {
    It 'scores finalized DNS checks only when this run supplied them' {
        $root = "$PSScriptRoot/../../src/M365-Assess"
        $collector = "$root/ValueOpportunity/Get-FeatureAdoption.ps1"
        $csv = '12b-DNS-Security-Config.csv'
        'FeatureId,IsLicensed','email-authentication,True' | Set-Content "$TestDrive/40-License-Utilization.csv"
        'CheckId,Status','DNS-SPF-001.1,Fail','DNS-DKIM-001.1,Fail','DNS-DMARC-001.1,Fail' | Set-Content "$TestDrive/$csv"
        $before = & $collector -ProjectRoot $root -AssessmentFolder $TestDrive -SignalFiles @($csv)
        $email = $before | Where-Object FeatureId -eq 'email-authentication'
        $email.AdoptionState | Should -Be 'NotAdopted'
        $email.TotalChecks | Should -Be 3
        $after = & $collector -ProjectRoot $root -AssessmentFolder $TestDrive -SignalFiles @()
        ($after | Where-Object FeatureId -eq 'email-authentication').AdoptionState | Should -Be 'Unknown'
    }
}
