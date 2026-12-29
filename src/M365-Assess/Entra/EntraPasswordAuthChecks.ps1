# -------------------------------------------------------------------
# Entra ID -- Password & Authentication Checks
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting,
#   $context, $sspr, $authPolicy, $orgSettings
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/CaPolicyAudience.ps1')
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/MfaScope.ps1')


# ------------------------------------------------------------------
# 1. Security Defaults
# ------------------------------------------------------------------
$secDefaultsCaPolicies = $null  # pre-fetched here, reused in check 1b
try {
    Write-Verbose "Checking security defaults..."
    $secDefaults = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy' -ErrorAction Stop
    if (-not $secDefaults) { throw "API returned null response" }
    $isEnabled = $secDefaults['isEnabled']
    if ($isEnabled -isnot [bool]) { throw 'Security Defaults response has no Boolean isEnabled value.' }

    # When SD is disabled, check whether CA policies provide equivalent coverage.
    # SD disabled is the correct state for any tenant using Conditional Access — Microsoft
    # blocks enabling SD when CA policies are active. Only flag as Fail when there is
    # no MFA control at all (no CA and no SD).
    if (-not $isEnabled) {
        try {
            $caResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
            $secDefaultsCaPolicies = @($caResp['value'])
        }
        catch {
            Write-Verbose "Could not pre-fetch CA policies for security defaults check: $_"
            $secDefaultsCaPolicies = $null
        }
    }

    $caEnabledCount = if ($secDefaultsCaPolicies) {
        @($secDefaultsCaPolicies | Where-Object { $_['state'] -eq 'enabled' }).Count
    } else { 0 }

    $sdStatus = if ($isEnabled) { 'Pass' }
                elseif ($null -eq $secDefaultsCaPolicies) { 'Unknown' }
                elseif ($caEnabledCount -gt 0) { 'NotApplicable' }
                else { 'Fail' }

    $sdCurrentValue = if ($isEnabled) {
        'True'
    } elseif ($caEnabledCount -gt 0) {
        "Off, because Conditional Access is in use ($caEnabledCount enabled $(if ($caEnabledCount -eq 1) { 'policy' } else { 'policies' }))"
    } else {
        'False'
    }

    $settingParams = @{
        Category         = 'Security Defaults'
        Setting          = 'Security Defaults Enabled'
        CurrentValue     = $sdCurrentValue
        RecommendedValue = 'True (if no Conditional Access)'
        Status           = $sdStatus
        CheckId          = 'ENTRA-SECDEFAULT-001'
        # Security Defaults and Conditional Access exclude each other, so a tenant that uses
        # policies must not be told to turn the defaults on (#1445).
        Remediation      = switch ($sdStatus) {
            'Pass'          { 'No action needed.' }
            'NotApplicable' { 'Leave Security Defaults off: Microsoft does not let them run together with Conditional Access. The Security Defaults Gap Analysis result shows which of their protections your policies still have to cover.' }
            'Unknown'       { 'Check whether Conditional Access policies are in use. If they are, leave Security Defaults off. If not, turn them on in Entra admin center > Entra ID > Overview > Properties > Manage security defaults.' }
            default         { 'Run: Update-MgPolicyIdentitySecurityDefaultsEnforcementPolicy -IsEnabled $true. Entra admin center > Entra ID > Overview > Properties > Manage security defaults.' }
        }
        Evidence         = [PSCustomObject]@{ IsSecurityDefaultsEnabled = [bool]$isEnabled }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not retrieve security defaults: $_"
    $settingParams = @{
        Category         = 'Security Defaults'
        Setting          = 'Security Defaults Enabled'
        CurrentValue     = 'Unable to retrieve'
        RecommendedValue = 'True (if no CA)'
        Status           = 'Unknown'
        CheckId          = 'ENTRA-SECDEFAULT-001'
        Remediation      = 'Run: Update-MgPolicyIdentitySecurityDefaultsEnforcementPolicy -IsEnabled $true. Entra admin center > Entra ID > Overview > Properties > Manage security defaults.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 1b. Security Defaults Gap Analysis (CA Coverage)
# ------------------------------------------------------------------
if ($isEnabled -eq $false) {
    try {
        Write-Verbose "Security Defaults OFF -- evaluating CA policy coverage..."
        # Reuse policies pre-fetched in check 1; fall back to a fresh call if unavailable.
        $caPolicies = if ($null -ne $secDefaultsCaPolicies) {
            $secDefaultsCaPolicies
        } else {
            $caResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
            if ($caResponse -and $caResponse['value']) { @($caResponse['value']) } else { @() }
        }
        $caEnabled = @($caPolicies | Where-Object { $_['state'] -eq 'enabled' })

        . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Get-CaCoverageEvidence.ps1')
        $coverageAreas = Get-CaCoverageEvidence -Policies $caEnabled

        $coveredCount = ($coverageAreas.Values | Where-Object { $_ -eq $true }).Count
        $totalAreas = $coverageAreas.Count
        $gaps = @($coverageAreas.GetEnumerator() | Where-Object { $_.Value -eq $false } | ForEach-Object { $_.Key })

        if ($coveredCount -eq $totalAreas) {
            $settingParams = @{
                Category         = 'Security Defaults'
                Setting          = 'Security Defaults Gap Analysis'
                CurrentValue     = "Evidence found for $totalAreas/$totalAreas areas; verify effective scope and exclusions"
                RecommendedValue = 'Full CA coverage when Security Defaults is OFF'
                Status           = 'Review'
                CheckId          = 'ENTRA-SECDEFAULT-002'
                Remediation      = 'Validate effective Conditional Access coverage, exclusions and emergency access. Configuration matching alone does not establish Security Defaults equivalence.'
            }
        }
        elseif ($coveredCount -gt 0) {
            $gapList = $gaps -join ', '
            $settingParams = @{
                Category         = 'Security Defaults'
                Setting          = 'Security Defaults Gap Analysis'
                CurrentValue     = "$coveredCount/$totalAreas covered. Gaps: $gapList"
                RecommendedValue = 'Full CA coverage when Security Defaults is OFF'
                Status           = 'Review'
                CheckId          = 'ENTRA-SECDEFAULT-002'
                Remediation      = "Validate effective coverage for: $gapList; create policies only after confirming a gap. Entra admin center > Entra ID > Conditional Access > Policies."
            }
        }
        else {
            $settingParams = @{
                Category         = 'Security Defaults'
                Setting          = 'Security Defaults Gap Analysis'
                CurrentValue     = "0/$totalAreas areas proven by unconditional policy matching; manual validation required"
                RecommendedValue = 'Full CA coverage when Security Defaults is OFF'
                Status           = 'Review'
                CheckId          = 'ENTRA-SECDEFAULT-002'
                Remediation      = 'Either enable Security Defaults or create CA policies for: MFA for all users, legacy auth block, admin MFA, Azure Management MFA. Entra admin center > Entra ID > Conditional Access > Policies.'
            }
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not evaluate CA coverage for Security Defaults gap analysis: $_"
        $settingParams = @{
            Category         = 'Security Defaults'
            Setting          = 'Security Defaults Gap Analysis'
            CurrentValue     = 'Unable to evaluate'
            RecommendedValue = 'Full CA coverage when Security Defaults is OFF'
            Status           = 'Unknown'
            CheckId          = 'ENTRA-SECDEFAULT-002'
            Remediation      = 'Verify CA policies are configured. Entra admin center > Entra ID > Conditional Access > Policies.'
        }
        Add-Setting @settingParams
    }
}

# ------------------------------------------------------------------
# 7. Authentication methods policy and registration campaign
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking the registration campaign..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/authenticationMethodsPolicy'
        ErrorAction = 'Stop'
    }
    $sspr = Invoke-SafeGraphRequest @graphParams
    $ssprRegistration = $sspr['registrationEnforcement']['authenticationMethodsRegistrationCampaign']['state']

    $settingParams = @{
        Category         = 'Password Management'
        Setting          = 'Auth Method Registration Campaign'
        CurrentValue     = "$ssprRegistration"
        RecommendedValue = 'enabled'
        # 'default' is Microsoft managed, which Microsoft documents as Enabled:
        # https://learn.microsoft.com/entra/identity/authentication/concept-authentication-default-enablement
        Status           = $(if ($ssprRegistration -in 'enabled', 'default') { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-SSPR-001'
        Remediation      = 'Run: Update-MgBetaPolicyAuthenticationMethodPolicy with RegistrationEnforcement settings. Entra admin center > Entra ID > Authentication methods > Registration campaign.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check the registration campaign: $_"
}

# ------------------------------------------------------------------
# 7a. Member users are MFA capable (CIS 5.2.3.4, #1444)
#
# Reads only the accounts that cannot use MFA, so a large tenant does not page
# through every user. One capable account proves that the report holds data: Entra
# returns an empty list, not an error, when it has not built the report yet.
# ------------------------------------------------------------------
$mfaCapableSource = '/v1.0/reports/authenticationMethods/userRegistrationDetails'
try {
    Write-Verbose "Checking which member users can use MFA..."
    $graphParams = @{
        Method           = 'GET'
        Uri              = "$mfaCapableSource`?`$filter=isMfaCapable eq false"
        ExpectCollection = $true
        MaxPages         = 1000
        ErrorAction      = 'Stop'
    }
    $notCapable = @((Invoke-SafeGraphRequest @graphParams)['value'] | Where-Object { $_ -and $_['id'] })
    $graphParams = @{
        Method           = 'GET'
        Uri              = "$mfaCapableSource`?`$filter=isMfaCapable eq true"
        ExpectCollection = $true
        FirstPageOnly    = $true
        ErrorAction      = 'Stop'
    }
    $capableSample = @((Invoke-SafeGraphRequest @graphParams)['value'] | Where-Object { $_ })
    if (-not $notCapable.Count -and -not $capableSample.Count) { throw 'the MFA registration report returned no accounts' }

    $mfaScopeExclusions = if ($notCapable.Count) { Get-MfaScopeExclusion } else { @{} }
    $mfaCapableGaps = @($notCapable | Where-Object {
        $_['userType'] -ne 'guest' -and
        -not $mfaScopeExclusions[[string]$_['id']] -and
        -not (Get-NonPersonAccountReason -UserPrincipalName ([string]$_['userPrincipalName']))
    } | Sort-Object { [string]$_['userPrincipalName'] })
    $mfaCapableNames = @($mfaCapableGaps | ForEach-Object { [string]$_['userPrincipalName'] })
    $mfaCapableMore = if ($mfaCapableNames.Count -gt 10) { " and $($mfaCapableNames.Count - 10) more" } else { '' }

    $settingParams = @{
        Category           = 'Authentication Methods'
        Setting            = 'Member Users Who Can Use MFA'
        CurrentValue       = if ($mfaCapableNames.Count) { "$($mfaCapableNames.Count) member account(s) cannot use MFA: $(@($mfaCapableNames | Select-Object -First 10) -join ', ')$mfaCapableMore" } else { 'Every member account can use MFA' }
        RecommendedValue   = 'Every member account has a strong method registered that the policy allows'
        Status             = if ($mfaCapableNames.Count) { 'Fail' } else { 'Pass' }
        CheckId            = 'ENTRA-MFA-001'
        Remediation        = if ($mfaCapableNames.Count) { 'Have each listed person register Microsoft Authenticator or a passkey at https://aka.ms/mysecurityinfo. Block sign-in for shared mailboxes and accounts that nobody uses, but never for an emergency access account: give it a passkey (FIDO2) or a certificate instead. Entra admin center > Entra ID > Authentication methods > User registration details.' } else { 'No action needed.' }
        Evidence           = [PSCustomObject]@{ NotCapable = @($mfaCapableGaps | ForEach-Object { [PSCustomObject]@{ Id = [string]$_['id']; UserPrincipalName = [string]$_['userPrincipalName']; IsAdmin = [bool]$_['isAdmin']; Methods = @($_['methodsRegistered'] | Where-Object { $_ }) } }) }
        EvidenceSource     = $mfaCapableSource
        PermissionRequired = 'AuditLog.Read.All'
        Limitations        = 'Guests, disabled accounts, directory sync accounts and Exchange system mailboxes are left out. Bookings and room accounts that are allowed to sign in are listed, because Entra does not mark them.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check which users can use MFA: $_"
    $gapParams = @{
        Source             = 'MFA registration report'
        Reason             = "$_"
        CheckId            = 'ENTRA-MFA-001'
        Category           = 'Authentication Methods'
        SettingName        = @{ 'ENTRA-MFA-001' = 'Member Users Who Can Use MFA' }
        EvidenceSource     = $mfaCapableSource
        PermissionRequired = 'AuditLog.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 7b. Authentication Methods -- SMS/Voice/Email (CIS 5.2.3.5, 5.2.3.7)
# ------------------------------------------------------------------
try {
    if ($sspr) {
        $authMethods = $sspr['authenticationMethodConfigurations']
        if ($authMethods) {
            # CIS 5.2.3.5 -- SMS sign-in disabled
            $smsMethod = $authMethods | Where-Object { $_['id'] -eq 'Sms' }
            $smsState = if ($smsMethod) { $smsMethod['state'] } else { 'not found' }
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'SMS Authentication'
                CurrentValue     = "$smsState"
                RecommendedValue = 'disabled'
                Status           = $(if ($smsState -eq 'disabled') { 'Pass' } else { 'Fail' })
                CheckId          = 'ENTRA-AUTHMETHOD-001'
                Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > SMS > Disable. SMS is vulnerable to SIM-swapping attacks.'
            }
            Add-Setting @settingParams

            # CIS 5.2.3.5 -- Voice call disabled
            $voiceMethod = $authMethods | Where-Object { $_['id'] -eq 'Voice' }
            $voiceState = if ($voiceMethod) { $voiceMethod['state'] } else { 'not found' }
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'Voice Call Authentication'
                CurrentValue     = "$voiceState"
                RecommendedValue = 'disabled'
                Status           = $(if ($voiceState -eq 'disabled') { 'Pass' } else { 'Fail' })
                CheckId          = 'ENTRA-AUTHMETHOD-001'
                Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Voice call > Disable. Voice is vulnerable to telephony-based attacks.'
            }
            Add-Setting @settingParams

            # CIS 5.2.3.7 -- Email OTP disabled
            $emailMethod = $authMethods | Where-Object { $_['id'] -eq 'Email' }
            $emailState = if ($emailMethod) { $emailMethod['state'] } else { 'not found' }
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'Email OTP Authentication'
                CurrentValue     = "$emailState"
                RecommendedValue = 'disabled'
                Status           = $(if ($emailState -eq 'disabled') { 'Pass' } else { 'Fail' })
                CheckId          = 'ENTRA-AUTHMETHOD-002'
                Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Email OTP > Disable. Email OTP is a weaker authentication factor.'
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check authentication method configurations: $_"
}

# ------------------------------------------------------------------
# 7c. SSPR Enabled for All Users (CIS 5.2.4.1)
#
# The legacy "Self service password reset enabled" (None / Selected /
# All) toggle lives in the Microsoft Entra admin center under Password
# reset > Properties and is NOT exposed by Microsoft Graph as of the
# 2026-04 audit. The previous implementation read
# /policies/authenticationMethodsPolicy.registrationEnforcement
# .authenticationMethodsRegistrationCampaign, which is the MFA
# Registration Campaign feature -- a different control surfaced
# separately. See #878.
# ------------------------------------------------------------------
$settingParams = @{
    Category         = 'SSPR'
    Setting          = "Ensure 'Self service password reset enabled' is set to 'All'"
    CurrentValue     = 'Not auto-measurable via Microsoft Graph'
    RecommendedValue = 'Enabled for all users'
    Status           = 'Review'
    CheckId          = 'ENTRA-SSPR-003'
    Remediation      = 'Microsoft Entra admin center > Entra ID > Password reset > Properties > Self service password reset enabled: All. See https://learn.microsoft.com/en-us/entra/identity/authentication/tutorial-enable-sspr for the full enablement walkthrough.'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# 7d. SSPR methods, registration and notifications (CIS v7 5.2.4.2-5, #1151)
#
# Like 5.2.4.1, these SSPR properties have no Microsoft Graph read API
# (the portal uses an internal endpoint), so each is a manual check with
# the portal path to confirm.
# ------------------------------------------------------------------
$ssprManualChecks = @(
    @{ CheckId = 'ENTRA-SSPR-004'; Setting = 'SSPR Requires Two Methods to Reset'
       Recommended = 'Number of methods required to reset = 2'
       Path = 'Entra ID > Password reset > Authentication methods > Number of methods required to reset: 2' }
    @{ CheckId = 'ENTRA-SSPR-005'; Setting = 'SSPR Registration and Re-confirmation Required'
       Recommended = 'Users must register at sign-in; re-confirmation every 180 days or less'
       Path = 'Entra ID > Password reset > Registration > Require users to register when signing in: Yes; Number of days before users are asked to re-confirm: 180 or less' }
    @{ CheckId = 'ENTRA-SSPR-006'; Setting = 'Users Notified on Password Reset'
       Recommended = 'Notify users on password resets = Yes'
       Path = 'Entra ID > Password reset > Notifications > Notify users on password resets: Yes' }
    @{ CheckId = 'ENTRA-SSPR-007'; Setting = 'All Admins Notified of Admin Password Reset'
       Recommended = 'Notify all admins when other admins reset their password = Yes'
       Path = 'Entra ID > Password reset > Notifications > Notify all admins when other admins reset their password: Yes' }
)
foreach ($ssprCheck in $ssprManualChecks) {
    $settingParams = @{
        Category         = 'SSPR'
        Setting          = $ssprCheck.Setting
        CurrentValue     = 'Not auto-measurable via Microsoft Graph'
        RecommendedValue = $ssprCheck.Recommended
        Status           = 'Review'
        CheckId          = $ssprCheck.CheckId
        Remediation      = "Microsoft Entra admin center > $($ssprCheck.Path)."
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 8. Password Protection (Banned Passwords)
# ------------------------------------------------------------------
$directorySettingsList = $null
try {
    Write-Verbose "Checking password protection..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/groupSettings'
        ErrorAction = 'Stop'
    }
    $passwordProtection = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    $directorySettingsList = @(if ($passwordProtection -and $passwordProtection['value']) { @($passwordProtection['value']) })
    $pwSettings = $passwordProtection['value'] | Where-Object {
        $_['displayName'] -eq 'Password Rule Settings'
    }

    if ($pwSettings) {
        $bannedListEntry = if ($pwSettings['values']) { $pwSettings['values'] | Where-Object { $_['name'] -eq 'BannedPasswordList' } } else { $null }
        $bannedList = if ($bannedListEntry) { $bannedListEntry['value'] } else { $null }
        $enforceCustomEntry = if ($pwSettings['values']) { $pwSettings['values'] | Where-Object { $_['name'] -eq 'EnableBannedPasswordCheck' } } else { $null }
        $enforceCustom = if ($enforceCustomEntry) { $enforceCustomEntry['value'] } else { $null }
        $lockoutEntry = if ($pwSettings['values']) { $pwSettings['values'] | Where-Object { $_['name'] -eq 'LockoutThreshold' } } else { $null }
        $lockoutThreshold = if ($lockoutEntry) { $lockoutEntry['value'] } else { $null }

        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Custom Banned Password List Enforced'
            CurrentValue     = "$enforceCustom"
            RecommendedValue = 'True'
            Status           = $(if ($enforceCustom -eq 'True') { 'Pass' } else { 'Warning' })
            CheckId          = 'ENTRA-PASSWORD-002'
            Remediation      = 'Run: Update-MgBetaDirectorySetting for Password Rule Settings with CustomBannedPasswordsEnforced = true. Entra admin center > Entra ID > Authentication methods > Password protection.'
        }
        Add-Setting @settingParams

        $bannedCount = if ($bannedList) { ($bannedList -split ',').Count } else { 0 }
        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Custom Banned Password Count'
            CurrentValue     = "$bannedCount"
            RecommendedValue = '1+'
            Status           = $(if ($bannedCount -gt 0) { 'Pass' } else { 'Warning' })
            CheckId          = 'ENTRA-PASSWORD-004'
            Remediation      = 'Run: Update-MgBetaDirectorySetting for Password Rule Settings to add organization-specific terms. Entra admin center > Entra ID > Authentication methods > Password protection.'
        }
        Add-Setting @settingParams

        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Smart Lockout Threshold'
            CurrentValue     = "$lockoutThreshold"
            RecommendedValue = '10'
            Status           = $(if ([int]$lockoutThreshold -le 10) { 'Pass' } else { 'Review' })
            RequiredValue    = @{ 'LockoutThreshold' = $lockoutThreshold }
            CheckId          = 'ENTRA-PASSWORD-003'
            Remediation      = 'Run: Update-MgBetaDirectorySetting for Password Rule Settings with LockoutThreshold. Entra admin center > Entra ID > Authentication methods > Password protection.'
        }
        Add-Setting @settingParams
    }
}
catch {
    if ($_.ToString() -match '400 Bad Request|BadRequest|Resource not found for the segment') {
        # Tenant has no configured directory settings — normal for tenants that have never
        # customized Entra password protection. The Entra defaults are scored below.
        $directorySettingsList = @()
    }
    else {
        Write-Warning "Could not check password protection: $_"
        $gapParams = @{
            Source             = 'Directory settings'
            Reason             = "$_"
            CheckId            = @('ENTRA-PASSWORD-006', 'ENTRA-GROUP-009')
            Category           = 'Password Management'
            SettingName        = @{
                'ENTRA-PASSWORD-006' = 'Smart Lockout Duration'
                'ENTRA-GROUP-009'    = 'Microsoft 365 Group Creation Restricted'
            }
            EvidenceSource     = '/v1.0/groupSettings'
            PermissionRequired = 'Directory.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}

# No "Password Rule Settings" object means password protection was never customized
# and the Entra defaults apply: no custom banned password list, lockout after 10
# failed attempts. Score those defaults instead of leaving the checks without a row.
if ($null -ne $directorySettingsList -and -not ($directorySettingsList | Where-Object { $_['displayName'] -eq 'Password Rule Settings' })) {
    $passwordRemediation = 'Entra admin center > Entra ID > Authentication methods > Password protection. Set Enforce custom list = Yes and add organization-specific terms.'
    $settingParams = @{
        Category         = 'Password Management'
        Setting          = 'Custom Banned Password List Enforced'
        CurrentValue     = 'Not configured (Entra default: custom list not enforced)'
        RecommendedValue = 'True'
        Status           = 'Warning'
        CheckId          = 'ENTRA-PASSWORD-002'
        Remediation      = $passwordRemediation
    }
    Add-Setting @settingParams

    $settingParams = @{
        Category         = 'Password Management'
        Setting          = 'Custom Banned Password Count'
        CurrentValue     = '0 (Entra default)'
        RecommendedValue = '1+'
        Status           = 'Warning'
        CheckId          = 'ENTRA-PASSWORD-004'
        Remediation      = $passwordRemediation
    }
    Add-Setting @settingParams

    $settingParams = @{
        Category         = 'Password Management'
        Setting          = 'Smart Lockout Threshold'
        CurrentValue     = '10 (Entra default)'
        RecommendedValue = '10'
        Status           = 'Pass'
        CheckId          = 'ENTRA-PASSWORD-003'
        Remediation      = 'Entra admin center > Entra ID > Authentication methods > Password protection > Lockout threshold.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 8b. Lockout duration and Microsoft 365 group creation (CIS v7 5.2.3.9,
# 5.1.3.4, #1150). Both read the directory settings above; a setting that
# is absent means the Entra default applies (60-second lockout, group
# creation allowed for everyone).
# ------------------------------------------------------------------
if ($null -ne $directorySettingsList) {
    $lockoutDurationSetting = $directorySettingsList | Where-Object { $_['displayName'] -eq 'Password Rule Settings' } | Select-Object -First 1
    $lockoutDurationEntry = if ($lockoutDurationSetting -and $lockoutDurationSetting['values']) { $lockoutDurationSetting['values'] | Where-Object { $_['name'] -eq 'LockoutDurationInSeconds' } | Select-Object -First 1 } else { $null }
    $lockoutDuration = if ($lockoutDurationEntry -and "$($lockoutDurationEntry['value'])" -match '^\d+$') { [int]$lockoutDurationEntry['value'] } else { 60 }
    $settingParams = @{
        Category         = 'Password Management'
        Setting          = 'Smart Lockout Duration'
        CurrentValue     = $(if ($lockoutDurationEntry) { "$lockoutDuration seconds" } else { '60 seconds (Entra default)' })
        RecommendedValue = '60 seconds or more'
        Status           = $(if ($lockoutDuration -ge 60) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-PASSWORD-006'
        Remediation      = 'Entra admin center > Entra ID > Authentication methods > Password protection > Lockout duration in seconds: 60 or more.'
    }
    Add-Setting @settingParams

    $unifiedGroupSetting = $directorySettingsList | Where-Object { $_['displayName'] -eq 'Group.Unified' } | Select-Object -First 1
    $groupCreationEntry = if ($unifiedGroupSetting -and $unifiedGroupSetting['values']) { $unifiedGroupSetting['values'] | Where-Object { $_['name'] -eq 'EnableGroupCreation' } | Select-Object -First 1 } else { $null }
    $groupCreationValue = if ($groupCreationEntry) { "$($groupCreationEntry['value'])" } else { 'true' }
    $groupCreationRestricted = $groupCreationValue -eq 'false'
    $settingParams = @{
        Category         = 'Groups'
        Setting          = 'Microsoft 365 Group Creation Restricted'
        CurrentValue     = $(if ($groupCreationEntry) { "EnableGroupCreation = $groupCreationValue" } else { 'Group.Unified setting not configured (everyone can create groups)' })
        RecommendedValue = 'EnableGroupCreation = false (optionally allow a named group)'
        Status           = $(if ($groupCreationRestricted) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-GROUP-009'
        Remediation      = 'Create or update the Group.Unified directory setting with EnableGroupCreation = false and, if needed, GroupCreationAllowedGroupId set to the group allowed to create Microsoft 365 groups. Entra admin center > Entra ID > Groups > General: Users can create Microsoft 365 groups = No.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 9. Password Expiration Policy
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking password expiration..."
    $domains = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/domains' -ErrorAction Stop
    $domainList = @(if ($domains -and $domains['value']) { @($domains['value']) } else { @() })
    # One result for the tenant, not one per domain: the admin center sets one policy for
    # all of them, and a finding per domain counted the same decision many times (#1453).
    $expiryRows = @(foreach ($domain in $domainList) {
        if (-not $domain['isVerified']) { continue }
        $validityDays = $domain['passwordValidityPeriodInDays']

        # Graph returns no value for some verified domains (for example federated
        # domains, where the identity provider owns password policy). No value is
        # not an expiry period, so it needs review rather than a Fail (#1076).
        $authType = $domain['authenticationType']
        $state = if ($null -eq $validityDays -or "$validityDays" -eq '') { 'Review' }
                 elseif ($validityDays -eq 2147483647) { 'Pass' }
                 else { 'Fail' }
        $text = switch ($state) {
            'Review' { if ($authType) { "Not returned by Graph ($authType domain)" } else { 'Not returned by Graph' } }
            'Pass'   { 'Never expires' }
            default  { "$validityDays days" }
        }
        [PSCustomObject]@{ Domain = [string]$domain['id']; Value = $text; State = $state }
    })
    if ($expiryRows.Count) {
        $expiryStatus = foreach ($state in 'Fail', 'Review', 'Pass') { if ($expiryRows.State -contains $state) { $state; break } }
        # The values that need a decision come first.
        $expiryText = foreach ($group in @($expiryRows | Group-Object -Property Value | Sort-Object { @('Fail', 'Review', 'Pass').IndexOf($_.Group[0].State) }, Name)) {
            "$($group.Name): $(@($group.Group.Domain | Sort-Object) -join ', ')"
        }
        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Password Expiration'
            CurrentValue     = $expiryText -join '; '
            RecommendedValue = 'Never expires (with MFA)'
            Status           = $expiryStatus
            CheckId          = 'ENTRA-PASSWORD-001'
            Remediation      = if ($expiryStatus -eq 'Pass') { 'No action needed.' } else { 'Microsoft 365 admin center > Settings > Org settings > Security & privacy > Password expiration policy > Set passwords to never expire. For one domain: Update-MgDomain -DomainId {domain} -PasswordValidityPeriodInDays 2147483647.' }
            Evidence         = [PSCustomObject]@{ Domains = $expiryRows }
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check password expiration: $_"
}

# ------------------------------------------------------------------
# 20. Authenticator Fatigue Protection (CIS 5.2.3.1)
# ------------------------------------------------------------------
try {
    if ($sspr) {
        $authMethods = $sspr['authenticationMethodConfigurations']
        $authenticator = $authMethods | Where-Object { $_['id'] -eq 'MicrosoftAuthenticator' }

        if ($authenticator) {
            $featureSettings = $authenticator['featureSettings']
            if ($null -ne $featureSettings) {
                $numberMatchState = $featureSettings['numberMatchingRequiredState']
                $appInfoState = $featureSettings['displayAppInformationRequiredState']
                # Number matching has been enforced tenant-wide since May 2023. Once enforced,
                # Graph stops returning numberMatchingRequiredState, so an absent property means
                # "enforced" (on), not "not configured". Treat absence as the enforced state
                # rather than failing the check (community issue #998).
                $numberMatch = if ($numberMatchState) { $numberMatchState['state'] } else { 'enforced (mandatory)' }
                $appInfo = if ($appInfoState) { $appInfoState['state'] } else { 'not configured' }

                # 'default' is the Microsoft-managed advancedConfigState; for number matching
                # (enforced tenant-wide) it means on, matching the System-Preferred MFA path.
                $numberMatchOn = $numberMatch -in @('enabled', 'enforced (mandatory)', 'default')
                $fatiguePassed = $numberMatchOn -and ($appInfo -eq 'enabled')
                $settingParams = @{
                    Category         = 'Authentication Methods'
                    Setting          = 'Authenticator Fatigue Protection'
                    CurrentValue     = "Number matching: $numberMatch; App context: $appInfo"
                    RecommendedValue = 'Both enabled'
                    Status           = $(if ($fatiguePassed) { 'Pass' } else { 'Fail' })
                    CheckId          = 'ENTRA-AUTHMETHOD-003'
                    Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Microsoft Authenticator > Configure > Require number matching = Enabled, Show application name = Enabled.'
                }
                Add-Setting @settingParams
            }
            else {
                $gapParams = @{
                    Source             = 'Microsoft Authenticator method configuration'
                    Reason             = 'featureSettings was not returned'
                    CheckId            = 'ENTRA-AUTHMETHOD-003'
                    Category           = 'Authentication Methods'
                    SettingName        = @{ 'ENTRA-AUTHMETHOD-003' = 'Authenticator Fatigue Protection' }
                    EvidenceSource     = '/v1.0/policies/authenticationMethodsPolicy'
                    PermissionRequired = 'Policy.Read.All'
                }
                Register-EvidenceGap @gapParams
            }
        }
        else {
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'Authenticator Fatigue Protection'
                CurrentValue     = 'Microsoft Authenticator not configured'
                RecommendedValue = 'Both enabled'
                Status           = 'Review'
                CheckId          = 'ENTRA-AUTHMETHOD-003'
                Remediation      = 'Enable Microsoft Authenticator and configure number matching + application context display.'
            }
            Add-Setting @settingParams
        }
    }
}
catch {
    Write-Warning "Could not check authenticator fatigue protection: $_"
}

# ------------------------------------------------------------------
# 20b. Authenticator on companion applications (CIS v7 5.2.3.10, #1150)
# featureSettings.companionAppAllowedState must be explicitly disabled;
# 'default' leaves the choice to Microsoft and does not count.
# ------------------------------------------------------------------
if ($sspr) {
    $companionAuthenticator = @($sspr['authenticationMethodConfigurations']) | Where-Object { $_ -and $_['id'] -eq 'MicrosoftAuthenticator' } | Select-Object -First 1
    $companionState = if ($companionAuthenticator -and $companionAuthenticator['featureSettings'] -and $companionAuthenticator['featureSettings']['companionAppAllowedState']) {
        [string]$companionAuthenticator['featureSettings']['companionAppAllowedState']['state']
    }
    else {
        $null
    }
    # companionAppAllowedState is only in the beta schema; v1.0 featureSettings has just
    # the app/location display toggles, so read the beta configuration (#1241).
    $companionError = $null
    if ($companionAuthenticator -and -not $companionState) {
        try {
            $betaAuthenticator = Invoke-MgGraphRequest -Method GET -Uri '/beta/policies/authenticationMethodsPolicy/authenticationMethodConfigurations/MicrosoftAuthenticator' -ErrorAction Stop
            if ($betaAuthenticator -and $betaAuthenticator['featureSettings'] -and $betaAuthenticator['featureSettings']['companionAppAllowedState']) {
                $companionState = [string]$betaAuthenticator['featureSettings']['companionAppAllowedState']['state']
            }
            else {
                $companionError = 'featureSettings.companionAppAllowedState was not returned'
            }
        }
        catch {
            $companionError = "$($_.Exception.Message)"
        }
    }
    if ($companionError) {
        # Unread setting: no conclusion, so Unknown rather than Fail (#1241)
        $gapParams = @{
            Source             = 'Microsoft Authenticator companion app setting'
            Reason             = $companionError
            CheckId            = @('ENTRA-AUTHMETHOD-009')
            Category           = 'Authentication Methods'
            SettingName        = @{ 'ENTRA-AUTHMETHOD-009' = 'Authenticator on Companion Apps Disabled' }
            EvidenceSource     = '/beta/policies/authenticationMethodsPolicy/authenticationMethodConfigurations/MicrosoftAuthenticator'
            PermissionRequired = 'Policy.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
    $settingParams = @{
        Category         = 'Authentication Methods'
        Setting          = 'Authenticator on Companion Apps Disabled'
        CurrentValue     = $(if ($companionState) { "companionAppAllowedState = $companionState" } elseif ($companionAuthenticator) { 'Companion app setting not returned' } else { 'Microsoft Authenticator not configured' })
        RecommendedValue = 'disabled'
        Status           = $(if ($companionState -eq 'disabled') { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-AUTHMETHOD-009'
        Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Microsoft Authenticator > Configure > Microsoft Authenticator on companion applications: Disabled.'
    }
    Add-Setting @settingParams
}
else {
    $gapParams = @{
        Source             = 'Authentication methods policy'
        Reason             = 'The authentication methods policy could not be read (see the registration campaign check)'
        CheckId            = @('ENTRA-AUTHMETHOD-009')
        Category           = 'Authentication Methods'
        SettingName        = @{ 'ENTRA-AUTHMETHOD-009' = 'Authenticator on Companion Apps Disabled' }
        EvidenceSource     = '/v1.0/policies/authenticationMethodsPolicy'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 21. System-Preferred MFA (CIS 5.2.3.6)
# ------------------------------------------------------------------
try {
    if ($sspr) {
        $systemPreferred = $sspr['systemCredentialPreferences']
        # System-preferred MFA is GA and enabled by default. Graph omits
        # systemCredentialPreferences (or returns state 'default') until it is explicitly
        # changed, so an absent property or a 'default' state means enabled, not
        # "not configured". Only an explicit 'disabled' should fail (community issue #999).
        $sysState = if ($systemPreferred) { $systemPreferred['state'] } else { 'default (enabled)' }
        $sysEnabled = $sysState -in @('enabled', 'default', 'default (enabled)')

        $settingParams = @{
            Category         = 'Authentication Methods'
            Setting          = 'System-Preferred MFA'
            CurrentValue     = "$sysState"
            RecommendedValue = 'enabled'
            Status           = $(if ($sysEnabled) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-AUTHMETHOD-004'
            Remediation      = 'Entra admin center > Entra ID > Authentication methods > Settings > System-preferred multifactor authentication > Enabled.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check system-preferred MFA: $_"
}

# ------------------------------------------------------------------
# 21b. Authentication methods policy migration, suspicious activity
#      reporting and Temporary Access Pass (#1121)
#      All read from the authenticationMethodsPolicy fetched in section 7.
# ------------------------------------------------------------------
try {
    if ($sspr) {
        # ENTRA-AUTHMETHOD-005 -- legacy MFA / SSPR policies migrated to the converged policy
        $migrationState = $sspr['policyMigrationState']
        $migrationStatus = switch ($migrationState) {
            'migrationComplete'   { 'Pass' }
            'preMigration'        { 'Fail' }
            'migrationInProgress' { 'Fail' }
            default               { 'Review' }
        }
        $settingParams = @{
            Category         = 'Authentication Methods'
            Setting          = 'Authentication Methods Policy Migration'
            CurrentValue     = $(if ($migrationState) { "$migrationState" } else { 'Not returned by Graph' })
            RecommendedValue = 'migrationComplete'
            Status           = $migrationStatus
            CheckId          = 'ENTRA-AUTHMETHOD-005'
            Remediation      = "Entra admin center > Entra ID > Authentication methods > Policies > Manage migration > Migration complete. Move any methods still enabled in the legacy MFA and SSPR policies into the Authentication methods policy first."
        }
        Add-Setting @settingParams

        # ENTRA-AUTHMETHOD-006 -- users can report unexpected MFA prompts
        $reportSettings = $sspr['reportSuspiciousActivitySettings']
        $reportState = if ($reportSettings) { $reportSettings['state'] } else { $null }
        $reportStatus = switch ($reportState) {
            'enabled'  { 'Pass' }
            'disabled' { 'Fail' }
            default    { 'Review' }
        }
        $settingParams = @{
            Category         = 'Authentication Methods'
            Setting          = 'Report Suspicious Activity'
            CurrentValue     = $(if ($reportState) { "$reportState" } else { 'Not returned by Graph' })
            RecommendedValue = 'enabled'
            Status           = $reportStatus
            CheckId          = 'ENTRA-AUTHMETHOD-006'
            Remediation      = "Entra admin center > Entra ID > Authentication methods > Settings > Report suspicious activity > State: Enabled. 'Microsoft managed' (default) leaves the choice to Microsoft; set it explicitly."
        }
        Add-Setting @settingParams

        # ENTRA-AUTHMETHOD-007 / -008 -- Temporary Access Pass enabled and single-use
        $tap = $sspr['authenticationMethodConfigurations'] | Where-Object { $_['id'] -eq 'TemporaryAccessPass' }
        $tapState = if ($tap) { $tap['state'] } else { 'not found' }
        $settingParams = @{
            Category         = 'Authentication Methods'
            Setting          = 'Temporary Access Pass Enabled'
            CurrentValue     = "$tapState"
            RecommendedValue = 'enabled'
            Status           = $(if ($tapState -eq 'enabled') { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-AUTHMETHOD-007'
            Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Temporary Access Pass > Enable, scoped to the users who need passwordless onboarding or recovery, with a short lifetime (1-8 hours).'
        }
        Add-Setting @settingParams

        if ($tapState -eq 'enabled') {
            $usableOnce = $tap['isUsableOnce']
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'Temporary Access Pass Single-Use'
                CurrentValue     = $(if ($null -eq $usableOnce) { 'Not returned by Graph' } else { "isUsableOnce: $usableOnce" })
                RecommendedValue = 'isUsableOnce: True'
                Status           = $(if ($usableOnce -eq $true) { 'Pass' } elseif ($usableOnce -eq $false) { 'Fail' } else { 'Review' })
                CheckId          = 'ENTRA-AUTHMETHOD-008'
                Remediation      = 'Entra admin center > Entra ID > Authentication methods > Policies > Temporary Access Pass > Configure > One-time: Yes, so each pass is consumed on first sign-in and cannot be replayed.'
            }
        }
        else {
            $settingParams = @{
                Category         = 'Authentication Methods'
                Setting          = 'Temporary Access Pass Single-Use'
                CurrentValue     = 'Temporary Access Pass is not enabled'
                RecommendedValue = 'isUsableOnce: True'
                Status           = 'Info'
                CheckId          = 'ENTRA-AUTHMETHOD-008'
                Remediation      = 'When you enable Temporary Access Pass, set One-time: Yes.'
            }
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check authentication methods policy settings: $_"
}

# ------------------------------------------------------------------
# 21c. SSPR for administrators (#1121)
#      authorizationPolicy.allowedToUseSSPR governs the separate
#      administrator SSPR policy, which is on by default.
# ------------------------------------------------------------------
try {
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/authorizationPolicy'
        ErrorAction = 'Stop'
    }
    $authzForSspr = Invoke-SafeGraphRequest @graphParams
    $adminSspr = $authzForSspr['allowedToUseSSPR']
    $settingParams = @{
        Category         = 'SSPR'
        Setting          = 'SSPR for Administrator Accounts'
        CurrentValue     = $(if ($null -eq $adminSspr) { 'Not returned by Graph' } else { "allowedToUseSSPR: $adminSspr" })
        RecommendedValue = 'allowedToUseSSPR: False'
        Status           = $(if ($adminSspr -eq $false) { 'Pass' } elseif ($adminSspr -eq $true) { 'Fail' } else { 'Review' })
        CheckId          = 'ENTRA-SSPR-002'
        Remediation      = 'Turn off self-service password reset for administrators so admin password resets go through a governed process: Update-MgPolicyAuthorizationPolicy -AllowedToUseSspr:$false (Microsoft Graph PowerShell). Confirm break-glass accounts have another recovery path first.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check SSPR for administrators: $_"
}

# ------------------------------------------------------------------
# 27. Password Protection On-Premises (CIS 5.2.3.3)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking password protection on-premises setting..."

    # Check if tenant uses directory sync (hybrid) -- on-prem check is irrelevant for cloud-only
    # $orgSettings is read by Get-EntraSecurityConfig.ps1 before any check runs (#1437).
    $isCloudOnly = $true
    if ($orgSettings -and $orgSettings['onPremisesSyncEnabled'] -eq $true) {
        $isCloudOnly = $false
    }
    elseif (-not $orgSettings) {
        $isCloudOnly = $null  # Org data not available -- fall through to normal check
    }

    if ($isCloudOnly -eq $true) {
        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Password Protection On-Premises'
            CurrentValue     = 'Not applicable (cloud-only tenant)'
            RecommendedValue = 'True (if hybrid)'
            Status           = 'NotApplicable'
            CheckId          = 'ENTRA-PASSWORD-005'
            Remediation      = 'Not applicable for cloud-only tenants. If you configure hybrid identity in the future, enable on-premises password protection.'
        }
        Add-Setting @settingParams
    }
    # Reuse $pwSettings from section 8 if available
    elseif ($pwSettings) {
        $onPremEntry = if ($pwSettings['values']) { $pwSettings['values'] | Where-Object { $_['name'] -eq 'EnableBannedPasswordCheckOnPremises' } } else { $null }
        $onPremEnabled = if ($onPremEntry) { $onPremEntry['value'] } else { $null }
        $settingParams = @{
            Category         = 'Password Management'
            Setting          = 'Password Protection On-Premises'
            CurrentValue     = "$onPremEnabled"
            RecommendedValue = 'True'
            Status           = $(if ($onPremEnabled -eq 'True') { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-PASSWORD-005'
            Remediation      = 'Entra admin center > Entra ID > Authentication methods > Password protection > Enable password protection on Windows Server Active Directory > Yes.'
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'Password protection settings'
            Reason             = 'the Password Rule Settings directory setting was not returned'
            CheckId            = 'ENTRA-PASSWORD-005'
            Category           = 'Password Management'
            SettingName        = @{ 'ENTRA-PASSWORD-005' = 'Password Protection On-Premises' }
            PermissionRequired = 'Directory.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check password protection on-premises: $_"
}

# ------------------------------------------------------------------
# 33. Password Hash Sync (CIS 5.1.8.1)
#
# onPremisesLastPasswordSyncDateTime is documented only for the beta organization
# resource. v1.0 leaves it out, so every synced tenant got a Warning (#1446).
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking password hash sync for hybrid deployments..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/beta/organization'
        ErrorAction = 'Stop'
    }
    $orgInfo = Invoke-SafeGraphRequest -ExpectCollection @graphParams

    $orgValue = @(if ($orgInfo -and $orgInfo['value']) { @($orgInfo['value']) } else { @() })
    $org = if ($orgValue.Count -gt 0) { $orgValue[0] } else { $null }

    if ($null -eq $org) {
        $gapParams = @{
            Source             = 'Organization details'
            Reason             = 'organization data could not be read'
            CheckId            = 'ENTRA-HYBRID-001'
            Category           = 'Hybrid Identity'
            SettingName        = @{ 'ENTRA-HYBRID-001' = 'Password Hash Sync' }
            EvidenceSource     = '/beta/organization'
            PermissionRequired = 'Organization.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
    else {
        $onPremSync = $org['onPremisesSyncEnabled']

        if ($null -eq $onPremSync -or $onPremSync -eq $false) {
            # Cloud-only tenant, PHS not applicable
            $settingParams = @{
                Category         = 'Hybrid Identity'
                Setting          = 'Password Hash Sync'
                CurrentValue     = 'Cloud-only tenant (no directory sync)'
                RecommendedValue = 'Enabled (if hybrid)'
                Status           = 'Info'
                CheckId          = 'ENTRA-HYBRID-001'
                Remediation      = 'Not applicable for cloud-only tenants. If you configure hybrid identity in the future, enable Password Hash Sync in Microsoft Entra Connect or Microsoft Entra Cloud Sync.'
            }
            Add-Setting @settingParams
        }
        else {
            # Hybrid tenant, check PHS via on-premises sync status
            $phsEnabled = $org['onPremisesLastPasswordSyncDateTime']
            if ($phsEnabled) {
                $settingParams = @{
                    Category         = 'Hybrid Identity'
                    Setting          = 'Password Hash Sync'
                    CurrentValue     = "Enabled (last sync: $phsEnabled)"
                    RecommendedValue = 'Enabled'
                    Status           = 'Pass'
                    CheckId          = 'ENTRA-HYBRID-001'
                    Remediation      = 'Password Hash Sync is enabled. Verify it remains active in Microsoft Entra Connect or Microsoft Entra Cloud Sync.'
                }
                Add-Setting @settingParams
            }
            else {
                # No PHS timestamp found — directory sync is active but password hashes may not be
                # syncing. This is Warning (not Fail) because: Cloud Sync may not populate this field,
                # or PHS was recently enabled and no passwords have changed since.
                $settingParams = @{
                    Category         = 'Hybrid Identity'
                    Setting          = 'Password Hash Sync'
                    CurrentValue     = 'Directory sync active - no PHS timestamp found; verify in Microsoft Entra Connect or Entra Cloud Sync'
                    RecommendedValue = 'Enabled'
                    Status           = 'Warning'
                    CheckId          = 'ENTRA-HYBRID-001'
                    Remediation      = 'Verify Password Hash Sync is enabled in Microsoft Entra Connect (Optional Features) or Microsoft Entra Cloud Sync. PHS provides leaked credential detection and backup authentication.'
                }
                Add-Setting @settingParams
            }
        }
    }
}
catch {
    Write-Warning "Could not check password hash sync: $_"
}
