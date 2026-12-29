# -------------------------------------------------------------------
# Entra ID -- Helper Functions
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/EmergencyAccess.ps1')

# Helper to replace role-assignable groups in a directory role's member list with
# the users they contain (#1073). directoryRoles/{id}/members returns the group
# object itself, so without this a role held through a group is evaluated as a
# single non-user principal. Users and other principals pass through unchanged;
# users reached more than once are returned once (matched by id).
#
# A partner that manages the tenant can hold roles through a group in its own
# tenant (GDAP). Graph lists that group on the role but answers 404 for its
# members. Pass -ExternalGroup to collect such groups and go on; the caller then
# states that they were not checked. Without it the 404 is thrown (#1290).
function Expand-RoleMemberUsers {
    [CmdletBinding()]
    param(
        [array]$Members,
        # Properties to read for users found through a group; include id.
        [string]$Select = 'id,displayName,userPrincipalName',
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[object]]$ExternalGroup
    )
    $allowExternal = $PSBoundParameters.ContainsKey('ExternalGroup')
    $result = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $add = {
        param($principal)
        $principalId = $principal['id']
        if (-not $principalId -or $seen.Add([string]$principalId)) { $result.Add($principal) }
    }
    foreach ($member in @($Members)) {
        if ($null -eq $member) { continue }
        # A partner group from the role assignments can't be read in this tenant (#1405).
        if ($member['partnerGroup']) {
            if ($allowExternal) { $ExternalGroup.Add($member) }
            continue
        }
        if ($member['@odata.type'] -eq '#microsoft.graph.group') {
            $uri = "/v1.0/groups/$($member['id'])/transitiveMembers/microsoft.graph.user?`$select=$Select"
            $response = $null
            try { $response = Invoke-SafeGraphRequest -ExpectCollection -NotFoundOk:$allowExternal -Method GET -Uri $uri -ErrorAction Stop }
            catch {
                if (-not $allowExternal -or -not (Test-GraphNotFoundError -ErrorRecord $_)) { throw }
                $ExternalGroup.Add($member)
                continue
            }
            foreach ($user in @(if ($response -and $response['value']) { $response['value'] })) {
                if ($null -eq $user['@odata.type']) { $user['@odata.type'] = '#microsoft.graph.user' }
                & $add $user
            }
        }
        else {
            & $add $member
        }
    }
    $result.ToArray()
}

# Helper to tell a Graph "not found" (HTTP 404) apart from other request errors.
function Test-GraphNotFoundError {
    [CmdletBinding()]
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)
    $statusCode = 0
    try { $statusCode = [int]$ErrorRecord.Exception.Response.StatusCode } catch { Write-Debug 'No response status property.' }
    if (-not $statusCode) {
        try { $statusCode = [int]$ErrorRecord.Exception.ResponseStatusCode } catch { Write-Debug 'No SDK status property.' }
    }
    if ($statusCode) { return $statusCode -eq 404 }
    return ("$ErrorRecord" -match '\b404\b|Request_ResourceNotFound|ResourceNotFound|\bNot ?Found\b')
}

# Names of assigned roles that Graph leaves out of its role list, such as AdHoc License
# Administrator. A direct read returns them. A role that can't be read keeps its ID.
function Get-UnlistedRoleName {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([hashtable]$Known, [string[]]$RoleId)
    $names = @{}
    foreach ($id in @($RoleId | Where-Object { $_ -and -not $Known[$_] } | Select-Object -Unique)) {
        try { $names[$id] = [string](Invoke-SafeGraphRequest -Method GET -Uri "/v1.0/roleManagement/directory/roleDefinitions/$([uri]::EscapeDataString($id))?`$select=id,displayName" -ErrorAction Stop)['displayName'] }
        catch { Write-Verbose "No name for directory role ${id}: $_" }
    }
    $names
}

# Text to add to a result when groups from another tenant also hold the role (#1290).
function Get-ExternalRoleGroupNote {
    [CmdletBinding()]
    [OutputType([string])]
    param([int]$Count, [string]$Role = 'this role')
    if ($Count -eq 1) { return "; not checked: 1 partner group that holds $Role, because its members are in another tenant" }
    if ($Count -gt 1) { return "; not checked: $Count partner groups that hold $Role, because their members are in another tenant" }
    return ''
}

# Helper to detect emergency access (break-glass) accounts by naming convention
function Get-BreakGlassAccounts {
    [CmdletBinding()]
    param([array]$Users)
    @($Users | Where-Object {
        $_ -and (Test-EmergencyAccessName -Name @([string]$_['displayName'], [string]$_['userPrincipalName']))
    })
}
