<#
.SYNOPSIS
    Finds the partners that hold admin roles in the tenant.
.DESCRIPTION
    Microsoft Graph does not show a customer tenant its partner relationships
    (GDAP or DAP). The roles that a partner's groups hold do show up in the
    tenant's role assignments, so partners are found there.
#>

function Get-PartnerRoleAssignment {
    <#
    .SYNOPSIS
        Returns the directory role assignments held by groups in a partner's tenant.
    .DESCRIPTION
        Guests and multi-tenant apps have an object in this tenant, so they are
        left out. beta is needed for principalOrganizationId, the home tenant of
        the assigned principal; v1.0 does not return it. Throws when the role
        assignments cannot be read.
    .PARAMETER TenantId
        The ID of the assessed tenant.
    .EXAMPLE
        Get-PartnerRoleAssignment -TenantId $tenantId
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TenantId
    )

    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/beta/roleManagement/directory/roleAssignments?$expand=principal' -ErrorAction Stop
    @($response['value'] | Where-Object {
            $_ -and $_['principalOrganizationId'] -and $_['principalOrganizationId'] -ne $TenantId -and
            -not ($_['principal'] -and $_['principal']['@odata.type'] -in @('#microsoft.graph.user', '#microsoft.graph.servicePrincipal'))
        })
}

function Get-PartnerDomainFromName {
    <#
    .SYNOPSIS
        Reads the partner's domain from the name of a partner group.
    .DESCRIPTION
        The group of a legacy delegated admin (DAP) partner is named
        'AdminAgents @ (partner.example)'. Returns '' for any other name.
    .PARAMETER Name
        The display name of the group.
    .EXAMPLE
        Get-PartnerDomainFromName -Name 'AdminAgents @ (partner.example)'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name
    )

    if ($Name -match '@\s*\(?([A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)') { return $Matches[1] }
    return ''
}

function Test-LegacyPartnerGroup {
    <#
    .SYNOPSIS
        Says whether a partner group belongs to a legacy delegated admin (DAP) relationship.
    .PARAMETER Name
        The display name of the group.
    .EXAMPLE
        Test-LegacyPartnerGroup -Name 'AdminAgents @ (partner.example)'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name
    )

    return $Name -match '^(AdminAgents|HelpdeskAgents)\b'
}

function Get-PartnerMailDomain {
    <#
    .SYNOPSIS
        Lists the domains of the partners that administer the tenant.
    .DESCRIPTION
        Uses the default domain of each partner's tenant and the domain in the
        name of a legacy partner group. Throws when the role assignments cannot
        be read. A partner whose tenant cannot be looked up is left out.
    .OUTPUTS
        Hashtable of domain to the kind of relationship.
    .EXAMPLE
        (Get-PartnerMailDomain).Keys
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $organization = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/organization?$select=id' -ErrorAction Stop
    $homeTenant = [string]@($organization['value'])[0]['id']
    if (-not $homeTenant) { throw 'Tenant ID not returned.' }

    $domains = @{}
    foreach ($partner in @(Get-PartnerRoleAssignment -TenantId $homeTenant | Group-Object -Property { [string]$_['principalOrganizationId'] })) {
        $names = @($partner.Group | ForEach-Object { if ($_['principal']) { [string]$_['principal']['displayName'] } } | Where-Object { $_ } | Select-Object -Unique)
        $kind = if (@($names | Where-Object { Test-LegacyPartnerGroup -Name $_ }).Count -gt 0) { 'legacy delegated admin access (DAP)' } else { 'granular delegated admin access (GDAP)' }
        $found = @($names | ForEach-Object { Get-PartnerDomainFromName -Name $_ })
        try {
            $about = Invoke-SafeGraphRequest -Method GET -Uri "/v1.0/tenantRelationships/findTenantInformationByTenantId(tenantId='$($partner.Name)')" -ErrorAction Stop
            $found += [string]$about['defaultDomainName']
        }
        catch { Write-Verbose "Could not look up the tenant of a partner: $($_.Exception.Message)" }
        foreach ($domain in ($found | Where-Object { $_ })) { $domains[$domain.ToLowerInvariant()] = $kind }
    }
    return $domains
}
