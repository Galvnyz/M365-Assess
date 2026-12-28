# -------------------------------------------------------------------
# Defender -- Priority Account & Zero-Hour Auto Purge Checks
# Extracted from Get-DefenderSecurityConfig.ps1 (#257)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting,
#   Test-PresetPolicy, $script:eopRules
# -------------------------------------------------------------------
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')

# ------------------------------------------------------------------
# 9. Priority Account Protection (CIS 2.4.1, 2.4.2)
# ------------------------------------------------------------------
try {
    if ($script:eopRules.Count -gt 0) {
        Write-Verbose "Checking priority account protection (using cached preset rules)..."
        $eopRules = $script:eopRules

        # CIS 2.4.1 - Priority account protection is configured
        $strictRule = $eopRules | Where-Object { $_.Identity -match 'Strict' }
        $standardRule = $eopRules | Where-Object { $_.Identity -match 'Standard' }
        $hasPreset = ($null -ne $strictRule) -or ($null -ne $standardRule)

        $settingParams = @{
            Category         = 'Priority Accounts'
            Setting          = 'Preset Security Policies Configured'
            CurrentValue     = $(if ($hasPreset) { 'Preset policies found' } else { 'No preset policies' })
            RecommendedValue = 'Strict or Standard preset policy configured'
            Status           = if ($hasPreset) { 'Pass' } else { 'Fail' }
            CheckId          = 'DEFENDER-PRIORITY-001'
            Remediation      = 'Configure preset security policies in Security admin center > Preset security policies > Strict or Standard protection > Assign users/groups.'
        }
        Add-Setting @settingParams

        # CIS 2.4.2 - Strict preset applies to priority-tagged users
        if ($strictRule) {
            $hasSentTo = ($strictRule.SentTo.Count -gt 0) -or
                         ($strictRule.SentToMemberOf.Count -gt 0) -or
                         ($strictRule.RecipientDomainIs.Count -gt 0)
            $settingParams = @{
                Category         = 'Priority Accounts'
                Setting          = 'Strict Preset Covers Priority Users'
                CurrentValue     = $(if ($hasSentTo) { 'Strict policy has targeted users/groups' } else { 'Strict policy has no targeted recipients' })
                RecommendedValue = 'Strict preset targets priority accounts'
                Status           = if ($hasSentTo) { 'Pass' } else { 'Warning' }
                CheckId          = 'DEFENDER-PRIORITY-002'
                Remediation      = 'Assign priority account users to the Strict preset policy. Security admin center > Preset security policies > Strict protection > Manage protection settings > Add users or groups.'
            }
            Add-Setting @settingParams
        }
        else {
            $settingParams = @{
                Category         = 'Priority Accounts'
                Setting          = 'Strict Preset Covers Priority Users'
                CurrentValue     = 'No strict preset policy found'
                RecommendedValue = 'Strict preset targets priority accounts'
                Status           = 'Fail'
                CheckId          = 'DEFENDER-PRIORITY-002'
                Remediation      = 'Enable the Strict preset security policy and assign priority accounts. Security admin center > Preset security policies > Strict protection.'
            }
            Add-Setting @settingParams
        }
    }
    elseif ($script:eopRulesRead) {
        # Get-EOPProtectionPolicyRule answered with no rules: neither preset
        # policy has ever been turned on.
        $settingParams = @{
            Category         = 'Priority Accounts'
            Setting          = 'Preset Security Policies Configured'
            CurrentValue     = 'No preset policies'
            RecommendedValue = 'Strict or Standard preset policy configured'
            Status           = 'Fail'
            CheckId          = 'DEFENDER-PRIORITY-001'
            Remediation      = 'Configure preset security policies in Security admin center > Preset security policies > Strict or Standard protection > Assign users/groups.'
        }
        Add-Setting @settingParams
        $settingParams = @{
            Category         = 'Priority Accounts'
            Setting          = 'Strict Preset Covers Priority Users'
            CurrentValue     = 'No strict preset policy found'
            RecommendedValue = 'Strict preset targets priority accounts'
            Status           = 'Fail'
            CheckId          = 'DEFENDER-PRIORITY-002'
            Remediation      = 'Enable the Strict preset security policy and assign priority accounts. Security admin center > Preset security policies > Strict protection.'
        }
        Add-Setting @settingParams
    }
    else {
        $gapParams = @{
            Source             = 'Preset security policy rules'
            Reason             = 'Get-EOPProtectionPolicyRule was not available or failed; connect Exchange Online PowerShell'
            CheckId            = 'DEFENDER-PRIORITY-001', 'DEFENDER-PRIORITY-002'
            Category           = 'Priority Accounts'
            SettingName        = @{ 'DEFENDER-PRIORITY-001' = 'Preset Security Policies Configured'; 'DEFENDER-PRIORITY-002' = 'Strict Preset Covers Priority Users' }
            EvidenceSource     = 'Get-EOPProtectionPolicyRule'
            PermissionRequired = 'Exchange View-Only Configuration'
        }
        Register-EvidenceGap @gapParams
    }
}
catch {
    Write-Warning "Could not check priority account protection: $_"
}

# ------------------------------------------------------------------
# 10. ZAP for Teams (CIS 2.4.4)
#
# The setting is on the Teams protection policy, not on Get-AtpPolicyForO365 (#1433). An
# organization has at most one such policy, and it needs Defender for Office 365:
# https://learn.microsoft.com/defender-office-365/mdo-support-teams-about
# ------------------------------------------------------------------
try {
    $teamsPolicyAvailable = Get-Command -Name Get-TeamsProtectionPolicy -ErrorAction SilentlyContinue
    $teamsPolicy = if ($teamsPolicyAvailable) { @(Get-TeamsProtectionPolicy -ErrorAction Stop) | Select-Object -First 1 }
    $teamsZapReason = if (-not $teamsPolicyAvailable) { 'Get-TeamsProtectionPolicy is not available in this Exchange Online session' }
        elseif (-not $teamsPolicy) { 'The tenant has no Teams protection policy' }
        elseif ($null -eq $teamsPolicy.ZapEnabled) { 'The Teams protection policy did not return ZapEnabled' }

    $teamsZapStatus = if (-not $teamsZapReason) { if ($teamsPolicy.ZapEnabled) { 'Pass' } else { 'Fail' } } else { 'Unknown' }
    if ($teamsZapReason) {
        # Only the licenses can tell a tenant that cannot have the setting from one we cannot read.
        try {
            $skuResponse = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
            $officePlans = @($skuResponse['value'] | Where-Object { $_ -and $_['capabilityStatus'] -in 'Enabled', 'Warning' } | ForEach-Object { $_['servicePlans'] } |
                Where-Object { $_ -and $_['servicePlanName'] -in 'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE' -and $_['provisioningStatus'] -eq 'Success' })
            if ($skuResponse['value'] -and -not $officePlans.Count) { $teamsZapStatus = 'NotLicensed' }
        }
        catch { Write-Verbose "Could not read licenses for the Teams ZAP check: $_" }
    }
    $settingParams = @{
        Category           = 'Zero-Hour Auto Purge'
        Setting            = 'ZAP for Teams'
        CurrentValue       = if ($teamsZapStatus -eq 'NotLicensed') { 'Not licensed (Defender for Office 365 required)' } elseif ($teamsZapReason) { $teamsZapReason } else { "$($teamsPolicy.ZapEnabled)" }
        RecommendedValue   = 'True'
        Status             = $teamsZapStatus
        CheckId            = 'DEFENDER-ZAP-001'
        EvidenceSource     = 'Get-TeamsProtectionPolicy (ZapEnabled)'
        PermissionRequired = 'Security Reader'
        Remediation        = switch ($teamsZapStatus) {
            'Pass'        { 'No action needed.' }
            'NotLicensed' { 'ZAP for Teams requires Defender for Office 365. Upgrade license to enable this capability.' }
            default       { 'Security admin center > Settings > Email & collaboration > Microsoft Teams protection > Zero-hour auto purge (ZAP) > On. Or run: Set-TeamsProtectionPolicy -Identity "Teams Protection Policy" -ZapEnabled $true.' }
        }
    }
    Add-Setting @settingParams
}
catch {
    Write-Warning "Could not check ZAP for Teams: $_"
    $gapParams = @{
        Source         = 'Teams protection policy'
        Reason         = "$_"
        CheckId        = 'DEFENDER-ZAP-001'
        Category       = 'Zero-Hour Auto Purge'
        SettingName    = @{ 'DEFENDER-ZAP-001' = 'ZAP for Teams' }
        EvidenceSource = 'Get-TeamsProtectionPolicy'
    }
    Register-EvidenceGap @gapParams
}
