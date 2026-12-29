BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'DefenderPresetZapChecks - With Preset Policies' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-TeamsProtectionPolicy { }

        Mock Get-Command {
            param($Name, $ErrorAction)
            if ($Name -eq 'Get-TeamsProtectionPolicy') {
                return [PSCustomObject]@{ Name = 'Get-TeamsProtectionPolicy' }
            }
            return $null
        }

        Mock Get-TeamsProtectionPolicy {
            return [PSCustomObject]@{ Identity = 'Teams Protection Policy'; ZapEnabled = $true }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        # Pre-populate the script-scoped eopRules variable that DefenderPresetZapChecks reads
        $script:eopRules = @(
            [PSCustomObject]@{
                Identity          = 'Strict Preset Security Policy'
                State             = 'Enabled'
                SentTo            = @('admin@contoso.com')
                SentToMemberOf    = @()
                RecipientDomainIs = @()
            }
            [PSCustomObject]@{
                Identity          = 'Standard Preset Security Policy'
                State             = 'Enabled'
                SentTo            = @()
                SentToMemberOf    = @('all-users@contoso.com')
                RecipientDomainIs = @()
            }
        )

        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPresetZapChecks.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'All settings have required properties' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
            $s.PSObject.Properties.Name | Should -Contain 'CurrentValue'
            $s.PSObject.Properties.Name | Should -Contain 'RecommendedValue'
            $s.PSObject.Properties.Name | Should -Contain 'CheckId'
        }
    }

    It 'All Status values are valid' {
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed', 'N/A')
        foreach ($s in $settings) {
            $s.Status | Should -BeIn $validStatuses `
                -Because "Setting '$($s.Setting)' has status '$($s.Status)'"
        }
    }

    It 'All non-empty CheckIds follow naming convention' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        $withCheckId.Count | Should -BeGreaterThan 0
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^[A-Z]+(-[A-Z0-9]+)+-\d{3}(\.\d+)?$' `
                -Because "CheckId '$($s.CheckId)' should follow convention"
        }
    }

    It 'Preset security policies configured check passes' {
        $check = $settings | Where-Object { $_.Setting -eq 'Preset Security Policies Configured' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Strict preset covers priority users check passes when SentTo is populated' {
        $check = $settings | Where-Object { $_.Setting -eq 'Strict Preset Covers Priority Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'ZAP for Teams passes when ZapEnabled is true' {
        $check = $settings | Where-Object { $_.Setting -eq 'ZAP for Teams' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'All checks use DEFENDER- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^DEFENDER-' `
                -Because "CheckId '$($s.CheckId)' should start with DEFENDER-"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-TeamsProtectionPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'DefenderPresetZapChecks - No Preset Policies' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-TeamsProtectionPolicy { }

        Mock Get-Command {
            param($Name, $ErrorAction)
            return $null
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"

        $ctx            = Initialize-SecurityConfig
        $settings       = $ctx.Settings
        $checkIdCounter = $ctx.CheckIdCounter

        function Add-Setting {
            param([string]$Category, [string]$Setting, [string]$CurrentValue,
                  [string]$RecommendedValue, [string]$Status,
                  [string]$CheckId = '', [string]$Remediation = '')
            Add-SecuritySetting -Settings $settings -CheckIdCounter $checkIdCounter `
                -Category $Category -Setting $Setting -CurrentValue $CurrentValue `
                -RecommendedValue $RecommendedValue -Status $Status `
                -CheckId $CheckId -Remediation $Remediation
        }

        # Get-EOPProtectionPolicyRule answered with no rules: no preset policy is on
        $script:eopRules = @()
        $script:eopRulesRead = $true

        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPresetZapChecks.ps1"
    }

    It 'Returns settings even without preset policies' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'Preset security policies check fails when the rule read returned none' {
        $check = $settings | Where-Object { $_.Setting -eq 'Preset Security Policies Configured' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Strict preset covers priority users fails when the rule read returned none' {
        $check = $settings | Where-Object { $_.Setting -eq 'Strict Preset Covers Priority Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'records an evidence gap instead of a verdict when the rules were never read' {
        $script:eopRulesRead = $false
        $gapCtx = Initialize-SecurityConfig
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPresetZapChecks.ps1"
        $gapCtx.EvidenceGaps.Keys | Should -Contain 'DEFENDER-PRIORITY-001'
        $gapCtx.EvidenceGaps.Keys | Should -Contain 'DEFENDER-PRIORITY-002'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-TeamsProtectionPolicy -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'DefenderPresetZapChecks - only an enabled preset counts (#1409)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-TeamsProtectionPolicy { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"
        Mock Get-TeamsProtectionPolicy { [PSCustomObject]@{ ZapEnabled = $true } }
        $script:eopRulesRead = $true
        function Get-PresetResult {
            param([hashtable]$StrictRule, [hashtable]$StandardRule)
            $script:eopRules = @(
                if ($StrictRule) { [PSCustomObject](@{ Identity = 'Strict Preset Security Policy' } + $StrictRule) }
                if ($StandardRule) { [PSCustomObject](@{ Identity = 'Standard Preset Security Policy' } + $StandardRule) }
            )
            $ctx = Initialize-SecurityConfig
            $settings = $ctx.Settings
            . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPresetZapChecks.ps1"
            @{
                Any    = $settings | Where-Object Setting -EQ 'Preset Security Policies Configured'
                Strict = $settings | Where-Object Setting -EQ 'Strict Preset Covers Priority Users'
            }
        }
    }

    It 'fails both when the rules were kept but turned off' {
        $result = Get-PresetResult -StrictRule @{ State = 'Disabled'; SentTo = @('admin@contoso.com') } -StandardRule @{ State = 'Disabled' }
        $result.Any.Status | Should -Be 'Fail'
        $result.Any.CurrentValue | Should -Be 'Strict off; Standard off'
        $result.Strict.Status | Should -Be 'Fail'
    }

    It 'passes only the first one when Standard is on and Strict is off' {
        $result = Get-PresetResult -StrictRule @{ State = 'Disabled'; SentTo = @('admin@contoso.com') } -StandardRule @{ State = 'Enabled'; RecipientDomainIs = @('contoso.com', 'fabrikam.com') }
        $result.Any.Status | Should -Be 'Pass'
        $result.Any.CurrentValue | Should -Be 'Strict off; Standard on for 2 domain(s)'
        $result.Strict.Status | Should -Be 'Fail'
        $result.Strict.CurrentValue | Should -Be 'Strict off'
    }

    It 'reads an enabled rule without conditions as everyone' {
        $result = Get-PresetResult -StrictRule @{ State = 'Enabled'; SentTo = $null; ExceptIfSentTo = @('shared@contoso.com') }
        $result.Strict.Status | Should -Be 'Pass'
        $result.Strict.CurrentValue | Should -Be 'Strict on for all recipients, except 1 user(s)'
        $result.Any.CurrentValue | Should -Match 'Standard not set up$'
    }

    It 'records who an enabled rule covers' {
        $result = Get-PresetResult -StrictRule @{ State = 'Enabled'; SentTo = @('a@contoso.com', 'b@contoso.com'); SentToMemberOf = @('vip@contoso.com') }
        $result.Strict.CurrentValue | Should -Be 'Strict on for 2 user(s), 1 group(s)'
    }

    AfterAll {
        foreach ($name in 'Update-CheckProgress', 'Get-TeamsProtectionPolicy') { Remove-Item "Function:\$name" -ErrorAction SilentlyContinue }
    }
}

Describe 'DefenderPresetZapChecks - ZAP for Teams (#1433)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-TeamsProtectionPolicy { }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPolicyAssignment.ps1"
        $script:eopRules = @()
        $script:eopRulesRead = $true

        function Get-TeamsZapResult {
            param($TeamsPolicy, [string[]]$Plan = @('EXCHANGE_S_ENTERPRISE'), [string]$PolicyError = '')
            $script:fake = @{ Policy = $TeamsPolicy; Plan = $Plan; Error = $PolicyError }
            Mock Get-TeamsProtectionPolicy { if ($script:fake.Error) { throw $script:fake.Error }; $script:fake.Policy }
            Mock Invoke-MgGraphRequest { @{ value = @(@{ capabilityStatus = 'Enabled'; servicePlans = @($script:fake.Plan | ForEach-Object { @{ servicePlanName = $_; provisioningStatus = 'Success' } }) }) } }
            $ctx = Initialize-SecurityConfig
            $settings = $ctx.Settings
            . "$PSScriptRoot/../../src/M365-Assess/Security/DefenderPresetZapChecks.ps1" 3> $null
            $null = Complete-EvidenceGap
            $settings | Where-Object { $_.Setting -eq 'ZAP for Teams' }
        }
    }

    It 'reads ZapEnabled <Zap> as <Expected>' -ForEach @{ Zap = $true; Expected = 'Pass' }, @{ Zap = $false; Expected = 'Fail' } {
        (Get-TeamsZapResult -TeamsPolicy ([PSCustomObject]@{ ZapEnabled = $Zap })).Status | Should -Be $Expected
    }

    It 'reports a tenant without the license as not licensed' {
        (Get-TeamsZapResult -TeamsPolicy $null).Status | Should -Be 'NotLicensed'
    }

    It 'does not call a licensed tenant without a policy safe or unsafe' {
        $check = Get-TeamsZapResult -TeamsPolicy $null -Plan 'ATP_ENTERPRISE'
        $check.Status | Should -Be 'Unknown'
        $check.CurrentValue | Should -Match 'no Teams protection policy'
    }

    It 'gives no verdict when the policy cannot be read' {
        (Get-TeamsZapResult -PolicyError 'access denied').Status | Should -Be 'Unknown'
    }

    AfterAll {
        foreach ($name in 'Update-CheckProgress', 'Get-TeamsProtectionPolicy') { Remove-Item "Function:\$name" -ErrorAction SilentlyContinue }
    }
}
