Describe 'Get-AdminRoleReport' {
    BeforeAll {
        function Get-MgContext { return @{ TenantId = '11111111-0000-0000-0000-000000000001' } }
        function Invoke-GraphReadBatch { param($Requests) }
        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        $script:own = '11111111-0000-0000-0000-000000000001'
        $script:partner = '22222222-0000-0000-0000-000000000002'
        function New-Assignment {
            param([string]$Role, [string]$Id, [string]$Type, [string]$Name, [string]$Organization = $script:own, [string]$Scope = '/')
            @{ roleDefinitionId = $Role; principalId = $Id; principalOrganizationId = $Organization; directoryScopeId = $Scope
               principal = $(if ($Type) { @{ '@odata.type' = "#microsoft.graph.$Type"; id = $Id; displayName = $Name; userPrincipalName = $(if ($Type -eq 'user') { "$Id@contoso.com" }) } }) }
        }
        Mock Invoke-MgGraphRequest {
            param($Method, $Uri)
            if ($script:deny -and $Uri -like $script:deny) { throw $script:denyText }
            switch -Wildcard ($Uri) {
                '*roleDefinitions/hidden*' { return @{ id = 'hidden'; displayName = 'AdHoc License Administrator' } }
                '*roleDefinitions/*' { throw 'Response status code does not indicate success: NotFound (Not Found).' }
                '*roleDefinitions*' { return @{ value = @(@{ id = 'ga'; displayName = 'Global Administrator' }, @{ id = 'ua'; displayName = 'User Administrator' }) } }
                '*roleEligibilityScheduleInstances*' { return @{ value = @(New-Assignment 'ga' 'user-3' 'user' 'Admin Three') } }
                '*roleAssignments*' { return @{ value = @($script:active) } }
            }
        }
        Mock Invoke-GraphReadBatch {
            @{
                'user-1' = @{ status = 200; body = @{ onPremisesSyncEnabled = $true } }
                'user-2' = @{ status = 200; body = @{ onPremisesSyncEnabled = $null } }
                'user-3' = @{ status = 403 }
                'user-4' = @{ status = 200; body = @{ id = 'user-4' } }
            }
        }
        function Get-RoleReport {
            param([string]$Deny, [string]$DenyText = 'Response status code does not indicate success: Forbidden (Forbidden).')
            $script:deny = $Deny; $script:denyText = $DenyText
            . "$PSScriptRoot/../../src/M365-Assess/Entra/Get-AdminRoleReport.ps1" -WarningVariable script:warned 3>$null
        }
        $script:active = @(
            New-Assignment 'ga' 'user-1' 'user' 'Admin One'
            New-Assignment 'ua' 'user-1' 'user' 'Admin One'
            New-Assignment 'ga' 'user-2' 'user' 'Admin Two'
            New-Assignment 'ua' 'user-4' 'user' 'Admin Four' -Scope '/administrativeUnits/au1'
            New-Assignment 'ga' 'sp-1' 'servicePrincipal' 'Automation App' -Organization $script:partner
            New-Assignment 'ga' 'group-1' 'group' 'Role group'
            New-Assignment 'ga' 'group-2' 'group' 'AdminAgents @(fabrikam.com)' -Organization $script:partner
            New-Assignment 'ga' 'group-3' '' '' -Organization $script:partner
        )
        $script:result = @(Get-RoleReport)
    }

    It 'returns one row for every role and holder' {
        $result.Count | Should -Be 9
        $result.RoleName | Select-Object -Unique | Should -Be @('Global Administrator', 'User Administrator')
    }

    It 'looks up a role that Graph leaves out of its role list, and keeps the ID when that fails' {
        $saved = $script:active
        try {
            $script:active = @((New-Assignment 'hidden' 'sp-1' 'servicePrincipal' 'Automation App'), (New-Assignment 'gone' 'sp-1' 'servicePrincipal' 'Automation App'), (New-Assignment 'ga' 'user-1' 'user' 'Admin One'))
            @(Get-RoleReport | Where-Object AssignmentType -EQ 'Active').RoleName | Should -Be @('AdHoc License Administrator', 'Global Administrator', 'gone')
        }
        finally { $script:active = $saved }
        Should -Invoke Invoke-MgGraphRequest -Times 2 -Exactly -ParameterFilter { $Uri -like '*roleDefinitions/*' }
    }

    It 'lists <Id> as <Type>' -ForEach @(
        @{ Id = 'user-1'; Type = 'User' }
        @{ Id = 'sp-1'; Type = 'ServicePrincipal' }
        @{ Id = 'group-1'; Type = 'Group' }
        @{ Id = 'group-2'; Type = 'PartnerGroup' }
        @{ Id = 'group-3'; Type = 'PartnerGroup' }
    ) {
        @($result | Where-Object MemberId -EQ $Id)[0].MemberType | Should -Be $Type
    }

    It 'names the partner tenant for partner groups only' {
        ($result | Where-Object MemberId -EQ 'group-2').HomeTenantId | Should -Be $partner
        ($result | Where-Object MemberId -EQ 'sp-1').HomeTenantId | Should -Be ''
        ($result | Where-Object MemberId -EQ 'group-3').MemberDisplayName | Should -Be 'PartnerGroup group-3'
    }

    It 'tells active assignments from eligible ones' {
        ($result | Where-Object MemberId -EQ 'user-3').AssignmentType | Should -Be 'Eligible'
        @($result | Where-Object AssignmentType -EQ 'Active').Count | Should -Be 8
    }

    It 'names the scope of a role that does not cover the whole tenant' {
        ($result | Where-Object MemberId -EQ 'user-4').Scope | Should -Be 'administrativeUnits/au1'
        @($result | Where-Object MemberId -EQ 'user-1').Scope | Should -Be @('', '')
    }

    It 'reports sync state as <Expected> for <Id>' -ForEach @(
        @{ Id = 'user-1'; Expected = 'True' }
        @{ Id = 'user-2'; Expected = 'False' }
        @{ Id = 'user-3'; Expected = '' }
        @{ Id = 'user-4'; Expected = '' }
        @{ Id = 'sp-1'; Expected = '' }
    ) {
        @($result | Where-Object MemberId -EQ $Id)[0].OnPremisesSyncEnabled | Should -Be $Expected
    }

    It 'resolves each user once' {
        $null = Get-RoleReport
        Should -Invoke Invoke-GraphReadBatch -Times 1 -Exactly -ParameterFilter { $Requests.Count -eq 4 }
    }

    It 'returns nothing when nobody holds a role' {
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        Get-RoleReport | Should -BeNullOrEmpty
    }

    It 'falls back to v1.0 when beta is not readable' {
        $rows = @(Get-RoleReport -Deny '/beta/roleManagement/directory/roleAssignments*')
        @($rows | Where-Object AssignmentType -EQ 'Active').Count | Should -Be 8
    }

    It 'fails when role assignments can not be read' {
        { Get-RoleReport -Deny '*roleAssignments*' } | Should -Throw '*Failed to retrieve directory role assignments*'
    }

    It 'warns when eligibility can not be read, but not when the tenant has no P2 license' {
        @(Get-RoleReport -Deny '*roleEligibility*').Count | Should -Be 8
        ($warned -join ' ') | Should -Match 'eligible role holders are missing'
        @(Get-RoleReport -Deny '*roleEligibility*' -DenyText 'AadPremiumLicenseRequired: The tenant needs a premium license.').Count | Should -Be 8
        ($warned -join ' ') | Should -Not -Match 'eligible role holders are missing'
    }
}
