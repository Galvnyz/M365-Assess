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
