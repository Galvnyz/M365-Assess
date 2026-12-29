Describe 'EntraPartnerAccessChecks (#957)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }
        function Get-MgContext { return @{ TenantId = '11111111-0000-0000-0000-000000000001' } }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/PartnerAccess.ps1"

        # Risky: one partner holds Global Administrator and auto-extends, the default
        # policy trusts external MFA, and a partner auto-redeems invitations.
        # Clean: least-privilege fixed-term partner, no default trust, no partner overrides.
        # Denied: every read returns 403.
        # Customer: what a customer tenant returns, an empty relationship list while a
        #   partner's group holds Global Administrator (#1285). CustomerLow: that group
        #   holds Helpdesk only. NoPartner: nothing partner-held is found.
        # PartnerSide: the tenant is itself a partner, listing access to its customer.
        # RolesOnly: relationships are denied, role assignments are readable.
        function Invoke-PartnerAccessCheck {
            param([ValidateSet('Risky', 'Clean', 'Denied', 'Customer', 'CustomerLow', 'NoPartner', 'PartnerSide', 'RolesOnly', 'LegacyDap', 'LegacyHelpdesk')][string]$Scenario)
            $script:fxScenario = $Scenario

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                $risky = $script:fxScenario -eq 'Risky'
                if ($script:fxScenario -eq 'Denied') {
                    throw 'Response status code does not indicate success: Forbidden (Forbidden).'
                }
                switch -Wildcard ($Uri) {
                    '/beta/roleManagement/directory/roleAssignments*' {
                        $own = '11111111-0000-0000-0000-000000000001'
                        $other = '22222222-0000-0000-0000-000000000002'
                        $ga = '62e90394-69f5-4237-9190-012177145e10'
                        $rows = @(
                            @{ principalId = 'u1'; principalOrganizationId = $own; roleDefinitionId = $ga; principal = @{ '@odata.type' = '#microsoft.graph.user'; displayName = 'Local Admin' } }
                            @{ principalId = 'sp1'; principalOrganizationId = $other; roleDefinitionId = $ga; principal = @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; displayName = 'Vendor App' } }
                        )
                        if ($script:fxScenario -in 'Customer', 'RolesOnly') {
                            $rows += @{ principalId = 'g1'; principalOrganizationId = $other; roleDefinitionId = $ga; principal = @{ '@odata.type' = '#microsoft.graph.group'; displayName = 'MSP Admins' } }
                        }
                        if ($script:fxScenario -eq 'CustomerLow') {
                            $rows += @{ principalId = 'g1'; principalOrganizationId = $other; roleDefinitionId = '729827e3-9c14-49f7-bb1b-9608f156bbb8'; principal = $null }
                        }
                        if ($script:fxScenario -eq 'LegacyDap') {
                            $rows += @{ principalId = 'g2'; principalOrganizationId = $other; roleDefinitionId = $ga; principal = @{ '@odata.type' = '#microsoft.graph.group'; displayName = 'AdminAgents @(fabrikam.com)' } }
                        }
                        if ($script:fxScenario -in 'LegacyDap', 'LegacyHelpdesk') {
                            $rows += @{ principalId = 'g3'; principalOrganizationId = $other; roleDefinitionId = '729827e3-9c14-49f7-bb1b-9608f156bbb8'; principal = @{ '@odata.type' = '#microsoft.graph.group'; displayName = 'HelpdeskAgents @(fabrikam.com)' } }
                        }
                        return @{ value = $rows }
                    }
                    '*/roleDefinitions*' { return @{ value = @(@{ id = '729827e3-9c14-49f7-bb1b-9608f156bbb8'; displayName = 'Helpdesk Administrator' }) } }
                    '*/tenantRelationships/delegatedAdminRelationships*' {
                        if ($script:fxScenario -eq 'RolesOnly') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                        if ($script:fxScenario -in 'Customer', 'CustomerLow', 'NoPartner', 'LegacyDap', 'LegacyHelpdesk') { return @{ value = @() } }
                        $customer = @{ tenantId = if ($script:fxScenario -eq 'PartnerSide') { '33333333-0000-0000-0000-000000000003' } else { '11111111-0000-0000-0000-000000000001' } }
                        $roles = @(@{ roleDefinitionId = '729827e3-9c14-49f7-bb1b-9608f156bbb8' })
                        if ($risky) { $roles += @{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10' } }
                        return @{ value = @(
                            @{ id = 'r1'; displayName = 'Contoso MSP'; status = 'active'; customer = $customer
                               autoExtendDuration = $(if ($risky) { 'P180D' } else { 'PT0S' })
                               accessDetails = @{ unifiedRoles = $roles } }
                            @{ id = 'r2'; displayName = 'Old Partner'; status = 'terminated'; customer = $customer; autoExtendDuration = 'P180D'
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
        $script:customer    = Invoke-PartnerAccessCheck -Scenario Customer
        $script:customerLow = Invoke-PartnerAccessCheck -Scenario CustomerLow
        $script:noPartner   = Invoke-PartnerAccessCheck -Scenario NoPartner
        $script:partnerSide = Invoke-PartnerAccessCheck -Scenario PartnerSide
        $script:rolesOnly   = Invoke-PartnerAccessCheck -Scenario RolesOnly
        $script:legacyDap   = Invoke-PartnerAccessCheck -Scenario LegacyDap
        $script:legacyHelpdesk = Invoke-PartnerAccessCheck -Scenario LegacyHelpdesk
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

    It 'fails a partner group holding Global Administrator when the relationship list is <Case> (#1285)' -ForEach @(
        @{ Case = 'empty'; Variable = 'customer' }
        @{ Case = 'denied'; Variable = 'rolesOnly' }
    ) {
        $rows = Get-Variable -Name $Variable -Scope Script -ValueOnly
        $check = $rows | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles'
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'MSP Admins \(partner group from tenant 22222222-0000-0000-0000-000000000002\): Global Administrator'
        $check.CurrentValue | Should -Not -Match 'Local Admin|Vendor App'
    }

    It 'never passes on an empty or partner-side relationship list: <Variable> (#1285)' -ForEach @(
        @{ Variable = 'customerLow'; Text = '1 partner group\(s\) hold directory roles' }
        @{ Variable = 'noPartner'; Text = 'no partner-held roles found' }
        @{ Variable = 'partnerSide'; Text = 'no partner-held roles found' }
    ) {
        $rows = Get-Variable -Name $Variable -Scope Script -ValueOnly
        $tier0 = $rows | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles'
        $tier0.Status | Should -Be 'Unknown'
        $tier0.CurrentValue | Should -Match $Text
        $tier0.Remediation | Should -Match 'Partner relationships'
        ($rows | Where-Object Setting -EQ 'Partner Access Does Not Auto-Extend').Status | Should -Be 'Unknown'
    }

    It 'names the roles a partner group holds, not only how many groups there are (#1313)' {
        ($script:customerLow | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles').CurrentValue | Should -Match 'Helpdesk Administrator'
    }

    It 'fails legacy delegated admin access that holds Global Administrator (#1313)' {
        $check = $script:legacyDap | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles'
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'AdminAgents @\(fabrikam\.com\) \(legacy delegated admin group\): Global Administrator'
        $check.Remediation | Should -Match 'legacy delegated admin'
        @($check.Evidence.PartnerGroups.PartnerDomain | Select-Object -Unique) | Should -Be 'fabrikam.com'
    }

    It 'warns about legacy delegated admin access without Tier-0 roles, and that it never ends (#1313)' {
        ($script:legacyHelpdesk | Where-Object Setting -EQ 'Partner Access Excludes Tier-0 Roles').Status | Should -Be 'Warning'
        $renewal = $script:legacyHelpdesk | Where-Object Setting -EQ 'Partner Access Does Not Auto-Extend'
        $renewal.Status | Should -Be 'Warning'
        $renewal.CurrentValue | Should -Match 'never ends: HelpdeskAgents'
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
        @($check.Evidence.Partners).Count | Should -Be 2 -Because 'the Outside access page lists partners without trust too'
        @($check.Evidence.Partners | Where-Object { $_.Grants.Count }).Count | Should -Be 1
        ($script:clean | Where-Object Setting -EQ 'Partner Cross-Tenant Overrides').Status | Should -Be 'Pass'
    }

    It 'registers evidence gaps instead of verdicts when the reads are denied' {
        $script:denied.Count | Should -Be 0
        @($script:deniedGaps['ENTRA-GDAP-001']).Count | Should -Be 2 -Because 'it reads relationships and role assignments'
        foreach ($id in 'ENTRA-GDAP-002', 'ENTRA-XTAP-001', 'ENTRA-XTAP-002') {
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
