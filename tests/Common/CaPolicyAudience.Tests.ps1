Describe 'CaPolicyAudience' {
    BeforeAll {
        $src = "$PSScriptRoot/../../src/M365-Assess"
        . "$src/Common/Invoke-SafeGraphRequest.ps1"
        . "$src/Common/CaPolicyAudience.ps1"
        $script:adminRole = '62e90394-69f5-4237-9190-012177145e10'
        function New-Policy([hashtable]$Users) { @{ displayName = 'P'; state = 'enabled'; conditions = @{ users = $Users } } }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            switch -Wildcard ($Uri) {
                '/v1.0/users*' { return @{ value = @(
                    @{ id = 'admin1'; displayName = 'Admin One'; userPrincipalName = 'admin1@contoso.com'; userType = 'Member' }
                    @{ id = 'admin2'; displayName = 'Admin Two'; userPrincipalName = 'admin2@contoso.com'; userType = 'Member' }
                    @{ id = 'user1'; displayName = 'User One'; userPrincipalName = 'user1@contoso.com'; userType = 'Member' }
                    @{ id = 'user2'; displayName = 'User Two'; userPrincipalName = 'user2@contoso.com'; userType = 'Member' }
                    @{ id = 'guest1'; displayName = 'Guest'; userPrincipalName = 'g_fabrikam.com#EXT#@contoso.com'; userType = 'Guest' }
                    @{ id = 'health1'; displayName = 'HealthMailbox'; userPrincipalName = 'HealthMailbox0a1b2c3d4e5f@contoso.com'; userType = 'Member' }
                ) } }
                '*roleAssignments*' { return @{ value = @(
                    @{ roleDefinitionId = $script:adminRole; principalId = 'admin1'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                    @{ roleDefinitionId = $script:adminRole; principalId = 'gAdmins'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.group' } }
                    @{ roleDefinitionId = $script:adminRole; principalId = 'user2'; directoryScopeId = '/administrativeUnits/au1'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                ) } }
                '*groups/gAdmins/*' { return @{ value = @(@{ id = 'admin2' }) } }
                '*groups/gUsers/*' { return @{ value = @(@{ id = 'user1' }, @{ id = 'gone' }) } }
                '*groups/gDeleted/*' { throw 'Response status code does not indicate success: NotFound (Not Found).' }
                '*groups/gDenied/*' { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
            }
        }
        $script:directory = Get-CaAudienceDirectory
    }

    It 'lists role holders through groups and leaves out roles scoped to an administrative unit' {
        @($directory.RoleUsers[$adminRole] | Sort-Object) | Should -Be @('admin1', 'admin2')
    }

    It 'resolves <Name>' -ForEach @(
        @{ Name = 'all users';             Users = @{ includeUsers = @('All') };                                     Expected = 'admin1', 'admin2', 'guest1', 'health1', 'user1', 'user2' }
        @{ Name = 'a group';               Users = @{ includeGroups = @('gUsers') };                                 Expected = @('user1') }
        @{ Name = 'a role';                Users = @{ includeRoles = @('62e90394-69f5-4237-9190-012177145e10') };    Expected = 'admin1', 'admin2' }
        @{ Name = 'guests';                Users = @{ includeUsers = @('GuestsOrExternalUsers') };                   Expected = @('guest1') }
        @{ Name = 'nobody';                Users = @{ includeUsers = @('None') };                                    Expected = @() }
        @{ Name = 'a deleted group';       Users = @{ includeGroups = @('gDeleted') };                               Expected = @() }
        @{ Name = 'exclusions over inclusions'; Users = @{ includeUsers = @('All'); excludeGroups = @('gAdmins', 'gUsers'); excludeUsers = @('guest1') }; Expected = 'admin1', 'health1', 'user2' }
    ) {
        @(Get-CaPolicyAccountId -Policy (New-Policy $Users) -Directory $directory | Sort-Object) | Should -Be @($Expected)
    }

    It 'throws when a group can not be read, instead of counting it as empty' {
        { Get-CaPolicyAccountId -Policy (New-Policy @{ includeGroups = @('gDenied') }) -Directory $directory } | Should -Throw '*Forbidden*'
    }

    It 'counts enabled members only and names the administrators a policy misses' {
        $coverage = Get-CaPolicyCoverage -Policy (New-Policy @{ includeUsers = @('admin1'); includeGroups = @('gUsers') }) -Directory $directory -AdminRoleId $adminRole
        $coverage.Total | Should -Be 4
        $coverage.Covered | Should -Be 2
        $coverage.MissingAdmins.Id | Should -Be 'admin2'
    }

    It 'adds up several policies' {
        $policies = @((New-Policy @{ includeRoles = @($adminRole) }), (New-Policy @{ includeUsers = @('user1', 'user2') }))
        (Get-CaPolicyCoverage -Policy $policies -Directory $directory -AdminRoleId $adminRole).Missing.Count | Should -Be 0
    }

    It 'does not count an excluded emergency access account as a gap' {
        $coverage = Get-CaPolicyCoverage -Policy (New-Policy @{ includeUsers = @('All'); excludeUsers = @('admin2') }) -Directory $directory -AdminRoleId $adminRole -EmergencyAccountId 'admin2'
        $coverage.Total | Should -Be 3
        $coverage.Missing.Count | Should -Be 0
        $coverage.Emergency.Id | Should -Be 'admin2'
    }

    It 'classifies <Upn> as "<Reason>"' -ForEach @(
        @{ Upn = 'HealthMailbox0a1b2c3d4e5f60718293a4b5c6d7e8f9@contoso.com'; Reason = 'Exchange health mailbox' }
        @{ Upn = 'Sync_SRV01_0a1b2c3d4e5f@contoso.onmicrosoft.com';          Reason = 'Directory sync account' }
        @{ Upn = 'SystemMailbox{1f05a927-0000-4000-8000-000000000001}@contoso.com'; Reason = 'Exchange system mailbox' }
        @{ Upn = 'healthmailbox.owner@contoso.com';                          Reason = '' }
        @{ Upn = 'migration@contoso.com';                                    Reason = '' }
        @{ Upn = '';                                                         Reason = '' }
    ) {
        Get-NonPersonAccountReason -UserPrincipalName $Upn | Should -Be $Reason
    }
}
