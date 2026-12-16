<#
.SYNOPSIS
    Evaluates whether Microsoft Secure Score monitoring is active for continuous
    security control oversight.
.DESCRIPTION
    Checks whether the tenant has a current Secure Score being actively updated,
    indicating continuous monitoring of security controls. Verifies the score has
    a recent createdDateTime (within 7 days) and that improvement actions are
    being tracked.

    Requires an active Microsoft Graph connection with SecurityEvents.Read.All
    permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Security\Get-DefenderSecureMonConfig.ps1

    Displays secure monitoring evaluation results.
.EXAMPLE
    PS> .\Security\Get-DefenderSecureMonConfig.ps1 -OutputPath '.\defender-securemon.csv'

    Exports the evaluation to CSV.
.NOTES
    Author:  Daren9m
    CMMC:    CA.L2-3.12.3 — Monitor Security Controls on an Ongoing Basis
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

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Check Secure Score for active monitoring
# ------------------------------------------------------------------
try {
    Write-Verbose 'Checking Microsoft Secure Score for active monitoring...'
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/security/secureScores?$top=5'
        ErrorAction = 'Stop'
    }
    $secureScores = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection @graphParams

    $scoreExists = $false
    $isRecent = $false
    $currentDetail = 'No Secure Score data available'

    if ($secureScores -and $secureScores['value'] -and @($secureScores['value']).Count -gt 0) {
        $latestScore = $secureScores['value'][0]
        $scoreExists = $true

        $scoreDate = $latestScore['createdDateTime']
        $currentScore = $latestScore['currentScore']
        $maxScore = $latestScore['maxScore']

        # Check if the score was updated within the last 7 days
        $scoreDateParsed = [datetime]::Parse($scoreDate)
        $daysSinceUpdate = ([datetime]::UtcNow - $scoreDateParsed).Days
        $isRecent = $daysSinceUpdate -le 7

        $percentage = if ($maxScore -gt 0) { [math]::Round(($currentScore / $maxScore) * 100, 1) } else { 0 }
        $currentDetail = "Score: $currentScore/$maxScore ($percentage%), Last updated: $scoreDate ($daysSinceUpdate days ago)"
    }

    $settingParams = @{
        Category         = 'Security Monitoring'
        Setting          = 'Microsoft Secure Score Active Monitoring'
        CurrentValue     = $currentDetail
        RecommendedValue = 'Secure Score updated within the last 7 days'
        Status           = if ($isRecent) { 'Pass' } elseif ($scoreExists) { 'Warning' } else { 'Fail' }
        CheckId          = 'DEFENDER-SECUREMON-001'
        Remediation      = 'Access Microsoft Secure Score at security.microsoft.com/securescore. Review and act on improvement recommendations regularly.'
    }
    Add-Setting @settingParams
}
catch {
    if ($_.Exception.Message -match '403|Forbidden|Authorization') {
        $settingParams = @{
            Category         = 'Security Monitoring'
            Setting          = 'Microsoft Secure Score Active Monitoring'
            CurrentValue     = 'Insufficient permissions'
            RecommendedValue = 'Secure Score updated within the last 7 days'
            Status           = 'Review'
            CheckId          = 'DEFENDER-SECUREMON-001'
            Remediation      = 'Requires SecurityEvents.Read.All permission.'
        }
        Add-Setting @settingParams
    }
    else {
        Write-Warning "Could not check Secure Score monitoring: $_"
    }
}

# ------------------------------------------------------------------
# 2. Defender for Cloud Apps (DEFENDER-CLOUDAPPS-001, CIS 2.4.3, #1124)
#    Graph has no read for the Cloud Apps connectors or policies, so a licensed
#    tenant gets Review with what to confirm; an unlicensed one is NotLicensed.
# ------------------------------------------------------------------
$skuResponse = $null
try {
    Write-Verbose 'Checking Defender for Cloud Apps licensing...'
    $skuResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
    $mdaSkus = @(foreach ($sku in @(if ($skuResponse -and $skuResponse['value']) { @($skuResponse['value']) })) {
        if ($sku['capabilityStatus'] -ne 'Enabled') { continue }
        $plan = @($sku['servicePlans']) | Where-Object { $_ -and $_['servicePlanName'] -eq 'ADALLOM_S_STANDALONE' -and $_['provisioningStatus'] -eq 'Success' }
        if ($plan) { [string]$sku['skuPartNumber'] }
    })
    $mdaLicensed = $mdaSkus.Count -gt 0
    $settingParams = @{
        Category         = 'Security Monitoring'
        Setting          = 'Defender for Cloud Apps Enabled and Configured'
        CurrentValue     = if ($mdaLicensed) { "Licensed ($($mdaSkus -join ', ')); connector and policy state not readable through Graph" } else { 'No Defender for Cloud Apps service plan (ADALLOM_S_STANDALONE) in the tenant' }
        RecommendedValue = 'Microsoft 365 app connector connected, with activity and session policies in place'
        Status           = if ($mdaLicensed) { 'Review' } else { 'NotLicensed' }
        CheckId          = 'DEFENDER-CLOUDAPPS-001'
        Remediation      = 'Defender portal > Settings > Cloud apps > Connected apps > App connectors: confirm Microsoft 365 is Connected. Add activity policies for risky behaviour and, for sensitive apps, session policies through Conditional Access app control.'
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check Defender for Cloud Apps licensing: $_"
    $gapParams = @{
        Source             = 'Tenant licences'
        Reason             = "$_"
        CheckId            = @('DEFENDER-CLOUDAPPS-001')
        Category           = 'Security Monitoring'
        SettingName        = @{ 'DEFENDER-CLOUDAPPS-001' = 'Defender for Cloud Apps Enabled and Configured' }
        EvidenceSource     = '/v1.0/subscribedSkus'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# 3. Automated investigation and response remediation (DEFENDER-AIR-001,
#    CIS v7 2.4.5, #1152). The Defender XDR automation level has no Graph
#    read API, so a tenant with Defender for Office 365 Plan 2 gets Review
#    with the portal path; one without the plan is NotLicensed. Reuses the
#    licence read above; when that failed, the evidence gap covers this too.
# ------------------------------------------------------------------
if ($null -ne $skuResponse) {
    $airSkus = @(foreach ($sku in @(if ($skuResponse['value']) { @($skuResponse['value']) })) {
        if ($sku['capabilityStatus'] -ne 'Enabled') { continue }
        $plan = @($sku['servicePlans']) | Where-Object { $_ -and $_['servicePlanName'] -eq 'THREAT_INTELLIGENCE' -and $_['provisioningStatus'] -eq 'Success' }
        if ($plan) { [string]$sku['skuPartNumber'] }
    })
    $airLicensed = $airSkus.Count -gt 0
    $settingParams = @{
        Category         = 'Security Monitoring'
        Setting          = 'Automated Investigation and Response Remediation'
        CurrentValue     = if ($airLicensed) { "Licensed ($($airSkus -join ', ')); automation level not readable through Graph" } else { 'No Defender for Office 365 Plan 2 service plan (THREAT_INTELLIGENCE) in the tenant' }
        RecommendedValue = 'Device groups use Full - remediate threats automatically; Office 365 AIR actions approved promptly'
        Status           = if ($airLicensed) { 'Review' } else { 'NotLicensed' }
        CheckId          = 'DEFENDER-AIR-001'
        Remediation      = 'Defender portal > Settings > Endpoints > Advanced features: Automated Investigation = On; Settings > Endpoints > Device groups: Automation level = Full - remediate threats automatically. Review pending actions in the Action center.'
    }
    Add-Setting @settingParams
}
else {
    $gapParams = @{
        Source             = 'Tenant licences'
        Reason             = 'Subscribed SKUs could not be read (see DEFENDER-CLOUDAPPS-001)'
        CheckId            = @('DEFENDER-AIR-001')
        Category           = 'Security Monitoring'
        SettingName        = @{ 'DEFENDER-AIR-001' = 'Automated Investigation and Response Remediation' }
        EvidenceSource     = '/v1.0/subscribedSkus'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Defender Secure Mon'
