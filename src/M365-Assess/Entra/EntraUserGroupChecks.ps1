# -------------------------------------------------------------------
# Entra ID -- User, Group, App & Organization Checks
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting,
#   $context, $authPolicy, $orgSettings
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


# ------------------------------------------------------------------
# 3-5. Authorization Policy (user consent, app registration, groups)
# ------------------------------------------------------------------
if ($authPolicy) {
    # 3. User Consent for Applications
    try {
        # ManagePermissionGrantsForOwnedResource entries are about teams and chats that a user owns.
        # Graph still returns them when users cannot consent to apps.
        $consentPolicy = @($authPolicy['defaultUserRolePermissions']['permissionGrantPoliciesAssigned'] | Where-Object { $_ -and $_ -notlike 'ManagePermissionGrantsForOwnedResource.*' })

        $consentValue = if ($consentPolicy -contains 'ManagePermissionGrantsForSelf.microsoft-user-default-legacy') {
            'Allow user consent (legacy)'
        }
        elseif ($consentPolicy -contains 'ManagePermissionGrantsForSelf.microsoft-user-default-low') {
            'Allow user consent for low-impact apps'
        }
        elseif ($consentPolicy.Count -eq 0) {
            'Do not allow user consent'
        }
        else {
            ($consentPolicy -join '; ')
        }

        $consentStatus = if ($consentPolicy.Count -eq 0) { 'Pass' } else { 'Fail' }

        $settingParams = @{
            Category         = 'Application Consent'
            Setting          = 'User Consent for Applications'
            CurrentValue     = $consentValue
            RecommendedValue = 'Do not allow user consent'
            Status           = $consentStatus
            CheckId          = 'ENTRA-CONSENT-001'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -DefaultUserRolePermissions @{PermissionGrantPoliciesAssigned = @()}. Entra admin center > Entra ID > Enterprise apps > Consent and permissions.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check user consent policy: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-CONSENT-001'
            Category         = 'Application Consent'
            Setting          = 'User Consent for Applications'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'Do not allow user consent'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }

    # 4. Users Can Register Applications
    try {
        $canRegister = $authPolicy['defaultUserRolePermissions']['allowedToCreateApps']

        $settingParams = @{
            Category         = 'Application Consent'
            Setting          = 'Users Can Register Applications'
            CurrentValue     = "$canRegister"
            RecommendedValue = 'False'
            Status           = $(if (-not $canRegister) { 'Pass' } else { 'Fail' })
            RequiredValue    = @{ 'allowedToCreateApps' = $canRegister }
            CheckId          = 'ENTRA-APPREG-001'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -DefaultUserRolePermissions @{AllowedToCreateApps = $false}. Entra admin center > Entra ID > Users > User settings.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check app registration policy: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-APPREG-001'
            Category         = 'Application Consent'
            Setting          = 'Users Can Register Applications'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'False'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }

    # 5. Users Can Create Security Groups
    try {
        $canCreateGroups = $authPolicy['defaultUserRolePermissions']['allowedToCreateSecurityGroups']
        $settingParams = @{
            Category         = 'Directory Settings'
            Setting          = 'Users Can Create Security Groups'
            CurrentValue     = "$canCreateGroups"
            RecommendedValue = 'False'
            Status           = $(if (-not $canCreateGroups) { 'Pass' } else { 'Fail' })
            RequiredValue    = @{ 'allowedToCreateSecurityGroups' = $canCreateGroups }
            CheckId          = 'ENTRA-GROUP-001'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -DefaultUserRolePermissions @{AllowedToCreateSecurityGroups = $false}. Entra admin center > Entra ID > Groups > General.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check group creation policy: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-GROUP-001'
            Category         = 'Directory Settings'
            Setting          = 'Users Can Create Security Groups'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'False'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }

    # 5b. Restrict Non-Admin Tenant Creation (CIS 5.1.2.3)
    try {
        $canCreateTenants = $authPolicy['defaultUserRolePermissions']['allowedToCreateTenants']
        $settingParams = @{
            Category         = 'Directory Settings'
            Setting          = 'Non-Admin Tenant Creation Restricted'
            CurrentValue     = "$canCreateTenants"
            RecommendedValue = 'False'
            Status           = $(if (-not $canCreateTenants) { 'Pass' } else { 'Warning' })
            RequiredValue    = @{ 'allowedToCreateTenants' = $canCreateTenants }
            CheckId          = 'ENTRA-TENANT-001'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -DefaultUserRolePermissions @{AllowedToCreateTenants = $false}. Entra admin center > Entra ID > Users > User settings.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check tenant creation policy: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-TENANT-001'
            Category         = 'Directory Settings'
            Setting          = 'Non-Admin Tenant Creation Restricted'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'False'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }
}

# ------------------------------------------------------------------
# 6. Admin Consent Workflow
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking admin consent workflow..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/adminConsentRequestPolicy'
        ErrorAction = 'Stop'
    }
    $adminConsentSettings = Invoke-SafeGraphRequest @graphParams
    $isAdminConsentEnabled = $adminConsentSettings['isEnabled']

    $settingParams = @{
        Category         = 'Application Consent'
        Setting          = 'Admin Consent Workflow Enabled'
        CurrentValue     = "$isAdminConsentEnabled"
        RecommendedValue = 'True'
        Status           = $(if ($isAdminConsentEnabled) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-CONSENT-002'
        Remediation      = 'Run: Update-MgPolicyAdminConsentRequestPolicy -IsEnabled $true. Entra admin center > Entra ID > Enterprise apps > Consent and permissions > Admin consent settings.'
    }
    Add-Setting @settingParams

    # ENTRA-CONSENT-005 / -006 (#1122): a workflow only works if someone reviews
    # the requests and hears about them. Informational while the workflow is off,
    # because ENTRA-CONSENT-002 already reports that.
    $consentReviewers = @($adminConsentSettings['reviewers'] | Where-Object { $_ })
    $notifyReviewers = $adminConsentSettings['notifyReviewers']
    if ($isAdminConsentEnabled) {
        $reviewerParams = @{
            Category         = 'Application Consent'
            Setting          = 'Admin Consent Request Reviewers'
            CurrentValue     = "$($consentReviewers.Count) reviewer scope(s) configured"
            RecommendedValue = 'At least one designated reviewer'
            Status           = $(if ($consentReviewers.Count -gt 0) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-CONSENT-005'
            Remediation      = 'Entra admin center > Entra ID > Enterprise apps > Consent and permissions > Admin consent settings > Reviewers: add the users, groups or roles (for example Cloud Application Administrator) who review requests.'
        }
        $notifyParams = @{
            Category         = 'Application Consent'
            Setting          = 'Admin Consent Request Reviewer Notifications'
            CurrentValue     = "notifyReviewers: $notifyReviewers"
            RecommendedValue = 'notifyReviewers: True'
            Status           = $(if ($notifyReviewers -eq $true) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-CONSENT-006'
            Remediation      = 'Entra admin center > Entra ID > Enterprise apps > Consent and permissions > Admin consent settings > Selected users will receive email notifications for requests: Yes.'
        }
    }
    else {
        $reviewerParams = @{
            Category         = 'Application Consent'
            Setting          = 'Admin Consent Request Reviewers'
            CurrentValue     = 'Admin consent workflow is not enabled'
            RecommendedValue = 'At least one designated reviewer'
            Status           = 'Info'
            CheckId          = 'ENTRA-CONSENT-005'
            Remediation      = 'Enable the admin consent workflow (ENTRA-CONSENT-002), then add reviewers.'
        }
        $notifyParams = @{
            Category         = 'Application Consent'
            Setting          = 'Admin Consent Request Reviewer Notifications'
            CurrentValue     = 'Admin consent workflow is not enabled'
            RecommendedValue = 'notifyReviewers: True'
            Status           = 'Info'
            CheckId          = 'ENTRA-CONSENT-006'
            Remediation      = 'Enable the admin consent workflow (ENTRA-CONSENT-002), then turn on reviewer notifications.'
        }
    }
    Add-Setting @reviewerParams
    Add-Setting @notifyParams
}
catch {
    Write-Warning "Could not check admin consent workflow: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-CONSENT-002'
        Category         = 'Application Consent'
        Setting          = 'Admin Consent Workflow Enabled'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'True'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 9b. ENTRA-CONSENT-003: User consent restricted to verified publishers
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking verified publisher consent restriction..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/authorizationPolicy'
        ErrorAction = 'Stop'
    }
    $authzPolicy = Invoke-SafeGraphRequest @graphParams
    $consentSettings = $authzPolicy['defaultUserRolePermissions']
    $consentAllowed = $consentSettings['permissionGrantPoliciesAssigned']

    # CISA SCuBA MS.AAD.5.2v1: consent should require verified publisher
    # Graph puts the scope in front: ManagePermissionGrantsForSelf.microsoft-user-default-low (#1437).
    # ManagePermissionGrantsForOwnedResource entries are about teams and chats that a user owns.
    $consentAllowed = @($consentAllowed | Where-Object { $_ -and $_ -notlike 'ManagePermissionGrantsForOwnedResource.*' })
    $requiresVerified = $consentAllowed.Count -gt 0 -and -not @($consentAllowed | Where-Object { $_ -notmatch '(^|\.)microsoft-user-default-low$' }).Count

    $settingParams = @{
        Category         = 'Application Consent'
        Setting          = 'User Consent Requires Verified Publisher'
        CurrentValue     = $(if ($requiresVerified) { 'Restricted to verified publishers' } elseif (-not $consentAllowed -or $consentAllowed.Count -eq 0) { 'User consent fully blocked' } else { "Consent policies: $($consentAllowed -join ', ')" })
        RecommendedValue = 'User consent restricted to verified publishers or fully blocked'
        Status           = $(if ($requiresVerified -or -not $consentAllowed -or $consentAllowed.Count -eq 0) { 'Pass' } else { 'Warning' })
        CheckId          = 'ENTRA-CONSENT-003'
        Remediation      = 'Entra admin center > Entra ID > Enterprise apps > Consent and permissions > User consent settings > Allow consent only from verified publishers or block user consent entirely.'
    }
    Add-Setting @settingParams

    # ENTRA-APPS-003 (#1122): legacy MSOnline / Azure AD PowerShell blocked
    $blockMsol = $authzPolicy['blockMsolPowerShell']
    $settingParams = @{
        Category         = 'Application Consent'
        Setting          = 'Legacy MSOnline PowerShell Blocked'
        CurrentValue     = $(if ($null -eq $blockMsol) { 'Not returned by Graph' } else { "blockMsolPowerShell: $blockMsol" })
        RecommendedValue = 'blockMsolPowerShell: True'
        Status           = $(if ($blockMsol -eq $true) { 'Pass' } elseif ($blockMsol -eq $false) { 'Fail' } else { 'Review' })
        CheckId          = 'ENTRA-APPS-003'
        Remediation      = 'Migrate remaining scripts to the Microsoft Graph PowerShell SDK, then run: Update-MgPolicyAuthorizationPolicy -BlockMsolPowerShell:$true.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check verified publisher consent restriction: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-CONSENT-003'
        Category         = 'Application Consent'
        Setting          = 'User Consent Requires Verified Publisher'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'User consent restricted to verified publishers or fully blocked'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 9c. ENTRA-CONSENT-004: Tenant-wide admin consent grants to third-party apps
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking tenant-wide admin consent grants..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/oauth2PermissionGrants?`$filter=consentType eq 'AllPrincipals'&`$top=999"
        ErrorAction = 'Stop'
    }
    $allPrincipalGrants = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    $tenantWideGrants = @(if ($allPrincipalGrants -and $allPrincipalGrants['value']) { @($allPrincipalGrants['value']) } else { @() })

    $settingParams = @{
        Category         = 'Application Consent'
        Setting          = 'Tenant-Wide Admin Consent Grants'
        CurrentValue     = $(if ($tenantWideGrants.Count -eq 0) { 'No tenant-wide admin consent grants' } else { "$($tenantWideGrants.Count) tenant-wide consent grant(s)" })
        RecommendedValue = 'Review and minimize tenant-wide admin consent grants'
        Status           = $(if ($tenantWideGrants.Count -le 5) { 'Pass' } elseif ($tenantWideGrants.Count -le 15) { 'Info' } else { 'Warning' })
        CheckId          = 'ENTRA-CONSENT-004'
        Remediation      = 'Review tenant-wide admin consent grants. These grants apply to all users in the tenant. Remove overly broad grants that are no longer needed. Entra admin center > Entra ID > Enterprise apps > filter by Admin consent.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check tenant-wide consent grants: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-CONSENT-004'
        Category         = 'Application Consent'
        Setting          = 'Tenant-Wide Admin Consent Grants'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'Review and minimize tenant-wide admin consent grants'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 10. External Collaboration Settings (reuses $authPolicy from section 3-5)
# ------------------------------------------------------------------
if ($authPolicy) {
    try {
        $guestInviteSettings = $authPolicy['allowInvitesFrom']
        $guestAccessRestriction = $authPolicy['guestUserRoleId']

        $inviteDisplay = switch ($guestInviteSettings) {
            'none' { 'No one can invite' }
            'adminsAndGuestInviters' { 'Admins and guest inviters only' }
            'adminsGuestInvitersAndAllMembers' { 'All members can invite' }
            'everyone' { 'Everyone including guests' }
            default { if ($guestInviteSettings) { "Unrecognized value: $guestInviteSettings" } else { 'Not returned by Graph' } }
        }

        $inviteStatus = switch ($guestInviteSettings) {
            'none' { 'Pass' }
            'adminsAndGuestInviters' { 'Pass' }
            'adminsGuestInvitersAndAllMembers' { 'Warning' }
            'everyone' { 'Fail' }
            default { 'Unknown' }
        }

        $settingParams = @{
            Category         = 'External Collaboration'
            Setting          = 'Guest Invitation Policy'
            CurrentValue     = $inviteDisplay
            RecommendedValue = 'Admins and guest inviters only'
            Status           = $inviteStatus
            CheckId          = 'ENTRA-GUEST-002'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -AllowInvitesFrom ''adminsAndGuestInviters''. Entra admin center > Entra ID > External Identities > External collaboration settings.'
        }
        Add-Setting @settingParams

        # Guest user role
        $roleDisplay = switch ($guestAccessRestriction) {
            'a0b1b346-4d3e-4e8b-98f8-753987be4970' { 'Same as member users' }
            '10dae51f-b6af-4016-8d66-8c2a99b929b3' { 'Limited access (default)' }
            '2af84b1e-32c8-42b7-82bc-daa82404023b' { 'Restricted access' }
            default { $guestAccessRestriction }
        }

        $settingParams = @{
            Category         = 'External Collaboration'
            Setting          = 'Guest User Access Restriction'
            CurrentValue     = $roleDisplay
            RecommendedValue = 'Restricted access'
            Status           = $(if ($guestAccessRestriction -eq '2af84b1e-32c8-42b7-82bc-daa82404023b') { 'Pass' } else { 'Warning' })
            CheckId          = 'ENTRA-GUEST-001'
            Remediation      = 'Run: Update-MgPolicyAuthorizationPolicy -GuestUserRoleId ''2af84b1e-32c8-42b7-82bc-daa82404023b''. Entra admin center > Entra ID > External Identities > External collaboration settings.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check external collaboration: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-GUEST-002'
            Category         = 'External Collaboration'
            Setting          = 'Guest Invitation Policy'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'Admins and guest inviters only'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
        $settingParams = @{
            CheckId          = 'ENTRA-GUEST-001'
            Category         = 'External Collaboration'
            Setting          = 'Guest User Access Restriction'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'Restricted access'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }
}

# ------------------------------------------------------------------
# 12. Guest User Summary
# ------------------------------------------------------------------
try {
    Write-Verbose "Counting guest users..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/users/`$count?`$filter=userType eq 'Guest'"
        Headers     = @{ 'ConsistencyLevel' = 'eventual' }
        ErrorAction = 'Stop'
    }
    $guestCount = Invoke-SafeGraphRequest @graphParams
    $settingParams = @{
        Category         = 'External Collaboration'
        Setting          = 'Guest User Count'
        CurrentValue     = "$guestCount"
        RecommendedValue = 'Review periodically'
        Status           = 'Info'
        CheckId          = 'ENTRA-GUEST-003'
        Remediation      = 'Informational — review and remove stale guest accounts periodically. Entra admin center > Entra ID > Users > All users > filter by User type: Guest.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not count guest users: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-GUEST-003'
        Category         = 'External Collaboration'
        Setting          = 'Guest User Count'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'Review periodically'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 13b. ENTRA-SESSION-001: 'Stay signed in?' prompt hidden (CIS 5.1.2.5, #1122)
#      Company branding: loginPageTextVisibilitySettings.hideKeepMeSignedIn.
#      A tenant with no custom branding returns 404 and shows the prompt.
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking 'Stay signed in?' prompt visibility..."
    $brandingTenantId = $context.TenantId
    $hideKmsi = $null
    $brandingNote = $null
    try {
        $graphParams = @{
            Method      = 'GET'
            Uri         = "/v1.0/organization/$brandingTenantId/branding"
            ErrorAction = 'Stop'
            NotFoundOk  = $true
        }
        $branding = Invoke-SafeGraphRequest @graphParams
        $visibility = $branding['loginPageTextVisibilitySettings']
        $hideKmsi = if ($visibility) { $visibility['hideKeepMeSignedIn'] } else { $null }
    }
    catch {
        if ("$_" -match '404|NotFound|ResourceNotFound') {
            $hideKmsi = $false
            $brandingNote = ' (no custom company branding; default sign-in page)'
        }
        else {
            throw
        }
    }
    $settingParams = @{
        Category         = 'Session Management'
        Setting          = "Hide 'Stay Signed In' Prompt"
        CurrentValue     = $(if ($null -eq $hideKmsi) { 'Not returned by Graph' } else { "hideKeepMeSignedIn: $hideKmsi$brandingNote" })
        RecommendedValue = 'hideKeepMeSignedIn: True'
        Status           = $(if ($hideKmsi -eq $true) { 'Pass' } elseif ($hideKmsi -eq $false) { 'Fail' } else { 'Review' })
        CheckId          = 'ENTRA-SESSION-001'
        Remediation      = "Entra admin center > Entra ID > Users > User settings > Show keep user signed in: No. Use Conditional Access sign-in frequency to control session length instead."
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check 'Stay signed in?' prompt visibility: $_"
    # The export backfills an Unknown row naming the source (#1048, #1049).
    $gapParams = @{
        Source             = 'Company branding'
        Reason             = "$_"
        CheckId            = @('ENTRA-SESSION-001')
        Category           = 'Session Management'
        SettingName        = @{ 'ENTRA-SESSION-001' = "Hide 'Stay Signed In' Prompt" }
        EvidenceSource     = '/v1.0/organization/{id}/branding'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 14. LinkedIn Account Connections (CIS 5.1.2.6)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking LinkedIn account connections..."
    # Get-EntraSecurityConfig.ps1 reads $orgSettings before the checks run. Read it again only if that failed.
    if (-not $orgSettings) {
        $graphParams = @{
            Method      = 'GET'
            Uri         = "/beta/organization/$($context.TenantId)"
            ErrorAction = 'Stop'
        }
        $orgSettings = Invoke-SafeGraphRequest @graphParams
    }

    # Microsoft Graph has no public read API for this toggle: the organization
    # resource does not carry linkedInConfiguration, and the Entra portal reads it
    # from an internal endpoint. Read it if Graph ever returns it; otherwise this is
    # a manual check with the portal path, not a collection failure.
    $linkedInConfig = if ($orgSettings) { $orgSettings['linkedInConfiguration'] } else { $null }
    $linkedInDisabled = if ($linkedInConfig) { $linkedInConfig['isDisabled'] } else { $null }
    $linkedInRemediation = 'Entra admin center > Entra ID > Users > User settings > LinkedIn account connections > No. Prevents data leakage between LinkedIn and organizational directory.'

    $settingParams = if ($null -ne $linkedInDisabled) {
        @{
            Category         = 'Directory Settings'
            Setting          = 'LinkedIn Account Connections'
            CurrentValue     = $(if ($linkedInDisabled) { 'Disabled' } else { 'Enabled' })
            RecommendedValue = 'Disabled'
            Status           = $(if ($linkedInDisabled) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-LINKEDIN-001'
            Remediation      = $linkedInRemediation
        }
    }
    else {
        @{
            Category         = 'Directory Settings'
            Setting          = 'LinkedIn Account Connections'
            CurrentValue     = 'Not readable through Microsoft Graph; confirm in the Entra admin center'
            RecommendedValue = 'Disabled'
            Status           = 'Review'
            CheckId          = 'ENTRA-LINKEDIN-001'
            Remediation      = "Confirm the setting manually: $linkedInRemediation"
        }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check LinkedIn account connections: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-LINKEDIN-001'
        Category         = 'Directory Settings'
        Setting          = 'LinkedIn Account Connections'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'Disabled'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 15. Per-user MFA Disabled (CIS 5.1.2.1)
# ------------------------------------------------------------------
# Reads each enabled account's legacy per-user MFA state from
# /beta/users/{id}/authentication/requirements (perUserMfaState: disabled |
# enabled | enforced). Beta only, Policy.Read.All, app-only or delegated
# (Global Reader / Authentication Policy Administrator); available in every
# national cloud. There is no list endpoint, so the reads go 20 to a $batch.
if (-not (Get-Command -Name Invoke-GraphReadBatch -ErrorAction SilentlyContinue)) {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-GraphReadBatch.ps1')
}
$perUserMfaMaxUsers = 10000
$perUserMfaMaxListed = 2000
$perUserMfaParams = @{
    Category           = 'Authentication Methods'
    Setting            = 'Per-user MFA (Legacy)'
    RecommendedValue   = 'All per-user MFA disabled (use CA policies)'
    CheckId            = 'ENTRA-PERUSER-001'
    Remediation        = 'Entra admin center > Entra ID > Users > Per-user MFA > set every listed user to Disabled, after confirming Conditional Access requires MFA for them. Use Conditional Access policies for MFA enforcement instead of per-user MFA.'
    EvidenceSource     = 'GET /beta/users/{id}/authentication/requirements'
    PermissionRequired = 'Policy.Read.All'
}
$perUserMfaGap = @{
    Source             = 'per-user MFA states'
    CheckId            = 'ENTRA-PERUSER-001'
    Category           = 'Authentication Methods'
    EvidenceSource     = 'GET /beta/users/{id}/authentication/requirements'
    PermissionRequired = 'Policy.Read.All (delegated: Global Reader or Authentication Policy Administrator)'
    SettingName        = @{ 'ENTRA-PERUSER-001' = 'Per-user MFA (Legacy)' }
}
try {
    Write-Verbose "Checking per-user MFA state..."
    $graphParams = @{
        Method           = 'GET'
        Uri              = '/v1.0/users?$filter=accountEnabled eq true&$select=id,userPrincipalName&$top=999'
        ExpectCollection = $true
        ErrorAction      = 'Stop'
    }
    # In a fixed order, so the same accounts give the same value in the next run (#1406).
    $perUserMfaUsers = @((Invoke-SafeGraphRequest @graphParams)['value'] | Where-Object { $_ -and $_['id'] } | Sort-Object { [string]$_['userPrincipalName'] })
    $perUserMfaChecked = @($perUserMfaUsers | Select-Object -First $perUserMfaMaxUsers)
    $perUserMfaRequests = @($perUserMfaChecked | ForEach-Object {
        @{ id = [string]$_['id']; url = "/users/$($_['id'])/authentication/requirements" }
    })
    if ($perUserMfaRequests.Count -gt 0) {
        # Probe one account first so a missing permission or role fails once,
        # not once per account across hundreds of batches.
        $perUserMfaProbe = @{ Method = 'GET'; Uri = "/beta$($perUserMfaRequests[0].url)"; ErrorAction = 'Stop' }
        Invoke-SafeGraphRequest @perUserMfaProbe | Out-Null
    }
    $perUserMfaResponses = if ($perUserMfaRequests.Count -gt 0) {
        Invoke-GraphReadBatch -Requests $perUserMfaRequests -ApiVersion beta
    } else { @{} }

    $perUserMfaOn = [System.Collections.Generic.List[string]]::new()
    $perUserMfaAccounts = [System.Collections.Generic.List[object]]::new()
    $perUserMfaUnread = 0
    $perUserMfaErrors = @{}
    foreach ($perUserMfaUser in $perUserMfaChecked) {
        $perUserMfaResponse = $perUserMfaResponses[[string]$perUserMfaUser['id']]
        $perUserMfaCode = if ($perUserMfaResponse) { [int]$perUserMfaResponse.status } else { 0 }
        if ($perUserMfaCode -eq 404) { continue }   # removed since the list was read
        $perUserMfaState = if ($perUserMfaCode -ge 200 -and $perUserMfaCode -lt 300 -and $perUserMfaResponse.body) { [string]$perUserMfaResponse.body.perUserMfaState } else { '' }
        switch ($perUserMfaState) {
            'disabled' { }
            { $_ -in 'enabled', 'enforced' } {
                $perUserMfaOn.Add("$($perUserMfaUser['userPrincipalName']) ($perUserMfaState)")
                $perUserMfaAccounts.Add([ordered]@{ upn = [string]$perUserMfaUser['userPrincipalName']; state = $perUserMfaState })
            }
            default {
                $perUserMfaUnread++
                $perUserMfaKey = if ($perUserMfaCode -ge 200 -and $perUserMfaCode -lt 300) { 'unrecognized state' } else { "HTTP $perUserMfaCode" }
                $perUserMfaErrors[$perUserMfaKey] = 1 + [int]$perUserMfaErrors[$perUserMfaKey]
            }
        }
    }

    $perUserMfaNotChecked = $perUserMfaUsers.Count - $perUserMfaChecked.Count
    if ($perUserMfaUnread -gt 0 -or $perUserMfaNotChecked -gt 0) {
        # A found violation stands; only a clean result needs every account read.
        $perUserMfaReasons = @()
        if ($perUserMfaUnread -gt 0) {
            $perUserMfaDetail = ($perUserMfaErrors.Keys | Sort-Object | ForEach-Object { "$_ x$($perUserMfaErrors[$_])" }) -join ', '
            $perUserMfaReasons += "$perUserMfaUnread of $($perUserMfaChecked.Count) accounts could not be read ($perUserMfaDetail)"
        }
        if ($perUserMfaNotChecked -gt 0) {
            $perUserMfaReasons += "only the first $perUserMfaMaxUsers of $($perUserMfaUsers.Count) enabled accounts were checked"
        }
        Register-EvidenceGap @perUserMfaGap -Reason ($perUserMfaReasons -join '; ') -Status 'Pass'
    }

    if ($perUserMfaOn.Count -gt 0) {
        $perUserMfaShown = @($perUserMfaOn | Select-Object -First 10) -join ', '
        $perUserMfaMore = if ($perUserMfaOn.Count -gt 10) { " and $($perUserMfaOn.Count - 10) more" } else { '' }
        $perUserMfaValue = "$($perUserMfaOn.Count) account(s) with per-user MFA enabled or enforced: $perUserMfaShown$perUserMfaMore"
        $perUserMfaStatus = 'Fail'
    }
    else {
        $perUserMfaValue = "Per-user MFA disabled for all $($perUserMfaChecked.Count - $perUserMfaUnread) enabled account(s) read"
        $perUserMfaStatus = 'Pass'
    }
    # The value names ten accounts; the evidence keeps every one, so a reader can
    # work out which accounts no MFA requirement covers. A JSON string survives
    # the collector CSV round trip intact.
    $perUserMfaEvidence = [ordered]@{
        checked  = $perUserMfaChecked.Count - $perUserMfaUnread
        unread   = $perUserMfaUnread + $perUserMfaNotChecked
        total    = $perUserMfaAccounts.Count
        shown    = [math]::Min($perUserMfaAccounts.Count, $perUserMfaMaxListed)
        accounts = @($perUserMfaAccounts | Select-Object -First $perUserMfaMaxListed)
    } | ConvertTo-Json -Depth 4 -Compress
    Add-Setting @perUserMfaParams -CurrentValue $perUserMfaValue -Status $perUserMfaStatus -Evidence $perUserMfaEvidence
}
catch {
    Write-Warning "Could not check per-user MFA: $_"
    # No row here: the export backfills Unknown from the registered gap.
    Register-EvidenceGap @perUserMfaGap -Reason "$_"
}

# ------------------------------------------------------------------
# 16. Third-party Integrated Apps Blocked (CIS 5.1.2.2)
# ------------------------------------------------------------------
if ($authPolicy) {
    try {
        Write-Verbose "Checking third-party integrated apps..."
        $allowedToCreateApps = $authPolicy['defaultUserRolePermissions']['allowedToCreateApps']
        # CIS 5.1.2.2 checks that third-party integrated apps are not allowed
        # This is closely related to ENTRA-APPREG-001 but specifically targets integrated apps
        $settingParams = @{
            Category         = 'Application Consent'
            Setting          = 'Third-party Integrated Apps Restricted'
            CurrentValue     = $(if (-not $allowedToCreateApps) { 'Restricted' } else { 'Allowed' })
            RecommendedValue = 'Restricted'
            Status           = $(if (-not $allowedToCreateApps) { 'Pass' } else { 'Fail' })
            RequiredValue    = @{ 'allowedToCreateApps' = $allowedToCreateApps }
            CheckId          = 'ENTRA-APPS-001'
            Remediation      = 'Entra admin center > Entra ID > Users > User settings > Users can register applications > No. Also review Entra ID > Enterprise apps > Consent and permissions > User consent settings.'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not check third-party app restrictions: $_"
        $settingParams = @{
            CheckId          = 'ENTRA-APPS-001'
            Category         = 'Application Consent'
            Setting          = 'Third-party Integrated Apps Restricted'
            CurrentValue     = "Error: $($_.Exception.Message)"
            RecommendedValue = 'Restricted'
            Status           = 'Skipped'
            Remediation      = 'Check Graph API permissions and retry.'
        }
        Add-Setting @settingParams
    }
}

# ------------------------------------------------------------------
# 17. Guest Invitation Domain Restrictions (CIS 5.1.6.1)
# ------------------------------------------------------------------
# Inviter roles and cross-tenant application access do not reveal the external
# collaboration domain allow/block list. Keep this manual until the collector
# reads that list from an authoritative source; even disabled invitations do
# not establish which domain restrictions are configured.
Write-Verbose "Guest invitation domain restrictions require manual review."
$invitesFrom = if ($authPolicy -and -not [string]::IsNullOrWhiteSpace($authPolicy['allowInvitesFrom'])) {
    $authPolicy['allowInvitesFrom']
} else { 'not collected' }
$settingParams = @{
    CheckId          = 'ENTRA-GUEST-004'
    Category         = 'External Collaboration'
    Setting          = 'Guest Invitation Domain Restrictions'
    CurrentValue     = "Domain allow/block list not collected (inviter policy: $invitesFrom)"
    RecommendedValue = 'Restricted to allowed domains only'
    Status           = 'Review'
    Remediation      = 'Entra admin center > Entra ID > External Identities > External collaboration settings > Collaboration restrictions. Manually verify Allow invitations only to the specified domains and record the approved Target domains as evidence.'
    Evidence         = $(if ($invitesFrom -eq 'not collected') { 'Inviter authorization context was not collected.' } else { "authorizationPolicy.allowInvitesFrom=$invitesFrom describes who can invite guests only." })
    EvidenceSource   = '/v1.0/policies/authorizationPolicy (inviter context only)'
    Limitations      = 'The invitation-domain allow/block list is not collected. Inviter roles and cross-tenant application access cannot establish domain restrictions.'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# 18. Dynamic Group for Guest Users (CIS 5.1.3.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking for dynamic guest group..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/groups?`$filter=groupTypes/any(g:g eq 'DynamicMembership')&`$select=displayName,membershipRule&`$top=999"
        ErrorAction = 'Stop'
    }
    $dynamicGroups = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    $dynamicGroupList = @(if ($dynamicGroups -and $dynamicGroups['value']) { @($dynamicGroups['value']) } else { @() })
    $guestGroups = @($dynamicGroupList | Where-Object {
        $_['membershipRule'] -and $_['membershipRule'] -match 'user\.userType\s+(-eq|-contains)\s+.?Guest'
    })

    if ($guestGroups.Count -gt 0) {
        $names = ($guestGroups | ForEach-Object { $_['displayName'] }) -join '; '
        $settingParams = @{
            Category         = 'External Collaboration'
            Setting          = 'Dynamic Group for Guest Users'
            CurrentValue     = "Yes ($($guestGroups.Count) group: $names)"
            RecommendedValue = 'At least 1 dynamic group for guests'
            Status           = 'Pass'
            CheckId          = 'ENTRA-GROUP-002'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'External Collaboration'
            Setting          = 'Dynamic Group for Guest Users'
            CurrentValue     = 'No dynamic guest group found'
            RecommendedValue = 'At least 1 dynamic group for guests'
            Status           = 'Fail'
            CheckId          = 'ENTRA-GROUP-002'
            Remediation      = 'Entra admin center > Entra ID > Groups > New group > Membership type = Dynamic User > Rule: (user.userType -eq "Guest"). This enables targeted policies for guest users.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check dynamic guest groups: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-GROUP-002'
        Category         = 'External Collaboration'
        Setting          = 'Dynamic Group for Guest Users'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'At least 1 dynamic group for guests'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 25. Public Groups Have Owners (CIS 1.2.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking public M365 groups for owner assignment..."
    # Fetch M365 groups and filter for Public visibility client-side.
    # Server-side $filter on 'visibility' requires Directory.Read.All and
    # can fail in tenants with restricted directory permissions.
    $graphParams = @{
        Method      = 'GET'
        Uri         = "/v1.0/groups?`$filter=groupTypes/any(g:g eq 'Unified')&`$select=displayName,id,visibility&`$top=999"
        ErrorAction = 'Stop'
    }
    $unifiedGroups = Invoke-SafeGraphRequest -ExpectCollection @graphParams

    $publicGroupList = if ($unifiedGroups -and $unifiedGroups['value']) {
        @($unifiedGroups['value'] | Where-Object { $_['visibility'] -eq 'Public' })
    } else { @() }
    $noOwnerGroups = @()
    foreach ($group in $publicGroupList) {
        $graphParams = @{
            Method      = 'GET'
            Uri         = "/v1.0/groups/$($group['id'])/owners?`$select=id"
            ErrorAction = 'SilentlyContinue'
        }
        $owners = Invoke-SafeGraphRequest -ExpectCollection @graphParams
        if (-not $owners['value'] -or $owners['value'].Count -eq 0) {
            $noOwnerGroups += $group['displayName']
        }
    }

    $noOwnerGroups = @($noOwnerGroups | Sort-Object)
    if ($noOwnerGroups.Count -eq 0) {
        $settingParams = @{
            Category         = 'Group Management'
            Setting          = 'Public Groups Have Owners'
            CurrentValue     = "$($publicGroupList.Count) public groups, all have owners"
            RecommendedValue = 'All public groups have assigned owners'
            Status           = 'Pass'
            CheckId          = 'ENTRA-GROUP-003'
            Remediation      = 'No action needed.'
        }
        Add-Setting @settingParams
    }
    else {
        $groupList = ($noOwnerGroups | Select-Object -First 5) -join ', '
        $suffix = if ($noOwnerGroups.Count -gt 5) { " (+$($noOwnerGroups.Count - 5) more)" } else { '' }
        $settingParams = @{
            Category         = 'Group Management'
            Setting          = 'Public Groups Have Owners'
            CurrentValue     = "$($noOwnerGroups.Count) groups without owners: $groupList$suffix"
            RecommendedValue = 'All public groups have assigned owners'
            Status           = 'Fail'
            CheckId          = 'ENTRA-GROUP-003'
            Remediation      = 'Assign owners to ownerless public M365 groups. Entra admin center > Entra ID > Groups > All groups > select group > Owners > Add owners.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check public group owners: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-GROUP-003'
        Category         = 'Group Management'
        Setting          = 'Public Groups Have Owners'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'All public groups have assigned owners'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 26. User Owned Apps Restricted (CIS 1.3.4)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking user consent for apps..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/authorizationPolicy'
        ErrorAction = 'Stop'
    }
    $consentPolicy = Invoke-SafeGraphRequest @graphParams

    $consentSetting = $consentPolicy['defaultUserRolePermissions']['permissionGrantPoliciesAssigned']
    $isRestricted = ($null -eq $consentSetting) -or ($consentSetting.Count -eq 0) -or
                    ($consentSetting -notcontains 'ManagePermissionGrantsForSelf.microsoft-user-default-legacy')

    $settingParams = @{
        Category         = 'Organization Settings'
        Setting          = 'Org-Level App Consent Restriction'
        CurrentValue     = $(if ($isRestricted) { 'Restricted' } else { "Allowed: $($consentSetting -join ', ')" })
        RecommendedValue = 'Do not allow user consent'
        Status           = $(if ($isRestricted) { 'Pass' } else { 'Fail' })
        CheckId          = 'ENTRA-ORGSETTING-001'
        Remediation      = 'Entra admin center > Entra ID > Enterprise apps > Consent and permissions > User consent settings > Do not allow user consent.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check user app consent: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-ORGSETTING-001'
        Category         = 'Organization Settings'
        Setting          = 'Org-Level App Consent Restriction'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'Do not allow user consent'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# 28. Third-party storage in Microsoft 365 on the web (CIS 1.3.7)
#     The admin center toggle disables the first-party service principal
#     "Microsoft 365 third party storage" (appId below). Turning third-party
#     storage off sets accountEnabled = false; with no service principal the
#     setting has never been changed, so the default (allowed) applies.
#     Forms phishing protection (CIS 1.3.5) is FORMS-CONFIG-004 in the Forms
#     collector, and shared Bookings (CIS 1.3.9, ENTRA-ORGSETTING-004) is read
#     from Exchange Online by the Exchange collector.
# ------------------------------------------------------------------
$thirdPartyStorageAppId = 'c1f33bc0-bdb4-4248-ba9b-096807ddb43e'
try {
    Write-Verbose "Checking third-party storage service principal..."
    $graphParams = @{
        Method        = 'GET'
        Uri           = "/v1.0/servicePrincipals?`$filter=appId eq '$thirdPartyStorageAppId'&`$select=id,appId,displayName,accountEnabled"
        FirstPageOnly = $true
        ErrorAction   = 'Stop'
    }
    $storageResponse = Invoke-SafeGraphRequest @graphParams
    $storageSp = @(if ($storageResponse -and $storageResponse['value']) { @($storageResponse['value']) }) | Select-Object -First 1

    if ($null -eq $storageSp) {
        $storageValue = 'Allowed (service principal not present, so the default applies)'
        $storageStatus = 'Fail'
        $storageEnabled = $null
    }
    elseif ($storageSp['accountEnabled'] -eq $false) {
        $storageValue = 'Restricted (service principal disabled)'
        $storageStatus = 'Pass'
        $storageEnabled = $false
    }
    else {
        $storageValue = 'Allowed (service principal enabled)'
        $storageStatus = 'Fail'
        $storageEnabled = $storageSp['accountEnabled']
    }

    $settingParams = @{
        Category           = 'Organization Settings'
        Setting            = 'Third-Party Storage in M365 Web Apps'
        CurrentValue       = $storageValue
        RecommendedValue   = 'Restricted (all third-party storage disabled)'
        Status             = $storageStatus
        CheckId            = 'ENTRA-ORGSETTING-003'
        Remediation        = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft 365 on the web > uncheck "Let users open files stored in third-party storage services in Microsoft 365 on the web".'
        # An absent service principal is a real answer (never changed, so allowed),
        # not a missing value; only a returned principal is read for accountEnabled.
        RequiredValue      = $(if ($null -eq $storageSp) { @{ 'servicePrincipal.present' = $false } } else { @{ 'servicePrincipal.accountEnabled' = $storageEnabled } })
        EvidenceSource     = "/v1.0/servicePrincipals (appId $thirdPartyStorageAppId)"
        PermissionRequired = 'Application.Read.All'
    }
    Add-Setting @settingParams
}
catch {
    $gapParams = @{
        Source             = 'Third-party storage service principal'
        Reason             = "$_"
        CheckId            = 'ENTRA-ORGSETTING-003'
        Category           = 'Organization Settings'
        SettingName        = @{ 'ENTRA-ORGSETTING-003' = 'Third-Party Storage in M365 Web Apps' }
        EvidenceSource     = '/v1.0/servicePrincipals'
        PermissionRequired = 'Application.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Disabled Member Account Count
# ------------------------------------------------------------------
try {
    Write-Verbose "Counting disabled member accounts..."
    $countHeaders  = @{ 'ConsistencyLevel' = 'eventual' }
    $totalCount    = [int](Invoke-SafeGraphRequest -Method GET `
        -Uri "/v1.0/users/`$count?`$filter=userType eq 'Member'" `
        -Headers $countHeaders -ErrorAction Stop)
    $disabledCount = [int](Invoke-SafeGraphRequest -Method GET `
        -Uri "/v1.0/users/`$count?`$filter=accountEnabled eq false and userType eq 'Member'" `
        -Headers $countHeaders -ErrorAction Stop)
    $pct = if ($totalCount -gt 0) { [math]::Round($disabledCount / $totalCount * 100, 1) } else { 0 }
    $settingParams = @{
        CheckId          = 'ENTRA-DISABLED-001'
        Category         = 'Directory Health'
        Setting          = 'Disabled Member Accounts'
        CurrentValue     = "$disabledCount disabled of $totalCount total members ($pct%)"
        RecommendedValue = 'Review periodically; remove accounts no longer needed'
        Status           = 'Info'
        Remediation      = 'Review disabled accounts and remove any that are no longer needed. Entra admin center > Entra ID > Users > All users > filter by Account status: Disabled.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not count disabled member accounts: $_"
    $settingParams = @{
        CheckId          = 'ENTRA-DISABLED-001'
        Category         = 'Directory Health'
        Setting          = 'Disabled Member Accounts'
        CurrentValue     = "Error: $($_.Exception.Message)"
        RecommendedValue = 'Review periodically; remove accounts no longer needed'
        Status           = 'Skipped'
        Remediation      = 'Check Graph API permissions (User.Read.All) and retry.'
    }
    Add-Setting @settingParams
}

# ------------------------------------------------------------------
# My Groups settings (CIS v7 5.1.3.2, 5.1.3.3, #1150)
#
# 'Restrict user ability to access groups features in My Groups' and
# 'Owners can manage group membership requests in My Groups' have no
# Microsoft Graph read API (the portal uses an internal endpoint), so both
# are manual checks with the portal path to confirm.
# ------------------------------------------------------------------
$myGroupsManualChecks = @(
    @{ CheckId = 'ENTRA-GROUP-007'; Setting = 'My Groups Access Restricted'
       Recommended = 'Restrict user ability to access groups features in My Groups = Yes'
       Path = 'Entra ID > Groups > General > Self Service Group Management > Restrict user ability to access groups features in My Groups: Yes' }
    @{ CheckId = 'ENTRA-GROUP-008'; Setting = 'Owners Cannot Manage Membership Requests in My Groups'
       Recommended = 'Owners can manage group membership requests in My Groups = No'
       Path = 'Entra ID > Groups > General > Self Service Group Management > Owners can manage group membership requests in My Groups: No' }
)
foreach ($myGroupsCheck in $myGroupsManualChecks) {
    $settingParams = @{
        Category         = 'Groups'
        Setting          = $myGroupsCheck.Setting
        CurrentValue     = 'Not auto-measurable via Microsoft Graph'
        RecommendedValue = $myGroupsCheck.Recommended
        Status           = 'Review'
        CheckId          = $myGroupsCheck.CheckId
        Remediation      = "Microsoft Entra admin center > $($myGroupsCheck.Path)."
    }
    Add-Setting @settingParams
}
