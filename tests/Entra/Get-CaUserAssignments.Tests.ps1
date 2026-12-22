Describe 'CA user assignment snapshot' {
    BeforeAll {
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Entra/Get-CaUserAssignments.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"
        function Get-MgContext { @{ TenantId = 'test' } }
        function Invoke-MgGraphRequest { param($Uri, $Method) }
        $script:one = '11111111-1111-1111-1111-111111111111'
        $script:two = '22222222-2222-2222-2222-222222222222'
        $script:groupId = '33333333-3333-3333-3333-333333333333'
        $script:roleGroup = '44444444-4444-4444-4444-444444444444'
        $script:roleId = '62e90394-69f5-4237-9190-012177145e10'
        $script:emptyGroup = '55555555-5555-5555-5555-555555555555'
        function Get-NotFoundException {
            $exception = [System.Exception]::new('Response status code does not indicate success: NotFound (Not Found).')
            $exception | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 404
            $exception
        }
    }
    BeforeEach {
        Mock Invoke-MgGraphRequest {
            if ($Uri -like '*/conditionalAccess/policies') {
                return @{value = @(
                    @{conditions = @{users = @{includeGroups = @($groupId); excludeGroups = @($emptyGroup)}}}
                    @{conditions = @{users = @{excludeGroups = @($groupId); excludeRoles = @($roleId)}}}
                )}
            }
            if ($Uri -like '/v1.0/users?*') {
                return @{value = @(@{id = $one; accountEnabled = $false}); '@odata.nextLink' = 'users-next'}
            }
            if ($Uri -eq 'users-next') { return @{value = @(@{id = $two; accountEnabled = $true})} }
            if ($Uri -like '*/roleAssignments?*expand=principal') {
                return @{value = @(
                    @{roleDefinitionId = $roleId; principalId = $one; directoryScopeId = '/'}
                    @{roleDefinitionId = $roleId; principalId = $two; directoryScopeId = '/administrativeUnits/test'}
                    @{roleDefinitionId = $roleId; principalId = $two; appScopeId = '/test'}
                    @{roleDefinitionId = $roleId; principalId = $roleGroup; directoryScopeId = '/'
                        principal = @{'@odata.type' = '#microsoft.graph.group'; displayName = 'Role holders'}}
                    @{roleDefinitionId = 'other'; directoryScopeId = '/'; principal = @{'@odata.type' = '#microsoft.graph.servicePrincipal'}}
                )}
            }
            if ($Uri -like '*/roleDefinitions?*') {
                return @{value = @(@{id = $roleId; displayName = 'Global Administrator'})}
            }
            if ($Uri -like "*/$groupId/transitiveMembers?*") {
                return @{value = @(@{id = $roleGroup}); '@odata.nextLink' = 'members-next'}
            }
            if ($Uri -eq 'members-next' -or $Uri -like "*/$roleGroup/transitiveMembers?*") {
                return @{value = @(@{id = $two})}
            }
            if ($Uri -like "*/$emptyGroup/transitiveMembers?*") { return @{value = @()} }
            throw 'Unexpected Graph query.'
        }
    }
    It 'joins paginated users and transitive members and reads each referenced group just once' {
        $rows = @(& $collector)
        $rows.Count | Should -Be 6
        $user = $rows | Where-Object ObjectId -EQ $two
        $user.AccountEnabled | Should -BeTrue
        ($user.GroupIds -split ';') | Should -Contain $groupId
        ($user.GroupIds -split ';') | Should -Contain $roleGroup
        ($rows | Where-Object ObjectId -EQ $emptyGroup).LookupStatus | Should -Be 'Complete'
        Should -Invoke Invoke-MgGraphRequest -Exactly -Times 3 -ParameterFilter { $Uri -like '*/transitiveMembers?*' }
        Should -Invoke Invoke-MgGraphRequest -Exactly -Times 0 -ParameterFilter { $Method -ne 'GET' }
    }
    It 'records direct and group-granted roles, ignoring administrative units and app scopes' {
        $rows = @(& $collector)
        ($rows | Where-Object ObjectId -EQ $one).RoleIds | Should -Be $roleId
        ($rows | Where-Object ObjectId -EQ $one).AccountEnabled | Should -BeFalse
        ($rows | Where-Object ObjectId -EQ $two).RoleIds | Should -BeNullOrEmpty
        ($rows | Where-Object ObjectId -EQ $roleId).GroupIds | Should -Be $roleGroup
        ($rows | Where-Object ObjectId -EQ $roleId).DisplayName | Should -Be 'Global Administrator'
        ($rows | Where-Object ObjectId -EQ $two).RoleInventory | Should -Be 'Complete'
        ($rows | Where-Object ObjectId -EQ $roleGroup).DisplayName | Should -Be 'Role holders'
    }
    It 'marks the affected group incomplete on a failed next page without losing other evidence' {
        Mock Invoke-MgGraphRequest { throw '403' } -ParameterFilter { $Uri -eq 'members-next' }
        $rows = @(& $collector 3>$null)
        ($rows | Where-Object ObjectId -EQ $groupId).LookupStatus | Should -Be 'Incomplete'
        ($rows | Where-Object ObjectId -EQ $emptyGroup).LookupStatus | Should -Be 'Complete'
        ($rows | Where-Object ObjectId -EQ $two).GroupIds | Should -Be $roleGroup
        ($rows | Where-Object ObjectId -EQ $two).RoleInventory | Should -Be 'Complete'
    }
    It 'distinguishes an unreadable role from a role with no members' {
        Mock Invoke-MgGraphRequest { return @{value = $null} } -ParameterFilter { $Uri -like '*/roleAssignments?*' }
        $rows = @(& $collector 3>$null)
        ($rows | Where-Object ObjectId -EQ $roleId).LookupStatus | Should -Be 'Incomplete'
        ($rows | Where-Object ObjectId -EQ $one).RoleInventory | Should -Be 'Incomplete'
        ($rows | Where-Object ObjectId -EQ $two).GroupIds | Should -Be $groupId
    }
    It 'collects direct and group roles even if no policy mentions a role' {
        Mock Invoke-MgGraphRequest { @{value = @(@{conditions = @{users = @{includeUsers = @('All')}}})} } -ParameterFilter { $Uri -like '*/conditionalAccess/policies' }
        $rows = @(& $collector)
        $rows.Count | Should -Be 4
        ($rows | Where-Object ObjectId -EQ $one).RoleIds | Should -Be $roleId
        ($rows | Where-Object ObjectId -EQ $two).GroupIds | Should -Be $roleGroup
        ($rows | Where-Object ObjectId -EQ $roleId).GroupIds | Should -Be $roleGroup
        Should -Invoke Invoke-MgGraphRequest -Exactly -Times 1 -ParameterFilter { $Uri -like '*/transitiveMembers?*' }
    }
    It 'keeps direct evidence when a role group is unreadable' {
        Mock Invoke-MgGraphRequest { throw '403' } -ParameterFilter { $Uri -like "*/$roleGroup/transitiveMembers?*" }
        $rows = @(& $collector 3>$null)
        ($rows | Where-Object ObjectId -EQ $one).RoleIds | Should -Be $roleId
        ($rows | Where-Object ObjectId -EQ $two).RoleInventory | Should -Be 'Incomplete'
    }
    It 'marks a role group from another tenant as external and keeps every other row complete (#1290)' {
        Mock Invoke-MgGraphRequest { throw (Get-NotFoundException) } -ParameterFilter { $Uri -like "*/$roleGroup/transitiveMembers?*" }
        $output = @(& $collector 3>&1)
        @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }) | Should -BeNullOrEmpty
        $partner = $output | Where-Object ObjectId -EQ $roleGroup
        $partner.LookupStatus | Should -Be 'ExternalPrincipal'
        $partner.DisplayName | Should -Be 'Role holders'
        @($output | Where-Object { $_.ObjectId -ne $roleGroup }).LookupStatus | Select-Object -Unique | Should -Be 'Complete'
        @($output | Where-Object RecordType -EQ 'User').RoleInventory | Select-Object -Unique | Should -Be 'Complete'
        ($output | Where-Object ObjectId -EQ $roleId).GroupIds | Should -Be $roleGroup
    }
    It 'keeps a policy group that is not found incomplete when it holds no role' {
        Mock Invoke-MgGraphRequest { throw (Get-NotFoundException) } -ParameterFilter { $Uri -like "*/$emptyGroup/transitiveMembers?*" }
        $rows = @(& $collector 3>$null)
        ($rows | Where-Object ObjectId -EQ $emptyGroup).LookupStatus | Should -Be 'Incomplete'
        ($rows | Where-Object ObjectId -EQ $one).RoleInventory | Should -Be 'Complete'
    }
    It 'distinguishes no active roles from an unavailable directory-wide assignment list' {
        Mock Invoke-MgGraphRequest { @{value = @(@{conditions = @{users = @{includeUsers = @('All')}}})} } -ParameterFilter { $Uri -like '*/conditionalAccess/policies' }
        Mock Invoke-MgGraphRequest { @{value = @()} } -ParameterFilter { $Uri -like '*/roleAssignments?*' }
        $rows = @(& $collector)
        ($rows | Where-Object ObjectId -EQ $one).RoleInventory | Should -Be 'Complete'
        Mock Invoke-MgGraphRequest { throw '403' } -ParameterFilter { $Uri -like '*/roleAssignments?*' }
        $rows = @(& $collector 3>$null)
        ($rows | Where-Object ObjectId -EQ $one).RoleInventory | Should -Be 'Incomplete'
    }
    It 'does not read directory data if there are no policies' {
        Mock Invoke-MgGraphRequest { @{value = @()} } -ParameterFilter { $Uri -like '*/conditionalAccess/policies' }
        & $collector | Should -BeNullOrEmpty
        Should -Invoke Invoke-MgGraphRequest -Exactly -Times 1
    }
    It 'rejects an incomplete user directory instead of returning a partial list' {
        Mock Invoke-MgGraphRequest { @{value = $null} } -ParameterFilter { $Uri -eq 'users-next' }
        { & $collector 3>$null } | Should -Throw '*GraphCollectionIncomplete*'
    }
}
