<#
.SYNOPSIS
    Collects Microsoft Forms tenant security and configuration settings.
.DESCRIPTION
    Queries Microsoft Graph for Microsoft Forms admin settings including external
    sharing controls, phishing protection, and respondent identity recording.
    Returns a structured inventory of settings with current values and CIS benchmark
    recommendations.

    Requires the following Graph API permissions:
    OrgSettings-Forms.Read.All
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'OrgSettings-Forms.Read.All'
    PS> .\Collaboration\Get-FormsSecurityConfig.ps1

    Displays Microsoft Forms security configuration settings.
.EXAMPLE
    PS> .\Collaboration\Get-FormsSecurityConfig.ps1 -OutputPath '.\forms-security-config.csv'

    Exports Forms security configuration to CSV.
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


# Continue on errors: non-critical checks should not block remaining assessments.
$ErrorActionPreference = 'Continue'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

# Capture the connected cloud so a sovereign-cloud API gap can be reported
# precisely. 'USGov' = GCC High, 'USGovDoD' = DoD (#941).
$graphEnvironment = try { (Get-MgContext).Environment } catch { $null }

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

# Initialize-SecurityConfig records the active context; the shared Add-Setting from
# SecurityConfigHelper.ps1 reads it, so no local wrapper is needed (#958).
$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

# Every Forms check, with its setting name and recommendation, for the rows
# written when the settings cannot be read.
$formsChecks = [ordered]@{
    'FORMS-CONFIG-001' = @{ Setting = 'External Users Can Respond to Forms'; Recommended = 'False'; Category = 'External Sharing' }
    'FORMS-CONFIG-002' = @{ Setting = 'External Users Can Collaborate on Forms'; Recommended = 'False'; Category = 'External Sharing' }
    'FORMS-CONFIG-003' = @{ Setting = 'External Users Can View Form Results'; Recommended = 'False'; Category = 'External Sharing' }
    'FORMS-CONFIG-004' = @{ Setting = 'Phishing Protection'; Recommended = 'True'; Category = 'Security' }
    'FORMS-CONFIG-005' = @{ Setting = 'Record Respondent Identity by Default'; Recommended = 'True'; Category = 'Security' }
    'FORMS-CONFIG-006' = @{ Setting = 'Bing Image and Video Search'; Recommended = 'False'; Category = 'Security' }
}

# ------------------------------------------------------------------
# 1. Microsoft Forms Admin Settings (CIS 3.6.x)
# ------------------------------------------------------------------
# GCC High and DoD do not serve /beta/admin/forms/settings (400 on every
# tenant, #941). That is a known cloud limitation, not a collection problem:
# report all six checks NotApplicable without calling the API, so the
# collector is not Partial and nothing lands in the issues log (#1248).
if ($graphEnvironment -in @('USGov', 'USGovDoD')) {
    $cloudNote = "Microsoft Forms admin settings are not available in the $graphEnvironment cloud"
    foreach ($formsId in $formsChecks.Keys) {
        $settingParams = @{
            Category         = $formsChecks[$formsId].Category
            Setting          = $formsChecks[$formsId].Setting
            CurrentValue     = $cloudNote
            RecommendedValue = $formsChecks[$formsId].Recommended
            Status           = 'NotApplicable'
            CheckId          = $formsId
            Remediation      = 'The Microsoft Forms admin settings API is not served in this cloud. Verify Forms sharing settings manually in the Microsoft 365 admin center.'
        }
        Add-Setting @settingParams
    }
}
else {
    try {
        Write-Verbose "Checking Microsoft Forms admin settings..."
        $graphParams = @{
            Method      = 'GET'
            Uri         = '/beta/admin/forms/settings'
            ErrorAction = 'Stop'
        }
        $formsSettings = Invoke-SafeGraphRequest @graphParams

        if ($formsSettings) {
            # CIS 3.6.1 - Ensure only people in your organization can respond to forms
            $externalSend = $formsSettings['isExternalSendFormEnabled']
            $settingParams = @{
                Category         = 'External Sharing'
                Setting          = 'External Users Can Respond to Forms'
                CurrentValue     = "$externalSend"
                RecommendedValue = 'False'
                Status           = if (-not $externalSend) { 'Pass' } else { 'Fail' }
                RequiredValue    = @{ 'isExternalSendFormEnabled' = $externalSend }
                CheckId          = 'FORMS-CONFIG-001'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Uncheck "People outside your organization can respond".'
            }
            Add-Setting @settingParams

            # CIS 3.6.1 - Ensure external collaboration on forms is restricted
            $externalCollab = $formsSettings['isExternalShareCollaborationEnabled']
            $settingParams = @{
                Category         = 'External Sharing'
                Setting          = 'External Users Can Collaborate on Forms'
                CurrentValue     = "$externalCollab"
                RecommendedValue = 'False'
                Status           = if (-not $externalCollab) { 'Pass' } else { 'Fail' }
                RequiredValue    = @{ 'isExternalShareCollaborationEnabled' = $externalCollab }
                CheckId          = 'FORMS-CONFIG-002'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Uncheck "People outside your organization can share and collaborate on forms".'
            }
            Add-Setting @settingParams

            # External result sharing
            $externalResults = $formsSettings['isExternalShareResultEnabled']
            $settingParams = @{
                Category         = 'External Sharing'
                Setting          = 'External Users Can View Form Results'
                CurrentValue     = "$externalResults"
                RecommendedValue = 'False'
                Status           = if (-not $externalResults) { 'Pass' } else { 'Fail' }
                RequiredValue    = @{ 'isExternalShareResultEnabled' = $externalResults }
                CheckId          = 'FORMS-CONFIG-003'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Uncheck "People outside your organization can see results summary and individual responses".'
            }
            Add-Setting @settingParams

            # CIS 3.6.2 - Phishing protection enabled
            # Graph formsSettings property is isInOrgFormsPhishingScanEnabled; an unset
            # value is unknown, not a Fail.
            $phishingProtection = $formsSettings['isInOrgFormsPhishingScanEnabled']
            $settingParams = @{
                Category         = 'Security'
                Setting          = 'Phishing Protection'
                CurrentValue     = "$phishingProtection"
                RecommendedValue = 'True'
                Status           = if ($phishingProtection) { 'Pass' } else { 'Fail' }
                RequiredValue    = @{ 'isInOrgFormsPhishingScanEnabled' = $phishingProtection }
                CheckId          = 'FORMS-CONFIG-004'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Enable "Internal phishing protection".'
            }
            Add-Setting @settingParams

            # Identity recording by default (accountability/non-repudiation)
            $recordIdentity = $formsSettings['isRecordIdentityByDefaultEnabled']
            $settingParams = @{
                Category         = 'Security'
                Setting          = 'Record Respondent Identity by Default'
                CurrentValue     = "$recordIdentity"
                RecommendedValue = 'True'
                Status           = if ($recordIdentity) { 'Pass' } else { 'Review' }
                CheckId          = 'FORMS-CONFIG-005'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Enable "Record name by default when new forms are created".'
            }
            Add-Setting @settingParams

            # Bing image/video search (external content exposure)
            $bingSearch = $formsSettings['isBingImageSearchEnabled']
            $settingParams = @{
                Category         = 'Security'
                Setting          = 'Bing Image and Video Search'
                CurrentValue     = "$bingSearch"
                RecommendedValue = 'False'
                Status           = if (-not $bingSearch) { 'Pass' } else { 'Review' }
                RequiredValue    = @{ 'isBingImageSearchEnabled' = $bingSearch }
                CheckId          = 'FORMS-CONFIG-006'
                Remediation      = 'Microsoft 365 admin center > Settings > Org settings > Services > Microsoft Forms > Uncheck "Bing search and YouTube video".'
            }
            Add-Setting @settingParams
        }
    }
    catch {
        if ($_.Exception.Message -match '403|Forbidden|Authorization_RequestDenied|Insufficient') {
            Write-Warning "Insufficient permissions to read Forms settings. Requires OrgSettings-Forms.Read.All scope. Skipping Forms security checks."
            $formsIds = 'FORMS-CONFIG-001', 'FORMS-CONFIG-002', 'FORMS-CONFIG-003', 'FORMS-CONFIG-004', 'FORMS-CONFIG-005', 'FORMS-CONFIG-006'
            $gapParams = @{
                Source             = 'Microsoft Forms admin settings'
                Reason             = "$_"
                CheckId            = $formsIds
                EvidenceSource     = '/beta/admin/forms/settings'
                PermissionRequired = 'OrgSettings-Forms.Read.All'
            }
            Register-EvidenceGap @gapParams
        }
        elseif ($_.Exception.Message -match '400|BadRequest|MissingProvider') {
            # Outside GCC High/DoD a 400 is an unexpected answer: no conclusion (#1248).
            Write-Warning "Microsoft Forms admin settings endpoint returned BadRequest: $($_.Exception.Message)"
            $gapParams = @{
                Source         = 'Microsoft Forms admin settings'
                Reason         = "$_"
                CheckId        = @($formsChecks.Keys)
                EvidenceSource = '/beta/admin/forms/settings'
            }
            Register-EvidenceGap @gapParams
        }
        else {
            Write-Warning "Could not retrieve Microsoft Forms settings: $($_.Exception.Message)"
        }
    }
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Microsoft Forms'
