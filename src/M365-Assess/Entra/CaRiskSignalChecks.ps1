# Conditional Access checks for two risk signals: insider risk from Microsoft Purview
# (CA-INSIDERRISK-001, #1214) and the risk of an AI agent (CA-AGENTRISK-001, #1485).
# Dot-sourced by Get-CASecurityConfig.ps1, which supplies $ctx, $allPolicies,
# $betaCaPolicies and the policy helpers.

# Graph returns both levels as flags: one string such as 'moderate,elevated', or a list.
function Get-CaFlagLevel {
    param([hashtable]$Policy, [ValidateSet('insiderRiskLevels', 'agentIdRiskLevels')][string]$Kind)
    @("$($Policy['conditions'][$Kind])" -split '[, ]+' | Where-Object { $_ -and $_ -ne 'none' })
}

# Names of the service plans that work in this tenant, or $null when they can't be read.
function Get-CaActivePlan {
    $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/subscribedSkus' -ErrorAction Stop
    foreach ($sku in @($response['value'])) {
        if (-not $sku -or $sku['capabilityStatus'] -notin 'Enabled', 'Warning') { continue }
        foreach ($plan in @($sku['servicePlans'])) {
            if ($plan -and $plan['provisioningStatus'] -eq 'Success') { [string]$plan['servicePlanName'] }
        }
    }
}

# Result for a policy that has to act on one risk signal. Each entry of $Policy has the
# policy, the reasons why it falls short, and in LeftOut the exceptions to verify.
function Get-CaSignalResult {
    param([object[]]$Policy, [string]$None, [string]$Remediation)
    $evidence = [PSCustomObject]@{
        Policies = @($Policy | ForEach-Object { [PSCustomObject]@{ PolicyId = $_.Policy['id']; PolicyName = $_.Policy['displayName']; State = $_.Policy['state']; Gaps = $_.Gaps; LeftOut = $_.LeftOut } })
    }
    $good = @($Policy | Where-Object { -not $_.Gaps.Count })
    if ($good.Count) {
        $names = $good | ForEach-Object { "$($_.Policy['displayName'])$(if ($_.LeftOut) { ", which $($_.LeftOut)" })" }
        return @{
            Status       = 'Pass'
            CurrentValue = "Yes ($($good.Count) policy: $($names -join '; '))"
            Remediation  = 'No action needed.'
            Evidence     = $evidence
        }
    }
    if ($Policy.Count) {
        $names = $Policy | ForEach-Object { "$($_.Policy['displayName']) ($(@($_.Gaps) + @($_.LeftOut | Where-Object { $_ }) -join ', '))" }
        return @{ Status = 'Warning'; CurrentValue = "A policy exists, but it does not block this risk everywhere: $($names -join '; ')"; Remediation = $Remediation; Evidence = $evidence }
    }
    @{ Status = 'Fail'; CurrentValue = $None; Remediation = $Remediation; Evidence = $evidence }
}

$signalPlans = $null
try { $signalPlans = @(Get-CaActivePlan) }
catch {
    # Without the licenses, "no policy" can also mean that the tenant can't use the condition.
    Write-Warning "Could not read the licenses for the insider risk and agent risk policies: $_"
    $gapParams = @{
        Source             = 'Licenses'
        Reason             = "$_"
        CheckId            = @('CA-INSIDERRISK-001', 'CA-AGENTRISK-001')
        Status             = @('Fail')
        EvidenceSource     = '/v1.0/subscribedSkus'
        PermissionRequired = 'Organization.Read.All'
    }
    Register-EvidenceGap @gapParams
}

# ------------------------------------------------------------------
# Insider risk (CA-INSIDERRISK-001)
# ------------------------------------------------------------------
$insiderParams = @{
    Category         = 'Conditional Access'
    Setting          = 'Insider Risk Blocked'
    RecommendedValue = 'An enabled policy blocks users with elevated insider risk'
    CheckId          = 'CA-INSIDERRISK-001'
    EvidenceSource   = '/v1.0/identity/conditionalAccess/policies'
}
$insiderFix = 'Turn on Adaptive Protection in Microsoft Purview > Insider risk management. Then create a policy: All users except emergency access accounts > All resources > Conditions > Insider risk: Elevated > Block access. Start in report-only mode. Entra admin center > Entra ID > Conditional Access > Policies.'
$insiderLicensed = $null -eq $signalPlans -or ($signalPlans -contains 'AAD_PREMIUM_P2' -and @($signalPlans | Where-Object { $_ -in 'INSIDER_RISK', 'INSIDER_RISK_MANAGEMENT' }).Count -gt 0)
try {
    Write-Verbose 'Checking CA: Insider risk...'
    # A policy for minor or moderate risk only, such as terms of use, is another measure.
    $insiderPolicies = @(foreach ($policy in $allPolicies) {
        if ($policy['state'] -eq 'disabled' -or (Get-CaFlagLevel -Policy $policy -Kind insiderRiskLevels) -notcontains 'elevated') { continue }
        $scope = Get-CaPolicyScope -Policy $policy
        $gaps = @(
            if ($policy['state'] -ne 'enabled') { 'report-only' }
            # An insider can answer an MFA prompt, so MFA alone does not count.
            if (-not (Test-CaRequiresControl -Policy $policy -Control 'block', 'compliantDevice', 'domainJoinedDevice')) { 'does not block access or require a managed device' }
            $scope.OtherGaps | Where-Object { $_ -ne 'requires specific risk levels' }
        )
        # Another kind of risk as a second condition: both must be true.
        if ($policy['conditions']['userRiskLevels'] -or $policy['conditions']['signInRiskLevels']) { $gaps += 'also requires user or sign-in risk' }
        # Microsoft's own template leaves out emergency accounts and some guests.
        $leftOut = if ($scope.Exclusions.Count) { (Get-CaScopeText -Scope ([PSCustomObject]@{ PolicyName = ''; OtherGaps = @(); Exclusions = $scope.Exclusions })).Trim(' ()') } else { '' }
        [PSCustomObject]@{ Policy = $policy; Gaps = $gaps; LeftOut = $leftOut }
    })
    $insiderResult = if ($insiderLicensed) {
        Get-CaSignalResult -Policy $insiderPolicies -None 'No policy uses the insider risk condition' -Remediation $insiderFix
    }
    else {
        @{
            Status       = 'NotLicensed'
            CurrentValue = 'The insider risk condition needs Microsoft Entra ID P2 and Microsoft Purview Insider Risk Management'
            Remediation  = 'Microsoft 365 E5 includes both. Without them the condition has no effect.'
        }
    }
    Add-Setting @insiderParams @insiderResult
}
catch { Write-Warning "Could not check CA insider risk: $_" }

# ------------------------------------------------------------------
# Risky AI agents (CA-AGENTRISK-001, CISA MS.AAD.9.1v1). The agent conditions are only in
# the beta policies. Without those, the caller registered a gap.
# ------------------------------------------------------------------
$agentParams = @{
    Category         = 'Conditional Access'
    Setting          = 'High-Risk AI Agents Blocked'
    RecommendedValue = 'An enabled policy blocks all agent identities with high agent risk'
    CheckId          = 'CA-AGENTRISK-001'
    EvidenceSource   = '/beta/identity/conditionalAccess/policies'
}
$agentFix = 'Create a policy: Users, agents or workload identities > Agents > All agent identities > All resources > Conditions > Agent risk: High > Block access. Start in report-only mode. Entra admin center > Entra ID > Conditional Access > Policies.'
$agentCloud = try { [string](Get-MgContext -ErrorAction Stop).Environment } catch { '' }
$agentLicensed = $null -eq $signalPlans -or ($signalPlans -contains 'AAD_PREMIUM_P2' -and $signalPlans -contains 'AGENT_365')
try {
    Write-Verbose 'Checking CA: Risky AI agents...'
    $agentResult = $null
    if ($agentCloud -in 'USGov', 'USGovDoD') {
        $agentResult = @{
            Status       = 'NotApplicable'
            CurrentValue = 'Agent risk is not available in this cloud. CISA leaves GCC High and DoD out of this policy'
            Remediation  = 'No action needed.'
        }
    }
    elseif (-not $agentLicensed) {
        $agentResult = @{
            Status       = 'NotLicensed'
            CurrentValue = 'Agent risk needs Microsoft Entra ID P2 with Microsoft Agent 365, or Microsoft 365 E7'
            Remediation  = 'Without these licenses, review the agents and their access by hand. Entra admin center > Entra ID > Agents.'
        }
    }
    elseif ($null -ne $betaCaPolicies) {
        $agentPolicies = @(foreach ($policy in $betaCaPolicies) {
            $clients = $policy['conditions']['clientApplications']
            $levels = @(Get-CaFlagLevel -Policy $policy -Kind agentIdRiskLevels)
            # Without a risk level, a policy acts on every sign-in of its agents, risky ones included.
            if ($policy['state'] -eq 'disabled' -or ($levels.Count -and $levels -notcontains 'high')) { continue }
            if (-not $levels.Count -and -not @($clients['includeAgentIdServicePrincipals'] | Where-Object { $_ }).Count) { continue }
            $apps = $policy['conditions']['applications']
            $gaps = @(
                if ($policy['state'] -ne 'enabled') { 'report-only' }
                if (-not (Test-CaRequiresControl -Policy $policy -Control 'block')) { 'does not block access' }
                if ($clients['includeAgentIdServicePrincipals'] -notcontains 'All') { 'targets selected agents only' }
                $left = @($clients['excludeAgentIdServicePrincipals'] | Where-Object { $_ }).Count
                if ($left) { "excludes $left agent$(if ($left -ne 1) { 's' })" }
                if ($clients['agentIdServicePrincipalFilter']) { 'filters agents' }
                if ($apps['includeApplications'] -notcontains 'All') { 'targets selected apps only' }
                $leftApps = @($apps['excludeApplications'] | Where-Object { $_ }).Count
                if ($leftApps) { "excludes $leftApps app$(if ($leftApps -ne 1) { 's' })" }
            )
            [PSCustomObject]@{ Policy = $policy; Gaps = $gaps; LeftOut = '' }
        })
        $agentResult = Get-CaSignalResult -Policy $agentPolicies -None 'No policy blocks agents with high risk' -Remediation $agentFix
    }
    # Without a result the gap for the beta policies writes the Unknown row.
    if ($agentResult) { Add-Setting @agentParams @agentResult }
}
catch { Write-Warning "Could not check CA agent risk: $_" }
