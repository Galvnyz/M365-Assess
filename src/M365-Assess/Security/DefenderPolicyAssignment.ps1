# -------------------------------------------------------------------
# Defender -- custom policy assignment (#1050)
# Pure functions, dot-sourced by Get-DefenderSecurityConfig.ps1 before the
# check fragments. Uses the shared-scope Add-Setting.
# -------------------------------------------------------------------
# ------------------------------------------------------------------
# Custom policy assignment (#1050)
# A custom anti-phish, anti-spam, anti-malware, Safe Links or Safe Attachments
# policy only acts on mail through its rule. A policy with no rule, or a
# disabled one, protects nobody and must not earn Pass rows; a policy whose
# rule targets a few recipients is labelled with that scope.
# ------------------------------------------------------------------
function Get-DefenderPolicyAssignment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RuleCommand,
        [Parameter(Mandatory)][string]$PolicyProperty
    )
    # $null means the rules could not be read, so assignment is unknown.
    if (-not (Get-Command -Name $RuleCommand -ErrorAction SilentlyContinue)) { return $null }
    try { $rules = @(& $RuleCommand -ErrorAction Stop) }
    catch {
        Write-Verbose "Could not read $RuleCommand : $_"
        return $null
    }
    $map = @{}
    foreach ($rule in $rules) {
        if (-not $rule) { continue }
        $policyName = [string]$rule.$PolicyProperty
        if (-not $policyName) { continue }
        $parts = @()
        $users = @($rule.SentTo | Where-Object { $_ })
        $groups = @($rule.SentToMemberOf | Where-Object { $_ })
        $domains = @($rule.RecipientDomainIs | Where-Object { $_ })
        if ($users.Count -gt 0)   { $parts += "$($users.Count) user(s)" }
        if ($groups.Count -gt 0)  { $parts += "$($groups.Count) group(s)" }
        if ($domains.Count -gt 0) { $parts += "$($domains.Count) domain(s)" }
        $map[$policyName] = [PSCustomObject]@{
            Enabled = ("$($rule.State)" -eq 'Enabled')
            Scope   = ($parts -join ', ')
        }
    }
    $map
}

function Test-DefenderPolicyUnassigned {
    <#
    .SYNOPSIS
        Returns $true, after recording one Info row, when a custom policy has no enabled rule.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Policy,
        $Assignments,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$CheckId
    )
    if ($Policy.IsDefault -or $Policy.IsBuiltInProtection -or $null -eq $Assignments) { return $false }
    $assignment = $Assignments[[string]$Policy.Name]
    if ($assignment -and $assignment.Enabled) { return $false }
    $state = if ($assignment) { 'its rule is disabled' } else { 'no rule applies it to any recipient' }
    $infoParams = @{
        Category         = $Category
        Setting          = "Policy ($($Policy.Name))"
        CurrentValue     = "Not applied: $state"
        RecommendedValue = 'Custom policies applied through an enabled rule'
        Status           = 'Info'
        CheckId          = $CheckId
        Remediation      = 'This policy protects no one, so its settings were not scored. Enable its rule or remove the policy.'
    }
    Add-Setting @infoParams
    return $true
}

function Get-DefenderPolicyLabel {
    <#
    .SYNOPSIS
        Policy label for a setting name, with the recipient scope of a custom policy.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Policy, $Assignments)
    if ($Policy.IsDefault) { return 'Default' }
    $label = [string]$Policy.Name
    if ($Policy.IsBuiltInProtection) { return $label }
    if ($null -eq $Assignments) { return "$label; assignment not verified" }
    $assignment = $Assignments[$label]
    if ($assignment -and $assignment.Scope) { return "$label; applies to $($assignment.Scope)" }
    $label
}
