# -------------------------------------------------------------------
# Entra ID -- Conditional Access & Device Checks
# Extracted from Get-EntraSecurityConfig.ps1 (#256)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting, $context
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()

# Pagination/retry wrapper (#952) — dot-sourced here so the fragment resolves it
# in every load path (module import, parent collector, isolated test harness).
. (Join-Path -Path $PSScriptRoot -ChildPath '..\Common\Invoke-SafeGraphRequest.ps1')

# ------------------------------------------------------------------
# 11. Conditional Access Policy Count
# ------------------------------------------------------------------
try {
    Write-Verbose "Counting conditional access policies..."
    $caPolicies = Invoke-SafeGraphRequest -ExpectCollection -Uri '/v1.0/identity/conditionalAccess/policies'
    $policyList = @(if ($caPolicies -and $caPolicies['value']) { @($caPolicies['value']) } else { @() })
    $caCount = $policyList.Count
    $enabledCount = @($policyList | Where-Object { $_['state'] -eq 'enabled' }).Count

    $settingParams = @{
        Category         = 'Conditional Access'
        Setting          = 'Total CA Policies'
        CurrentValue     = "$caCount"
        RecommendedValue = '1+'
        Status           = 'Info'
        CheckId          = 'ENTRA-CA-002'
        Remediation      = 'Informational — review Conditional Access policy coverage for your organization.'
    }
    Add-Setting @settingParams

    $settingParams = @{
        Category           = 'Conditional Access'
        Setting            = 'Enabled CA Policies'
        CurrentValue       = "$enabledCount"
        RecommendedValue   = '1+'
        Status             = $(if ($enabledCount -gt 0) { 'Pass' } else { 'Warning' })
        CheckId            = 'ENTRA-CA-003'
        Remediation        = 'Run: Get-MgIdentityConditionalAccessPolicy | Where-Object {$_.State -eq ''enabled''}. Ensure policies are set to On, not Report-only.'
        # D1 #785 -- structured evidence
        ObservedValue      = [string]$enabledCount
        ExpectedValue      = '>=1'
        EvidenceSource     = '/identity/conditionalAccess/policies'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'Policy.Read.All'
        Confidence         = 1.0
    }
    Add-Setting @settingParams

}
catch {
    Write-Warning "Could not check CA policies: $_"
}

# ------------------------------------------------------------------
# 13. Device Registration Policy (CIS 5.1.4.1, 5.1.4.2, 5.1.4.3)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking device registration policy..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/policies/deviceRegistrationPolicy'
        ErrorAction = 'Stop'
    }
    $devicePolicy = Invoke-SafeGraphRequest @graphParams

    if ($devicePolicy) {
        # CIS 5.1.4.1 -- Device join restricted
        $joinType = $devicePolicy['azureADJoin']['allowedToJoin']['@odata.type']
        # A value that Graph did not return says nothing about the setting (#1437).
        $joinState = switch ("$joinType") {
            ''      { 'Unknown' }
            '#microsoft.graph.allDeviceRegistrationMembership' { 'Fail' }
            default { 'Pass' }
        }
        $settingParams = @{
            Category         = 'Device Management'
            Setting          = 'Microsoft Entra Join Restriction'
            CurrentValue     = $(switch ($joinState) { 'Pass' { 'Restricted' } 'Fail' { 'All users allowed' } default { 'Not returned by Graph' } })
            RecommendedValue = 'Restricted to specific users/groups'
            Status           = $joinState
            CheckId          = 'ENTRA-DEVICE-001'
            Remediation      = 'Entra admin center > Entra ID > Devices > Device settings > Users may join devices to Microsoft Entra > Selected. Restrict to a specific group of authorized users.'
        }
        Add-Setting @settingParams

        # CIS 5.1.4.2 -- Max devices per user
        $maxDevices = $devicePolicy['userDeviceQuota']
        $settingParams = @{
            Category         = 'Device Management'
            Setting          = 'Maximum Devices Per User'
            CurrentValue     = "$maxDevices"
            RecommendedValue = '15 or fewer'
            Status           = $(if ($maxDevices -le 15) { 'Pass' } else { 'Fail' })
            RequiredValue    = @{ 'userDeviceQuota' = $maxDevices }
            CheckId          = 'ENTRA-DEVICE-002'
            Remediation      = 'Entra admin center > Entra ID > Devices > Device settings > Maximum number of devices per user. Set to 15 or lower.'
        }
        Add-Setting @settingParams

        # CIS 5.1.4.3 -- Global admins not added as local admin on join
        $gaLocalAdmin = $true  # Default assumption
        if ($devicePolicy['azureADJoin']['localAdmins']) {
            $gaLocalAdmin = $devicePolicy['azureADJoin']['localAdmins']['enableGlobalAdmins']
        }
        $settingParams = @{
            Category         = 'Device Management'
            Setting          = 'Global Admins as Local Admin on Join'
            CurrentValue     = $(if ($gaLocalAdmin) { 'Enabled' } else { 'Disabled' })
            RecommendedValue = 'Disabled'
            Status           = $(if (-not $gaLocalAdmin) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-DEVICE-003'
            Remediation      = 'Entra admin center > Entra ID > Devices > Device settings > Global administrator is added as local administrator on the device during Microsoft Entra join > No.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check device registration policy: $_"
}

# ------------------------------------------------------------------
# 19. Device Registration Extensions (CIS 5.1.4.4, 5.1.4.5, 5.1.4.6)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking extended device registration settings..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/beta/policies/deviceRegistrationPolicy'
        ErrorAction = 'Stop'
    }
    $devicePolicyBeta = Invoke-SafeGraphRequest @graphParams

    if ($devicePolicyBeta) {
        # CIS 5.1.4.4 -- Local admin assignment limited during Entra join.
        # azureADJoin.localAdmins.registeringUsers is a deviceRegistrationMembership:
        # all / enumerated users and groups / none (#1050). The previous
        # additionalLocalAdminsCount property does not exist, so it always passed.
        $localAdminSettings = $devicePolicyBeta['azureADJoin']['localAdmins']
        $registeringUsers = if ($localAdminSettings) { $localAdminSettings['registeringUsers'] } else { $null }
        $membershipType = if ($registeringUsers) { [string]$registeringUsers['@odata.type'] } else { $null }
        switch -Wildcard ($membershipType) {
            '*allDeviceRegistrationMembership' {
                $localAdminValue = 'All registering users become local administrators'
                $localAdminStatus = 'Fail'
            }
            '*enumeratedDeviceRegistrationMembership' {
                $userCount = @($registeringUsers['users']).Where({ $_ }).Count
                $groupCount = @($registeringUsers['groups']).Where({ $_ }).Count
                $localAdminValue = "Selected: $userCount user(s), $groupCount group(s)"
                $localAdminStatus = 'Pass'
            }
            '*noDeviceRegistrationMembership' {
                $localAdminValue = 'None'
                $localAdminStatus = 'Pass'
            }
            default {
                $localAdminValue = if ($membershipType) { "Unrecognized membership type $membershipType" } else { '' }
                $localAdminStatus = 'Review'
            }
        }
        $settingParams = @{
            Category         = 'Device Management'
            Setting          = 'Local Admin Assignment on Entra Join'
            CurrentValue     = $localAdminValue
            RecommendedValue = 'Selected or None'
            Status           = $localAdminStatus
            CheckId          = 'ENTRA-DEVICE-004'
            Remediation      = 'Entra admin center > Entra ID > Devices > Device settings > Registering user is added as local administrator on the device during Microsoft Entra join > Selected or None.'
            RequiredValue    = @{ 'azureADJoin.localAdmins.registeringUsers' = $membershipType }
            EvidenceSource   = '/beta/policies/deviceRegistrationPolicy'
        }
        Add-Setting @settingParams

        # CIS 5.1.4.5 -- LAPS enabled
        $lapsEnabled = $false
        if ($devicePolicyBeta['localAdminPassword']) {
            $lapsEnabled = $devicePolicyBeta['localAdminPassword']['isEnabled']
        }
        $settingParams = @{
            Category         = 'Device Management'
            Setting          = 'Local Administrator Password Solution (LAPS)'
            CurrentValue     = $(if ($lapsEnabled) { 'Enabled' } else { 'Disabled' })
            RecommendedValue = 'Enabled'
            Status           = $(if ($lapsEnabled) { 'Pass' } else { 'Fail' })
            CheckId          = 'ENTRA-DEVICE-005'
            Remediation      = 'Entra admin center > Entra ID > Devices > Device settings > Enable Microsoft Entra Local Administrator Password Solution (LAPS) > Yes.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check extended device registration settings: $_"
}

# ------------------------------------------------------------------
# CIS 5.1.4.6 -- Users restricted from recovering their own BitLocker keys.
# Read from authorizationPolicy.defaultUserRolePermissions
# .allowedToReadBitlockerKeysForOwnedDevice ($authPolicy, fetched once by
# Get-EntraSecurityConfig.ps1). Pass only when it is explicitly false.
# ------------------------------------------------------------------
$bitlockerPerms = if ($authPolicy) { $authPolicy['defaultUserRolePermissions'] } else { $null }
$bitlockerRead = if ($bitlockerPerms) { $bitlockerPerms['allowedToReadBitlockerKeysForOwnedDevice'] } else { $null }
if ($null -eq $bitlockerRead) {
    $reason = if ($authPolicy) { 'allowedToReadBitlockerKeysForOwnedDevice was not returned' } else { 'authorization policy could not be read' }
    $gapParams = @{
        Source             = 'Authorization policy (BitLocker key read permission)'
        Reason             = $reason
        CheckId            = 'ENTRA-DEVICE-006'
        Category           = 'Device Management'
        SettingName        = @{ 'ENTRA-DEVICE-006' = 'BitLocker Recovery Key Restriction' }
        EvidenceSource     = '/v1.0/policies/authorizationPolicy'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}
else {
    $settingParams = @{
        Category           = 'Device Management'
        Setting            = 'BitLocker Recovery Key Restriction'
        CurrentValue       = $(if ($bitlockerRead) { 'Users can read BitLocker keys for their own devices' } else { 'Users restricted from recovering BitLocker keys' })
        RecommendedValue   = 'Users restricted from recovering BitLocker keys'
        Status             = $(if ($bitlockerRead) { 'Fail' } else { 'Pass' })
        CheckId            = 'ENTRA-DEVICE-006'
        Remediation        = 'Entra admin center > Entra ID > Devices > Device settings > Restrict users from recovering the BitLocker key(s) for their owned devices > Yes.'
        RequiredValue      = @{ 'defaultUserRolePermissions.allowedToReadBitlockerKeysForOwnedDevice' = $bitlockerRead }
        EvidenceSource     = '/v1.0/policies/authorizationPolicy'
        PermissionRequired = 'Policy.Read.All'
    }
    Add-Setting @settingParams
}
