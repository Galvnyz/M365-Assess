<#
.SYNOPSIS
    Evaluates Intune/Endpoint Manager security settings against CIS requirements.
.DESCRIPTION
    Checks device compliance and enrollment configurations for proper security
    posture. Produces pass/fail verdicts via Add-Setting for each control.

    Requires an active Microsoft Graph connection with DeviceManagementConfiguration.Read.All
    and DeviceManagementServiceConfig.Read.All permissions.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph
    PS> .\Intune\Get-IntuneSecurityConfig.ps1

    Displays Intune security evaluation results.
.EXAMPLE
    PS> .\Intune\Get-IntuneSecurityConfig.ps1 -OutputPath '.\intune-security-config.csv'

    Exports the Intune evaluation to CSV.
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
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/EnrolledPlatform.ps1')


# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Device Compliance - Non-compliant default (CIS 4.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking device compliance default action..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/beta/deviceManagement/settings'
        ErrorAction = 'Stop'
    }
    $complianceSettings = Invoke-SafeGraphRequest @graphParams

    # secureByDefault is the "Mark devices with no compliance policy assigned as" switch.
    # deviceComplianceCheckinThresholdDays is a different setting: how long a device can
    # stay out of contact before it turns non-compliant (#1426).
    $secureByDefault = if ($complianceSettings) { $complianceSettings['secureByDefault'] } else { $null }
    if ($null -ne $secureByDefault) {
        $markedNotCompliant = [bool]$secureByDefault
        $settingParams = @{
            Category           = 'Device Compliance'
            Setting            = 'Devices Without a Compliance Policy Marked Not Compliant'
            CurrentValue       = if ($markedNotCompliant) { 'Not compliant' } else { 'Compliant' }
            RecommendedValue   = 'Not compliant'
            Status             = if ($markedNotCompliant) { 'Pass' } else { 'Fail' }
            RequiredValue      = @{ 'secureByDefault' = $secureByDefault }
            CheckId            = 'INTUNE-COMPLIANCE-001'
            Remediation        = 'Intune admin center > Devices > Manage devices > Compliance > Compliance policy settings > Mark devices with no compliance policy assigned as > Not compliant.'
            # D1 #785 -- structured evidence
            ObservedValue      = "secureByDefault=$markedNotCompliant"
            ExpectedValue      = 'secureByDefault=True'
            EvidenceSource     = '/deviceManagement/settings'
            CollectionMethod   = 'Direct'
            PermissionRequired = 'DeviceManagementConfiguration.Read.All'
            Confidence         = 1.0
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'Intune device management settings'
            Reason             = 'secureByDefault was not returned'
            CheckId            = 'INTUNE-COMPLIANCE-001'
            Category           = 'Device Compliance'
            SettingName        = @{ 'INTUNE-COMPLIANCE-001' = 'Devices Without a Compliance Policy Marked Not Compliant' }
            EvidenceSource     = '/beta/deviceManagement/settings'
            PermissionRequired = 'DeviceManagementConfiguration.Read.All'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    $gapParams = @{
        Source             = 'Intune device management settings'
        Reason             = "$_"
        CheckId            = 'INTUNE-COMPLIANCE-001'
        Category           = 'Device Compliance'
        SettingName        = @{ 'INTUNE-COMPLIANCE-001' = 'Devices Without a Compliance Policy Marked Not Compliant' }
        PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not check device compliance settings: $_"
    }
}

# ------------------------------------------------------------------
# 2. Device Enrollment Restrictions (CIS 4.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking device enrollment restrictions..."
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/beta/deviceManagement/deviceEnrollmentConfigurations'
        ErrorAction = 'Stop'
    }
    $enrollConfigs = Invoke-SafeGraphRequest -ExpectCollection @graphParams

    $enrollConfigList = @(if ($enrollConfigs -and $enrollConfigs['value']) { @($enrollConfigs['value']) } else { @() })
    $platformRestrictions = $enrollConfigList | Where-Object {
        $_['@odata.type'] -eq '#microsoft.graph.deviceEnrollmentPlatformRestrictionsConfiguration'
    }

    if ($platformRestrictions) {
        # Check if personal devices are blocked on major platforms
        $personalBlocked = $true
        foreach ($restriction in $platformRestrictions) {
            $platforms = @('iosRestriction', 'androidRestriction', 'windowsRestriction')
            foreach ($platform in $platforms) {
                $config = $restriction[$platform]
                if ($config -and $config['personalDeviceEnrollmentBlocked'] -ne $true) {
                    $personalBlocked = $false
                }
            }
        }

        $settingParams = @{
            Category         = 'Device Enrollment'
            Setting          = 'Personal Device Enrollment Blocked'
            CurrentValue     = if ($personalBlocked) { 'Blocked on all platforms' } else { 'Allowed on some platforms' }
            RecommendedValue = 'Block personal device enrollment'
            Status           = if ($personalBlocked) { 'Pass' } else { 'Fail' }
            CheckId          = 'INTUNE-ENROLL-001'
            Remediation      = 'Intune admin center > Devices > Device onboarding > Enrollment > Device platform restrictions > Edit default policy > Block personally owned devices for each platform.'
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Device Enrollment'
            Setting          = 'Personal Device Enrollment Blocked'
            CurrentValue     = 'No platform restriction policies found'
            RecommendedValue = 'Block personal device enrollment'
            Status           = 'Fail'
            CheckId          = 'INTUNE-ENROLL-001'
            Remediation      = 'Configure device enrollment restrictions. Intune admin center > Devices > Device onboarding > Enrollment > Device platform restrictions > Create platform restriction.'
        }
        Add-Setting @settingParams
    }
}
catch {
    $gapParams = @{
        Source             = 'Intune enrollment configurations'
        Reason             = "$_"
        CheckId            = 'INTUNE-ENROLL-001'
        Category           = 'Device Enrollment'
        SettingName        = @{ 'INTUNE-ENROLL-001' = 'Personal Device Enrollment Blocked' }
        PermissionRequired = 'DeviceManagementServiceConfig.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not check device enrollment restrictions: $_"
    }
}

# ------------------------------------------------------------------
# 3-5. Windows encryption, update rings and PowerShell execution policy
#      (INTUNE-ENCRYPTION-001, INTUNE-UPDATE-001, INTUNE-MOBILECODE-001, #1125)
#      Only assigned policies count. A source that cannot be read registers an
#      evidence gap for the verdicts it could change: a Fail drawn from finding
#      nothing, and anything drawn from that source alone, report Unknown.
# ------------------------------------------------------------------
$intunePolicySources = @{}
foreach ($source in @(
        @{ Key = 'Compliance'; Uri = '/beta/deviceManagement/deviceCompliancePolicies?$expand=assignments' }
        @{ Key = 'Configurations'; Uri = '/beta/deviceManagement/deviceConfigurations?$expand=assignments' }
        @{ Key = 'ConfigurationPolicies'; Uri = '/beta/deviceManagement/configurationPolicies?$select=id,name,platforms,technologies,isAssigned,templateReference' }
    )) {
    try {
        $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $source.Uri -ErrorAction Stop
        $intunePolicySources[$source.Key] = @(if ($response -and $response['value']) { @($response['value']) })
    }
    catch {
        Write-Warning "Could not read Intune $($source.Key): $($_.Exception.Message)"
        $intunePolicySources[$source.Key] = $null
        $intunePolicySources["$($source.Key)Error"] = $_.Exception.Message
    }
}

function Test-IntunePolicyAssigned {
    param($Policy)
    if ($Policy.ContainsKey('isAssigned')) { return [bool]$Policy['isAssigned'] }
    return @($Policy['assignments']).Where({ $_ }).Count -gt 0
}

function Write-IntuneSourceGap {
    param([string[]]$Keys, [string]$CheckId, [string]$SettingName, [string]$Category, [string[]]$Status)
    $failed = @($Keys | Where-Object { $null -eq $intunePolicySources[$_] })
    if ($failed.Count -eq 0) { return }
    $gapParams = @{
        Source             = "Intune $($failed -join ', ')"
        Reason             = ($failed | ForEach-Object { $intunePolicySources["$($_)Error"] }) -join '; '
        CheckId            = @($CheckId)
        Status             = $Status
        Category           = $Category
        SettingName        = @{ $CheckId = $SettingName }
        EvidenceSource     = '/beta/deviceManagement'
        PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# INTUNE-ENCRYPTION-001 -- BitLocker required or enforced on Windows
$encryptionSources = [System.Collections.Generic.List[string]]::new()
foreach ($policy in @($intunePolicySources['Compliance'])) {
    if (-not $policy -or $policy['@odata.type'] -ne '#microsoft.graph.windows10CompliancePolicy') { continue }
    if (($policy['bitLockerEnabled'] -eq $true -or $policy['storageRequireEncryption'] -eq $true) -and (Test-IntunePolicyAssigned -Policy $policy)) {
        $encryptionSources.Add("compliance: $($policy['displayName'])")
    }
}
foreach ($policy in @($intunePolicySources['Configurations'])) {
    if (-not $policy -or $policy['@odata.type'] -ne '#microsoft.graph.windows10EndpointProtectionConfiguration') { continue }
    if ($policy['bitLockerEncryptDevice'] -eq $true -and (Test-IntunePolicyAssigned -Policy $policy)) {
        $encryptionSources.Add("endpoint protection: $($policy['displayName'])")
    }
}
foreach ($policy in @($intunePolicySources['ConfigurationPolicies'])) {
    if (-not $policy) { continue }
    $family = if ($policy['templateReference']) { [string]$policy['templateReference']['templateFamily'] } else { '' }
    if ($family -eq 'endpointSecurityDiskEncryption' -and [string]$policy['platforms'] -match 'windows' -and (Test-IntunePolicyAssigned -Policy $policy)) {
        $encryptionSources.Add("disk encryption: $($policy['name'])")
    }
}
Write-IntuneSourceGap -Keys @('Compliance', 'Configurations', 'ConfigurationPolicies') -CheckId 'INTUNE-ENCRYPTION-001' -SettingName 'Windows BitLocker Encryption Required' -Category 'Device Encryption' -Status @('Fail')
$settingParams = @{
    Category         = 'Device Encryption'
    Setting          = 'Windows BitLocker Encryption Required'
    CurrentValue     = if ($encryptionSources.Count -gt 0) { "$($encryptionSources.Count) assigned: $($encryptionSources -join '; ')" } else { 'No assigned compliance, endpoint protection or disk encryption policy requires BitLocker' }
    RecommendedValue = 'An assigned policy requires or enforces BitLocker on Windows devices'
    Status           = if ($encryptionSources.Count -gt 0) { 'Pass' } else { 'Fail' }
    CheckId          = 'INTUNE-ENCRYPTION-001'
    Remediation      = 'Intune admin center > Endpoint security > Disk encryption > Create policy (Windows, BitLocker): encrypt devices, require TPM startup and back up recovery keys to Entra ID; assign it to all managed Windows devices. Add "Require BitLocker" to the Windows compliance policy so unencrypted devices are non-compliant.'
}
$settingParams = Resolve-MissingPolicyResult -Setting $settingParams -Platform Windows
Add-Setting @settingParams

# INTUNE-UPDATE-001 -- Windows Update for Business ring assigned, quality updates within 7 days
$rings = @(@($intunePolicySources['Configurations']) | Where-Object { $_ -and $_['@odata.type'] -eq '#microsoft.graph.windowsUpdateForBusinessConfiguration' })
$assignedRings = @($rings | Where-Object { Test-IntunePolicyAssigned -Policy $_ })
$timelyRings = @($assignedRings | Where-Object {
    $null -ne $_['qualityUpdatesDeferralPeriodInDays'] -and [int]$_['qualityUpdatesDeferralPeriodInDays'] -le 7 -and $_['qualityUpdatesPaused'] -ne $true
})
$ringDetail = ($assignedRings | ForEach-Object {
    "$($_['displayName']) (quality $($_['qualityUpdatesDeferralPeriodInDays'])d, feature $($_['featureUpdatesDeferralPeriodInDays'])d$(if ($_['qualityUpdatesPaused'] -eq $true) { ', quality paused' }))"
}) -join '; '
Write-IntuneSourceGap -Keys @('Configurations') -CheckId 'INTUNE-UPDATE-001' -SettingName 'Windows Update Ring Assigned' -Category 'Windows Updates' -Status @('Pass', 'Fail', 'Warning')
$settingParams = @{
    Category         = 'Windows Updates'
    Setting          = 'Windows Update Ring Assigned'
    CurrentValue     = if ($rings.Count -eq 0) { 'No Windows update rings' } elseif ($assignedRings.Count -eq 0) { "$($rings.Count) update ring(s), none assigned" } else { "$($assignedRings.Count) assigned: $ringDetail" }
    RecommendedValue = 'An assigned update ring defers quality updates by 7 days or less and is not paused'
    Status           = if ($timelyRings.Count -gt 0) { 'Pass' } elseif ($assignedRings.Count -gt 0) { 'Warning' } else { 'Fail' }
    CheckId          = 'INTUNE-UPDATE-001'
    Remediation      = 'Intune admin center > Devices > By platform > Windows > Manage updates > Windows updates > Update rings > Create profile: quality update deferral 0-7 days, feature update deferral 30-60 days, restart notifications on; assign it to all managed Windows devices.'
}
$settingParams = Resolve-MissingPolicyResult -Setting $settingParams -Platform Windows
Add-Setting @settingParams

# INTUNE-MOBILECODE-001 -- "Turn on Script Execution" in an assigned settings catalog policy.
# AllSigned, RemoteSigned or Disabled (no scripts) pass; Unrestricted or unset fails.
$executionPolicies = [System.Collections.Generic.List[object]]::new()
$catalogReadError = $null
$windowsCatalog = @(@($intunePolicySources['ConfigurationPolicies']) | Where-Object {
    $_ -and [string]$_['platforms'] -match 'windows' -and (Test-IntunePolicyAssigned -Policy $_) -and
    (-not $_['templateReference'] -or -not $_['templateReference']['templateFamily'] -or $_['templateReference']['templateFamily'] -eq 'none')
})
foreach ($policy in $windowsCatalog) {
    try {
        $policySettings = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/beta/deviceManagement/configurationPolicies/$($policy['id'])/settings" -ErrorAction Stop
    }
    catch {
        $catalogReadError = $_.Exception.Message
        continue
    }
    $json = (@(if ($policySettings -and $policySettings['value']) { @($policySettings['value']) }) | ConvertTo-Json -Depth 20 -Compress)
    if ($json -notmatch 'powershellexecutionpolicy_enablescripts') { continue }
    $execMode = if ($json -match 'powershellexecutionpolicy_enablescripts_executionpolicy_(allsigned|remotesigned|unrestricted)') { $Matches[1] }
            elseif ($json -match 'powershellexecutionpolicy_enablescripts_0') { 'disabled' }
            else { 'unknown' }
    $executionPolicies.Add([pscustomobject]@{ Name = $policy['name']; Mode = $execMode })
}
$restrictive = @($executionPolicies | Where-Object { $_.Mode -in @('allsigned', 'remotesigned', 'disabled') })
$unrestricted = @($executionPolicies | Where-Object { $_.Mode -eq 'unrestricted' })
if ($catalogReadError) {
    $gapParams = @{
        Source             = 'Intune settings catalog policy settings'
        Reason             = $catalogReadError
        CheckId            = @('INTUNE-MOBILECODE-001')
        Status             = @('Pass', 'Fail', 'Warning')
        Category           = 'Script Execution'
        SettingName        = @{ 'INTUNE-MOBILECODE-001' = 'PowerShell Execution Policy Restricted' }
        EvidenceSource     = '/beta/deviceManagement/configurationPolicies/{id}/settings'
        PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    }
    Register-EvidenceGap @gapParams
}
Write-IntuneSourceGap -Keys @('ConfigurationPolicies') -CheckId 'INTUNE-MOBILECODE-001' -SettingName 'PowerShell Execution Policy Restricted' -Category 'Script Execution' -Status @('Pass', 'Fail', 'Warning')
$settingParams = @{
    Category         = 'Script Execution'
    Setting          = 'PowerShell Execution Policy Restricted'
    CurrentValue     = if ($executionPolicies.Count -gt 0) { ($executionPolicies | ForEach-Object { "$($_.Name): $($_.Mode)" }) -join '; ' } else { "Turn on Script Execution not set in any of $($windowsCatalog.Count) assigned Windows settings catalog policies" }
    RecommendedValue = 'Turn on Script Execution set to AllSigned or RemoteSigned (or scripts disabled) in an assigned policy'
    Status           = if ($unrestricted.Count -gt 0) { 'Fail' } elseif ($restrictive.Count -gt 0) { 'Pass' } elseif ($executionPolicies.Count -gt 0) { 'Warning' } else { 'Fail' }
    CheckId          = 'INTUNE-MOBILECODE-001'
    Remediation      = 'Intune admin center > Devices > Manage devices > Configuration > Create policy > Windows, Settings catalog > Administrative Templates > Windows Components > Windows PowerShell > Turn on Script Execution: Enabled, Execution Policy: Allow only signed scripts (AllSigned) or Allow local scripts and remote signed scripts (RemoteSigned); assign it to all managed Windows devices.'
}
$settingParams = Resolve-MissingPolicyResult -Setting $settingParams -Platform Windows
Add-Setting @settingParams

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Intune'
