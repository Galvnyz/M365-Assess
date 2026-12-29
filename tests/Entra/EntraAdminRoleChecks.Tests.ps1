BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'EntraAdminRoleChecks' {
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
                '*/directoryRoles?*Global Administrator*' {
                    return @{ value = @(
                        @{ id = 'ga-role-id'; displayName = 'Global Administrator' }
                    )}
                }
                '*/directoryRoles/ga-role-id/members' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u3'; displayName = 'Admin Three'; userPrincipalName = 'admin3@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                    )}
                }
                '*/directoryRoles/roleTemplateId=62e90394*/members?*onPremisesSyncEnabled*' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false }
                        @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; onPremisesSyncEnabled = $false }
                        @{ id = 'u3'; displayName = 'Admin Three'; userPrincipalName = 'admin3@contoso.com'; onPremisesSyncEnabled = $false }
                    )}
                }
                '*/directoryRoles/roleTemplateId=62e90394*/members?*assignedLicenses*' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; assignedLicenses = @() }
                        @{ id = 'u2'; displayName = 'Admin Two'; assignedLicenses = @() }
                        @{ id = 'u3'; displayName = 'Admin Three'; assignedLicenses = @() }
                    )}
                }
                '*/directoryRoles/roleTemplateId=62e90394*/members?*id,displayName*' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com' }
                    )}
                }
                '*/subscribedSkus' {
                    return @{ value = @(
                        @{ skuId = '06ebc4ee-1bb5-47dd-8120-11324bc54e06'; skuPartNumber = 'SPE_E5'; capabilityStatus = 'Enabled' }
                    )}
                }
                '*/beta/roleManagement/directory/roleAssignmentScheduleInstances*' {
                    return @{ value = @() }
                }
                '*/beta/identityGovernance/accessReviews/definitions*' {
                    return @{ value = @() }
                }
                '*/beta/policies/roleManagementPolicies*' {
                    return @{ value = @() }
                }
                '*/users?*select=displayName*' {
                    return @{ value = @(
                        @{ displayName = 'Regular User'; userPrincipalName = 'user@contoso.com'; accountEnabled = $true }
                        @{ displayName = 'BreakGlass1'; userPrincipalName = 'breakglass1@contoso.com'; accountEnabled = $true }
                        @{ displayName = 'EmergencyAccess2'; userPrincipalName = 'emergency2@contoso.com'; accountEnabled = $true }
                    )}
                }
                '*/beta/reports/authenticationMethods/userRegistrationDetails*' {
                    return @{ value = @(
                        @{ id = 'u1'; userDisplayName = 'Admin One'; isMfaRegistered = $true; methodsRegistered = @('fido2') }
                    )}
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

        # authPolicy used for Entra Admin Center check
        $authPolicy = @{ restrictNonAdminUsers = $true }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1"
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
        $validStatuses = @('Pass', 'Fail', 'Warning', 'Review', 'Info', 'N/A', 'NotLicensed')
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

    It 'Global admin count passes with 3 admins' {
        $check = $settings | Where-Object { $_.Setting -eq 'Global Administrator Count' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Cloud-only admin check passes when no synced admins' {
        $check = $settings | Where-Object { $_.Setting -eq 'Cloud-Only Global Admins' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'Entra admin center restriction passes when enabled' {
        $check = $settings | Where-Object { $_.Setting -eq 'Entra Admin Center Restricted' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
    }

    It 'reports the Tier-0 PIM checks as not licensed without Entra ID P2 (#1120)' {
        $tier0 = @($settings | Where-Object { $_.CheckId -match '^ENTRA-PIM-(00[6-9]|010)' })
        $tier0.Count | Should -Be 5
        $tier0 | ForEach-Object { $_.Status | Should -Be 'NotLicensed' }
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

Describe 'EntraAdminRoleChecks - Too Many Admins' {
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
                '*/directoryRoles?*Global Administrator*' {
                    return @{ value = @(
                        @{ id = 'ga-role-id'; displayName = 'Global Administrator' }
                    )}
                }
                '*/directoryRoles/ga-role-id/members' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u3'; displayName = 'Admin Three'; userPrincipalName = 'admin3@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u4'; displayName = 'Admin Four'; userPrincipalName = 'admin4@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u5'; displayName = 'Admin Five'; userPrincipalName = 'admin5@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                        @{ id = 'u6'; displayName = 'Admin Six'; userPrincipalName = 'admin6@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                    )}
                }
                '*/subscribedSkus' { return @{ value = @() } }
                '*/beta/roleManagement/*' { return @{ value = @() } }
                '*/beta/identityGovernance/*' { return @{ value = @() } }
                '*/beta/policies/roleManagementPolicies*' { return @{ value = @() } }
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

        $authPolicy = @{ restrictNonAdminUsers = $false }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1"
    }

    It 'Global admin count warns with 6 admins (above recommended maximum)' {
        $check = $settings | Where-Object { $_.Setting -eq 'Global Administrator Count' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Warning'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraAdminRoleChecks - PIM approval via roleManagementPolicyAssignments (#978)' {
    # The old call /beta/policies/roleManagementPolicies?$expand=rules omitted the
    # REQUIRED $filter and used beta, so GCC High returned 400 MissingProvider and
    # the displayName match never resolved a role. The documented, GCC-High-GA path
    # is /v1.0/policies/roleManagementPolicyAssignments filtered by roleDefinitionId
    # with $expand=policy($expand=rules). GA requires approval here (Pass), PRA does
    # not (Fail).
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
                '*/directoryRoles?*Global Administrator*' {
                    return @{ value = @(@{ id = 'ga-role-id'; displayName = 'Global Administrator' }) }
                }
                '*/directoryRoles/ga-role-id/members' {
                    return @{ value = @(
                        @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.us'; '@odata.type' = '#microsoft.graph.user' }
                    )}
                }
                # P2 present so PIM is considered available and the policy calls run
                '*/subscribedSkus' {
                    return @{ value = @(
                        @{ skuPartNumber = 'SPE_E5_USGOV_GCCHIGH'; capabilityStatus = 'Enabled'
                           servicePlans = @(
                               @{ servicePlanId = 'eec0eb4f-6444-4f95-aba0-50c24d67f998'; provisioningStatus = 'Success' }
                           ) }
                    )}
                }
                '*/beta/roleManagement/directory/roleAssignmentScheduleInstances*' {
                    return @{ value = @() }
                }
                # GA (62e90394...) policy: approval IS required -> Pass
                '*roleManagementPolicyAssignments*62e90394*' {
                    return @{ value = @(@{
                        policy = @{ rules = @(
                            @{ '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyApprovalRule'; setting = @{ isApprovalRequired = $true } }
                        )}
                    })}
                }
                # PRA (e8611ab8...) policy: approval NOT required -> Fail
                '*roleManagementPolicyAssignments*e8611ab8*' {
                    return @{ value = @(@{
                        policy = @{ rules = @(
                            @{ '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyApprovalRule'; setting = @{ isApprovalRequired = $false } }
                        )}
                    })}
                }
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

        $authPolicy = @{ restrictNonAdminUsers = $true }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1"
    }

    It 'ENTRA-PIM-004 passes when GA activation requires approval' {
        # Pass here can only come from parsing the approval rule returned by the
        # roleManagementPolicyAssignments call keyed on the GA roleDefinitionId,
        # proving the corrected v1.0 + filter endpoint was queried.
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-PIM-004*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Pass'
        $check.CurrentValue | Should -Be 'Yes'
    }

    It 'access review checks fail instead of vanishing when the tenant has no reviews' {
        foreach ($name in 'Access Reviews for Guest Users', 'Access Reviews for Privileged Roles') {
            $check = $settings | Where-Object { $_.Setting -eq $name }
            $check | Should -Not -BeNullOrEmpty -Because "$name must produce a row when the read succeeds"
            $check.Status | Should -Be 'Fail'
        }
    }

    It 'ENTRA-PIM-005 fails when PRA activation does not require approval' {
        $check = $settings | Where-Object { $_.CheckId -like 'ENTRA-PIM-005*' }
        $check | Should -Not -BeNullOrEmpty
        $check.Status | Should -Be 'Fail'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraAdminRoleChecks - Tier-0 PIM activation settings (#1120)' {
    # GA meets every setting; PRA allows 8-hour activations, no justification and
    # permanent eligibility; PAA's policy cannot be read. So 006/007/009 Fail on PRA,
    # and 008/010 (met by GA and PRA) are Review because PAA is unknown.
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        function script:New-PimRules {
            param([string]$MaxDuration, [string[]]$EnabledRules, [bool]$EligibilityExpires)
            return @(
                @{ id = 'Expiration_EndUser_Assignment'; '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyExpirationRule'; maximumDuration = $MaxDuration }
                @{ id = 'Enablement_EndUser_Assignment'; '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyEnablementRule'; enabledRules = $EnabledRules }
                @{ id = 'Expiration_Admin_Eligibility'; '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyExpirationRule'; isExpirationRequired = $EligibilityExpires; maximumDuration = 'P365D' }
                @{ id = 'Notification_Admin_EndUser_Assignment'; '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyNotificationRule'; isDefaultRecipientsEnabled = $true; notificationRecipients = @() }
                @{ id = 'Approval_EndUser_Assignment'; '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyApprovalRule'; setting = @{ isApprovalRequired = $true } }
            )
        }
        $script:gaRules  = New-PimRules -MaxDuration 'PT2H' -EnabledRules @('Justification', 'MultiFactorAuthentication') -EligibilityExpires $true
        $script:praRules = New-PimRules -MaxDuration 'PT8H' -EnabledRules @('MultiFactorAuthentication') -EligibilityExpires $false

        Mock Invoke-MgGraphRequest {
            param($Method, $Uri, $Headers, $ErrorAction)
            switch -Wildcard ($Uri) {
                '*/subscribedSkus' {
                    return @{ value = @(
                        @{ skuPartNumber = 'SPE_E5'; capabilityStatus = 'Enabled'
                           servicePlans = @( @{ servicePlanId = 'eec0eb4f-6444-4f95-aba0-50c24d67f998'; provisioningStatus = 'Success' } ) }
                    )}
                }
                '*/beta/roleManagement/directory/roleAssignmentScheduleInstances*' { return @{ value = @() } }
                '*roleManagementPolicyAssignments*62e90394*' { return @{ value = @(@{ policy = @{ rules = $script:gaRules } }) } }
                '*roleManagementPolicyAssignments*e8611ab8*' { return @{ value = @(@{ policy = @{ rules = $script:praRules } }) } }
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

        $authPolicy = @{ restrictNonAdminUsers = $true }

        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1"
    }

    It 'fails activation duration when a Tier-0 role allows more than 4 hours' {
        $check = $settings | Where-Object { $_.Setting -eq 'Tier-0 Activation Duration' }
        $check.Status | Should -Be 'Fail'
        $check.CheckId | Should -BeLike 'ENTRA-PIM-006*'
        $check.CurrentValue | Should -Match 'Privileged Role Administrator: 8h'
    }

    It 'fails justification when a Tier-0 role does not require it' {
        ($settings | Where-Object { $_.Setting -eq 'Tier-0 Activation Requires Justification' }).Status | Should -Be 'Fail'
    }

    It 'fails eligibility expiry when a Tier-0 role allows permanent eligible assignments' {
        $check = $settings | Where-Object { $_.Setting -eq 'Tier-0 Eligible Assignments Expire' }
        $check.Status | Should -Be 'Fail'
        $check.CurrentValue | Should -Match 'permanent allowed'
    }

    It 'needs review for MFA and alerts when one Tier-0 policy cannot be read' {
        $mfa = $settings | Where-Object { $_.Setting -eq 'Tier-0 Activation Requires MFA' }
        $mfa.Status | Should -Be 'Review'
        $mfa.CurrentValue | Should -Match 'Privileged Authentication Administrator: policy not readable'
        ($settings | Where-Object { $_.Setting -eq 'Tier-0 Activation Notifies Admins' }).Status | Should -Be 'Review'
    }

    It 'covers the Tier-0 roles in role-tiers.json that PIM manages' {
        $tiers = Get-Content -Path "$PSScriptRoot/../../src/M365-Assess/controls/role-tiers.json" -Raw | ConvertFrom-Json
        $tier0 = @($tiers.tiers.'0'.roles.PSObject.Properties.Name | Where-Object { $_ -ne 'd29b2b05-8046-44ba-8758-1e26182fcf32' })
        @($tier0PimRoles.Keys) | Sort-Object | Should -Be ($tier0 | Sort-Object)
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
        Remove-Item Function:\Add-Setting -ErrorAction SilentlyContinue
    }
}

Describe 'EntraAdminRoleChecks - privileged groups, hybrid admins and emergency access (#1123)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = 'test-tenant-id' }
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"

        # Risky: GA held by a cloud user, a break-glass account and a role-assignable group
        # with a synced member; Exchange Administrator held by a synced user; PRA eligible
        # for a cloud user; an enabled CA policy that includes a dynamic group on
        # department and excludes a group that is not role-assignable.
        # Clean: the same, without the synced users, dynamic rule or unprotected group.
        # Denied: role and Conditional Access reads return 403.
        function Invoke-PrivilegedGroupChecks {
            param([ValidateSet('Risky', 'Clean', 'Denied', 'NoSignInBody')][string]$Mode, [hashtable[]]$SyncAccount = @(), [hashtable[]]$GaInstance = @())
            $script:fxMode = $Mode
            $script:fxSync = $SyncAccount
            $script:fxInstance = $GaInstance

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Headers, $ErrorAction)
                $risky = $script:fxMode -eq 'Risky'
                if ($script:fxMode -eq 'Denied' -and $Uri -match 'directoryRoles/roleTemplateId=e8611ab8|conditionalAccess') {
                    throw 'Response status code does not indicate success: Forbidden (Forbidden).'
                }
                switch -Wildcard ($Uri) {
                    '*/subscribedSkus' {
                        return @{ value = @(@{ capabilityStatus = 'Enabled'
                            servicePlans = @(@{ servicePlanId = 'eec0eb4f-6444-4f95-aba0-50c24d67f998'; provisioningStatus = 'Success' }) }) }
                    }
                    '*/directoryRoles/roleTemplateId=62e90394*/members*' {
                        return @{ value = @(
                            @{ id = 'u1'; displayName = 'Admin One'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
                            @{ id = 'bg1'; displayName = 'BreakGlass 01'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
                            @{ id = 'g-ga'; displayName = 'GA Group'; '@odata.type' = '#microsoft.graph.group' }
                        ) }
                    }
                    '*/directoryRoles/roleTemplateId=29232cdf*/members*' {
                        return @{ value = @(@{ id = 'u2'; displayName = 'Exchange Admin'; onPremisesSyncEnabled = $risky; '@odata.type' = '#microsoft.graph.user' }) }
                    }
                    '*/directoryRoles/roleTemplateId=d29b2b05*/members*' {
                        return @{ value = @($script:fxSync | ForEach-Object { @{ id = $_.id; displayName = 'Directory Synchronization Service Account'; userPrincipalName = "$($_.id)@contoso.onmicrosoft.com"; onPremisesSyncEnabled = $true; '@odata.type' = '#microsoft.graph.user' } }) }
                    }
                    '*/users/sync*signInActivity*' {
                        $account = $script:fxSync | Where-Object { $Uri -match "/users/$($_.id)\?" }
                        return @{ id = $account.id; accountEnabled = $account.enabled ?? $true; signInActivity = if ($account.last) { @{ lastSignInDateTime = '2021-01-01T00:00:00Z'; lastNonInteractiveSignInDateTime = $account.last } } }
                    }
                    "*/directoryRoles(roleTemplateId='62e90394*')/members" {
                        return @{ value = @(@{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; '@odata.type' = '#microsoft.graph.user' }) }
                    }
                    '*/beta/roleManagement/directory/roleEligibilityScheduleInstances*' { return @{ value = @(@{ principalId = 'u1' }) } }
                    '*/beta/roleManagement/directory/roleAssignmentScheduleInstances*' { return @{ value = @($script:fxInstance) } }
                    '*/directoryRoles/roleTemplateId=*' { throw 'Response status code does not indicate success: NotFound (Not Found).' }
                    '*/groups/g-ga/transitiveMembers*' {
                        return @{ value = @(@{ id = 'u3'; displayName = 'Group Admin'; onPremisesSyncEnabled = $risky }) }
                    }
                    '*/roleManagement/directory/roleEligibilitySchedules*' {
                        return @{ value = @(@{ roleDefinitionId = 'e8611ab8-c189-46e8-94e1-60213ab1f814'; principalId = 'u4' }) }
                    }
                    '*/users/u4`?*' { return @{ id = 'u4'; displayName = 'Eligible PRA'; onPremisesSyncEnabled = $false } }
                    '*/users/bg1`?*signInActivity*' {
                        # Lab tenant: this read came back with no body on every run.
                        if ($script:fxMode -eq 'NoSignInBody') { return $null }
                        return @{ id = 'bg1'; signInActivity = @{ lastSignInDateTime = '2026-11-02T10:00:00Z' } }
                    }
                    '*/identity/conditionalAccess/policies' {
                        return @{ value = @(
                            @{ state = 'enabled'; conditions = @{ users = @{ includeGroups = @('g-dyn'); excludeGroups = @('g-excl'); excludeUsers = @('bg1') } } }
                            @{ state = 'disabled'; conditions = @{ users = @{ excludeGroups = @('g-off') } } }
                        ) }
                    }
                    '*/groups/g-ga`?*' { return @{ id = 'g-ga'; displayName = 'GA Group'; groupTypes = @(); isAssignableToRole = $true } }
                    '*/groups/g-dyn`?*' {
                        $rule = if ($risky) { '(user.department -eq "Finance") and (user.accountEnabled -eq true)' } else { '(user.employeeId -ne null)' }
                        return @{ id = 'g-dyn'; displayName = 'Finance Dynamic'; groupTypes = @('DynamicMembership'); membershipRule = $rule }
                    }
                    '*/groups/g-excl`?*' { return @{ id = 'g-excl'; displayName = 'CA Exclusions'; groupTypes = @(); isAssignableToRole = (-not $risky) } }
                    '*/groups/g-off`?*' { throw 'a disabled policy group should not be read' }
                    default { return @{ value = @() } }
                }
            }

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
            $authPolicy = @{ restrictNonAdminUsers = $true }
            $script:lastWarnings = @(. "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1" 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        $script:risky  = Invoke-PrivilegedGroupChecks -Mode Risky
        $script:clean  = Invoke-PrivilegedGroupChecks -Mode Clean
        $script:denied = Invoke-PrivilegedGroupChecks -Mode Denied
        $script:deniedGaps = $script:lastGaps
        $script:noSignIn = Invoke-PrivilegedGroupChecks -Mode NoSignInBody
        $script:noSignInWarnings = $script:lastWarnings
    }

    Context 'ENTRA-GROUP-004 dynamic privileged groups' {
        It 'fails a Conditional Access group whose dynamic rule uses department' {
            $check = $script:risky | Where-Object Setting -EQ 'Dynamic Privileged Groups Use Editable Attributes'
            $check.Status | Should -Be 'Fail'
            $check.CheckId | Should -BeLike 'ENTRA-GROUP-004*'
            $check.CurrentValue | Should -Match 'Finance Dynamic \(user\.department\)'
        }

        It 'passes a dynamic rule on an attribute admins cannot casually edit' {
            ($script:clean | Where-Object Setting -EQ 'Dynamic Privileged Groups Use Editable Attributes').Status | Should -Be 'Pass'
        }

        It 'registers an evidence gap, so a Pass reports Unknown, when roles or policies cannot be read' {
            $gaps = @($script:deniedGaps['ENTRA-GROUP-004'])
            $gaps.Count | Should -Be 1
            $gaps[0].Reason | Should -Match 'role holders not readable'
            $gaps[0].Status | Should -Be 'Pass'
        }
    }

    Context 'ENTRA-GROUP-005 role-assignable protection' {
        It 'fails a Conditional Access exclusion group that is not role-assignable' {
            $check = $script:risky | Where-Object Setting -EQ 'Sensitive Groups Are Role-Assignable'
            $check.Status | Should -Be 'Fail'
            $check.CheckId | Should -BeLike 'ENTRA-GROUP-005*'
            $check.CurrentValue | Should -Match '1 of 2 sensitive group\(s\) not role-assignable: CA Exclusions'
        }

        It 'passes when every exclusion and role-holding group is role-assignable' {
            ($script:clean | Where-Object Setting -EQ 'Sensitive Groups Are Role-Assignable').Status | Should -Be 'Pass'
        }

        It 'registers an evidence gap when roles or policies cannot be read' {
            @($script:deniedGaps['ENTRA-GROUP-005']).Count | Should -Be 1
        }
    }

    Context 'ENTRA-HYBRID-002 synced Tier-0/1 role holders' {
        It 'fails synced users holding roles directly or through a group' {
            $check = $script:risky | Where-Object Setting -EQ 'Synced Accounts in Tier-0/1 Roles'
            $check.Status | Should -Be 'Fail'
            $check.CheckId | Should -BeLike 'ENTRA-HYBRID-002*'
            $check.CurrentValue | Should -Match 'Exchange Admin \(Exchange Administrator\)'
            $check.CurrentValue | Should -Match 'Group Admin \(Global Administrator\)'
        }

        It 'passes and counts PIM-eligible holders when all are cloud-only' {
            $check = $script:clean | Where-Object Setting -EQ 'Synced Accounts in Tier-0/1 Roles'
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'All 5 Tier-0/1 role holder(s) are cloud-only'
        }

        It 'does not count the account that runs directory sync as an administrator (#1446)' {
            $result = Invoke-PrivilegedGroupChecks -Mode Clean -SyncAccount @{ id = 'sync1'; last = [datetime]::UtcNow.AddHours(-1).ToString('o') }
            $check = $result | Where-Object Setting -EQ 'Synced Accounts in Tier-0/1 Roles'
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'All 5 Tier-0/1 role holder(s) are cloud-only'
            ($result | Where-Object Setting -EQ 'Directory Sync Accounts No Longer Used').Status | Should -Be 'Pass'
        }

        It 'is <Expected> for a sync account that <Case> (#1446)' -ForEach @(
            @{ Case = 'is enabled and has not signed in for a year'; Account = @{ id = 'sync1'; last = [datetime]::UtcNow.AddDays(-365).ToString('o') }; Expected = 'Warning'; Says = 'sync1@contoso.onmicrosoft.com \(enabled, last sign-in' }
            @{ Case = 'is disabled'; Account = @{ id = 'sync1'; enabled = $false; last = [datetime]::UtcNow.AddDays(-365).ToString('o') }; Expected = 'Pass'; Says = 'disabled' }
            @{ Case = 'has no readable sign-in date'; Account = @{ id = 'sync1' }; Expected = 'Unknown'; Says = 'not available' }
        ) {
            $check = (Invoke-PrivilegedGroupChecks -Mode Clean -SyncAccount $Account) | Where-Object Setting -EQ 'Directory Sync Accounts No Longer Used'
            $check.CheckId | Should -BeLike 'ENTRA-HYBRID-002*'
            $check.Status | Should -Be $Expected
            $check.CurrentValue | Should -Match $Says
        }

        It 'says nothing about sync accounts in a tenant without one' {
            $script:clean | Where-Object Setting -EQ 'Directory Sync Accounts No Longer Used' | Should -BeNullOrEmpty
        }

        It 'registers an evidence gap when a role cannot be read' {
            $gaps = @($script:deniedGaps['ENTRA-HYBRID-002'])
            $gaps.Count | Should -Be 1
            $gaps[0].Reason | Should -Match 'Forbidden'
        }
    }

    Context 'ENTRA-PIM-001 permanent Global Administrators (#1437)' {
        It 'is <Expected> for an eligible admin whose role is <Case>' -ForEach @(
            @{ Case = 'activated now'; Instance = @{ assignmentType = 'Activated'; endDateTime = '2026-12-28T18:00:00Z' }; Expected = 'Pass' }
            @{ Case = 'also assigned permanently'; Instance = @{ assignmentType = 'Assigned'; endDateTime = $null }; Expected = 'Fail' }
            @{ Case = 'also assigned until a date'; Instance = @{ assignmentType = 'Assigned'; endDateTime = '2027-01-31T00:00:00Z' }; Expected = 'Pass' }
        ) {
            $row = @{ principalId = 'u1'; roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; directoryScopeId = '/' } + $Instance
            $check = (Invoke-PrivilegedGroupChecks -Mode Clean -GaInstance $row) | Where-Object Setting -EQ 'PIM Manages Privileged Roles'
            $check.Status | Should -Be $Expected
            if ($Expected -eq 'Fail') { $check.CurrentValue | Should -Be '1 permanent GA assignment(s): admin1@contoso.com' }
        }
    }

    Context 'ENTRA-BREAKGLASS-002 emergency access monitoring' {
        It 'names the emergency access account and its last sign-in for review' {
            $check = $script:risky | Where-Object Setting -EQ 'Emergency Access Sign-In Monitoring'
            $check.Status | Should -Be 'Review'
            $check.CheckId | Should -BeLike 'ENTRA-BREAKGLASS-002*'
            $check.CurrentValue | Should -Match 'BreakGlass 01 \(last sign-in 2026-11-02\)'
        }

        It 'keeps an empty sign-in read quiet so the Entra collector is not marked incomplete' {
            $check = $script:noSignIn | Where-Object Setting -EQ 'Emergency Access Sign-In Monitoring'
            $check.Status | Should -Be 'Review'
            $check.CurrentValue | Should -Match 'BreakGlass 01 \(last sign-in unknown\)'
            @($script:noSignInWarnings | Where-Object { $_.Message -match 'null response' }).Count | Should -Be 0
        }
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
        Remove-Item Function:\Get-MgContext -ErrorAction SilentlyContinue
    }
}

Describe 'EntraAdminRoleChecks - single role member and role-assignable groups (#1072, #1073)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        function global:Get-MgContext {
            return @{ TenantId = '00000000-0000-0000-0000-000000000001' }
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"

        # Runs the collector against one Global Administrator role member and returns
        # the settings it recorded. Graph returns hashtables, and a single member is the
        # case that PowerShell unrolls (#1072), so the fixtures keep exactly one.
        function Invoke-AdminRoleChecks {
            param([hashtable[]]$RoleMember, [hashtable[]]$GroupUsers = @(), [hashtable]$Registration = @{}, [string]$RegistrationError, [hashtable[]]$RoleAssignment = @(), [string]$RoleAssignmentError)
            $script:fxRoleAssignment = $RoleAssignment
            $script:fxRoleAssignmentError = $RoleAssignmentError
            $script:fxRegistrationError = $RegistrationError
            $script:fxMember = $RoleMember
            $script:fxGroupUsers = $GroupUsers
            $script:fxRegistration = $Registration

            Mock Invoke-MgGraphRequest {
                param($Method, $Uri, $Headers, $ErrorAction)
                switch -Wildcard ($Uri) {
                    '*/directoryRoles?*Global Administrator*' {
                        return @{ value = @(@{ id = 'ga-role-id'; displayName = 'Global Administrator' }) }
                    }
                    '*/directoryRoles/ga-role-id/members' { return @{ value = @($script:fxMember) } }
                    '*/directoryRoles/roleTemplateId=62e90394*/members*' { return @{ value = @($script:fxMember) } }
                    '*/directory/roleAssignments?*expand=principal*' {
                        if ($script:fxRoleAssignmentError) { throw $script:fxRoleAssignmentError }
                        return @{ value = @($script:fxRoleAssignment) }
                    }
                    "*/directoryRoles(roleTemplateId='62e90394*')/members" { return @{ value = @($script:fxMember) } }
                    '*/groups/partner/*' {
                        $exception = [System.Exception]::new('Response status code does not indicate success: NotFound (Not Found).')
                        $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 404
                        throw $exception
                    }
                    '*/groups/*/transitiveMembers/microsoft.graph.user*' { return @{ value = @($script:fxGroupUsers) } }
                    '*/beta/reports/authenticationMethods/userRegistrationDetails*' {
                        if ($Uri -match '\?') { throw 'Response status code does not indicate success: BadRequest (Bad Request).' }
                        if ($script:fxRegistrationError) { throw $script:fxRegistrationError }
                        $id = ($Uri -split '/')[-1]
                        if ($script:fxRegistration.ContainsKey($id)) { return $script:fxRegistration[$id] }
                        throw 'Response status code does not indicate success: NotFound (Not Found).'
                    }
                    default { return @{ value = @() } }
                }
            }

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
            $authPolicy = @{ restrictNonAdminUsers = $true }
            . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1"
            , $settings
        }

        $phishResistant = @{ isMfaRegistered = $true; methodsRegistered = @('fido2') }
    }

    Context 'one user holds the role directly' {
        BeforeAll {
            $user = @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
            $reg = $phishResistant.Clone(); $reg['id'] = 'u1'; $reg['userDisplayName'] = 'Admin One'
            $settings = Invoke-AdminRoleChecks -RoleMember $user -Registration @{ u1 = $reg }
        }

        It 'counts one Global Administrator, not the number of keys on the member' {
            ($settings | Where-Object Setting -EQ 'Global Administrator Count').CurrentValue | Should -Be '1'
        }

        It 'reports one cloud-only Global Administrator' {
            ($settings | Where-Object Setting -EQ 'Cloud-Only Global Admins').CurrentValue | Should -Be 'All 1 GA accounts are cloud-only'
        }

        It 'passes ENTRA-ADMIN-004 when the one admin has phishing-resistant MFA' {
            $check = $settings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'All 1 admin(s) have phishing-resistant MFA'
        }
    }

    Context 'one of the admins is a single break-glass account' {
        BeforeAll {
            $group = @{ id = 'g1'; displayName = 'GA Group'; '@odata.type' = '#microsoft.graph.group' }
            $groupUsers = @(
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false }
                @{ id = 'bg1'; displayName = 'BreakGlass1'; userPrincipalName = 'breakglass1@contoso.com'; onPremisesSyncEnabled = $false }
            )
            $script:bgSettings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $groupUsers
        }

        It 'excludes one break-glass account, not the number of keys on it' {
            ($script:bgSettings | Where-Object Setting -EQ 'Global Administrator Count').CurrentValue | Should -Be '1 (excluding 1 break-glass)'
        }
    }

    Context 'a partner group from another tenant holds the role too (#1290)' {
        BeforeAll {
            $members = @(
                @{ id = 'partner'; displayName = 'Partner access'; '@odata.type' = '#microsoft.graph.group' }
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
                @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
            )
            $registration = @{}
            foreach ($id in 'u1', 'u2') { $registration[$id] = $phishResistant.Clone(); $registration[$id]['id'] = $id }
            $output = @(Invoke-AdminRoleChecks -RoleMember $members -Registration $registration 3>&1)
            $script:partnerWarnings = @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $script:partnerSettings = @($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] } | ForEach-Object { $_ })
        }

        It 'reports no collection problem for the partner group' {
            @($script:partnerWarnings.Message | Where-Object { $_ -match 'groups/|admin|role holders' }) | Should -BeNullOrEmpty
        }

        It 'does not confirm the Global Administrator count, and says why' {
            $check = $script:partnerSettings | Where-Object Setting -EQ 'Global Administrator Count'
            $check.Status | Should -Be 'Review'
            $check.CurrentValue | Should -Match '^2; not checked: 1 partner group'
        }

        It 'checks the accounts in this tenant for on-premises sync' {
            $check = $script:partnerSettings | Where-Object Setting -EQ 'Cloud-Only Global Admins'
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Match '^All 2 GA accounts are cloud-only; not checked: 1 partner group'
        }

        It 'does not pass admin MFA for people it cannot see' {
            $check = $script:partnerSettings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Review'
            $check.CurrentValue | Should -Match '^All 2 admin\(s\) in this tenant have phishing-resistant MFA; not checked: 1 partner group'
            $check.Remediation | Should -Match 'partner'
        }

        It 'evaluates Tier-0/1 role holders and leaves the partner group out of the group checks' {
            $hybrid = $script:partnerSettings | Where-Object Setting -EQ 'Synced Accounts in Tier-0/1 Roles'
            $hybrid.Status | Should -Be 'Pass'
            $hybrid.CurrentValue | Should -Match '^All 2 Tier-0/1 role holder\(s\) are cloud-only; not checked: 1 partner group'
            ($script:partnerSettings | Where-Object Setting -EQ 'Sensitive Groups Are Role-Assignable').CurrentValue |
                Should -Be 'No groups hold Tier-0/1 roles or are excluded from Conditional Access'
        }
    }

    Context 'only the role assignments show the partner group (#1405)' {
        BeforeAll {
            $members = @(
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
                @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; onPremisesSyncEnabled = $false; '@odata.type' = '#microsoft.graph.user' }
            )
            $registration = @{}
            foreach ($id in 'u1', 'u2') { $registration[$id] = $phishResistant.Clone(); $registration[$id]['id'] = $id }
            $assignment = @{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = 'partner'; principalOrganizationId = '00000000-0000-0000-0000-000000000099' }
            $output = @(Invoke-AdminRoleChecks -RoleMember $members -Registration $registration -RoleAssignment $assignment 3>&1)
            $script:hiddenPartner = @($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] } | ForEach-Object { $_ })
        }

        It 'does not pass <Setting>, and names the partner group' -ForEach @(
            @{ Setting = 'Global Administrator Count' }
            @{ Setting = 'Admin MFA Method Strength' }
        ) {
            $check = $script:hiddenPartner | Where-Object Setting -EQ $Setting
            $check.Status | Should -Be 'Review'
            $check.CurrentValue | Should -Match 'not checked: 1 partner group'
        }

        It 'says on <Setting> that the partner group is not covered' -ForEach @(
            @{ Setting = 'Cloud-Only Global Admins' }
            @{ Setting = 'Synced Accounts in Tier-0/1 Roles' }
        ) {
            ($script:hiddenPartner | Where-Object Setting -EQ $Setting).CurrentValue | Should -Match 'not checked: 1 partner group'
        }

        It 'counts the partner group as standing access to Global Administrator' {
            $check = $script:hiddenPartner | Where-Object { $_.CheckId -like 'ENTRA-PIM-001*' }
            $check.CurrentValue | Should -Match '^3 '
        }
    }

    Context 'the role assignments cannot be read (#1405)' {
        BeforeAll {
            $members = @(
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
                @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; '@odata.type' = '#microsoft.graph.user' }
            )
            Mock Register-EvidenceGap { }
            $null = Invoke-AdminRoleChecks -RoleMember $members -RoleAssignmentError '403 (Forbidden)' 3>&1
        }

        It 'records that a pass could miss a partner group' {
            Should -Invoke Register-EvidenceGap -Times 1 -Scope Context -ParameterFilter {
                $Source -eq 'Partner groups that hold directory roles' -and 'ENTRA-ADMIN-001' -in $CheckId -and $Status -eq 'Pass'
            }
        }
    }

    Context 'the role is held through one role-assignable group' {
        BeforeAll {
            $group = @{ id = 'g1'; displayName = 'GA Group'; '@odata.type' = '#microsoft.graph.group'; onPremisesSyncEnabled = $null }
            $groupUsers = @(
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false }
                @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; onPremisesSyncEnabled = $true }
            )
            $reg1 = $phishResistant.Clone(); $reg1['id'] = 'u1'; $reg1['userDisplayName'] = 'Admin One'
            $script:groupSettings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $groupUsers -Registration @{ u1 = $reg1 }

            $reg2 = @{ id = 'u2'; userDisplayName = 'Admin Two'; isMfaRegistered = $false; methodsRegistered = @() }
            $script:noMfaSettings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $groupUsers -Registration @{ u1 = $reg1; u2 = $reg2 }
        }

        It 'counts the group members as Global Administrators' {
            ($script:groupSettings | Where-Object Setting -EQ 'Global Administrator Count').CurrentValue | Should -Be '2'
        }

        It 'checks the group members for on-premises sync' {
            ($script:groupSettings | Where-Object Setting -EQ 'Cloud-Only Global Admins').CurrentValue | Should -Be '1 synced: Admin Two'
        }

        It 'does not pass ENTRA-ADMIN-004 when a member is missing from the registration report' {
            $check = $script:groupSettings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Review'
            $check.CurrentValue | Should -Match '1 of 2 admin\(s\) evaluated'
            $check.CurrentValue | Should -Match 'Admin Two'
        }

        It 'reports ENTRA-ADMIN-004 as Unknown, rather than passing or vanishing, when the registration lookup fails' {
            $settings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $groupUsers -Registration @{} `
                -RegistrationError 'Response status code does not indicate success: Forbidden (Forbidden).' 3>$null
            $settings | Where-Object Setting -EQ 'Admin MFA Method Strength' | Should -BeNullOrEmpty
            # Export backfills the gap (#1049): one Unknown row naming the source.
            $gapRows = @(Complete-EvidenceGap | Where-Object { $_.CheckId -like 'ENTRA-ADMIN-004*' })
            $gapRows.Count | Should -Be 1
            $gapRows[0].Status | Should -Be 'Unknown'
            $gapRows[0].Limitations | Should -Match 'Forbidden'
        }

        It 'reports ENTRA-ADMIN-004 as Unknown when the Global Administrator role returns no one' {
            $empty = @{ id = 'g0'; displayName = 'Empty Group'; '@odata.type' = '#microsoft.graph.group' }
            $settings = Invoke-AdminRoleChecks -RoleMember $empty -GroupUsers @() -Registration @{} 3>$null
            $settings | Where-Object { $_.Setting -eq 'Admin MFA Method Strength' -and $_.Status -eq 'Pass' } | Should -BeNullOrEmpty
            $gapRows = @(Complete-EvidenceGap | Where-Object { $_.CheckId -like 'ENTRA-ADMIN-004*' })
            $gapRows.Count | Should -Be 1
            $gapRows[0].Status | Should -Be 'Unknown'
        }

        It 'fails ENTRA-ADMIN-004 when an admin is registered but not MFA capable' {
            $blocked = @{ id = 'u2'; userDisplayName = 'Admin Two'; isMfaRegistered = $true; isMfaCapable = $false; methodsRegistered = @('mobilePhone') }
            $settings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $groupUsers -Registration @{ u1 = $reg1; u2 = $blocked }
            $check = $settings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Match '1 admin\(s\) without MFA: Admin Two'
        }

        It 'leaves a disabled admin without MFA out of ENTRA-ADMIN-004' {
            $disabledUsers = @(
                @{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; onPremisesSyncEnabled = $false; accountEnabled = $true }
                @{ id = 'u2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; onPremisesSyncEnabled = $false; accountEnabled = $false }
            )
            $reg2 = @{ id = 'u2'; userDisplayName = 'Admin Two'; isMfaRegistered = $false; methodsRegistered = @() }
            $settings = Invoke-AdminRoleChecks -RoleMember $group -GroupUsers $disabledUsers -Registration @{ u1 = $reg1; u2 = $reg2 }
            $check = $settings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Pass'
            $check.CurrentValue | Should -Be 'All 1 admin(s) have phishing-resistant MFA; 1 disabled admin(s) not evaluated'
        }

        It 'fails ENTRA-ADMIN-004 when a group member has no MFA' {
            $check = $script:noMfaSettings | Where-Object Setting -EQ 'Admin MFA Method Strength'
            $check.Status | Should -Be 'Fail'
            $check.CurrentValue | Should -Match 'Admin Two'
        }
    }
}

Describe 'Test-GraphNotFoundError' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        function Get-ErrorRecord([string]$Message) { try { throw $Message } catch { $_ } }
    }

    It 'recognises <Message> as not found: <Expected>' -ForEach @(
        @{ Message = 'Response status code does not indicate success: NotFound (Not Found).'; Expected = $true }
        @{ Message = '[Request_ResourceNotFound] : Resource does not exist'; Expected = $true }
        @{ Message = 'Response status code does not indicate success: BadRequest (Bad Request).'; Expected = $false }
        @{ Message = 'Response status code does not indicate success: Forbidden (Forbidden).'; Expected = $false }
    ) {
        Test-GraphNotFoundError -ErrorRecord (Get-ErrorRecord $Message) | Should -Be $Expected
    }
}

Describe 'Expand-RoleMemberUsers (#1073)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/groups/g1/*') { return @{ value = @(@{ id = 'u1'; displayName = 'Direct and via group' }, @{ id = 'u3'; displayName = 'Via group' }) } }
            return @{ value = @() }
        }
    }

    It 'replaces groups with their users, keeps other principals and returns each user once' {
        $members = @(
            @{ id = 'u1'; displayName = 'Direct and via group'; '@odata.type' = '#microsoft.graph.user' }
            @{ id = 'g1'; displayName = 'GA Group'; '@odata.type' = '#microsoft.graph.group' }
            @{ id = 'sp1'; displayName = 'Automation'; '@odata.type' = '#microsoft.graph.servicePrincipal' }
        )
        $result = @(Expand-RoleMemberUsers -Members $members)
        @($result | ForEach-Object { $_['id'] }) | Should -Be @('u1', 'u3', 'sp1')
        $result[1]['@odata.type'] | Should -Be '#microsoft.graph.user'
    }

    Context 'a group from another tenant (#1290)' {
        BeforeAll {
            Mock Invoke-MgGraphRequest {
                $exception = [System.Exception]::new('Response status code does not indicate success: NotFound (Not Found).')
                $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 404
                throw $exception
            } -ParameterFilter { $Uri -like '*/groups/partner/*' }
            $script:partnerMembers = @(
                @{ id = 'partner'; displayName = 'Partner access'; '@odata.type' = '#microsoft.graph.group' }
                @{ id = 'g1'; displayName = 'GA Group'; '@odata.type' = '#microsoft.graph.group' }
            )
        }
        It 'is returned through -ExternalGroup, without a warning, and the other groups are still read' {
            $external = [System.Collections.Generic.List[object]]::new()
            $output = @(Expand-RoleMemberUsers -Members $partnerMembers -ExternalGroup $external 3>&1)
            @($output | ForEach-Object { $_['id'] }) | Should -Be @('u1', 'u3')
            $external.Count | Should -Be 1
            $external[0]['displayName'] | Should -Be 'Partner access'
        }
        It 'still throws for a caller that does not handle such groups' {
            { Expand-RoleMemberUsers -Members $partnerMembers 3>$null } | Should -Throw
        }
        It 'does not treat another error as an external group' {
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: Forbidden (Forbidden).' } -ParameterFilter { $Uri -like '*/groups/partner/*' }
            $external = [System.Collections.Generic.List[object]]::new()
            { Expand-RoleMemberUsers -Members $partnerMembers -ExternalGroup $external 3>$null } | Should -Throw
            $external.Count | Should -Be 0
        }
    }

    It 'returns an empty array for no members' {
        @(Expand-RoleMemberUsers -Members @()).Count | Should -Be 0
    }
}

# #1050: the admin license check reads service plans from the tenant SKU catalogue,
# so Business and other SKUs with mailbox/Teams/Office plans are found.
Describe 'EntraAdminRoleChecks - admin license footprint by service plan (#1050)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function global:Get-MgContext { return @{ TenantId = 'test-tenant-id' } }
        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraHelpers.ps1"

        $script:bizPremium = 'cbdc14ab-d96c-4c30-b9f4-6ada7cdc1d46'
        $script:entraP2 = '84a661c4-e949-4bd2-a560-ed7766fcaf2b'
        $script:exoPlan = '9aaf7827-d63c-4b61-89c3-182f06f82e5c'
        $script:skuCatalogue = @(
            @{ skuId = $script:bizPremium; skuPartNumber = 'SPB'; capabilityStatus = 'Enabled'; servicePlans = @(
                @{ servicePlanId = $script:exoPlan; servicePlanName = 'EXCHANGE_S_STANDARD'; provisioningStatus = 'Success' }
                @{ servicePlanId = '41781fb2-bc02-4b7c-bd55-b576c07bb09d'; servicePlanName = 'AAD_PREMIUM'; provisioningStatus = 'Success' }
            ) }
            @{ skuId = $script:entraP2; skuPartNumber = 'AAD_PREMIUM_P2'; capabilityStatus = 'Enabled'; servicePlans = @(
                @{ servicePlanId = 'eec0eb4f-6444-4f95-aba0-50c24d67f998'; servicePlanName = 'AAD_PREMIUM_P2'; provisioningStatus = 'Success' }
            ) }
        )

        function Invoke-LicenseCheck {
            param([object[]]$Licenses)
            $script:fxLicenses = $Licenses
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/subscribedSkus*') { return @{ value = $script:skuCatalogue } }
                if ($Uri -like '*/directoryRoles/roleTemplateId=62e90394*/members*') {
                    return @{ value = @(@{ id = 'u1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; '@odata.type' = '#microsoft.graph.user'; assignedLicenses = $script:fxLicenses }) }
                }
                return @{ value = @() }
            }
            $ctx = Initialize-SecurityConfig
            $authPolicy = @{ restrictNonAdminUsers = $true }
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraAdminRoleChecks.ps1" 3>$null
            @($ctx.Settings) + @(Complete-EvidenceGap) | Where-Object { $_.CheckId -like 'ENTRA-CLOUDADMIN-002*' }
        }
    }

    It 'flags a Business Premium license that carries a mailbox' {
        $row = Invoke-LicenseCheck -Licenses @(@{ skuId = $script:bizPremium; disabledPlans = @() })
        $row.Status | Should -Be 'Warning'
    }

    It 'passes when the mailbox plan is disabled on the assignment' {
        $row = Invoke-LicenseCheck -Licenses @(@{ skuId = $script:bizPremium; disabledPlans = @($script:exoPlan) })
        $row.Status | Should -Be 'Pass'
    }

    It 'passes an Entra ID P2-only admin' {
        (Invoke-LicenseCheck -Licenses @(@{ skuId = $script:entraP2; disabledPlans = @() })).Status | Should -Be 'Pass'
    }

    It 'reports Unknown when an assigned SKU is not in the catalogue' {
        $row = Invoke-LicenseCheck -Licenses @(@{ skuId = '00000000-0000-0000-0000-00000000abcd'; disabledPlans = @() })
        $row.Status | Should -Be 'Unknown'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
