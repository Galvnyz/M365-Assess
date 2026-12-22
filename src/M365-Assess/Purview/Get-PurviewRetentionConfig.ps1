<#
.SYNOPSIS
    Collects Microsoft Purview data lifecycle retention compliance policy configuration.
.DESCRIPTION
    Queries the Security & Compliance Center for retention compliance policies and
    their associated rules. Reports on policy existence, workload coverage (Exchange,
    Teams, SharePoint/OneDrive), and enforcement mode — essential for verifying that
    data lifecycle management requirements are met per regulatory and organizational
    standards.

    Requires an active Security & Compliance (Purview) connection via Connect-IPPSSession
    or Connect-Service -Service Purview.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Purview
    PS> .\Purview\Get-PurviewRetentionConfig.ps1

    Displays Purview retention compliance policy configuration settings.
.EXAMPLE
    PS> .\Purview\Get-PurviewRetentionConfig.ps1 -OutputPath '.\purview-retention-config.csv'

    Exports retention policy configuration to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1
    and NIST SP 800-53 AU-11 (Audit Record Retention) recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

# Continue on errors: non-critical checks should not block remaining assessments.
$ErrorActionPreference = 'Continue'

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')
. (Join-Path $_scriptDir '../Common/PurviewPolicy.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Retention Compliance Policies — existence and workload coverage
# ------------------------------------------------------------------
$policies = $null
$policyGap = $null
$gapQuery = @{ Command = 'Get-RetentionCompliancePolicy'; Role = 'View-Only Retention Management' }
try {
    Write-Verbose "Checking Purview retention compliance policies..."
    $retentionCmdAvailable = Get-Command -Name Get-RetentionCompliancePolicy -ErrorAction SilentlyContinue
    if ($retentionCmdAvailable) {
        # Without DistributionDetail the location lists are unreliable.
        $policies = @(Get-RetentionCompliancePolicy -DistributionDetail -ErrorAction Stop)
    }
    else {
        $policyGap = Get-PurviewCommandGap @gapQuery
        Write-Warning "$($policyGap.Reason). $($policyGap.Remediation)"
    }
}
catch {
    $policyGap = Get-PurviewCommandGap @gapQuery -ErrorMessage $_.Exception.Message
    Write-Warning "Could not retrieve retention compliance policies: $($_.Exception.Message)"
}

if ($null -ne $policies) {
    $retention = Get-PurviewPolicyAssessment -Kind Retention -Policies $policies
    $settingParams = @{
        Category         = 'Retention Policies'
        Setting          = 'Retention Policies Configured'
        CurrentValue     = $retention.Summary
        RecommendedValue = 'At least one enabled retention policy in Enforce mode'
        Status           = $retention.Status
        CollectionMethod = 'Derived'
        CheckId          = 'PURVIEW-RETENTION-001'
        EvidenceSource   = 'Get-RetentionCompliancePolicy'
        Remediation      = 'In Purview, confirm retention requirements and review the simulation before enforcing a policy.'
    }
    Add-Setting @settingParams

    $workloads = @(
        @{ Id = 'PURVIEW-RETENTION-002'; Name = 'Exchange'; Locations = @('ExchangeLocation') }
        @{ Id = 'PURVIEW-RETENTION-003'; Name = 'Teams'; Locations = @('TeamsChannelLocation','TeamsChatLocation') }
        @{ Id = 'PURVIEW-RETENTION-004'; Name = 'SharePoint/OneDrive'; Locations = @('SharePointLocation','OneDriveLocation') }
    )
    foreach ($workload in $workloads) {
        $coverage = Get-PurviewLocationStatus -Assessment $retention -Locations $workload.Locations
        $name = $workload.Name
        $settingParams = @{
            Category         = 'Retention Policies'
            Setting          = "$name Covered by Retention"
            CurrentValue     = switch ($coverage) {
                'Pass' { "An enforcing retention policy includes $name" }
                'Fail' { "No enforcing retention policy includes $name" }
                'Unknown' { "Could not confirm retention policy enforcement or location for $name" }
            }
            RecommendedValue = "At least one enforcing policy includes $name"
            Status           = $coverage
            CollectionMethod = 'Derived'
            CheckId          = $workload.Id
            EvidenceSource   = 'Get-RetentionCompliancePolicy -DistributionDetail'
            Remediation      = "Check the locations on enforcing retention policies in Purview and verify that they include $name."
        }
        Add-Setting @settingParams
    }

    # This check covers all enabled policies, even if one already enforces.
    $modeStatus = if ($retention.SimulationCount) { 'Warning' }
        elseif ($retention.Unknown.Count) { 'Unknown' }
        elseif ($retention.Enforcing.Count) { 'Pass' }
        else { 'Review' }
    $settingParams = @{
        Category         = 'Retention Policies'
        Setting          = 'Retention Policies in Enforce Mode'
        CurrentValue     = $retention.Summary
        RecommendedValue = 'All enabled policies in Enforce mode'
        Status           = $modeStatus
        CollectionMethod = 'Derived'
        CheckId          = 'PURVIEW-RETENTION-005'
        EvidenceSource   = 'Get-RetentionCompliancePolicy'
        Remediation      = 'Review retention simulations and switch validated policies to Enforce mode.'
    }
    Add-Setting @settingParams
}
else {
    # The command is missing (no session or no role) or the read failed
    $gapParams = @{
        Source             = 'Retention policies'
        Reason             = $policyGap.Reason
        CheckId            = @('PURVIEW-RETENTION-001', 'PURVIEW-RETENTION-002', 'PURVIEW-RETENTION-003', 'PURVIEW-RETENTION-004', 'PURVIEW-RETENTION-005')
        Category           = 'Retention Policies'
        SettingName        = @{
            'PURVIEW-RETENTION-001' = 'Retention Policies Configured'
            'PURVIEW-RETENTION-002' = 'Exchange Covered by Retention'
            'PURVIEW-RETENTION-003' = 'Teams Covered by Retention'
            'PURVIEW-RETENTION-004' = 'SharePoint/OneDrive Covered by Retention'
            'PURVIEW-RETENTION-005' = 'Retention Policies in Enforce Mode'
        }
        EvidenceSource     = 'Get-RetentionCompliancePolicy'
        PermissionRequired = 'Global Reader, or a Purview role group with View-Only Retention Management'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Purview Retention'
