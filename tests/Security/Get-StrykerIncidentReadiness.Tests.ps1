BeforeDiscovery {
    # Nothing needed at discovery time
}

Describe 'Get-StrykerIncidentReadiness' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"

        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # Stub Mg cmdlets so Pester's Mock can find them even when
        # Microsoft.Graph isn't imported (local runs); CI has them anyway.
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }

        Mock Import-Module { }

        # Mock Graph calls for admin role checks
        Mock Get-MgDirectoryRole {
            return @(
                [PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' }
            )
        }
        Mock Get-MgDirectoryRoleMemberAsUser {
            return @(
                [PSCustomObject]@{
                    Id                = 'user-1'
                    DisplayName       = 'Admin One'
                    UserPrincipalName = 'admin1@contoso.com'
                    SignInActivity    = @{
                        LastSignInDateTime                = (Get-Date).AddDays(-10)
                        LastNonInteractiveSignInDateTime   = (Get-Date).AddDays(-5)
                    }
                    OnPremisesSyncEnabled = $false
                }
            )
        }

        # Mock Intune checks
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/conditionalAccess/policies*') {
                return @{ value = @(@{
                    id = 'policy-1'; displayName = 'Require MFA for admins'; state = 'enabled'
                    conditions = @{ users = @{ includeRoles = @('62e90394-69f5-4237-9190-012177145e10'); excludeUsers = @() } }
                    grantControls = @{ operator = 'OR'; builtInControls = @('mfa') }
                }) }
            }
            @{ value = @() }
        }

        # Mock service principal check
        Mock Get-MgServicePrincipal { return @() }

        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'Should produce a non-empty settings list' {
        $settings.Count | Should -BeGreaterThan 0
    }

    It 'Should have required properties on all settings' {
        foreach ($s in $settings) {
            $s.PSObject.Properties.Name | Should -Contain 'Category'
            $s.PSObject.Properties.Name | Should -Contain 'Setting'
            $s.PSObject.Properties.Name | Should -Contain 'Status'
        }
    }

    It 'Should include Stale Admin Detection category' {
        $categories = $settings | Select-Object -ExpandProperty Category -Unique
        $categories | Should -Contain 'Stale Admin Detection'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}

# Issue #891: dedicated tests for ENTRA-BREAKGLASS-001 threshold logic.
# After #888 consolidation, the threshold became:
#   0 detected            -> Fail
#   1 detected            -> Warning (single point of failure)
#   2+ high confidence    -> Pass (name match)
#   2+ medium confidence  -> Warning (CA-exclusion-only)
# Each scenario re-mocks Get-MgDirectoryRoleMemberAsUser + (sometimes) the
# CA policy excludes, then dot-sources the collector and inspects the
# emitted ENTRA-BREAKGLASS-001 setting.

Describe 'ENTRA-BREAKGLASS-001 threshold (0 break-glass)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # Stub Mg cmdlets so Pester's Mock can find them even when
        # Microsoft.Graph isn't imported (local runs); CI has them anyway.
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgDirectoryRole {
            @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' })
        }
        Mock Get-MgDirectoryRoleMemberAsUser {
            @(
                [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Daren Maranya';   UserPrincipalName = 'daren@contoso.com'; SignInActivity = @{ LastSignInDateTime = (Get-Date).AddDays(-1); LastNonInteractiveSignInDateTime = (Get-Date).AddDays(-1) }; OnPremisesSyncEnabled = $false }
                [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Admin Account';    UserPrincipalName = 'admin@contoso.com'; SignInActivity = @{ LastSignInDateTime = (Get-Date).AddDays(-1); LastNonInteractiveSignInDateTime = (Get-Date).AddDays(-1) }; OnPremisesSyncEnabled = $false }
            )
        }
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        Mock Get-MgServicePrincipal { @() }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'is Fail when no break-glass-named admin exists' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg | Should -Not -BeNullOrEmpty
        $bg.Status | Should -Be 'Fail'
        $bg.CurrentValue | Should -Match 'No break-glass account detected'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'ENTRA-BREAKGLASS-001 threshold (1 break-glass — single point of failure)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # Stub Mg cmdlets so Pester's Mock can find them even when
        # Microsoft.Graph isn't imported (local runs); CI has them anyway.
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgDirectoryRole {
            @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' })
        }
        Mock Get-MgDirectoryRoleMemberAsUser {
            @(
                [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Daren Maranya'; UserPrincipalName = 'daren@contoso.com'; SignInActivity = @{ LastSignInDateTime = (Get-Date).AddDays(-1); LastNonInteractiveSignInDateTime = (Get-Date).AddDays(-1) }; OnPremisesSyncEnabled = $false }
                [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Break Glass Admin'; UserPrincipalName = 'bgadmin@contoso.com'; SignInActivity = @{ LastSignInDateTime = $null; LastNonInteractiveSignInDateTime = $null }; OnPremisesSyncEnabled = $false }
            )
        }
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        Mock Get-MgServicePrincipal { @() }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'is Warning with single-point-of-failure messaging when only 1 break-glass is detected' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg | Should -Not -BeNullOrEmpty
        $bg.Status | Should -Be 'Warning'
        $bg.CurrentValue | Should -Match 'single point of failure'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'ENTRA-BREAKGLASS-001 threshold (2+ high-confidence name match)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # Stub Mg cmdlets so Pester's Mock can find them even when
        # Microsoft.Graph isn't imported (local runs); CI has them anyway.
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgDirectoryRole {
            @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' })
        }
        Mock Get-MgDirectoryRoleMemberAsUser {
            @(
                [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Break Glass Admin 1'; UserPrincipalName = 'bgadmin1@contoso.onmicrosoft.com'; SignInActivity = @{ LastSignInDateTime = $null; LastNonInteractiveSignInDateTime = $null }; OnPremisesSyncEnabled = $false }
                [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Emergency Access 02';  UserPrincipalName = 'bgadmin2@contoso.onmicrosoft.com'; SignInActivity = @{ LastSignInDateTime = $null; LastNonInteractiveSignInDateTime = $null }; OnPremisesSyncEnabled = $false }
            )
        }
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        Mock Get-MgServicePrincipal { @() }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'is Pass when 2+ name-matched break-glass accounts are detected' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg | Should -Not -BeNullOrEmpty
        $bg.Status | Should -Be 'Pass'
        $bg.CurrentValue | Should -Match 'confidence: High'
        $bg.CurrentValue | Should -Match 'bgadmin1@contoso.onmicrosoft.com'
        $bg.CurrentValue | Should -Match 'bgadmin2@contoso.onmicrosoft.com'
    }

    It 'recommends at least 2 enabled break-glass accounts (post-#888)' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg.RecommendedValue | Should -Match '^At least 2'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'ENTRA-BREAKGLASS-001 threshold (2+ medium-confidence accounts without a matching name)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        # Stub Mg cmdlets so Pester's Mock can find them even when
        # Microsoft.Graph isn't imported (local runs); CI has them anyway.
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgDirectoryRole {
            @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' })
        }
        # 2 GAs with non-break-glass-looking names, so the name match fails. Both
        # are excluded from the only policy, unlicensed, without a mailbox and unused.
        Mock Get-MgDirectoryRoleMemberAsUser {
            @(
                [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Service Account A'; UserPrincipalName = 'svc-a@contoso.onmicrosoft.com' }
                [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Service Account B'; UserPrincipalName = 'svc-b@contoso.onmicrosoft.com' }
            )
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/conditionalAccess/policies*') {
                return @{ value = @(@{
                    id = 'policy-1'; displayName = 'Require MFA for all'; state = 'enabled'
                    conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = @('user-1', 'user-2') } }
                    grantControls = @{ operator = 'OR'; builtInControls = @('mfa') }
                }) }
            }
            if ($Uri -like '*/v1.0/users?*assignedLicenses*') {
                return @{ value = @(
                    @{ id = 'user-1'; displayName = 'Service Account A'; assignedLicenses = @(); mail = $null; signInActivity = $null }
                    @{ id = 'user-2'; displayName = 'Service Account B'; assignedLicenses = @(); mail = $null; signInActivity = $null }
                ) }
            }
            @{ value = @() }
        }
        Mock Get-MgServicePrincipal { @() }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'is Warning when 2+ accounts are detected by several signals but not by name' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg | Should -Not -BeNullOrEmpty
        $bg.Status | Should -Be 'Warning'
        $bg.CurrentValue | Should -Match 'confidence: Medium'
        $bg.CurrentValue | Should -Match 'excluded from 1 of 1 Conditional Access policies, no licence, no mailbox'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

# Issue #1048: a role or sign-in lookup that fails must not produce a Pass
# built on the admins that happened to be readable.
Describe 'Critical exposure admin checks when lookups fail (#1048)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        $script:policyResponse = @{ value = @(@{ id = 'policy-1'; displayName = 'Require MFA'; state = 'enabled'; conditions = @{ users = @{ excludeUsers = @(); excludeGroups = @() } } }) }
        Mock Get-MgServicePrincipal { @() }

        $script:adminChecks = 'ENTRA-STALEADMIN-001', 'ENTRA-SYNCADMIN-001', 'CA-EXCLUSION-001', 'ENTRA-ROLEGROUP-001'
        function Get-AdminCheckRow {
            param([object[]]$Settings, [string]$CheckId)
            @($Settings | Where-Object { $_.CheckId -like "$CheckId*" }) | Select-Object -First 1
        }
    }

    Context 'every role lookup is denied' {
        BeforeAll {
            Mock Get-MgDirectoryRole { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
            Mock Get-MgDirectoryRoleMemberAsUser { throw 'should not be reached' }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/conditionalAccess/policies*') { return $script:policyResponse }
                throw 'Response status code does not indicate success: Forbidden (Forbidden).'
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
            $script:deniedSettings = $settings
        }

        It '<_> reports Unknown, not Pass' -ForEach @('ENTRA-STALEADMIN-001', 'ENTRA-SYNCADMIN-001', 'CA-EXCLUSION-001', 'ENTRA-ROLEGROUP-001') {
            $row = Get-AdminCheckRow -Settings $script:deniedSettings -CheckId $_
            $row | Should -Not -BeNullOrEmpty
            $row.Status | Should -Be 'Unknown'
            $row.CurrentValue | Should -Match 'Not evaluated'
        }
    }

    Context 'one admin role cannot be read but the others can' {
        BeforeAll {
            Mock Get-MgDirectoryRole {
                param($Filter)
                if ($Filter -like '*194ae4cb*') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator' })
            }
            Mock Get-MgDirectoryRoleMemberAsUser {
                @([PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Admin One'; UserPrincipalName = 'admin1@contoso.com'; OnPremisesSyncEnabled = $false })
            }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/users?*signInActivity*') {
                    return @{ value = @(@{ id = 'user-1'; signInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-1).ToString('o') } }) }
                }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
            $script:partialSettings = $settings
        }

        It '<_> does not pass on a partial admin set' -ForEach @('ENTRA-STALEADMIN-001', 'ENTRA-SYNCADMIN-001', 'CA-EXCLUSION-001', 'ENTRA-ROLEGROUP-001') {
            $row = Get-AdminCheckRow -Settings $script:partialSettings -CheckId $_
            $row | Should -Not -BeNullOrEmpty
            $row.Status | Should -Not -Be 'Pass'
        }
    }

    Context 'someone tries to sign in to an admin account that nobody uses' {
        BeforeAll {
            Mock Get-MgDirectoryRole { @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator' }) }
            Mock Get-MgDirectoryRoleMemberAsUser {
                @(
                    [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Admin One'; UserPrincipalName = 'admin1@contoso.com'; OnPremisesSyncEnabled = $false }
                    [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Admin Two'; UserPrincipalName = 'admin2@contoso.com'; OnPremisesSyncEnabled = $false }
                )
            }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/users?*signInActivity*') {
                    $yesterday = [datetime]::UtcNow.AddDays(-1).ToString('o')
                    return @{ value = @(
                            @{ id = 'user-1'; signInActivity = @{ lastSignInDateTime = $yesterday; lastSuccessfulSignInDateTime = $null } }
                            @{ id = 'user-2'; signInActivity = @{ lastSignInDateTime = '2025-01-01T00:00:00Z'; lastSuccessfulSignInDateTime = $yesterday } }
                        ) }
                }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
            $script:attackedRow = Get-AdminCheckRow -Settings $settings -CheckId 'ENTRA-STALEADMIN-001'
        }

        It 'counts only the successful sign-in as use' {
            $script:attackedRow.Status | Should -Be 'Fail'
            $script:attackedRow.CurrentValue | Should -Match '^1 stale admin\(s\): Admin One \(admin1@contoso\.com\) - No successful sign-in since December 2023, attempts without success until \d{4}-\d\d-\d\d$'
        }
    }

    Context 'sign-in activity cannot be read for the admins' {
        BeforeAll {
            Mock Get-MgDirectoryRole { @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator' }) }
            Mock Get-MgDirectoryRoleMemberAsUser {
                @(
                    [PSCustomObject]@{ Id = 'user-1'; DisplayName = 'Admin One'; UserPrincipalName = 'admin1@contoso.com'; OnPremisesSyncEnabled = $false }
                    [PSCustomObject]@{ Id = 'user-2'; DisplayName = 'Admin Two'; UserPrincipalName = 'admin2@contoso.com'; OnPremisesSyncEnabled = $false }
                )
            }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/users?*signInActivity*') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
            $script:signInSettings = $settings
        }

        It 'does not report unread admins as never signed in' {
            $row = Get-AdminCheckRow -Settings $script:signInSettings -CheckId 'ENTRA-STALEADMIN-001'
            $row.Status | Should -Not -Be 'Fail'
            $row.Status | Should -Not -Be 'Pass'
            $row.CurrentValue | Should -Not -Match 'Never signed in'
        }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'ENTRA-BREAKGLASS-001 finds Emergency Access accounts outside direct assignments (#1243)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgDirectoryRole {
            @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator'; RoleTemplateId = '62e90394-69f5-4237-9190-012177145e10' })
        }
        # Only a named personal admin holds GA directly, and is excluded from CA
        Mock Get-MgDirectoryRoleMemberAsUser {
            @([PSCustomObject]@{ Id = 'user-personal'; DisplayName = 'Pat Admin'; UserPrincipalName = 'pat@contoso.onmicrosoft.com'; OnPremisesSyncEnabled = $false })
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/conditionalAccess/policies*') {
                return @{ value = @(@{ id = 'policy-1'; displayName = 'Require MFA'; state = 'enabled'; conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = @('user-personal') } } }) }
            }
            if ($Uri -like '*/directoryRoles/ga-role-id/members/microsoft.graph.group*') { return @{ value = @(@{ id = 'grp-ea' }) } }
            if ($Uri -like '*/groups/grp-ea/transitiveMembers/microsoft.graph.user*') {
                return @{ value = @(@{ id = 'user-ea1'; displayName = 'Emergency Access 01'; userPrincipalName = 'ea01@contoso.onmicrosoft.com' }) }
            }
            if ($Uri -like '*roleEligibilitySchedules*') {
                return @{ value = @(@{ principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'user-ea2'; displayName = 'Emergency Access 02'; userPrincipalName = 'ea02@contoso.onmicrosoft.com' } }) }
            }
            return @{ value = @() }
        }
        Mock Get-MgServicePrincipal { @() }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'detects the Emergency Access accounts by name, not the CA-excluded personal admin' {
        $bg = $settings | Where-Object { $_.CheckId -like 'ENTRA-BREAKGLASS-001*' -and $_.Setting -eq 'Break-glass emergency access account' } | Select-Object -First 1
        $bg.CurrentValue | Should -Match 'confidence: High'
        $bg.CurrentValue | Should -Match 'ea01@contoso.onmicrosoft.com'
        $bg.CurrentValue | Should -Match 'ea02@contoso.onmicrosoft.com'
        $bg.CurrentValue | Should -Not -Match 'pat@contoso.onmicrosoft.com'
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Critical exposure checks read the account, not the role member list (#1311, #1315)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgServicePrincipal { @() }
        Mock Get-MgDirectoryRole {
            param($Filter)
            if ($Filter -like '*62e90394*') { @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator' }) }
        }
        # The SDK returns the property on every member but never fills it in
        Mock Get-MgDirectoryRoleMemberAsUser {
            @(
                [PSCustomObject]@{ Id = 'user-vendor'; DisplayName = 'Vendor Admin'; UserPrincipalName = 'vendor@contoso.com'; OnPremisesSyncEnabled = $null }
                [PSCustomObject]@{ Id = 'user-synced'; DisplayName = 'Synced Admin'; UserPrincipalName = 'synced@contoso.com'; OnPremisesSyncEnabled = $null }
            )
        }
        $script:accounts = @(
            @{ id = 'user-vendor'; displayName = 'Vendor Admin'; assignedLicenses = @(@{ skuId = 'sku' }); mail = 'vendor@contoso.com'; signInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-1).ToString('o') } }
            @{ id = 'user-synced'; displayName = 'Synced Admin'; onPremisesSyncEnabled = $true; assignedLicenses = @(@{ skuId = 'sku' }); mail = 'synced@contoso.com'; signInActivity = @{ lastSignInDateTime = (Get-Date).AddDays(-1).ToString('o') } }
        )
        $script:deviceCodeBlock = @{
            id = 'policy-1'; displayName = 'Block device code'; state = 'enabled'
            conditions = @{
                users = @{ includeUsers = @('All'); excludeUsers = @('user-vendor') }; applications = @{ includeApplications = @('All') }
                clientAppTypes = @('all'); authenticationFlows = @{ transferMethods = 'deviceCodeFlow' }
            }
            grantControls = @{ operator = 'OR'; builtInControls = @('block') }
        }
        $script:flowBlock = @{
            id = 'policy-2'; displayName = 'Block device code and transfer'; state = 'enabled'
            conditions = @{
                users = @{ includeUsers = @('All'); excludeUsers = @() }; applications = @{ includeApplications = @('All') }
                clientAppTypes = @('all'); authenticationFlows = @{ transferMethods = 'deviceCodeFlow,authenticationTransfer' }
            }
            grantControls = @{ operator = 'OR'; builtInControls = @('block') }
        }
        $script:mfaAll = @{
            id = 'policy-3'; displayName = 'Require MFA'; state = 'enabled'
            conditions = @{
                users = @{ includeUsers = @('All'); excludeUsers = @() }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all')
            }
            grantControls = @{ operator = 'OR'; builtInControls = @('mfa') }
        }
        $script:accountsReadable = $true
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/conditionalAccess/policies*') { return @{ value = $script:tenantPolicies } }
            if ($Uri -like '*/v1.0/users?*assignedLicenses*') {
                if (-not $script:accountsReadable) { throw 'Forbidden' }
                return @{ value = $script:accounts }
            }
            @{ value = @() }
        }
        function Get-Row { param([string]$CheckId) @($settings | Where-Object { $_.CheckId -like "$CheckId*" })[0] }
    }

    Context 'a second policy blocks the same flow without an exclusion' {
        BeforeAll {
            $script:tenantPolicies = @($script:deviceCodeBlock, $script:flowBlock, $script:mfaAll)
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'fails on the synced administrator' {
            $row = Get-Row -CheckId 'ENTRA-SYNCADMIN-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match '1 synced admin.*Synced Admin'
        }

        It 'does not call a daily-use vendor admin an emergency account' {
            $row = Get-Row -CheckId 'ENTRA-BREAKGLASS-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Be 'No break-glass account detected among Global Admins'
        }

        It 'passes the exclusion and names the policy that covers it' {
            $row = Get-Row -CheckId 'CA-EXCLUSION-001'
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Match "excluded from 'Block device code', covered by 'Block device code and transfer'"
        }
    }

    Context 'no other policy blocks the flow' {
        BeforeAll {
            $script:tenantPolicies = @($script:deviceCodeBlock, $script:mfaAll)
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'fails the exclusion' {
            $row = Get-Row -CheckId 'CA-EXCLUSION-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match "Vendor Admin.*excluded from 'Block device code'"
        }
    }

    # Issue #1438: most exclusions are set on a group or a role, not on a person.
    Context 'an administrator is left out through a nested group' {
        BeforeAll {
            $byGroup = @{} + $script:deviceCodeBlock
            $byGroup.conditions = @{} + $script:deviceCodeBlock.conditions
            $byGroup.conditions.users = @{ includeUsers = @('All'); excludeUsers = @(); excludeGroups = @('group-1') }
            $script:tenantPolicies = @($byGroup, $script:mfaAll)
            $script:groupReadable = $true
            Mock Invoke-MgGraphRequest { if (-not $script:groupReadable) { throw 'Forbidden' }; @{ value = @(@{ id = 'user-synced' }, @{ id = 'someone-else' }) } } -ParameterFilter { $Uri -like '*/groups/group-1/transitiveMembers*' }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'reports the exclusion and how it was made' {
            $row = Get-Row -CheckId 'CA-EXCLUSION-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match "^1 exclusion.*Synced Admin.*excluded from 'Block device code' through a group"
        }

        It 'does not pass when the group cannot be read' {
            $script:groupReadable = $false
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
            (Get-Row -CheckId 'CA-EXCLUSION-001').Status | Should -Be 'Unknown'
        }
    }

    Context 'an administrator is left out through a role' {
        BeforeAll {
            $byRole = @{} + $script:deviceCodeBlock
            $byRole.conditions = @{} + $script:deviceCodeBlock.conditions
            $byRole.conditions.users = @{ includeUsers = @('All'); excludeUsers = @(); excludeRoles = @('62e90394-69f5-4237-9190-012177145e10') }
            $script:tenantPolicies = @($byRole, $script:mfaAll)
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'reports every holder of the role' {
            $row = Get-Row -CheckId 'CA-EXCLUSION-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match '^2 exclusion.*through a role'
        }
    }

    Context 'Intune role assignments cannot be read' {
        BeforeAll {
            $script:tenantPolicies = @()
            Mock Invoke-MgGraphRequest { @{ value = @(@{ id = 'role-1'; displayName = 'Help Desk Operator'; isBuiltIn = $true }) } } -ParameterFilter { $Uri -like '*/deviceManagement/roleDefinitions' }
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: Forbidden (Forbidden).' } -ParameterFilter { $Uri -like '*/roleDefinitions/role-1/roleAssignments*' }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'reports Unknown instead of no assignments' {
            $row = Get-Row -CheckId 'INTUNE-RBAC-001'
            $row.Status | Should -Be 'Unknown'
        }
    }

    Context 'account properties cannot be read' {
        BeforeAll {
            $script:accountsReadable = $false
            $script:tenantPolicies = @()
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }
        AfterAll { $script:accountsReadable = $true }

        It 'reports the sync state as unknown instead of cloud-only' {
            (Get-Row -CheckId 'ENTRA-SYNCADMIN-001').Status | Should -Be 'Unknown'
        }
    }

    Context 'a synced administrator holds the role through a group' {
        BeforeAll {
            $script:tenantPolicies = @()
            Mock Get-MgDirectoryRoleMemberAsUser { @([PSCustomObject]@{ Id = 'user-vendor'; DisplayName = 'Vendor Admin'; UserPrincipalName = 'vendor@contoso.com' }) }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/members/microsoft.graph.group*') { return @{ value = @(@{ id = 'grp-admins' }, @{ id = 'grp-partner' }) } }
                if ($Uri -like '*/groups/grp-partner/*') { throw 'Response status code does not indicate success: NotFound (Not Found).' }
                if ($Uri -like '*/groups/grp-admins/*') { return @{ value = @(@{ id = 'user-synced'; displayName = 'Synced Admin'; userPrincipalName = 'synced@contoso.com' }) } }
                if ($Uri -like '*/v1.0/users?*assignedLicenses*') { return @{ value = $script:accounts } }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'fails on that administrator, and a partner group does not block the result' {
            $row = Get-Row -CheckId 'ENTRA-SYNCADMIN-001'
            $row.Status | Should -Be 'Fail'
            $row.CurrentValue | Should -Match 'Synced Admin'
        }
    }

    Context 'only the role assignments show a partner group (#1405)' {
        BeforeAll {
            function Get-MgContext { return @{ TenantId = '00000000-0000-0000-0000-000000000001'; AuthType = 'Delegated' } }
            $script:tenantPolicies = @()
            Mock Get-MgDirectoryRoleMemberAsUser { @([PSCustomObject]@{ Id = 'user-vendor'; DisplayName = 'Vendor Admin'; UserPrincipalName = 'vendor@contoso.com' }) }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/directory/roleAssignments*') {
                    return @{ value = @(@{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = 'grp-partner'; principalOrganizationId = 'other-tenant' }) }
                }
                if ($Uri -like '*/v1.0/users?*assignedLicenses*' -or $Uri -like '*signInActivity*') { return @{ value = $script:accounts } }
                @{ value = @() }
            }
            . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
        }

        It 'names the partner group on <CheckId>' -ForEach @(
            @{ CheckId = 'ENTRA-STALEADMIN-001' }
            @{ CheckId = 'ENTRA-SYNCADMIN-001' }
            @{ CheckId = 'ENTRA-ROLEGROUP-001' }
        ) {
            $row = Get-Row -CheckId $CheckId
            $row.Status | Should -Be 'Pass'
            $row.CurrentValue | Should -Match 'not checked: 1 partner group'
        }
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}

Describe 'Critical exposure checks name accounts in a fixed order (#1406)' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        function Get-MgContext { return @{ TenantId = 'test-tenant-id'; AuthType = 'Delegated' } }
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        function Get-MgDirectoryRole { param($Filter) }
        function Get-MgDirectoryRoleMemberAsUser { param($DirectoryRoleId, [switch]$All) }
        function Get-MgServicePrincipal { param($Filter, [switch]$All) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ErrorAction) }
        Mock Import-Module { }
        Mock Get-MgServicePrincipal { @() }
        Mock Get-MgDirectoryRole {
            param($Filter)
            if ($Filter -like '*62e90394*') { @([PSCustomObject]@{ Id = 'ga-role-id'; DisplayName = 'Global Administrator' }) }
        }
        # Random IDs, because the accounts are kept in a hashtable by ID.
        Mock Get-MgDirectoryRoleMemberAsUser {
            foreach ($name in 'eve', 'dan', 'cat', 'ben', 'ana') { [PSCustomObject]@{ Id = "id-$name"; DisplayName = $name; UserPrincipalName = "$name@contoso.com" } }
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($Uri -like '*/v1.0/users?*') {
                return @{ value = @(foreach ($name in 'cat', 'eve', 'ana', 'dan', 'ben') {
                            @{ id = "id-$name"; displayName = $name; onPremisesSyncEnabled = $true; assignedLicenses = @(); signInActivity = @{ lastSignInDateTime = '2025-01-01T00:00:00Z' } }
                        }) }
            }
            @{ value = @() }
        }
        . "$PSScriptRoot/../../src/M365-Assess/Security/Get-StrykerIncidentReadiness.ps1"
    }

    It 'sorts <Id>' -ForEach @(@{ Id = 'ENTRA-SYNCADMIN-001' }, @{ Id = 'ENTRA-STALEADMIN-001' }) {
        $value = @($settings | Where-Object { $_.CheckId -like "$Id*" })[0].CurrentValue
        @([regex]::Matches($value, '(\w+)@contoso') | ForEach-Object { $_.Groups[1].Value }) | Should -Be @('ana', 'ben', 'cat', 'dan', 'eve')
    }

    AfterAll { Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue }
}
