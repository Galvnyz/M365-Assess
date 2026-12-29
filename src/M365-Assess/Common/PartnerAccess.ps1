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

function Get-PartnerRoleGroup {
    <#
    .SYNOPSIS
        Lists the partner groups that hold directory roles, by role (#1405).
    .DESCRIPTION
        directoryRoles/{id}/members can leave out a group that lives in a partner's
        tenant, while the role assignments return it. The groups come back in the
        shape of a role member, so they can be added to the members of a role.
        Throws when the tenant ID or the role assignments cannot be read.
    .PARAMETER TenantId
        The ID of the assessed tenant. Read from the connection when left out.
    .EXAMPLE
        $partnerGroups = Get-PartnerRoleGroup
        $partnerGroups['62e90394-69f5-4237-9190-012177145e10']
    .OUTPUTS
        Hashtable of role definition ID to a list of groups.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$TenantId)

    $guid = '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
    if (-not $TenantId) { $TenantId = [string](Get-MgContext).TenantId }
    if ($TenantId -notmatch $guid) {
        # The context can hold a domain instead of the tenant ID.
        $organization = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/organization?$select=id' -ErrorAction Stop
        $TenantId = [string]($organization['value'] | Select-Object -First 1)['id']
        if (-not $TenantId) { throw 'Tenant ID not returned.' }
    }
    $byRole = @{}
    foreach ($assignment in @(Get-PartnerRoleAssignment -TenantId $TenantId)) {
        $roleId = [string]$assignment['roleDefinitionId']
        $groupId = [string]$assignment['principalId']
        if (-not $roleId -or -not $groupId) { continue }
        if (-not $byRole.ContainsKey($roleId)) { $byRole[$roleId] = [System.Collections.Generic.List[object]]::new() }
        if (@($byRole[$roleId] | Where-Object { $_['id'] -eq $groupId }).Count) { continue }
        $name = if ($assignment['principal']) { [string]$assignment['principal']['displayName'] }
        $byRole[$roleId].Add(@{ '@odata.type' = '#microsoft.graph.group'; id = $groupId; displayName = $(if ($name) { $name } else { $groupId }); partnerGroup = $true })
    }
    return $byRole
}

function Join-PartnerRoleGroup {
    <#
    .SYNOPSIS
        Adds the partner groups that hold a role to the members Graph returned for it.
    .PARAMETER Member
        The role members from directoryRoles.
    .PARAMETER PartnerGroup
        The groups for the role from Get-PartnerRoleGroup.
    .EXAMPLE
        $members = @(Join-PartnerRoleGroup -Member $members -PartnerGroup $partnerGroups[$roleId])
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyCollection()][object[]]$Member,
        [AllowNull()][AllowEmptyCollection()][object[]]$PartnerGroup
    )

    $Member | Where-Object { $_ }
    $listed = @($Member | Where-Object { $_ } | ForEach-Object { [string]$_['id'] })
    $PartnerGroup | Where-Object { $_ -and $_['id'] -notin $listed }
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
