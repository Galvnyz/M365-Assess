<#
.SYNOPSIS
    Compares assigned Intune policies with the CIS Windows 11, Defender Antivirus,
    Microsoft Edge and Microsoft Office benchmarks, one recommendation at a time.
.DESCRIPTION
    Reads settings catalog and endpoint security policies with their settings and
    assignments, and Windows compliance policies. Each recommendation is looked up
    in the rule catalogs under controls/baselines.

    Emits one check per benchmark profile (INTUNE-BASELINE-001 to -009). With
    -RecommendationPath, also writes one row per recommendation.

    Only policies in Intune are visible. A recommendation that no assigned policy
    sets reports Review, because Group Policy, a script or the Windows default can
    still set it. Settings in older profile types (templates, administrative
    templates, custom OMA-URI) are not read.

    Requires an active Microsoft Graph connection with
    DeviceManagementConfiguration.Read.All permission.
.PARAMETER OutputPath
    Optional path to export the benchmark profile results as CSV. If not
    specified, results are returned to the pipeline.
.PARAMETER RecommendationPath
    Optional path to export one row per recommendation as CSV.
.PARAMETER BaselinePath
    Folder with the rule catalogs. Defaults to the module's controls/baselines
    folder.
.EXAMPLE
    PS> .\Intune\Get-IntuneBaselineConformance.ps1

    Displays the result for each benchmark profile.
.EXAMPLE
    PS> .\Intune\Get-IntuneBaselineConformance.ps1 -OutputPath '.\baselines.csv' -RecommendationPath '.\baseline-detail.csv'

    Exports the benchmark profile results and the result of each recommendation.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$RecommendationPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$BaselinePath
)

$ErrorActionPreference = 'Stop'

$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '../Common/SecurityConfigHelper.ps1')
. (Join-Path -Path $_scriptDir -ChildPath '../Common/IntuneBaseline.ps1')
if (-not $BaselinePath) { $BaselinePath = Join-Path -Path $_scriptDir -ChildPath '../controls/baselines' }

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# ------------------------------------------------------------------
# 1. The benchmark profiles to score, one check each
# ------------------------------------------------------------------
$checks = @(
    @{ CheckId = 'INTUNE-BASELINE-001'; Setting = 'CIS Windows 11 Level 1 Baseline'; Catalog = 'cis-intune-win11-v5'; Profile = 'L1' }
    @{ CheckId = 'INTUNE-BASELINE-002'; Setting = 'CIS Windows 11 Level 2 Baseline'; Catalog = 'cis-intune-win11-v5'; Profile = 'L2' }
    @{ CheckId = 'INTUNE-BASELINE-003'; Setting = 'CIS Windows 11 BitLocker Baseline'; Catalog = 'cis-intune-win11-v5'; Profile = 'BL' }
    @{ CheckId = 'INTUNE-BASELINE-004'; Setting = 'CIS Defender Antivirus Level 1 Baseline'; Catalog = 'cis-intune-defender-av-v1'; Profile = 'L1' }
    @{ CheckId = 'INTUNE-BASELINE-005'; Setting = 'CIS Defender Antivirus Level 2 Baseline'; Catalog = 'cis-intune-defender-av-v1'; Profile = 'L2' }
    @{ CheckId = 'INTUNE-BASELINE-006'; Setting = 'CIS Microsoft Edge Level 1 Baseline'; Catalog = 'cis-edge-v5'; Profile = 'L1' }
    @{ CheckId = 'INTUNE-BASELINE-007'; Setting = 'CIS Microsoft Edge Level 2 Baseline'; Catalog = 'cis-edge-v5'; Profile = 'L2' }
    @{ CheckId = 'INTUNE-BASELINE-008'; Setting = 'CIS Microsoft Office Level 1 Baseline'; Catalog = 'cis-office-enterprise-v2'; Profile = 'L1' }
    @{ CheckId = 'INTUNE-BASELINE-009'; Setting = 'CIS Microsoft Office Level 2 Baseline'; Catalog = 'cis-office-enterprise-v2'; Profile = 'L2' }
)
$catalogs = @{}
foreach ($id in ($checks.Catalog | Select-Object -Unique)) {
    $catalogs[$id] = Get-Content -Path (Join-Path -Path $BaselinePath -ChildPath "$id.json") -Raw | ConvertFrom-Json
}

# ------------------------------------------------------------------
# 2. Read the policies. One that cannot be read could hold any setting, so
#    no benchmark profile gets a verdict without it.
# ------------------------------------------------------------------
$policies = [System.Collections.Generic.List[object]]::new()
$compliancePolicies = @()
$optionNames = @{}
$source = 'Intune configuration policies'
$endpoint = '/beta/deviceManagement/configurationPolicies'
$readFailed = $false

function Test-PolicyAssigned {
    # A policy that only excludes groups reaches nobody.
    param($Policy)
    $targets = @(@($Policy['assignments']) | Where-Object { $_ } | ForEach-Object { [string]$_['target']['@odata.type'] })
    return @($targets | Where-Object { $_ -ne '#microsoft.graph.exclusionGroupAssignmentTarget' }).Count -gt 0
}

try {
    $uri = $endpoint + '?$select=id,name,platforms,technologies,templateReference&$expand=assignments'
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop
    foreach ($policy in @($response['value'])) {
        if (-not $policy -or [string]$policy['platforms'] -notmatch 'windows') { continue }
        $detail = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "$endpoint/$($policy['id'])/settings?`$expand=settingDefinitions&`$top=1000" -ErrorAction Stop
        $policySettings = @($detail['value'])
        foreach ($definition in @($policySettings | ForEach-Object { $_['settingDefinitions'] } | Where-Object { $_ })) {
            foreach ($option in @($definition['options'])) {
                if ($option -and $option['itemId']) { $optionNames[([string]$option['itemId']).ToLowerInvariant()] = [string]$option['displayName'] }
            }
        }
        $policies.Add([pscustomobject]@{
            Name     = [string]$policy['name']
            Assigned = Test-PolicyAssigned -Policy $policy
            Settings = $policySettings
        })
    }

    $source = 'Intune compliance policies'
    $endpoint = '/beta/deviceManagement/deviceCompliancePolicies'
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri ($endpoint + '?$expand=assignments') -ErrorAction Stop
    $compliancePolicies = @(foreach ($policy in @($response['value'])) {
        if (-not $policy -or $policy['@odata.type'] -ne '#microsoft.graph.windows10CompliancePolicy') { continue }
        [pscustomobject]@{ Name = [string]$policy['displayName']; Assigned = Test-PolicyAssigned -Policy $policy; Properties = $policy }
    })
}
catch {
    $readFailed = $true
    $settingNames = @{}
    foreach ($check in $checks) { $settingNames[$check.CheckId] = $check.Setting }
    $gapParams = @{
        Source             = $source
        Reason             = "$_"
        CheckId            = @($checks.CheckId)
        Category           = 'Device Baselines'
        SettingName        = $settingNames
        EvidenceSource     = $endpoint
        PermissionRequired = 'DeviceManagementConfiguration.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not compare Intune policies with the device baselines: $_"
    }
}

# ------------------------------------------------------------------
# 3. Score every recommendation, then each benchmark profile
# ------------------------------------------------------------------
$recommendations = [System.Collections.Generic.List[object]]::new()
if (-not $readFailed) {
    $index = Get-IntuneSettingIndex -Policy $policies.ToArray()
    $assignedCount = @($policies | Where-Object Assigned).Count
    $officeReason = 'No assigned Intune policy sets this. If Office is managed through Cloud Policy (config.office.com), Microsoft provides no API to read it. Confirm the setting in the Microsoft 365 Apps admin center, or in Group Policy.'

    foreach ($check in $checks) {
        $catalog = $catalogs[$check.Catalog]
        $isOffice = $catalog.frameworkId -like 'cis-office*'
        $rows = @(foreach ($rule in $catalog.rules) {
            if ($rule.profile -ne $check.Profile) { continue }
            $scoreParams = @{
                Rule = $rule; Index = $index; CompliancePolicy = $compliancePolicies
                UserScope = [bool]$catalog.userScope; OptionName = $optionNames
            }
            if ($isOffice) { $scoreParams['NotSetReason'] = $officeReason }
            $result = Get-BaselineResult @scoreParams
            [pscustomobject][ordered]@{
                Benchmark       = $catalog.label
                Profile         = $rule.profile
                Section         = $rule.section
                Recommendation  = $rule.controlId
                Title           = $rule.title
                Status          = $result.Status
                CurrentValue    = $result.CurrentValue
                Policies        = $result.Policies
                Reason          = $result.Reason
                SettingId       = if ($rule.settingDefinitionId) { $rule.settingDefinitionId } else { [string]$rule.compliancePolicyProperty }
                BaselineCheckId = $check.CheckId
            }
        })
        if ($rows.Count -eq 0) { continue }
        $recommendations.AddRange([object[]]$rows)

        $summary = Get-BaselineSummary -Result $rows
        $limits = 'Reads settings catalog, endpoint security and compliance policies. Group Policy, scripts and older Intune profile types are not visible, and an assignment does not prove that a device received the policy.'
        if ($isOffice) { $limits += ' Office settings from Cloud Policy (config.office.com) are not visible either.' }
        $settingParams = @{
            Category         = 'Device Baselines'
            Setting          = $check.Setting
            CurrentValue     = "$($summary.Percent)%: $($summary.Text)"
            RecommendedValue = "All $($summary.Total) recommendations of $($catalog.label), profile $($check.Profile), set by assigned policies"
            Status           = $summary.Status
            CheckId          = $check.CheckId
            Remediation      = 'Intune admin center > Devices > Manage devices > Configuration: correct the settings with another value first, then add the missing ones to a settings catalog policy and assign it to a pilot group before all devices. The recommendation list shows each setting and the policy that sets it.'
            EvidenceSource   = '/beta/deviceManagement/configurationPolicies'
            CollectionMethod = 'Derived'
            Limitations      = $limits
            Evidence         = [pscustomobject]@{
                Benchmark = $catalog.label; Profile = $check.Profile
                Passed = $summary.Count.Pass; OtherValue = $summary.Count.Fail; Disagree = $summary.Count.Warning
                NotConfirmed = $summary.Count.Review; Total = $summary.Total; AssignedWindowsPolicies = $assignedCount
            }
        }
        Add-Setting @settingParams
    }
    if ($RecommendationPath -and $recommendations.Count -gt 0) {
        $recommendations | Export-Csv -Path $RecommendationPath -NoTypeInformation -Encoding UTF8
    }
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Intune device baselines'
