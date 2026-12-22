<#
.SYNOPSIS
    Interpret Purview policy state consistently in configuration and SOC 2 checks.
.DESCRIPTION
    DLP and auto-labeling use Mode=Enable. Retention uses Mode=Enforce and
    a separate Enabled switch. Test policies can also have Enabled=True.
    Missing evidence must not look like either confirmed protection or a
    confirmed configuration gap.
#>

function Get-PurviewPolicyAssessment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateSet('Dlp', 'AutoLabel', 'Retention')] [string]$Kind,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Policies
    )

    $activeMode = if ($Kind -eq 'Retention') { 'Enforce' } else { 'Enable' }
    $enforcing = [System.Collections.Generic.List[object]]::new()
    $unknown = [System.Collections.Generic.List[object]]::new()
    $simulation = 0
    $disabled = 0
    foreach ($policy in $Policies) {
        $mode = ([string]$policy.Mode).Trim()
        $enabled = ([string]$policy.Enabled).Trim()
        if ($enabled -eq 'False' -or $mode -in 'Disable', 'Disabled', 'PendingDeletion') {
            $disabled++
        }
        elseif ([string]$policy.IsSimulation -eq 'True' -or $mode -in 'TestWithNotifications', 'TestWithoutNotifications', 'Test', 'AuditAndNotify', 'Audit') {
            $simulation++
        }
        elseif ($mode -eq $activeMode -and ($enabled -eq 'True' -or ($Kind -ne 'Retention' -and $null -eq $policy.Enabled))) {
            $enforcing.Add($policy)
        }
        else {
            $unknown.Add($policy)
        }
    }

    $parts = @(
        "$($enforcing.Count) of $($Policies.Count) enforcing"
        if ($simulation) { "$simulation in simulation" }
        if ($disabled) { "$disabled disabled" }
        if ($unknown.Count) { "$($unknown.Count) with unverified enforcement" }
    )
    [PSCustomObject]@{
        Status = if ($enforcing.Count) { 'Pass' } elseif ($unknown.Count) { 'Unknown' } else { 'Fail' }
        Summary = if ($Policies.Count) { $parts -join ', ' } else { 'No policies configured' }
        Enforcing = $enforcing.ToArray()
        Unknown = $unknown.ToArray()
        SimulationCount = $simulation
    }
}

function Get-PurviewLocationStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object]$Assessment,
        [Parameter(Mandatory)] [string[]]$Locations
    )

    # Workload can enumerate every supported service even on a policy that
    # targets none of them. Only explicit locations establish coverage.
    $uncertain = $false
    foreach ($policy in @($Assessment.Enforcing) + @($Assessment.Unknown)) {
        $fields = if ($policy -is [System.Collections.IDictionary]) { $policy.Keys } else { $policy.PSObject.Properties.Name }
        foreach ($location in $Locations) {
            if ($location -notin $fields) {
                $uncertain = $true
                continue
            }
            foreach ($target in $policy.$location) {
                if (([string]$target).Trim() -in '', 'None', 'False', 'N/A') { continue }
                if ($policy -in $Assessment.Enforcing) { return 'Pass' }
                $uncertain = $true
            }
        }
    }
    if ($uncertain) { return 'Unknown' }
    return 'Fail'
}

function Get-LabelPublicationStatus {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Policies)

    # A label definition can exist without any policy publishing it to users.
    $unknown = $false
    foreach ($policy in $Policies) {
        if ([string]$policy.Disabled -eq 'True' -or [string]$policy.Enabled -eq 'False') { continue }
        if ($null -eq $policy.Labels) { $unknown = $true; continue }
        if (@($policy.Labels | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count) { return 'Pass' }
    }
    if ($unknown) { return 'Unknown' }
    return 'Fail'
}

function Get-PurviewCommandGap {
    <#
    .SYNOPSIS
        Says why a Purview command gave no data and what fixes it (#1291).
    .DESCRIPTION
        Security & Compliance PowerShell imports only the commands the signed-in
        identity has a role for, so a missing command does not mean that no session
        is open. Connecting again helps only when there is no session.
    .PARAMETER Command
        The command the check needs.
    .PARAMETER Role
        The Purview role that exposes the command for reading.
    .PARAMETER ErrorMessage
        The error, when the command was there but failed.
    .EXAMPLE
        Get-PurviewCommandGap -Command Get-LabelPolicy -Role 'Sensitivity Label Reader'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)] [string]$Command,
        [Parameter(Mandatory)] [string]$Role,
        [string]$ErrorMessage
    )

    if (Get-Command -Name $Command -ErrorAction SilentlyContinue) {
        return [PSCustomObject]@{
            Reason      = "$Command failed$(if ($ErrorMessage) { ": $ErrorMessage" })"
            Remediation = "Review the error for $Command in the assessment log, then run the assessment again."
        }
    }
    $connected = $false
    try { $connected = @(Get-ConnectionInformation -ErrorAction Stop | Where-Object { $_.State -eq 'Connected' -and $_.IsEopSession }).Count -gt 0 }
    catch { Write-Verbose "No Purview session information: $($_.Exception.Message)" }
    if ($connected) {
        return [PSCustomObject]@{
            Reason      = "$Command is not available: Purview is connected, but the signed-in identity has no role that includes it"
            Remediation = "Assign Global Reader in Microsoft Entra, or a Purview role group that includes $Role, to the account or app that runs the assessment. Then run it again. Connecting again without the role does not help."
        }
    }
    [PSCustomObject]@{
        Reason      = "Not connected to Security & Compliance PowerShell, so $Command did not run"
        Remediation = 'Connect to Security & Compliance PowerShell (Connect-Service -Service Purview), then run the assessment again.'
    }
}

function Test-DlpCopilotPolicy {
    param([Parameter(Mandatory)][AllowNull()][object]$Policy)
    if (-not $Policy) { return $false }
    if (@($Policy.EnforcementPlanes) -contains 'CopilotExperiences') { return $true }
    $copilotDlpLocationId = '470f2276-e011-4e9d-a6ec-20768be3a4b0'
    return ("$($Policy.Locations)" -match $copilotDlpLocationId)
}
