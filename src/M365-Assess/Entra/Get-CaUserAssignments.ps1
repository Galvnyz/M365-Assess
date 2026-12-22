<#
.SYNOPSIS
    Collects the identity snapshot for the Conditional Access user view.
.DESCRIPTION
    Reads users and active tenant-wide directory roles, including roles outside
    CA policies. Expands policy groups and groups holding a role once each.
    User rows contain transitive group IDs and direct role IDs.
    Role rows point to groups holding the role. Lookup rows distinguish empty
    membership from missing evidence, even when a group has no known users.
    LookupStatus and RoleInventory describe data completeness. Incomplete
    lookups can still confirm individual grants but cannot rule out others.
    ExternalPrincipal marks a group that holds a role but belongs to another
    tenant, such as a partner's GDAP access group. Its members are not accounts
    in this directory, so it does not make any other row incomplete.
    Requires the Identity section's Graph read permissions. Treat the resulting
    CSV as sensitive directory data.
.PARAMETER OutputPath
    Optional path to export the snapshot as CSV.
.EXAMPLE
    .\Entra\Get-CaUserAssignments.ps1 -OutputPath '.\05b-CA-User-Assignments.csv'
#>
[CmdletBinding()]
param([ValidateNotNullOrEmpty()][string]$OutputPath)

$ErrorActionPreference = 'Stop'
if (-not (Assert-GraphConnection)) { return }
if (-not (Get-Command -Name Invoke-SafeGraphRequest -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot/../Common/Invoke-SafeGraphRequest.ps1"
}

. (Join-Path -Path $PSScriptRoot -ChildPath 'EntraHelpers.ps1')

# Collectors can run independently. An assignment added between the two CA
# reads has no lookup row and must remain unknown in the report.
$policies = Invoke-SafeGraphRequest -Uri '/v1.0/identity/conditionalAccess/policies' -ExpectCollection
if (-not $policies.value.Count) { return }

$guidPattern = '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
function ConvertTo-CaAssignmentRow {
    param([string]$Type, [string]$Id)
    [PSCustomObject]@{
        RecordType = $Type
        ObjectId = $Id
        DisplayName = ''
        UserPrincipalName = ''
        UserType = ''
        AccountEnabled = ''
        GroupIds = ''
        RoleIds = ''
        LookupStatus = 'Complete'
        RoleInventory = ''
    }
}
$groups = @{}
$roles = @{}
foreach ($policy in $policies.value) {
    $targets = $policy.conditions.users
    foreach ($id in @($targets.includeGroups; $targets.excludeGroups)) {
        if ($id -match $guidPattern) { $groups[$id] = ConvertTo-CaAssignmentRow Group $id }
    }
    foreach ($id in @($targets.includeRoles; $targets.excludeRoles)) {
        if ($id -match $guidPattern) { $roles[$id] = ConvertTo-CaAssignmentRow Role $id }
    }
}

$users = @{}
$directory = Invoke-SafeGraphRequest -Uri '/v1.0/users?$select=id,displayName,userPrincipalName,userType,accountEnabled&$top=999' -ExpectCollection -MaxPages 1000
foreach ($user in $directory.value) {
    if ($user.id -notmatch $guidPattern -or $users.ContainsKey($user.id)) {
        throw 'GraphCollectionIncomplete: invalid or duplicate user identifier.'
    }
    $row = ConvertTo-CaAssignmentRow User $user.id
    $row.DisplayName = $user.displayName
    $row.UserPrincipalName = $user.userPrincipalName
    $row.UserType = $user.userType
    $row.AccountEnabled = $user.accountEnabled
    $users[$user.id] = $row
}
$directory = $null

# An account can hold a role that no CA policy mentions. Preserve the separate
# direct and group paths. Never interpret a failed inventory as zero admins.
$roleInventory = 'Complete'
try {
    $assignments = Invoke-SafeGraphRequest -Uri '/v1.0/roleManagement/directory/roleAssignments?$expand=principal' -ExpectCollection -MaxPages 1000
    foreach ($assignment in $assignments.value) {
        if ($assignment.appScopeId -or ($assignment.directoryScopeId -and $assignment.directoryScopeId -ne '/')) { continue }
        $principalType = $assignment.principal.'@odata.type'
        if ($principalType -eq '#microsoft.graph.servicePrincipal') { continue }
        $roleId = $assignment.roleDefinitionId
        if ($roleId -notmatch $guidPattern) { throw 'Invalid role definition.' }
        if (-not $roles.ContainsKey($roleId)) { $roles[$roleId] = ConvertTo-CaAssignmentRow Role $roleId }
        $role = $roles[$roleId]
        $id = $assignment.principalId
        if ($assignment.directoryScopeId -ne '/' -or $id -notmatch $guidPattern) {
            $role.LookupStatus = 'Incomplete'
        } elseif ($users.ContainsKey($id)) {
            $users[$id].RoleIds = (@($users[$id].RoleIds, $roleId) -ne '') -join ';'
        } elseif ($principalType -eq '#microsoft.graph.group') {
            if (-not $groups.ContainsKey($id)) { $groups[$id] = ConvertTo-CaAssignmentRow Group $id }
            $groups[$id].DisplayName = $assignment.principal.displayName
            $role.GroupIds = (@($role.GroupIds, $id) -ne '') -join ';'
        } elseif ($principalType -ne '#microsoft.graph.user') {
            $role.LookupStatus = 'Incomplete'
        }
    }
} catch {
    $roleInventory = 'Incomplete'
    foreach ($role in $roles.Values) { $role.LookupStatus = 'Incomplete' }
}

if ($roles.Count) {
    try {
        $definitions = Invoke-SafeGraphRequest -Uri '/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName' -ExpectCollection
        foreach ($definition in $definitions.value) {
            if ($definition.id -and $roles.ContainsKey($definition.id)) { $roles[$definition.id].DisplayName = $definition.displayName }
        }
    } catch {
        Write-Verbose 'Directory role names unavailable. The report can use recorded role IDs.'
    }
}

$roleGroupIds = @($roles.Values.GroupIds -split ';' -ne '')
foreach ($group in $groups.Values) {
    try {
        # No type cast or advanced query index. Intersect returned IDs with the
        # directory users locally, including users reached through nested groups.
        $uri = '/v1.0/groups/' + $group.ObjectId + '/transitiveMembers?$select=id&$top=999'
        $holdsRole = $roleGroupIds -contains $group.ObjectId
        $members = Invoke-SafeGraphRequest -Uri $uri -ExpectCollection -MaxPages 1000 -NotFoundOk:$holdsRole
        foreach ($member in $members.value) {
            if ($member.id -notmatch $guidPattern) { throw 'Invalid member identifier.' }
            $row = $users[$member.id]
            if ($row) { $row.GroupIds = (@($row.GroupIds, $group.ObjectId) -ne '') -join ';' }
        }
    } catch {
        # Graph lists a partner's group as a role holder but answers 404 for it (#1290).
        $group.LookupStatus = if ($holdsRole -and (Test-GraphNotFoundError -ErrorRecord $_)) { 'ExternalPrincipal' } else { 'Incomplete' }
    }
}
foreach ($role in $roles.Values) {
    if ($role.LookupStatus -ne 'Complete') { $roleInventory = 'Incomplete' }
    foreach ($groupId in ($role.GroupIds -split ';')) {
        if ($groupId -and $groups[$groupId].LookupStatus -notin @('Complete', 'ExternalPrincipal')) { $roleInventory = 'Incomplete' }
    }
}
foreach ($row in $users.Values) { $row.RoleInventory = $roleInventory }
if ($groups.Values.LookupStatus -contains 'Incomplete' -or $roleInventory -ne 'Complete') {
    Write-Warning 'GraphCollectionIncomplete: some directory role or group memberships require verification.'
}

$report = @($groups.Values; $roles.Values; $users.Values)
if ($OutputPath) {
    $report | Export-Csv -Path $OutputPath -Encoding UTF8
} else {
    $report
}
