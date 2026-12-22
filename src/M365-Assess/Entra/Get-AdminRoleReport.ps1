<#
.SYNOPSIS
    Lists every principal that holds an Entra ID directory role, active or eligible.
.DESCRIPTION
    Reads the tenant's directory role assignments and its PIM eligibility from
    Microsoft Graph and returns one row for each role and holder. A holder can be a
    user, a group, a service principal, or a partner group: a group in another
    tenant that holds a role here through delegated administration (#1312).

    AssignmentType is Active or Eligible. PIM eligibility needs Microsoft Entra ID
    P2; without it only active assignments exist. Scope is empty for a role that
    applies to the whole tenant and names the administrative unit or app otherwise.

    Requires RoleManagement.Read.Directory permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'RoleManagement.Read.Directory'
    PS> .\Entra\Get-AdminRoleReport.ps1

    Displays all directory role assignments in the tenant.
.EXAMPLE
    PS> .\Entra\Get-AdminRoleReport.ps1 -OutputPath '.\admin-roles.csv'

    Exports admin role membership to CSV for review.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

if (-not (Get-Command -Name Invoke-GraphReadBatch -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot/../Common/Invoke-SafeGraphRequest.ps1"
    . "$PSScriptRoot/../Common/Invoke-GraphReadBatch.ps1"
}
. "$PSScriptRoot/EntraHelpers.ps1"

# Only beta returns principalOrganizationId, the tenant a holder belongs to. Without it
# a partner's group still appears, as a group whose home tenant is not known.
$assignments = $null
foreach ($version in 'beta', 'v1.0') {
    try {
        Write-Verbose "Retrieving directory role assignments ($version)..."
        $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/$version/roleManagement/directory/roleAssignments?`$expand=principal" -ErrorAction Stop
        $assignments = @($response['value'] | Where-Object { $_ })
        break
    }
    catch {
        if ($version -eq 'v1.0') {
            Write-Error "Failed to retrieve directory role assignments: $_"
            return
        }
        Write-Verbose "beta role assignments not readable, trying v1.0: $_"
    }
}

$eligible = @()
try {
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/beta/roleManagement/directory/roleEligibilityScheduleInstances?$expand=principal' -ErrorAction Stop -WarningAction SilentlyContinue
    $eligible = @($response['value'] | Where-Object { $_ })
}
catch {
    if ("$_" -match 'PremiumLicense|premium license') { Write-Verbose 'PIM needs Microsoft Entra ID P2, so this tenant has no eligible assignments.' }
    else { Write-Warning "Could not read PIM eligibility; eligible role holders are missing from the list: $_" }
}

$roleNames = @{}
try {
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName' -ErrorAction Stop
    foreach ($definition in @($response['value'] | Where-Object { $_ })) { $roleNames[[string]$definition['id']] = [string]$definition['displayName'] }
    $unlisted = Get-UnlistedRoleName -Known $roleNames -RoleId @(@($assignments) + $eligible | ForEach-Object { [string]$_['roleDefinitionId'] })
    foreach ($id in $unlisted.Keys) { $roleNames[$id] = $unlisted[$id] }
}
catch {
    Write-Error "Failed to retrieve directory role names: $_"
    return
}

$homeTenantId = [string](Get-MgContext).TenantId
if ($homeTenantId -notmatch '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$') {
    # The context can hold a domain instead of the tenant ID.
    try {
        $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/organization?$select=id' -ErrorAction Stop
        $homeTenantId = [string]@($response['value'])[0]['id']
    }
    catch {
        Write-Verbose "Tenant ID not readable; partner groups are listed as groups: $_"
        $homeTenantId = ''
    }
}

$userIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($assignment in @($assignments) + $eligible) {
    if ($assignment['principal'] -and $assignment['principal']['@odata.type'] -eq '#microsoft.graph.user') {
        [void]$userIds.Add([string]$assignment['principalId'])
    }
}
$userDetails = @{}
if ($userIds.Count -gt 0) {
    $requests = @($userIds | ForEach-Object {
        @{ id = $_; url = '/users/' + [uri]::EscapeDataString($_) + '?$select=id,onPremisesSyncEnabled' }
    })
    try { $userDetails = Invoke-GraphReadBatch -Requests $requests }
    catch { Write-Warning 'Could not resolve user sync state; values remain unknown.' }
}

function ConvertTo-RoleHolderRow {
    param([object]$Assignment, [string]$AssignmentType)
    $principal = $Assignment['principal']
    $organization = [string]$Assignment['principalOrganizationId']

    # Guests and multi-tenant apps have their own object in this tenant. Any other
    # holder from another tenant is a partner's group.
    $memberType = switch ([string]$principal.'@odata.type') {
        '#microsoft.graph.user'             { 'User' }
        '#microsoft.graph.servicePrincipal' { 'ServicePrincipal' }
        default {
            if ($homeTenantId -and $organization -and $organization -ne $homeTenantId) { 'PartnerGroup' }
            elseif ($_ -eq '#microsoft.graph.group') { 'Group' }
            else { $_ }
        }
    }

    # Unavailable evidence stays blank; it must never be reported as a known
    # cloud-only account.
    $onPremSync = ''
    if ($memberType -eq 'User') {
        $detail = $userDetails[[string]$Assignment['principalId']]
        $hasSyncProperty = if ($detail.body -is [System.Collections.IDictionary]) {
            $detail.body.Contains('onPremisesSyncEnabled')
        } else { $detail.body.PSObject.Properties.Name -contains 'onPremisesSyncEnabled' }
        # Graph can explicitly return null for accounts that are not synced.
        # Preserve that meaning, distinguishing it from an omitted property.
        if ($detail -and $detail.status -eq 200 -and $hasSyncProperty) {
            $onPremSync = if ($detail.body.onPremisesSyncEnabled -eq $true) { 'True' } else { 'False' }
        }
    }

    $roleId = [string]$Assignment['roleDefinitionId']
    $scope = [string]$Assignment['directoryScopeId']
    $displayName = [string]$principal.displayName
    [PSCustomObject]@{
        RoleName              = if ($roleNames[$roleId]) { $roleNames[$roleId] } else { $roleId }
        RoleId                = $roleId
        MemberDisplayName     = if ($displayName) { $displayName } else { "$memberType $($Assignment['principalId'])".Trim() }
        MemberUPN             = [string]$principal.userPrincipalName
        MemberType            = $memberType
        MemberId              = [string]$Assignment['principalId']
        OnPremisesSyncEnabled = $onPremSync
        AssignmentType        = $AssignmentType
        Scope                 = if ($scope -and $scope -ne '/') { $scope.TrimStart('/') } else { '' }
        HomeTenantId          = if ($memberType -eq 'PartnerGroup') { $organization } else { '' }
    }
}

$report = @(
    foreach ($assignment in $assignments) { ConvertTo-RoleHolderRow -Assignment $assignment -AssignmentType 'Active' }
    # A role that is activated right now is in both lists; keep both facts.
    foreach ($assignment in $eligible) { ConvertTo-RoleHolderRow -Assignment $assignment -AssignmentType 'Eligible' }
) | Sort-Object -Property RoleName, AssignmentType, MemberDisplayName
$report = @($report)

Write-Verbose "Found $($report.Count) total role assignments"

if ($OutputPath) {
    $report | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported admin role report ($($report.Count) assignments) to $OutputPath"
}
else {
    Write-Output $report
}
