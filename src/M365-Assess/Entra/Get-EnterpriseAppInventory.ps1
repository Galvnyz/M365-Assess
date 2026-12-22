<#
.SYNOPSIS
    Lists every enterprise application with its publisher, access and dates.
.DESCRIPTION
    Records one row per service principal in the tenant: who publishes it, when it
    was added, when an administrator first granted it an application permission,
    which permissions and directory roles it holds, and when it last signed in.
    The report uses these rows to date an app and to tie it to an outside party.

    Dates come from three places, and each column stays blank when Graph does not
    return its source:
      - CreatedDateTime is when the app was added to this tenant. For an outside
        app that is the first consent or sign-in.
      - FirstGrantDateTime is the oldest application permission the app holds now.
        Graph records no date for delegated consent.
      - LastSignInDateTime needs the beta sign-in activity report, which is not
        offered in US Government L4/L5 or China. SignInDataStatus says whether it
        was read, so "no sign-in" is never inferred from missing data.

    Requires Application.Read.All, Directory.Read.All, RoleManagement.Read.Directory
    and AuditLog.Read.All (read-only, already in the Identity scope).
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Entra\Get-EnterpriseAppInventory.ps1 -OutputPath '.\enterprise-apps.csv'

    Exports one row per enterprise application to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

if (-not (Assert-GraphConnection)) { return }
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath 'EntraHelpers.ps1')

function ConvertTo-AppDate {
    param($Value)
    if (-not $Value) { return '' }
    try { return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    catch { return [string]$Value }
}

function Get-GraphList {
    param([string]$Uri, [switch]$Quiet)
    $params = @{ Uri = $Uri; ExpectCollection = $true; ErrorAction = 'Stop' }
    # The caller explains the failure itself, or has a fallback.
    if ($Quiet) { $params['WarningAction'] = 'SilentlyContinue' }
    $response = Invoke-SafeGraphRequest @params
    return @($response['value'] | Where-Object { $_ })
}

function Get-AppDomain {
    # The publisher's own domains, taken from the app's home page and sign-in addresses.
    # They tie an app to the guests and mail of the same outside party. Hosting and sign-in
    # services are left out, because many unrelated publishers share them.
    param([object[]]$Url)
    $shared = 'microsoft.com', 'microsoftonline.com', 'microsoftonline.us', 'windows.net', 'azure.com', 'azure.net', 'azurewebsites.net', 'azurestaticapps.net',
    'azurefd.net', 'azure-api.net', 'cloudapp.net', 'office.com', 'sharepoint.com', 'powerapps.com', 'live.com', 'amazonaws.com', 'amazoncognito.com', 'cloudfront.net',
    'herokuapp.com', 'appspot.com', 'github.io', 'github.com', 'vercel.app', 'netlify.app', 'ngrok.io', 'auth0.com', 'okta.com', 'google.com', 'firebaseapp.com'
    $domains = foreach ($value in $Url) {
        $uri = $null
        if (-not $value -or -not [uri]::TryCreate([string]$value, [System.UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -notin 'http', 'https') { continue }
        $labels = @($uri.DnsSafeHost.ToLowerInvariant() -split '\.' | Where-Object { $_ })
        if ($labels.Count -lt 2 -or $uri.HostNameType -ne 'Dns') { continue }
        $keep = if ($labels.Count -gt 2 -and $labels[-1].Length -eq 2 -and $labels[-2] -in 'co', 'com', 'org', 'net', 'gov', 'ac', 'edu') { 3 } else { 2 }
        $domain = $labels[(-$keep)..-1] -join '.'
        if ($domain -notin $shared) { $domain }
    }
    return @($domains | Sort-Object -Unique)
}

# ------------------------------------------------------------------
# Permission tiers and Microsoft's own apps
# ------------------------------------------------------------------
$controlsPath = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls'
$tiers = Get-Content -Raw -Path (Join-Path $controlsPath 'tier0-permissions.json') | ConvertFrom-Json
$tier0 = @($tiers.permissions.permission)
# full_access_as_app is the Exchange counterpart of reading and writing all mail.
$tier1 = @($tiers.tier1DataAccess) + 'full_access_as_app'
$allowlist = Get-Content -Raw -Path (Join-Path $controlsPath 'microsoft-first-party-appids.json') | ConvertFrom-Json
$microsoftAppIds = @($allowlist.appIds.appId)
$microsoftTenantIds = @($allowlist.ownerTenantIds.id)

# ------------------------------------------------------------------
# Service principals. Graph returns createdDateTime, but its reference does not
# list the property, so a refusal costs the dates and not the inventory.
# ------------------------------------------------------------------
$fields = 'id,appId,displayName,appOwnerOrganizationId,servicePrincipalType,accountEnabled,verifiedPublisher,homepage,replyUrls'
try {
    $servicePrincipals = @(Get-GraphList -Quiet -Uri "/v1.0/servicePrincipals?`$select=$fields,createdDateTime&`$top=999")
}
catch {
    Write-Verbose "Created dates not readable, listing apps without them: $_"
    try { $servicePrincipals = @(Get-GraphList -Uri "/v1.0/servicePrincipals?`$select=$fields&`$top=999") }
    catch {
        Write-Error "Failed to retrieve enterprise applications: $_"
        return
    }
}

$tenantId = ''
try { $tenantId = [string]@(Get-GraphList -Uri '/v1.0/organization?$select=id')[0]['id'] }
catch { Write-Warning "Could not read the tenant ID; the publisher of each app is not classified: $_" }

$assessmentAppId = ''
$cloud = ''
try {
    $context = Get-MgContext -ErrorAction Stop
    $cloud = [string]$context.Environment
    if ([string]$context.AuthType -eq 'AppOnly') { $assessmentAppId = [string]$context.ClientId }
}
catch { Write-Verbose "Could not read the Graph context: $($_.Exception.Message)" }

# ------------------------------------------------------------------
# Last sign-in, one row per app that has recorded activity
# ------------------------------------------------------------------
$signIns = $null
try {
    $rows = @(Get-GraphList -Quiet -Uri '/beta/reports/servicePrincipalSignInActivities')
    $signIns = @{}
    foreach ($row in $rows) { $signIns[[string]$row['appId']] = $row['lastSignInActivity']['lastSignInDateTime'] }
}
catch {
    if ($cloud -in 'USGov', 'USGovDoD', 'China') { Write-Verbose "The app sign-in report is not offered in the $cloud cloud" }
    else { Write-Warning "Could not read app sign-in activity; last sign-in dates are missing: $_" }
}

# ------------------------------------------------------------------
# Application permissions, read from the APIs that hold tenant data
# ------------------------------------------------------------------
$appGrants = @{}
$appGrantsRead = $true
$dataApis = [ordered]@{
    '00000003-0000-0000-c000-000000000000' = ''
    '00000002-0000-0ff1-ce00-000000000000' = ' (Exchange Online)'
    '00000003-0000-0ff1-ce00-000000000000' = ' (SharePoint Online)'
}
try {
    $idList = "'$(@($dataApis.Keys) -join "','")'"
    foreach ($api in (Get-GraphList -Uri "/v1.0/servicePrincipals?`$filter=appId in ($idList)&`$select=id,appId,appRoles")) {
        $roleNames = @{}
        foreach ($role in @($api['appRoles'])) { if ($role) { $roleNames[[string]$role['id']] = [string]$role['value'] } }
        foreach ($grant in (Get-GraphList -Uri "/v1.0/servicePrincipals/$($api['id'])/appRoleAssignedTo?`$top=999")) {
            $holder = [string]$grant['principalId']
            if (-not $appGrants.ContainsKey($holder)) { $appGrants[$holder] = [System.Collections.Generic.List[object]]::new() }
            $roleName = $roleNames[[string]$grant['appRoleId']]
            $appGrants[$holder].Add(@{
                Name  = if ($roleName) { $roleName } else { [string]$grant['appRoleId'] }
                Label = "$(if ($roleName) { $roleName } else { [string]$grant['appRoleId'] })$($dataApis[[string]$api['appId']])"
                Date  = ConvertTo-AppDate -Value $grant['createdDateTime']
            })
        }
    }
}
catch {
    $appGrantsRead = $false
    Write-Warning "Could not read application permissions; permission columns are blank: $_"
}

# ------------------------------------------------------------------
# Delegated permissions: consented for everyone, or by single users
# ------------------------------------------------------------------
$delegated = @{}
$delegatedRead = $true
try {
    foreach ($grant in (Get-GraphList -Uri '/v1.0/oauth2PermissionGrants?$top=999')) {
        $holder = [string]$grant['clientId']
        if (-not $delegated.ContainsKey($holder)) {
            $delegated[$holder] = @{ Scopes = [System.Collections.Generic.SortedSet[string]]::new(); Users = [System.Collections.Generic.HashSet[string]]::new() }
        }
        if ($grant['consentType'] -eq 'AllPrincipals') {
            foreach ($scope in ([string]$grant['scope'] -split '\s+')) { if ($scope) { [void]$delegated[$holder].Scopes.Add($scope) } }
        }
        elseif ($grant['principalId']) { [void]$delegated[$holder].Users.Add([string]$grant['principalId']) }
    }
}
catch {
    $delegatedRead = $false
    Write-Warning "Could not read delegated permissions; delegated columns are blank: $_"
}

# ------------------------------------------------------------------
# Directory roles held by an app
# ------------------------------------------------------------------
$directoryRoles = @{}
try {
    $definitions = @{}
    foreach ($role in (Get-GraphList -Uri '/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName')) {
        $definitions[[string]$role['id']] = [string]$role['displayName']
    }
    $roleAssignments = @(Get-GraphList -Uri '/v1.0/roleManagement/directory/roleAssignments?$top=999')
    # Only the roles that apps hold need a name here.
    $appIds = [System.Collections.Generic.HashSet[string]]::new([string[]]@($servicePrincipals | ForEach-Object { [string]$_['id'] }))
    $unlisted = Get-UnlistedRoleName -Known $definitions -RoleId @($roleAssignments | Where-Object { $appIds.Contains([string]$_['principalId']) } | ForEach-Object { [string]$_['roleDefinitionId'] })
    foreach ($roleId in $unlisted.Keys) { $definitions[$roleId] = $unlisted[$roleId] }
    foreach ($assignment in $roleAssignments) {
        $holder = [string]$assignment['principalId']
        if (-not $directoryRoles.ContainsKey($holder)) { $directoryRoles[$holder] = [System.Collections.Generic.SortedSet[string]]::new() }
        $roleId = [string]$assignment['roleDefinitionId']
        [void]$directoryRoles[$holder].Add($(if ($definitions[$roleId]) { $definitions[$roleId] } else { $roleId }))
    }
}
catch { Write-Warning "Could not read directory roles; the DirectoryRoles column is blank: $_" }

# ------------------------------------------------------------------
# One row per app
# ------------------------------------------------------------------
$results = foreach ($app in $servicePrincipals) {
    $id = [string]$app['id']
    $appId = [string]$app['appId']
    $owner = [string]$app['appOwnerOrganizationId']
    # An Entra agent identity has no publisher tenant. It belongs to the agent that this tenant runs.
    $origin = if ($app['servicePrincipalType'] -eq 'ManagedIdentity') { 'Managed identity' }
    elseif ($app['servicePrincipalType'] -eq 'ServiceIdentity') { 'Agent identity' }
    elseif ($appId -in $microsoftAppIds -or $owner -in $microsoftTenantIds) { 'Microsoft' }
    elseif (-not $tenantId -or -not $owner) { 'Unknown' }
    elseif ($owner -eq $tenantId) { 'This tenant' }
    else { 'Outside publisher' }

    $grants = @(if ($appGrants.ContainsKey($id)) { $appGrants[$id] })
    $consent = $delegated[$id]
    $scopes = @(if ($consent) { $consent.Scopes })
    $userCount = if ($consent) { $consent.Users.Count } else { 0 }
    $tier = if (-not $appGrantsRead) { '' }
    elseif (@($grants | Where-Object { $_.Name -in $tier0 }).Count) { 'Tier 0' }
    elseif (@($grants | Where-Object { $_.Name -in $tier1 }).Count) { 'Tier 1' }
    elseif ($grants.Count) { 'Other' }
    elseif (-not $delegatedRead) { '' }
    elseif ($scopes.Count -or $userCount) { 'Delegated only' }
    else { 'None' }

    [PSCustomObject]@{
        DisplayName            = $app['displayName']
        AppId                  = $appId
        Origin                 = $origin
        PublisherTenantId      = $owner
        VerifiedPublisher      = [string]$app['verifiedPublisher'].displayName
        Domains                = if ($origin -eq 'Outside publisher') { (Get-AppDomain -Url (@($app['homepage']) + @($app['replyUrls']))) -join '; ' } else { '' }
        Enabled                = $app['accountEnabled']
        PermissionTier         = $tier
        ApplicationPermissions = @($grants.Label | Where-Object { $_ } | Sort-Object -Unique) -join '; '
        DelegatedPermissions   = $scopes -join '; '
        UserConsents           = if ($delegatedRead) { $userCount } else { '' }
        DirectoryRoles         = if ($directoryRoles.ContainsKey($id)) { @($directoryRoles[$id]) -join '; ' } else { '' }
        CreatedDateTime        = ConvertTo-AppDate -Value $app['createdDateTime']
        FirstGrantDateTime     = [string](@($grants.Date | Where-Object { $_ } | Sort-Object) | Select-Object -First 1)
        LastSignInDateTime     = if ($signIns) { ConvertTo-AppDate -Value $signIns[$appId] } else { '' }
        SignInDataStatus       = if ($signIns) { 'Available' } else { 'Unavailable' }
        IsAssessmentApp        = [bool]($assessmentAppId -and $appId -eq $assessmentAppId)
        ObjectId               = $id
    }
}
# Apps from outside come first. A tenant can hold thousands of Microsoft apps and agent identities.
$originOrder = 'Outside publisher', 'Unknown', 'This tenant', 'Managed identity', 'Agent identity', 'Microsoft'
$results = @($results | Sort-Object -Property { $originOrder.IndexOf($_.Origin) }, DisplayName)

Write-Verbose "Enterprise app inventory: $($results.Count) apps"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Output "Exported enterprise app inventory ($($results.Count) apps) to $OutputPath"
}
else {
    Write-Output $results
}
