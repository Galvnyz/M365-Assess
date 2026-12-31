<#
.SYNOPSIS
    Evaluates enterprise application and service principal security posture in Entra ID.
.DESCRIPTION
    Queries Microsoft Graph for service principals, their credentials, application role
    assignments, delegated permissions, and managed identity configurations. Identifies
    risky permission patterns including foreign apps with dangerous permissions, stale
    credentials, excessive permission counts, and managed identity over-provisioning.

    Requires an active Microsoft Graph connection with Application.Read.All,
    Directory.Read.All permissions (read-only, already in Identity scope).
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph
    PS> .\Entra\Get-EntAppSecurityConfig.ps1

    Displays enterprise app security configuration results.
.EXAMPLE
    PS> .\Entra\Get-EntAppSecurityConfig.ps1 -OutputPath '.\entapp-security-config.csv'

    Exports the enterprise app security config to CSV.
.NOTES
    Author:  Daren9m
    Checks inspired by EntraFalcon (Compass Security) enterprise app audit patterns.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

# Continue on errors: enterprise app checks span multiple Graph endpoints and
# partial results are more useful than aborting on the first inaccessible API.
$ErrorActionPreference = 'Continue'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\Invoke-GraphReadBatch.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# Dangerous permissions -- loaded from tiered classification file
# ------------------------------------------------------------------
$_controlsPath = Join-Path -Path (Split-Path -Parent $_scriptDir) -ChildPath 'controls'
$_tier0Path = Join-Path -Path $_controlsPath -ChildPath 'tier0-permissions.json'
$_tierData = $null
if (Test-Path -Path $_tier0Path) {
    $_tierData = Get-Content -Path $_tier0Path -Raw | ConvertFrom-Json
}

# Tier 0: Global Admin escalation paths (41 permissions)
$tier0AppPermissions = if ($_tierData) {
    @($_tierData.permissions | ForEach-Object { $_.permission })
} else {
    @('RoleManagement.ReadWrite.Directory', 'AppRoleAssignment.ReadWrite.All', 'Application.ReadWrite.All',
      'Directory.ReadWrite.All', 'User.ReadWrite.All', 'Group.ReadWrite.All')
}

# Tier 1: High-impact data access (no escalation path)
$tier1AppPermissions = if ($_tierData) {
    @($_tierData.tier1DataAccess)
} else {
    @('Mail.ReadWrite', 'Mail.Send', 'Files.ReadWrite.All', 'Sites.FullControl.All')
}

# Application permissions that read everyone's mail, chats or files (#1411)
$readsEveryonePermissions = if ($_tierData) {
    @($_tierData.readsEveryone)
} else {
    @('Mail.Read', 'Mail.ReadWrite', 'Files.Read.All', 'Files.ReadWrite.All', 'Sites.Read.All', 'Sites.ReadWrite.All', 'Sites.FullControl.All')
}

# Combined list for backward-compatible checks
$dangerousAppPermissions = $tier0AppPermissions + $tier1AppPermissions

$dangerousDelegatedPermissions = @(
    'Directory.ReadWrite.All'
    'RoleManagement.ReadWrite.Directory'
    'Mail.ReadWrite'
    'Files.ReadWrite.All'
    'User.ReadWrite.All'
    'AppRoleAssignment.ReadWrite.All'
    # Every SharePoint site, by the names of Graph and of SharePoint itself (#1497)
    'Sites.FullControl.All'
    'Sites.Manage.All'
    'Sites.ReadWrite.All'
    'AllSites.FullControl'
    'AllSites.Manage'
    'AllSites.Write'
)

# ------------------------------------------------------------------
# Microsoft first-party app allowlist (#1001)
# Known Microsoft first-party apps (e.g. Modern Workplace Management / Windows
# Autopatch) hold privileged Graph permissions by design. They are classified
# separately from genuine third-party foreign apps so they do not generate
# false-investigation noise. AppId is the primary signal (stable); owner-tenant
# is the secondary. Data lives in controls/microsoft-first-party-appids.json so
# new AppIds need no code change. Previously this allowlist was consumed only by
# ENTRA-ENTAPP-020; it is now hoisted here for reuse across the foreign-app checks.
# ------------------------------------------------------------------
$msFirstPartyAppIds = @()
$msFirstPartyTenantIds = @()
$_allowlistPath = Join-Path -Path $_controlsPath -ChildPath 'microsoft-first-party-appids.json'
if (Test-Path -Path $_allowlistPath) {
    try {
        $_allowlist = Get-Content -Raw -Path $_allowlistPath | ConvertFrom-Json
        $msFirstPartyAppIds    = @($_allowlist.appIds         | ForEach-Object { $_.appId })
        $msFirstPartyTenantIds = @($_allowlist.ownerTenantIds | ForEach-Object { $_.id })
    }
    catch {
        Write-Warning "Could not parse microsoft-first-party-appids.json: $($_.Exception.Message). Falling back to inline tenant-ID allowlist."
    }
}
# Fallback if the JSON file is missing (e.g., partial install): keep the
# historical 4-tenant allowlist so first-party detection still works.
if ($msFirstPartyTenantIds.Count -eq 0) {
    $msFirstPartyTenantIds = @(
        'f8cdef31-a31e-4b4a-93e4-5f571e91255a',
        '72f988bf-86f1-41af-91ab-2d7cd011db47',
        'ea8a4392-515e-481f-879e-6571ff2a8a36',
        'cdc5aeea-15c5-4db6-b079-fcadd2505dc2'
    )
}

# Helper: is this service principal a known Microsoft first-party app?
function Test-MicrosoftFirstPartyApp {
    param($ServicePrincipal)
    return (($ServicePrincipal['appId'] -in $msFirstPartyAppIds) -or
            ($ServicePrincipal['appOwnerOrganizationId'] -in $msFirstPartyTenantIds))
}

# Helper: describe an app that has not signed in since the cutoff, as
# "DisplayName (last sign-in yyyy-MM-dd)". Returns nothing for an app that has,
# so ENTAPP-002 and -019 judge inactivity the same way (#1282).
$signInInactiveDays = 90
function Get-InactiveAppLabel {
    param($ServicePrincipal, [hashtable]$SignInByAppId, [datetime]$Cutoff)
    $lastSignIn = $SignInByAppId[[string]$ServicePrincipal['appId']]
    if (-not $lastSignIn) { return "$($ServicePrincipal['displayName']) (no recorded sign-in)" }
    if ([datetime]$lastSignIn -lt $Cutoff) {
        return "$($ServicePrincipal['displayName']) (last sign-in $(([datetime]$lastSignIn).ToString('yyyy-MM-dd')))"
    }
}

# Helper: the first ten entries for CurrentValue. Evidence holds the full list, and
# its AppIds let the report open the matching rows of 06b-Enterprise-Apps.csv (#1319).
function Get-AppListText {
    param([string[]]$App)
    "$(@($App | Sort-Object | Select-Object -First 10) -join '; ')$(if ($App.Count -gt 10) { "; and $($App.Count - 10) more" })"
}

# Helper: classify an SP's Graph application-permission grants into tier0/tier1
# finding strings ("DisplayName: Permission"). Reads the cached permission maps,
# so it makes zero additional Graph calls per SP.
function Get-SpTierPermissionFindings {
    param($ServicePrincipal)
    $tier0 = @()
    $tier1 = @()
    foreach ($role in (Get-SpAppRoleAssignments -SpId $ServicePrincipal['id'])) {
        $permId = $role['appRoleId']
        if ($permId -and $graphPermissionMap.ContainsKey($permId)) {
            $permName = $graphPermissionMap[$permId].Name
            if ($permName -in $tier0AppPermissions) {
                $tier0 += "$($ServicePrincipal['displayName']): $permName"
            }
            elseif ($permName -in $tier1AppPermissions) {
                $tier1 += "$($ServicePrincipal['displayName']): $permName"
            }
        }
    }
    return @{ Tier0 = @($tier0); Tier1 = @($tier1) }
}

# Helper: third-party apps whose application permissions reach everyone's mail,
# chats or files, joined with their last sign-in. The report uses it to show which
# outside apps can take data out and are in use.
function Get-DataReaderApp {
    param([object[]]$ServicePrincipal)
    foreach ($sp in $ServicePrincipal) {
        $names = @(foreach ($role in (Get-SpAppRoleAssignments -SpId $sp['id'])) {
                $permId = $role['appRoleId']
                if ($permId -and $graphPermissionMap.ContainsKey($permId) -and $graphPermissionMap[$permId].Name -in $readsEveryonePermissions) { $graphPermissionMap[$permId].Name }
            })
        if ($names.Count -eq 0) { continue }
        $lastSignIn = if ($spSignInByAppId) { $spSignInByAppId[[string]$sp['appId']] }
        [ordered]@{
            Name            = [string]$sp['displayName']
            AppId           = [string]$sp['appId']
            PublisherTenant = [string]$sp['appOwnerOrganizationId']
            Permissions     = @($names | Sort-Object -Unique)
            LastSignIn      = $(if ($lastSignIn) { ([datetime]$lastSignIn).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '' })
            IsAssessmentApp = [bool]($assessmentAppId -and [string]$sp['appId'] -eq $assessmentAppId)
        }
    }
}

# ------------------------------------------------------------------
# Evidence dependencies (#1048): which checks rest on which fetch. When a
# fetch fails its checks are registered as evidence gaps, and the shared
# Add-Setting reports them Unknown instead of scoring the empty stand-in.
# ------------------------------------------------------------------
$entAppChecksBy = @{
    # Foreign-app partition needs the tenant ID
    Organization       = @('ENTRA-ENTAPP-003', 'ENTRA-ENTAPP-011', 'ENTRA-ENTAPP-004', 'ENTRA-ENTAPP-005', 'ENTRA-ENTAPP-010', 'ENTRA-ENTAPP-020')
    ServicePrincipals  = @(
        'ENTRA-ENTAPP-001', 'ENTRA-ENTAPP-002', 'ENTRA-ENTAPP-003', 'ENTRA-ENTAPP-004', 'ENTRA-ENTAPP-005',
        'ENTRA-ENTAPP-006', 'ENTRA-ENTAPP-008', 'ENTRA-ENTAPP-009', 'ENTRA-ENTAPP-010', 'ENTRA-ENTAPP-011',
        'ENTRA-ENTAPP-012', 'ENTRA-ENTAPP-013', 'ENTRA-ENTAPP-014', 'ENTRA-ENTAPP-015', 'ENTRA-ENTAPP-016',
        'ENTRA-ENTAPP-017', 'ENTRA-ENTAPP-018', 'ENTRA-ENTAPP-019', 'ENTRA-ENTAPP-020'
    )
    RoleAssignments    = @('ENTRA-ENTAPP-005', 'ENTRA-ENTAPP-009', 'ENTRA-ENTAPP-015', 'ENTRA-ENTAPP-017')
    # Application-permission checks need both the Graph permission definitions
    # and the app role assignments that reference them
    AppPermissions     = @('ENTRA-ENTAPP-003', 'ENTRA-ENTAPP-011', 'ENTRA-ENTAPP-006', 'ENTRA-ENTAPP-008', 'ENTRA-ENTAPP-010', 'ENTRA-ENTAPP-016', 'ENTRA-ENTAPP-019')
    DelegatedGrants    = @('ENTRA-ENTAPP-004')
    # An app registration can hold the certificate or the owner that an enterprise app
    # seems to lack, so 012 and 018 can't be judged without it.
    AppRegistrations   = @('ENTRA-APPREG-002', 'ENTRA-APPREG-003', 'ENTRA-APPREG-004', 'ENTRA-ENTAPP-021', 'ENTRA-ENTAPP-012', 'ENTRA-ENTAPP-018')
    # What an enterprise app already proves stays a finding when the app registrations
    # could not be read, so only the clean results of these checks depend on them.
    AppRegistrationCredentials = @(
        'ENTRA-ENTAPP-001', 'ENTRA-ENTAPP-002', 'ENTRA-ENTAPP-013', 'ENTRA-ENTAPP-014',
        'ENTRA-ENTAPP-015', 'ENTRA-ENTAPP-016', 'ENTRA-ENTAPP-017'
    )
    AppManagementPolicy = @('ENTRA-ENTAPP-007')
    SignInActivity     = @('ENTRA-ENTAPP-002', 'ENTRA-ENTAPP-019')
    OwnersTier0        = @('ENTRA-ENTAPP-016')
    OwnersRoleHolding  = @('ENTRA-ENTAPP-017')
    OwnersOrphaned     = @('ENTRA-ENTAPP-018')
}

# ------------------------------------------------------------------
# Fetch tenant organization ID for foreign app detection
# ------------------------------------------------------------------
$tenantId = $null
try {
    $orgResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/organization' -ErrorAction Stop
    if ($orgResponse -and $orgResponse['value'] -and $orgResponse['value'].Count -gt 0) {
        $tenantId = $orgResponse['value'][0]['id']
    }
}
catch {
    Write-Warning "Could not fetch organization ID: $_"
}
if (-not $tenantId) {
    # No tenant ID means no app can be classified as foreign, which would make
    # every foreign-app check look clean.
    $gapParams = @{
        Source             = 'tenant organization ID'
        Reason             = 'the organization request failed or returned no tenant ID'
        CheckId            = $entAppChecksBy['Organization']
        EvidenceSource     = '/v1.0/organization'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Fetch all service principals
# ------------------------------------------------------------------
$allServicePrincipals = @()
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Verbose "Fetching service principals..."
    $spUri = '/v1.0/servicePrincipals?$select=id,appId,displayName,appOwnerOrganizationId,servicePrincipalType,keyCredentials,passwordCredentials,accountEnabled&$top=999'
    # Graph returns 100 of them per page, and AI agents can add thousands.
    $spResponse = Invoke-SafeGraphRequest -ExpectCollection -MaxPages 1000 -Uri $spUri
    $allServicePrincipals = @(if ($spResponse -and $spResponse['value']) { @($spResponse['value']) } else { @() })
    $sw.Stop()
    Write-Verbose "Fetched $($allServicePrincipals.Count) service principals in $($sw.Elapsed.TotalSeconds.ToString('F1'))s"
}
catch {
    Write-Warning "Could not fetch service principals: $_"
    $gapParams = @{
        Source             = 'service principals'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['ServicePrincipals']
        Status             = @('Pass', 'Fail', 'Warning', 'Review', 'Info')
        EvidenceSource     = '/v1.0/servicePrincipals'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# Separate regular apps from managed identities
$regularApps = @($allServicePrincipals | Where-Object { $_['servicePrincipalType'] -ne 'ManagedIdentity' })
$managedIdentities = @($allServicePrincipals | Where-Object { $_['servicePrincipalType'] -eq 'ManagedIdentity' })

# ------------------------------------------------------------------
# Fetch service principal sign-in activity (#1084)
# ------------------------------------------------------------------
# v1.0 servicePrincipal has no signInActivity property, so per-app
# $select=signInActivity lookups return nothing and every app looked either
# active (002) or unused (019). The beta usage report is the only source:
# one row per appId that has recorded activity. An app absent from a report
# that was read successfully has no recorded sign-in.
$spSignInByAppId = $null
$spSignInUnavailableCloud = $null
try {
    Write-Verbose "Fetching service principal sign-in activity..."
    $signInResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri '/beta/reports/servicePrincipalSignInActivities' -ErrorAction Stop
    $spSignInByAppId = @{}
    foreach ($row in @($signInResponse['value'])) {
        if ($row -and $row['appId']) {
            $spSignInByAppId[[string]$row['appId']] = $row['lastSignInActivity']['lastSignInDateTime']
        }
    }
    Write-Verbose "Sign-in activity available for $($spSignInByAppId.Count) apps"
}
catch {
    # The beta usage report is offered only in the global service, not in
    # US Government L4/L5 or China (see the national cloud availability table:
    # https://learn.microsoft.com/graph/api/reportroot-list-serviceprincipalsigninactivities).
    # There, ENTAPP-002 and -019 are NotApplicable rather than a collection gap (#1247).
    $spSignInCloud = $null
    try { $spSignInCloud = [string](Get-MgContext -ErrorAction Stop).Environment } catch { Write-Verbose "Could not read the Graph environment: $($_.Exception.Message)" }
    if ($spSignInCloud -in @('USGov', 'USGovDoD', 'China')) {
        $spSignInUnavailableCloud = $spSignInCloud
        Write-Verbose "Service principal sign-in activity report is not offered in the $spSignInCloud cloud"
    }
    else {
        Write-Warning "Could not fetch service principal sign-in activity: $_"
        $gapParams = @{
            Source             = 'service principal sign-in activity'
            Reason             = "$_"
            CheckId            = $entAppChecksBy['SignInActivity']
            EvidenceSource     = '/beta/reports/servicePrincipalSignInActivities'
            PermissionRequired = 'AuditLog.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}

# ------------------------------------------------------------------
# Fetch role assignments for all SPs (directory roles)
# ------------------------------------------------------------------
$spRoleAssignments = @{}
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Verbose "Fetching directory role assignments for service principals..."
    $roleAssignUri = '/v1.0/roleManagement/directory/roleAssignments?$top=999'
    $roleResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $roleAssignUri
    $allRoleAssignments = @(if ($roleResponse -and $roleResponse['value']) { @($roleResponse['value']) } else { @() })

    foreach ($assignment in $allRoleAssignments) {
        $principalId = $assignment['principalId']
        if (-not $spRoleAssignments.ContainsKey($principalId)) {
            $spRoleAssignments[$principalId] = @()
        }
        $spRoleAssignments[$principalId] += $assignment
    }
}
catch {
    Write-Warning "Could not fetch role assignments: $_"
    $gapParams = @{
        Source             = 'directory role assignments'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['RoleAssignments']
        EvidenceSource     = '/v1.0/roleManagement/directory/roleAssignments'
        PermissionRequired = 'RoleManagement.Read.Directory'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Build a lookup of well-known Graph permission IDs to names
# ------------------------------------------------------------------
$graphPermissionMap = @{}
try {
    Write-Verbose "Fetching Microsoft Graph service principal for permission mapping..."
    $graphSpUri = "/v1.0/servicePrincipals?`$filter=appId eq '00000003-0000-0000-c000-000000000000'&`$select=id,appRoles,oauth2PermissionScopes"
    $graphSp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $graphSpUri -ErrorAction Stop
    $graphSpValue = if ($graphSp -and $graphSp['value'] -and $graphSp['value'].Count -gt 0) { $graphSp['value'][0] } else { $null }
    if ($graphSpValue) {
        foreach ($role in $graphSpValue['appRoles']) {
            $graphPermissionMap[$role['id']] = @{ Name = $role['value']; Type = 'Application' }
        }
        foreach ($scope in $graphSpValue['oauth2PermissionScopes']) {
            $graphPermissionMap[$scope['id']] = @{ Name = $scope['value']; Type = 'Delegated' }
        }
    }
}
catch {
    Write-Warning "Could not fetch Graph permission definitions: $_"
    $gapParams = @{
        Source             = 'Microsoft Graph permission definitions'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['AppPermissions']
        EvidenceSource     = '/v1.0/servicePrincipals (Microsoft Graph)'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Bulk-fetch oauth2PermissionGrants (tenant-wide, single fast query)
# ------------------------------------------------------------------
$spOAuth2Map = @{}
try {
    Write-Verbose "Bulk-fetching oauth2 permission grants..."
    $oauthUri = '/v1.0/oauth2PermissionGrants?$top=999'
    $oauthResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $oauthUri
    $allOAuth2 = @(if ($oauthResponse -and $oauthResponse['value']) { @($oauthResponse['value']) } else { @() })

    foreach ($grant in $allOAuth2) {
        $grantClientId = $grant['clientId']
        if (-not $spOAuth2Map.ContainsKey($grantClientId)) { $spOAuth2Map[$grantClientId] = @() }
        $spOAuth2Map[$grantClientId] += $grant
    }
    Write-Verbose "Indexed oauth2 grants for $($spOAuth2Map.Keys.Count) principals"
}
catch {
    Write-Warning "Could not bulk-fetch oauth2 grants: $_"
    $gapParams = @{
        Source             = 'delegated permission grants'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['DelegatedGrants']
        EvidenceSource     = '/v1.0/oauth2PermissionGrants'
        PermissionRequired = 'Directory.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Bulk-fetch appRoleAssignments from the RESOURCE side (fast)
# Instead of querying each SP's appRoleAssignments (N calls), we query
# the Microsoft Graph SP's appRoleAssignedTo — this returns ALL grants
# to Graph permissions across all SPs in one paginated call.
# ------------------------------------------------------------------
$spAppRoleMap = @{}
try {
    Write-Verbose "Bulk-fetching app role assignments from Graph resource SP..."
    $graphSpIdValue = if ($graphSpValue) { $graphSpValue['id'] } else { $null }
    if (-not $graphSpIdValue -and $graphPermissionMap.Count -eq 0 -and
        -not $ctx.EvidenceGaps.ContainsKey('ENTRA-ENTAPP-006')) {
        # The lookup succeeded but returned no Microsoft Graph service principal,
        # so application permissions cannot be resolved at all.
        $gapParams = @{
            Source             = 'Microsoft Graph permission definitions'
            Reason             = 'the Microsoft Graph service principal was not returned'
            CheckId            = $entAppChecksBy['AppPermissions']
            EvidenceSource     = '/v1.0/servicePrincipals (Microsoft Graph)'
            PermissionRequired = 'Application.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
    if ($graphSpIdValue) {
        $araUri = "/v1.0/servicePrincipals/$graphSpIdValue/appRoleAssignedTo?`$top=999"
        $araResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $araUri
        $allAssigned = @(if ($araResponse -and $araResponse['value']) { @($araResponse['value']) } else { @() })

        foreach ($a in $allAssigned) {
            $principalId = $a['principalId']
            if (-not $spAppRoleMap.ContainsKey($principalId)) { $spAppRoleMap[$principalId] = @() }
            $spAppRoleMap[$principalId] += $a
        }
        Write-Verbose "Indexed $($allAssigned.Count) Graph app role assignments across $($spAppRoleMap.Keys.Count) principals"
    }
}
catch {
    Write-Warning "Could not bulk-fetch app role assignments: $_"
    $gapParams = @{
        Source             = 'application permission assignments'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['AppPermissions']
        EvidenceSource     = '/v1.0/servicePrincipals/{id}/appRoleAssignedTo'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Fetch app registrations (for redirect URIs, signInAudience, credentials)
# ------------------------------------------------------------------
$allAppRegistrations = @()
try {
    Write-Verbose "Fetching app registrations..."
    $appUri = "/v1.0/applications?`$select=id,appId,displayName,signInAudience,web,spa,publicClient,keyCredentials,passwordCredentials&`$top=999"
    $appResponse = Invoke-SafeGraphRequest -ExpectCollection -Uri $appUri
    $allAppRegistrations = @(if ($appResponse -and $appResponse['value']) { @($appResponse['value']) } else { @() })
    Write-Verbose "Fetched $($allAppRegistrations.Count) app registrations"
}
catch {
    Write-Warning "Could not fetch app registrations: $_"
    $gapParams = @{
        Source             = 'app registrations'
        Reason             = "$_"
        CheckId            = $entAppChecksBy['AppRegistrations']
        EvidenceSource     = '/v1.0/applications'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
    $gapParams['CheckId'] = $entAppChecksBy['AppRegistrationCredentials']
    $gapParams['Status'] = @('Pass', 'Info')
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# One entry per app, with the credentials of both its objects (#1423)
# ------------------------------------------------------------------
# An app has an app registration in its home tenant and an enterprise app (service
# principal) in each tenant that uses it, linked by appId. A secret or an owner on either
# one is enough to sign in as the app. An app registration without an enterprise app here
# still counts: other tenants can use it, and its secrets work as soon as one is created.
$registrationByAppId = @{}
foreach ($app in $allAppRegistrations) {
    if ($app['appId']) { $registrationByAppId[[string]$app['appId']] = $app }
}
$principalAppIds = [System.Collections.Generic.HashSet[string]]::new([string[]]@($allServicePrincipals | ForEach-Object { [string]$_['appId'] }), [System.StringComparer]::OrdinalIgnoreCase)
$joinedApps = @(
    foreach ($sp in $regularApps) {
        $registration = $registrationByAppId[[string]$sp['appId']]
        $joined = @{ registrationId = if ($registration) { $registration['id'] } }
        foreach ($key in 'id', 'appId', 'displayName', 'appOwnerOrganizationId', 'accountEnabled') { $joined[$key] = $sp[$key] }
        foreach ($kind in 'passwordCredentials', 'keyCredentials') {
            $joined[$kind] = @(@($sp[$kind]) + @(if ($registration) { $registration[$kind] }) | Where-Object { $_ })
        }
        $joined
    }
    foreach ($app in $allAppRegistrations) {
        if ($principalAppIds.Contains([string]$app['appId'])) { continue }
        @{
            registrationId      = $app['id']
            appId               = $app['appId']
            displayName         = $app['displayName']
            passwordCredentials = @($app['passwordCredentials'] | Where-Object { $_ })
            keyCredentials      = @($app['keyCredentials'] | Where-Object { $_ })
        }
    }
)
$credentialApps = @($joinedApps | Where-Object { $_['passwordCredentials'].Count -or $_['keyCredentials'].Count })

# Owners of each app, from both its objects. Three checks need them, so every app is read
# once. An entry holds the owners as text ("Name on app registration") and any read errors.
$appOwners = @{}
function Read-AppOwner {
    param([hashtable[]]$App)
    $lookups = @(foreach ($item in $App) {
        if ($appOwners.ContainsKey([string]$item['appId'])) { continue }
        $appOwners[[string]$item['appId']] = @{ Owners = @(); Errors = @() }
        if ($item['id']) { @{ id = "sp-$($item['id'])"; url = "/servicePrincipals/$($item['id'])/owners?`$select=id,displayName"; AppId = [string]$item['appId']; Object = 'enterprise app' } }
        if ($item['registrationId']) { @{ id = "app-$($item['registrationId'])"; url = "/applications/$($item['registrationId'])/owners?`$select=id,displayName"; AppId = [string]$item['appId']; Object = 'app registration' } }
    })
    if (-not $lookups.Count) { return }
    $responses = @{}
    $batchError = ''
    try { $responses = Invoke-GraphReadBatch -Requests $lookups }
    catch {
        Write-Verbose "Could not read app owners: $_"
        $batchError = "$_"
    }
    foreach ($lookup in $lookups) {
        $response = $responses[$lookup.id]
        $entry = $appOwners[$lookup.AppId]
        if ($response -and [int]$response.status -ge 200 -and [int]$response.status -lt 300) {
            $entry.Owners += @($response.body.value | Where-Object { $_ } | ForEach-Object { "$($_.displayName ?? $_.id) on $($lookup.Object)" })
        }
        else { $entry.Errors += if ($response) { "HTTP $($response.status)" } else { $batchError } }
    }
}

# Owners that could not be read are unverified, so a clean result is unsupported.
function Register-AppOwnerGap {
    param([hashtable[]]$App, [string[]]$CheckId)
    $unread = @($App | Where-Object { $appOwners[[string]$_['appId']].Errors.Count })
    if (-not $unread.Count) { return }
    $gapParams = @{
        Source             = "owners for $($unread.Count) app(s)"
        Reason             = $appOwners[[string]$unread[0]['appId']].Errors[0]
        CheckId            = $CheckId
        Status             = @('Pass')
        EvidenceSource     = '/v1.0/servicePrincipals/{id}/owners, /v1.0/applications/{id}/owners'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Helpers: look up cached permission data (zero API calls per check)
# ------------------------------------------------------------------
function Get-SpAppRoleAssignments {
    param([string]$SpId)
    if ($spAppRoleMap.ContainsKey($SpId)) { return @($spAppRoleMap[$SpId]) }
    return @()
}

function Get-SpOAuth2Grants {
    param([string]$SpId)
    if ($spOAuth2Map.ContainsKey($SpId)) { return @($spOAuth2Map[$SpId]) }
    return @()
}

# ------------------------------------------------------------------
# 1. ENTRA-ENTAPP-001: Enabled apps with client credentials
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking enabled apps with client credentials..."
    $appsWithCreds = @($credentialApps | Where-Object { $_['accountEnabled'] -ne $false })

    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Apps with Client Credentials'
        CurrentValue     = "$($appsWithCreds.Count) enabled app(s) have secrets or certificates"
        RecommendedValue = 'Review all apps with credentials; remove unused'
        Status           = $(if ($appsWithCreds.Count -eq 0) { 'Pass' } elseif ($appsWithCreds.Count -le 10) { 'Info' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-001'
        Remediation      = 'Entra admin center > Entra ID > App registrations > select the app > Certificates & secrets: review each app with credentials, and remove secrets and certificates that are no longer needed. Credentials added to an enterprise app by script are visible only through Microsoft Graph.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check apps with credentials: $_"
}

# ------------------------------------------------------------------
# 2. ENTRA-ENTAPP-002: Inactive apps with credentials (no sign-in > 90 days)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking inactive apps with credentials..."
    $cutoffDate = (Get-Date).AddDays(-$signInInactiveDays)
    $inactiveWithCreds = @()
    $msInactiveWithCreds = @()
    $inactiveAppIds = @()

    # Without the sign-in report the evidence gap registered at fetch time
    # turns this result into Unknown; the loop then finds nothing to judge.
    if ($null -ne $spSignInByAppId) {
        foreach ($sp in $appsWithCreds) {
            $label = Get-InactiveAppLabel -ServicePrincipal $sp -SignInByAppId $spSignInByAppId -Cutoff $cutoffDate
            if (-not $label) { continue }
            # Microsoft manages the credentials on its own apps, so the tenant
            # has nothing to remove. They are listed in the evidence (#1283).
            if (Test-MicrosoftFirstPartyApp -ServicePrincipal $sp) { $msInactiveWithCreds += $label }
            else { $inactiveWithCreds += $label; $inactiveAppIds += $sp['appId'] }
        }
    }

    $inactiveCurrent = if ($inactiveWithCreds.Count -eq 0) { 'No inactive apps with credentials found' }
                       else { "$($inactiveWithCreds.Count) app(s) inactive > $signInInactiveDays days with credentials: $(Get-AppListText -App $inactiveWithCreds)" }
    if ($msInactiveWithCreds.Count -gt 0) { $inactiveCurrent += " | $($msInactiveWithCreds.Count) inactive Microsoft first-party app(s) (credentials managed by Microsoft, not counted)" }

    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Inactive Apps with Credentials'
        CurrentValue     = $inactiveCurrent
        RecommendedValue = 'Remove credentials from inactive apps'
        Status           = $(if ($inactiveWithCreds.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-002'
        Remediation      = 'Review the following inactive apps and remove their credentials or disable them: Entra admin center > Entra ID > Enterprise apps > filter by last sign-in. Remove the secrets and certificates under App registrations > select the app > Certificates & secrets.'
        Evidence         = [PSCustomObject]@{ Findings = @($inactiveWithCreds); Count = $inactiveWithCreds.Count; AppIds = @($inactiveAppIds); MicrosoftFirstParty = @($msInactiveWithCreds); MicrosoftFirstPartyCount = $msInactiveWithCreds.Count }
    }
    if ($spSignInUnavailableCloud) {
        $settingParams['Status'] = 'NotApplicable'
        $settingParams['CurrentValue'] = "The service principal sign-in activity report is not available in the $spSignInUnavailableCloud cloud"
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check inactive app credentials: $_"
}


# ------------------------------------------------------------------
# Identify foreign apps (appOwnerOrganizationId != tenant ID)
# ------------------------------------------------------------------
$foreignApps = @()
if ($tenantId) {
    $foreignApps = @($regularApps | Where-Object {
        $_['appOwnerOrganizationId'] -and $_['appOwnerOrganizationId'] -ne $tenantId -and
        $_['accountEnabled'] -eq $true
    })
}

# Partition foreign apps (#1001): Microsoft first-party apps hold privileged
# permissions by design and are expected, so they are classified separately.
# The foreign-app risk checks below evaluate only genuine third-party apps for
# Pass/Fail, while still reporting first-party matches in each check's Evidence.
$msFirstPartyForeignApps = @($foreignApps | Where-Object { Test-MicrosoftFirstPartyApp -ServicePrincipal $_ })

# The app this assessment signs in as (app-only auth) needs read roles such as
# Global Reader to run at all. When it is an outside assessor's multi-tenant app
# it is itself a foreign app with directory roles, so ENTRA-ENTAPP-005 would fail
# on every engagement because of the scan. It is reported separately instead.
$assessmentAppId = $null
try {
    $mgCtx = Get-MgContext -ErrorAction Stop
    if ($mgCtx -and [string]$mgCtx.AuthType -eq 'AppOnly' -and $mgCtx.ClientId) {
        $assessmentAppId = [string]$mgCtx.ClientId
    }
}
catch { Write-Verbose "Could not read the Graph context for the assessment app: $($_.Exception.Message)" }
$thirdPartyForeignApps   = @($foreignApps | Where-Object { -not (Test-MicrosoftFirstPartyApp -ServicePrincipal $_) })

# ------------------------------------------------------------------
# 3. ENTRA-ENTAPP-003: Foreign apps with Tier 0 application permissions
#    (Global Admin escalation paths)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking foreign apps with Tier 0 application permissions..."
    # Only genuine third-party apps drive Pass/Fail. Microsoft first-party apps that
    # hold the same permissions by design are collected separately for Evidence (#1001).
    $foreignTier0 = @()
    $foreignTier1 = @()
    $foreignTier0AppIds = @()
    $foreignTier1AppIds = @()
    foreach ($sp in $thirdPartyForeignApps) {
        $hits = Get-SpTierPermissionFindings -ServicePrincipal $sp
        $foreignTier0 += $hits.Tier0
        $foreignTier1 += $hits.Tier1
        if ($hits.Tier0.Count) { $foreignTier0AppIds += $sp['appId'] }
        if ($hits.Tier1.Count) { $foreignTier1AppIds += $sp['appId'] }
    }

    $msFpTier0 = @()
    $msFpTier1 = @()
    foreach ($sp in $msFirstPartyForeignApps) {
        $hits = Get-SpTierPermissionFindings -ServicePrincipal $sp
        $msFpTier0 += $hits.Tier0
        $msFpTier1 += $hits.Tier1
    }

    # Tier 0 findings (Critical -- escalation paths)
    $tier0Current = if ($foreignTier0.Count -eq 0) { 'No third-party apps with Tier 0 permissions' } else { "$($foreignTier0.Count) finding(s): $($foreignTier0 -join '; ')" }
    if ($msFpTier0.Count -gt 0) { $tier0Current += " | $($msFpTier0.Count) Microsoft first-party app(s) with Tier 0 permissions (expected, not counted)" }
    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Foreign Apps with Tier 0 Permissions (GA Escalation)'
        CurrentValue     = $tier0Current
        RecommendedValue = 'No third-party apps should hold Tier 0 (Global Admin escalation) permissions'
        Status           = $(if ($foreignTier0.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-003'
        Remediation      = 'Entra admin center > Entra ID > Enterprise apps > review third-party apps with Tier 0 permissions. These permissions have documented attack paths to Global Administrator. Remove or replace with least-privilege alternatives. Microsoft first-party apps are listed separately in the evidence and are expected to hold these permissions.'
        Evidence         = [PSCustomObject]@{ Findings = @($foreignTier0); Count = $foreignTier0.Count; AppIds = @($foreignTier0AppIds); MicrosoftFirstParty = @($msFpTier0); MicrosoftFirstPartyCount = $msFpTier0.Count }
    }
    Add-Setting @settingParams

    # Tier 1 findings (High -- data access risk)
    $tier1Current = if ($foreignTier1.Count -eq 0) { 'No third-party apps with Tier 1 data access permissions' } else { "$($foreignTier1.Count) finding(s): $($foreignTier1 -join '; ')" }
    if ($msFpTier1.Count -gt 0) { $tier1Current += " | $($msFpTier1.Count) Microsoft first-party app(s) with Tier 1 permissions (expected, not counted)" }
    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Foreign Apps with Tier 1 Permissions (Data Access)'
        CurrentValue     = $tier1Current
        RecommendedValue = 'Minimize third-party apps with broad data access permissions'
        Status           = $(if ($foreignTier1.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-011'
        Remediation      = 'Entra admin center > Entra ID > Enterprise apps > review third-party apps with broad data access (Mail.ReadWrite, Files.ReadWrite.All, etc.). Scope to least-privilege or remove. Microsoft first-party apps are listed separately in the evidence.'
        # JSON text, because the report reads the app list and a nested object does not survive the CSV.
        Evidence         = [ordered]@{
            Findings                 = @($foreignTier1)
            Count                    = $foreignTier1.Count
            AppIds                   = @($foreignTier1AppIds)
            MicrosoftFirstParty      = @($msFpTier1)
            MicrosoftFirstPartyCount = $msFpTier1.Count
            DataReaders              = @(Get-DataReaderApp -ServicePrincipal $thirdPartyForeignApps)
            SignInActivityRead       = $null -ne $spSignInByAppId
        } | ConvertTo-Json -Depth 5 -Compress
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check foreign app permissions: $_"
}

# ------------------------------------------------------------------
# 4. ENTRA-ENTAPP-004: Foreign apps with dangerous delegated permissions
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking foreign apps with dangerous delegated permissions..."
    # Third-party apps drive Pass/Fail; Microsoft first-party apps are reported separately (#1001)
    # One line per app and permission. Entra stores a consent per user, so an app that
    # 18 people use was listed 18 times (#1453).
    function Get-DelegatedConsentLine {
        param([hashtable]$App)
        $grants = foreach ($grant in (Get-SpOAuth2Grants -SpId $App['id'])) {
            foreach ($scope in @([string]$grant['scope'] -split '\s+' | Where-Object { $_ -in $dangerousDelegatedPermissions })) {
                [PSCustomObject]@{ Scope = $scope; Everyone = $grant['consentType'] -eq 'AllPrincipals'; User = [string]$grant['principalId'] }
            }
        }
        foreach ($group in @($grants | Group-Object -Property Scope)) {
            $users = @($group.Group | Where-Object { -not $_.Everyone } | ForEach-Object { $_.User } | Select-Object -Unique).Count
            $reach = @(
                if ($group.Group.Everyone -contains $true) { 'consented for everyone' }
                if ($users) { "$users $(if ($users -eq 1) { 'user' } else { 'users' }) consented" }
            ) -join ', '
            "$($App['displayName']): $($group.Name) ($reach)"
        }
    }
    $delegatedAppIds = @()
    $foreignDangerousDelegated = @(foreach ($sp in $thirdPartyForeignApps) {
        $lines = @(Get-DelegatedConsentLine -App $sp)
        if ($lines.Count) { $delegatedAppIds += $sp['appId'] }
        $lines
    })
    $msFpDelegatedApps = 0
    $msFpDelegated = @(foreach ($sp in $msFirstPartyForeignApps) {
        $lines = @(Get-DelegatedConsentLine -App $sp)
        if ($lines.Count) { $msFpDelegatedApps++ }
        $lines
    })

    $delegatedCurrent = if ($foreignDangerousDelegated.Count -eq 0) { 'No third-party apps with dangerous delegated permissions' } else { "$($delegatedAppIds.Count) app(s): $($foreignDangerousDelegated -join '; ')" }
    if ($msFpDelegatedApps -gt 0) { $delegatedCurrent += " | $msFpDelegatedApps Microsoft first-party app(s) with these permissions (expected, not counted)" }
    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Foreign Apps with Dangerous Delegated Permissions'
        CurrentValue     = $delegatedCurrent
        RecommendedValue = 'No third-party apps should hold dangerous delegated permissions'
        Status           = $(if ($foreignDangerousDelegated.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-004'
        Remediation      = 'Entra admin center > Entra ID > Enterprise apps > review third-party apps with high-privilege delegated permissions. Revoke admin consent or remove the app. Microsoft first-party apps are listed separately in the evidence.'
        Evidence         = [PSCustomObject]@{ Findings = @($foreignDangerousDelegated); Count = $foreignDangerousDelegated.Count; AppIds = @($delegatedAppIds | Select-Object -Unique); MicrosoftFirstParty = @($msFpDelegated); MicrosoftFirstPartyCount = $msFpDelegatedApps }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check foreign app delegated permissions: $_"
}

# ------------------------------------------------------------------
# 5. ENTRA-ENTAPP-005: Foreign apps with Entra directory roles
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking foreign apps with directory roles..."
    # Third-party apps drive Pass/Fail; Microsoft first-party apps are reported separately (#1001)
    $foreignWithRoles = @()
    $foreignRoleAppIds = @()
    $msFpWithRoles = @()
    $assessmentAppWithRoles = @()
    foreach ($sp in $thirdPartyForeignApps) {
        if ($spRoleAssignments.ContainsKey($sp['id'])) {
            $entry = "$($sp['displayName']) ($($spRoleAssignments[$sp['id']].Count) role(s))"
            if ($assessmentAppId -and [string]$sp['appId'] -eq $assessmentAppId) {
                $assessmentAppWithRoles += $entry
            }
            else {
                $foreignWithRoles += $entry
                $foreignRoleAppIds += $sp['appId']
            }
        }
    }
    foreach ($sp in $msFirstPartyForeignApps) {
        if ($spRoleAssignments.ContainsKey($sp['id'])) {
            $msFpWithRoles += "$($sp['displayName']) ($($spRoleAssignments[$sp['id']].Count) role(s))"
        }
    }

    $rolesCurrent = if ($foreignWithRoles.Count -eq 0) { 'No third-party apps hold directory roles' } else { "$($foreignWithRoles.Count) third-party app(s) with roles: $($foreignWithRoles -join '; ')" }
    if ($msFpWithRoles.Count -gt 0) { $rolesCurrent += " | $($msFpWithRoles.Count) Microsoft first-party app(s) with roles (expected, not counted)" }
    if ($assessmentAppWithRoles.Count -gt 0) { $rolesCurrent += " | Assessment app running this scan: $($assessmentAppWithRoles -join '; ') (expected, not counted)" }
    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Foreign Apps with Directory Roles'
        CurrentValue     = $rolesCurrent
        RecommendedValue = 'No third-party apps should hold Entra directory roles'
        Status           = $(if ($foreignWithRoles.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-005'
        Remediation      = 'Entra admin center > Entra ID > Roles & admins > review roles assigned to third-party service principals. Remove role assignments from untrusted external apps. Microsoft first-party apps are listed separately in the evidence.'
        Evidence         = [PSCustomObject]@{ Findings = @($foreignWithRoles); Count = $foreignWithRoles.Count; AppIds = @($foreignRoleAppIds); MicrosoftFirstParty = @($msFpWithRoles); MicrosoftFirstPartyCount = $msFpWithRoles.Count; AssessmentApp = @($assessmentAppWithRoles) }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check foreign app directory roles: $_"
}

# ------------------------------------------------------------------
# 6. ENTRA-ENTAPP-006: Apps with excessive permission count (>10 app permissions)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with excessive permissions..."
    $excessivePerms = @()
    $excessiveAppIds = @()

    foreach ($sp in $regularApps | Where-Object { $_['accountEnabled'] -eq $true }) {
        $appRoles = @(Get-SpAppRoleAssignments -SpId $sp['id'])
        if ($appRoles.Count -gt 10) {
            $excessivePerms += "$($sp['displayName']) ($($appRoles.Count) permissions)"
            $excessiveAppIds += $sp['appId']
        }
    }

    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Apps with Excessive Permissions'
        CurrentValue     = $(if ($excessivePerms.Count -eq 0) { 'No apps with > 10 application permissions' } else { "$($excessivePerms.Count) app(s): $($excessivePerms -join '; ')" })
        RecommendedValue = 'Apps should follow least-privilege (max 10 app permissions)'
        Status           = $(if ($excessivePerms.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-006'
        Remediation      = 'Review apps with > 10 application permissions. Remove unnecessary permissions to follow least-privilege. Entra admin center > Entra ID > App registrations > [app] > API permissions.'
        Evidence         = [PSCustomObject]@{ Findings = @($excessivePerms); Count = $excessivePerms.Count; AppIds = @($excessiveAppIds) }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check excessive app permissions: $_"
}

# ------------------------------------------------------------------
# 7. ENTRA-ENTAPP-007: App instance property lock not enabled
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking app instance property lock..."
    # Check for tenant-default app management policy
    $defaultPolicy = $null
    try {
        $defaultPolicy = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/defaultAppManagementPolicy' -ErrorAction Stop
    }
    catch {
        Write-Verbose "Default app management policy not available"
        # An unreadable policy is not the same as a disabled one.
        $gapParams = @{
            Source             = 'default app management policy'
            Reason             = "$_"
            CheckId            = $entAppChecksBy['AppManagementPolicy']
            Status             = @('Pass', 'Info')
            EvidenceSource     = '/v1.0/policies/defaultAppManagementPolicy'
            PermissionRequired = 'Policy.Read.All'
        }
        Register-EvidenceGap @gapParams
    }

    $lockEnabled = $false
    if ($defaultPolicy -and $defaultPolicy['isEnabled'] -eq $true) {
        $lockEnabled = $true
    }

    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'App Instance Property Lock'
        CurrentValue     = $(if ($lockEnabled) { 'Default app management policy enabled' } else { 'No default app management policy or disabled' })
        RecommendedValue = 'App management policy enabled to prevent property modifications by app owners'
        Status           = $(if ($lockEnabled) { 'Pass' } else { 'Info' })
        CheckId          = 'ENTRA-ENTAPP-007'
        Remediation      = 'Entra admin center > Entra ID > App registrations > select the app > Authentication > App instance property lock > Configure: lock the sensitive properties of each multi-tenant app.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check app instance property lock: $_"
}

# ------------------------------------------------------------------
# 8. ENTRA-ENTAPP-008: Managed identities with dangerous application permissions
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking managed identity application permissions..."
    $miDangerousPerms = @()
    $miDangerousAppIds = @()

    foreach ($mi in $managedIdentities) {
        $appRoles = @(Get-SpAppRoleAssignments -SpId $mi['id'])
        foreach ($role in $appRoles) {
            $permId = $role['appRoleId']
            if ($permId -and $graphPermissionMap.ContainsKey($permId)) {
                $permName = $graphPermissionMap[$permId].Name
                if ($permName -in $dangerousAppPermissions) {
                    $miDangerousPerms += "$($mi['displayName']): $permName"
                    $miDangerousAppIds += $mi['appId']
                }
            }
        }
    }

    $settingParams = @{
        Category         = 'Managed Identities'
        Setting          = 'Managed Identities with Dangerous Permissions'
        CurrentValue     = $(if ($miDangerousPerms.Count -eq 0) { 'No managed identities with dangerous permissions' } else { "$($miDangerousPerms.Count) finding(s): $($miDangerousPerms -join '; ')" })
        RecommendedValue = 'Managed identities should follow least-privilege'
        Status           = $(if ($miDangerousPerms.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-008'
        Remediation      = 'Review managed identity permissions. Use narrower permissions (e.g., Mail.Read instead of Mail.ReadWrite). Entra admin center > Entra ID > Enterprise apps > filter by Application type: Managed Identities > select the identity > Permissions.'
        Evidence         = [PSCustomObject]@{ Findings = @($miDangerousPerms); Count = $miDangerousPerms.Count; AppIds = @($miDangerousAppIds | Select-Object -Unique) }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check managed identity permissions: $_"
}

# ------------------------------------------------------------------
# 9. ENTRA-ENTAPP-009: Managed identities with Entra directory roles
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking managed identity directory roles..."
    $miWithRoles = @()
    $miRoleAppIds = @()

    foreach ($mi in $managedIdentities) {
        if ($spRoleAssignments.ContainsKey($mi['id'])) {
            $roles = $spRoleAssignments[$mi['id']]
            $miWithRoles += "$($mi['displayName']) ($($roles.Count) role(s))"
            $miRoleAppIds += $mi['appId']
        }
    }

    $settingParams = @{
        Category         = 'Managed Identities'
        Setting          = 'Managed Identities with Directory Roles'
        CurrentValue     = $(if ($miWithRoles.Count -eq 0) { 'No managed identities hold directory roles' } else { "$($miWithRoles.Count) managed identity/ies with roles: $($miWithRoles -join '; ')" })
        RecommendedValue = 'Managed identities should not hold Entra directory roles'
        Status           = $(if ($miWithRoles.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-009'
        Remediation      = 'Review managed identities with directory roles. Use Graph API permissions instead of directory roles where possible. Entra admin center > Entra ID > Roles & admins.'
        Evidence         = [PSCustomObject]@{ Findings = @($miWithRoles); Count = $miWithRoles.Count; AppIds = @($miRoleAppIds) }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check managed identity directory roles: $_"
}

# ------------------------------------------------------------------
# 10. ENTRA-ENTAPP-010: Internal (first-party) apps with Tier 0 permissions
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking internal apps with Tier 0 application permissions..."
    $internalTier0 = @()
    $internalTier0AppIds = @()

    $internalApps = @($allServicePrincipals | Where-Object {
        $_['appOwnerOrganizationId'] -eq $tenantId -and
        $_['servicePrincipalType'] -ne 'ManagedIdentity'
    })

    foreach ($sp in $internalApps) {
        $appRoles = @(Get-SpAppRoleAssignments -SpId $sp['id'])
        foreach ($role in $appRoles) {
            $permId = $role['appRoleId']
            if ($permId -and $graphPermissionMap.ContainsKey($permId)) {
                $permName = $graphPermissionMap[$permId].Name
                if ($permName -in $tier0AppPermissions) {
                    $internalTier0 += "$($sp['displayName']): $permName"
                    $internalTier0AppIds += $sp['appId']
                }
            }
        }
    }

    $settingParams = @{
        Category         = 'Enterprise Applications'
        Setting          = 'Internal Apps with Tier 0 Permissions (GA Escalation)'
        CurrentValue     = $(if ($internalTier0.Count -eq 0) { 'No internal apps with Tier 0 permissions' } else { "$($internalTier0.Count) finding(s): $($internalTier0 -join '; ')" })
        RecommendedValue = 'Minimize internal apps with Tier 0 permissions; use least-privilege'
        Status           = $(if ($internalTier0.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-010'
        Remediation      = 'Entra admin center > Entra ID > App registrations > review internal apps with Tier 0 permissions. Each has a documented path to Global Administrator. Replace with narrower permissions or use managed identities where possible.'
        Evidence         = [PSCustomObject]@{ Findings = @($internalTier0); Count = $internalTier0.Count; AppIds = @($internalTier0AppIds | Select-Object -Unique) }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check internal app Tier 0 permissions: $_"
}

# ------------------------------------------------------------------
# 12. ENTRA-ENTAPP-012: Apps using client secrets instead of certificates
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps using secrets instead of certificates..."
    $secretOnlyApps = @($credentialApps | Where-Object {
        $_['accountEnabled'] -ne $false -and $_['passwordCredentials'].Count -and -not $_['keyCredentials'].Count
    } | ForEach-Object { $_['displayName'] })

    $settingParams = @{
        Category         = 'Credential Hygiene'
        Setting          = 'Apps Using Secrets Instead of Certificates'
        CurrentValue     = $(if ($secretOnlyApps.Count -eq 0) { 'No apps rely solely on client secrets' } else { "$($secretOnlyApps.Count) app(s): $($secretOnlyApps[0..4] -join '; ')$(if ($secretOnlyApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'Use certificates or managed identities instead of client secrets'
        Status           = $(if ($secretOnlyApps.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-012'
        Remediation      = 'Migrate app credentials from client secrets to certificates or managed identities. Secrets are extractable from memory and logs. Entra admin center > Entra ID > App registrations > select the app > Certificates & secrets.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check secret-only apps: $_"
}

# ------------------------------------------------------------------
# 13. ENTRA-ENTAPP-013: Apps with expired credentials still present
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with expired credentials..."
    # Credentials live on two objects. Secrets and certificates an administrator
    # adds sit on the app registration; SAML signing certificates and credentials
    # added by script sit on the enterprise app (service principal). Reading only
    # one of them misses the other (#1314).
    $now = Get-Date
    $expiredCredentials = @()
    $msExpiredApps = @()
    $credentialHolders = @(
        foreach ($app in $allAppRegistrations) { @{ Object = $app; Type = 'app registration' } }
        foreach ($sp in $regularApps) { @{ Object = $sp; Type = 'enterprise app' } }
    )
    foreach ($holder in $credentialHolders) {
        $expired = @(foreach ($kind in 'passwordCredentials', 'keyCredentials') {
            foreach ($credential in @($holder.Object[$kind])) {
                if ($credential -and $credential['endDateTime'] -and [datetime]$credential['endDateTime'] -lt $now) { [datetime]$credential['endDateTime'] }
            }
        })
        if ($expired.Count -eq 0) { continue }
        # Microsoft manages the credentials on its own apps (#1283)
        if ($holder.Type -eq 'enterprise app' -and (Test-MicrosoftFirstPartyApp -ServicePrincipal $holder.Object)) {
            $msExpiredApps += $holder.Object['displayName']
            continue
        }
        $expiredCredentials += [PSCustomObject]@{
            App        = $holder.Object['displayName']
            AppId      = $holder.Object['appId']
            Object     = $holder.Type
            Expired    = $expired.Count
            LastExpiry = ($expired | Sort-Object | Select-Object -Last 1).ToString('yyyy-MM-dd')
        }
    }
    $expiredLabels = @($expiredCredentials | ForEach-Object { "$($_.App) ($($_.Object), expired $($_.LastExpiry))" })
    $expiredCurrent = if ($expiredCredentials.Count -eq 0) { 'No apps have expired credentials' } else { "$($expiredCredentials.Count) app object(s) with expired credentials: $(Get-AppListText -App $expiredLabels)" }
    if ($msExpiredApps.Count -gt 0) { $expiredCurrent += " | $($msExpiredApps.Count) Microsoft first-party app(s) (credentials managed by Microsoft, not counted)" }

    $settingParams = @{
        Category         = 'Credential Hygiene'
        Setting          = 'Apps with Expired Credentials'
        CurrentValue     = $expiredCurrent
        RecommendedValue = 'Remove expired credentials from all app registrations and enterprise apps'
        Status           = $(if ($expiredCredentials.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-013'
        Remediation      = 'Remove expired credentials. Expired secrets/certs are attack surface -- they indicate poor credential lifecycle management. App registration: Entra admin center > Entra ID > App registrations > select the app > Certificates & secrets. Enterprise app: Enterprise apps > select the app > Single sign-on > SAML certificates, or Remove-MgServicePrincipalPassword and Remove-MgServicePrincipalKey for credentials added by script.'
        Evidence         = [PSCustomObject]@{ Findings = $expiredCredentials; Count = $expiredCredentials.Count; MicrosoftFirstParty = @($msExpiredApps) }
        EvidenceSource   = '/v1.0/applications, /v1.0/servicePrincipals'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check expired credentials: $_"
}

# ------------------------------------------------------------------
# 14. ENTRA-ENTAPP-014: Apps with both secret and certificate credentials
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with multiple credential types..."
    $dualCredApps = @($credentialApps | Where-Object {
        $_['passwordCredentials'].Count -and $_['keyCredentials'].Count
    } | ForEach-Object { $_['displayName'] })

    $settingParams = @{
        Category         = 'Credential Hygiene'
        Setting          = 'Apps with Both Secrets and Certificates'
        CurrentValue     = $(if ($dualCredApps.Count -eq 0) { 'No apps have dual credential types' } else { "$($dualCredApps.Count) app(s): $($dualCredApps[0..4] -join '; ')$(if ($dualCredApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'Use a single credential type per app (prefer certificates)'
        Status           = $(if ($dualCredApps.Count -eq 0) { 'Pass' } else { 'Info' })
        CheckId          = 'ENTRA-ENTAPP-014'
        Remediation      = 'Remove the client secret if a certificate is also configured. Dual credential types widen the attack surface. Entra admin center > Entra ID > App registrations > select the app > Certificates & secrets.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check dual credential apps: $_"
}

# ------------------------------------------------------------------
# 15. ENTRA-ENTAPP-015: SPs with client secret AND permanent privileged role
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking SPs with secret + permanent privileged role..."
    $secretPermanentRole = @()

    foreach ($app in $credentialApps) {
        if ($app['id'] -and $app['passwordCredentials'].Count -and $spRoleAssignments.ContainsKey($app['id'])) {
            $secretPermanentRole += "$($app['displayName']) ($(@($spRoleAssignments[$app['id']]).Count) role(s))"
        }
    }

    $settingParams = @{
        Category         = 'Credential Hygiene'
        Setting          = 'SPs with Secret + Permanent Directory Role'
        CurrentValue     = $(if ($secretPermanentRole.Count -eq 0) { 'No SPs combine secrets with permanent roles' } else { "$($secretPermanentRole.Count) SP(s): $($secretPermanentRole[0..2] -join '; ')$(if ($secretPermanentRole.Count -gt 3) { '...' })" })
        RecommendedValue = 'Privileged SPs should use certificates, not secrets'
        Status           = $(if ($secretPermanentRole.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-015'
        Remediation      = 'Migrate privileged service principals from client secrets to certificates or managed identities. A secret on a permanently privileged SP is a persistent backdoor risk.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check secret + permanent role SPs: $_"
}

# ------------------------------------------------------------------
# 16. ENTRA-ENTAPP-016: Privileged apps (Tier 0 perms) with owners
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking privileged apps with owners..."
    $tier0Apps = @($joinedApps | Where-Object {
        $_['id'] -and @(Get-SpAppRoleAssignments -SpId $_['id'] | Where-Object {
            $_['appRoleId'] -and $graphPermissionMap.ContainsKey($_['appRoleId']) -and $graphPermissionMap[$_['appRoleId']].Name -in $tier0AppPermissions
        }).Count
    })
    Read-AppOwner -App $tier0Apps
    Register-AppOwnerGap -App $tier0Apps -CheckId $entAppChecksBy['OwnersTier0']
    $privilegedWithOwners = @(foreach ($app in $tier0Apps) {
        $names = $appOwners[[string]$app['appId']].Owners
        if ($names.Count) { "$($app['displayName']) (owners: $($names -join ', '))" }
    })

    $settingParams = @{
        Category         = 'Owner Risk'
        Setting          = 'Tier 0 Apps with Owners Assigned'
        CurrentValue     = $(if ($privilegedWithOwners.Count -eq 0) { 'No Tier 0 apps have owners' } else { "$($privilegedWithOwners.Count) app(s): $($privilegedWithOwners[0..2] -join '; ')$(if ($privilegedWithOwners.Count -gt 3) { '...' })" })
        RecommendedValue = 'Tier 0 apps should not have owners (owners can add credentials and impersonate)'
        Status           = $(if ($privilegedWithOwners.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-016'
        Remediation      = 'Remove owners from apps with Tier 0 permissions. An owner of a Tier 0 app can add credentials and impersonate it to escalate to Global Admin. Entra admin center > Entra ID > App registrations > select the app > Owners, and Enterprise apps > select the app > Owners.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check privileged app owners: $_"
}

# ------------------------------------------------------------------
# 17. ENTRA-ENTAPP-017: Apps with directory roles that have owners
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking role-holding apps with owners..."
    $roleApps = @($joinedApps | Where-Object { $_['id'] -and $spRoleAssignments.ContainsKey($_['id']) })
    Read-AppOwner -App $roleApps
    Register-AppOwnerGap -App $roleApps -CheckId $entAppChecksBy['OwnersRoleHolding']
    $roleAppsWithOwners = @(foreach ($app in $roleApps) {
        $names = $appOwners[[string]$app['appId']].Owners
        if ($names.Count) { "$($app['displayName']) (owners: $($names -join ', '))" }
    })

    $settingParams = @{
        Category         = 'Owner Risk'
        Setting          = 'Role-Holding Apps with Owners'
        CurrentValue     = $(if ($roleAppsWithOwners.Count -eq 0) { 'No role-holding apps have owners' } else { "$($roleAppsWithOwners.Count) app(s): $($roleAppsWithOwners[0..2] -join '; ')$(if ($roleAppsWithOwners.Count -gt 3) { '...' })" })
        RecommendedValue = 'Apps with directory roles should not have owners'
        Status           = $(if ($roleAppsWithOwners.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-017'
        Remediation      = 'Remove owners from apps holding Entra directory roles. Owners can add credentials and impersonate the SP to exercise those roles. Entra admin center > Entra ID > App registrations > select the app > Owners, and Enterprise apps > select the app > Owners.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check role-holding app owners: $_"
}

# ------------------------------------------------------------------
# 18. ENTRA-ENTAPP-018: Orphaned apps (no owners assigned)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking for orphaned apps with no owners..."
    Read-AppOwner -App $credentialApps
    Register-AppOwnerGap -App $credentialApps -CheckId $entAppChecksBy['OwnersOrphaned']
    $orphanedApps = @(foreach ($app in $credentialApps) {
        $found = $appOwners[[string]$app['appId']]
        if (-not $found.Owners.Count -and -not $found.Errors.Count) { $app['displayName'] }
    })

    $settingParams = @{
        Category         = 'Owner Risk'
        Setting          = 'Credentialed Apps with No Owners'
        CurrentValue     = $(if ($orphanedApps.Count -eq 0) { 'All credentialed apps have at least one owner' } else { "$($orphanedApps.Count) orphaned app(s): $($orphanedApps[0..4] -join '; ')$(if ($orphanedApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'All apps with credentials should have at least one owner for accountability'
        Status           = $(if ($orphanedApps.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-018'
        Remediation      = 'Assign owners to orphaned app registrations. Without owners, no one is accountable for credential rotation or permission review. Entra admin center > Entra ID > App registrations > select the app > Owners > Add owner.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check orphaned apps: $_"
}

# ------------------------------------------------------------------
# 19. ENTRA-ENTAPP-019: Unused privileged permissions (no sign-in > 90 days)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking for unused privileged permissions..."
    $cutoffDate = (Get-Date).AddDays(-$signInInactiveDays)
    $unusedPrivileged = @()
    $msUnusedPrivileged = @()
    $unusedAppIds = @()

    foreach ($sp in $regularApps) {
        $appRoles = @(Get-SpAppRoleAssignments -SpId $sp['id'])
        $hasTier0 = $false
        foreach ($role in $appRoles) {
            $permId = $role['appRoleId']
            if ($permId -and $graphPermissionMap.ContainsKey($permId)) {
                if ($graphPermissionMap[$permId].Name -in $tier0AppPermissions) {
                    $hasTier0 = $true
                    break
                }
            }
        }
        if (-not $hasTier0) { continue }

        # Check sign-in activity (#1084: from the beta usage report; without it
        # the registered evidence gap reports this check Unknown)
        if ($null -eq $spSignInByAppId) { continue }
        $label = Get-InactiveAppLabel -ServicePrincipal $sp -SignInByAppId $spSignInByAppId -Cutoff $cutoffDate
        if (-not $label) { continue }
        if (Test-MicrosoftFirstPartyApp -ServicePrincipal $sp) { $msUnusedPrivileged += $label }
        else { $unusedPrivileged += $label; $unusedAppIds += $sp['appId'] }
    }

    $unusedCurrent = if ($unusedPrivileged.Count -eq 0) { "No Tier 0 app has gone $signInInactiveDays days without a sign-in" }
                     else { "$($unusedPrivileged.Count) app(s) with Tier 0 permissions and no sign-in for $signInInactiveDays days: $(Get-AppListText -App $unusedPrivileged)" }
    if ($msUnusedPrivileged.Count -gt 0) { $unusedCurrent += " | $($msUnusedPrivileged.Count) inactive Microsoft first-party app(s) (expected, not counted)" }

    $settingParams = @{
        Category         = 'Permission Hygiene'
        Setting          = 'Tier 0 Apps with No Sign-In Activity'
        CurrentValue     = $unusedCurrent
        RecommendedValue = 'Remove Tier 0 permissions from apps that never use them'
        Status           = $(if ($unusedPrivileged.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-ENTAPP-019'
        Remediation      = 'Review apps with Tier 0 permissions that have not signed in for 90 days. Remove permissions that are no longer needed, or disable the app. Entra admin center > Entra ID > Enterprise apps > select the app > Sign-in logs.'
        Evidence         = [PSCustomObject]@{ Findings = @($unusedPrivileged); Count = $unusedPrivileged.Count; AppIds = @($unusedAppIds); MicrosoftFirstParty = @($msUnusedPrivileged); MicrosoftFirstPartyCount = $msUnusedPrivileged.Count }
    }
    if ($spSignInUnavailableCloud) {
        $settingParams['Status'] = 'NotApplicable'
        $settingParams['CurrentValue'] = "The service principal sign-in activity report is not available in the $spSignInUnavailableCloud cloud"
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check unused privileged permissions: $_"
}

# ------------------------------------------------------------------
# 20. ENTRA-APPREG-002: Apps with localhost redirect URIs
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with localhost redirect URIs..."
    $localhostApps = @()

    foreach ($app in $allAppRegistrations) {
        $allUris = @()
        if ($app['web'] -and $app['web']['redirectUris']) { $allUris += @($app['web']['redirectUris']) }
        if ($app['spa'] -and $app['spa']['redirectUris']) { $allUris += @($app['spa']['redirectUris']) }
        if ($app['publicClient'] -and $app['publicClient']['redirectUris']) { $allUris += @($app['publicClient']['redirectUris']) }

        $hasLocalhost = $allUris | Where-Object { $_ -match 'localhost|127\.0\.0\.1|\[::1\]' }
        if ($hasLocalhost) {
            $localhostApps += $app['displayName']
        }
    }

    $settingParams = @{
        Category         = 'App Registration Security'
        Setting          = 'Apps with Localhost Redirect URIs'
        CurrentValue     = $(if ($localhostApps.Count -eq 0) { 'No apps have localhost redirect URIs' } else { "$($localhostApps.Count) app(s): $($localhostApps[0..4] -join '; ')$(if ($localhostApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'Remove localhost redirect URIs from production apps'
        Status           = $(if ($localhostApps.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-APPREG-002'
        Remediation      = 'Remove localhost redirect URIs from production app registrations. In shared environments, tokens redirected to localhost can be intercepted. Entra admin center > Entra ID > App registrations > select the app > Authentication.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check localhost redirect URIs: $_"
}

# ------------------------------------------------------------------
# 21. ENTRA-APPREG-003: Apps with HTTP (non-HTTPS) redirect URIs
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with HTTP redirect URIs..."
    $httpApps = @()

    foreach ($app in $allAppRegistrations) {
        $allUris = @()
        if ($app['web'] -and $app['web']['redirectUris']) { $allUris += @($app['web']['redirectUris']) }
        if ($app['spa'] -and $app['spa']['redirectUris']) { $allUris += @($app['spa']['redirectUris']) }

        $hasHttp = $allUris | Where-Object { $_ -match '^http://' -and $_ -notmatch 'localhost|127\.0\.0\.1' }
        if ($hasHttp) {
            $httpApps += $app['displayName']
        }
    }

    $settingParams = @{
        Category         = 'App Registration Security'
        Setting          = 'Apps with HTTP (Non-HTTPS) Redirect URIs'
        CurrentValue     = $(if ($httpApps.Count -eq 0) { 'No apps have insecure HTTP redirect URIs' } else { "$($httpApps.Count) app(s): $($httpApps[0..4] -join '; ')$(if ($httpApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'All redirect URIs should use HTTPS'
        Status           = $(if ($httpApps.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-APPREG-003'
        Remediation      = 'Update HTTP redirect URIs to HTTPS. Non-HTTPS URIs allow token interception via MITM attacks. Entra admin center > Entra ID > App registrations > select the app > Authentication.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check HTTP redirect URIs: $_"
}

# ------------------------------------------------------------------
# 22. ENTRA-APPREG-004: Apps with wildcard redirect URIs
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking apps with wildcard redirect URIs..."
    $wildcardApps = @()

    foreach ($app in $allAppRegistrations) {
        $allUris = @()
        if ($app['web'] -and $app['web']['redirectUris']) { $allUris += @($app['web']['redirectUris']) }
        if ($app['spa'] -and $app['spa']['redirectUris']) { $allUris += @($app['spa']['redirectUris']) }

        $hasWildcard = $allUris | Where-Object { $_ -match '\*' }
        if ($hasWildcard) {
            $wildcardApps += $app['displayName']
        }
    }

    $settingParams = @{
        Category         = 'App Registration Security'
        Setting          = 'Apps with Wildcard Redirect URIs'
        CurrentValue     = $(if ($wildcardApps.Count -eq 0) { 'No apps have wildcard redirect URIs' } else { "$($wildcardApps.Count) app(s): $($wildcardApps[0..4] -join '; ')$(if ($wildcardApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'Avoid wildcard redirect URIs'
        Status           = $(if ($wildcardApps.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-APPREG-004'
        Remediation      = 'Replace wildcard redirect URIs with explicit URIs. Wildcards enable open redirect attacks for token theft. Entra admin center > Entra ID > App registrations > select the app > Authentication.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check wildcard redirect URIs: $_"
}

# ------------------------------------------------------------------
# 23. ENTRA-ENTAPP-020: Foreign apps impersonating Microsoft display names
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking for apps impersonating Microsoft names..."
    $msNames = @('Microsoft Teams', 'Microsoft Graph', 'Microsoft Office', 'Microsoft Azure', 'Microsoft Intune', 'Microsoft Exchange', 'Microsoft SharePoint', 'Microsoft Outlook', 'Microsoft OneDrive', 'Microsoft Defender')
    $impersonators = @()

    # #887/#1001: exclude Microsoft first-party apps from impersonation detection.
    # The allowlist (AppId primary signal, owner-tenant secondary) is loaded once at
    # the top of this script; $thirdPartyForeignApps already has first-party apps removed.
    foreach ($sp in $thirdPartyForeignApps) {
        $name = $sp['displayName']
        foreach ($msName in $msNames) {
            if ($name -eq $msName -or $name -like "$msName *") {
                $impersonators += "$name (AppId: $($sp['appId']))"
                break
            }
        }
    }

    $settingParams = @{
        Category         = 'App Registration Security'
        Setting          = 'Foreign Apps Impersonating Microsoft Names'
        CurrentValue     = $(if ($impersonators.Count -eq 0) { 'No foreign apps impersonate Microsoft display names' } else { "$($impersonators.Count) app(s): $($impersonators[0..2] -join '; ')$(if ($impersonators.Count -gt 3) { '...' })" })
        RecommendedValue = 'No foreign apps should use Microsoft product names'
        Status           = $(if ($impersonators.Count -eq 0) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ENTAPP-020'
        Remediation      = 'Investigate foreign apps using Microsoft product names -- they may be social engineering attempts. Verify the publisher and appId against known Microsoft first-party apps. Remove if suspicious.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check impersonating apps: $_"
}

# ------------------------------------------------------------------
# 24. ENTRA-ENTAPP-021: Multi-tenant apps that should be single-tenant
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking multi-tenant app registrations..."
    $multiTenantApps = @($allAppRegistrations | Where-Object {
        $_['signInAudience'] -in @('AzureADMultipleOrgs', 'AzureADandPersonalMicrosoftAccount')
    } | ForEach-Object { "$($_['displayName']) ($($_['signInAudience']))" })

    $settingParams = @{
        Category         = 'App Registration Security'
        Setting          = 'Multi-Tenant App Registrations'
        CurrentValue     = $(if ($multiTenantApps.Count -eq 0) { 'No multi-tenant app registrations' } else { "$($multiTenantApps.Count) app(s): $($multiTenantApps[0..4] -join '; ')$(if ($multiTenantApps.Count -gt 5) { '...' })" })
        RecommendedValue = 'Use single-tenant (AzureADMyOrg) unless external access is required'
        Status           = $(if ($multiTenantApps.Count -eq 0) { 'Pass' } else { 'Info' })
        CheckId          = 'ENTRA-ENTAPP-021'
        Remediation      = 'Review multi-tenant apps and restrict to AzureADMyOrg if they do not need cross-tenant access. Multi-tenant apps can be accessed by users from any Entra ID tenant. Entra admin center > Entra ID > App registrations > select the app > Authentication > Supported account types.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check multi-tenant apps: $_"
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Enterprise Apps'
