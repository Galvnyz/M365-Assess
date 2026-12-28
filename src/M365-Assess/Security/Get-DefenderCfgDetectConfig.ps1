<#
.SYNOPSIS
    Evaluates whether automated detection of misconfigured or unauthorized
    components is active via Defender for Endpoint and Secure Score.
.DESCRIPTION
    Checks whether onboarded devices report their configuration to Defender for
    Endpoint, which adds device checks to the tenant's Secure Score. This
    satisfies the CMMC L3 requirement for automated detection of misconfigured
    or unauthorized components.

    Requires an active Microsoft Graph connection with SecurityEvents.Read.All
    permission. Full functionality requires Defender for Endpoint P2 (E5).
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Security\Get-DefenderCfgDetectConfig.ps1

    Displays configuration detection evaluation results.
.EXAMPLE
    PS> .\Security\Get-DefenderCfgDetectConfig.ps1 -OutputPath '.\defender-cfgdetect.csv'

    Exports the evaluation to CSV.
.NOTES
    Author:  Daren9m
    CMMC:    CM.L3-3.4.2E — Automated Detection of Misconfigured/Unauthorized Components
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
# 1. Device checks from Defender for Endpoint in the latest Secure Score
#
# Defender Vulnerability Management adds one scid_* item for each setting it checks on
# onboarded devices. A tenant whose devices do not report has none. The control profiles
# are only Microsoft's catalog, so they say nothing about this tenant (#1436, #1447).
# ------------------------------------------------------------------
try {
    Write-Verbose 'Checking the latest Secure Score for device checks...'
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/security/secureScores?$top=1'
        ErrorAction = 'Stop'
    }
    $scoreResponse = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection @graphParams
    $latestScore = @(if ($scoreResponse -and $scoreResponse['value']) { $scoreResponse['value'] }) | Select-Object -First 1
    if (-not $latestScore) { throw 'Microsoft returned no Secure Score for this tenant' }

    $deviceChecks = @($latestScore['controlScores'] | Where-Object { $_ -and $_['controlName'] -like 'scid_*' })
    $scoreDate = $latestScore['createdDateTime']
    $scoreDay = if ($scoreDate) { " of $(([datetime]$scoreDate).ToUniversalTime().ToString('yyyy-MM-dd'))" } else { '' }

    $settingParams = @{
        Category         = 'Configuration Detection'
        Setting          = 'Automated Misconfiguration/Unauthorized Device Detection'
        CurrentValue     = if ($deviceChecks.Count) {
            "Defender for Endpoint checks $($deviceChecks.Count) device setting(s) in the Secure Score$scoreDay"
        } else { "The Secure Score$scoreDay has no device checks, so no device reports its configuration to Defender for Endpoint" }
        RecommendedValue = 'Defender for Endpoint device discovery and config monitoring active'
        Status           = if ($deviceChecks.Count) { 'Pass' } else { 'Fail' }
        CheckId          = 'DEFENDER-CFGDETECT-001'
        Evidence         = [PSCustomObject]@{ DeviceCheckCount = $deviceChecks.Count; ScoreDate = $scoreDate }
        EvidenceSource   = '/v1.0/security/secureScores (controlScores)'
        Limitations      = 'Shows that onboarded devices are checked. Does not show how many devices are onboarded, or whether device discovery looks for unmanaged ones.'
        Remediation      = 'Enable Defender for Endpoint device discovery. security.microsoft.com > Settings > Device discovery. Ensure devices are onboarded and configuration assessment is active.'
    }
    Add-Setting @settingParams
}
catch {
    $gapParams = @{
        Source             = 'Microsoft Secure Score'
        Reason             = "$_"
        CheckId            = 'DEFENDER-CFGDETECT-001'
        Category           = 'Configuration Detection'
        SettingName        = @{ 'DEFENDER-CFGDETECT-001' = 'Automated Misconfiguration/Unauthorized Device Detection' }
        PermissionRequired = 'SecurityEvents.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not check configuration detection: $_"
    }
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Defender Cfg Detect'
