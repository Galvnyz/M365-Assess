Describe 'EntraAppManagementChecks (#1148)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        # Hardened: policy enabled, all four restrictions on and lifetimes within 180 days.
        # Weak: policy enabled, secret lifetime 2 years, certificate restriction disabled,
        # no passwordAddition or customPasswordAddition restriction.
        # Disabled: restrictions configured but the policy is off. Denied: Graph returns 403.
        function Invoke-AppMgmtCheck {
            param([ValidateSet('Hardened', 'Weak', 'Disabled', 'Denied')][string]$Scenario)
            $script:fxScenario = $Scenario

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($script:fxScenario -eq 'Denied') {
                    throw 'Response status code does not indicate success: Forbidden (Forbidden).'
                }
                $strong = @{
                    passwordCredentials = @(
                        @{ restrictionType = 'passwordAddition'; state = 'enabled'; maxLifetime = $null }
                        @{ restrictionType = 'passwordLifetime'; state = 'enabled'; maxLifetime = 'P90D' }
                        @{ restrictionType = 'customPasswordAddition'; state = 'enabled'; maxLifetime = $null }
                    )
                    keyCredentials      = @(
                        @{ restrictionType = 'asymmetricKeyLifetime'; state = 'enabled'; maxLifetime = 'P180D' }
                    )
                }
                $weak = @{
                    passwordCredentials = @(
                        @{ restrictionType = 'passwordLifetime'; state = 'enabled'; maxLifetime = 'P730D' }
                    )
                    keyCredentials      = @(
                        @{ restrictionType = 'asymmetricKeyLifetime'; state = 'disabled'; maxLifetime = 'P90D' }
                    )
                }
                switch ($script:fxScenario) {
                    'Hardened' { return @{ isEnabled = $true; applicationRestrictions = $strong } }
                    'Weak'     { return @{ isEnabled = $true; applicationRestrictions = $weak } }
                    'Disabled' { return @{ isEnabled = $false; applicationRestrictions = $strong } }
                }
            }

            $ctx            = Initialize-SecurityConfig
            $settings       = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAppManagementChecks.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $script:hardened   = Invoke-AppMgmtCheck -Scenario Hardened
        $script:weak       = Invoke-AppMgmtCheck -Scenario Weak
        $script:disabled   = Invoke-AppMgmtCheck -Scenario Disabled
        $script:denied     = Invoke-AppMgmtCheck -Scenario Denied
        $script:deniedGaps = $script:lastGaps
    }

    It 'passes all four checks when the policy is enabled with every restriction' {
        $script:hardened.Count | Should -Be 4
        @($script:hardened | Where-Object Status -NE 'Pass').Count | Should -Be 0
        ($script:hardened | Where-Object Setting -EQ 'Application Password Lifetime').CurrentValue | Should -Match '90 days'
    }

    It 'fails a missing restriction, a long secret lifetime and a disabled certificate restriction' {
        ($script:weak | Where-Object Setting -EQ 'Password Addition Blocked for Applications').Status | Should -Be 'Fail'
        ($script:weak | Where-Object Setting -EQ 'System-Generated Application Passwords').Status | Should -Be 'Fail'
        $lifetime = $script:weak | Where-Object Setting -EQ 'Application Password Lifetime'
        $lifetime.Status | Should -Be 'Fail'
        $lifetime.CurrentValue | Should -Match '730 days'
        $cert = $script:weak | Where-Object Setting -EQ 'Application Certificate Lifetime'
        $cert.Status | Should -Be 'Fail'
        $cert.CurrentValue | Should -Match 'not configured'
    }

    It 'fails every check when the policy itself is disabled' {
        @($script:disabled | Where-Object Status -EQ 'Fail').Count | Should -Be 4
        $script:disabled[0].CurrentValue | Should -Be 'Default app management policy is disabled'
        $script:disabled[0].CheckId | Should -BeLike 'ENTRA-APPMGMT-00*'
    }

    It 'registers an evidence gap instead of a verdict when the policy cannot be read' {
        @($script:denied).Count | Should -Be 0
        $script:deniedGaps | Should -Not -BeNullOrEmpty
    }
}
