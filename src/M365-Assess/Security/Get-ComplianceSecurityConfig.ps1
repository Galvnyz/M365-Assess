<#
.SYNOPSIS
    Collects Microsoft Purview/Compliance security configuration settings for M365 assessment.
.DESCRIPTION
    Queries Security & Compliance PowerShell for compliance-related security settings
    including unified audit log, DLP policies, sensitivity labels, alert policies,
    auto-labeling, and communication compliance. Returns a structured inventory of
    settings with current values and CIS benchmark recommendations.

    Requires an active Security & Compliance (Purview) connection.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned to the pipeline.
.PARAMETER AuditConfigEvidence
    Exchange audit evidence captured during this assessment before connecting Purview.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Purview
    PS> .\Security\Get-ComplianceSecurityConfig.ps1

    Displays Purview/Compliance security configuration settings.
.EXAMPLE
    PS> .\Security\Get-ComplianceSecurityConfig.ps1 -OutputPath '.\compliance-security-config.csv'

    Exports the security configuration to CSV.
.NOTES
    Author:  Daren9m
    Settings checked are aligned with CIS Microsoft 365 Foundations Benchmark v6.0.1 recommendations.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,
    [Parameter()]
    [PSCustomObject]$AuditConfigEvidence
)

# Stop on errors: API failures should halt this collector rather than produce partial results.
$ErrorActionPreference = 'Stop'

# Load shared security-config helpers
$_scriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { $PSScriptRoot }
. (Join-Path -Path $_scriptDir -ChildPath '..\Common\SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings


# ------------------------------------------------------------------
# 1. Unified Audit Log (CIS 3.1.1)
# ------------------------------------------------------------------
 . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Get-ExoAuditConfig.ps1')
try {
    $audit = if ($PSBoundParameters.ContainsKey('AuditConfigEvidence')) { $AuditConfigEvidence } else { Get-ExoAuditConfig }
    if ($audit.Error) { throw $audit.Error }
    if ($audit.Enabled -isnot [bool] -or -not $audit.Source -or -not $audit.CollectedAt) {
        throw 'No authoritative Exchange audit evidence was captured.'
    }
    $settingParams = @{
        Category = 'Audit'; Setting = 'Unified Audit Log (UAL) Ingestion'
        CurrentValue = [string]$audit.Enabled; RecommendedValue = 'True'
        Status = if ($audit.Enabled) { 'Pass' } else { 'Fail' }
        CheckId = 'COMPLIANCE-AUDIT-001'
        Remediation = if ($audit.Enabled) { 'No action needed.' } else { 'Verify and enable unified auditing through Exchange Online PowerShell. https://learn.microsoft.com/purview/audit-log-enable-disable' }
        ObservedValue = [string]$audit.Enabled; ExpectedValue = 'True'
        EvidenceSource = $audit.Source; EvidenceTimestamp = $audit.CollectedAt
        CollectionMethod = 'Direct'
    }
    Add-Setting @settingParams
} catch {
    Add-Setting -Category 'Audit' -Setting 'Unified Audit Log (UAL) Ingestion' -CurrentValue 'Unable to verify through Exchange Online' -RecommendedValue 'True' -Status 'Unknown' -CheckId 'COMPLIANCE-AUDIT-001' -EvidenceSource 'Exchange Online / Get-AdminAuditLogConfig' -Limitations 'Purview returns False by design. An identifiable Exchange Online session and audit-read permissions are required.' -Remediation 'Verify in Exchange Online PowerShell: https://learn.microsoft.com/purview/audit-log-enable-disable'
    Write-Warning "Could not verify unified audit log: $_"
}

# ------------------------------------------------------------------
# 2. DLP Policies Exist (CIS 3.2.1)
# ------------------------------------------------------------------
$dlpReadOk = $false
try {
    Write-Verbose "Checking DLP policies..."
    $dlpAvailable = Get-Command -Name Get-DlpCompliancePolicy -ErrorAction SilentlyContinue
    if ($dlpAvailable) {
        $dlpPolicies = @(Get-DlpCompliancePolicy -ErrorAction Stop)
        $dlpReadOk = $true
        $enabledPolicies = @($dlpPolicies | Where-Object { $_.Enabled -eq $true })

        if ($enabledPolicies.Count -gt 0) {
            $settingParams = @{
                Category         = 'Data Loss Prevention'
                Setting          = 'DLP Policies'
                CurrentValue     = "$($enabledPolicies.Count) enabled (of $(@($dlpPolicies).Count) total)"
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Pass'
                CheckId          = 'COMPLIANCE-DLP-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Data Loss Prevention'
                Setting          = 'DLP Policies'
                CurrentValue     = $(if (@($dlpPolicies).Count -eq 0) { 'None configured' } else { "$(@($dlpPolicies).Count) policies (none enabled)" })
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Fail'
                CheckId          = 'COMPLIANCE-DLP-001'
                Remediation      = 'Microsoft Purview > Data loss prevention > Policies > Create a DLP policy covering sensitive information types relevant to your organization.'
            }
            Add-Setting @settingParams
        }

        # CIS 3.2.2 -- DLP covers Teams
        $teamsPolicies = @($enabledPolicies | Where-Object {
            $_.TeamsLocation -or ($_.Workload -and $_.Workload -match 'Teams')
        })

        if ($teamsPolicies.Count -gt 0) {
            $settingParams = @{
                Category         = 'Data Loss Prevention'
                Setting          = 'DLP Covers Teams'
                CurrentValue     = "$($teamsPolicies.Count) policies include Teams"
                RecommendedValue = 'At least 1 policy covers Teams'
                Status           = 'Pass'
                CheckId          = 'COMPLIANCE-DLP-002'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Data Loss Prevention'
                Setting          = 'DLP Covers Teams'
                CurrentValue     = 'No DLP policies cover Teams'
                RecommendedValue = 'At least 1 policy covers Teams'
                Status           = 'Fail'
                CheckId          = 'COMPLIANCE-DLP-002'
                Remediation      = 'Microsoft Purview > Data loss prevention > Policies > Edit an existing policy or create new > Include Teams chat and channel messages location.'
            }
            Add-Setting @settingParams
        }

        # DLP workload coverage -- Exchange and SharePoint/OneDrive
        $exoPolicies  = @($enabledPolicies | Where-Object { $_.ExchangeLocation -or ($_.Workload -and $_.Workload -match 'Exchange') })
        $spodPolicies = @($enabledPolicies | Where-Object { $_.SharePointLocation -or $_.OneDriveLocation -or ($_.Workload -and $_.Workload -match 'SharePoint') })
        $coverageStatus = if ($exoPolicies.Count -gt 0 -and $spodPolicies.Count -gt 0) { 'Pass' }
                          elseif ($exoPolicies.Count -gt 0 -or $spodPolicies.Count -gt 0) { 'Warning' }
                          else { 'Fail' }
        $settingParams = @{
            Category         = 'Data Loss Prevention'
            Setting          = 'DLP Workload Coverage'
            CurrentValue     = "Exchange: $($exoPolicies.Count -gt 0), SharePoint/OneDrive: $($spodPolicies.Count -gt 0)"
            RecommendedValue = 'Policies cover Exchange and SharePoint/OneDrive'
            Status           = $coverageStatus
            CheckId          = 'COMPLIANCE-DLP-003'
            Remediation      = 'Microsoft Purview > Data loss prevention > Policies > Edit existing policies to include Exchange email and SharePoint/OneDrive locations for comprehensive data protection.'
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Data Loss Prevention'
            Setting          = 'DLP Policies'
            CurrentValue     = 'Cmdlet not available'
            RecommendedValue = 'At least 1 enabled'
            Status           = 'Unknown'
            CheckId          = 'COMPLIANCE-DLP-001'
            Remediation      = 'Connect to Security & Compliance PowerShell to check DLP policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check DLP policies: $_"
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-DLP-001.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'DLP Policies' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-DLP-001' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-DLP-002.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'DLP Covers Teams' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-DLP-002' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-DLP-003.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'DLP Workload Coverage' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-DLP-003' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
}

# ------------------------------------------------------------------
# 2b. DLP enforced on the Microsoft 365 Copilot location (#1140)
# ------------------------------------------------------------------
# The Copilot location is an Applications-workload location with this fixed
# ID, and Copilot policies carry the CopilotExperiences enforcement plane
# (New-DlpCompliancePolicy reference). Microsoft's default Copilot policy runs
# in simulation, so only an enforced policy with a blocking rule passes.
$copilotDlpLocationId = '470f2276-e011-4e9d-a6ec-20768be3a4b0'
$copilotDlpPlanIds = @(
    'a62f8878-de10-42f3-b68f-6149a25ceb97'  # M365_COPILOT_APPS
    '3f30311c-6b1e-48a4-ab79-725b469da960'  # M365_COPILOT_BUSINESS_CHAT
)

function Test-DlpCopilotPolicy {
    param([Parameter(Mandatory)][AllowNull()][object]$Policy)
    if (-not $Policy) { return $false }
    if (@($Policy.EnforcementPlanes) -contains 'CopilotExperiences') { return $true }
    return ("$($Policy.Locations)" -match $copilotDlpLocationId)
}

function Test-DlpBlockingRule {
    param([Parameter(Mandatory)][AllowNull()][object]$Rule)
    if (-not $Rule -or $Rule.Disabled -eq $true) { return $false }
    if ($Rule.BlockAccess -eq $true) { return $true }
    foreach ($restriction in @($Rule.RestrictAccess)) {
        if ($null -eq $restriction) { continue }
        $restrictionValue = if ($restriction -is [System.Collections.IDictionary]) { $restriction['value'] }
                            elseif ($restriction -is [string]) { $restriction }
                            else { $restriction.value }
        if ("$restrictionValue" -match 'Block') { return $true }
    }
    foreach ($grounding in @($Rule.RestrictWebGrounding)) {
        if ("$grounding" -match 'Block') { return $true }
    }
    return $false
}

$copilotDlpLicensed = $null
if (Get-Command -Name Invoke-MgGraphRequest -ErrorAction SilentlyContinue) {
    try {
        $copilotSkuResp = Invoke-MgGraphRequest -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
        $copilotDlpLicensed = @(@($copilotSkuResp['value']) | Where-Object {
            $_ -and $_['capabilityStatus'] -ne 'Deleted' -and
            @(@($_['servicePlans']) | Where-Object { $_ -and [string]$_['servicePlanId'] -in $copilotDlpPlanIds }).Count -gt 0
        }).Count -gt 0
    }
    catch {
        Write-Verbose "Could not read subscribed SKUs for the Copilot DLP check: $($_.Exception.Message)"
    }
}

$copilotDlpSetting = 'DLP Enforced on Microsoft 365 Copilot'
$copilotDlpRecommended = 'At least one enabled DLP policy on the Microsoft 365 Copilot location, in enforce mode, with a rule that blocks processing of sensitive content'
if ($copilotDlpLicensed -eq $false) {
    $settingParams = @{
        Category         = 'Data Loss Prevention'
        Setting          = $copilotDlpSetting
        CurrentValue     = 'No Microsoft 365 Copilot licences'
        RecommendedValue = $copilotDlpRecommended
        Status           = 'NotLicensed'
        CheckId          = 'COPILOT-DLP-001'
        Remediation      = 'Applies once Microsoft 365 Copilot seats are assigned.'
    }
    Add-Setting @settingParams
}
elseif ($dlpReadOk) {
    try {
        $copilotDlpPolicies = @($dlpPolicies | Where-Object { Test-DlpCopilotPolicy -Policy $_ })
        $enforcedPolicies = @($copilotDlpPolicies | Where-Object { $_.Enabled -ne $false -and [string]$_.Mode -eq 'Enable' })
        $blockingPolicies = [System.Collections.Generic.List[string]]::new()
        foreach ($policy in $enforcedPolicies) {
            $policyRules = @(Get-DlpComplianceRule -Policy $policy.Name -ErrorAction Stop)
            if (@($policyRules | Where-Object { Test-DlpBlockingRule -Rule $_ }).Count -gt 0) {
                $blockingPolicies.Add([string]$policy.Name)
            }
        }

        if ($copilotDlpPolicies.Count -eq 0) {
            $copilotDlpStatus = 'Fail'
            $currentValue = 'No DLP policy targets the Microsoft 365 Copilot location'
        }
        elseif ($blockingPolicies.Count -gt 0) {
            $copilotDlpStatus = 'Pass'
            $currentValue = "$($blockingPolicies.Count) enforced Copilot DLP policy(ies) with a blocking rule: $($blockingPolicies -join ', ')"
        }
        else {
            $copilotDlpStatus = 'Warning'
            $modes = ($copilotDlpPolicies | ForEach-Object { "$($_.Name) ($($_.Mode))" }) -join ', '
            $currentValue = "Copilot DLP policies are in simulation, disabled, or have no blocking rule: $modes"
        }

        $settingParams = @{
            Category         = 'Data Loss Prevention'
            Setting          = $copilotDlpSetting
            CurrentValue     = $currentValue
            RecommendedValue = $copilotDlpRecommended
            Status           = $copilotDlpStatus
            CheckId          = 'COPILOT-DLP-001'
            Remediation      = 'Microsoft Purview > Data loss prevention > Policies: create or edit a policy on the "Microsoft 365 Copilot and Copilot Chat" location, add a rule that blocks Copilot from processing content with your sensitive labels or information types, and turn the policy on (not simulation).'
            EvidenceSource   = 'Get-DlpCompliancePolicy; Get-DlpComplianceRule'
        }
        Add-Setting @settingParams
    }
    catch {
        Write-Warning "Could not evaluate Copilot DLP policies: $_"
        $gapParams = @{
            Source             = 'DLP rules for the Microsoft 365 Copilot location'
            Reason             = "$_"
            CheckId            = @('COPILOT-DLP-001')
            Category           = 'Data Loss Prevention'
            SettingName        = @{ 'COPILOT-DLP-001' = $copilotDlpSetting }
            EvidenceSource     = 'Get-DlpComplianceRule'
            PermissionRequired = 'Compliance Administrator or View-Only DLP Compliance Management'
        }
        Register-EvidenceGap @gapParams
    }
}

# ------------------------------------------------------------------
# 3. Sensitivity Labels Published (CIS 3.3.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking sensitivity label policies..."
    $labelAvailable = Get-Command -Name Get-LabelPolicy -ErrorAction SilentlyContinue
    if ($labelAvailable) {
        # -WarningAction: Get-LabelPolicy writes a 'Force Validate not set' warning per
        # policy. It is module noise, not a collection problem, and only cluttered the log.
        $labelPolicies = Get-LabelPolicy -ErrorAction Stop -WarningAction SilentlyContinue

        if (@($labelPolicies).Count -gt 0) {
            $settingParams = @{
                Category         = 'Information Protection'
                Setting          = 'Sensitivity Label Policies'
                CurrentValue     = "$(@($labelPolicies).Count) policies published"
                RecommendedValue = 'At least 1 published'
                Status           = 'Pass'
                CheckId          = 'COMPLIANCE-LABELS-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Information Protection'
                Setting          = 'Sensitivity Label Policies'
                CurrentValue     = 'None published'
                RecommendedValue = 'At least 1 published'
                Status           = 'Fail'
                CheckId          = 'COMPLIANCE-LABELS-001'
                Remediation      = 'Microsoft Purview > Information protection > Labels > Create and publish sensitivity labels. Then create a label policy to deploy them to users.'
            }
            Add-Setting @settingParams
        }
    }
    else {
        $settingParams = @{
            Category         = 'Information Protection'
            Setting          = 'Sensitivity Label Policies'
            CurrentValue     = 'Cmdlet not available'
            RecommendedValue = 'At least 1 published'
            Status           = 'Unknown'
            CheckId          = 'COMPLIANCE-LABELS-001'
            Remediation      = 'Connect to Security & Compliance PowerShell to check sensitivity labels.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check sensitivity labels: $_"
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-LABELS-001.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'Sensitivity Labels Published' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-LABELS-001' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
}

# ------------------------------------------------------------------
# 4. Security Alert Policies
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking security alert policies..."
    $alertAvailable = Get-Command -Name Get-ProtectionAlert -ErrorAction SilentlyContinue
    if ($alertAvailable) {
        $alerts = @(Get-ProtectionAlert -ErrorAction Stop)
        $enabledAlerts = @($alerts | Where-Object { -not $_.Disabled })
        $alertStatus = if ($enabledAlerts.Count -gt 0) { 'Pass' } else { 'Fail' }
        $settingParams = @{
            Category         = 'Alert Policies'
            Setting          = 'Security Alert Policies Enabled'
            CurrentValue     = "$($enabledAlerts.Count) enabled (of $($alerts.Count) total)"
            RecommendedValue = 'At least 1 enabled'
            Status           = $alertStatus
            CheckId          = 'COMPLIANCE-ALERTPOLICY-001'
            Remediation      = 'Microsoft Purview > Alert policies > Review and enable default alert policies. Ensure high-severity policies for suspicious activity, malware, and privilege escalation are active.'
        }
        Add-Setting @settingParams
    }
    else {
        $settingParams = @{
            Category         = 'Alert Policies'
            Setting          = 'Security Alert Policies Enabled'
            CurrentValue     = 'Cmdlet not available'
            RecommendedValue = 'At least 1 enabled'
            Status           = 'Unknown'
            CheckId          = 'COMPLIANCE-ALERTPOLICY-001'
            Remediation      = 'Connect to Security & Compliance PowerShell to check alert policies.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check alert policies: $_"
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-ALERTPOLICY-001.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'Alert Policies' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-ALERTPOLICY-001' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
}

# ------------------------------------------------------------------
# 5. Auto-Sensitivity Labeling Policies (requires AIP P2 / E5)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking auto-labeling policies..."
    $autoLabelAvailable = Get-Command -Name Get-AutoSensitivityLabelPolicy -ErrorAction SilentlyContinue
    if ($autoLabelAvailable) {
        $autoLabelPolicies = @(Get-AutoSensitivityLabelPolicy -ErrorAction Stop)
        $enabledAutoLabel  = @($autoLabelPolicies | Where-Object { $_.Enabled -eq $true })
        if ($enabledAutoLabel.Count -gt 0) {
            $autoLabelCount = $enabledAutoLabel.Count
            $settingParams = @{
                Category         = 'Information Protection'
                Setting          = 'Auto-Sensitivity Labeling Policies'
                CurrentValue     = "$autoLabelCount enabled auto-labeling $(if ($autoLabelCount -eq 1) { 'policy' } else { 'policies' })"
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Pass'
                CheckId          = 'COMPLIANCE-LABELS-002'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Information Protection'
                Setting          = 'Auto-Sensitivity Labeling Policies'
                CurrentValue     = if ($autoLabelPolicies.Count -eq 0) { 'None configured' } else { "$($autoLabelPolicies.Count) policies (none enabled)" }
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Fail'
                CheckId          = 'COMPLIANCE-LABELS-002'
                Remediation      = 'Microsoft Purview > Information protection > Auto-labeling > Create a policy to automatically classify sensitive content. Requires Azure Information Protection P2 (E5 or E5 Compliance).'
            }
            Add-Setting @settingParams
        }
    }
    else {
        $settingParams = @{
            Category         = 'Information Protection'
            Setting          = 'Auto-Sensitivity Labeling Policies'
            CurrentValue     = 'Cmdlet not available'
            RecommendedValue = 'At least 1 enabled'
            Status           = 'Unknown'
            CheckId          = 'COMPLIANCE-LABELS-002'
            Remediation      = 'Auto-labeling requires Azure Information Protection P2 (E5 or E5 Compliance). Connect to Security & Compliance PowerShell to verify.'
        }
        Add-Setting @settingParams
    }
}
catch {
    Write-Warning "Could not check auto-labeling policies: $_"
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-LABELS-002.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'Auto-Labeling Policies' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-LABELS-002' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
}

# ------------------------------------------------------------------
# 6. Communication Compliance Policies (requires E5 Compliance)
# ------------------------------------------------------------------
try {
    Write-Verbose "Checking communication compliance policies..."
    # Communication compliance policies are read with Get-SupervisoryReviewPolicyV2;
    # there is no Get-CommunicationCompliancePolicy cmdlet, so the old lookup always
    # reported this check as not evaluated. Security & Compliance PowerShell only
    # exposes the cmdlet to members of a Communication Compliance role group.
    $commAvailable = Get-Command -Name Get-SupervisoryReviewPolicyV2 -ErrorAction SilentlyContinue
    if ($commAvailable) {
        $commPolicies  = @(Get-SupervisoryReviewPolicyV2 -ErrorAction Stop)
        $enabledComm   = @($commPolicies | Where-Object { $_.Enabled -eq $true })
        if ($enabledComm.Count -gt 0) {
            $enabledCommCount = $enabledComm.Count
            $settingParams = @{
                Category         = 'Communication Compliance'
                Setting          = 'Communication Compliance Policies'
                CurrentValue     = "$enabledCommCount enabled $(if ($enabledCommCount -eq 1) { 'policy' } else { 'policies' })"
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Pass'
                CheckId          = 'COMPLIANCE-COMMS-001'
                Remediation      = 'No action needed.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Communication Compliance'
                Setting          = 'Communication Compliance Policies'
                CurrentValue     = if ($commPolicies.Count -eq 0) { 'None configured' } else { "$($commPolicies.Count) policies (none enabled)" }
                RecommendedValue = 'At least 1 enabled'
                Status           = 'Warning'
                CheckId          = 'COMPLIANCE-COMMS-001'
                Remediation      = 'Microsoft Purview > Communication compliance > Create a policy to monitor communications for policy violations and insider risk. Requires E5 Compliance licensing.'
            }
            Add-Setting @settingParams
        }
    }
    else {
        $gapParams = @{
            Source             = 'Communication compliance policies (Get-SupervisoryReviewPolicyV2)'
            Reason             = 'Security & Compliance PowerShell did not expose Get-SupervisoryReviewPolicyV2 to this account. The cmdlet is available only to members of the Communication Compliance or Communication Compliance Admins role group (Microsoft Purview portal > Settings > Roles and scopes > Role groups).'
            CheckId            = @('COMPLIANCE-COMMS-001')
            Category           = 'Communication Compliance'
            SettingName        = @{ 'COMPLIANCE-COMMS-001' = 'Communication Compliance Policies' }
            EvidenceSource     = 'Get-SupervisoryReviewPolicyV2'
            PermissionRequired = 'Communication Compliance Admins role group'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check communication compliance policies: $_"
    if (-not @($settings | Where-Object { $_.CheckId -like 'COMPLIANCE-COMMS-001.*' }).Count) { Add-Setting -Category 'Collection' -Setting 'Communication Compliance Policies' -CurrentValue 'Collection failed' -RecommendedValue 'Verify configuration' -Status 'Unknown' -CheckId 'COMPLIANCE-COMMS-001' -Limitations 'The authoritative query failed; no configuration conclusion is available.' }
}

# ------------------------------------------------------------------
# Output
# ------------------------------------------------------------------
# Every expected check remains represented even if an optional command was absent.
$expectedChecks = [ordered]@{
    'COMPLIANCE-AUDIT-001' = 'Unified Audit Log (UAL) Ingestion'
    'COMPLIANCE-DLP-001' = 'DLP Policies'
    'COMPLIANCE-DLP-002' = 'DLP Covers Teams'
    'COMPLIANCE-DLP-003' = 'DLP Workload Coverage'
    'COPILOT-DLP-001' = 'DLP Enforced on Microsoft 365 Copilot'
    'COMPLIANCE-LABELS-001' = 'Sensitivity Label Policies'
    'COMPLIANCE-LABELS-002' = 'Auto-Labeling Policies'
    'COMPLIANCE-ALERTPOLICY-001' = 'Alert Policies'
    'COMPLIANCE-COMMS-001' = 'Communication Compliance Policies'
}
# Rows for registered evidence gaps first, so their reason is kept instead of the
# generic 'Not collected' row below.
Complete-EvidenceGap | Out-Null
foreach ($expectedId in $expectedChecks.Keys) {
    if (-not @($settings | Where-Object { $_.CheckId -like "$expectedId.*" }).Count) {
        Add-Setting -CheckId $expectedId -Category 'Collection' -Setting $expectedChecks[$expectedId] -CurrentValue 'Not collected' -RecommendedValue 'Verify configuration' -Status 'Unknown' -Limitations 'Required command or evidence unavailable.'
    }
}
Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Compliance'
