<#
.SYNOPSIS
    Collects SharePoint Online and OneDrive security configuration settings for M365 assessment.
.DESCRIPTION
    Queries Microsoft Graph and SharePoint admin settings for security-relevant configuration
    including external sharing levels, default link types, re-sharing controls, sync client
    restrictions, and legacy authentication. Returns a structured inventory of settings with
    current values and CIS benchmark recommendations.

    Requires Microsoft Graph connection with SharePointTenantSettings.Read.All permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'SharePointTenantSettings.Read.All'
    PS> .\Collaboration\Get-SharePointSecurityConfig.ps1

    Displays SharePoint and OneDrive security configuration settings.
.EXAMPLE
    PS> .\Collaboration\Get-SharePointSecurityConfig.ps1 -OutputPath '.\spo-security-config.csv'

    Exports the security configuration to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

# Initialize-SecurityConfig records the active context; the shared Add-Setting from
# SecurityConfigHelper.ps1 reads it, so no local wrapper is needed (#958).
$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# ------------------------------------------------------------------
# Retrieve SharePoint tenant settings
# ------------------------------------------------------------------
$spoSettings = $null
$spoNotProvisioned = $false
try {
    Write-Verbose "Retrieving SharePoint tenant settings..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/admin/sharepoint/settings'
        ErrorAction = 'Stop'
    }
    $spoSettings = Invoke-SafeGraphRequest @graphParams
}
catch {
    $errMsg = $_.Exception.Message
    if ($errMsg -match 'does not have an? (SPO|SharePoint( Online)?) licen[cs]e|Request not applicable to target tenant') {
        # Not provisioned: the orchestrator reports the checks as not licensed (#1246)
        $spoNotProvisioned = $true
        Write-Warning "SharePoint is not provisioned for this tenant: $errMsg"
    }
    elseif ($errMsg -match '401|403|Unauthorized|Forbidden') {
        Write-Warning "SharePoint settings access denied. Ensure 'SharePointTenantSettings.Read.All' is consented. Add this scope when connecting to Graph."
    }
    else {
        Write-Warning "Could not retrieve SharePoint tenant settings: $errMsg"
    }
}

if (-not $spoSettings) {
    if (-not $spoNotProvisioned) { Write-Warning "No SharePoint settings retrieved. Cannot perform security assessment." }
    if ($OutputPath) {
        @() | Export-Csv -Path $OutputPath -Encoding UTF8
        Write-Output "Exported empty SPO security config to $OutputPath"
    }
    return
}

# ------------------------------------------------------------------
# Pre-fetch: Conditional Access policies (for CA coverage check)
# ------------------------------------------------------------------
$caPolicies = @()
try {
    $caResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies'
    $caPolicies = $caResponse.value
}
catch {
    Register-EvidenceGap -Source 'Conditional Access policies' -Reason 'Unable to read all policy pages. Verify Policy.Read.All and retry.' -CheckId 'SPO-ACCESS-001'
}

# ------------------------------------------------------------------
# 1. External Sharing Level
# ------------------------------------------------------------------
try {
    $sharingCapability = $spoSettings['sharingCapability']

    $sharingDisplay = switch ($sharingCapability) {
        'disabled'                    { 'Disabled (no external sharing)' }
        'externalUserSharingOnly'     { 'External users only (require sign-in)' }
        'externalUserAndGuestSharing' { 'External users and guests (anyone with link)' }
        'existingExternalUserSharingOnly' { 'Existing external users only' }
        default { $sharingCapability }
    }

    $sharingStatus = switch ($sharingCapability) {
        'disabled'                    { 'Pass' }
        'existingExternalUserSharingOnly' { 'Pass' }
        'externalUserSharingOnly'     { 'Warning' }
        'externalUserAndGuestSharing' { 'Fail' }
        default { 'Review' }
    }

    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = 'SharePoint External Sharing Level'
        CurrentValue     = $sharingDisplay
        RecommendedValue = 'Existing external users only (or more restrictive)'
        Status           = $sharingStatus
        CheckId          = 'SPO-SHARING-001'
        Remediation      = 'Run: Set-SPOTenant -SharingCapability ExistingExternalUserSharingOnly. SharePoint admin center > Policies > Sharing.'
        Evidence         = [PSCustomObject]@{
            SharingCapability            = $sharingCapability
            SharingDomainRestrictionMode = $spoSettings['sharingDomainRestrictionMode']
        }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check sharing capability: $_"
}

# ------------------------------------------------------------------
# 1b. External sharing limits for CUI (SPO-CUIACCESS-001, CMMC MP.L2-3.8.2, #1124)
#     Stricter than SPO-SHARING-001: sharing with new guests is a Fail here, since
#     a CUI site cannot rely on the invitation to keep data inside known parties.
# ------------------------------------------------------------------
$cuiStatus = switch ($sharingCapability) {
    'disabled'                        { 'Pass' }
    'existingExternalUserSharingOnly' { 'Pass' }
    'externalUserSharingOnly'         { 'Fail' }
    'externalUserAndGuestSharing'     { 'Fail' }
    default                           { 'Review' }
}
$settingParams = @{
    Category         = 'External Sharing'
    Setting          = 'External Sharing Restricted for CUI'
    CurrentValue     = if ($sharingCapability) { "$sharingDisplay" } else { 'Not returned by Graph' }
    RecommendedValue = 'Existing external users only, or only people in your organization'
    Status           = $cuiStatus
    CheckId          = 'SPO-CUIACCESS-001'
    Remediation      = 'SharePoint admin center > Policies > Sharing > External sharing: Existing guests or Only people in your organization. If the tenant must share more widely, keep CUI on sites whose own sharing is set to Only people in your organization, enforced by a sensitivity label. PowerShell: Set-SPOTenant -SharingCapability ExistingExternalUserSharingOnly.'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# 2. Resharing by External Users
# ------------------------------------------------------------------
try {
    $resharing = $spoSettings['isResharingByExternalUsersEnabled']
    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = 'Resharing by External Users'
        CurrentValue     = "$resharing"
        RecommendedValue = 'False'
        Status           = if (-not $resharing) { 'Pass' } else { 'Warning' }
        RequiredValue    = @{ 'isResharingByExternalUsersEnabled' = $resharing }
        CheckId          = 'SPO-SHARING-002'
        Remediation      = 'Run: Set-SPOTenant -PreventExternalUsersFromResharing $true. SharePoint admin center > Policies > Sharing.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check resharing: $_"
}

# ------------------------------------------------------------------
# 3. Sharing Domain Restriction Mode
# ------------------------------------------------------------------
try {
    $domainRestriction = $spoSettings['sharingDomainRestrictionMode']

    $restrictDisplay = switch ($domainRestriction) {
        'none'       { 'No restriction' }
        'allowList'  { 'Allow list (specific domains only)' }
        'blockList'  { 'Block list (block specific domains)' }
        default { $domainRestriction }
    }

    $restrictStatus = switch ($domainRestriction) {
        'none'       { 'Warning' }
        'allowList'  { 'Pass' }
        'blockList'  { 'Pass' }
        default { 'Review' }
    }

    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = 'Sharing Domain Restriction'
        CurrentValue     = $restrictDisplay
        RecommendedValue = 'Allow or Block list configured'
        Status           = $restrictStatus
        CheckId          = 'SPO-SHARING-003'
        Remediation      = 'Run: Set-SPOTenant -SharingDomainRestrictionMode AllowList -SharingAllowedDomainList "partner.com". SharePoint admin center > Policies > Sharing > Limit sharing by domain.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check domain restriction: $_"
}

# ------------------------------------------------------------------
# 4. Unmanaged Sync Client Restriction
# ------------------------------------------------------------------
try {
    $unmanagedSync = $spoSettings['isUnmanagedSyncClientRestricted']
    $settingParams = @{
        Category         = 'Sync & Access'
        Setting          = 'Block Sync from Unmanaged Devices'
        CurrentValue     = if ($null -ne $unmanagedSync) { "$unmanagedSync" } else { 'Not configured' }
        RecommendedValue = 'True'
        Status           = if ($unmanagedSync) { 'Pass' } else { 'Warning' }
        CheckId          = 'SPO-SYNC-001'
        Remediation      = 'Run: Set-SPOTenantSyncClientRestriction -Enable. SharePoint admin center > Settings > Sync > Allow syncing only on computers joined to specific domains.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check sync client restriction: $_"
}

# ------------------------------------------------------------------
# 5. Mac Sync App
# ------------------------------------------------------------------
try {
    $macSync = $spoSettings['isMacSyncAppEnabled']
    if ($macSync -isnot [bool]) {
        Register-EvidenceGap -Source 'SharePoint tenant settings' -Reason 'isMacSyncAppEnabled was missing or not a Boolean' -CheckId 'SPO-SYNC-002'
    }
    $settingParams = @{
        Category         = 'Sync & Access'
        Setting          = 'Mac Sync App Enabled'
        CurrentValue     = "$macSync"
        RecommendedValue = 'False'
        Status           = if ($macSync) { 'Warning' } else { 'Pass' }
        CheckId          = 'SPO-SYNC-002'
        Remediation      = 'SharePoint admin center > Settings > Sync > disable Mac sync app if not required by organizational policy.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check Mac sync: $_"
}

# ------------------------------------------------------------------
# 6. Loop Enabled
# ------------------------------------------------------------------
try {
    $loopEnabled = $spoSettings['isLoopEnabled']
    if ($loopEnabled -isnot [bool]) {
        Register-EvidenceGap -Source 'SharePoint tenant settings' -Reason 'isLoopEnabled was missing or not a Boolean' -CheckId 'SPO-LOOP-001'
    }
    $settingParams = @{
        Category         = 'Collaboration Features'
        Setting          = 'Loop Components Enabled'
        CurrentValue     = "$loopEnabled"
        RecommendedValue = 'Organization-dependent'
        Status           = if ($loopEnabled) { 'Review' } else { 'Pass' }
        CheckId          = 'SPO-LOOP-001'
        Remediation      = 'Decide whether your organization uses Loop. To turn it off: Microsoft 365 Apps admin center > Customization > Policy Management > Create and view Loop files in Microsoft apps that support Loop > Disabled.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check Loop: $_"
}

# ------------------------------------------------------------------
# 7. OneDrive Loop Sharing Capability
# ------------------------------------------------------------------
try {
    $loopSharing = $spoSettings['oneDriveLoopSharingCapability']

    # The setting has no effect, and Graph can leave it out, while Loop is off (#1451).
    $loopOff = $spoSettings['isLoopEnabled'] -eq $false
    $loopSharingDisplay = switch ("$loopSharing") {
        ''                            { if ($loopOff) { 'Loop is off' } else { 'Not returned by Graph' } }
        'disabled'                    { 'Disabled' }
        'externalUserSharingOnly'     { 'External users only' }
        'externalUserAndGuestSharing' { 'External users and guests' }
        'existingExternalUserSharingOnly' { 'Existing external users only' }
        default { $loopSharing }
    }

    $loopSharingStatus = switch ("$loopSharing") {
        ''                                { if ($loopOff) { 'NotApplicable' } else { 'Unknown' } }
        'disabled'                        { 'Pass' }
        'existingExternalUserSharingOnly' { 'Pass' }
        'externalUserSharingOnly'         { 'Warning' }
        'externalUserAndGuestSharing'     { 'Warning' }
        default { 'Review' }
    }

    $settingParams = @{
        Category         = 'Collaboration Features'
        Setting          = 'OneDrive Loop Sharing'
        CurrentValue     = $loopSharingDisplay
        RecommendedValue = 'Disabled or existing external users only'
        Status           = $loopSharingStatus
        CheckId          = 'SPO-LOOP-002'
        Remediation      = 'Run: Set-SPOTenant -OneDriveLoopSharingCapability ExistingExternalUserSharingOnly. The SharePoint admin center has no switch for this setting.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check Loop sharing: $_"
}

# ------------------------------------------------------------------
# 8. Idle Session Timeout (via Graph beta)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking idle session timeout policy..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/activityBasedTimeoutPolicies'
        ErrorAction = 'SilentlyContinue'
    }
    $idlePolicy = Invoke-SafeGraphRequest -ExpectCollection @graphParams

    if ($idlePolicy -and $idlePolicy['value'] -and @($idlePolicy['value']).Count -gt 0) {
        $settingParams = @{
            Category         = 'Sync & Access'
            Setting          = 'Idle Session Timeout Policy'
            CurrentValue     = 'Configured'
            RecommendedValue = 'Configured'
            Status           = 'Pass'
            CheckId          = 'SPO-SESSION-001'
            Remediation      = 'Run: Set-SPOBrowserIdleSignOut -Enabled $true -SignOutAfter ''01:00:00''. Microsoft 365 admin center > Settings > Org settings > Security & privacy > Idle session timeout.'
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Sync & Access'
            Setting          = 'Idle Session Timeout Policy'
            CurrentValue     = 'Not configured'
            RecommendedValue = 'Configured'
            Status           = 'Warning'
            CheckId          = 'SPO-SESSION-001'
            Remediation      = 'Run: Set-SPOBrowserIdleSignOut -Enabled $true -SignOutAfter ''01:00:00''. Microsoft 365 admin center > Settings > Org settings > Security & privacy > Idle session timeout.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check idle session timeout: $_"
    # Unread setting: no conclusion, so Unknown instead of Warning (#1245)
    Register-EvidenceGap -Source 'idle session sign-out policy' -Reason "$_" -CheckId 'SPO-SESSION-001' -Category 'Sync & Access' -SettingName @{ 'SPO-SESSION-001' = 'Idle Session Timeout Policy' }
    $settingParams = @{
        Category         = 'Sync & Access'
        Setting          = 'Idle Session Timeout Policy'
        CurrentValue     = 'Could not verify'
        RecommendedValue = 'Configured'
        Status           = 'Warning'
        CheckId          = 'SPO-SESSION-001'
        Remediation      = 'Verify in SharePoint Admin Center. Run: Set-SPOBrowserIdleSignOut -Enabled $true -SignOutAfter ''01:00:00''. Microsoft 365 admin center > Settings > Org settings > Security & privacy > Idle session timeout.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 9. Default Sharing Link Type (CIS 7.2.7)
# ------------------------------------------------------------------
try {
    $defaultLinkType = $spoSettings['defaultSharingLinkType']

    $linkTypeDisplay = switch ($defaultLinkType) {
        'specificPeople'  { 'Specific people (direct)' }
        'organization'    { 'People in the organization' }
        'anyone'          { 'Anyone with the link' }
        default { if ($defaultLinkType) { $defaultLinkType } else { 'Not available via API' } }
    }

    $linkTypeStatus = switch ($defaultLinkType) {
        'specificPeople'  { 'Pass' }
        'organization'    { 'Review' }
        'anyone'          { 'Fail' }
        default { 'Review' }
    }

    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = 'Default Sharing Link Type'
        CurrentValue     = $linkTypeDisplay
        RecommendedValue = 'Specific people (direct)'
        Status           = $linkTypeStatus
        CheckId          = 'SPO-SHARING-004'
        Remediation      = 'Run: Set-SPOTenant -DefaultSharingLinkType Direct. SharePoint admin center > Policies > Sharing > File and folder links > Default link type > Specific people.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check default sharing link type: $_"
}

# ------------------------------------------------------------------
# 10-11. Guest expiration and email verification (CIS 7.2.9 and 7.2.10)
# Graph does not document these fields. Check explicit values only, otherwise
# point to Get-SPOTenant. The supported ranges are those of Set-SPOTenant:
# https://learn.microsoft.com/powershell/module/microsoft.online.sharepoint.powershell/set-spotenant
# ------------------------------------------------------------------
foreach ($expiry in @(
    @{
        CheckId = 'SPO-SHARING-005'; Setting = 'Guest Access Expiration'
        Flag = 'externalUserExpirationRequired'; Period = 'externalUserExpireInDays'
        Min = 30; Max = 730
        Guidance = 'SharePoint admin center > Policies > Sharing > Guest access expiration. Set the period to 30 days.'
    },
    @{
        CheckId = 'SPO-SHARING-006'; Setting = 'Reauthentication with Verification Code'
        Flag = 'emailAttestationRequired'; Period = 'emailAttestationReAuthDays'
        Min = 1; Max = 365
        Guidance = 'SharePoint admin center > Policies > Sharing > Verification code reauthentication. Require ad hoc recipients to reauthenticate within 30 days.'
    }
)) {
    $enabled = $spoSettings[$expiry.Flag]
    $rawDays = $spoSettings[$expiry.Period]
    $days = 0
    $gap = $null
    if ($enabled -isnot [bool]) {
        $gap = "$($expiry.Flag) was missing or not a Boolean"
    }
    elseif (-not $enabled) {
        $expiryDisplay = 'Disabled'
        $expiryStatus = 'Fail'
    }
    elseif ($rawDays -is [System.Collections.IEnumerable] -and $rawDays -isnot [string] -or
            -not [int]::TryParse([string]$rawDays, [ref]$days) -or $days -lt $expiry.Min -or $days -gt $expiry.Max) {
        $gap = "$($expiry.Period) was missing or outside the supported range of $($expiry.Min) to $($expiry.Max) whole days"
    }
    else {
        $expiryDisplay = "Enabled ($days days)"
        $expiryStatus = if ($days -le 30) { 'Pass' } else { 'Warning' }
    }
    $verify = "Verify in SharePoint Online PowerShell with Get-SPOTenant | Select-Object $($expiry.Flag), $($expiry.Period)."
    if ($gap) {
        Register-EvidenceGap -Source 'SharePoint tenant settings' -Reason $gap -CheckId $expiry.CheckId -Category 'External Sharing' -SettingName @{ ($expiry.CheckId) = $expiry.Setting }
        $expiryDisplay = "Not evaluated: $gap"
        $expiryStatus = 'Unknown'
    }
    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = $expiry.Setting
        CurrentValue     = $expiryDisplay
        RecommendedValue = 'Enabled (30 days or less)'
        Status           = $expiryStatus
        CheckId          = $expiry.CheckId
        EvidenceSource   = 'Microsoft Graph /v1.0/admin/sharepoint/settings'
        Limitations      = 'The Graph SharePoint settings schema does not guarantee these properties. Check the tenant values in SharePoint Online PowerShell.'
        Remediation      = if ($gap) { $verify } else { "$verify $($expiry.Guidance)" }
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 12. Default Link Permission (CIS 7.2.11)
# ------------------------------------------------------------------
try {
    $defaultPerm = $spoSettings['defaultLinkPermission']

    $permDisplay = switch ($defaultPerm) {
        'view' { 'View (read-only)' }
        'edit' { 'Edit' }
        default { if ($defaultPerm) { $defaultPerm } else { 'Not available via API' } }
    }

    $permStatus = switch ($defaultPerm) {
        'view' { 'Pass' }
        'edit' { 'Warning' }
        default { 'Review' }
    }

    $settingParams = @{
        Category         = 'External Sharing'
        Setting          = 'Default Sharing Link Permission'
        CurrentValue     = $permDisplay
        RecommendedValue = 'View (read-only)'
        Status           = $permStatus
        CheckId          = 'SPO-SHARING-007'
        Remediation      = 'Run: Set-SPOTenant -DefaultLinkPermission View. SharePoint admin center > Policies > Sharing > File and folder links > Default permission > View.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check default link permission: $_"
}

# ------------------------------------------------------------------
# 13. Legacy Authentication Protocols (CIS 7.2.1)
# ------------------------------------------------------------------
try {
    # #883: Graph v1.0 /admin/sharepoint/settings uses isLegacyAuthProtocolsEnabled
    # (boolean property names use the 'is' prefix). Without it the lookup returns
    # $null and the check always falls through to a Review with "Not available
    # via API" — this property IS available via the v1.0 endpoint.
    $legacyAuth = $spoSettings['isLegacyAuthProtocolsEnabled']
    if ($null -ne $legacyAuth) {
        $settingParams = @{
            Category         = 'Authentication'
            Setting          = 'Legacy Authentication Protocols'
            CurrentValue     = "$legacyAuth"
            RecommendedValue = 'False'
            Status           = if (-not $legacyAuth) { 'Pass' } else { 'Fail' }
            RequiredValue    = @{ 'isLegacyAuthProtocolsEnabled' = $legacyAuth }
            CheckId          = 'SPO-AUTH-001'
            Remediation      = 'Run: Set-SPOTenant -LegacyAuthProtocolsEnabled $false. SharePoint admin center > Policies > Access control > Apps that do not use modern authentication > Block access.'
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'SharePoint tenant settings'
            Reason             = 'isLegacyAuthProtocolsEnabled was not returned'
            CheckId            = 'SPO-AUTH-001'
            Category           = 'Authentication'
            SettingName        = @{ 'SPO-AUTH-001' = 'Legacy Authentication Protocols' }
            EvidenceSource     = '/v1.0/admin/sharepoint/settings'
            PermissionRequired = 'SharePointTenantSettings.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check legacy authentication: $_"
}

# ------------------------------------------------------------------
# B2B Integration (CIS 7.2.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking B2B integration for SharePoint/OneDrive..."
    # Check via beta endpoint for B2B integration property
    $betaSpoSettings = $null
    try {
        $graphParams = @{
            Method      = 'GET'
            Uri         = '/beta/admin/sharepoint/settings'
            ErrorAction = 'Stop'
        }
        $betaSpoSettings = Invoke-SafeGraphRequest @graphParams
    }
    catch {
        Write-Verbose "Beta SharePoint settings endpoint not available: $_"
    }

    if ($betaSpoSettings -and $null -ne $betaSpoSettings['isB2BIntegrationEnabled']) {
        $b2bEnabled = $betaSpoSettings['isB2BIntegrationEnabled']
        $settingParams = @{
            Category         = 'Authentication'
            Setting          = 'SharePoint B2B Integration'
            CurrentValue     = "$b2bEnabled"
            RecommendedValue = 'True'
            Status           = if ($b2bEnabled) { 'Pass' } else { 'Fail' }
            CheckId          = 'SPO-B2B-001'
            Remediation      = 'Enable B2B integration in SharePoint admin center > Policies > Sharing > More external sharing settings > Enable integration with Microsoft Entra B2B.'
        }
        Add-Setting @settingParams
    }
    else {
        # Unread setting: no conclusion, so Unknown instead of Warning (#1245)
        Register-EvidenceGap -Source 'SharePoint tenant settings (beta)' -Reason 'isB2BIntegrationEnabled was not returned' -CheckId 'SPO-B2B-001' -Category 'Authentication' -SettingName @{ 'SPO-B2B-001' = 'SharePoint B2B Integration' }
        $settingParams = @{
            Category         = 'Authentication'
            Setting          = 'SharePoint B2B Integration'
            CurrentValue     = 'Could not verify'
            RecommendedValue = 'True'
            Status           = 'Warning'
            CheckId          = 'SPO-B2B-001'
            Remediation      = 'SharePoint admin center > Policies > Sharing > More external sharing settings > check Enable integration with Microsoft Entra B2B.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check B2B integration: $_"
}

# ------------------------------------------------------------------
# OneDrive Sharing Restriction (CIS 7.2.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking OneDrive sharing capability..."
    if ($betaSpoSettings -and $null -ne $betaSpoSettings['oneDriveSharingCapability']) {
        $odSharing = $betaSpoSettings['oneDriveSharingCapability']

        $odDisplay = switch ($odSharing) {
            'disabled'                    { 'Disabled (no sharing)' }
            'externalUserSharingOnly'     { 'New and existing guests' }
            'externalUserAndGuestSharing' { 'Anyone (most permissive)' }
            'existingExternalUserSharingOnly' { 'Existing guests only' }
            default { $odSharing }
        }

        $odStatus = switch ($odSharing) {
            'disabled'                        { 'Pass' }
            'existingExternalUserSharingOnly' { 'Pass' }
            'externalUserSharingOnly'         { 'Warning' }
            'externalUserAndGuestSharing'     { 'Fail' }
            default { 'Review' }
        }

        $settingParams = @{
            Category         = 'Sharing'
            Setting          = 'OneDrive External Sharing'
            CurrentValue     = $odDisplay
            RecommendedValue = 'Existing guests only or more restrictive'
            Status           = $odStatus
            CheckId          = 'SPO-OD-001'
            Remediation      = 'SharePoint admin center > Policies > Sharing > OneDrive > set to "Existing guests" or more restrictive.'
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'SharePoint tenant settings (beta)'
            Reason             = 'oneDriveSharingCapability was not returned'
            CheckId            = 'SPO-OD-001'
            Category           = 'Sharing'
            SettingName        = @{ 'SPO-OD-001' = 'OneDrive External Sharing' }
            EvidenceSource     = '/beta/admin/sharepoint/settings'
            PermissionRequired = 'SharePointTenantSettings.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check OneDrive sharing: $_"
}

# ------------------------------------------------------------------
# Infected File Download Blocked (CIS 7.3.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking infected file download blocking..."
    if ($betaSpoSettings -and $null -ne $betaSpoSettings['disallowInfectedFileDownload']) {
        $blockInfected = $betaSpoSettings['disallowInfectedFileDownload']
        $settingParams = @{
            Category         = 'Malware Protection'
            Setting          = 'Infected File Download Blocked'
            CurrentValue     = "$blockInfected"
            RecommendedValue = 'True'
            Status           = if ($blockInfected) { 'Pass' } else { 'Fail' }
            CheckId          = 'SPO-MALWARE-002'
            Remediation      = 'Run: Set-SPOTenant -DisallowInfectedFileDownload $true. The SharePoint admin center has no switch for this setting.'
        }
        Add-Setting @settingParams
    }
    else {
        # Unread setting: no conclusion, so Unknown instead of Warning (#1245)
        Register-EvidenceGap -Source 'SharePoint tenant settings (beta)' -Reason 'disallowInfectedFileDownload was not returned' -CheckId 'SPO-MALWARE-002' -Category 'Malware Protection' -SettingName @{ 'SPO-MALWARE-002' = 'Infected File Download Blocked' }
        $settingParams = @{
            Category         = 'Malware Protection'
            Setting          = 'Infected File Download Blocked'
            CurrentValue     = 'Could not verify'
            RecommendedValue = 'True'
            Status           = 'Warning'
            CheckId          = 'SPO-MALWARE-002'
            Remediation      = 'Connect via SharePoint Online Management Shell: Get-SPOTenant | Select DisallowInfectedFileDownload. Set to $true if not already.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check infected file download setting: $_"
}

# ------------------------------------------------------------------
# External Sharing Restricted by Security Group (CIS 7.2.8)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking external sharing security group restriction..."
    # Security group sharing restriction is not exposed via Graph API — manual review
    $settingParams = @{
        Category         = 'Sharing'
        Setting          = 'External Sharing Restricted by Security Group'
        CurrentValue     = 'Not readable through Microsoft Graph; verify in the SharePoint admin center'
        RecommendedValue = 'Enabled (specific security groups only)'
        # Never readable by API: a manual check (Review), not a finding (#1245)
        Status           = 'Review'
        CheckId          = 'SPO-SHARING-008'
        Remediation      = 'Verify in SharePoint Admin Center or use Get-SPOTenant. SharePoint admin center > Policies > Sharing > More external sharing settings > "Allow only users in specific security groups to share externally".'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check external sharing security group restriction: $_"
}

# ------------------------------------------------------------------
# Custom Script Execution on Personal Sites (CIS 7.3.3)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking custom script execution on personal sites..."
    # Custom script settings are not exposed via Graph API
    # They require SPO PowerShell: Get-SPOSite -Identity <OneDrive-URL> | Select DenyAddAndCustomizePages
    $settingParams = @{
        Category         = 'Script Execution'
        Setting          = 'Custom Script on Personal Sites'
        CurrentValue     = 'Requires SPO PowerShell verification'
        RecommendedValue = 'DenyAddAndCustomizePages = Enabled'
        Status           = 'Review'
        CheckId          = 'SPO-SCRIPT-001'
        Remediation      = 'Run: Set-SPOSite -Identity <PersonalSiteUrl> -DenyAddAndCustomizePages 1. The SharePoint admin center does not list OneDrive sites, so use PowerShell.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check custom script on personal sites: $_"
}

# ------------------------------------------------------------------
# Custom Script Execution on Self-Service Sites (CIS 7.3.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking custom script execution on self-service created sites..."
    # Custom script settings are not exposed via Graph API
    # They require SPO PowerShell: Get-SPOTenant | Select DenyAddAndCustomizePagesForSitesCreatedByUser
    $settingParams = @{
        Category         = 'Script Execution'
        Setting          = 'Custom Script on Self-Service Sites'
        CurrentValue     = 'Requires SPO PowerShell verification'
        RecommendedValue = 'DenyAddAndCustomizePages = Enabled'
        Status           = 'Review'
        CheckId          = 'SPO-SCRIPT-002'
        Remediation      = 'Run: Set-SPOTenant -DenyAddAndCustomizePagesForSitesCreatedByUser 1. For one site: SharePoint admin center > Sites > Active sites > select the site > Settings > Custom scripts > Blocked.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check custom script on self-service sites: $_"
}

# --- Site & Access Checks (#382) ---

# Graph site metadata does not expose site-level SharingCapability. A site name
# also cannot establish whether its contents are sensitive. Require authoritative
# SharePoint admin review instead of treating missing properties as restricted.
foreach ($siteCheck in @(
    @{ Id = 'SPO-SITE-001'; Setting = 'Site Sharing Level vs Tenant Policy'; Expected = 'All sites at or below tenant sharing level' },
    @{ Id = 'SPO-SITE-002'; Setting = 'Sensitive Site External Sharing'; Expected = 'Sensitive sites should have restricted sharing' }
)) {
    $settingParams = @{
        Category = 'External Sharing'; Setting = $siteCheck.Setting
        CurrentValue = 'Manual verification required in SharePoint admin center'
        RecommendedValue = $siteCheck.Expected; Status = 'Review'; CheckId = $siteCheck.Id
        EvidenceSource = 'SharePoint admin center / Active sites (manual verification required)'
        Limitations = 'Microsoft Graph site resources do not expose site-level sharing configuration. Site names do not establish data sensitivity.'
        Remediation = 'SharePoint admin center > Sites > Active sites > review site sharing settings and identify sensitive sites using their actual contents and classification.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# SPO-SITE-003: Site collection admin count visibility (Info only)
# ------------------------------------------------------------------
try {
    $settingParams = @{
        Category         = 'Access Control'
        Setting          = 'Site Collection Administrator Visibility'
        CurrentValue     = 'Site administrators require manual verification in SharePoint admin center > Sites > Active sites > Membership.'
        RecommendedValue = 'Review per-site administrators periodically'
        Status           = 'Info'
        CheckId          = 'SPO-SITE-003'
        Remediation      = 'Run: Get-SPOSite | ForEach-Object { Get-SPOSiteAdministrator -Site $_.Url } to enumerate site administrators.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not report site admin visibility: $_"
}

# ------------------------------------------------------------------
# SPO-ACCESS-001 looks for a policy that guards SharePoint sign-ins: it targets SharePoint,
# applies to browsers or modern apps, and requires something or blocks access (#1450).
# A policy for selected users or sign-ins only is listed for review.
# Office365 includes SharePoint Online:
# https://learn.microsoft.com/entra/identity/conditional-access/reference-office-365-application-contents
# ------------------------------------------------------------------
$spoTargets = @('All', 'Office365', '00000003-0000-0ff1-ce00-000000000000')
$protecting = [System.Collections.Generic.List[string]]::new()
$limited = [System.Collections.Generic.List[string]]::new()
$unresolved = [System.Collections.Generic.List[string]]::new()
$excluded = 0
$caMissing = $false
foreach ($policy in $caPolicies) {
    if ($policy.state -in 'disabled','enabledForReportingButNotEnforced') { continue }
    $apps = $policy.conditions.applications
    if ($policy.state -ne 'enabled' -or $null -eq $apps) {
        $caMissing = $true
        continue
    }
    $name = if ($policy.displayName) { $policy.displayName } elseif ($policy.id) { $policy.id } else { 'Unnamed policy' }
    if ($apps.includeUserActions -or $apps.includeAuthenticationContextClassReferences) {
        # Action and authentication-context assignments are not cloud-app assignments.
        continue
    }
    $includes = $apps.includeApplications
    $excludes = $apps.excludeApplications
    if ($includes -isnot [System.Collections.IList] -or ($null -ne $excludes -and $excludes -isnot [System.Collections.IList])) {
        $caMissing = $true
        continue
    }
    if ($excludes | Where-Object { $_ -in $spoTargets }) {
        $excluded++
        continue
    }
    $includesSpo = $includes | Where-Object { $_ -in $spoTargets }
    # Do not assume a new resource grouping is disjoint from SharePoint.
    $checkGroups = @($excludes)
    if (-not $includesSpo) { $checkGroups += @($includes) }
    $unrecognized = $checkGroups | Where-Object {
        $_ -and $_ -ne 'MicrosoftAdminPortals' -and $null -eq ($_ -as [guid])
    }
    if ($unrecognized -or $apps.applicationFilter) {
        $unresolved.Add($name)
    }
    elseif ($includesSpo) {
        $conditions = $policy.conditions
        $clients = @($conditions.clientAppTypes | Where-Object { $_ })
        $flows = @("$($conditions.authenticationFlows.transferMethods)" -split '[, ]+' | Where-Object { $_ -and $_ -ne 'none' })
        # Blocks on old mail protocols, device code flow or authentication transfer leave
        # every ordinary SharePoint sign-in as it was.
        if ($flows.Count -or ($clients.Count -and -not ($clients | Where-Object { $_ -in 'all', 'browser', 'mobileAppsAndDesktopClients' }))) { continue }
        $grant = $policy.grantControls
        $session = $policy.sessionControls
        $enforces = @($grant.builtInControls | Where-Object { $_ }).Count -or $grant.authenticationStrength -or
            @($grant.termsOfUse | Where-Object { $_ }).Count -or @($grant.customAuthenticationFactors | Where-Object { $_ }).Count -or
            $session.applicationEnforcedRestrictions.isEnabled -or $session.cloudAppSecurity.isEnabled
        if (-not $enforces) { continue }
        $limits = @(
            if ($conditions.users.includeUsers -notcontains 'All') { 'selected users' }
            if ($clients.Count -and $clients -notcontains 'all' -and -not ($clients -contains 'browser' -and $clients -contains 'mobileAppsAndDesktopClients')) { 'some client types' }
            if (@($conditions.signInRiskLevels; $conditions.userRiskLevels; $conditions.insiderRiskLevels) | Where-Object { $_ }) { 'risky sign-ins or users' }
            if ($conditions.locations.includeLocations -and $conditions.locations.includeLocations -notcontains 'All') { 'selected locations' }
            if ($conditions.platforms.includePlatforms -and $conditions.platforms.includePlatforms -notcontains 'all') { 'selected platforms' }
            if ($conditions.devices.deviceFilter) { 'filtered devices' }
        )
        if ($limits.Count) { $limited.Add("$name ($($limits -join ', ') only)") } else { $protecting.Add($name) }
    }
    elseif (-not $includes.Count) {
        $caMissing = $true
    }
}

$caLimits = 'Excluded users, groups, locations and platforms are not judged here. Inspect the Conditional Access view for individual policies.'
if ($excluded) { $caLimits += " Explicit SharePoint resource exclusions in $excluded enabled policies." }
if ($unresolved.Count) { $caLimits += " Verify application filters or resource groupings in $($unresolved -join ', ')." }
if ($caMissing) {
    Register-EvidenceGap -Source 'Conditional Access policies' -Reason 'Policy state or resource assignments were incomplete' -CheckId 'SPO-ACCESS-001'
}
if ($protecting.Count) {
    $caStatus = 'Pass'
    $caDisplay = "SharePoint protected for all users by: $($protecting -join ', ')"
}
elseif ($limited.Count) {
    $caStatus = 'Review'
    $caDisplay = "SharePoint protected only in part by: $($limited -join '; ')"
}
elseif ($unresolved.Count) {
    $caStatus = 'Review'
    $caDisplay = 'Verify application filters or resource groupings for SharePoint'
}
else {
    $caStatus = 'Warning'
    $caDisplay = if ($caPolicies.Count) { 'No enabled policy protects sign-ins to SharePoint Online' } else { 'No policies configured' }
}
$settingParams = @{
    Category           = 'Access Control'
    Setting            = 'Conditional Access Coverage for SharePoint'
    CurrentValue       = $caDisplay
    RecommendedValue   = 'An enabled policy for all users that requires MFA, a managed device or another control for SharePoint Online'
    Status             = $caStatus
    CheckId            = 'SPO-ACCESS-001'
    EvidenceSource     = 'Microsoft Graph /v1.0/identity/conditionalAccess/policies'
    PermissionRequired = 'Policy.Read.All'
    Limitations        = $caLimits
    Remediation        = 'In Entra admin center > Entra ID > Conditional Access > Policies, check target resources, assignments and exclusions. Use What If for representative users before changing scope.'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# SPO-ACCESS-002: Unmanaged sync client restriction (enforcement angle)
# ------------------------------------------------------------------
try {
    $unmanagedSyncRestricted = $spoSettings['isUnmanagedSyncClientRestricted']
    $settingParams = @{
        Category         = 'Sync & Access'
        Setting          = 'Unmanaged Device Sync Restriction'
        CurrentValue     = if ($null -ne $unmanagedSyncRestricted) { "$unmanagedSyncRestricted" } else { 'Not configured' }
        RecommendedValue = 'True'
        Status           = if ($unmanagedSyncRestricted) { 'Pass' } else { 'Warning' }
        CheckId          = 'SPO-ACCESS-002'
        Remediation      = 'Run: Set-SPOTenantSyncClientRestriction -Enable. Also consider Conditional Access policies with device compliance conditions for defense in depth. SharePoint admin center > Settings > Sync.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check unmanaged device sync restriction: $_"
}

# ------------------------------------------------------------------
# SPO-VERSIONING-001: Version history configuration
# ------------------------------------------------------------------
try {
    # Check for any versioning-related properties in tenant settings
    $versionProps = $spoSettings.Keys | Where-Object { $_ -match 'version|majorVersion|limitVersionCount' -or $_ -match 'Version' }

    if ($versionProps) {
        $versionProp = $versionProps | Select-Object -First 1
        $versionValue = $spoSettings[$versionProp]

        if ($null -eq $versionValue -or $versionValue -eq 0) {
            $versionStatus = 'Fail'
            $versionDisplay = "Versioning property '$versionProp' is disabled or zero"
        }
        elseif ($versionValue -ge 100) {
            $versionStatus = 'Pass'
            $versionDisplay = "$versionProp = $versionValue"
        }
        else {
            $versionStatus = 'Warning'
            $versionDisplay = "$versionProp = $versionValue (less than 100 recommended)"
        }

        $settingParams = @{
            Category         = 'Data Protection'
            Setting          = 'Version History Configuration'
            CurrentValue     = $versionDisplay
            RecommendedValue = '100 or more major versions retained'
            Status           = $versionStatus
            CheckId          = 'SPO-VERSIONING-001'
            Remediation      = 'Set version history limits at the library level in SharePoint admin center. Ensure at least 100 major versions are retained for ransomware recovery.'
        }
    }
    else {
        $settingParams = @{
            Category         = 'Data Protection'
            Setting          = 'Version History Configuration'
            CurrentValue     = 'Tenant-level versioning limits not configured via Graph API. Verify per-library settings in SharePoint Admin.'
            RecommendedValue = '100 or more major versions retained'
            Status           = 'Info'
            CheckId          = 'SPO-VERSIONING-001'
            Remediation      = 'Review version history settings per library in SharePoint admin center > Sites > Active sites > select site > Pages/Documents library settings.'
        }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check version history configuration: $_"
}

# ------------------------------------------------------------------
# Sway external sharing (SPO-SWAY-001, CIS 1.3.8, #1124)
#     The Sway org setting lives in the Microsoft 365 admin center and has no
#     Graph or SharePoint API, so it is always a manual verification.
# ------------------------------------------------------------------
$settingParams = @{
    Category         = 'External Sharing'
    Setting          = 'Sway External Sharing'
    CurrentValue     = 'Not readable through Graph; verify in the Microsoft 365 admin center'
    RecommendedValue = 'Sways cannot be shared with people outside your organization'
    Status           = 'Review'
    CheckId          = 'SPO-SWAY-001'
    Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Sway > Sharing: clear "Let people in your organization share their sways with people outside your organization".'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'SharePoint/OneDrive'
