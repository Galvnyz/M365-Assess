<#
.SYNOPSIS
    Assesses SOC 2 Security trust principle controls against Microsoft 365 configuration.
.DESCRIPTION
    Evaluates Microsoft 365 tenant settings against SOC 2 Trust Service Criteria for
    the Security principle. Checks Conditional Access policies, MFA enforcement,
    admin role assignments, audit logging, and Defender alert activity.

    All operations are strictly read-only (Get-* cmdlets and Graph GET requests only).
    Maps each check to an AICPA SOC 2 Trust Service Criterion reference.

    DISCLAIMER: This tool assists with SOC 2 readiness assessment. It does not
    constitute a SOC 2 audit or certification.

    Requires Microsoft Graph connection with the following scopes:
    Policy.Read.All, RoleManagement.Read.Directory, SecurityEvents.Read.All,
    AuditLog.Read.All, User.Read.All, Reports.Read.All
.PARAMETER AuditConfigEvidence
    Exchange Online audit ingestion evidence captured before connecting to Purview.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'Policy.Read.All','RoleManagement.Read.Directory','SecurityEvents.Read.All'
    PS> .\SOC2\Get-SOC2SecurityControls.ps1

    Displays SOC 2 Security control assessment results.
.EXAMPLE
    PS> .\SOC2\Get-SOC2SecurityControls.ps1 -OutputPath '.\soc2-security.csv'

    Exports SOC 2 Security control results to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,
    [Parameter()]
    [PSCustomObject]$AuditConfigEvidence
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')


$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

$results = [System.Collections.Generic.List[PSCustomObject]]::new()

# Helper to add a control result
function Add-ControlResult {
    param(
        [string]$TrustPrinciple,
        [string]$TSCReference,
        [string]$ControlId,
        [string]$ControlName,
        [string]$CurrentValue,
        [string]$ExpectedValue,
        [string]$Status,
        [string]$Severity,
        [string]$Evidence = '',
        [string]$Remediation = ''
    )
    $results.Add([PSCustomObject]@{
        TrustPrinciple = $TrustPrinciple
        TSCReference   = $TSCReference
        ControlId      = $ControlId
        ControlName    = $ControlName
        CurrentValue   = $CurrentValue
        ExpectedValue  = $ExpectedValue
        Status         = $Status
        Severity       = $Severity
        Evidence       = $Evidence
        Remediation    = $Remediation
    })
}

# ------------------------------------------------------------------
# S-01: MFA Enforced for All Users (CC6.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "S-01: Checking MFA enforcement via Conditional Access..."
    $caPolicies = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
    $policies = @(if ($caPolicies -and $caPolicies['value']) { @($caPolicies['value']) } else { @() })

    # Check for Security Defaults first
    $secDefaults = Invoke-SafeGraphRequest -Method GET -Uri '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy' -ErrorAction Stop
    $secDefaultsEnabled = $secDefaults['isEnabled']

    # Check for CA policy requiring MFA for all users
    $mfaForAll = $false
    $mfaPolicyNames = @()
    foreach ($policy in $policies) {
        if ($policy['state'] -ne 'enabled') { continue }
        $grantControls = $policy['grantControls']
        if (-not $grantControls) { continue }
        $builtInControls = @($grantControls['builtInControls'])
        $authStrength = $grantControls['authenticationStrength']
        $hasMfa = $builtInControls -contains 'mfa' -or $null -ne $authStrength

        if (-not $hasMfa) { continue }

        # Check if targeting all users
        $includeUsers = @($policy['conditions']['users']['includeUsers'])
        if ($includeUsers -contains 'All') {
            $mfaForAll = $true
            $mfaPolicyNames += $policy['displayName']
        }
    }

    $currentValue = if ($secDefaultsEnabled) {
        'Security Defaults enabled (MFA enforced)'
    } elseif ($mfaForAll) {
        "CA policy: $($mfaPolicyNames -join '; ')"
    } else {
        'No MFA-for-all policy found'
    }

    $status = if ($secDefaultsEnabled -or $mfaForAll) { 'Pass' } else { 'Fail' }

    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-01' `
        -ControlName 'MFA Enforced for All Users' `
        -CurrentValue $currentValue -ExpectedValue 'MFA required for all users via CA or Security Defaults' `
        -Status $status -Severity 'High' `
        -Evidence "CA policies evaluated: $(@($policies).Count); Security Defaults: $secDefaultsEnabled" `
        -Remediation 'Create a Conditional Access policy requiring MFA for all users, or enable Security Defaults.'
}
catch {
    Write-Warning "S-01: Failed to check MFA enforcement: $_"
    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-01' `
        -ControlName 'MFA Enforced for All Users' `
        -CurrentValue "Error: $_" -ExpectedValue 'MFA required for all users' `
        -Status 'Error' -Severity 'High'
}

# ------------------------------------------------------------------
# S-02: Sign-in Risk Policy Configured (CC6.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "S-02: Checking for sign-in risk Conditional Access policies..."
    # Reuse $policies from S-01 if available
    if (-not $policies) {
        $caPolicies = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
        $policies = @(if ($caPolicies -and $caPolicies['value']) { @($caPolicies['value']) } else { @() })
    }

    $signInRiskPolicies = @()
    foreach ($policy in $policies) {
        if ($policy['state'] -ne 'enabled') { continue }
        $riskLevels = @($policy['conditions']['signInRiskLevels'])
        if ($riskLevels.Count -gt 0) {
            $signInRiskPolicies += $policy['displayName']
        }
    }

    $currentValue = if ($signInRiskPolicies.Count -gt 0) {
        "Configured: $($signInRiskPolicies -join '; ')"
    } else {
        'No sign-in risk policy found'
    }

    $status = if ($signInRiskPolicies.Count -gt 0) { 'Pass' } else { 'Fail' }

    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-02' `
        -ControlName 'Sign-in Risk Policy Configured' `
        -CurrentValue $currentValue -ExpectedValue 'At least one CA policy with sign-in risk conditions' `
        -Status $status -Severity 'High' `
        -Evidence "Sign-in risk policies found: $($signInRiskPolicies.Count)" `
        -Remediation 'Create a CA policy with sign-in risk condition (Medium and High) requiring MFA or blocking access.'
}
catch {
    Write-Warning "S-02: Failed to check sign-in risk policies: $_"
    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-02' `
        -ControlName 'Sign-in Risk Policy Configured' `
        -CurrentValue "Error: $_" -ExpectedValue 'Sign-in risk CA policy configured' `
        -Status 'Error' -Severity 'High'
}

# ------------------------------------------------------------------
# S-03: User Risk Policy Configured (CC6.1)
# ------------------------------------------------------------------
try {
    Write-Verbose "S-03: Checking for user risk Conditional Access policies..."
    if (-not $policies) {
        $caPolicies = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/identity/conditionalAccess/policies' -ErrorAction Stop
        $policies = @(if ($caPolicies -and $caPolicies['value']) { @($caPolicies['value']) } else { @() })
    }

    $userRiskPolicies = @()
    foreach ($policy in $policies) {
        if ($policy['state'] -ne 'enabled') { continue }
        $riskLevels = @($policy['conditions']['userRiskLevels'])
        if ($riskLevels.Count -gt 0) {
            $userRiskPolicies += $policy['displayName']
        }
    }

    $currentValue = if ($userRiskPolicies.Count -gt 0) {
        "Configured: $($userRiskPolicies -join '; ')"
    } else {
        'No user risk policy found'
    }

    $status = if ($userRiskPolicies.Count -gt 0) { 'Pass' } else { 'Fail' }

    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-03' `
        -ControlName 'User Risk Policy Configured' `
        -CurrentValue $currentValue -ExpectedValue 'At least one CA policy with user risk conditions' `
        -Status $status -Severity 'High' `
        -Evidence "User risk policies found: $($userRiskPolicies.Count)" `
        -Remediation 'Create a CA policy with user risk condition (High) requiring password change.'
}
catch {
    Write-Warning "S-03: Failed to check user risk policies: $_"
    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.1' -ControlId 'S-03' `
        -ControlName 'User Risk Policy Configured' `
        -CurrentValue "Error: $_" -ExpectedValue 'User risk CA policy configured' `
        -Status 'Error' -Severity 'High'
}

# ------------------------------------------------------------------
# S-04: Admin Accounts Use Phishing-Resistant MFA (CC6.2)
# ------------------------------------------------------------------
try {
    Write-Verbose "S-04: Checking admin accounts for phishing-resistant MFA..."

    # Get Global Admin role members
    $globalAdminRole = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/directoryRoles' -ErrorAction Stop
    $gaRole = if ($globalAdminRole -and $globalAdminRole['value']) { $globalAdminRole['value'] | Where-Object { $_['displayName'] -eq 'Global Administrator' } } else { $null }

    $adminUserIds = @()
    if ($gaRole) {
        $members = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/directoryRoles/$($gaRole['id'])/members" -ErrorAction Stop
        $memberList = @(if ($members -and $members['value']) { @($members['value']) } else { @() })
        $adminUserIds = @($memberList | Where-Object { $_['@odata.type'] -eq '#microsoft.graph.user' } | ForEach-Object { $_['id'] })
    }

    # Check auth method registration for phishing-resistant methods. Accept every
    # spelling the registration report uses for FIDO2, passkeys, Windows Hello and
    # certificate-based MFA.
    $phishingResistantMethods = @(
        'fido2', 'fido2SecurityKey', 'windowsHelloForBusiness', 'x509CertificateMultiFactor',
        'passKeyDeviceBound', 'passKeyDeviceBoundAuthenticator', 'passKeyDeviceBoundWindowsHello'
    )
    $phishingResistantAdmins = 0
    $notEvaluated = 0
    $totalAdmins = $adminUserIds.Count
    foreach ($userId in $adminUserIds) {
        # The report does not support $filter on id (Graph returns HTTP 400), so read
        # the record by id in the path. A 404 or any other failure leaves the admin
        # unevaluated rather than counting as missing MFA.
        try {
            $details = Invoke-SafeGraphRequest -Method GET -Uri "/v1.0/reports/authenticationMethods/userRegistrationDetails/$userId" -ErrorAction Stop -WarningAction SilentlyContinue
            if ($details -and $details['id']) {
                $methods = @($details['methodsRegistered'])
                if (@($methods | Where-Object { $_ -in $phishingResistantMethods }).Count -gt 0) {
                    $phishingResistantAdmins++
                }
            }
            else {
                $notEvaluated++
            }
        }
        catch {
            $notEvaluated++
            Write-Verbose "Could not check auth methods for user $userId : $_"
        }
    }

    $evaluated = $totalAdmins - $notEvaluated
    $currentValue = "$phishingResistantAdmins of $totalAdmins Global Admins use phishing-resistant MFA"
    if ($notEvaluated -gt 0) { $currentValue += " ($notEvaluated could not be read from the registration report)" }
    $status = if ($totalAdmins -eq 0) { 'Review' }
              elseif ($phishingResistantAdmins -lt $evaluated) { 'Fail' }
              elseif ($notEvaluated -gt 0) { 'Review' }
              else { 'Pass' }

    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.2' -ControlId 'S-04' `
        -ControlName 'Admin Accounts Use Phishing-Resistant MFA' `
        -CurrentValue $currentValue -ExpectedValue 'All Global Admins registered for FIDO2 or Windows Hello' `
        -Status $status -Severity 'High' `
        -Evidence "Global Admins: $totalAdmins; Phishing-resistant: $phishingResistantAdmins; Not evaluated: $notEvaluated" `
        -Remediation 'Register admin accounts for FIDO2 security keys or Windows Hello for Business.'
}
catch {
    Write-Warning "S-04: Failed to check admin MFA methods: $_"
    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.2' -ControlId 'S-04' `
        -ControlName 'Admin Accounts Use Phishing-Resistant MFA' `
        -CurrentValue "Error: $_" -ExpectedValue 'Phishing-resistant MFA for admins' `
        -Status 'Error' -Severity 'High'
}

# ------------------------------------------------------------------
# S-05: Least Privilege Admin Roles (CC6.3)
# ------------------------------------------------------------------
try {
    Write-Verbose "S-05: Checking Global Administrator count..."

    if (-not $gaRole) {
        $globalAdminRole = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri '/v1.0/directoryRoles' -ErrorAction Stop
        $gaRole = if ($globalAdminRole -and $globalAdminRole['value']) { $globalAdminRole['value'] | Where-Object { $_['displayName'] -eq 'Global Administrator' } } else { $null }
    }

    $gaCount = 0
    if ($gaRole) {
        $members = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri "/v1.0/directoryRoles/$($gaRole['id'])/members" -ErrorAction Stop
        $memberList = @(if ($members -and $members['value']) { @($members['value']) } else { @() })
        $gaCount = @($memberList | Where-Object { $_['@odata.type'] -eq '#microsoft.graph.user' }).Count
    }

    $currentValue = "$gaCount Global Administrators"
    $status = if ($gaCount -ge 2 -and $gaCount -le 4) { 'Pass' } elseif ($gaCount -lt 2) { 'Fail' } else { 'Fail' }

    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.3' -ControlId 'S-05' `
        -ControlName 'Least Privilege Admin Roles' `
        -CurrentValue $currentValue -ExpectedValue 'Between 2 and 4 Global Administrators' `
        -Status $status -Severity 'High' `
        -Evidence "Global Admin count: $gaCount" `
        -Remediation 'Reduce Global Admin assignments to 2-4 accounts. Use scoped admin roles for day-to-day tasks.'
}
catch {
    Write-Warning "S-05: Failed to check admin role assignments: $_"
    Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC6.3' -ControlId 'S-05' `
        -ControlName 'Least Privilege Admin Roles' `
        -CurrentValue "Error: $_" -ExpectedValue '2-4 Global Admins' `
        -Status 'Error' -Severity 'High'
}

# ------------------------------------------------------------------
# S-06: Unified Audit Log Enabled (CC7.1)
# ------------------------------------------------------------------
. (Join-Path $PSScriptRoot '../Common/Get-ExoAuditConfig.ps1')
try {
    # Directory audit events and the Purview version of the cmdlet cannot
    # establish Exchange Online unified audit ingestion.
    $audit = if ($PSBoundParameters.ContainsKey('AuditConfigEvidence')) {
        $AuditConfigEvidence
    } else {
        Get-ExoAuditConfig -ExpectedTenantId (Get-MgContext -ErrorAction Stop).TenantId
    }
    if ($audit.Error -or $audit.Enabled -isnot [bool] -or -not $audit.Source -or -not $audit.CollectedAt) {
        throw 'No authoritative Exchange Online audit evidence.'
    }
    $status = if ($audit.Enabled) { 'Pass' } else { 'Fail' }
    $currentValue = if ($audit.Enabled) { 'Enabled' } else { 'Disabled' }
    $auditEvidence = "$($audit.Source) at $($audit.CollectedAt)"
}
catch {
    $status = 'Review'
    $currentValue = 'Unable to verify through Exchange Online'
    $auditEvidence = 'Confirm UnifiedAuditLogIngestionEnabled in Exchange Online PowerShell.'
}
$action = switch ($status) {
    'Review' { $auditEvidence }
    'Fail'   { 'Verify and enable unified auditing in Exchange Online.' }
    'Pass'   { 'No action needed.' }
}
Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC7.1' -ControlId 'S-06' `
    -ControlName 'Unified Audit Log Enabled' -CurrentValue $currentValue -ExpectedValue 'Enabled' `
    -Status $status -Severity 'Critical' -Evidence $auditEvidence -Remediation $action

# ------------------------------------------------------------------
# S-07 and S-08 use the same alert sample. Historical alerts demonstrate
# detection activity but cannot establish the current state of alert policies.
# ------------------------------------------------------------------
try {
    $alerts = Invoke-SafeGraphRequest -FirstPageOnly -ExpectCollection -Method GET -Uri '/v1.0/security/alerts_v2?$top=50' -ErrorAction Stop
    $sample = @($alerts['value'] | Where-Object { $_.id })
    $total = $sample.Count
    $triaged = @($sample | Where-Object { $_.status -in 'resolved', 'inProgress' }).Count
    $new = @($sample | Where-Object { $_.status -eq 'new' }).Count
    $detectionStatus = if ($total) { 'Pass' } else { 'Review' }
    $detection = if ($total) { "$total alerts observed in the sample" } else { 'No alerts available to confirm detection activity' }
    $triageStatus = if ($triaged) { 'Pass' } elseif ($total -and $new -eq $total) { 'Fail' } else { 'Review' }
    $triage = if ($total) { "$triaged of $total alerts resolved or in progress" } else { 'No alerts available to verify triage' }
    $evidence = "Sampled: $total. Resolved or in progress: $triaged. New: $new. Other or unknown: $($total - $new - $triaged)."
}
catch {
    Write-Warning "Could not read Defender alerts: $_"
    $detectionStatus = $triageStatus = if ("$_" -match 'Forbidden|403|Authorization') { 'Review' } else { 'Error' }
    $detection = $triage = 'Unable to read Defender alerts'
    $evidence = 'Verify access to Microsoft Graph security/alerts_v2.'
}
Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC7.1' -ControlId 'S-07' `
    -ControlName 'Defender Alert Activity Observed' -CurrentValue $detection `
    -ExpectedValue 'Evidence of threat detection activity' -Status $detectionStatus -Severity 'High' `
    -Evidence $evidence -Remediation 'Verify current alert policies and monitoring coverage in Microsoft Defender.'
Add-ControlResult -TrustPrinciple 'Security' -TSCReference 'CC7.2' -ControlId 'S-08' `
    -ControlName 'Alerts Are Triaged and Responded To' -CurrentValue $triage `
    -ExpectedValue 'Evidence of alert triage activity' -Status $triageStatus -Severity 'Medium' `
    -Evidence $evidence -Remediation 'Review alert status and triage records in Microsoft Defender.'

# ------------------------------------------------------------------
# Output results
# ------------------------------------------------------------------
if ($results.Count -eq 0) {
    Write-Warning "No SOC 2 Security control results were generated."
    return
}

Write-Verbose "SOC 2 Security controls assessed: $($results.Count)"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported $($results.Count) SOC 2 Security controls to $OutputPath"
}
else {
    Write-Output $results
}
