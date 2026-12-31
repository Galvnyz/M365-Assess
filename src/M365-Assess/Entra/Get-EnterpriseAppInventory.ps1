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

    An AI agent with its own identity in Entra ID is one of these service principals. The
    Agent columns add what only its own type returns: the blueprint it is made from, the
    app that created it, its owners and its sponsors. They stay blank for other apps.

    Microsoft Graph also names the organization behind each outside publisher tenant.
    A publisher whose default domain is microsoft.com, or a subdomain of it, is
    Microsoft itself. Without that lookup only the listed Microsoft tenants are known.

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
if (-not (Get-Command -Name Invoke-GraphReadBatch -ErrorAction SilentlyContinue)) {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-GraphReadBatch.ps1')
}

function ConvertTo-AppDate {
    param($Value)
    if (-not $Value) { return '' }
    try { return ([datetimeoffset]$Value).UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    catch { return [string]$Value }
}

function Get-GraphList {
    param([string]$Uri, [switch]$Quiet)
    # Graph returns 100 service principals per page whatever $top says, and a tenant can hold
    # thousands of agent identities, so the usual limit of 100 pages is too low here.
    $params = @{ Uri = $Uri; ExpectCollection = $true; MaxPages = 1000; ErrorAction = 'Stop' }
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
    $shared = @(
        # Microsoft
        'microsoft.com', 'microsoftonline.com', 'microsoftonline.us', 'office.com', 'live.com', 'sharepoint.com', 'powerapps.com', 'botframework.com', 'aka.ms',
        'windows.net', 'azure.com', 'azure.net', 'azurewebsites.net', 'azurestaticapps.net', 'azurefd.net', 'azureedge.net', 'azure-api.net', 'azure-apim.net',
        'azurecontainerapps.io', 'azurecontainer.io', 'trafficmanager.net', 'cloudapp.net'
        # Other hosting
        'amazonaws.com', 'amazoncognito.com', 'amplifyapp.com', 'awsapps.com', 'cloudfront.net', 'google.com', 'appspot.com', 'cloudfunctions.net', 'run.app', 'web.app',
        'firebaseapp.com', 'chromiumapp.org', 'allizom.org', 'herokuapp.com', 'vercel.app', 'netlify.app', 'netlify.com', 'pages.dev', 'workers.dev', 'onrender.com',
        'railway.app', 'fly.dev', 'replit.app', 'ondigitalocean.app', 'github.io', 'github.com', 'gitlab.io', 'gitlab.com', 'readthedocs.io', 'bubbleapps.io',
        'deno.dev', 'surge.sh', 'glitch.me', 'now.sh', 'supabase.co', 'webflow.io', 'wixsite.com', 'wordpress.com', 'myshopify.com'
        # Developer tools and test pages
        'pstmn.io', 'postman.com', 'postman.co', 'getpostman.com', 'insomnia.rest', 'hoppscotch.io', 'swagger.io', 'jwt.ms', 'jwt.io', 'oauth.tools', 'oidcdebugger.com',
        'oauthdebugger.com', 'webhook.site', 'beeceptor.com', 'pipedream.net', 'github.dev', 'gitpod.io', 'codesandbox.io', 'csb.app', 'stackblitz.io', 'webcontainer.io',
        'repl.co', 'replit.dev'
        # Automation services that receive the sign-in for many vendors
        'zapier.com', 'make.com', 'integromat.com', 'n8n.cloud', 'workato.com', 'tray.io', 'ifttt.com'
        # Sign-in services, tunnels and short links
        'auth0.com', 'okta.com', 'oktapreview.com', 'onelogin.com', 'b2clogin.com', 'ciamlogin.com', 'ngrok.io', 'ngrok.app', 'ngrok.dev', 'ngrok-free.app', 'ngrok-free.dev',
        'devtunnels.ms', 'trycloudflare.com', 'loca.lt', 'localtunnel.me', 'localhost.run', 'lhr.life', 'serveo.net', 'nip.io', 'sslip.io', 'lvh.me', 'bit.ly', 'goo.gl', 'tinyurl.com'
    )
    $domains = foreach ($value in $Url) {
        $uri = $null
        if (-not $value -or -not [uri]::TryCreate([string]$value, [System.UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -notin 'http', 'https') { continue }
        $labels = @($uri.DnsSafeHost.ToLowerInvariant() -split '\.' | Where-Object { $_ })
        if ($labels.Count -lt 2 -or $uri.HostNameType -ne 'Dns') { continue }
        # Every tenant has its own name below onmicrosoft.com, as every company has below co.uk.
        $keep = if ($labels.Count -gt 2 -and (($labels[-1].Length -eq 2 -and $labels[-2] -in 'co', 'com', 'org', 'net', 'gov', 'ac', 'edu') -or
                ($labels[-2] -eq 'onmicrosoft' -and $labels[-1] -in 'com', 'us'))) { 3 } else { 2 }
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
                Graph = -not $dataApis[[string]$api['appId']]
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
            $delegated[$holder] = @{ Scopes = [System.Collections.Generic.SortedSet[string]]::new(); UserScopes = [System.Collections.Generic.SortedSet[string]]::new(); Users = [System.Collections.Generic.HashSet[string]]::new() }
        }
        if ($grant['consentType'] -eq 'AllPrincipals') {
            foreach ($scope in ([string]$grant['scope'] -split '\s+')) { if ($scope) { [void]$delegated[$holder].Scopes.Add($scope) } }
        }
        elseif ($grant['principalId']) {
            [void]$delegated[$holder].Users.Add([string]$grant['principalId'])
            foreach ($scope in ([string]$grant['scope'] -split '\s+')) { if ($scope) { [void]$delegated[$holder].UserScopes.Add($scope) } }
        }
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
# The organization behind each outside publisher tenant. A verified domain can't
# be faked, but a display name or an onmicrosoft.com prefix can be anything.
# ------------------------------------------------------------------
# Everyone who registers an app with a personal Microsoft account shares one owner tenant,
# so its name and domain say nothing about the publisher.
$personalAccounts = '9188040d-6c67-4c5b-b112-36a304b66dad'
$publishers = @{ $personalAccounts = @{ Name = 'Personal Microsoft account'; Domain = '' } }
$outsideTenants = @($servicePrincipals | Where-Object { $_['servicePrincipalType'] -notin 'ManagedIdentity', 'ServiceIdentity' -and $_['appId'] -notin $microsoftAppIds } |
        ForEach-Object { [string]$_['appOwnerOrganizationId'] } | Where-Object { $_ -and $_ -ne $tenantId -and $_ -ne $personalAccounts -and $_ -notin $microsoftTenantIds } | Sort-Object -Unique)
if ($tenantId -and $outsideTenants.Count) {
    try {
        $lookups = @($outsideTenants | ForEach-Object { @{ id = $_; url = "/tenantRelationships/findTenantInformationByTenantId(tenantId='$_')" } })
        $found = Invoke-GraphReadBatch -Requests $lookups -WarningAction SilentlyContinue
        foreach ($publisher in $outsideTenants) {
            if ([int]$found[$publisher].status -ne 200) { continue }
            $publishers[$publisher] = @{ Name = [string]$found[$publisher].body.displayName; Domain = ([string]$found[$publisher].body.defaultDomainName).ToLowerInvariant() }
        }
        Write-Verbose "Named $($publishers.Count - 1) of $($outsideTenants.Count) outside publisher tenants"
    }
    # The rows keep the publisher tenant ID, so the inventory is complete without the names.
    catch { Write-Verbose "Could not look up the publisher tenants: $_" }
}

function Get-AppOrigin {
    param([Parameter(Mandatory)]$App)
    $ownerTenant = [string]$App['appOwnerOrganizationId']
    # An Entra agent identity has no publisher tenant. It belongs to the agent that this tenant runs.
    if ($App['servicePrincipalType'] -eq 'ManagedIdentity') { return 'Managed identity' }
    if ($App['servicePrincipalType'] -eq 'ServiceIdentity') { return 'Agent identity' }
    if ([string]$App['appId'] -in $microsoftAppIds -or $ownerTenant -in $microsoftTenantIds -or $publishers[$ownerTenant].Domain -match '^(.+\.)?microsoft\.com$') { return 'Microsoft' }
    if (-not $tenantId -or -not $ownerTenant) { return 'Unknown' }
    if ($ownerTenant -eq $tenantId) { return 'This tenant' }
    return 'Outside publisher'
}

# ------------------------------------------------------------------
# AI agents: the blueprint, the creator and the people who are responsible. Only the typed
# list has them, and Graph expands one relationship per query. Tenants without agents skip it.
# ------------------------------------------------------------------
$agents = @{}
$agentPeople = @{ owners = @{}; sponsors = @{} }
$agentStatus = 'Available'
$appByAppId = @{}
if (@($servicePrincipals | Where-Object { $_['servicePrincipalType'] -eq 'ServiceIdentity' }).Count) {
    foreach ($app in $servicePrincipals) { $appByAppId[[string]$app['appId']] = $app }
    $agentFields = 'id,agentIdentityBlueprintId,createdByAppId,disabledByMicrosoftStatus'
    try {
        foreach ($relation in 'owners', 'sponsors') {
            foreach ($agent in (Get-GraphList -Quiet -Uri "/v1.0/servicePrincipals/microsoft.graph.agentIdentity?`$select=$agentFields&`$expand=$relation")) {
                $agents[[string]$agent['id']] = $agent
                $agentPeople[$relation][[string]$agent['id']] = @(foreach ($person in @($agent[$relation] | Where-Object { $_ })) {
                    $name = @($person['userPrincipalName'], $person['displayName'], $person['id'] | Where-Object { $_ })[0]
                    # An app can own an agent, and a group can sponsor one. Neither is a person.
                    switch -Wildcard ([string]$person['@odata.type']) {
                        '*servicePrincipal' { "$name (app)" }
                        '*group' { "$name (group)" }
                        default { [string]$name }
                    }
                }) -join '; '
            }
        }
        Write-Verbose "Read the details of $($agents.Count) AI agents"
    }
    catch {
        $agentStatus = 'Unavailable'
        Write-Warning "Could not read who is responsible for the AI agents; their owners and sponsors are blank: $_"
    }
}

# ------------------------------------------------------------------
# One row per app
# ------------------------------------------------------------------
$results = foreach ($app in $servicePrincipals) {
    $id = [string]$app['id']
    $appId = [string]$app['appId']
    $owner = [string]$app['appOwnerOrganizationId']
    $publisher = $publishers[$owner]
    $origin = Get-AppOrigin -App $app
    $agent = $agents[$id]
    $blueprintId = if ($agent) { [string]$agent['agentIdentityBlueprintId'] } else { '' }
    $creatorId = if ($agent) { [string]$agent['createdByAppId'] } else { '' }
    $blueprint = if ($blueprintId) { $appByAppId[$blueprintId] }
    $creator = if ($creatorId) { $appByAppId[$creatorId] }
    $blueprintGrants = @(if ($blueprint -and $appGrants.ContainsKey([string]$blueprint['id'])) { $appGrants[[string]$blueprint['id']] })

    # The publisher's default domain comes first; the app's own addresses add what else it uses.
    $domains = @(if ($origin -eq 'Outside publisher') { $publisher.Domain; Get-AppDomain -Url (@($app['homepage']) + @($app['replyUrls'])) })
    $grants = @(if ($appGrants.ContainsKey($id)) { $appGrants[$id] })
    $consent = $delegated[$id]
    $scopes = @(if ($consent) { $consent.Scopes })
    $userCount = if ($consent) { $consent.Users.Count } else { 0 }
    $tier = if (-not $appGrantsRead) { '' }
    # The Tier 0 paths are Graph's. SharePoint has a User.ReadWrite.All too, and it only reaches user profiles.
    elseif (@($grants | Where-Object { $_.Graph -and $_.Name -in $tier0 }).Count) { 'Tier 0' }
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
        PublisherName          = [string]$publisher.Name
        VerifiedPublisher      = [string]$app['verifiedPublisher'].displayName
        Domains                = @($domains | Where-Object { $_ } | Select-Object -Unique) -join '; '
        Enabled                = $app['accountEnabled']
        PermissionTier         = $tier
        ApplicationPermissions = @($grants.Label | Where-Object { $_ } | Sort-Object -Unique) -join '; '
        DelegatedPermissions   = $scopes -join '; '
        UserConsents           = if ($delegatedRead) { $userCount } else { '' }
        UserConsentPermissions = if ($consent) { @($consent.UserScopes) -join '; ' } else { '' }
        DirectoryRoles         = if ($directoryRoles.ContainsKey($id)) { @($directoryRoles[$id]) -join '; ' } else { '' }
        CreatedDateTime        = ConvertTo-AppDate -Value $app['createdDateTime']
        FirstGrantDateTime     = [string](@($grants.Date | Where-Object { $_ } | Sort-Object) | Select-Object -First 1)
        LastSignInDateTime     = if ($signIns) { ConvertTo-AppDate -Value $signIns[$appId] } else { '' }
        SignInDataStatus       = if ($signIns) { 'Available' } else { 'Unavailable' }
        IsAssessmentApp        = [bool]($assessmentAppId -and $appId -eq $assessmentAppId)
        ObjectId               = $id
        AgentBlueprint         = if ($blueprint) { [string]$blueprint['displayName'] } else { $blueprintId }
        AgentBlueprintOrigin   = if ($blueprint) { Get-AppOrigin -App $blueprint } else { '' }
        # An agent can inherit what its blueprint holds. Graph does not say on the agent whether it does.
        AgentBlueprintAccess   = @($blueprintGrants.Label | Where-Object { $_ } | Sort-Object -Unique) -join '; '
        AgentCreatedBy         = if ($creator) { [string]$creator['displayName'] } else { $creatorId }
        AgentOwners            = [string]$agentPeople['owners'][$id]
        AgentSponsors          = [string]$agentPeople['sponsors'][$id]
        AgentMicrosoftStatus   = if ($agent) { [string]$agent['disabledByMicrosoftStatus'] } else { '' }
        AgentDataStatus        = if ($origin -eq 'Agent identity') { $agentStatus } else { '' }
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
