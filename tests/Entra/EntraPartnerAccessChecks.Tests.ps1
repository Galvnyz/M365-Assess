Describe 'EntraPartnerAccessChecks (#957)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        # Risky: one partner holds Global Administrator and auto-extends, the default
        # policy trusts external MFA, and a partner auto-redeems invitations.
        # Clean: least-privilege fixed-term partner, no default trust, no partner overrides.
        # Denied: every read returns 403.
        function Invoke-PartnerAccessCheck {
            param([ValidateSet('Risky', 'Clean', 'Denied')][string]$Scenario)
            $script:fxScenario = $Scenario

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                $risky = $script:fxScenario -eq 'Risky'
                if ($script:fxScenario -eq 'Denied') {
                    throw 'Response status code does not indicate success: Forbidden (Forbidden).'
                }
                switch -Wildcard ($Uri) {
                    '*/tenantRelationships/delegatedAdminRelationships*' {
                        $roles = @(@{ roleDefinitionId = '729827e3-9c14-49f7-bb1b-9608f156bbb8' })
                        if ($risky) { $roles += @{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10' } }
                        return @{ value = @(
                            @{ id = 'r1'; displayName = 'Contoso MSP'; status = 'active'
                               autoExtendDuration = $(if ($risky) { 'P180D' } else { 'PT0S' })
                               accessDetails = @{ unifiedRoles = $roles } }
                            @{ id = 'r2'; displayName = 'Old Partner'; status = 'terminated'; autoExtendDuration = 'P180D'
                               accessDetails = @{ unifiedRoles = @(@{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10' }) } }
                        ) }
                    }
                    '*/policies/crossTenantAccessPolicy/default' {
                        return @{ inboundTrust = @{ isMfaAccepted = $risky; isCompliantDeviceAccepted = $false; isHybridAzureADJoinedDeviceAccepted = $false } }
                    }
                    '*/policies/crossTenantAccessPolicy/partners' {
                        if (-not $risky) { return @{ value = @() } }
                        return @{ value = @(
                            @{ tenantId = 'aaaaaaaa-0000-0000-0000-000000000001'
                               inboundTrust = @{ isMfaAccepted = $true }
                               automaticUserConsentSettings = @{ inboundAllowed = $true; outboundAllowed = $false } }
                            @{ tenantId = 'aaaaaaaa-0000-0000-0000-000000000002'; inboundTrust = $null; automaticUserConsentSettings = @{ inboundAllowed = $false } }
                        ) }
                    }
                    default { return @{ value = @() } }
                }
            }

            $ctx            = Initialize-SecurityConfig
            $settings       = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraPartnerAccessChecks.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $script:risky  = Invoke-PartnerAccessCheck -Scenario Risky
        $script:clean  = Invoke-PartnerAccessCheck -Scenario Clean
        $script:denied = Invoke-PartnerAccessCheck -Scenario Denied
        $script:deniedGaps = $script:lastGaps
    }

    It 'fails a live partner relationship that grants Global Administrator' {
        $check = $script:risky | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles'
        $check.CheckId | Should -BeLike 'ENTRA-GDAP-001*'
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'Contoso MSP \(active\): Global Administrator'
        $check.CurrentValue | Should -Not -Match 'Old Partner'
    }

    It 'passes least-privilege partner access' {
        ($script:clean | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles').Status | Should -Be 'Pass'
    }

    It 'warns when a live partner relationship auto-extends' {
        $check = $script:risky | Where-Object Setting -EQ 'Partner Access Does Not Auto-Extend'
        $check.CheckId | Should -BeLike 'ENTRA-GDAP-002*'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Match 'extends by P180D'
        ($script:clean | Where-Object Setting -EQ 'Partner Access Does Not Auto-Extend').Status | Should -Be 'Pass'
    }

    It 'warns when the default policy trusts MFA from every tenant' {
        $check = $script:risky | Where-Object Setting -EQ 'Default Inbound Trust Limited'
        $check.CheckId | Should -BeLike 'ENTRA-XTAP-001*'
        $check.Status | Should -Be 'Warning'
        $check.CurrentValue | Should -Be 'Trusts MFA from every external tenant'
        ($script:clean | Where-Object Setting -EQ 'Default Inbound Trust Limited').Status | Should -Be 'Pass'
    }

    It 'lists partners that extend trust for review' {
        $check = $script:risky | Where-Object Setting -EQ 'Partner Cross-Tenant Overrides'
        $check.CheckId | Should -BeLike 'ENTRA-XTAP-002*'
        $check.Status | Should -Be 'Review'
        $check.CurrentValue | Should -Match '1 of 2 partner\(s\)'
        $check.CurrentValue | Should -Match 'trusts MFA, auto-redeems inbound invitations'
        ($script:clean | Where-Object Setting -EQ 'Partner Cross-Tenant Overrides').Status | Should -Be 'Pass'
    }

    It 'registers evidence gaps instead of verdicts when the reads are denied' {
        $script:denied.Count | Should -Be 0
        foreach ($id in 'ENTRA-GDAP-001', 'ENTRA-GDAP-002', 'ENTRA-XTAP-001', 'ENTRA-XTAP-002') {
            @($script:deniedGaps[$id]).Count | Should -Be 1 -Because $id
        }
        $script:deniedGaps['ENTRA-GDAP-001'][0].PermissionRequired | Should -Be 'DelegatedAdminRelationship.Read.All'
    }

    It 'requests the GDAP read scope for the Identity section' {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentMaps.ps1"
        (Get-AssessmentMaps).SectionScopeMap.Identity | Should -Contain 'DelegatedAdminRelationship.Read.All'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
