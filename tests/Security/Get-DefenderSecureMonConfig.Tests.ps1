Describe 'Get-DefenderSecureMonConfig - Recent Score' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            # Score updated today — within 7-day window
            return @{ value = @(
                @{
                    createdDateTime = (Get-Date).ToString('o')
                    currentScore    = 300
                    maxScore        = 500
                }
            ) }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderSecureMonConfig.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'Status is Pass when Secure Score was updated within 7 days' {
        $check = $settings | Where-Object { $_.CheckId -like 'DEFENDER-SECUREMON-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'CheckId follows naming convention' {
        $check = $settings | Where-Object { $_.CheckId -like 'DEFENDER-SECUREMON-001*' }
        $check.CheckId | Should -Match '^DEFENDER-SECUREMON-001\.\d+$'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DefenderSecureMonConfig - Stale Score' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            # Score last updated 30 days ago
            return @{ value = @(
                @{
                    createdDateTime = (Get-Date).AddDays(-30).ToString('o')
                    currentScore    = 200
                    maxScore        = 500
                }
            ) }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderSecureMonConfig.ps1"
    }

    It 'Status is Warning when Secure Score exists but was not updated recently' {
        $check = $settings | Where-Object { $_.CheckId -like 'DEFENDER-SECUREMON-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Warning'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DefenderSecureMonConfig - No Score' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        Mock Invoke-MgGraphRequest {
            return @{ value = @() }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderSecureMonConfig.ps1"
    }

    It 'Status is Fail when no Secure Score data available' {
        $check = $settings | Where-Object { $_.CheckId -like 'DEFENDER-SECUREMON-001*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

Describe 'Get-DefenderSecureMonConfig - Defender for Cloud Apps (#1124)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }

        function Invoke-SecureMon {
            param([bool]$Licensed)
            $script:fxLicensed = $Licensed
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/subscribedSkus*') {
                    $plans = @(@{ servicePlanName = 'EXCHANGE_S_ENTERPRISE'; provisioningStatus = 'Success' })
                    if ($script:fxLicensed) {
                        $plans += @{ servicePlanName = 'ADALLOM_S_STANDALONE'; provisioningStatus = 'Success' }
                        $plans += @{ servicePlanName = 'THREAT_INTELLIGENCE'; provisioningStatus = 'Success' }
                    }
                    return @{ value = @(@{ skuPartNumber = 'SPE_E5'; capabilityStatus = 'Enabled'; servicePlans = $plans }) }
                }
                return @{ value = @(@{ createdDateTime = (Get-Date).ToString('o'); currentScore = 300; maxScore = 500 }) }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            $null = . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderSecureMonConfig.ps1"
            , $settings
        }
    }

    It 'asks for review of connectors and policies when licensed' {
        $rows = Invoke-SecureMon -Licensed $true
        $check = $rows | Where-Object { $_.CheckId -like 'DEFENDER-CLOUDAPPS-001*' }
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match 'Licensed \(SPE_E5\)'
    }

    It 'reports not licensed without the Cloud Apps service plan' {
        $rows = Invoke-SecureMon -Licensed $false
        $check = $rows | Where-Object { $_.CheckId -like 'DEFENDER-CLOUDAPPS-001*' }
        $check.Status | Should -Be 'NotLicensed'
    }

    It 'asks for review of AIR remediation with Defender for Office 365 Plan 2 (#1152)' {
        $rows = Invoke-SecureMon -Licensed $true
        ($rows | Where-Object { $_.CheckId -like 'DEFENDER-AIR-001*' }).Status | Should -Be 'Review'
    }

    It 'reports AIR remediation as not licensed without Plan 2 (#1152)' {
        $rows = Invoke-SecureMon -Licensed $false
        ($rows | Where-Object { $_.CheckId -like 'DEFENDER-AIR-001*' }).Status | Should -Be 'NotLicensed'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
