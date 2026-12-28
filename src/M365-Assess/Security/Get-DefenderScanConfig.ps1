<#
.SYNOPSIS
    Evaluates whether Defender Antivirus real-time protection is enabled via
    Intune endpoint security policies.
.DESCRIPTION
    Reads the Windows device restriction profiles, endpoint security antivirus and
    settings catalog policies in Intune. Passes only when an assigned policy turns
    the setting on. Older antivirus policies are listed for review, because their
    settings are not read.

    Requires an active Microsoft Graph connection with
    DeviceManagementConfiguration.Read.All permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Security\Get-DefenderScanConfig.ps1

    Displays real-time scan evaluation results.
.EXAMPLE
    PS> .\Security\Get-DefenderScanConfig.ps1 -OutputPath '.\defender-scan.csv'

    Exports the evaluation to CSV.
.NOTES
    Author:  Daren9m
    CMMC:    SI.L2-3.14.5 — Periodic and Real-time Scans
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


$ErrorActionPreference = 'Stop'

$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\IntuneBaseline.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Find an assigned Intune policy that turns on real-time protection
#
# Only the setting itself counts, and only in a policy that reaches devices. A policy
# with "antivirus" in its name proves nothing (#1436).
# ------------------------------------------------------------------
$catalogEndpoint = '/beta/deviceManagement/configurationPolicies'
$realtimeSettingId = 'device_vendor_msft_policy_config_defender_allowrealtimemonitoring'
$enabledIn = [System.Collections.Generic.List[string]]::new()
$disabledIn = [System.Collections.Generic.List[string]]::new()
$notAssigned = [System.Collections.Generic.List[string]]::new()
$legacyPolicies = @()

function Test-ScanPolicyAssigned {
    # A policy that only excludes groups reaches nobody.
    param($Policy)
    $targets = @(@($Policy['assignments']) | Where-Object { $_ } | ForEach-Object { [string]$_['target']['@odata.type'] })
    return @($targets | Where-Object { $_ -ne '#microsoft.graph.exclusionGroupAssignmentTarget' }).Count -gt 0
}

function Register-ScanEvidenceGap {
    # An assigned policy that turns the setting on is proof on its own. Nothing else is, while
    # a source that could hold such a policy is unread.
    param([string]$Source, [string]$Reason, [string]$EvidenceSource)
    $gapParams = @{
        Source             = $Source
        Reason             = $Reason
        CheckId            = 'DEFENDER-REALTIMESCAN-001'
        Status             = @('Fail', 'Review')
        Category           = 'Real-time Scanning'
        SettingName        = @{ 'DEFENDER-REALTIMESCAN-001' = 'Defender Antivirus Real-time Protection Enabled' }
        EvidenceSource     = $EvidenceSource
        PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($Reason -notmatch '403|Forbidden|Authorization') { Write-Warning "Could not read $Source`: $Reason" }
}

# Device restriction profiles
try {
    Write-Verbose 'Checking Intune device configurations for Defender real-time protection...'
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/beta/deviceManagement/deviceConfigurations?$expand=assignments'
        ErrorAction = 'Stop'
    }
    $configs = Invoke-SafeGraphRequest -ExpectCollection @graphParams
    foreach ($config in @($configs['value'] | Where-Object { $_ })) {
        if ($config['@odata.type'] -ne '#microsoft.graph.windows10GeneralConfiguration') { continue }
        if ($config['defenderRequireRealTimeMonitoring'] -ne $true) { continue }
        if (Test-ScanPolicyAssigned -Policy $config) { $enabledIn.Add([string]$config['displayName']) }
        else { $notAssigned.Add([string]$config['displayName']) }
    }
}
catch { Register-ScanEvidenceGap -Source 'Intune device configurations' -Reason "$_" -EvidenceSource '/beta/deviceManagement/deviceConfigurations' }

# Endpoint security antivirus and settings catalog policies. Antivirus policies go first,
# and reading stops at the first one that turns the setting on.
if (-not $enabledIn.Count) {
    try {
        $graphParams = @{
            Method      = 'GET'
            Uri         = $catalogEndpoint + '?$select=id,name,platforms,technologies,templateReference&$expand=assignments'
            ErrorAction = 'Stop'
        }
        $catalog = Invoke-SafeGraphRequest -ExpectCollection @graphParams
        $windowsPolicies = @($catalog['value'] | Where-Object { $_ -and [string]$_['platforms'] -match 'windows' } |
            Sort-Object -Property @{ Expression = { -not $_['templateReference'] -or $_['templateReference']['templateFamily'] -ne 'endpointSecurityAntivirus' } } -Stable)
        foreach ($policy in $windowsPolicies) {
            $detail = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "$catalogEndpoint/$($policy['id'])/settings" -ErrorAction Stop
            $values = @(foreach ($item in @($detail['value'] | Where-Object { $_ -and $_['settingInstance'] })) {
                Get-IntuneSettingValue -Instance $item['settingInstance'] | Where-Object { $_.Id -eq $realtimeSettingId } | ForEach-Object { $_.Values }
            })
            if (-not $values.Count) { continue }
            $policyName = [string]$policy['name']
            if (-not (Test-ScanPolicyAssigned -Policy $policy)) { $notAssigned.Add($policyName) }
            elseif ($values -contains '1') { $enabledIn.Add($policyName); break }
            else { $disabledIn.Add($policyName) }
        }
    }
    catch { Register-ScanEvidenceGap -Source 'Intune configuration policies' -Reason "$_" -EvidenceSource $catalogEndpoint }
}

# Policies from the older antivirus templates do not show their settings in the list.
if (-not $enabledIn.Count) {
    try {
        $intents = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/beta/deviceManagement/intents' -ErrorAction Stop
        $legacyPolicies = @($intents['value'] | Where-Object { $_ -and $_['displayName'] -match 'antivirus|defender' -and $_['isAssigned'] -ne $false } |
            ForEach-Object { [string]$_['displayName'] })
    }
    catch { Register-ScanEvidenceGap -Source 'Intune endpoint security policies' -Reason "$_" -EvidenceSource '/beta/deviceManagement/intents' }
}

$status = if ($enabledIn.Count) { 'Pass' } elseif ($disabledIn.Count) { 'Fail' }
    elseif ($legacyPolicies.Count) { 'Review' } else { 'Fail' }
$settingParams = @{
    Category           = 'Real-time Scanning'
    Setting            = 'Defender Antivirus Real-time Protection Enabled'
    CurrentValue       = if ($enabledIn.Count) { "Turned on by the assigned policy: $($enabledIn -join '; ')" }
        elseif ($disabledIn.Count) { "Turned off by the assigned policy: $($disabledIn -join '; ')" }
        elseif ($legacyPolicies.Count) { "Not found in current policies. Older antivirus policies to open and check: $($legacyPolicies -join '; ')" }
        elseif ($notAssigned.Count) { "No assigned policy sets it. Policies without an assignment: $($notAssigned -join '; ')" }
        else { 'No Intune policy sets it' }
    RecommendedValue   = 'Real-time protection enabled via Intune antivirus policy'
    Status             = $status
    CheckId            = 'DEFENDER-REALTIMESCAN-001'
    Evidence           = [PSCustomObject]@{ EnabledIn = @($enabledIn); DisabledIn = @($disabledIn); NotAssigned = @($notAssigned); LegacyPolicies = $legacyPolicies }
    EvidenceSource     = "/beta/deviceManagement/deviceConfigurations; $catalogEndpoint; /beta/deviceManagement/intents"
    PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    Limitations        = 'Reads Intune policies only. Group Policy, Configuration Manager and the state on each device are not checked, and the assigned groups can cover only part of the devices.'
    Remediation        = 'Intune admin center > Endpoint security > Antivirus > Create policy > Microsoft Defender Antivirus > Allow Realtime Monitoring > Allowed. Assign it to all managed Windows devices.'
}
Add-Setting @settingParams

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Defender Scan'
