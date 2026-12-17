<#
.SYNOPSIS
    Collects Power Platform tenant governance settings (CISA SCuBA MS.POWERPLATFORM).
.DESCRIPTION
    Reads the Power Platform admin (BAP) API with app-only auth and evaluates the
    nine CISA SCuBA Power Platform policies:

      PP-ENVCREATE-001  Production and sandbox environment creation limited to admins (1.1)
      PP-ENVCREATE-002  Trial environment creation limited to admins (1.2)
      PP-DLP-001        DLP policy covers the default environment (2.1)
      PP-DLP-002        Every non-default environment has a DLP policy (2.2)
      PP-ISOLATION-001  Tenant isolation enabled (3.1)
      PP-ISOLATION-002  Cross-tenant connection allowlist reviewed (3.2, manual)
      PP-CSP-001        Content Security Policy enforced for Power Apps (4.1, manual)
      PP-PORTALS-001    Power Pages site creation limited to admins (5.1)
      PP-SHARE-001      "Share with everyone" disabled for canvas apps (6.1)

    The BAP API accepts a service principal only after the app is registered once
    as a Power Platform management app (New-PowerAppManagementApp). Runs without
    app-only credentials, or before that registration, report the checks as not
    evaluated with setup guidance. Every call is a read; listTenantSettings is a
    POST by API design but changes nothing.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.PARAMETER TenantId
    Tenant ID or domain used for the token request.
.PARAMETER ClientId
    Application (client) ID of the assessment app registration.
.PARAMETER CertificateThumbprint
    Thumbprint of the app's certificate in the CurrentUser or LocalMachine My store.
.PARAMETER ClientSecret
    Client secret of the app registration, as a SecureString.
.PARAMETER M365Environment
    Cloud: commercial, gcc, gcchigh or dod.
.EXAMPLE
    PS> .\PowerPlatform\Get-PowerPlatformSecurityConfig.ps1 -TenantId 'contoso.onmicrosoft.com' -ClientId $appId -CertificateThumbprint $thumb

    Evaluates the Power Platform policies with certificate auth.
.NOTES
    Author:  Daren9m
    Endpoints follow CISA ScubaGear's Power Platform REST provider.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [string]$TenantId,

    [Parameter()]
    [string]$ClientId,

    [Parameter()]
    [string]$CertificateThumbprint,

    [Parameter()]
    [System.Security.SecureString]$ClientSecret,

    [Parameter()]
    [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
    [string]$M365Environment = 'commercial'
)

$ErrorActionPreference = 'Stop'

$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# ─── Helpers ─────────────────────────────────────────────────────

function Get-PowerPlatformEndpoint {
    <#
    .SYNOPSIS
        Returns the BAP base URL, token scope and sign-in authority for a cloud.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$Environment
    )
    switch ($Environment) {
        'gcc'     { @{ Bap = 'https://gov.api.bap.microsoft.us';  Scope = 'https://gov.service.powerapps.us//.default';    Authority = 'https://login.microsoftonline.com' } }
        'gcchigh' { @{ Bap = 'https://high.api.bap.microsoft.us'; Scope = 'https://high.service.powerapps.us//.default';   Authority = 'https://login.microsoftonline.us' } }
        'dod'     { @{ Bap = 'https://api.appsplatform.us';       Scope = 'https://service.apps.appsplatform.us//.default'; Authority = 'https://login.microsoftonline.us' } }
        default   { @{ Bap = 'https://api.bap.microsoft.com';     Scope = 'https://service.powerapps.com//.default';        Authority = 'https://login.microsoftonline.com' } }
    }
}

function Get-Base64UrlString {
    <#
    .SYNOPSIS
        Base64url-encodes bytes (RFC 7515) for a JWT segment.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [byte[]]$Bytes
    )
    [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Get-PowerPlatformCertificate {
    <#
    .SYNOPSIS
        Finds a certificate with a private key by thumbprint in the CurrentUser or LocalMachine My store.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        [Parameter(Mandatory)]
        [string]$Thumbprint
    )
    foreach ($location in @('CurrentUser', 'LocalMachine')) {
        $store = $null
        try {
            $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', $location)
            $store.Open('ReadOnly')
            $found = $store.Certificates.Find('FindByThumbprint', $Thumbprint, $false)
            if ($found.Count -gt 0 -and $found[0].HasPrivateKey) { return $found[0] }
        }
        catch {
            Write-Verbose "Certificate store $location\My not readable: $($_.Exception.Message)"
        }
        finally {
            if ($store) { $store.Close() }
        }
    }
    throw "No certificate with a private key and thumbprint $Thumbprint was found in the CurrentUser or LocalMachine My store."
}

function Get-PowerPlatformClientAssertion {
    <#
    .SYNOPSIS
        Builds a signed JWT client assertion for certificate-based client credentials.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,

        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter(Mandatory)]
        [string]$Audience
    )
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $header = @{ alg = 'RS256'; typ = 'JWT'; x5t = (Get-Base64UrlString -Bytes $Certificate.GetCertHash()) } | ConvertTo-Json -Compress
    $payload = @{ aud = $Audience; iss = $AppId; sub = $AppId; jti = [guid]::NewGuid().ToString(); nbf = $now; exp = $now + 600 } | ConvertTo-Json -Compress
    $unsigned = (Get-Base64UrlString -Bytes ([Text.Encoding]::UTF8.GetBytes($header))) + '.' + (Get-Base64UrlString -Bytes ([Text.Encoding]::UTF8.GetBytes($payload)))
    $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)
    $signature = $rsa.SignData([Text.Encoding]::UTF8.GetBytes($unsigned), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    return $unsigned + '.' + (Get-Base64UrlString -Bytes $signature)
}

function Get-PowerPlatformAccessToken {
    <#
    .SYNOPSIS
        Acquires an app-only BAP token with a client secret or a certificate.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Endpoint,

        [Parameter(Mandatory)]
        [string]$Tenant,

        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$Thumbprint,

        [Parameter()]
        [System.Security.SecureString]$Secret
    )
    $tokenUri = "$($Endpoint.Authority)/$Tenant/oauth2/v2.0/token"
    $body = @{ client_id = $AppId; scope = $Endpoint.Scope; grant_type = 'client_credentials' }
    if ($Thumbprint) {
        $cert = Get-PowerPlatformCertificate -Thumbprint $Thumbprint
        $body['client_assertion_type'] = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
        $body['client_assertion'] = Get-PowerPlatformClientAssertion -Certificate $cert -AppId $AppId -Audience $tokenUri
    }
    else {
        $body['client_secret'] = [System.Net.NetworkCredential]::new('', $Secret).Password
    }
    $response = Invoke-RestMethod -Method POST -Uri $tokenUri -Body $body -ContentType 'application/x-www-form-urlencoded' -ErrorAction Stop
    if (-not $response.access_token) { throw 'The token endpoint returned no access_token.' }
    return [string]$response.access_token
}

function Get-PowerPlatformTokenTenantId {
    <#
    .SYNOPSIS
        Reads the tenant GUID (tid claim) from an access token.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Token
    )
    try {
        $segment = $Token.Split('.')[1].Replace('-', '+').Replace('_', '/')
        switch ($segment.Length % 4) { 2 { $segment += '==' } 3 { $segment += '=' } }
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($segment)) | ConvertFrom-Json
        return [string]$claims.tid
    }
    catch {
        Write-Verbose "Could not read the tenant ID from the token: $($_.Exception.Message)"
        return ''
    }
}

function Get-PowerPlatformApiResponse {
    <#
    .SYNOPSIS
        Calls a read-only BAP endpoint and returns the parsed response.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri,

        [Parameter()]
        [ValidateSet('GET', 'POST')]
        [string]$Method = 'GET'
    )
    $headers = @{ Authorization = "Bearer $script:ppToken"; Accept = 'application/json' }
    Invoke-RestMethod -Method $Method -Uri $Uri -Headers $headers -ContentType 'application/json' -ErrorAction Stop
}

function Get-PowerPlatformErrorReason {
    <#
    .SYNOPSIS
        Turns a BAP error into a reason, naming the management app setup on 401/403.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )
    $code = $null
    if ($ErrorRecord.Exception.PSObject.Properties['Response'] -and $ErrorRecord.Exception.Response) {
        try { $code = [int]$ErrorRecord.Exception.Response.StatusCode } catch { $code = $null }
    }
    $text = "$($ErrorRecord.Exception.Message) $($ErrorRecord.ErrorDetails.Message)"
    if (-not $code -and $text -match '\b(401|403)\b') { $code = [int]$Matches[1] }
    if ($code -in @(401, 403) -or $text -match 'Forbidden|Unauthorized') {
        return "The Power Platform admin API refused the service principal (HTTP $code). Register the app once as a Power Platform management app: as a Power Platform administrator run Grant-M365AssessPowerPlatformAccess -ClientId <ClientId> (it runs New-PowerAppManagementApp)."
    }
    return (($text -split "`r?`n")[0]).Trim()
}

function Get-PowerPlatformDlpScope {
    <#
    .SYNOPSIS
        Normalises a BAP apiPolicies entry to its environment scope.
    .DESCRIPTION
        The 2016-11-01 apiPolicies response nests the environment filter under
        properties.definition.constraints.environmentFilter1. No filter means the
        policy applies to all environments; filterType include means only the
        listed environments; anything else means all except the listed ones.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [object]$Policy
    )
    $filter = $null
    if ($Policy.properties -and $Policy.properties.definition -and $Policy.properties.definition.constraints) {
        $filter = $Policy.properties.definition.constraints.environmentFilter1
    }
    $type = 'AllEnvironments'
    $envNames = @()
    if ($filter) {
        $type = if ($filter.parameters.filterType -eq 'include') { 'OnlyEnvironments' } else { 'ExceptEnvironments' }
        $envNames = @($filter.parameters.environments | ForEach-Object { if ($_.name) { [string]$_.name } else { [string]$_ } })
    }
    [PSCustomObject]@{
        Name            = [string]$Policy.properties.displayName
        EnvironmentType = $type
        Environments    = $envNames
    }
}

function Test-PowerPlatformDlpCoverage {
    <#
    .SYNOPSIS
        Returns $true when at least one DLP policy applies to the named environment.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Scope,

        [Parameter(Mandatory)]
        [string]$EnvironmentName
    )
    foreach ($s in $Scope) {
        if ($s.EnvironmentType -eq 'AllEnvironments') { return $true }
        if ($s.EnvironmentType -eq 'OnlyEnvironments' -and $s.Environments -contains $EnvironmentName) { return $true }
        if ($s.EnvironmentType -eq 'ExceptEnvironments' -and $s.Environments -notcontains $EnvironmentName) { return $true }
    }
    return $false
}

# ─── Check metadata ──────────────────────────────────────────────

$ppSettingNames = @{
    'PP-ENVCREATE-001' = 'Production and Sandbox Environment Creation Restricted to Admins'
    'PP-ENVCREATE-002' = 'Trial Environment Creation Restricted to Admins'
    'PP-DLP-001'       = 'DLP Policy Covers the Default Environment'
    'PP-DLP-002'       = 'Every Non-Default Environment Has a DLP Policy'
    'PP-ISOLATION-001' = 'Tenant Isolation Enabled'
    'PP-ISOLATION-002' = 'Cross-Tenant Connection Allowlist Reviewed'
    'PP-PORTALS-001'   = 'Power Pages Site Creation Restricted to Admins'
    'PP-SHARE-001'     = 'Share with Everyone Disabled for Canvas Apps'
}
$ppApiCheckIds = @($ppSettingNames.Keys | Sort-Object)
$ppEndpoint = Get-PowerPlatformEndpoint -Environment $M365Environment
$ppSetupPermission = 'Power Platform management app registration (New-PowerAppManagementApp)'

# ─── Content Security Policy (4.1): no API, always manual ────────
$settingParams = @{
    Category         = 'Power Platform - Environments'
    Setting          = 'Content Security Policy Enforced for Power Apps'
    CurrentValue     = 'Not readable through the Power Platform admin API; CSP is set per Dataverse environment'
    RecommendedValue = 'CSP enforced for model-driven and canvas apps in every Dataverse environment'
    Status           = 'Review'
    CheckId          = 'PP-CSP-001'
    Remediation      = 'Power Platform admin center > Manage > Environments > select each Dataverse environment > Settings > Product > Privacy + Security > Content security policy: turn on Enforce content security policy for Model-driven and Canvas apps.'
}
Add-Setting @settingParams

# ─── Token ───────────────────────────────────────────────────────
$script:ppToken = $null
$ppSkipReason = $null
if (-not $ClientId -or -not ($CertificateThumbprint -or $ClientSecret)) {
    $ppSkipReason = 'Power Platform checks need app-only auth: run with -ClientId plus -CertificateThumbprint or -ClientSecret, after registering the app as a Power Platform management app once with Grant-M365AssessPowerPlatformAccess (New-PowerAppManagementApp).'
}
elseif (-not $TenantId) {
    $ppSkipReason = 'Power Platform checks need -TenantId for the app-only token request.'
}
else {
    try {
        $tokenParams = @{ Endpoint = $ppEndpoint; Tenant = $TenantId; AppId = $ClientId }
        if ($CertificateThumbprint) { $tokenParams['Thumbprint'] = $CertificateThumbprint } else { $tokenParams['Secret'] = $ClientSecret }
        $script:ppToken = Get-PowerPlatformAccessToken @tokenParams
    }
    catch {
        $ppSkipReason = "Could not get a Power Platform admin API token: $((("$($_.Exception.Message)") -split "`r?`n")[0])"
    }
}

if ($ppSkipReason) {
    Write-Warning $ppSkipReason
    $gapParams = @{
        Source             = 'Power Platform admin API'
        Reason             = $ppSkipReason
        CheckId            = $ppApiCheckIds
        Category           = 'Power Platform'
        SettingName        = $ppSettingNames
        EvidenceSource     = $ppEndpoint.Bap
        PermissionRequired = $ppSetupPermission
    }
    Register-EvidenceGap @gapParams
}
else {
    # ─── Tenant settings (1.1, 1.2, 5.1, 6.1) ───────────────────
    $tenantSettingsUri = "$($ppEndpoint.Bap)/providers/Microsoft.BusinessAppPlatform/listTenantSettings?api-version=2023-06-01"
    $tenantSettings = $null
    try {
        $tenantSettings = Get-PowerPlatformApiResponse -Uri $tenantSettingsUri -Method POST
    }
    catch {
        $gapParams = @{
            Source             = 'Power Platform tenant settings'
            Reason             = Get-PowerPlatformErrorReason -ErrorRecord $_
            CheckId            = @('PP-ENVCREATE-001', 'PP-ENVCREATE-002', 'PP-PORTALS-001', 'PP-SHARE-001')
            Category           = 'Power Platform'
            SettingName        = $ppSettingNames
            EvidenceSource     = $tenantSettingsUri
            PermissionRequired = $ppSetupPermission
        }
        Register-EvidenceGap @gapParams
    }

    if ($tenantSettings) {
        $shareSetting = $null
        if ($tenantSettings.powerPlatform -and $tenantSettings.powerPlatform.powerApps) {
            $shareSetting = $tenantSettings.powerPlatform.powerApps.disableShareWithEveryone
        }
        $tenantChecks = @(
            @{ CheckId = 'PP-ENVCREATE-001'; Value = $tenantSettings.disableEnvironmentCreationByNonAdminUsers; Field = 'disableEnvironmentCreationByNonAdminUsers'
               Category = 'Power Platform - Environments'
               Remediation = 'Power Platform admin center > Settings > Tenant settings > Environment creation (Production and sandbox): set to Only specific admins.' }
            @{ CheckId = 'PP-ENVCREATE-002'; Value = $tenantSettings.disableTrialEnvironmentCreationByNonAdminUsers; Field = 'disableTrialEnvironmentCreationByNonAdminUsers'
               Category = 'Power Platform - Environments'
               Remediation = 'Power Platform admin center > Settings > Tenant settings > Trial environments: set to Only specific admins.' }
            @{ CheckId = 'PP-PORTALS-001'; Value = $tenantSettings.disablePortalsCreationByNonAdminUsers; Field = 'disablePortalsCreationByNonAdminUsers'
               Category = 'Power Platform - Power Pages'
               Remediation = 'As a Power Platform administrator, run Set-TenantSettings with disablePortalsCreationByNonAdminUsers set to $true (Microsoft.PowerApps.Administration.PowerShell), or set it in the Power Platform admin center tenant settings.' }
            @{ CheckId = 'PP-SHARE-001'; Value = $shareSetting; Field = 'powerPlatform.powerApps.disableShareWithEveryone'
               Category = 'Power Platform - Sharing'
               Remediation = 'As a Power Platform administrator, run Set-TenantSettings with powerPlatform.powerApps.disableShareWithEveryone set to $true (Microsoft.PowerApps.Administration.PowerShell).' }
        )
        foreach ($check in $tenantChecks) {
            if ($null -eq $check.Value) {
                $gapParams = @{
                    Source         = 'Power Platform tenant settings'
                    Reason         = "The tenant settings response did not include $($check.Field)."
                    CheckId        = @($check.CheckId)
                    Category       = $check.Category
                    SettingName    = $ppSettingNames
                    EvidenceSource = $tenantSettingsUri
                }
                Register-EvidenceGap @gapParams
                continue
            }
            $restricted = [bool]$check.Value
            $settingParams = @{
                Category         = $check.Category
                Setting          = $ppSettingNames[$check.CheckId]
                CurrentValue     = "$($check.Field) = $restricted"
                RecommendedValue = "$($check.Field) = True"
                Status           = if ($restricted) { 'Pass' } else { 'Fail' }
                CheckId          = $check.CheckId
                Remediation      = $check.Remediation
                EvidenceSource   = $tenantSettingsUri
            }
            Add-Setting @settingParams
        }
    }

    # ─── DLP coverage (2.1, 2.2) ─────────────────────────────────
    $environmentsUri = "$($ppEndpoint.Bap)/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments?api-version=2023-06-01"
    $dlpUri = "$($ppEndpoint.Bap)/providers/Microsoft.BusinessAppPlatform/scopes/admin/apiPolicies?api-version=2016-11-01"
    $dlpScope = $null
    $environments = $null
    try {
        $dlpResponse = Get-PowerPlatformApiResponse -Uri $dlpUri
        $dlpScope = @(@($dlpResponse.value) | Where-Object { $_ } | ForEach-Object { Get-PowerPlatformDlpScope -Policy $_ })
    }
    catch {
        $gapParams = @{
            Source             = 'Power Platform DLP policies'
            Reason             = Get-PowerPlatformErrorReason -ErrorRecord $_
            CheckId            = @('PP-DLP-001', 'PP-DLP-002')
            Category           = 'Power Platform - DLP'
            SettingName        = $ppSettingNames
            EvidenceSource     = $dlpUri
            PermissionRequired = $ppSetupPermission
        }
        Register-EvidenceGap @gapParams
    }
    try {
        $envResponse = Get-PowerPlatformApiResponse -Uri $environmentsUri
        $environments = @(@($envResponse.value) | Where-Object { $_ })
    }
    catch {
        $gapParams = @{
            Source             = 'Power Platform environments'
            Reason             = Get-PowerPlatformErrorReason -ErrorRecord $_
            CheckId            = @('PP-DLP-001', 'PP-DLP-002')
            Category           = 'Power Platform - DLP'
            SettingName        = $ppSettingNames
            EvidenceSource     = $environmentsUri
            PermissionRequired = $ppSetupPermission
        }
        Register-EvidenceGap @gapParams
    }

    if ($null -ne $dlpScope -and $null -ne $environments) {
        $defaultEnv = $environments | Where-Object { $_.properties.isDefault -eq $true } | Select-Object -First 1
        $nonDefault = @($environments | Where-Object { $_.properties.isDefault -ne $true })

        $defaultName = if ($defaultEnv) { [string]$defaultEnv.name } else { '' }
        $defaultCovered = $defaultName -and (Test-PowerPlatformDlpCoverage -Scope $dlpScope -EnvironmentName $defaultName)
        $coveringNames = @($dlpScope | Where-Object { $defaultName -and (Test-PowerPlatformDlpCoverage -Scope @($_) -EnvironmentName $defaultName) } | ForEach-Object { $_.Name })
        $settingParams = @{
            Category         = 'Power Platform - DLP'
            Setting          = $ppSettingNames['PP-DLP-001']
            CurrentValue     = if ($defaultCovered) { "Covered by: $($coveringNames -join ', ')" } elseif (-not $defaultName) { 'No default environment was returned' } else { "No DLP policy applies to the default environment ($($dlpScope.Count) policies in the tenant)" }
            RecommendedValue = 'At least one DLP policy restricting connectors in the default environment'
            Status           = if ($defaultCovered) { 'Pass' } else { 'Fail' }
            CheckId          = 'PP-DLP-001'
            Remediation      = 'Power Platform admin center > Security > Data and privacy > Data policies: create a policy that applies to the default environment (or all environments) and moves non-business connectors out of the Business group.'
            EvidenceSource   = $dlpUri
        }
        Add-Setting @settingParams

        $uncovered = @($nonDefault | Where-Object { -not (Test-PowerPlatformDlpCoverage -Scope $dlpScope -EnvironmentName ([string]$_.name)) })
        $uncoveredNames = @($uncovered | ForEach-Object { if ($_.properties.displayName) { [string]$_.properties.displayName } else { [string]$_.name } })
        $settingParams = @{
            Category         = 'Power Platform - DLP'
            Setting          = $ppSettingNames['PP-DLP-002']
            CurrentValue     = if ($nonDefault.Count -eq 0) { 'No non-default environments' } elseif ($uncovered.Count -eq 0) { "All $($nonDefault.Count) non-default environments are covered" } else { "$($uncovered.Count) of $($nonDefault.Count) non-default environments have no DLP policy: $(($uncoveredNames | Select-Object -First 10) -join ', ')" }
            RecommendedValue = 'Every non-default environment covered by at least one DLP policy'
            Status           = if ($uncovered.Count -eq 0) { 'Pass' } else { 'Fail' }
            CheckId          = 'PP-DLP-002'
            Remediation      = 'Power Platform admin center > Security > Data and privacy > Data policies: add a policy scoped to all environments, or add each uncovered environment to an existing policy.'
            EvidenceSource   = $dlpUri
        }
        Add-Setting @settingParams
    }

    # ─── Tenant isolation (3.1, 3.2) ─────────────────────────────
    $ppTenantGuid = Get-PowerPlatformTokenTenantId -Token $script:ppToken
    if (-not $ppTenantGuid) { $ppTenantGuid = $TenantId }
    $isolationUri = "$($ppEndpoint.Bap)/providers/PowerPlatform.Governance/v1/tenants/$ppTenantGuid/tenantIsolationPolicy?api-version=2020-06-01"
    $isolationRead = $false
    $isolation = $null
    try {
        $isolation = Get-PowerPlatformApiResponse -Uri $isolationUri
        $isolationRead = $true
    }
    catch {
        $gapParams = @{
            Source             = 'Power Platform tenant isolation policy'
            Reason             = Get-PowerPlatformErrorReason -ErrorRecord $_
            CheckId            = @('PP-ISOLATION-001', 'PP-ISOLATION-002')
            Category           = 'Power Platform - Tenant Isolation'
            SettingName        = $ppSettingNames
            EvidenceSource     = $isolationUri
            PermissionRequired = $ppSetupPermission
        }
        Register-EvidenceGap @gapParams
    }

    if ($isolationRead) {
        # Never configured: the API returns null (or the text "null").
        $configured = $isolation -and "$isolation" -ne 'null' -and $isolation.properties
        $isolationOn = $configured -and ($isolation.properties.isDisabled -eq $false)
        $settingParams = @{
            Category         = 'Power Platform - Tenant Isolation'
            Setting          = $ppSettingNames['PP-ISOLATION-001']
            CurrentValue     = if (-not $configured) { 'Tenant isolation has never been configured' } elseif ($isolationOn) { 'Enabled' } else { 'Disabled' }
            RecommendedValue = 'Enabled'
            Status           = if ($isolationOn) { 'Pass' } else { 'Fail' }
            CheckId          = 'PP-ISOLATION-001'
            Remediation      = 'Power Platform admin center > Security > Identity and access > Tenant isolation: turn on tenant isolation.'
            EvidenceSource   = $isolationUri
        }
        Add-Setting @settingParams

        # The allowlist is a judgement call: report what is there for review.
        $allowed = @()
        if ($configured -and $isolation.properties.allowedTenants) { $allowed = @($isolation.properties.allowedTenants) }
        $allowedText = @($allowed | ForEach-Object {
            $dir = @()
            if ($_.direction.inbound) { $dir += 'inbound' }
            if ($_.direction.outbound) { $dir += 'outbound' }
            "$($_.tenantId) ($($dir -join '+'))"
        })
        $allowValue = if (-not $isolationOn) { 'Tenant isolation is off, so no allowlist applies (see PP-ISOLATION-001)' }
        elseif ($allowed.Count -eq 0) { 'Allowlist is empty: all cross-tenant connections are blocked' }
        else { "$($allowed.Count) allowed tenant(s): $(($allowedText | Select-Object -First 10) -join ', ')" }
        $settingParams = @{
            Category         = 'Power Platform - Tenant Isolation'
            Setting          = $ppSettingNames['PP-ISOLATION-002']
            CurrentValue     = $allowValue
            RecommendedValue = 'Only trusted tenants on the inbound and outbound allowlist (empty is fine when no cross-tenant connections are needed)'
            Status           = 'Review'
            CheckId          = 'PP-ISOLATION-002'
            Remediation      = 'Power Platform admin center > Security > Identity and access > Tenant isolation: confirm every allowed tenant and direction is a trusted partner, and remove the rest.'
            EvidenceSource   = $isolationUri
        }
        Add-Setting @settingParams
    }
}

# ─── Output ──────────────────────────────────────────────────────
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Power Platform'
