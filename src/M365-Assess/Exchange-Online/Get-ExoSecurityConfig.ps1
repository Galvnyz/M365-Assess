<#
.SYNOPSIS
    Collects Exchange Online security configuration settings for M365 assessment.
.DESCRIPTION
    Queries Exchange Online for security-relevant configuration settings including
    modern authentication, audit status, external sender identification, mail
    forwarding controls, OWA policies, and MailTips. Returns a structured inventory
    of settings with current values and CIS benchmark recommendations.

    Requires an active Exchange Online connection (Connect-ExchangeOnline).
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service ExchangeOnline
    PS> .\Exchange-Online\Get-ExoSecurityConfig.ps1

    Displays Exchange Online security configuration settings.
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

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\ExchangeActivity.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Organization Config (modern auth, audit, customer lockbox)
# ------------------------------------------------------------------
$orgConfig = $null
try {
    Write-Verbose "Checking organization config..."
    $orgConfig = Get-OrganizationConfig -ErrorAction Stop

    # Modern Authentication
    $modernAuth = $orgConfig.OAuth2ClientProfileEnabled
    $settingParams = @{
        Category           = 'Authentication'
        Setting            = 'Modern Authentication Enabled'
        CurrentValue       = "$modernAuth"
        RecommendedValue   = 'True'
        Status             = if ($modernAuth) { 'Pass' } else { 'Fail' }
        CheckId            = 'EXO-AUTH-001'
        Remediation        = 'Microsoft 365 admin center > Settings > Org settings > Modern authentication > Turn on modern authentication. Run: Set-OrganizationConfig -OAuth2ClientProfileEnabled $true'
        Evidence           = [PSCustomObject]@{
            OAuth2ClientProfileEnabled = [bool]$modernAuth
        }
        # D1 #785 -- structured evidence
        ObservedValue      = [string][bool]$modernAuth
        ExpectedValue      = 'True'
        EvidenceSource     = 'Get-OrganizationConfig'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'Exchange Online: View-Only Configuration'
        Confidence         = 1.0
    }
    Add-Setting @settingParams

    # Audit Enabled
    $auditEnabled = $orgConfig.AuditDisabled
    $settingParams = @{
        Category           = 'Auditing'
        Setting            = 'Exchange Org Audit Config'
        CurrentValue       = "$(if ($auditEnabled) { 'Disabled' } else { 'Enabled' })"
        RecommendedValue   = 'Enabled'
        Status             = if (-not $auditEnabled) { 'Pass' } else { 'Fail' }
        RequiredValue      = @{ 'AuditDisabled' = $auditEnabled }
        CheckId            = 'EXO-AUDIT-001'
        Remediation        = 'Run: Set-OrganizationConfig -AuditDisabled $false. Note: this is the Exchange org-level audit flag and is a pre-condition for UAL, but does not guarantee UAL ingestion is active. Verify UAL separately (COMPLIANCE-AUDIT-001).'
        ObservedValue      = if ($auditEnabled) { 'Disabled' } else { 'Enabled' }
        ExpectedValue      = 'Enabled'
        EvidenceSource     = 'Get-OrganizationConfig'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'Exchange Online: View-Only Configuration'
        Confidence         = 1.0
        Limitations        = 'Org-level audit is a pre-condition for UAL ingestion but does not guarantee active UAL flow; verify via COMPLIANCE-AUDIT-001.'
    }
    Add-Setting @settingParams

    # Customer Lockbox -- Fail when a license includes it, Review when none was found
    $lockbox = $orgConfig.CustomerLockBoxEnabled
    $lockboxStatus = 'Review'
    if ($lockbox) {
        $lockboxStatus = 'Pass'
    }
    else {
        # The service plan decides, not the product: E7 and bundles without Teams have it too (#1409)
        $lockboxPlans = 'LOCKBOX_ENTERPRISE', 'LOCKBOX_ENTERPRISE_GOV', 'CustomerLockboxA_Enterprise'
        $hasLockboxLicense = $false
        try {
            $lockboxSkus = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
            $activeSkus = @($lockboxSkus['value'] | Where-Object { $_ -and $_['capabilityStatus'] -in 'Enabled', 'Warning' })
            $hasLockboxLicense = @($activeSkus | ForEach-Object { $_['servicePlans'] } |
                    Where-Object { $_ -and $_['servicePlanName'] -in $lockboxPlans -and $_['provisioningStatus'] -ne 'Disabled' }).Count -gt 0
        }
        catch {
            Write-Verbose "Could not check license SKUs for lockbox: $_"
        }
        $lockboxStatus = if ($hasLockboxLicense) { 'Fail' } else { 'Review' }
    }
    $settingParams = @{
        Category         = 'Security'
        Setting          = 'Customer Lockbox Enabled'
        CurrentValue     = "$lockbox"
        RecommendedValue = 'True (E5 license)'
        Status           = $lockboxStatus
        CheckId          = 'EXO-LOCKBOX-001'
        Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Security & privacy > Customer Lockbox > Require approval. Requires E5 or equivalent.'
    }
    Add-Setting @settingParams

    # Mail Tips
    $mailTipsEnabled = $orgConfig.MailTipsAllTipsEnabled
    $settingParams = @{
        Category         = 'Mail Tips'
        Setting          = 'All MailTips Enabled'
        CurrentValue     = "$mailTipsEnabled"
        RecommendedValue = 'True'
        Status           = if ($mailTipsEnabled) { 'Pass' } else { 'Warning' }
        CheckId          = 'EXO-MAILTIPS-001'
        Remediation      = 'Run: Set-OrganizationConfig -MailTipsAllTipsEnabled $true'
    }
    Add-Setting @settingParams

    $externalTips = $orgConfig.MailTipsExternalRecipientsTipsEnabled
    $settingParams = @{
        Category         = 'Mail Tips'
        Setting          = 'External Recipients Tips Enabled'
        CurrentValue     = "$externalTips"
        RecommendedValue = 'True'
        Status           = if ($externalTips) { 'Pass' } else { 'Warning' }
        CheckId          = 'EXO-MAILTIPS-001'
        Remediation      = 'Run: Set-OrganizationConfig -MailTipsExternalRecipientsTipsEnabled $true'
    }
    Add-Setting @settingParams

    $groupMetrics = $orgConfig.MailTipsGroupMetricsEnabled
    $settingParams = @{
        Category         = 'Mail Tips'
        Setting          = 'Group Metrics Enabled'
        CurrentValue     = "$groupMetrics"
        RecommendedValue = 'True'
        Status           = if ($groupMetrics) { 'Pass' } else { 'Review' }
        CheckId          = 'EXO-MAILTIPS-001'
        Remediation      = 'Run: Set-OrganizationConfig -MailTipsGroupMetricsEnabled $true'
    }
    Add-Setting @settingParams

    $largeAudience = $orgConfig.MailTipsLargeAudienceThreshold
    $settingParams = @{
        Category         = 'Mail Tips'
        Setting          = 'Large Audience Threshold'
        CurrentValue     = "$largeAudience"
        RecommendedValue = '25 or less'
        Status           = if ($largeAudience -le 25) { 'Pass' } else { 'Review' }
        RequiredValue    = @{ 'MailTipsLargeAudienceThreshold' = $largeAudience }
        CheckId          = 'EXO-MAILTIPS-001'
        Remediation      = 'Run: Set-OrganizationConfig -MailTipsLargeAudienceThreshold 25'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not retrieve organization config: $_"
}

# ------------------------------------------------------------------
# 2. External Sender Identification
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking external sender tagging..."
    $externalInOutlook = Get-ExternalInOutlook -ErrorAction Stop
    $externalTagEnabled = $externalInOutlook.Enabled

    $settingParams = @{
        Category         = 'Email Security'
        Setting          = 'External Sender Tagging'
        CurrentValue     = "$externalTagEnabled"
        RecommendedValue = 'True'
        Status           = if ($externalTagEnabled) { 'Pass' } else { 'Warning' }
        CheckId          = 'EXO-EXTTAG-001'
        Remediation      = 'Run: Set-ExternalInOutlook -Enabled $true. Tags external emails with a visual indicator in Outlook.'
    }
    Add-Setting @settingParams
}
catch {
    if ($_.ToString() -match 'server side error|try again after some time') {
        # Transient EXO REST API error — emit Review so the check appears in the report
        $gapParams = @{
            Source             = 'External sender tagging'
            Reason             = "$_"
            CheckId            = 'EXO-EXTTAG-001'
            Category           = 'Email Security'
            SettingName        = @{ 'EXO-EXTTAG-001' = 'External Sender Tagging' }
            EvidenceSource     = 'Get-ExternalInOutlook'
            PermissionRequired = 'Exchange View-Only Configuration'
        }
        Register-EvidenceGap @gapParams
    }
    else {
        Write-Warning "Could not check external sender tagging: $_"
    }
}

# ------------------------------------------------------------------
# 3. Auto-Forwarding to External (Remote Domains)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking remote domain auto-forwarding..."
    # A remote domain has its own setting, which wins over Default for that domain (#1440).
    $remoteDomains = @(Get-RemoteDomain -ErrorAction Stop | Where-Object { $_ })
    $defaultRemote = $remoteDomains | Where-Object { $_.DomainName -eq '*' -or $_.Name -eq 'Default' -or $_.Identity -eq 'Default' } | Select-Object -First 1
    if (-not $defaultRemote) { throw 'the Default remote domain was not returned' }
    $autoForward = $defaultRemote.AutoForwardEnabled
    $forwardDomains = @($remoteDomains | Where-Object { $_ -ne $defaultRemote -and $_.AutoForwardEnabled } | ForEach-Object { [string]$_.DomainName } | Sort-Object)
    $forwardText = if ($autoForward) { 'Allowed to every outside domain without its own rule' } else { 'Blocked by default' }
    if ($forwardDomains.Count) { $forwardText += "; allowed to: $($forwardDomains -join ', ')" }

    $settingParams = @{
        Category         = 'Email Security'
        Setting          = 'Auto-Forward to External (Remote Domains)'
        CurrentValue     = $forwardText
        RecommendedValue = 'Blocked for every remote domain'
        # A named domain is a decision somebody made for one partner, so it is a smaller gap.
        Status           = if ($autoForward) { 'Fail' } elseif ($forwardDomains.Count) { 'Warning' } else { 'Pass' }
        RequiredValue    = @{ 'AutoForwardEnabled' = $autoForward }
        CheckId          = 'EXO-FORWARD-001'
        Evidence         = [PSCustomObject]@{ DefaultAllowsForwarding = [bool]$autoForward; DomainsAllowed = $forwardDomains }
        Remediation      = 'Run: Set-RemoteDomain -Identity Default -AutoForwardEnabled $false, and the same for each named domain that nobody has approved. Also consider transport rules to block client-side forwarding.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check remote domain forwarding: $_"
}

# ------------------------------------------------------------------
# 4. OWA Policies (additional storage providers)
# ------------------------------------------------------------------
$owaPolicies = @()
try {
    Write-Verbose "Checking OWA mailbox policies..."
    $owaPolicies = Get-OwaMailboxPolicy -ErrorAction Stop -WarningAction SilentlyContinue
    foreach ($policy in $owaPolicies) {
        $additionalStorage = $policy.AdditionalStorageProvidersAvailable
        $settingParams = @{
            Category         = 'OWA Policy'
            Setting          = "OWA Additional Storage ($($policy.Name))"
            CurrentValue     = "$additionalStorage"
            RecommendedValue = 'False'
            Status           = if (-not $additionalStorage) { 'Pass' } else { 'Warning' }
            RequiredValue    = @{ 'AdditionalStorageProvidersAvailable' = $additionalStorage }
            CheckId          = 'EXO-OWA-001'
            Remediation      = 'Run: Set-OwaMailboxPolicy -Identity OwaMailboxPolicy-Default -AdditionalStorageProvidersAvailable $false'
        }
        Add-Setting @settingParams

        # Personal email accounts and calendars (CIS v7 6.3.2, #1152). Both
        # default to $true, so an unset ($null) value counts as allowed.
        $personalAccounts = $policy.PersonalAccountsEnabled
        $personalCalendars = $policy.PersonalAccountCalendarsEnabled
        $personalBlocked = ($personalAccounts -eq $false) -and ($personalCalendars -eq $false)
        $settingParams = @{
            Category         = 'OWA Policy'
            Setting          = "Personal Accounts and Calendars ($($policy.Name))"
            CurrentValue     = "PersonalAccountsEnabled: $(if ($null -eq $personalAccounts) { 'True (default)' } else { $personalAccounts }); PersonalAccountCalendarsEnabled: $(if ($null -eq $personalCalendars) { 'True (default)' } else { $personalCalendars })"
            RecommendedValue = 'Both False'
            Status           = $(if ($personalBlocked) { 'Pass' } else { 'Fail' })
            CheckId          = 'EXO-OWA-002'
            Remediation      = "Run: Set-OwaMailboxPolicy -Identity '$($policy.Name)'" + ' -PersonalAccountsEnabled $false -PersonalAccountCalendarsEnabled $false'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check OWA policies: $_"
}

# ------------------------------------------------------------------
# 4b. Shared Bookings pages restricted (CIS 1.3.9, ENTRA-ORGSETTING-004)
#     Pass when Bookings is off for the organization, or when the default
#     OWA mailbox policy stops users creating shared Bookings mailboxes.
#     Bookings stays available to users assigned a policy that allows it.
# ------------------------------------------------------------------
$bookingsOrg = if ($orgConfig) { $orgConfig.BookingsEnabled } else { $null }
$defaultOwa = @($owaPolicies | Where-Object { $_.IsDefault -eq $true -or $_.Name -eq 'OwaMailboxPolicy-Default' }) | Select-Object -First 1
$bookingsCreation = if ($defaultOwa) { $defaultOwa.BookingsMailboxCreationEnabled } else { $null }
if ($bookingsOrg -eq $false -or $null -ne $bookingsCreation) {
    $bookingsRestricted = ($bookingsOrg -eq $false) -or ($bookingsCreation -eq $false)
    $bookingsValue = if ($bookingsOrg -eq $false) { 'Bookings disabled for the organization' }
        else { "Bookings enabled; default OWA policy ($($defaultOwa.Name)) BookingsMailboxCreationEnabled: $bookingsCreation" }
    $settingParams = @{
        Category           = 'Organization Settings'
        Setting            = 'Shared Bookings Pages Restricted'
        CurrentValue       = $bookingsValue
        RecommendedValue   = 'Restricted to selected users'
        Status             = $(if ($bookingsRestricted) { 'Pass' } else { 'Fail' })
        CheckId            = 'ENTRA-ORGSETTING-004'
        Remediation        = 'Run: Set-OwaMailboxPolicy -Identity OwaMailboxPolicy-Default -BookingsMailboxCreationEnabled $false, then assign a separate OWA policy that allows it to approved staff (or Set-OrganizationConfig -BookingsEnabled $false). Microsoft 365 admin center > Settings > Org settings > Services > Bookings.'
        # Only the value the verdict rests on is required: an org-level off
        # switch decides on its own, whatever the OWA policy returned.
        RequiredValue      = $(if ($bookingsOrg -eq $false) { @{ 'BookingsEnabled' = $bookingsOrg } } else { @{ 'BookingsMailboxCreationEnabled' = $bookingsCreation } })
        EvidenceSource     = 'Get-OrganizationConfig; Get-OwaMailboxPolicy'
        PermissionRequired = 'Exchange View-Only Configuration'
    }
    Add-Setting @settingParams
}
else {
    $gapParams = @{
        Source         = 'Exchange Bookings settings'
        Reason         = 'Neither Get-OrganizationConfig nor the default OWA mailbox policy returned a Bookings value'
        CheckId        = 'ENTRA-ORGSETTING-004'
        Category       = 'Organization Settings'
        SettingName    = @{ 'ENTRA-ORGSETTING-004' = 'Shared Bookings Pages Restricted' }
        EvidenceSource = 'Get-OrganizationConfig; Get-OwaMailboxPolicy'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 5. Sharing Policies (Calendar External Sharing)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking sharing policies..."
    $sharingPolicies = Get-SharingPolicy -ErrorAction Stop
    foreach ($policy in $sharingPolicies) {
        $isDefault = $policy.Default
        if (-not $isDefault) { continue }

        # Each entry is a domain with its sharing actions, for example
        # 'Anonymous:CalendarSharingFreeBusyReviewer'. '*' is every outside organization and
        # Anonymous is anyone with the link. Simple shares free and busy times only (#1451).
        $sharingRules = @(foreach ($entry in @($policy.Domains | Where-Object { $_ })) {
            $who, $actions = "$entry" -split ':', 2
            $who = $who.Trim()
            if ($who -notin '*', 'Anonymous') { continue }
            $level = if ("$actions" -match 'CalendarSharingFreeBusyReviewer') { 'all event details' }
                elseif ("$actions" -match 'CalendarSharingFreeBusyDetail') { 'titles and locations' }
                elseif ("$actions" -match 'CalendarSharingFreeBusySimple') { 'free and busy times' }
            if ($level) { [PSCustomObject]@{ Who = if ($who -eq '*') { 'every outside organization' } else { 'anyone with the link' }; Level = $level } }
        })
        $sharingStatus = if ($policy.Enabled -eq $false -or -not $sharingRules.Count) { 'Pass' }
            elseif ($sharingRules | Where-Object { $_.Level -ne 'free and busy times' }) { 'Fail' }
            else { 'Warning' }

        $settingParams = @{
            Category         = 'Sharing'
            Setting          = 'Default Calendar External Sharing'
            CurrentValue     = $(if ($sharingStatus -eq 'Pass') { 'Restricted' } else { "Users can share with $(@($sharingRules | ForEach-Object { "$($_.Who): $($_.Level)" }) -join '; ')" })
            RecommendedValue = 'Restricted'
            Status           = $sharingStatus
            CheckId          = 'EXO-SHARING-001'
            Evidence         = [PSCustomObject]@{ Domains = @($policy.Domains | Where-Object { $_ } | ForEach-Object { "$_" }) }
            Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Calendar > clear "Let your users share their calendars with people outside of your organization". To keep sharing with one partner, add only that domain in Exchange admin center > Organization > Sharing.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check sharing policies: $_"
}

# ------------------------------------------------------------------
# 6. Mailbox Audit Bypass Check
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking mailbox audit bypass..."
    $bypassedMailboxes = Get-MailboxAuditBypassAssociation -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue |
        Where-Object { $_.AuditBypassEnabled -eq $true }
    $bypassCount = @($bypassedMailboxes).Count

    $settingParams = @{
        Category         = 'Auditing'
        Setting          = 'Mailboxes with Audit Bypass'
        CurrentValue     = "$bypassCount"
        RecommendedValue = '0'
        Status           = if ($bypassCount -eq 0) { 'Pass' } else { 'Fail' }
        CheckId          = 'EXO-AUDIT-002'
        Remediation      = 'Run: Set-MailboxAuditBypassAssociation -Identity <user> -AuditBypassEnabled $false for each bypassed mailbox.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check audit bypass: $_"
}

# ------------------------------------------------------------------
# 7. SMTP AUTH Disabled (CIS 6.5.4)
# ------------------------------------------------------------------
$smtpAuthDisabled = $null
try {
    Write-Verbose "Checking SMTP AUTH configuration..."
    $transportConfig = Get-TransportConfig -ErrorAction Stop
    $smtpAuthDisabled = $transportConfig.SmtpClientAuthenticationDisabled

    $settingParams = @{
        Category         = 'Authentication'
        Setting          = 'SMTP AUTH Disabled (Org-Wide)'
        CurrentValue     = "$smtpAuthDisabled"
        RecommendedValue = 'True'
        Status           = if ($smtpAuthDisabled) { 'Pass' } else { 'Fail' }
        CheckId          = 'EXO-AUTH-002'
        Remediation      = 'Run: Set-TransportConfig -SmtpClientAuthenticationDisabled $true. Disable SMTP AUTH org-wide and enable per-mailbox only where required.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check SMTP AUTH configuration: $_"
}

# ------------------------------------------------------------------
# 7b. Mailboxes that may use SMTP AUTH (#1482)
# ------------------------------------------------------------------
# A mailbox can override the setting of the organization. EXO-AUTH-002 stays the CIS check
# for the organization, and this check names who can still send mail this way.
$smtpGapParams = @{
    CheckId            = 'EXO-SMTPAUTH-001'
    Category           = 'Authentication'
    SettingName        = @{ 'EXO-SMTPAUTH-001' = 'Mailboxes Allowed to Use SMTP AUTH' }
    EvidenceSource     = 'Get-TransportConfig, Get-CASMailbox'
    PermissionRequired = 'Exchange Online: View-Only Configuration, View-Only Recipients'
}
if ($null -eq $smtpAuthDisabled) {
    Register-EvidenceGap @smtpGapParams -Source 'SMTP AUTH setting of the organization' -Reason 'Get-TransportConfig returned no value for SmtpClientAuthenticationDisabled'
}
else {
    try {
        Write-Verbose "Checking which mailboxes may use SMTP AUTH..."
        $casMailboxes = @(Get-CASMailbox -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue | Where-Object { $_ })
        if ($casMailboxes.Count -and -not $casMailboxes[0].PSObject.Properties['SmtpClientAuthenticationDisabled']) {
            throw 'Get-CASMailbox returned no SmtpClientAuthenticationDisabled value'
        }
        $smtpEnabled = @($casMailboxes | Where-Object { $_.SmtpClientAuthenticationDisabled -eq $false } | ForEach-Object {
            [PSCustomObject]@{ Name = [string]$(if ($_.DisplayName) { $_.DisplayName } else { $_.Name }); Address = [string]$_.PrimarySmtpAddress }
        } | Sort-Object -Property Address)
        # Blank means that the mailbox follows the organization.
        $smtpBlank = @($casMailboxes | Where-Object { $null -eq $_.SmtpClientAuthenticationDisabled }).Count
        $smtpInherits = if ($smtpAuthDisabled) { 0 } else { $smtpBlank }
        $smtpAllowed = $smtpEnabled.Count + $smtpInherits
        $smtpText = if (-not $smtpAllowed) { 'No mailbox may use SMTP AUTH' }
        elseif ($smtpInherits) { "$smtpAllowed of $($casMailboxes.Count) mailboxes may use SMTP AUTH, $smtpInherits of them because it is on for the organization" }
        else {
            "SMTP AUTH is off for the organization, but $($smtpEnabled.Count) mailbox$(if ($smtpEnabled.Count -eq 1) { ' has' } else { 'es have' }) it turned on: " +
            "$(@($smtpEnabled | Select-Object -First 10 | ForEach-Object { $_.Address }) -join '; ')$(if ($smtpEnabled.Count -gt 10) { "; and $($smtpEnabled.Count - 10) more" })"
        }
        $settingParams = @{
            Category           = 'Authentication'
            Setting            = 'Mailboxes Allowed to Use SMTP AUTH'
            CurrentValue       = $smtpText
            RecommendedValue   = 'No mailbox, or only the few that a device or app still needs'
            Status             = if ($smtpAllowed) { 'Warning' } else { 'Pass' }
            CheckId            = 'EXO-SMTPAUTH-001'
            Remediation        = 'Find out which device or app sends through each mailbox, and move it to OAuth or to a connector for SMTP relay. Then turn SMTP AUTH off for the mailbox. Run: Set-CASMailbox -Identity <mailbox> -SmtpClientAuthenticationDisabled $true. Turn it off for the organization too. Run: Set-TransportConfig -SmtpClientAuthenticationDisabled $true.'
            Evidence           = [PSCustomObject]@{ OrganizationAllows = -not $smtpAuthDisabled; Allowed = $smtpAllowed; Mailboxes = $casMailboxes.Count; TurnedOn = @($smtpEnabled | Select-Object -First 200) }
            EvidenceSource     = 'Get-TransportConfig, Get-CASMailbox'
            CollectionMethod   = 'Direct'
            PermissionRequired = 'Exchange Online: View-Only Configuration, View-Only Recipients'
            Limitations        = 'Shows who may use SMTP AUTH, not who does. Security defaults or a Conditional Access policy can still refuse the sign-in. An app that signs in with OAuth uses the same setting.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check which mailboxes may use SMTP AUTH: $_"
        Register-EvidenceGap @smtpGapParams -Source 'Mailbox settings for SMTP AUTH' -Reason "$_"
    }
}

# ------------------------------------------------------------------
# 8. Role Assignment Policies (Outlook Add-ins)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking role assignment policies..."
    $roleAssignments = Get-RoleAssignmentPolicy -ErrorAction Stop
    foreach ($policy in $roleAssignments) {
        if (-not $policy.IsDefault) { continue }

        # MyBaseOptions is in every default policy and does not grant add-in
        # installs; matching it made this check Review for every tenant (#1050).
        $addInRoles = @($policy.AssignedRoles | ForEach-Object { "$_" } |
            Where-Object { $_ -match '^My ?(Marketplace|Custom|ReadWriteMailbox) ?Apps$' })
        $hasMyApps = $addInRoles.Count -gt 0

        $settingParams = @{
            Category         = 'Applications'
            Setting          = "Outlook Add-ins Allowed ($($policy.Name))"
            CurrentValue     = $(if ($hasMyApps) { "User add-ins allowed: $($addInRoles -join ', ')" } else { 'Restricted' })
            RecommendedValue = 'Restricted'
            Status           = if (-not $hasMyApps) { 'Pass' } else { 'Fail' }
            CheckId          = 'EXO-ADDINS-001'
            Remediation      = 'Exchange admin center > Roles > User roles > Default Role Assignment Policy. Remove MyMarketplaceApps, MyCustomApps, MyReadWriteMailboxApps roles.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check role assignment policies: $_"
}

# ------------------------------------------------------------------
# 9. Connection Filter Policy (CIS 2.1.12, 2.1.13)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking connection filter policies..."
    $connFilter = Get-HostedConnectionFilterPolicy -ErrorAction Stop

    foreach ($policy in @($connFilter)) {
        $policyLabel = if ($policy.Name -eq 'Default') { 'Default' } else { $policy.Name }

        # CIS 2.1.12 -- IP Allow List should be empty
        $ipAllowList = @($policy.IPAllowList)
        $ipAllowCount = $ipAllowList.Count
        $settingParams = @{
            Category         = 'Connection Filter'
            Setting          = "IP Allow List ($policyLabel)"
            CurrentValue     = $(if ($ipAllowCount -eq 0) { 'Empty' } else { "$ipAllowCount IPs: $($ipAllowList -join ', ')" })
            RecommendedValue = 'Empty (0 IPs)'
            Status           = if ($ipAllowCount -eq 0) { 'Pass' } else { 'Fail' }
            CheckId          = 'EXO-CONNFILTER-001'
            Remediation      = 'Run: Set-HostedConnectionFilterPolicy -Identity <Policy> -IPAllowList @{}. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Connection filter policy (Default) > Edit the policy and remove all IP allow list entries.'
        }
        Add-Setting @settingParams

        # CIS 2.1.13 -- Safe List should be off
        $safeList = $policy.EnableSafeList
        $settingParams = @{
            Category         = 'Connection Filter'
            Setting          = "Enable Safe List ($policyLabel)"
            CurrentValue     = "$safeList"
            RecommendedValue = 'False'
            Status           = if (-not $safeList) { 'Pass' } else { 'Fail' }
            CheckId          = 'EXO-CONNFILTER-002'
            Remediation      = 'Run: Set-HostedConnectionFilterPolicy -Identity <Policy> -EnableSafeList $false. Microsoft Defender portal > Email & collaboration > Policies & rules > Threat policies > Anti-spam > Connection filter policy (Default) > Edit the policy and uncheck "Turn on safe list".'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check connection filter policies: $_"
}

# ------------------------------------------------------------------
# 10. Transport Rules -- Domain Whitelisting (CIS 6.2.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking transport rules for domain whitelisting..."
    $transportRules = Get-TransportRule -ErrorAction Stop

    # A disabled or audit-only rule cannot bypass spam filtering.
    $candidates = @($transportRules | Where-Object {
        $_.SetSCL -eq -1 -and $_.SenderDomainIs -and
        $_.State -ne 'Disabled' -and $_.Mode -notin 'Audit', 'AuditAndNotify'
    })
    $whitelistRules = @($candidates | Where-Object { $_.State -eq 'Enabled' -and $_.Mode -eq 'Enforce' })

    if (-not $whitelistRules.Count -and $candidates.Count) {
        $settingParams = @{
            Category         = 'Transport Rules'
            Setting          = 'Domain whitelist transport rules'
            CurrentValue     = 'Could not verify the state or mode of a potential spam bypass rule'
            RecommendedValue = 'No enforcing rules whitelisting domains'
            Status           = 'Unknown'
            CollectionMethod = 'Derived'
            CheckId          = 'EXO-TRANSPORT-001'
            Remediation      = 'Check the state and mode of rules that set SCL to -1 for sender domains.'
        }
        Add-Setting @settingParams
    }
    elseif ($whitelistRules.Count -eq 0) {
        $settingParams = @{
            Category         = 'Transport Rules'
            Setting          = 'Domain whitelist transport rules'
            CurrentValue     = 'No enforcing domain bypass rules found'
            RecommendedValue = 'No enforcing rules whitelisting domains'
            Status           = 'Pass'
            CheckId          = 'EXO-TRANSPORT-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $ruleNames = ($whitelistRules | ForEach-Object { $_.Name }) -join '; '
        $settingParams = @{
            Category         = 'Transport Rules'
            Setting          = 'Domain whitelist transport rules'
            CurrentValue     = "$($whitelistRules.Count) rules: $ruleNames"
            RecommendedValue = 'No rules whitelisting domains'
            Status           = 'Fail'
            CheckId          = 'EXO-TRANSPORT-001'
            Remediation      = 'Exchange admin center > Mail flow > Rules. Remove or disable any transport rules that set SCL to -1 for specific sender domains, as this bypasses spam filtering.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check transport rules: $_"
}

# ------------------------------------------------------------------
# 11. Mailbox Auditing Enabled -- Sample (CIS 6.1.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking mailbox auditing (sampling 50 mailboxes)..."
    $mailboxes = Get-Mailbox -ResultSize 50 -RecipientTypeDetails UserMailbox -ErrorAction Stop -WarningAction SilentlyContinue

    if (@($mailboxes).Count -eq 0) {
        $settingParams = @{
            Category         = 'Audit'
            Setting          = 'Mailbox Auditing (sample)'
            CurrentValue     = 'No user mailboxes found'
            RecommendedValue = 'AuditEnabled = True'
            Status           = 'Review'
            CheckId          = 'EXO-AUDIT-003'
            Remediation      = 'No user mailboxes found to sample.'
        }
        Add-Setting @settingParams
    }
    else {
        $sampleSize = @($mailboxes).Count
        $disabledAudit = @($mailboxes | Where-Object { -not $_.AuditEnabled })
        # The read stops at 50 mailboxes; say so wherever the result is shown (#1050).
        $sampleNote = if ($sampleSize -ge 50) {
            'Sample: only the first 50 user mailboxes returned by Exchange Online were checked; other mailboxes were not read. Organization-wide auditing is checked separately (EXO-AUDIT-001).'
        } else { "All $sampleSize user mailboxes were checked." }

        if ($disabledAudit.Count -eq 0) {
            $settingParams = @{
                Category         = 'Audit'
                Setting          = "Mailbox Auditing (sample of $sampleSize)"
                CurrentValue     = $(if ($sampleSize -ge 50) { "All $sampleSize sampled mailboxes have auditing enabled (first 50 only)" } else { "All $sampleSize mailboxes have auditing enabled" })
                RecommendedValue = 'AuditEnabled = True'
                Status           = 'Pass'
                CheckId          = 'EXO-AUDIT-003'
                Remediation      = 'No action needed.'
                Limitations      = $sampleNote
            }
            Add-Setting @settingParams
        }
        else {
            $disabledNames = ($disabledAudit | Sort-Object UserPrincipalName | Select-Object -First 5 | ForEach-Object { $_.UserPrincipalName }) -join '; '
            $suffix = if ($disabledAudit.Count -gt 5) { " (and $($disabledAudit.Count - 5) more)" } else { '' }
            $settingParams = @{
                Category         = 'Audit'
                Setting          = "Mailbox Auditing (sample of $sampleSize)"
                CurrentValue     = "$($disabledAudit.Count)/$sampleSize disabled: $disabledNames$suffix"
                RecommendedValue = 'AuditEnabled = True'
                Status           = 'Fail'
                CheckId          = 'EXO-AUDIT-003'
                Remediation      = 'Run: Set-Mailbox -Identity <UPN> -AuditEnabled $true. Or org-wide: Set-OrganizationConfig -AuditDisabled $false. The admin centers have no switch for mailbox auditing.'
                Limitations      = $sampleNote
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check mailbox auditing: $_"
}

# ------------------------------------------------------------------
# 12. Shared Mailbox Sign-In Blocked (CIS 1.2.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking shared mailbox sign-in status..."
    # Every shared mailbox is read (#1050): the former 100-item sample was
    # reported as "All N ... disabled".
    $sharedMailboxes = @(Get-Mailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue)

    if ($sharedMailboxes.Count -eq 0) {
        $settingParams = @{
            Category         = 'Mailbox Security'
            Setting          = 'Shared Mailbox Sign-In Blocked'
            CurrentValue     = 'No shared mailboxes found'
            RecommendedValue = 'All shared mailbox accounts disabled'
            Status           = 'Pass'
            CheckId          = 'EXO-SHAREDMBX-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $enabledAccounts = @()
        $lookupErrors = [System.Collections.Generic.List[string]]::new()
        $unresolved = 0

        # Accounts with a directory object id are read 15 at a time; the rest by UPN.
        $byId = @($sharedMailboxes | Where-Object { $_.ExternalDirectoryObjectId })
        $byUpn = @($sharedMailboxes | Where-Object { -not $_.ExternalDirectoryObjectId })
        for ($i = 0; $i -lt $byId.Count; $i += 15) {
            $chunk = @($byId[$i..([math]::Min($i + 14, $byId.Count - 1))])
            $idFilter = ($chunk | ForEach-Object { "'$($_.ExternalDirectoryObjectId)'" }) -join ','
            try {
                $graphParams = @{
                    Method           = 'GET'
                    Uri              = "/v1.0/users?`$filter=id in ($idFilter)&`$select=id,accountEnabled"
                    ExpectCollection = $true
                    ErrorAction      = 'Stop'
                }
                $resp = Invoke-SafeGraphRequest @graphParams
                $found = @{}
                foreach ($u in @($resp['value'])) { if ($u) { $found[[string]$u['id']] = $u } }
                foreach ($mbx in $chunk) {
                    $u = $found[[string]$mbx.ExternalDirectoryObjectId]
                    if (-not $u) { $unresolved++; continue }
                    if ($u['accountEnabled'] -eq $true) { $enabledAccounts += $mbx.UserPrincipalName }
                }
            }
            catch {
                $unresolved += $chunk.Count
                $lookupErrors.Add("$_")
            }
        }
        foreach ($mbx in $byUpn) {
            # A failed or empty lookup is unverified, never "disabled" (#1048).
            try {
                $graphParams = @{
                    Method      = 'GET'
                    Uri         = "/v1.0/users/$($mbx.UserPrincipalName)?`$select=accountEnabled"
                    ErrorAction = 'Stop'
                }
                $mgUser = Invoke-SafeGraphRequest @graphParams
                if (-not $mgUser -or $null -eq $mgUser['accountEnabled']) { $unresolved++; continue }
                if ($mgUser['accountEnabled'] -eq $true) {
                    $enabledAccounts += $mbx.UserPrincipalName
                }
            }
            catch {
                Write-Verbose "Could not resolve user $($mbx.UserPrincipalName): $_"
                $unresolved++
                $lookupErrors.Add("$_")
            }
        }

        if ($unresolved -gt 0) {
            $gapParams = @{
                Source             = "account status for $unresolved of $($sharedMailboxes.Count) shared mailbox(es)"
                Reason             = if ($lookupErrors.Count -gt 0) { $lookupErrors[0] } else { 'user not returned by Microsoft Graph' }
                CheckId            = @('EXO-SHAREDMBX-001')
                Status             = @('Pass')
                EvidenceSource     = '/v1.0/users'
                PermissionRequired = 'User.Read.All'
            }
            Register-EvidenceGap @gapParams
        }

        if ($enabledAccounts.Count -eq 0) {
            $settingParams = @{
                Category         = 'Mailbox Security'
                Setting          = 'Shared Mailbox Sign-In Blocked'
                CurrentValue     = "All $($sharedMailboxes.Count) shared mailbox accounts disabled"
                RecommendedValue = 'All shared mailbox accounts disabled'
                Status           = 'Pass'
                CheckId          = 'EXO-SHAREDMBX-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $upnList = ($enabledAccounts | Sort-Object | Select-Object -First 5) -join ', '
            $suffix = if ($enabledAccounts.Count -gt 5) { " (+$($enabledAccounts.Count - 5) more)" } else { '' }
            $settingParams = @{
                Category         = 'Mailbox Security'
                Setting          = 'Shared Mailbox Sign-In Blocked'
                CurrentValue     = "$($enabledAccounts.Count)/$($sharedMailboxes.Count) enabled: $upnList$suffix"
                RecommendedValue = 'All shared mailbox accounts disabled'
                Status           = 'Fail'
                CheckId          = 'EXO-SHAREDMBX-001'
                Remediation      = 'Block sign-in for shared mailbox accounts: Set-AzureADUser -ObjectId <UPN> -AccountEnabled $false. Microsoft 365 admin center > Users > Active users > select the shared mailbox account > Block sign-in.'
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check shared mailbox sign-in: $_"
}

# ------------------------------------------------------------------
# 13. Direct Send (CIS 6.5.5)
#
# Direct Send lets anyone who can reach the tenant's mail server send as its own domains
# to its own people, without a sign-in. A connector review does not show it (#1431).
# https://techcommunity.microsoft.com/blog/exchange/4573787
# ------------------------------------------------------------------
$rejectDirectSend = if ($orgConfig) { $orgConfig.RejectDirectSend }
$graphCloud = try { [string](Get-MgContext -ErrorAction Stop).Environment } catch { '' }
$directSendStatus = if ($rejectDirectSend -eq $true) { 'Pass' }
    elseif ($graphCloud -in 'USGov', 'USGovDoD') { 'NotApplicable' }
    elseif ($rejectDirectSend -eq $false) { 'Fail' }
    else { 'Unknown' }
$settingParams = @{
    Category           = 'Mail Flow'
    Setting            = 'Direct Send Rejected'
    CurrentValue       = switch ($directSendStatus) {
        'NotApplicable' { 'Microsoft does not offer this setting in GCC High and DoD yet' }
        'Unknown'       { 'RejectDirectSend was not returned' }
        default         { "$rejectDirectSend" }
    }
    RecommendedValue   = 'True'
    Status             = $directSendStatus
    CheckId            = 'EXO-DIRECTSEND-001'
    EvidenceSource     = 'Get-OrganizationConfig (RejectDirectSend)'
    PermissionRequired = 'Exchange View-Only Configuration'
    Remediation        = switch ($directSendStatus) {
        'Pass'          { 'No action needed.' }
        'NotApplicable' { 'Keep a DMARC policy of reject or quarantine on every domain, and check again when Microsoft offers the setting.' }
        default         { 'Run: Set-OrganizationConfig -RejectDirectSend $true. First find the printers, scanners and apps that send mail this way, because their messages are refused afterwards. Give each one an inbound connector or authenticated sending.' }
    }
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# 13b. Unauthenticated Relay
# ------------------------------------------------------------------
try {
    $connectorAvailable = Get-Command -Name Get-InboundConnector -ErrorAction SilentlyContinue
    if ($connectorAvailable) {
        Write-Verbose "Checking inbound connectors for unauthenticated relay..."
        $inboundConnectors = Get-InboundConnector -ErrorAction Stop
        $relayConnectors = @($inboundConnectors | Where-Object {
            $_.Enabled -eq $true -and
            $_.RequireTls -eq $false -and
            $_.RestrictDomainsToIPAddresses -eq $false
        })

        if ($relayConnectors.Count -eq 0) {
            $settingParams = @{
                Category         = 'Mail Flow'
                Setting          = 'Inbound Connectors - Unauthenticated Relay'
                CurrentValue     = 'No unauthenticated relay connectors found'
                RecommendedValue = 'No open relay connectors'
                Status           = 'Pass'
                CheckId          = 'EXO-DIRECTSEND-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $connectorNames = ($relayConnectors | ForEach-Object { $_.Name }) -join ', '
            $settingParams = @{
                Category         = 'Mail Flow'
                Setting          = 'Inbound Connectors - Unauthenticated Relay'
                CurrentValue     = "$($relayConnectors.Count) connectors without TLS/domain restriction: $connectorNames"
                RecommendedValue = 'No open relay connectors'
                Status           = 'Fail'
                CheckId          = 'EXO-DIRECTSEND-001'
                Remediation      = "Review inbound connectors: $connectorNames. Require TLS and restrict to specific sender domains/IPs. Exchange admin center > Mail flow > Connectors."
            }
            Add-Setting @settingParams
        }
    }
    else {
        $gapParams = @{
            Source             = 'Inbound connectors'
            Reason             = 'Get-InboundConnector is not available; connect Exchange Online PowerShell'
            CheckId            = 'EXO-DIRECTSEND-001'
            Category           = 'Mail Flow'
            SettingName        = @{ 'EXO-DIRECTSEND-001' = 'Inbound Connectors - Unauthenticated Relay' }
            EvidenceSource     = 'Get-InboundConnector'
            PermissionRequired = 'Exchange View-Only Configuration'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check inbound connectors: $_"
}

# ------------------------------------------------------------------
# 14. Hidden User Mailboxes (potential compromise indicator)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking for hidden user mailboxes..."
    $hiddenMailboxes = @(Get-EXOMailbox -RecipientTypeDetails UserMailbox -ResultSize Unlimited -Filter 'HiddenFromAddressListsEnabled -eq $True' -Properties DisplayName, PrimarySmtpAddress -ErrorAction Stop -WarningAction SilentlyContinue)

    if ($hiddenMailboxes.Count -eq 0) {
        $settingParams = @{
            Category         = 'Mailbox Security'
            Setting          = 'Hidden User Mailboxes'
            CurrentValue     = 'No user mailboxes hidden from GAL'
            RecommendedValue = 'No user mailboxes hidden from address lists'
            Status           = 'Pass'
            CheckId          = 'EXO-HIDDEN-001'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $upnList = ($hiddenMailboxes | Sort-Object PrimarySmtpAddress | Select-Object -First 5 | ForEach-Object { $_.PrimarySmtpAddress }) -join ', '
        $suffix = if ($hiddenMailboxes.Count -gt 5) { " (+$($hiddenMailboxes.Count - 5) more)" } else { '' }
        $settingParams = @{
            Category         = 'Mailbox Security'
            Setting          = 'Hidden User Mailboxes'
            CurrentValue     = "$($hiddenMailboxes.Count) user mailboxes hidden from GAL: $upnList$suffix"
            RecommendedValue = 'No user mailboxes hidden from address lists'
            Status           = 'Review'
            CheckId          = 'EXO-HIDDEN-001'
            Remediation      = 'Investigate hidden user mailboxes. Mailboxes hidden from the Global Address List may indicate a compromised account. Review: Get-Mailbox -Filter "HiddenFromAddressListsEnabled -eq $true -and RecipientTypeDetails -eq UserMailbox"'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check hidden mailboxes: $_"
}

# ------------------------------------------------------------------
# 15. Mailing lists that accept mail from outside senders (#1323)
# ------------------------------------------------------------------
# Matches names such as "All Staff", "everyone" and "company-wide".
$everyonePattern = '\b(all|every)[ _.-]?(staff|hands|employees?|users?|company|colleagues?|team|personnel|org(ani[sz]ation)?)\b|\beveryone\b|\bcompany[ _.-]?wide\b|^(staff|employees|allhands)$'
$financePattern = '\b(finance|accounting|accounts?[ _.-]?(payable|receivable)|payroll|invoices?|billing|treasury)\b'
$broadListMembers = 50
$memberReadLimit = 100

function Get-OpenMailingList {
    # A list is open when outside senders are accepted and nothing else holds their mail back.
    param([object[]]$Group, [string]$Kind)
    foreach ($item in $Group) {
        if (-not $item -or $item.RequireSenderAuthenticationEnabled -ne $false) { continue }
        $allowed = @($item.AcceptMessagesOnlyFromSendersOrMembers) + @($item.AcceptMessagesOnlyFrom) + @($item.AcceptMessagesOnlyFromDLMembers)
        if (@($allowed | Where-Object { $_ }).Count -gt 0) { continue }
        $names = @([string]$item.DisplayName, ([string]$item.PrimarySmtpAddress -split '@')[0])
        [PSCustomObject]@{
            Name      = [string]$item.DisplayName
            Address   = [string]$item.PrimarySmtpAddress
            Kind      = $Kind
            Members   = $null
            Moderated = [bool]$item.ModerationEnabled
            Use       = if (@($names -match $everyonePattern).Count) { 'Everyone' } elseif (@($names -match $financePattern).Count) { 'Finance' } else { '' }
        }
    }
}

try {
    Write-Verbose "Checking which mailing lists accept outside senders..."
    $openLists = @(
        Get-OpenMailingList -Kind 'Distribution list' -Group @(Get-DistributionGroup -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue)
        Get-OpenMailingList -Kind 'Dynamic distribution list' -Group @(Get-DynamicDistributionGroup -ResultSize Unlimited -ErrorAction Stop -WarningAction SilentlyContinue)
    )
    # Someone approves each message to a moderated list, so an outsider cannot reach its members.
    $moderatedLists = @($openLists | Where-Object { $_.Moderated })
    $openLists = @($openLists | Where-Object { -not $_.Moderated } | Sort-Object -Property @{ Expression = { $_.Use -eq '' } }, Name)

    # Members take one request per list, so they are read only for open lists, up to a limit.
    $membersUnread = [Math]::Max(0, $openLists.Count - $memberReadLimit)
    foreach ($list in ($openLists | Select-Object -First $memberReadLimit)) {
        try {
            $memberParams = @{ Identity = $list.Address; ResultSize = 'Unlimited'; ErrorAction = 'Stop'; WarningAction = 'SilentlyContinue' }
            $members = @(if ($list.Kind -eq 'Distribution list') { Get-DistributionGroupMember @memberParams } else { Get-DynamicDistributionGroupMember @memberParams })
            $list.Members = $members.Count
        }
        catch {
            $membersUnread++
            Write-Verbose "Could not count the members of a mailing list: $_"
        }
    }
    $broadLists = @($openLists | Where-Object { $_.Use -eq 'Everyone' -or $_.Members -ge $broadListMembers })
    $describe = { param($List) "$($List.Name) ($(if ($null -eq $List.Members) { 'size not read' } elseif ($List.Members -eq 1) { '1 member' } else { "$($List.Members) members" })$(if ($List.Use -eq 'Finance') { ', finance' }))" }

    $listText = if ($openLists.Count -eq 0) { 'No mailing list accepts mail from outside senders' }
    else {
        $shown = @($broadLists) + @($openLists | Where-Object { $_ -notin $broadLists }) | Select-Object -First 10
        "$($openLists.Count) mailing list(s) accept mail from outside senders, $($broadLists.Count) of them large or for all staff: $(@($shown | ForEach-Object { & $describe $_ }) -join '; ')$(if ($openLists.Count -gt 10) { "; and $($openLists.Count - 10) more" })"
    }
    if ($moderatedLists.Count) { $listText += ". $($moderatedLists.Count) list(s) hold outside mail for approval" }
    $settingParams = @{
        Category           = 'Mail Flow'
        Setting            = 'Mailing Lists Open to Outside Senders'
        CurrentValue       = $listText
        RecommendedValue   = 'Large and all-staff lists accept mail only from inside the organization'
        Status             = $(if ($broadLists.Count) { 'Fail' } elseif ($openLists.Count) { 'Warning' } else { 'Pass' })
        CheckId            = 'EXO-GROUPSENDER-001'
        Remediation        = 'Exchange admin center > Recipients > Groups > the list > Settings > clear "Allow external senders to email this group". Or run: Set-DistributionGroup -Identity <list> -RequireSenderAuthenticationEnabled $true. Keep it open only for lists that customers or vendors write to, and turn on message approval for those.'
        Evidence           = [PSCustomObject]@{ OpenLists = $openLists; Broad = @($broadLists | ForEach-Object { $_.Address }); Moderated = @($moderatedLists | ForEach-Object { $_.Address }); MembersNotRead = $membersUnread }
        EvidenceSource     = 'Get-DistributionGroup, Get-DynamicDistributionGroup'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'Exchange Online: View-Only Recipients'
        Limitations        = "$(if ($membersUnread) { "The size of $membersUnread list(s) was not read. " })Microsoft 365 groups are not included."
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check mailing lists for outside senders: $_"
}

# ------------------------------------------------------------------
# 16. Automatic forwarding to personal mail services (#1327)
# ------------------------------------------------------------------
# Business mail in a personal account is a data-handling problem even when the
# owner set it up. Forwards to other outside addresses are left to EXO-FORWARD-001
# and the compromise checks. Inbox rules take one request per mailbox, so only the
# opt-in Compromise section reads them.
try {
    Write-Verbose "Checking for mail forwarded to personal mail services..."
    $unresolvedForwards = 0
    $personalForwards = @(
        foreach ($forwarder in @(Get-EXOMailbox -ResultSize Unlimited -Properties ForwardingSmtpAddress, ForwardingAddress -ErrorAction Stop -WarningAction SilentlyContinue)) {
            if (-not $forwarder -or -not ($forwarder.ForwardingSmtpAddress -or $forwarder.ForwardingAddress)) { continue }
            try { $forwardTargets = @(Get-MailboxForwardTarget -Mailbox $forwarder) }
            catch { $unresolvedForwards++; continue }
            foreach ($forwardTarget in $forwardTargets) {
                if ((Get-MailDestinationType -Address $forwardTarget) -ne 'Personal mail') { continue }
                [PSCustomObject]@{ Kind = 'Mailbox forwarding'; Name = "$(if ($forwarder.UserPrincipalName) { $forwarder.UserPrincipalName } else { $forwarder.PrimarySmtpAddress })"; Address = $forwardTarget }
            }
        }
        foreach ($mailRule in @(Get-TransportRule -ResultSize Unlimited -ErrorAction Stop)) {
            if (-not $mailRule -or "$($mailRule.State)" -eq 'Disabled') { continue }
            foreach ($ruleTarget in @(Get-TransportRuleRecipient -Rule $mailRule)) {
                if (-not $ruleTarget.Resolved) { $unresolvedForwards++; continue }
                if ((Get-MailDestinationType -Address $ruleTarget.Address) -ne 'Personal mail') { continue }
                [PSCustomObject]@{ Kind = 'Mail flow rule'; Name = [string]$mailRule.Name; Address = $ruleTarget.Address }
            }
        }
    )
    $forwardText = if ($personalForwards.Count) {
        $named = @($personalForwards | Select-Object -First 10 | ForEach-Object { "$($_.Kind) '$($_.Name)' to $($_.Address)" }) -join '; '
        "$($personalForwards.Count) forward(s) send mail to a personal mail service: $named$(if ($personalForwards.Count -gt 10) { "; and $($personalForwards.Count - 10) more" })"
    }
    elseif ($unresolvedForwards) { "No forward to a personal mail service was found, but $unresolvedForwards forwarding recipient(s) could not be looked up" }
    else { 'No mailbox or mail flow rule forwards to a personal mail service' }
    if ($unresolvedForwards) {
        # A forward that was found stays a finding. Only a pass needs every recipient.
        $gapParams = @{
            Source         = 'Forwarding recipients'
            Reason         = "$unresolvedForwards recipient(s) could not be looked up"
            CheckId        = 'EXO-PERSONALMAIL-001'
            Status         = 'Pass'
            Category       = 'Mail Flow'
            EvidenceSource = 'Get-Recipient'
        }
        Register-EvidenceGap @gapParams
    }
    $settingParams = @{
        Category           = 'Mail Flow'
        Setting            = 'Mail Forwarded to Personal Mail Services'
        CurrentValue       = $forwardText
        RecommendedValue   = 'No mailbox or mail flow rule forwards mail to a personal mail service'
        Status             = $(if ($personalForwards.Count) { 'Fail' } else { 'Pass' })
        CheckId            = 'EXO-PERSONALMAIL-001'
        Remediation        = 'Ask each owner why the forward exists, then remove it. Mailbox: Set-Mailbox -Identity <mailbox> -ForwardingSmtpAddress $null -ForwardingAddress $null. Mail flow rule: Exchange admin center > Mail flow > Rules. Give people who need mail elsewhere Outlook on their phone or on the web, and block automatic forwarding to outside addresses in the outbound spam policy.'
        Evidence           = [PSCustomObject]@{ Forwards = $personalForwards; NotResolved = $unresolvedForwards }
        EvidenceSource     = 'Get-EXOMailbox, Get-TransportRule'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'Exchange Online: View-Only Recipients, View-Only Configuration'
        Limitations        = 'Inbox rules are not included. The Compromise section reads them and names those that send mail to a personal mail service. Smaller mail providers may be missing from the list of personal mail services.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check for mail forwarded to personal mail services: $_"
}

# ------------------------------------------------------------------
# 17. Exchange Web Services (#1481)
# ------------------------------------------------------------------
# Microsoft switches EWS off (controls/microsoft-deadlines.json has the date). Until then:
#   False          no app can use it
#   True + list    only the listed apps can use it
#   True, no list  Microsoft blocks every app since October 2026
#   blank          every app with permission can use it until Microsoft's shutdown reaches the tenant
$ewsGapParams = @{
    CheckId            = 'EXO-EWS-001'
    Category           = 'Authentication'
    SettingName        = @{ 'EXO-EWS-001' = 'Exchange Web Services Access' }
    EvidenceSource     = 'Get-OrganizationConfig (EwsEnabled, EwsAllowedAppIDs)'
    PermissionRequired = 'Exchange Online: View-Only Configuration'
}
if (-not $orgConfig -or -not $orgConfig.PSObject.Properties['EwsEnabled']) {
    $ewsReason = if ($orgConfig) { 'Get-OrganizationConfig returned no EwsEnabled value' } else { 'Get-OrganizationConfig could not be read' }
    Register-EvidenceGap @ewsGapParams -Source 'Exchange Web Services setting' -Reason $ewsReason
}
else {
    try {
        Write-Verbose "Checking Exchange Web Services..."
        $ewsApps = @()
        $ewsState = if ($null -eq $orgConfig.EwsEnabled -or "$($orgConfig.EwsEnabled)" -eq '') { 'NotSet' } elseif ("$($orgConfig.EwsEnabled)" -eq 'False') { 'Off' } else { 'Listed' }
        if ($ewsState -eq 'Listed') {
            # Exchange returns the list only on request.
            $ewsPolicy = Get-OrganizationConfig -RetrieveEwsOperationAccessPolicy -ErrorAction Stop
            if (-not $ewsPolicy.PSObject.Properties['EwsAllowedAppIDs']) { throw 'Get-OrganizationConfig returned no EwsAllowedAppIDs value' }
            $ewsApps = @("$($ewsPolicy.EwsAllowedAppIDs)" -split '[,;\s]+' | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
            if (-not $ewsApps.Count) { $ewsState = 'NoList' }
        }
        $settingParams = @{
            Category           = 'Authentication'
            Setting            = 'Exchange Web Services Access'
            CurrentValue       = switch ($ewsState) {
                'Off'    { 'Off' }
                'Listed' { "On for $($ewsApps.Count) allowed app$(if ($ewsApps.Count -ne 1) { 's' })" }
                'NoList' { 'On, but no app is on the allow list, so Microsoft blocks every app' }
                'NotSet' { 'Not set, so every app with permission can use it until Microsoft switches it off' }
            }
            RecommendedValue   = 'Off, or on only for named apps that are about to move to Microsoft Graph'
            Status             = switch ($ewsState) { 'Off' { 'Pass' } 'NotSet' { 'Warning' } default { 'Review' } }
            CheckId            = 'EXO-EWS-001'
            Remediation        = 'Microsoft 365 admin center > Reports > Usage > Exchange > EWS usage shows which apps still use it. Ask each vendor for a version that uses Microsoft Graph, then turn EWS off. Run: Set-OrganizationConfig -EwsEnabled $false. To keep it for a few apps until Microsoft switches it off, name all of them, because the command replaces the whole list. Run: Set-OrganizationConfig -EwsEnabled $true -EwsAllowedAppIDs "<app ID>,<app ID>".'
            Evidence           = [PSCustomObject]@{ State = $ewsState; AllowedAppIds = $ewsApps }
            EvidenceSource     = 'Get-OrganizationConfig (EwsEnabled, EwsAllowedAppIDs)'
            CollectionMethod   = 'Direct'
            PermissionRequired = 'Exchange Online: View-Only Configuration'
            Limitations        = 'Shows which apps may use EWS, not which ones do. A single mailbox can have its own setting. Sharing calendars with other organizations keeps working without the allow list.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check Exchange Web Services: $_"
        Register-EvidenceGap @ewsGapParams -Source 'Exchange Web Services allow list' -Reason "$_"
    }
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Exchange Online'
