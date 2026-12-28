Describe 'Get-DefenderCfgDetectConfig' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-DetectResult {
            param([object[]]$Score)
            $script:score = $Score
            Mock Invoke-MgGraphRequest { @{ value = $script:score } }
            $null = . "$PSScriptRoot/../../src/M365-Assess/Security/Get-DefenderCfgDetectConfig.ps1"
            $settings | Where-Object { $_.CheckId -like 'DEFENDER-CFGDETECT-001*' }
        }
    }

    It 'passes when the latest Secure Score holds device checks' {
        $check = Get-DetectResult -Score @{ createdDateTime = '2026-12-01T00:00:00Z'; controlScores = @(
            @{ controlName = 'scid_2010'; scoreInPercentage = 0 }
            @{ controlName = 'scid_91'; scoreInPercentage = 100 }
            @{ controlName = 'MFARegistrationV2'; scoreInPercentage = 100 }
        ) }
        @($check).Count | Should -Be 1
        $check.CheckId | Should -Match '^DEFENDER-CFGDETECT-001\.\d+$'
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'checks 2 device setting.*2026-12-01'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/security/secureScores*' }
    }

    It 'fails when the score has no device checks, whatever the control profiles say (#1447)' {
        $check = Get-DetectResult -Score @{ createdDateTime = '2026-12-01T00:00:00Z'; controlScores = @(@{ controlName = 'MFARegistrationV2' }) }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'no device checks'
    }

    It 'gives no verdict when the tenant has no Secure Score' {
        (Get-DetectResult -Score @()).Status | Should -Be 'Unknown'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
