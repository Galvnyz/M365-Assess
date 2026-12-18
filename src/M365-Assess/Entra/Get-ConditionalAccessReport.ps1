<#
.SYNOPSIS
    Reports all Conditional Access policies in the Entra ID tenant.
.DESCRIPTION
    Queries Microsoft Graph for every Conditional Access policy and produces a
    flattened report showing policy state, conditions, grant controls, and session
    controls. Essential for reviewing Zero Trust posture and identifying policy gaps
    during security assessments.

    Requires Microsoft.Graph.Identity.SignIns and Policy.Read.All. Name lookups
    for referenced identities and apps use available read permissions. Unresolved
    references retain their original IDs in the report.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'Policy.Read.All'
    PS> .\Entra\Get-ConditionalAccessReport.ps1

    Displays all Conditional Access policies with their configuration details.
.EXAMPLE
    PS> .\Entra\Get-ConditionalAccessReport.ps1 -OutputPath '.\ca-policies.csv'

    Exports Conditional Access policy details to CSV.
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

# Ensure required Graph submodule is loaded (PS 7.x does not auto-import)
Import-Module -Name Microsoft.Graph.Identity.SignIns -ErrorAction Stop
if (-not (Get-Command -Name Invoke-GraphReadBatch -ErrorAction SilentlyContinue)) {
    . "$PSScriptRoot/../Common/Invoke-SafeGraphRequest.ps1"
    . "$PSScriptRoot/../Common/Invoke-GraphReadBatch.ps1"
}

# Retrieve all Conditional Access policies
try {
    Write-Verbose "Retrieving Conditional Access policies..."
    $policies = Get-MgIdentityConditionalAccessPolicy -All
}
catch {
    Write-Error "Failed to retrieve Conditional Access policies: $_"
    return
}

# SDK getters instantiate empty guest, device, flow and application-filter
# objects even when Graph omitted them. Read the wire representation first so
# those placeholders cannot create exclusions or make every policy conditional.
$allPolicies = @(foreach ($policy in $policies) {
    if ($policy.PSObject.Methods['ToJsonString']) {
        $policy.ToJsonString() | ConvertFrom-Json -DateKind String
    } else { $policy }
})
Write-Verbose "Processing $($allPolicies.Count) Conditional Access policies..."

if ($allPolicies.Count -eq 0) {
    Write-Verbose "No Conditional Access policies found"
    return
}

# Keep object IDs for comparisons. Names are optional display hints only.
$guidPattern = '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
$lookup = @{}
foreach ($p in $allPolicies) {
    $u = $p.Conditions.Users
    foreach ($kind in 'Users', 'Groups', 'Roles') {
        foreach ($id in @($u."Include$kind"; $u."Exclude$kind")) {
            if ($id -notmatch $guidPattern) { continue }
            $path = if ($kind -eq 'Roles') { 'directoryRoleTemplates' } else { $kind.ToLowerInvariant() }
            $field = if ($kind -eq 'Users') { 'userPrincipalName' } else { 'displayName' }
            $lookup[$id] = @{ id = $id; url = "/$path/$id" + '?$select=id,' + $field }
        }
    }
    $apps = $p.Conditions.Applications
    foreach ($id in @($apps.IncludeApplications; $apps.ExcludeApplications)) {
        if ($id -match $guidPattern) {
            $lookup[$id] = @{ id = $id; url = "/servicePrincipals(appId='$id')" + '?$select=appId,displayName' }
        }
    }
    $locations = $p.Conditions.Locations
    foreach ($id in @($locations.IncludeLocations; $locations.ExcludeLocations)) {
        if ($id -match $guidPattern) {
            $lookup[$id] = @{ id = $id; url = "/identity/conditionalAccess/namedLocations/$id" + '?$select=id,displayName' }
        }
    }
}
$names = @{}
if ($lookup.Count) {
    try {
        $responses = Invoke-GraphReadBatch -Requests @($lookup.Values)
        foreach ($id in $lookup.Keys) {
            $response = $responses[$id]
            if ($response.status -eq 200) {
                $label = $response.body.userPrincipalName ?? $response.body.displayName
                if ($label) { $names[$id] = $label }
            }
        }
    } catch { Write-Warning 'Policy name lookup failed. Retaining the original object IDs.' }
}

# Helper: resolve user IDs to display names (UPN for GUIDs, pass-through for 'All'/'GuestsOrExternalUsers')
function Resolve-UserDisplay {
    param([string[]]$UserIds)
    if (-not $UserIds) { return '' }
    $resolved = foreach ($uid in $UserIds) {
        if ($names.ContainsKey($uid)) { $names[$uid] } else { $uid }
    }
    ($resolved | Sort-Object) -join '; '
}

$report = foreach ($policy in $allPolicies) {
    # Flatten included users (resolve GUIDs to UPN)
    $includeUsers = Resolve-UserDisplay -UserIds $policy.Conditions.Users.IncludeUsers

    # Flatten excluded users (resolve GUIDs to UPN)
    $excludeUsers = Resolve-UserDisplay -UserIds $policy.Conditions.Users.ExcludeUsers

    # Flatten included applications
    $includeApps = if ($policy.Conditions.Applications.IncludeApplications) {
        ($policy.Conditions.Applications.IncludeApplications | Sort-Object) -join '; '
    }
    else {
        ''
    }

    # Flatten grant controls
    $grantControls = if ($policy.GrantControls.BuiltInControls) {
        $controlsList = @($policy.GrantControls.BuiltInControls)
        $operator = $policy.GrantControls.Operator
        if ($controlsList.Count -gt 1 -and $operator) {
            ($controlsList -join " $operator ")
        }
        else {
            $controlsList -join '; '
        }
    }
    else {
        ''
    }

    # Flatten session controls
    $sessionControlsList = @()
    if ($policy.SessionControls.SignInFrequency.IsEnabled) {
        $freq = $policy.SessionControls.SignInFrequency
        $sessionControlsList += if ($freq.FrequencyInterval -eq 'everyTime') { 'Sign-in frequency · Every time' }
                                else { "SignInFrequency: $($freq.Value) $($freq.Type)" }
    }
    if ($policy.SessionControls.PersistentBrowser.IsEnabled) {
        $sessionControlsList += "PersistentBrowser: $($policy.SessionControls.PersistentBrowser.Mode)"
    }
    if ($policy.SessionControls.CloudAppSecurity.IsEnabled) {
        $sessionControlsList += "CloudAppSecurity: $($policy.SessionControls.CloudAppSecurity.CloudAppSecurityType)"
    }
    if ($policy.SessionControls.ApplicationEnforcedRestrictions.IsEnabled) {
        $sessionControlsList += "AppEnforcedRestrictions"
    }
    if ($policy.SessionControls.SecureSignInSession.IsEnabled) { $sessionControlsList += 'Token protection' }
    $sessionControls = $sessionControlsList -join '; '

    # The flattened columns cannot distinguish a missing assignment from All,
    # or an OR grant from two cumulative requirements. Keep a versioned snapshot
    # in the private source table for the offline policy review.
    $c = $policy.Conditions
    $g = $policy.GrantControls
    $assignments = [ordered]@{}
    foreach ($kind in 'Users', 'Groups', 'Roles') {
        foreach ($side in 'include', 'exclude') {
            $key = "$side$kind"
            $assignments[$key] = @($c.Users.$key | Where-Object { $_ })
        }
    }
    $restrictions = [ordered]@{}
    $modeled = 'users','applications','clientAppTypes','platforms','locations','signInRiskLevels','userRiskLevels'
    $fields = if ($c -is [System.Collections.IDictionary]) { $c.Keys } elseif ($c) { $c.PSObject.Properties.Name }
    foreach ($key in $fields) {
        if ($key -notin $modeled -and $key -notlike '@*' -and $c.$key) { $restrictions[$key] = $c.$key }
    }
    if ($c.Applications.ApplicationFilter) { $restrictions.applicationFilter = $c.Applications.ApplicationFilter }
    $detail = [ordered]@{
        version = 1
        id = $policy.Id
        assignments = $assignments
        includeGuests = $c.Users.IncludeGuestsOrExternalUsers
        excludeGuests = $c.Users.ExcludeGuestsOrExternalUsers
        includeApps = @($c.Applications.IncludeApplications | Where-Object { $_ })
        excludeApps = @($c.Applications.ExcludeApplications | Where-Object { $_ })
        userActions = @($c.Applications.IncludeUserActions | Where-Object { $_ })
        contexts = @($c.Applications.IncludeAuthenticationContextClassReferences | Where-Object { $_ })
        clients = @($c.ClientAppTypes | Where-Object { $_ })
        platforms = @($c.Platforms.IncludePlatforms | Where-Object { $_ })
        excludePlatforms = @($c.Platforms.ExcludePlatforms | Where-Object { $_ })
        locations = @($c.Locations.IncludeLocations | Where-Object { $_ })
        excludeLocations = @($c.Locations.ExcludeLocations | Where-Object { $_ })
        signInRisk = @($c.SignInRiskLevels | Where-Object { $_ })
        userRisk = @($c.UserRiskLevels | Where-Object { $_ })
        restrictions = $restrictions
        controls = @($g.BuiltInControls | Where-Object { $_ })
        operator = $g.Operator
        strength = $g.AuthenticationStrength.DisplayName ?? $g.AuthenticationStrength.Id
        strengthId = $g.AuthenticationStrength.Id
        strengthRequirement = $g.AuthenticationStrength.RequirementsSatisfied
        terms = @($g.TermsOfUse | Where-Object { $_ })
        custom = @($g.CustomAuthenticationFactors | Where-Object { $_ })
    }
    $references = @(
        foreach ($values in $assignments.Values) { $values }
        $detail.includeApps
        $detail.excludeApps
        $detail.locations
        $detail.excludeLocations
    )
    $detail.labels = @(foreach ($id in $references) {
        if ($names.ContainsKey($id)) { @{ id = $id; name = $names[$id] } }
    })
    [PSCustomObject]@{
        DisplayName         = $policy.DisplayName
        State               = $policy.State
        CreatedDateTime     = $policy.CreatedDateTime
        ModifiedDateTime    = $policy.ModifiedDateTime
        IncludeUsers        = $includeUsers
        ExcludeUsers        = $excludeUsers
        IncludeApplications = $includeApps
        GrantControls       = $grantControls
        SessionControls     = $sessionControls
        PolicyDetails       = ($detail | ConvertTo-Json -Depth 10 -Compress -EnumsAsStrings)
    }
}

$report = @($report) | Sort-Object -Property DisplayName

Write-Verbose "Found $($report.Count) Conditional Access policies"

if ($OutputPath) {
    $report | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported Conditional Access report ($($report.Count) policies) to $OutputPath"
}
else {
    Write-Output $report
}
