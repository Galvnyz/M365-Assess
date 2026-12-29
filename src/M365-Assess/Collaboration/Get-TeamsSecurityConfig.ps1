<#
.SYNOPSIS
    Collects Microsoft Teams security and meeting configuration settings.
.DESCRIPTION
    Reads Teams security-relevant settings: app settings and workload status from
    Microsoft Graph, and external access, client configuration, meeting and messaging
    policies from the MicrosoftTeams PowerShell module (these have no Graph API).
    Returns a structured inventory of settings with current values and CIS benchmark
    recommendations.

    Requires the following Graph API permissions:
    TeamSettings.Read.All, TeamworkAppSettings.Read.All
    and a MicrosoftTeams connection (Connect-MicrosoftTeams) by an account or app
    holding Teams Administrator or Global Reader.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'TeamSettings.Read.All','TeamworkAppSettings.Read.All'
    PS> .\Collaboration\Get-TeamsSecurityConfig.ps1

    Displays Teams security configuration settings.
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


# Continue on errors: non-critical checks should not block remaining assessments.
$ErrorActionPreference = 'Continue'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }
$context = Get-MgContext

# Load shared security-config helpers. Loaded before the early exits below so
# that a run which cannot assess Teams still reports every check with the
# reason, instead of returning nothing and being recorded as Complete (#1049).
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

# Initialize-SecurityConfig records the active context; the shared Add-Setting from
# SecurityConfigHelper.ps1 reads it, so no local wrapper is needed (#958).
$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# Every check this collector reports, in emission order.
$teamsCheckCatalogue = @(
    @{ CheckId = 'TEAMS-APPS-001';      Category = 'Teams Apps';           Setting = 'Chat Resource-Specific Consent' }
    @{ CheckId = 'TEAMS-EXTACCESS-001'; Category = 'External Access';      Setting = 'Communication with Unmanaged Teams Users' }
    @{ CheckId = 'TEAMS-EXTACCESS-002'; Category = 'External Access';      Setting = 'External Unmanaged Users Can Initiate Conversations' }
    @{ CheckId = 'TEAMS-CLIENT-001';    Category = 'Client Configuration'; Setting = 'Third-Party Cloud Storage' }
    @{ CheckId = 'TEAMS-CLIENT-002';    Category = 'Client Configuration'; Setting = 'Email Into Channel' }
    @{ CheckId = 'TEAMS-EXTACCESS-003'; Category = 'External Access';      Setting = 'External Domain Access' }
    @{ CheckId = 'TEAMS-EXTACCESS-004'; Category = 'External Access';      Setting = 'Skype for Business/Consumer Interop' }
    @{ CheckId = 'TEAMS-GUEST-001';     Category = 'Guest Access';         Setting = 'Guest Access to Teams' }
    @{ CheckId = 'TEAMS-MEETING-001';   Category = 'Meeting Policy';       Setting = 'Anonymous Users Can Join Meeting' }
    @{ CheckId = 'TEAMS-MEETING-002';   Category = 'Meeting Policy';       Setting = 'Anonymous Users Can Start Meeting' }
    @{ CheckId = 'TEAMS-MEETING-003';   Category = 'Meeting Policy';       Setting = 'Auto-Admitted Users (Lobby Bypass)' }
    @{ CheckId = 'TEAMS-MEETING-004';   Category = 'Meeting Policy';       Setting = 'Dial-in Users Bypass Lobby' }
    @{ CheckId = 'TEAMS-MEETING-005';   Category = 'Meeting Policy';       Setting = 'External Participants Can Give/Request Control' }
    @{ CheckId = 'TEAMS-MEETING-006';   Category = 'Meeting Policy';       Setting = 'Meeting Chat for Anonymous Users' }
    @{ CheckId = 'TEAMS-MEETING-007';   Category = 'Meeting Policy';       Setting = 'Default Presenter Role' }
    @{ CheckId = 'TEAMS-MEETING-008';   Category = 'Meeting Policy';       Setting = 'External Meeting Chat (Non-Trusted)' }
    @{ CheckId = 'TEAMS-MEETING-009';   Category = 'Meeting Policy';       Setting = 'Cloud Recording' }
    @{ CheckId = 'TEAMS-INFO-001';      Category = 'Teams Settings';       Setting = 'Teams Workload Active' }
    @{ CheckId = 'TEAMS-APPS-002';      Category = 'Teams Apps';           Setting = 'Third-Party App Permission Policies' }
    @{ CheckId = 'TEAMS-REPORTING-001'; Category = 'Teams Settings';       Setting = 'Report a Security Concern Enabled' }
)

# Detect app-only auth: the Teams Graph APIs this collector reads (/teamwork/*)
# reject application-only context with HTTP 412. The Teams PowerShell reads below
# support certificate auth, so only the two Graph-based checks are not evaluated.
$isAppOnly = $context.AuthType -eq 'AppOnly' -or (-not $context.Account -and $context.AppName)
if ($isAppOnly) {
    $appOnlyGapParams = @{
        Source         = 'Teams Graph settings (delegated sign-in only)'
        Reason         = 'The Teams Graph APIs (/teamwork, /teamwork/teamsAppSettings) reject app-only (certificate) tokens. Run with delegated (interactive) sign-in to assess these checks.'
        CheckId        = @('TEAMS-APPS-001', 'TEAMS-INFO-001')
        Category       = 'Teams'
        SettingName    = @{ 'TEAMS-APPS-001' = 'Chat Resource-Specific Consent'; 'TEAMS-INFO-001' = 'Teams Workload Active' }
        EvidenceSource = '/teamwork'
    }
    Register-EvidenceGap @appOnlyGapParams
}

# Detect whether the tenant has any Teams-capable licenses.
# If no Teams service plans are assigned, the /teamwork/* Graph endpoints return
# 400/404 errors, producing misleading warnings in the assessment log.
try {
    $subscribedSkus = Get-MgSubscribedSku -ErrorAction Stop
    # Service plan IDs from Microsoft's licensing-service-plan-reference. Sovereign
    # clouds ship Teams under cloud-specific plans — checking only TEAMS1 false-negatives
    # on every government tenant (observed live on a GCC High G5 tenant, #940).
    $teamsServicePlanIds = @(
        '57ff2da0-773e-42df-b2af-ffb7a2317929'  # TEAMS1 (commercial)
        '304767db-7d23-49e8-a945-4a7eb65f9f28'  # TEAMS_GOV (GCC)
        '9953b155-8aef-4c56-92f3-72b0487fce41'  # TEAMS_AR_GCCHIGH (GCC High)
        'fd500458-c24c-478e-856c-a6067a8376cd'  # TEAMS_AR_DOD (DoD)
    )
    $hasTeams = $false
    foreach ($sku in $subscribedSkus) {
        if ($sku.ConsumedUnits -gt 0) {
            foreach ($sp in $sku.ServicePlans) {
                if ($sp.ServicePlanId -in $teamsServicePlanIds -and $sp.ProvisioningStatus -ne 'Disabled') {
                    $hasTeams = $true
                    break
                }
            }
        }
        if ($hasTeams) { break }
    }
    if (-not $hasTeams) {
        # Licensing was determined, so this is a result rather than a collection
        # gap: report every check as NotLicensed and leave the collector Complete.
        Write-Warning "No Teams licenses detected in this tenant. Teams checks are reported as not licensed."
        foreach ($check in $teamsCheckCatalogue) {
            $notLicensedParams = @{
                Category         = $check.Category
                Setting          = $check.Setting
                CurrentValue     = 'Not licensed'
                RecommendedValue = 'n/a'
                Status           = 'NotLicensed'
                CheckId          = $check.CheckId
                Remediation      = 'Not assessed: no assigned Teams service plan was found in this tenant, so Teams settings do not apply. Re-run after assigning Teams licenses to assess them.'
            }
            Add-Setting @notLicensedParams
        }
        Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Teams'
        return
    }
}
catch {
    # If we can't check licenses, proceed with Teams checks and let them fail naturally
    Write-Warning "Could not verify Teams licensing: $($_.Exception.Message). Proceeding with Teams checks."
}

# ------------------------------------------------------------------
# 1. Teams Client Configuration (external access)
# ------------------------------------------------------------------
if (-not $isAppOnly) { try {
    Write-Verbose "Checking Teams external access settings..."
    $graphParams = @{
        Method      = 'GET'
        # isChatResourceSpecificConsentEnabled is only on the beta resource; v1.0 omits it.
        Uri         = '/beta/teamwork/teamsAppSettings'
        ErrorAction = 'Stop'
    }
    $teamsSettings = Invoke-SafeGraphRequest @graphParams

    $isSideloadingAllowed = $teamsSettings['isChatResourceSpecificConsentEnabled']
    $settingParams = @{
        Category         = 'Teams Apps'
        Setting          = 'Chat Resource-Specific Consent'
        CurrentValue     = "$isSideloadingAllowed"
        RecommendedValue = 'False'
        Status           = if (-not $isSideloadingAllowed) { 'Pass' } else { 'Review' }
        RequiredValue    = @{ 'isChatResourceSpecificConsentEnabled' = $isSideloadingAllowed }
        CheckId          = 'TEAMS-APPS-001'
        Remediation      = 'Run: Set-CsTeamsAppPermissionPolicy -DefaultCatalogAppsType AllowedAppList. Teams admin center > Teams apps > Permission policies.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not retrieve Teams app settings: $_"
} }

# ------------------------------------------------------------------
# 1b/2. External access, client configuration and meeting policy
#
# These settings have no Microsoft Graph API (the /beta/teamwork/
# teamsClientConfiguration and teamsMeetingPolicy paths this collector used to
# call are not part of Graph and returned 400 on every tenant). They are read
# with the MicrosoftTeams PowerShell module, which the orchestrator connects for
# the Collaboration section. When the module is not installed or not connected,
# or a read fails, the dependent checks are recorded as not evaluated through
# evidence gaps, with the reason.
# ------------------------------------------------------------------
$federationCheckIds = @('TEAMS-EXTACCESS-001', 'TEAMS-EXTACCESS-002', 'TEAMS-EXTACCESS-003', 'TEAMS-EXTACCESS-004')
$clientConfigCheckIds = @('TEAMS-CLIENT-001', 'TEAMS-CLIENT-002', 'TEAMS-GUEST-001')
$meetingPolicyCheckIds = @('TEAMS-MEETING-001', 'TEAMS-MEETING-002', 'TEAMS-MEETING-003', 'TEAMS-MEETING-004', 'TEAMS-MEETING-005', 'TEAMS-MEETING-006', 'TEAMS-MEETING-007', 'TEAMS-MEETING-008', 'TEAMS-MEETING-009')
$messagingPolicyCheckIds = @('TEAMS-REPORTING-001')

function Get-TeamsCheckSettingName {
    param([string[]]$CheckId)
    $names = @{}
    foreach ($id in $CheckId) {
        $entry = $teamsCheckCatalogue | Where-Object { $_.CheckId -eq $id } | Select-Object -First 1
        if ($entry) { $names[$id] = $entry.Setting }
    }
    return $names
}

function Read-TeamsPowerShellSetting {
    <#
    .SYNOPSIS
        Runs one Teams PowerShell read; on failure registers an evidence gap for the
        checks that depend on it and returns $null.
    #>
    param(
        [Parameter(Mandatory)][string]$Cmdlet,
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string[]]$CheckId,
        [hashtable]$Arguments = @{}
    )
    $reason = $null
    if (-not (Get-Command -Name $Cmdlet -ErrorAction SilentlyContinue)) {
        $reason = "$Cmdlet is not available: the MicrosoftTeams PowerShell module is not installed or was not connected for this run. Install it (Install-Module MicrosoftTeams -Scope CurrentUser) and run the assessment again."
    }
    else {
        try {
            $result = & $Cmdlet @Arguments -ErrorAction Stop
            if ($null -ne $result) { return @($result)[0] }
            $reason = "$Cmdlet returned no settings."
        }
        catch {
            $reason = "$Cmdlet failed: $($_.Exception.Message)"
        }
    }
    $gapParams = @{
        Source             = $Source
        Reason             = $reason
        CheckId            = $CheckId
        Category           = 'Teams'
        SettingName        = (Get-TeamsCheckSettingName -CheckId $CheckId)
        EvidenceSource     = $Cmdlet
        PermissionRequired = 'Teams Administrator or Global Reader (MicrosoftTeams PowerShell)'
    }
    Register-EvidenceGap @gapParams
    return $null
}

$federationRead = @{ Cmdlet = 'Get-CsTenantFederationConfiguration'; Source = 'Teams external access settings'; CheckId = $federationCheckIds }
$federationConfig = Read-TeamsPowerShellSetting @federationRead
$clientRead = @{ Cmdlet = 'Get-CsTeamsClientConfiguration'; Source = 'Teams client configuration'; CheckId = $clientConfigCheckIds; Arguments = @{ Identity = 'Global' } }
$teamsClientConfig = Read-TeamsPowerShellSetting @clientRead
$meetingRead = @{ Cmdlet = 'Get-CsTeamsMeetingPolicy'; Source = 'Teams meeting policy (Global)'; CheckId = $meetingPolicyCheckIds; Arguments = @{ Identity = 'Global' } }
$meetingPolicy = Read-TeamsPowerShellSetting @meetingRead
$messagingRead = @{ Cmdlet = 'Get-CsTeamsMessagingPolicy'; Source = 'Teams messaging policy (Global)'; CheckId = $messagingPolicyCheckIds; Arguments = @{ Identity = 'Global' } }
$messagingPolicy = Read-TeamsPowerShellSetting @messagingRead

# Reads a property that may be missing from an older module version as $null.
function Get-TeamsProperty {
    param($InputObject, [string]$Name)
    if ($null -eq $InputObject) { return $null }
    $prop = $InputObject.PSObject.Properties[$Name]
    if ($prop) { return $prop.Value }
    return $null
}

if ($federationConfig) {
    $allowConsumer = Get-TeamsProperty $federationConfig 'AllowTeamsConsumer'
    $settingParams = @{
        Category         = 'External Access'
        Setting          = 'Communication with Unmanaged Teams Users'
        CurrentValue     = "$allowConsumer"
        RecommendedValue = 'False'
        Status           = if (-not $allowConsumer) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowTeamsConsumer' = $allowConsumer }
        CheckId          = 'TEAMS-EXTACCESS-001'
        Remediation      = 'Run: Set-CsTenantFederationConfiguration -AllowTeamsConsumer $false. Teams admin center > Users > External access > Teams accounts not managed by an organization > Off.'
    }
    Add-Setting @settingParams

    # Inbound only matters while unmanaged accounts are allowed at all.
    $allowConsumerInbound = Get-TeamsProperty $federationConfig 'AllowTeamsConsumerInbound'
    $inboundEffective = [bool]$allowConsumer -and [bool]$allowConsumerInbound
    $settingParams = @{
        Category         = 'External Access'
        Setting          = 'External Unmanaged Users Can Initiate Conversations'
        CurrentValue     = if ($null -ne $allowConsumer -and -not $allowConsumer) { "$allowConsumerInbound (unmanaged accounts are off)" } else { "$allowConsumerInbound" }
        RecommendedValue = 'False'
        Status           = if (-not $inboundEffective) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowTeamsConsumerInbound' = $allowConsumerInbound }
        CheckId          = 'TEAMS-EXTACCESS-002'
        Remediation      = 'Run: Set-CsTenantFederationConfiguration -AllowTeamsConsumerInbound $false. Teams admin center > Users > External access > External users can initiate conversations > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.2.1: external domain access restricted. AllowedDomains is either an
    # AllowAllKnownDomains object (open) or an AllowList with Domain entries.
    $allowFederated = Get-TeamsProperty $federationConfig 'AllowFederatedUsers'
    $allowedDomainsObj = Get-TeamsProperty $federationConfig 'AllowedDomains'
    $allowedDomainList = @()
    if ($allowedDomainsObj) {
        $allowList = Get-TeamsProperty $allowedDomainsObj 'AllowedDomain'
        if ($null -eq $allowList) { $allowList = Get-TeamsProperty $allowedDomainsObj 'Domain' }
        $allowedDomainList = @($allowList | Where-Object { $_ })
        if ($allowedDomainList.Count -eq 0 -and "$allowedDomainsObj" -match '^Domain=') {
            $allowedDomainList = @("$allowedDomainsObj" -split ',' | Where-Object { $_ })
        }
    }
    $domainRestricted = ($null -ne $allowFederated -and -not $allowFederated) -or ($allowedDomainList.Count -gt 0)
    $settingParams = @{
        Category         = 'External Access'
        Setting          = 'External Domain Access'
        CurrentValue     = if ($null -ne $allowFederated -and -not $allowFederated) { 'Disabled' } elseif ($allowedDomainList.Count -gt 0) { "Restricted to $($allowedDomainList.Count) domains" } else { 'Open to all domains' }
        RecommendedValue = 'Disabled or restricted to specific domains'
        Status           = if ($domainRestricted) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowFederatedUsers' = $allowFederated }
        CheckId          = 'TEAMS-EXTACCESS-003'
        Remediation      = 'Run: Set-CsTenantFederationConfiguration -AllowFederatedUsers $false (or restrict with -AllowedDomainsAsAList). Teams admin center > Users > External access > Choose which external domains your users have access to > Allow only specific external domains.'
    }
    Add-Setting @settingParams

    $allowPublicUsers = Get-TeamsProperty $federationConfig 'AllowPublicUsers'
    if ($null -eq $allowPublicUsers) {
        # Skype (consumer) was retired in May 2025 and current MicrosoftTeams
        # builds no longer return AllowPublicUsers (seen live, Dec 2026), so
        # there is no Skype interop left to restrict.
        $settingParams = @{
            Category         = 'External Access'
            Setting          = 'Skype for Business/Consumer Interop'
            CurrentValue     = 'Not reported by Teams (Skype consumer service retired in May 2025)'
            RecommendedValue = 'False'
            Status           = 'NotApplicable'
            CheckId          = 'TEAMS-EXTACCESS-004'
            Remediation      = 'No action needed: Skype (consumer) has been retired, so Teams no longer offers this setting.'
        }
    }
    else {
        $settingParams = @{
            Category         = 'External Access'
            Setting          = 'Skype for Business/Consumer Interop'
            CurrentValue     = "$allowPublicUsers"
            RecommendedValue = 'False'
            Status           = if (-not $allowPublicUsers) { 'Pass' } else { 'Fail' }
            CheckId          = 'TEAMS-EXTACCESS-004'
            Remediation      = 'Run: Set-CsTenantFederationConfiguration -AllowPublicUsers $false. Teams admin center > Users > External access > Skype users > Off.'
        }
    }
    Add-Setting @settingParams
}

if ($teamsClientConfig) {
    # CIS 8.1.1: third-party cloud storage restricted
    $cloudStorageKeys = @('AllowDropBox', 'AllowBox', 'AllowGoogleDrive', 'AllowShareFile', 'AllowEgnyte')
    $enabledStores = @(foreach ($key in $cloudStorageKeys) {
        if (Get-TeamsProperty $teamsClientConfig $key) { $key -replace '^Allow', '' }
    })
    $settingParams = @{
        Category         = 'Client Configuration'
        Setting          = 'Third-Party Cloud Storage'
        CurrentValue     = if ($enabledStores.Count -eq 0) { 'All disabled' } else { "Enabled: $($enabledStores -join ', ')" }
        RecommendedValue = 'All disabled'
        Status           = if ($enabledStores.Count -eq 0) { 'Pass' } else { 'Fail' }
        CheckId          = 'TEAMS-CLIENT-001'
        Remediation      = 'Run: Set-CsTeamsClientConfiguration -Identity Global -AllowDropBox $false -AllowBox $false -AllowGoogleDrive $false -AllowShareFile $false -AllowEgnyte $false. Teams admin center > Teams > Teams settings > Files.'
    }
    Add-Setting @settingParams

    # CIS 8.1.2: channel email disabled
    $allowEmail = Get-TeamsProperty $teamsClientConfig 'AllowEmailIntoChannel'
    $settingParams = @{
        Category         = 'Client Configuration'
        Setting          = 'Email Into Channel'
        CurrentValue     = "$allowEmail"
        RecommendedValue = 'False'
        Status           = if (-not $allowEmail) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowEmailIntoChannel' = $allowEmail }
        CheckId          = 'TEAMS-CLIENT-002'
        Remediation      = 'Run: Set-CsTeamsClientConfiguration -Identity Global -AllowEmailIntoChannel $false. Teams admin center > Teams > Teams settings > Email integration > Users can send emails to a channel email address > Off.'
    }
    Add-Setting @settingParams

    # TEAMS-GUEST-001 (#1124): guests in Teams are a deliberate collaboration choice,
    # so On is not a failure: the reviewer confirms guest features are limited.
    $allowGuest = Get-TeamsProperty $teamsClientConfig 'AllowGuestUser'
    $settingParams = @{
        Category         = 'Guest Access'
        Setting          = 'Guest Access to Teams'
        CurrentValue     = if ($null -eq $allowGuest) { 'Not returned by Teams PowerShell' } elseif ($allowGuest) { 'On' } else { 'Off' }
        RecommendedValue = 'Off, or on with guest calling, meeting and messaging limited to what is needed'
        Status           = if ($null -ne $allowGuest -and -not $allowGuest) { 'Pass' } else { 'Review' }
        CheckId          = 'TEAMS-GUEST-001'
        Remediation      = 'Teams admin center > Users > Guest access > Allow guest access in Teams: Off, or keep it on and restrict guest calling, meeting and messaging. PowerShell: Get-CsTeamsClientConfiguration | Select-Object AllowGuestUser.'
    }
    Add-Setting @settingParams
}

if ($meetingPolicy) {
    $anonymousJoin = Get-TeamsProperty $meetingPolicy 'AllowAnonymousUsersToJoinMeeting'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Anonymous Users Can Join Meeting'
        CurrentValue     = "$anonymousJoin"
        RecommendedValue = 'False'
        Status           = if (-not $anonymousJoin) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowAnonymousUsersToJoinMeeting' = $anonymousJoin }
        CheckId          = 'TEAMS-MEETING-001'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowAnonymousUsersToJoinMeeting $false. Teams admin center > Meetings > Meeting policies > Global > Anonymous users can join a meeting > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.5.2: anonymous and dial-in users can't start a meeting
    $anonStart = Get-TeamsProperty $meetingPolicy 'AllowAnonymousUsersToStartMeeting'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Anonymous Users Can Start Meeting'
        CurrentValue     = "$anonStart"
        RecommendedValue = 'False'
        Status           = if (-not $anonStart) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowAnonymousUsersToStartMeeting' = $anonStart }
        CheckId          = 'TEAMS-MEETING-002'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowAnonymousUsersToStartMeeting $false. Teams admin center > Meetings > Meeting policies > Global > Anonymous users can start a meeting > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.5.3: only people in the organization bypass the lobby
    $autoAdmit = Get-TeamsProperty $meetingPolicy 'AutoAdmittedUsers'
    # EveryoneInSameAndFederatedCompany lets people from trusted outside organizations skip the lobby (#1434).
    $autoAdmitPass = "$autoAdmit" -in @('EveryoneInCompanyExcludingGuests', 'OrganizerOnly', 'InvitedUsers')
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Auto-Admitted Users (Lobby Bypass)'
        CurrentValue     = "$autoAdmit"
        RecommendedValue = 'EveryoneInCompanyExcludingGuests or stricter'
        Status           = if ($autoAdmitPass) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AutoAdmittedUsers' = $autoAdmit }
        CheckId          = 'TEAMS-MEETING-003'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AutoAdmittedUsers EveryoneInCompanyExcludingGuests. Teams admin center > Meetings > Meeting policies > Global > Who can bypass the lobby > People in my org.'
    }
    Add-Setting @settingParams

    # CIS 8.5.4: dial-in users can't bypass the lobby
    $pstnBypass = Get-TeamsProperty $meetingPolicy 'AllowPSTNUsersToBypassLobby'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Dial-in Users Bypass Lobby'
        CurrentValue     = "$pstnBypass"
        RecommendedValue = 'False'
        Status           = if (-not $pstnBypass) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowPSTNUsersToBypassLobby' = $pstnBypass }
        CheckId          = 'TEAMS-MEETING-004'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowPSTNUsersToBypassLobby $false. Teams admin center > Meetings > Meeting policies > Global > Dial-in users can bypass the lobby > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.5.7: external participants can't give or request control
    $extControl = Get-TeamsProperty $meetingPolicy 'AllowExternalParticipantGiveRequestControl'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'External Participants Can Give/Request Control'
        CurrentValue     = "$extControl"
        RecommendedValue = 'False'
        Status           = if (-not $extControl) { 'Pass' } else { 'Warning' }
        RequiredValue    = @{ 'AllowExternalParticipantGiveRequestControl' = $extControl }
        CheckId          = 'TEAMS-MEETING-005'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowExternalParticipantGiveRequestControl $false. Teams admin center > Meetings > Meeting policies > Global > External participants can give or request control > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.5.5: anonymous meeting chat blocked
    $meetingChat = Get-TeamsProperty $meetingPolicy 'MeetingChatEnabledType'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Meeting Chat for Anonymous Users'
        CurrentValue     = "$meetingChat"
        RecommendedValue = 'Disabled or EnabledExceptAnonymous'
        Status           = if ("$meetingChat" -ne 'Enabled') { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'MeetingChatEnabledType' = $meetingChat }
        CheckId          = 'TEAMS-MEETING-006'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -MeetingChatEnabledType EnabledExceptAnonymous. Teams admin center > Meetings > Meeting policies > Global > Meeting chat > On for everyone except anonymous users.'
    }
    Add-Setting @settingParams

    # CIS 8.5.6: only organizers present by default
    $presenterRole = Get-TeamsProperty $meetingPolicy 'DesignatedPresenterRoleMode'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Default Presenter Role'
        CurrentValue     = "$presenterRole"
        RecommendedValue = 'OrganizerOnlyUserOverride'
        Status           = if ("$presenterRole" -eq 'OrganizerOnlyUserOverride') { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'DesignatedPresenterRoleMode' = $presenterRole }
        CheckId          = 'TEAMS-MEETING-007'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -DesignatedPresenterRoleMode OrganizerOnlyUserOverride. Teams admin center > Meetings > Meeting policies > Global > Who can present > Only organizers.'
    }
    Add-Setting @settingParams

    # CIS 8.5.8: external (non-trusted) meeting chat off
    $extMeetingChat = Get-TeamsProperty $meetingPolicy 'AllowExternalNonTrustedMeetingChat'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'External Meeting Chat (Non-Trusted)'
        CurrentValue     = "$extMeetingChat"
        RecommendedValue = 'False'
        Status           = if (-not $extMeetingChat) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowExternalNonTrustedMeetingChat' = $extMeetingChat }
        CheckId          = 'TEAMS-MEETING-008'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowExternalNonTrustedMeetingChat $false. Teams admin center > Meetings > Meeting policies > Global > External meeting chat > Off.'
    }
    Add-Setting @settingParams

    # CIS 8.5.9: cloud recording off by default
    $cloudRecording = Get-TeamsProperty $meetingPolicy 'AllowCloudRecording'
    $settingParams = @{
        Category         = 'Meeting Policy'
        Setting          = 'Cloud Recording'
        CurrentValue     = "$cloudRecording"
        RecommendedValue = 'False'
        Status           = if (-not $cloudRecording) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowCloudRecording' = $cloudRecording }
        CheckId          = 'TEAMS-MEETING-009'
        Remediation      = 'Run: Set-CsTeamsMeetingPolicy -Identity Global -AllowCloudRecording $false. Teams admin center > Meetings > Meeting policies > Global > Cloud recording > Off.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 3. Teams Settings (tenant-level)
# ------------------------------------------------------------------
if (-not $isAppOnly) { try {
    Write-Verbose "Checking tenant-level Teams settings..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/teamwork'
        ErrorAction = 'Stop'
    }
    $teamSettings = Invoke-SafeGraphRequest @graphParams

    if ($teamSettings) {
        $settingParams = @{
            Category         = 'Teams Settings'
            Setting          = 'Teams Workload Active'
            CurrentValue     = 'Active'
            RecommendedValue = 'Active'
            Status           = 'Info'
            CheckId          = 'TEAMS-INFO-001'
            Remediation      = 'Informational — confirms Teams service connectivity.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Teams settings endpoint unavailable: $($_.Exception.Message)"
} }

# ------------------------------------------------------------------
# Teams app availability for third-party and custom apps (CIS 8.4.1)
#   Tenants on unified app management keep the org-wide "Let users install
#   and use available apps by default" toggles in Get-M365UnifiedTenantSettings
#   (GlobalApp = third-party, PrivateApp = custom; SettingValue All or None).
#   Older MicrosoftTeams modules lack that cmdlet, so fall back to the Global
#   app permission policy (GlobalCatalogAppsType / PrivateCatalogAppsType).
# ------------------------------------------------------------------
$appSettingName = @{ 'TEAMS-APPS-002' = 'Third-Party App Permission Policies' }
$appRemediation = 'Teams admin center > Teams apps > Manage apps > Actions > Org-wide app settings: turn "Let users install and use available apps by default" Off for Third-party apps and Custom apps, then allow approved apps one by one.'
$appVerdict = $null
$appGapReason = $null
if (Get-Command -Name 'Get-M365UnifiedTenantSettings' -ErrorAction SilentlyContinue) {
    try {
        $unified = @(Get-M365UnifiedTenantSettings -SettingNames 'GlobalApp', 'PrivateApp' -ErrorAction Stop)
        $thirdParty = ($unified | Where-Object { $_.SettingName -eq 'GlobalApp' } | Select-Object -First 1).SettingValue
        $custom = ($unified | Where-Object { $_.SettingName -eq 'PrivateApp' } | Select-Object -First 1).SettingValue
        if ($thirdParty -and $custom) {
            $appVerdict = @{
                Value    = "Third-party apps available by default: $thirdParty; custom apps available by default: $custom"
                Blocked  = ($thirdParty -eq 'None') -and ($custom -eq 'None')
                Source   = 'Get-M365UnifiedTenantSettings'
                Required = @{ 'GlobalApp' = $thirdParty; 'PrivateApp' = $custom }
            }
        }
        else { $appGapReason = 'Get-M365UnifiedTenantSettings returned no GlobalApp/PrivateApp setting' }
    }
    catch { $appGapReason = "Get-M365UnifiedTenantSettings failed: $($_.Exception.Message)" }
}
if (-not $appVerdict -and (Get-Command -Name 'Get-CsTeamsAppPermissionPolicy' -ErrorAction SilentlyContinue)) {
    try {
        $permPolicy = @(Get-CsTeamsAppPermissionPolicy -Identity 'Global' -ErrorAction Stop)[0]
        $globalType = Get-TeamsProperty $permPolicy 'GlobalCatalogAppsType'
        $privateType = Get-TeamsProperty $permPolicy 'PrivateCatalogAppsType'
        if ($globalType -and $privateType) {
            $appVerdict = @{
                Value    = "Global app permission policy: third-party $globalType; custom $privateType"
                Blocked  = ($globalType -eq 'AllowedAppList') -and ($privateType -eq 'AllowedAppList')
                Source   = 'Get-CsTeamsAppPermissionPolicy -Identity Global'
                Required = @{ 'GlobalCatalogAppsType' = $globalType; 'PrivateCatalogAppsType' = $privateType }
            }
            $appGapReason = $null
        }
        elseif (-not $appGapReason) { $appGapReason = 'The Global app permission policy returned no catalog settings' }
    }
    catch { if (-not $appGapReason) { $appGapReason = "Get-CsTeamsAppPermissionPolicy failed: $($_.Exception.Message)" } }
}
if ($appVerdict) {
    $settingParams = @{
        Category           = 'Teams Apps'
        Setting            = 'Third-Party App Permission Policies'
        CurrentValue       = $appVerdict.Value
        RecommendedValue   = 'Third-party and custom apps off by default; approved apps allowed individually'
        Status             = $(if ($appVerdict.Blocked) { 'Pass' } else { 'Fail' })
        CheckId            = 'TEAMS-APPS-002'
        Remediation        = $appRemediation
        RequiredValue      = $appVerdict.Required
        EvidenceSource     = $appVerdict.Source
        PermissionRequired = 'Teams Administrator or Global Reader (MicrosoftTeams PowerShell)'
    }
    Add-Setting @settingParams
}
else {
    if (-not $appGapReason) { $appGapReason = 'Neither Get-M365UnifiedTenantSettings nor Get-CsTeamsAppPermissionPolicy is available: the MicrosoftTeams PowerShell module is not installed or was not connected for this run.' }
    $appGapParams = @{
        Source             = 'Teams org-wide app settings'
        Reason             = $appGapReason
        CheckId            = 'TEAMS-APPS-002'
        Category           = 'Teams Apps'
        SettingName        = $appSettingName
        EvidenceSource     = 'Get-M365UnifiedTenantSettings; Get-CsTeamsAppPermissionPolicy'
        PermissionRequired = 'Teams Administrator or Global Reader (MicrosoftTeams PowerShell)'
    }
    Register-EvidenceGap @appGapParams
}

# ------------------------------------------------------------------
# Teams Report a Security Concern (CIS 8.6.1)
# Global messaging policy AllowSecurityEndUserReporting, read above.
# ------------------------------------------------------------------
if ($messagingPolicy) {
    $securityReporting = Get-TeamsProperty $messagingPolicy 'AllowSecurityEndUserReporting'
    $settingParams = @{
        Category         = 'Teams Settings'
        Setting          = 'Report a Security Concern Enabled'
        CurrentValue     = "$securityReporting"
        RecommendedValue = 'True'
        Status           = if ($securityReporting) { 'Pass' } else { 'Fail' }
        RequiredValue    = @{ 'AllowSecurityEndUserReporting' = $securityReporting }
        CheckId          = 'TEAMS-REPORTING-001'
        Remediation      = 'Run: Set-CsTeamsMessagingPolicy -Identity Global -AllowSecurityEndUserReporting $true. Teams admin center > Messaging > Messaging policies > Global (Org-wide default) > Report a security concern > On. Also route user reports to a mailbox in Microsoft Defender portal > System > Settings > Email & collaboration > User reported settings.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Teams'
