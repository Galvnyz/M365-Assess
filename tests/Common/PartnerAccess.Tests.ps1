Describe 'Get-PartnerMailDomain' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/PartnerAccess.ps1"
        function Invoke-SafeGraphRequest { [CmdletBinding()] param($Method, $Uri, [switch]$ExpectCollection) }

        Mock Invoke-SafeGraphRequest { @{ value = @(@{ id = 'home-tenant' }) } } -ParameterFilter { $Uri -match '/organization' }
        Mock Invoke-SafeGraphRequest {
            @{ value = @(
                    @{ principalOrganizationId = 'dap-tenant'; principal = @{ displayName = 'AdminAgents @ (Reseller.example)' } }
                    @{ principalOrganizationId = 'dap-tenant'; principal = @{ displayName = 'HelpdeskAgents @ (Reseller.example)' } }
                    @{ principalOrganizationId = 'gdap-tenant'; principal = @{ displayName = 'Tier 1 support' } }
                    @{ principalOrganizationId = 'app-tenant'; principal = @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; displayName = 'App' } }
                    @{ principalOrganizationId = 'home-tenant'; principal = @{ displayName = 'Own admins' } }
                ) }
        } -ParameterFilter { $Uri -match 'roleAssignments' }
        Mock Invoke-SafeGraphRequest { throw '403 (Forbidden)' } -ParameterFilter { $Uri -match "tenantId='dap-tenant'" }
        Mock Invoke-SafeGraphRequest { @{ defaultDomainName = 'Msp.example' } } -ParameterFilter { $Uri -match "tenantId='gdap-tenant'" }
    }

    It 'should list only partner groups and name the kind of relationship' {
        $domains = Get-PartnerMailDomain
        $domains.Count | Should -Be 2
        $domains['msp.example'] | Should -Be 'granular delegated admin access (GDAP)'
    }

    It 'should use the domain in the name of a legacy group when the tenant lookup is refused' {
        (Get-PartnerMailDomain)['reseller.example'] | Should -Be 'legacy delegated admin access (DAP)'
    }

    It 'should throw when the role assignments cannot be read' {
        Mock Invoke-SafeGraphRequest { throw '403 (Forbidden)' } -ParameterFilter { $Uri -match 'roleAssignments' }
        { Get-PartnerMailDomain } | Should -Throw
    }
}

Describe 'Get-PartnerRoleGroup' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/PartnerAccess.ps1"
        function Invoke-SafeGraphRequest { [CmdletBinding()] param($Method, $Uri, [switch]$ExpectCollection) }
        function Get-MgContext { }
        $homeTenant = '00000000-0000-0000-0000-000000000001'
        Mock Get-MgContext { [PSCustomObject]@{ TenantId = $homeTenant } }
        Mock Invoke-SafeGraphRequest { @{ value = @(@{ id = $homeTenant }) } } -ParameterFilter { $Uri -match '/organization' }
        Mock Invoke-SafeGraphRequest {
            @{ value = @(
                    @{ roleDefinitionId = 'role-ga'; principalId = 'p1'; principalOrganizationId = 'partner'; principal = @{ displayName = 'Partner admins' } }
                    @{ roleDefinitionId = 'role-ga'; principalId = 'p1'; principalOrganizationId = 'partner'; directoryScopeId = '/administrativeUnits/1' }
                    @{ roleDefinitionId = 'role-helpdesk'; principalId = 'p2'; principalOrganizationId = 'partner' }
                    @{ roleDefinitionId = 'role-ga'; principalId = 'guest'; principalOrganizationId = 'partner'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                    @{ roleDefinitionId = 'role-ga'; principalId = 'own'; principalOrganizationId = $homeTenant }
                ) }
        } -ParameterFilter { $Uri -match 'roleAssignments' }
    }

    It 'should list each partner group once per role, in the shape of a role member' {
        $byRole = Get-PartnerRoleGroup
        $byRole.Keys | Sort-Object | Should -Be @('role-ga', 'role-helpdesk')
        $byRole['role-ga'].Count | Should -Be 1
        $byRole['role-ga'][0]['@odata.type'] | Should -Be '#microsoft.graph.group'
        $byRole['role-ga'][0]['displayName'] | Should -Be 'Partner admins'
        $byRole['role-helpdesk'][0]['displayName'] | Should -Be 'p2'
        Should -Invoke Invoke-SafeGraphRequest -Times 0 -ParameterFilter { $Uri -match '/organization' }
    }

    It 'should look the tenant ID up when the connection holds a domain' {
        Mock Get-MgContext { [PSCustomObject]@{ TenantId = 'contoso.com' } }
        (Get-PartnerRoleGroup)['role-ga'].Count | Should -Be 1
        Should -Invoke Invoke-SafeGraphRequest -Times 1 -ParameterFilter { $Uri -match '/organization' }
    }

    It 'should throw when the role assignments cannot be read' {
        Mock Invoke-SafeGraphRequest { throw '403 (Forbidden)' } -ParameterFilter { $Uri -match 'roleAssignments' }
        { Get-PartnerRoleGroup } | Should -Throw '*403*'
    }

    It 'should add a group to the role members only when it is not listed yet' {
        $members = @(@{ id = 'u1' }, @{ id = 'p1' })
        @(Join-PartnerRoleGroup -Member $members -PartnerGroup @(@{ id = 'p1' }, @{ id = 'p3' })).id | Should -Be @('u1', 'p1', 'p3')
        @(Join-PartnerRoleGroup -Member $null -PartnerGroup $null).Count | Should -Be 0
    }
}
