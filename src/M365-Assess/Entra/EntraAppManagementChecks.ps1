# -------------------------------------------------------------------
# Entra ID -- tenant default app management policy (#1148, CIS v7 5.1.5.3-6)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   ENTRA-APPMGMT-001  Password (client secret) addition blocked
#   ENTRA-APPMGMT-002  Client secret lifetime 180 days or less
#   ENTRA-APPMGMT-003  New client secrets must be system-generated
#   ENTRA-APPMGMT-004  Certificate lifetime 180 days or less
#
# All four read GET /v1.0/policies/defaultAppManagementPolicy. A restriction
# counts only when the policy is enabled and the restriction's state is not
# 'disabled'. Enforcement needs Microsoft Entra Workload ID licensing; the
# checks report the configured state.
# -------------------------------------------------------------------

$appMgmtMaxLifetimeDays = 180
$appMgmtLicenceNote = 'App management policies are enforced only with Microsoft Entra Workload ID licensing.'
$appMgmtChecks = @(
    @{ CheckId = 'ENTRA-APPMGMT-001'; Setting = 'Password Addition Blocked for Applications'
       Collection = 'passwordCredentials'; RestrictionType = 'passwordAddition'; Lifetime = $false
       Recommended = 'passwordAddition restriction enabled in the default app management policy'
       Remediation = 'PATCH /v1.0/policies/defaultAppManagementPolicy with isEnabled = true and applicationRestrictions.passwordCredentials restrictionType passwordAddition, state enabled.' }
    @{ CheckId = 'ENTRA-APPMGMT-002'; Setting = 'Application Password Lifetime'
       Collection = 'passwordCredentials'; RestrictionType = 'passwordLifetime'; Lifetime = $true
       Recommended = "passwordLifetime restriction enabled with maxLifetime of $appMgmtMaxLifetimeDays days or less"
       Remediation = "PATCH /v1.0/policies/defaultAppManagementPolicy with isEnabled = true and applicationRestrictions.passwordCredentials restrictionType passwordLifetime, state enabled, maxLifetime P$($appMgmtMaxLifetimeDays)D or less." }
    @{ CheckId = 'ENTRA-APPMGMT-003'; Setting = 'System-Generated Application Passwords'
       Collection = 'passwordCredentials'; RestrictionType = 'customPasswordAddition'; Lifetime = $false
       Recommended = 'customPasswordAddition restriction enabled in the default app management policy'
       Remediation = 'PATCH /v1.0/policies/defaultAppManagementPolicy with isEnabled = true and applicationRestrictions.passwordCredentials restrictionType customPasswordAddition, state enabled.' }
    @{ CheckId = 'ENTRA-APPMGMT-004'; Setting = 'Application Certificate Lifetime'
       Collection = 'keyCredentials'; RestrictionType = 'asymmetricKeyLifetime'; Lifetime = $true
       Recommended = "asymmetricKeyLifetime restriction enabled with maxLifetime of $appMgmtMaxLifetimeDays days or less"
       Remediation = "PATCH /v1.0/policies/defaultAppManagementPolicy with isEnabled = true and applicationRestrictions.keyCredentials restrictionType asymmetricKeyLifetime, state enabled, maxLifetime P$($appMgmtMaxLifetimeDays)D or less." }
)

$appMgmtPolicy = $null
try {
    Write-Verbose 'Checking default app management policy...'
    $appMgmtPolicy = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/defaultAppManagementPolicy' -ErrorAction Stop
}
catch {
    Write-Warning "Could not read the default app management policy: $($_.Exception.Message)"
    $appMgmtNames = @{}
    foreach ($def in $appMgmtChecks) { $appMgmtNames[$def.CheckId] = $def.Setting }
    $gapParams = @{
        Source             = 'Default app management policy'
        Reason             = "$_"
        CheckId            = @($appMgmtChecks | ForEach-Object { $_.CheckId })
        Category           = 'Application Management'
        SettingName        = $appMgmtNames
        EvidenceSource     = '/v1.0/policies/defaultAppManagementPolicy'
        PermissionRequired = 'Policy.Read.All'
    }
    Register-EvidenceGap @gapParams
}

if ($null -ne $appMgmtPolicy) {
    $appMgmtEnabled = [bool]$appMgmtPolicy['isEnabled']
    $appRestrictions = $appMgmtPolicy['applicationRestrictions']

    foreach ($def in $appMgmtChecks) {
        $restriction = $null
        if ($appRestrictions -and $appRestrictions[$def.Collection]) {
            $restriction = @($appRestrictions[$def.Collection]) |
                Where-Object { $_ -and [string]$_['restrictionType'] -eq $def.RestrictionType } |
                Select-Object -First 1
        }
        $restrictionOn = $null -ne $restriction -and [string]$restriction['state'] -ne 'disabled'

        $lifetimeDays = $null
        if ($restrictionOn -and $def.Lifetime -and $restriction['maxLifetime']) {
            try {
                $lifetimeDays = [System.Xml.XmlConvert]::ToTimeSpan([string]$restriction['maxLifetime']).TotalDays
            }
            catch {
                Write-Verbose "Could not parse maxLifetime '$($restriction['maxLifetime'])' for $($def.RestrictionType)"
            }
        }

        $passed = $appMgmtEnabled -and $restrictionOn -and (-not $def.Lifetime -or ($null -ne $lifetimeDays -and $lifetimeDays -le $appMgmtMaxLifetimeDays))

        $currentValue = if (-not $appMgmtEnabled) {
            'Default app management policy is disabled'
        }
        elseif (-not $restrictionOn) {
            "$($def.RestrictionType) restriction not configured"
        }
        elseif ($def.Lifetime -and $null -eq $lifetimeDays) {
            "$($def.RestrictionType) restriction has no readable maxLifetime"
        }
        elseif ($def.Lifetime) {
            "$($def.RestrictionType) maxLifetime $([math]::Round($lifetimeDays, 1)) days"
        }
        else {
            "$($def.RestrictionType) restriction enabled"
        }

        $settingParams = @{
            Category         = 'Application Management'
            Setting          = $def.Setting
            CurrentValue     = $currentValue
            RecommendedValue = $def.Recommended
            Status           = $(if ($passed) { 'Pass' } else { 'Fail' })
            CheckId          = $def.CheckId
            Remediation      = "$($def.Remediation) $appMgmtLicenceNote"
        }
        Add-Setting @settingParams
    }
}
