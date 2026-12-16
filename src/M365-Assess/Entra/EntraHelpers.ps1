# -------------------------------------------------------------------
# Entra ID -- Helper Functions
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()

# Helper to replace role-assignable groups in a directory role's member list with
# the users they contain (#1073). directoryRoles/{id}/members returns the group
# object itself, so without this a role held through a group is evaluated as a
# single non-user principal. Users and other principals pass through unchanged;
# users reached more than once are returned once (matched by id).
function Expand-RoleMemberUsers {
    [CmdletBinding()]
    param(
        [array]$Members,
        # Properties to read for users found through a group; include id.
        [string]$Select = 'id,displayName,userPrincipalName'
    )
    $result = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $add = {
        param($principal)
        $principalId = $principal['id']
        if (-not $principalId -or $seen.Add([string]$principalId)) { $result.Add($principal) }
    }
    foreach ($member in @($Members)) {
        if ($null -eq $member) { continue }
        if ($member['@odata.type'] -eq '#microsoft.graph.group') {
            $uri = "/v1.0/groups/$($member['id'])/transitiveMembers/microsoft.graph.user?`$select=$Select"
            $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop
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

# Helper to detect emergency access (break-glass) accounts by naming convention
function Get-BreakGlassAccounts {
    [CmdletBinding()]
    param([array]$Users)
    $patterns = @('break.?glass', 'emergency.?access', 'breakglass', 'emer.?admin')
    $regex = ($patterns | ForEach-Object { "($_)" }) -join '|'
    @($Users | Where-Object {
        $_['displayName'] -match $regex -or $_['userPrincipalName'] -match $regex
    })
}
