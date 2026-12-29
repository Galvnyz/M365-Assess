BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'EntraUserGroupChecks' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/policies/authorizationPolicy' {
                    return @{
                        defaultUserRolePermissions = @{
                            permissionGrantPoliciesAssigned = @('ManagePermissionGrantsForSelf.microsoft-user-default-low')
                            allowedToCreateApps             = $false
                            allowedToCreateSecurityGroups   = $false
                            allowedToCreateTenants          = $false
                        }
                        allowInvitesFrom     = 'adminsAndGuestInviters'
                        guestUserRoleId      = '2af84b1e-32c8-42b7-82bc-daa82404023b'
                        restrictNonAdminUsers = $true
                        blockMsolPowerShell  = $true
                    }
                }
                '*/policies/adminConsentRequestPolicy' {
                    return @{
                        isEnabled       = $true
                        notifyReviewers = $true
                        reviewers       = @( @{ query = '/v1.0/directory/roleAssignments?$filter=roleDefinitionId eq ''158c047a-c907-4556-b7ef-446551a6b5f7'''; queryType = 'MicrosoftGraph' } )
                    }
                }
                '*/organization/*/branding' {
                    return @{ loginPageTextVisibilitySettings = @{ hideKeepMeSignedIn = $true } }
                }
                '*/policies/crossTenantAccessPolicy/default' {
                    return @{
                        b2bCollaborationInbound = @{
                            applications = @{ accessType = 'blocked' }
                        }
                    }
                }
                "*/users/`$count*" {
                    return 5
                }
                '*/groups?*Unified*' {
                    return @{ value = @(
                        @{
                            id          = 'grp-1'
                            displayName = 'Public Team'
                            visibility  = 'Public'
                        }
                    )}
                }
                '*/groups/grp-1/owners*' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Owner One' }
                    )}
                }
                '*/groups?*DynamicMembership*' {
                    return @{ value = @(
                        @{
                            id             = 'dyn-1'
                            displayName    = 'All Guests'
                            membershipRule = 'user.userType -eq "Guest"'
                        }
                    )}
                }
                "*/oauth2PermissionGrants*" {
                    return @{ value = @() }
                }
                '*/beta/organization*' {
                    return @{ linkedInConfiguration = @{ isDisabled = $true } }
                }
                '*/beta/reports/authenticationMethods/userRegistrationDetails*' {
                    return @{ value = @(
                        @{ userPrincipalName = 'user@contoso.com'; isMfaRegistered = $true; isMfaCapable = $true }
                    )}
                }
                "*/servicePrincipals?*c1f33bc0-bdb4-4248-ba9b-096807ddb43e*" {
                    return @{ value = @( @{ id = 'sp-storage'; appId = 'c1f33bc0-bdb4-4248-ba9b-096807ddb43e'; accountEnabled = $false } ) }
                }
                default {
                    return @{ value = @() }
                }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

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

        # authPolicy is read from scope by EntraUserGroupChecks
        $authPolicy = @{
            defaultUserRolePermissions = @{
                permissionGrantPoliciesAssigned = @('ManagePermissionGrantsForSelf.microsoft-user-default-low')
                allowedToCreateApps             = $false
                allowedToCreateSecurityGroups   = $false
                allowedToCreateTenants          = $false
            }
            allowInvitesFrom     = 'adminsAndGuestInviters'
            guestUserRoleId      = '2af84b1e-32c8-42b7-82bc-daa82404023b'
            restrictNonAdminUsers = $true
        }

        $context = @{ TenantId = 'test-tenant-id' }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
    }

    It 'Returns a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'Third-party storage passes when its service principal is disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Third-Party Storage in M365 Web Apps' }
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Match 'service principal disabled'
    }

    It 'no longer emits the Forms phishing duplicate (FORMS-CONFIG-004 owns it)' {
        @($settings | Where-Object { $_.CheckId -like 'ENTRA-ORGSETTING-002*' }).Count | Should -Be 0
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A', 'Skipped')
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

    It 'Users can register applications passes when disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Users Can Register Applications' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Admin consent workflow passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Admin Consent Workflow Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Admin consent reviewers and notifications pass when configured (#1122)' {
        ($settings | Where-Object { $_.Setting -eq 'Admin Consent Request Reviewers' }).Status | Should -Be 'Pass'
        ($settings | Where-Object { $_.Setting -eq 'Admin Consent Request Reviewer Notifications' }).Status | Should -Be 'Pass'
    }

    It 'Legacy MSOnline PowerShell passes when blocked (#1122)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Legacy MSOnline PowerShell Blocked' }
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-APPS-003*'
    }

    It "Stay signed in prompt passes when hidden (#1122)" {
        $check = $settings | Where-Object { $_.Setting -eq "Hide 'Stay Signed In' Prompt" }
        $check.Status | Should -Be 'Pass'
        $check.CheckId | Should -BeLike 'ENTRA-SESSION-001*'
    }

    It 'Guest invitation policy passes when restricted to admins and inviters' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest Invitation Policy' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Guest user access restriction passes with restricted role' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest User Access Restriction' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Dynamic group for guests passes when configured' {
        $check = $settings | Where-Object { $_.Setting -eq 'Dynamic Group for Guest Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Public groups with owners passes when all have owners' {
        $check = $settings | Where-Object { $_.Setting -eq 'Public Groups Have Owners' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'LinkedIn connections passes when disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'LinkedIn Account Connections' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Guest count is reported as Info' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest User Count' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Info'
    }

    It 'Non-admin tenant creation restricted passes when disabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Non-Admin Tenant Creation Restricted' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'All checks use ENTRA- prefix' {
        $withCheckId = $settings | Where-Object { $_.CheckId -and $_.CheckId.Trim() -ne '' }
        foreach ($s in $withCheckId) {
            $s.CheckId | Should -Match '^ENTRA-' `
                -Because "CheckId '$($s.CheckId)' should start with ENTRA-"
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraUserGroupChecks - Invitation domain evidence' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        function Invoke-MgGraphRequest { param($Method, $Uri, $Headers) }
        Mock Invoke-MgGraphRequest {
            param($Uri)
            if ($Uri -like '*/policies/crossTenantAccessPolicy/default') {
                return $script:crossTenantPolicy
            }
            return @{ value = @() }
        }
        Mock Write-Warning { }
    }

    BeforeEach {
        $ctx = Initialize-SecurityConfig
        $settings = $ctx.Settings
        $context = @{ TenantId = '11111111-1111-1111-1111-111111111111' }
        $authPolicy = @{ allowInvitesFrom = 'adminsAndGuestInviters' }
        $script:crossTenantPolicy = @{
            b2bCollaborationInbound = @{
                applications = @{ accessType = 'allowed'; targets = @(@{ target = 'AllApplications'; targetType = 'application' }) }
                usersAndGroups = @{ accessType = 'allowed'; targets = @(@{ target = 'AllUsers'; targetType = 'user' }) }
            }
        }
    }

    It 'should require domain review with <Inviters> inviters and <Access> inbound access' -ForEach @(
        foreach ($inviters in @('adminsAndGuestInviters', 'adminsGuestInvitersAndAllMembers', 'everyone', 'none')) {
            foreach ($access in @('allowed', 'blocked')) {
                @{ Inviters = $inviters; Access = $access }
            }
        }
    ) {
        $authPolicy.allowInvitesFrom = $Inviters
        $script:crossTenantPolicy.b2bCollaborationInbound.applications.accessType = $Access
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
        $check = @($settings | Where-Object Setting -EQ 'Guest Invitation Domain Restrictions')
        $check.Count | Should -Be 1
        $check[0].Status | Should -Be 'Review'
        $check[0].CurrentValue | Should -Match ([regex]::Escape($Inviters))
        $check[0].CurrentValue | Should -Match 'not collected'
        $check[0].Limitations | Should -Match 'domain allow/block list'
        $check[0].Remediation | Should -Match 'Collaboration restrictions'
        $check[0].Remediation | Should -Match 'Target domains'
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -ParameterFilter { $Uri -like '*/policies/crossTenantAccessPolicy/default' }
    }

    It 'should retain manual review when <Name> authorization context is unavailable' -ForEach @(
        @{ Name = 'missing'; Policy = $null },
        @{ Name = 'empty'; Policy = @{} },
        @{ Name = 'null inviter'; Policy = @{ allowInvitesFrom = $null } }
    ) {
        $authPolicy = $Policy
        Mock Invoke-MgGraphRequest { throw '403 Forbidden' }
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
        $check = @($settings | Where-Object Setting -EQ 'Guest Invitation Domain Restrictions')
        $check.Count | Should -Be 1
        $check[0].Status | Should -Be 'Review'
        $check[0].CurrentValue | Should -Match 'inviter policy: not collected'
        $check[0].Evidence | Should -Not -Match 'allowInvitesFrom='
        $check[0].Limitations | Should -Match 'domain allow/block list'
    }
    It 'asks for a manual LinkedIn check when Graph does not return the setting' {
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
        $check = @($settings | Where-Object Setting -EQ 'LinkedIn Account Connections')
        $check.Count | Should -Be 1
        $check[0].Status | Should -Be 'Review'
        $check[0].CurrentValue | Should -Match 'Not readable through Microsoft Graph'
        $check[0].Remediation | Should -Match 'LinkedIn account connections'
    }
}

Describe 'EntraUserGroupChecks - Insecure Settings' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/policies/authorizationPolicy' {
                    return @{
                        defaultUserRolePermissions = @{
                            permissionGrantPoliciesAssigned = @('ManagePermissionGrantsForSelf.microsoft-user-default-legacy')
                            allowedToCreateApps             = $true
                            allowedToCreateSecurityGroups   = $true
                            allowedToCreateTenants          = $true
                        }
                        allowInvitesFrom = 'everyone'
                        guestUserRoleId  = 'a0b1b346-4d3e-4e8b-98f8-753987be4970'
                        blockMsolPowerShell = $false
                    }
                }
                '*/policies/adminConsentRequestPolicy' { return @{ isEnabled = $false } }
                '*/organization/*/branding' { throw 'Response status code does not indicate success: NotFound (Not Found).' }
                '*/policies/crossTenantAccessPolicy/default' { return @{ b2bCollaborationInbound = @{} } }
                '*/groups?*Unified*' { return @{ value = @() } }
                '*/groups?*DynamicMembership*' { return @{ value = @() } }
                "*/oauth2PermissionGrants*" { return @{ value = @( @{ id = 'g1' }, @{ id = 'g2' } ) } }
                '*/beta/organization*' {
                    return @{ linkedInConfiguration = @{ isDisabled = $false } }
                }
                '*/beta/reports/authenticationMethods/userRegistrationDetails*' { return @{ value = @() } }
                "*/users/`$count*" { return 10 }
                default { return @{ value = @() } }
            }
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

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

        $authPolicy = @{
            defaultUserRolePermissions = @{
                permissionGrantPoliciesAssigned = @('ManagePermissionGrantsForSelf.microsoft-user-default-legacy')
                allowedToCreateApps             = $true
                allowedToCreateSecurityGroups   = $true
                allowedToCreateTenants          = $true
            }
            allowInvitesFrom = 'everyone'
            guestUserRoleId  = 'a0b1b346-4d3e-4e8b-98f8-753987be4970'
        }

        $context = @{ TenantId = 'test-tenant-id' }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
    }

    It 'User consent for applications fails with legacy policy' {
        $check = $settings | Where-Object { $_.Setting -eq 'User Consent for Applications' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Users can register applications fails when allowed' {
        $check = $settings | Where-Object { $_.Setting -eq 'Users Can Register Applications' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Guest invitation policy fails when everyone can invite' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest Invitation Policy' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Dynamic guest group fails when none configured' {
        $check = $settings | Where-Object { $_.Setting -eq 'Dynamic Group for Guest Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Security group creation by users fails, not warns, when allowed' {
        $check = $settings | Where-Object { $_.Setting -eq 'Users Can Create Security Groups' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'LinkedIn connections fails when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'LinkedIn Account Connections' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    It 'Admin consent reviewer checks are informational while the workflow is off (#1122)' {
        ($settings | Where-Object { $_.Setting -eq 'Admin Consent Request Reviewers' }).Status | Should -Be 'Info'
        ($settings | Where-Object { $_.Setting -eq 'Admin Consent Request Reviewer Notifications' }).Status | Should -Be 'Info'
    }

    It 'Third-party storage fails when the service principal was never created (default allowed)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Third-Party Storage in M365 Web Apps' }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'not present'
    }

    It 'Legacy MSOnline PowerShell fails when not blocked (#1122)' {
        ($settings | Where-Object { $_.Setting -eq 'Legacy MSOnline PowerShell Blocked' }).Status | Should -Be 'Fail'
    }

    It "Stay signed in prompt fails when the tenant has no custom branding (#1122)" {
        $check = $settings | Where-Object { $_.Setting -eq "Hide 'Stay Signed In' Prompt" }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'no custom company branding'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraUserGroupChecks - Skipped fallback on API error' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        # Every Graph call throws to simulate throttle/auth failures
        Mock Invoke-MgGraphRequest {
            throw 'Simulated Graph API error'
        }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"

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

        $authPolicy = $null
        $context    = @{ TenantId = 'test-tenant-id' }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
    }

    It 'should not throw when all Graph calls fail' {
        $settings | Should -Not -BeNullOrEmpty
    }

    It 'should emit a Skipped result for ENTRA-CONSENT-002 when admin consent API fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'Admin Consent Workflow Enabled' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-CONSENT-003 when verified publisher check fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'User Consent Requires Verified Publisher' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-CONSENT-004 when tenant-wide consent grants fail' {
        $check = $settings | Where-Object { $_.Setting -eq 'Tenant-Wide Admin Consent Grants' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-GUEST-003 when guest count fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest User Count' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-LINKEDIN-001 when LinkedIn API fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'LinkedIn Account Connections' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should retain domain manual review when Graph context is unavailable' {
        $check = $settings | Where-Object { $_.Setting -eq 'Guest Invitation Domain Restrictions' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Review'
    }

    It "reports ENTRA-SESSION-001 as Unknown when the branding API fails (#1122)" {
        # No verdict row; the export backfills Unknown from the registered gap.
        $settings | Where-Object { $_.Setting -eq "Hide 'Stay Signed In' Prompt" } | Should -BeNullOrEmpty
        $gaps = @($ctx.EvidenceGaps['ENTRA-SESSION-001'])
        $gaps.Count | Should -Be 1
        $gaps[0].Source | Should -Be 'Company branding'
        $gaps[0].Reason | Should -Match 'Simulated Graph API error'
    }

    It 'should emit a Skipped result for ENTRA-GROUP-002 when dynamic group query fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'Dynamic Group for Guest Users' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-GROUP-003 when group owners query fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'Public Groups Have Owners' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should emit a Skipped result for ENTRA-ORGSETTING-001 when app consent policy fails' {
        $check = $settings | Where-Object { $_.Setting -eq 'Org-Level App Consent Restriction' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Skipped'
    }

    It 'should include the error message in CurrentValue for skipped checks' {
        $skipped = @($settings | Where-Object { $_.Status -eq 'Skipped' })
        $skipped.Count | Should -BeGreaterThan 0
        foreach ($s in $skipped) {
            $s.CurrentValue | Should -Match 'Error:'
        }
    }

    It 'reports ENTRA-PERUSER-001 as Unknown when the user list cannot be read' {
        # No verdict row; the export backfills Unknown from the registered gap.
        $settings | Where-Object { $_.Setting -eq 'Per-user MFA (Legacy)' } | Should -BeNullOrEmpty
        $gaps = @($ctx.EvidenceGaps['ENTRA-PERUSER-001'])
        $gaps.Count | Should -Be 1
        $gaps[0].Source | Should -Be 'per-user MFA states'
        $gaps[0].Reason | Should -Match 'Simulated Graph API error'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}


Describe 'EntraUserGroupChecks - per-user MFA state (ENTRA-PERUSER-001)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }
        Mock Start-Sleep { }

        # $script:perUserUsers: enabled accounts returned by the user list.
        # $script:perUserStates: id -> perUserMfaState, or an int HTTP status for a failed read.
        # $script:perUserProbeError: when set, the single-account probe throws it.
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Body, $Headers, $ErrorAction)
            if ($Uri -like '/v1.0/users?*accountEnabled*') {
                return @{ value = @($script:perUserUsers) }
            }
            if ($Method -eq 'GET' -and $Uri -like '/beta/users/*/authentication/requirements') {
                if ($script:perUserProbeError) { throw $script:perUserProbeError }
                return @{ perUserMfaState = 'disabled' }
            }
            if ($Method -eq 'POST' -and $Uri -eq '/beta/$batch') {
                $requests = @((ConvertFrom-Json -InputObject $Body).requests)
                return @{ responses = @($requests | ForEach-Object {
                    $state = $script:perUserStates[$_.id]
                    if ($state -is [int]) { @{ id = $_.id; status = $state; body = @{ error = @{ code = 'Forbidden' } } } }
                    else { @{ id = $_.id; status = 200; body = @{ perUserMfaState = $state } } }
                }) }
            }
            return @{ value = @() }
        }

        $script:runPerUserCollector = {
            . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"
            . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-GraphReadBatch.ps1"
            # The shared Add-Setting applies evidence gaps, as in a real run.
            $ctx        = Initialize-SecurityConfig
            $settings   = $ctx.Settings
            $authPolicy = $null
            $context    = @{ TenantId = 'test-tenant-id' }
            . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
            $script:perUserRows = @($settings | Where-Object { $_.Setting -eq 'Per-user MFA (Legacy)' })
            $script:perUserGaps = @($ctx.EvidenceGaps['ENTRA-PERUSER-001'] | Where-Object { $_ })
        }

        $script:perUserUsers = @(
            @{ id = 'u1'; userPrincipalName = 'alice@contoso.com' },
            @{ id = 'u2'; userPrincipalName = 'bob@contoso.com' },
            @{ id = 'u3'; userPrincipalName = 'carol@contoso.com' }
        )
    }

    Context 'every account disabled' {
        BeforeAll {
            $script:perUserProbeError = $null
            $script:perUserStates = @{ u1 = 'disabled'; u2 = 'disabled'; u3 = 'disabled' }
            . $script:runPerUserCollector
        }

        It 'passes' {
            $script:perUserRows.Count | Should -Be 1
            $script:perUserRows[0].Status | Should -Be 'Pass'
            $script:perUserRows[0].CurrentValue | Should -Match 'all 3 enabled account'
            $script:perUserGaps.Count | Should -Be 0
        }

        It 'reads the states through a beta batch' {
            Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -Scope Context -ParameterFilter {
                $Method -eq 'POST' -and $Uri -eq '/beta/$batch'
            }
        }
    }

    Context 'accounts with per-user MFA enabled or enforced' {
        BeforeAll {
            $script:perUserProbeError = $null
            $script:perUserStates = @{ u1 = 'enforced'; u2 = 'disabled'; u3 = 'enabled' }
            . $script:runPerUserCollector
        }

        It 'fails and names each account with its state' {
            $script:perUserRows.Count | Should -Be 1
            $script:perUserRows[0].Status | Should -Be 'Fail'
            $script:perUserRows[0].CurrentValue | Should -Match '^2 account'
            $script:perUserRows[0].CurrentValue | Should -Match 'alice@contoso\.com \(enforced\)'
            $script:perUserRows[0].CurrentValue | Should -Match 'carol@contoso\.com \(enabled\)'
            $script:perUserRows[0].CurrentValue | Should -Not -Match 'bob@'
        }

        It 'keeps every account and its state in the evidence' {
            $evidence = "$($script:perUserRows[0].Evidence)" | ConvertFrom-Json
            $evidence.checked | Should -Be 3
            $evidence.unread | Should -Be 0
            $evidence.total | Should -Be 2
            @($evidence.accounts | ForEach-Object { "$($_.upn)=$($_.state)" }) |
                Should -Be @('alice@contoso.com=enforced', 'carol@contoso.com=enabled')
        }
    }

    # Issue #1406: another order in the response used to show as a change against the baseline.
    Context 'the same accounts in another order' {
        It 'gives the same value and evidence' {
            $script:perUserProbeError = $null
            $script:perUserUsers = @(1..12 | ForEach-Object { @{ id = "o$_"; userPrincipalName = "user$($_.ToString('00'))@contoso.com" } })
            $script:perUserStates = @{}
            foreach ($user in $script:perUserUsers) { $script:perUserStates[$user.id] = 'enforced' }
            . $script:runPerUserCollector
            $first = $script:perUserRows[0]
            [array]::Reverse($script:perUserUsers)
            . $script:runPerUserCollector
            $script:perUserRows[0].CurrentValue | Should -Be $first.CurrentValue
            "$($script:perUserRows[0].Evidence)" | Should -Be "$($first.Evidence)"
        }

        AfterAll {
            $script:perUserUsers = @(
                @{ id = 'u1'; userPrincipalName = 'alice@contoso.com' },
                @{ id = 'u2'; userPrincipalName = 'bob@contoso.com' },
                @{ id = 'u3'; userPrincipalName = 'carol@contoso.com' }
            )
        }
    }

    Context 'some accounts cannot be read' {
        BeforeAll {
            $script:perUserProbeError = $null
            $script:perUserStates = @{ u1 = 'disabled'; u2 = 403; u3 = 'disabled' }
            . $script:runPerUserCollector
        }

        It 'does not claim a pass' {
            $script:perUserRows.Count | Should -Be 1
            $script:perUserRows[0].Status | Should -Be 'Unknown'
            $script:perUserGaps.Count | Should -Be 1
            $script:perUserGaps[0].Reason | Should -Match '1 of 3 accounts could not be read \(HTTP 403 x1\)'
        }
    }

    Context 'a violation alongside unreadable accounts' {
        BeforeAll {
            $script:perUserProbeError = $null
            $script:perUserStates = @{ u1 = 'enforced'; u2 = 403; u3 = 'disabled' }
            . $script:runPerUserCollector
        }

        It 'keeps the verified failure' {
            $script:perUserRows[0].Status | Should -Be 'Fail'
            $script:perUserRows[0].Limitations | Should -Match 'could not be read'
        }
    }

    Context 'the permission or role is missing' {
        BeforeAll {
            $script:perUserProbeError = 'Response status code does not indicate success: Forbidden (Forbidden).'
            $script:perUserStates = @{}
            . $script:runPerUserCollector
        }

        It 'emits no verdict and registers the gap for the Unknown backfill' {
            $script:perUserRows.Count | Should -Be 0
            $script:perUserGaps.Count | Should -Be 1
            $script:perUserGaps[0].Reason | Should -Match 'Forbidden'
        }

        It 'stops after the probe instead of batching every account' {
            Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly -Scope Context -ParameterFilter {
                $Method -eq 'POST' -and $Uri -eq '/beta/$batch'
            }
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
    }
}

Describe 'EntraUserGroupChecks - third-party storage through the real Add-Setting' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        Mock Write-Warning { }
        # Every Graph read returns nothing: the storage service principal does not exist.
        Mock Invoke-MgGraphRequest { return @{ value = @() } }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        $ctx      = Initialize-SecurityConfig
        $settings = $ctx.Settings
        $context  = @{ TenantId = 'test-tenant-id' }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }

    It 'fails, not Unknown, when the service principal was never created (default allowed)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Third-Party Storage in M365 Web Apps' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'not present'
    }
}

Describe 'EntraUserGroupChecks - values as Graph returns them (#1437, #1451)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        Mock Import-Module { }
        Mock Write-Warning { }

        function Get-UserGroupResult {
            param([string[]]$GrantPolicy = @(), $Inviter = 'adminsAndGuestInviters')
            $authPolicy = @{ allowInvitesFrom = $Inviter; defaultUserRolePermissions = @{ permissionGrantPoliciesAssigned = $GrantPolicy } }
            $script:fakePolicy = $authPolicy
            Mock Invoke-MgGraphRequest { if ($Uri -like '*authorizationPolicy') { $script:fakePolicy } else { @{ value = @() } } }
            $context = @{ TenantId = 'test-tenant-id' }
            $ctx = Initialize-SecurityConfig
            $settings = $ctx.Settings
            . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraUserGroupChecks.ps1"
            , $settings
        }
    }

    It 'reads <Case>' -ForEach @(
        @{ Case = 'consent for low-impact apps'; Policies = @('ManagePermissionGrantsForSelf.microsoft-user-default-low'); Consent = 'Fail'; Verified = 'Pass' }
        @{ Case = 'the older consent setting'; Policies = @('ManagePermissionGrantsForSelf.microsoft-user-default-legacy'); Consent = 'Fail'; Verified = 'Warning' }
        @{ Case = 'consent turned off'; Policies = @(); Consent = 'Pass'; Verified = 'Pass' }
        @{ Case = 'consent turned off, with entries for owned teams and chats'
            Policies = @('ManagePermissionGrantsForOwnedResource.microsoft-dynamically-managed-permissions-for-team', 'ManagePermissionGrantsForOwnedResource.microsoft-dynamically-managed-permissions-for-chat')
            Consent = 'Pass'; Verified = 'Pass' }
    ) {
        $rows = Get-UserGroupResult -GrantPolicy $Policies
        ($rows | Where-Object Setting -EQ 'User Consent for Applications').Status | Should -Be $Consent
        ($rows | Where-Object Setting -EQ 'User Consent Requires Verified Publisher').Status | Should -Be $Verified
    }

    It 'gives <Expected> when <Inviter> can invite guests' -ForEach @(
        @{ Inviter = 'none'; Expected = 'Pass' }
        @{ Inviter = 'adminsAndGuestInviters'; Expected = 'Pass' }
        @{ Inviter = 'adminsGuestInvitersAndAllMembers'; Expected = 'Warning' }
        @{ Inviter = 'everyone'; Expected = 'Fail' }
        @{ Inviter = 'somethingNew'; Expected = 'Unknown' }
        @{ Inviter = $null; Expected = 'Unknown' }
    ) {
        $rows = Get-UserGroupResult -Inviter $Inviter
        ($rows | Where-Object Setting -EQ 'Guest Invitation Policy').Status | Should -Be $Expected
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
