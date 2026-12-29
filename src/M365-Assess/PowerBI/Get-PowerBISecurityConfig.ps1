<#
.SYNOPSIS
    Collects Power BI security and tenant configuration settings.
.DESCRIPTION
    Queries Power BI tenant settings for security-relevant configuration including
    guest access, external sharing, publish to web, sensitivity labels, and service
    principal restrictions. Returns a structured inventory of settings with current
    values and CIS benchmark recommendations.

    Requires the MicrosoftPowerBIMgmt PowerShell module.
    Reads tenant settings from the Fabric admin API (GET /v1/admin/tenantsettings)
    with the Power BI access token.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service PowerBI
    PS> .\PowerBI\Get-PowerBISecurityConfig.ps1

    Displays Power BI security configuration settings.
.EXAMPLE
    PS> .\PowerBI\Get-PowerBISecurityConfig.ps1 -OutputPath '.\powerbi-security-config.csv'

    Exports the security configuration to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
    [string]$M365Environment = 'commercial'
)

# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Verify Power BI connection by attempting to get an access token
try {
    Get-PowerBIAccessToken -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
}
catch {
    Write-Error "Power BI connection check failed: $($_.Exception.Message). Ensure you have run Connect-PowerBIServiceAccount."
    return
}

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ─── Retrieve all tenant settings ────────────────────────────────
# Tenant settings are served by the Fabric admin API, not the Power BI REST API:
# 'admin/tenantSettings' under api.powerbi.com returned 404 on every tenant (#1238).
# GET {fabric}/v1/admin/tenantsettings returns { value: [ { settingName, enabled,
# enabledSecurityGroups, ... } ], continuationToken }. The Power BI access token is
# accepted (same Entra resource). Caller must be a Fabric/Power BI administrator.
$pbiCheckIds = @(
    'POWERBI-GUEST-001', 'POWERBI-GUEST-002', 'POWERBI-GUEST-003',
    'POWERBI-SHARING-001', 'POWERBI-SHARING-002', 'POWERBI-SHARING-003', 'POWERBI-SHARING-004',
    'POWERBI-INFOPROT-001', 'POWERBI-AUTH-001', 'POWERBI-AUTH-002', 'POWERBI-AUTH-003',
    'POWERBI-SERVICEPRINCIPAL-001'
)
# Fabric admin API hosts by cloud. Only the commercial host is documented; GCC,
# GCC High and DoD are left out until confirmed, so they report Unknown with a
# reason instead of calling a guessed host.
$fabricHosts = @{
    'commercial' = 'https://api.fabric.microsoft.com'
}
$cloud = if ($M365Environment) { $M365Environment.ToLowerInvariant() } else { 'commercial' }
$fabricHost = $fabricHosts[$cloud]
$tenantSettingsUri = if ($fabricHost) { "$fabricHost/v1/admin/tenantsettings" } else { '' }

$script:settingsError = $null
$allSettings = @()
try {
    if (-not $fabricHost) {
        throw "The Fabric admin API host for the '$cloud' cloud is not confirmed yet"
    }
    $authHeader = Get-PowerBIAccessToken -ErrorAction Stop -WarningAction SilentlyContinue
    $headers = @{}
    foreach ($key in @($authHeader.Keys)) { $headers[$key] = $authHeader[$key] }
    $nextUri = $tenantSettingsUri
    $pageCount = 0
    $collected = [System.Collections.Generic.List[object]]::new()
    while ($nextUri) {
        $pageCount++
        if ($pageCount -gt 20) { throw 'Fabric tenant settings paging did not finish after 20 pages' }
        $page = Invoke-RestMethod -Uri $nextUri -Headers $headers -Method Get -ErrorAction Stop
        if ($null -eq $page -or -not $page.PSObject.Properties['value']) {
            throw 'Fabric tenant settings response has no value collection'
        }
        foreach ($item in @($page.value)) { if ($item) { $collected.Add($item) } }
        $nextUri = if ($page.PSObject.Properties['continuationToken'] -and $page.continuationToken) {
            "$tenantSettingsUri`?continuationToken=$([uri]::EscapeDataString([string]$page.continuationToken))"
        }
        else { $null }
    }
    $allSettings = @($collected)
}
catch {
    $errMsg = $_.Exception.Message
    $script:settingsError = if ($errMsg -match '401|403|Forbidden|Unauthorized') {
        # A user needs the Fabric administrator role; an app registration can't hold it and
        # instead needs the read-only admin API tenant setting for its service principal.
        "Access denied reading Fabric tenant settings. Delegated: the account needs the Fabric administrator role. App-only: a Fabric administrator runs Grant-M365AssessFabricAccess once, which turns on 'Service principals can access read-only admin APIs' for a security group that holds the app. ($errMsg)"
    }
    else {
        "Could not read Fabric tenant settings: $errMsg"
    }
    Write-Warning $script:settingsError
    $allSettings = @()
    $gapParams = @{
        Source             = 'Fabric tenant settings'
        Reason             = $script:settingsError
        CheckId            = $pbiCheckIds
        Category           = 'Power BI'
        EvidenceSource     = $(if ($tenantSettingsUri) { "GET $tenantSettingsUri" } else { 'GET /v1/admin/tenantsettings' })
        PermissionRequired = 'Fabric administrator role (delegated) or read-only admin API access for the service principal (app-only)'
    }
    Register-EvidenceGap @gapParams
}

# Helper: look up a setting by settingName and return its enabled value
function Get-TenantSetting {
    param([string]$SettingName)
    $match = $allSettings | Where-Object { $_.settingName -eq $SettingName } | Select-Object -First 1
    if ($match) { return [bool]$match.enabled }
    return $null
}

# ─── CIS 9.1.1: Guest user access restricted ────────────────────
# When AllowGuestLookup is disabled, guest users cannot browse the tenant directory
$guestLookup = Get-TenantSetting -SettingName 'AllowGuestLookup'
$guestStatus = if ($guestLookup -eq $false) { 'Pass' } elseif ($null -eq $guestLookup) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Guest Access'
    Setting          = 'Guest User Access Restricted'
    CurrentValue     = if ($null -eq $guestLookup) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $guestLookup)" }
    RecommendedValue = 'True'
    Status           = $guestStatus
    CheckId          = 'POWERBI-GUEST-001'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Allow guest users to browse and access Power BI content > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.2: External user invitations restricted ────────────
$guestInvite = Get-TenantSetting -SettingName 'ElevatedGuestsTenant'
$inviteStatus = if ($guestInvite -eq $false) { 'Pass' } elseif ($null -eq $guestInvite) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Guest Access'
    Setting          = 'External User Invitations Restricted'
    CurrentValue     = if ($null -eq $guestInvite) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $guestInvite)" }
    RecommendedValue = 'True'
    Status           = $inviteStatus
    CheckId          = 'POWERBI-GUEST-002'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Invite external users to your organization > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.3: Guest access to content restricted ──────────────
$guestContent = Get-TenantSetting -SettingName 'AllowGuestUserToAccessSharedContent'
$contentStatus = if ($guestContent -eq $false) { 'Pass' } elseif ($null -eq $guestContent) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Guest Access'
    Setting          = 'Guest Access to Content Restricted'
    CurrentValue     = if ($null -eq $guestContent) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $guestContent)" }
    RecommendedValue = 'True'
    Status           = $contentStatus
    CheckId          = 'POWERBI-GUEST-003'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Allow Azure Active Directory guest users to access Power BI > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.4: Publish to web restricted ───────────────────────
$publishToWeb = Get-TenantSetting -SettingName 'PublishToWeb'
# PublishToWeb on = anyone can publish reports to the public web; restricted = off.
$publishStatus = if ($publishToWeb -eq $false) { 'Pass' } elseif ($null -eq $publishToWeb) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Sharing'
    Setting          = 'Publish to Web Restricted'
    CurrentValue     = if ($null -eq $publishToWeb) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $publishToWeb)" }
    RecommendedValue = 'True'
    Status           = $publishStatus
    CheckId          = 'POWERBI-SHARING-001'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Publish to web > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.5: R and Python visuals disabled ───────────────────
$rPython = Get-TenantSetting -SettingName 'RScriptVisual'
$rPythonStatus = if ($rPython -eq $false) { 'Pass' } elseif ($null -eq $rPython) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Sharing'
    Setting          = 'R and Python Visuals Disabled'
    CurrentValue     = if ($null -eq $rPython) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $rPython)" }
    RecommendedValue = 'True'
    Status           = $rPythonStatus
    CheckId          = 'POWERBI-SHARING-002'
    Remediation      = 'Power BI Admin Portal > Tenant settings > R and Python visuals > Interact with and share R and Python visuals > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.6: Sensitivity labels enabled ──────────────────────
$sensitivityLabels = Get-TenantSetting -SettingName 'EimInformationProtectionEdit'
$labelsStatus = if ($sensitivityLabels -eq $true) { 'Pass' } elseif ($null -eq $sensitivityLabels) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Information Protection'
    Setting          = 'Sensitivity Labels Enabled'
    CurrentValue     = if ($null -eq $sensitivityLabels) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$sensitivityLabels" }
    RecommendedValue = 'True'
    Status           = $labelsStatus
    CheckId          = 'POWERBI-INFOPROT-001'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Information protection > Allow users to apply sensitivity labels for content > Enabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.7: Shareable links restricted ──────────────────────
$shareLinks = Get-TenantSetting -SettingName 'ShareLinkToEntireOrg'
$shareStatus = if ($shareLinks -eq $false) { 'Pass' } elseif ($null -eq $shareLinks) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Sharing'
    Setting          = 'Shareable Links Restricted'
    CurrentValue     = if ($null -eq $shareLinks) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $shareLinks)" }
    RecommendedValue = 'True'
    Status           = $shareStatus
    CheckId          = 'POWERBI-SHARING-003'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Allow shareable links to grant access to everyone in your organization > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.8: External data sharing restricted ────────────────
$extDataSharing = Get-TenantSetting -SettingName 'AllowExternalDataSharingSwitch'
$extStatus = if ($extDataSharing -eq $false) { 'Pass' } elseif ($null -eq $extDataSharing) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Sharing'
    Setting          = 'External Data Sharing Restricted'
    CurrentValue     = if ($null -eq $extDataSharing) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $extDataSharing)" }
    RecommendedValue = 'True'
    Status           = $extStatus
    CheckId          = 'POWERBI-SHARING-004'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Export and sharing > Allow external data sharing > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.9: Block ResourceKey Authentication ────────────────
$blockResKey = Get-TenantSetting -SettingName 'BlockResourceKeyAuthentication'
$resKeyStatus = if ($blockResKey -eq $true) { 'Pass' } elseif ($null -eq $blockResKey) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Authentication'
    Setting          = 'Block ResourceKey Authentication'
    CurrentValue     = if ($null -eq $blockResKey) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$blockResKey" }
    RecommendedValue = 'True'
    Status           = $resKeyStatus
    CheckId          = 'POWERBI-AUTH-001'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Developer settings > Block ResourceKey Authentication > Enabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.10: Service Principal API access restricted ────────
$spAccess = Get-TenantSetting -SettingName 'ServicePrincipalAccess'
$spStatus = if ($spAccess -eq $false) { 'Pass' } elseif ($null -eq $spAccess) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Authentication'
    Setting          = 'Service Principal API Access Restricted'
    CurrentValue     = if ($null -eq $spAccess) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $spAccess)" }
    RecommendedValue = 'True'
    Status           = $spStatus
    CheckId          = 'POWERBI-AUTH-002'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Developer settings > Allow service principals to use Power BI APIs > Disabled or restricted to specific security groups'
}
Add-Setting @settingParams

# ─── CIS 9.1.11: Service Principal profiles restricted ──────────
$spProfiles = Get-TenantSetting -SettingName 'AllowServicePrincipalsCreateAndUseProfiles'
$spProfileStatus = if ($spProfiles -eq $false) { 'Pass' } elseif ($null -eq $spProfiles) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category         = 'Power BI - Authentication'
    Setting          = 'Service Principal Profiles Restricted'
    CurrentValue     = if ($null -eq $spProfiles) { if ($script:settingsError) { $script:settingsError } else { 'Not found' } } else { "$(-not $spProfiles)" }
    RecommendedValue = 'True'
    Status           = $spProfileStatus
    CheckId          = 'POWERBI-AUTH-003'
    Remediation      = 'Power BI Admin Portal > Tenant settings > Developer settings > Allow service principals to create and use profiles > Disabled'
}
Add-Setting @settingParams

# ─── CIS 9.1.12: Service principals can create workspaces, connections and pipelines ─
# Fabric tenant setting ServicePrincipalCreateWorkspace (split from the old service
# principal API setting in 2025). Restricted = off, or on for named security groups.
$spCreate = $allSettings | Where-Object { $_.settingName -eq 'ServicePrincipalCreateWorkspace' } | Select-Object -First 1
$spCreateGroups = @(if ($spCreate -and $spCreate.enabledSecurityGroups) { @($spCreate.enabledSecurityGroups) })
$spCreateStatus = if (-not $spCreate) { 'Review' } elseif ($spCreate.enabled -eq $false -or $spCreateGroups.Count -gt 0) { 'Pass' } else { 'Fail' }
$spCreateValue = if (-not $spCreate) {
    if ($script:settingsError) { $script:settingsError } else { 'Not found' }
}
elseif ($spCreate.enabled -eq $false) { 'Disabled' }
elseif ($spCreateGroups.Count -gt 0) { "Enabled for $($spCreateGroups.Count) security group(s): " + (($spCreateGroups | ForEach-Object { $_.name }) -join ', ') }
else { 'Enabled for the entire organization' }
$settingParams = @{
    Category         = 'Power BI - Authentication'
    Setting          = 'Service Principals Can Create Workspaces, Connections and Pipelines'
    CurrentValue     = $spCreateValue
    RecommendedValue = 'Disabled, or enabled only for specific security groups'
    Status           = $spCreateStatus
    CheckId          = 'POWERBI-SERVICEPRINCIPAL-001'
    Remediation      = 'Fabric admin portal > Tenant settings > Developer settings > Service principals can create workspaces, connections, and deployment pipelines > Disabled, or Specific security groups.'
}
Add-Setting @settingParams

# ─── Output ──────────────────────────────────────────────────────
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Power BI'
