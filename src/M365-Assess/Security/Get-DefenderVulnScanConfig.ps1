<#
.SYNOPSIS
    Evaluates whether Microsoft Defender for Endpoint vulnerability scanning is
    active in the tenant.
.DESCRIPTION
    Reads the latest Microsoft Secure Score. It lists device recommendations
    (scid_*) only for devices that report to Defender for Endpoint, so they show
    that vulnerability management is scanning. A license without them does not.

    Requires an active Microsoft Graph connection with SecurityEvents.Read.All
    permission. Full functionality requires Defender for Endpoint P2 (E5).
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> .\Security\Get-DefenderVulnScanConfig.ps1

    Displays vulnerability scanning evaluation results.
.EXAMPLE
    PS> .\Security\Get-DefenderVulnScanConfig.ps1 -OutputPath '.\defender-vulnscan.csv'

    Exports the evaluation to CSV.
.NOTES
    Author:  Daren9m
    CMMC:    RA.L2-3.11.2 — Scan for Vulnerabilities Periodically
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
# 1. Check Secure Score for vulnerability management indicators
# ------------------------------------------------------------------
try {
    Write-Verbose 'Checking Secure Score for vulnerability management controls...'
    $graphParams = @{
        Method      = 'GET'
        Uri         = '/v1.0/security/secureScores?$top=1'
        ErrorAction = 'Stop'
    }
    $secureScores = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection @graphParams

    $latestScore = @($secureScores['value'] | Where-Object { $_ }) | Select-Object -First 1
    $portal = 'Check Assets > Devices and Vulnerability management in the Defender portal.'
    if (-not $latestScore) {
        $status = 'Fail'
        $currentDetail = 'No Secure Score data available'
    }
    else {
        $deviceControls = @($latestScore['controlScores'] | Where-Object { $_ -and $_['controlName'] -like 'scid_*' })
        $licensed = @($latestScore['enabledServices'] | Where-Object { $_ -match 'HasMDEP2|DefenderForEndpoint|WindowsDefenderATP' }).Count -gt 0
        # The service flag shows the license. It says nothing about onboarded devices (#1409).
        $status, $found = if ($deviceControls.Count) { 'Pass', 'devices report to Defender for Endpoint' }
            elseif ($licensed) { 'Review', "Defender for Endpoint is licensed, but no onboarded device is listed. $portal" }
            else { 'Warning', 'Defender for Endpoint was not found' }
        $currentDetail = "Secure Score date: $($latestScore['createdDateTime']), $found"
    }

    $settingParams = @{
        Category         = 'Vulnerability Scanning'
        Setting          = 'Defender for Endpoint Vulnerability Management Active'
        CurrentValue     = $currentDetail
        RecommendedValue = 'Defender for Endpoint with Vulnerability Management enabled'
        Status           = $status
        CheckId          = 'DEFENDER-VULNSCAN-001'
        EvidenceSource   = '/v1.0/security/secureScores (controlScores scid_*, enabledServices)'
        Remediation      = 'Enable Microsoft Defender for Endpoint. Navigate to security.microsoft.com > Vulnerability management to review coverage. Ensure devices are onboarded to MDE.'
    }
    Add-Setting @settingParams
}
catch {
    $gapParams = @{
        Source             = 'Microsoft Secure Score'
        Reason             = "$_"
        CheckId            = 'DEFENDER-VULNSCAN-001'
        Category           = 'Vulnerability Scanning'
        SettingName        = @{ 'DEFENDER-VULNSCAN-001' = 'Defender for Endpoint Vulnerability Management Active' }
        PermissionRequired = 'SecurityEvents.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') {
        Write-Warning "Could not check vulnerability scanning: $_"
    }
}

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Defender Vuln Scan'
